#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit
import AVKit
import AVFoundation

/// Serialize changes to the shared playback session across display switches,
/// including when a player is retired during activation. iOS 26 has only the
/// synchronous activation API, so keep all audio operations off the main actor.
private actor DesktopPlaybackAudio {
    static let shared = DesktopPlaybackAudio()
    private var owner: UUID?

    func activate(_ id: UUID) throws {
        try Task.checkCancellation()
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try audio.setActive(true)
        owner = id
    }

    func release(_ id: UUID) {
        guard owner == id else { return }
        owner = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// One AVKit owner per live desktop. The preference alone never authorizes a
/// frame across app lock, device lock, a different stream or a closed PiP.
@MainActor
final class DesktopPictureInPicture: NSObject, @MainActor AVPictureInPictureControllerDelegate,
    @MainActor AVPictureInPictureSampleBufferPlaybackDelegate {
    static let key = "automaticDesktopPiP.v1"
    static var optedIn: Bool { UserDefaults.standard.bool(forKey: key) }

    private final class PlaybackView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }

    private let playback = PlaybackView()
    private var layer: AVSampleBufferDisplayLayer { playback.displayLayer }
    private var renderer: AVSampleBufferVideoRenderer {
#if targetEnvironment(simulator)
        if let testRenderer { return testRenderer }
#endif
        return layer.sampleBufferRenderer
    }
    private var suspension: NSKeyValueObservation?
    private var rendererStatus: NSKeyValueObservation?
    private var lastEnqueued: UInt64?
    private var pending: (number: UInt64, image: CVPixelBuffer)?
    private var requestingMedia = false
    private var pip: AVPictureInPictureController?
    private var playing = true
    private let audioOwner = UUID()
    private var setup: Task<Void, Never>?
    private var retired = false
    private var changing = false
#if DEBUG
    private(set) var starts = 0
    private(set) var backgroundFrames = 0
    var possible: Bool { pip?.isPictureInPicturePossible == true }
#endif
    var active: Bool { pip?.isPictureInPictureActive == true }
    var permitted: Bool {
        !retired && UIApplication.shared.isProtectedDataAvailable && !DirectAppLockV1.shared.enabled
    }
    var allowBackground: Bool {
        permitted && Self.optedIn && active && pip?.isPictureInPictureSuspended == false && playing &&
            renderer.status != .failed && !renderer.requiresFlushToResumeDecoding
    }
    var onClose: (() -> Void)?
    var onFailure: (() -> Void)?
#if targetEnvironment(simulator)
    // Hosted tests can exercise the real setup task without a system PiP window.
    var testActivation: (() async throws -> Void)?
    var testRenderer: AVSampleBufferVideoRenderer?
#endif

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
    }

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func configure(behind canvas: UIView) {
        guard !retired, pip == nil, setup == nil else { return }
        guard permitted, Self.optedIn, let host = canvas.superview else { onFailure?(); return }
        // Never expose a second copy of the desktop in the safe area, behind
        // controls or in the other half of a divided workspace.
        playback.isUserInteractionEnabled = false
        playback.isAccessibilityElement = false
        playback.translatesAutoresizingMaskIntoConstraints = false
        host.insertSubview(playback, belowSubview: canvas)
        NSLayoutConstraint.activate([
            playback.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            playback.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            playback.topAnchor.constraint(equalTo: canvas.topAnchor),
            playback.bottomAnchor.constraint(equalTo: canvas.bottomAnchor)
        ])
        // A paused desktop may never produce another sample. Observe failure
        // independently, even when AVKit does not send a stop notification.
        rendererStatus = renderer.observe(\.status, options: []) { [weak self] renderer, _ in
            guard renderer.status == .failed else { return }
            Task { @MainActor [weak self] in self?.onFailure?() }
        }
        setup = Task { [weak self, audioOwner] in
            do {
#if targetEnvironment(simulator)
                if let activate = self?.testActivation { try await activate(); return }
#endif
                try await DesktopPlaybackAudio.shared.activate(audioOwner)
            } catch {
                if !Task.isCancelled { self?.onFailure?() }
                return
            }
            guard !Task.isCancelled, let self, self.permitted, Self.optedIn else {
                await DesktopPlaybackAudio.shared.release(audioOwner)
                if !Task.isCancelled { self?.onFailure?() }
                return
            }
            self.configureWindow()
        }
    }

    private func configureWindow() {
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer,
                                                                playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.requiresLinearPlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
        // A static desktop may never supply another frame to check suspension.
        suspension = controller.observe(\.isPictureInPictureSuspended, options: [.new]) { [weak self] _, change in
            guard change.newValue == true else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.retired, self.pip?.isPictureInPictureSuspended == true else { return }
                self.onClose?()
            }
        }
        controller.invalidatePlaybackState()
    }

    /// Single-band HEVC. Never treat a tile as an entire desktop.
    static func wholeFrame(_ update: DesktopVideoUpdates.Complete, size: CGSize) -> CVPixelBuffer? {
        guard update.buffers.count == 1, let image = update.buffers.first, image.origin == .zero,
              CVPixelBufferGetWidth(image.buffer) == Int(size.width),
              CVPixelBufferGetHeight(image.buffer) == Int(size.height) else { return nil }
        return image.buffer
    }

    func needsFrame(_ update: UInt64) -> Bool {
        guard !retired else { return false }
        guard let latest = pending?.number ?? lastEnqueued else { return true }
        return update > latest
    }

    func feed(_ image: CVPixelBuffer, update: UInt64) {
        guard needsFrame(update) else { return }
        pending = (update, image)
        if !requestingMedia { drainLatest() }
    }

    // Keep at most one pending complete frame. If the renderer is busy,
    // resume from its readiness callback even if the Mac stops updating.
    private func drainLatest() {
        guard !retired, let frame = pending else { return }
        let background = UIApplication.shared.applicationState == .background
        guard permitted, Self.optedIn, playing, !background || allowBackground else {
            pending = nil
            if background { onClose?() }
            return
        }
        guard renderer.status != .failed, !renderer.requiresFlushToResumeDecoding else {
            onFailure?()
            return
        }
        guard renderer.isReadyForMoreMediaData else {
            requestingMedia = true
            renderer.requestMediaDataWhenReady(on: .main) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.requestingMedia else { return }
                    self.stopRequestingMedia()
                    self.drainLatest()
                }
            }
            return
        }
        guard let sample = Self.sample(frame.image) else { onFailure?(); return }
        renderer.enqueue(sample)
        lastEnqueued = frame.number
        pending = nil
