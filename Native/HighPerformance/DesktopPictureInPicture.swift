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
    private var suspension: NSKeyValueObservation?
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
        permitted && Self.optedIn && active && pip?.isPictureInPictureSuspended == false && playing
    }
    var onClose: (() -> Void)?

    override init() {
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
    }

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func configure(behind canvas: UIView) {
        guard permitted, Self.optedIn, Self.supported, pip == nil, setup == nil,
              let host = canvas.superview else { return }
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
        setup = Task { [weak self, audioOwner] in
            do {
                try await DesktopPlaybackAudio.shared.activate(audioOwner)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.permitted, Self.optedIn else {
                await DesktopPlaybackAudio.shared.release(audioOwner)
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

    func feed(_ image: CVPixelBuffer) {
        let background = UIApplication.shared.applicationState == .background
        guard permitted, playing, !background || allowBackground else {
            if background { onClose?() }
            return
        }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
        }
        guard renderer.isReadyForMoreMediaData else { return }
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescriptionOut: &description) == noErr, let description else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescription: description, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return }
        guard let properties = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
            as? [NSMutableDictionary], let first = properties.first else { return }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true
        renderer.enqueue(sample)
#if DEBUG
        if background { backgroundFrames += 1 }
#endif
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
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true)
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