#if DEBUG
        if background { backgroundFrames += 1 }
#endif
    }

    private func stopRequestingMedia() {
        guard requestingMedia else { return }
        requestingMedia = false
        renderer.stopRequestingMediaData()
    }

    private static func sample(_ image: CVPixelBuffer) -> CMSampleBuffer? {
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescriptionOut: &description) == noErr, let description else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescription: description, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return nil }
        guard let properties = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
            as? [NSMutableDictionary], let first = properties.first else { return nil }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }

    func resumeInline() {
        if active { pip?.stopPictureInPicture() }
        playing = true
        pip?.invalidatePlaybackState()
    }

    func retire() {
        guard !retired else { return }
        retired = true
        onClose = nil
        onFailure = nil
        rendererStatus = nil
        stopRequestingMedia()
        pending = nil
        renderer.flush(removingDisplayedImage: true)
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        if active || changing { pip?.stopPictureInPicture() }
        pip?.delegate = nil
        pip?.contentSource = nil
        pip = nil
        suspension = nil
        playback.removeFromSuperview()
        if let setup {
            setup.cancel()
            self.setup = nil
            Task { [audioOwner] in
                await setup.value
                await DesktopPlaybackAudio.shared.release(audioOwner)
            }
        }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = true
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = false
        guard permitted, Self.optedIn else { controller.stopPictureInPicture(); return }
#if DEBUG
        starts += 1
#endif
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: any Error) {
        changing = false
        onClose?()
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = false
        onClose?()
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        done(permitted && layer.superlayer != nil)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying value: Bool) {
        playing = value
        if !value { onClose?() }
        controller.invalidatePlaybackState()
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { !playing }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    skipByInterval interval: CMTime, completion: @escaping @Sendable () -> Void) { completion() }
    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ controller: AVPictureInPictureController) -> Bool { true }
}
#endif
