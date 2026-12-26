#if DEBUG && RETURN_QA
import UIKit
import AVKit
import AVFoundation

/// The QA app has one player. Serialize changes to its shared audio session,
/// including when a player is retired during activation. iOS 26 has only the
/// synchronous activation API, so keep all audio operations off the main actor.
private actor ReturnAudio {
    static let shared = ReturnAudio()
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

/// One AVKit owner per test stream. The preference alone never authorizes a
/// frame across app lock, device lock, a different stream or a closed PiP.
@MainActor
final class ReturnPlayback: NSObject, @MainActor AVPictureInPictureControllerDelegate,
    @MainActor AVPictureInPictureSampleBufferPlaybackDelegate {
    static let key = "qa.automaticDesktopPiP.v1"
    static var optedIn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    let layer = AVSampleBufferDisplayLayer()
    private var pip: AVPictureInPictureController?
    private var playing = true
    private let audioOwner = UUID()
    private var setup: Task<Void, Never>?
    private var retired = false
    private var changing = false
    private let report: (String) -> Void
    private(set) var starts = 0
    private(set) var enqueued = 0
    private(set) var backgroundFrames = 0
    private(set) var failed = false
    var active: Bool { pip?.isPictureInPictureActive == true }
    var possible: Bool { pip?.isPictureInPicturePossible == true }
    var inTransition: Bool { changing }
    var permitted: Bool {
        !retired && UIApplication.shared.isProtectedDataAvailable && !DirectAppLockV1.shared.enabled
    }
    var allowBackground: Bool {
        permitted && Self.optedIn && active && pip?.isPictureInPictureSuspended == false && playing
    }
    var onClose: (() -> Void)?

    init(report: @escaping (String) -> Void) {
        self.report = report
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
    }

    func configure() {
        guard permitted, Self.optedIn, pip == nil, setup == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            report("unsupported")
            return
        }
        setup = Task { [weak self, audioOwner] in
            do {
                try await ReturnAudio.shared.activate(audioOwner)
            } catch {
                if !Task.isCancelled { self?.report("audioSessionFailed") }
                return
            }
            guard !Task.isCancelled, let self, self.permitted, Self.optedIn else {
                await ReturnAudio.shared.release(audioOwner)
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
        controller.invalidatePlaybackState()
        report("automaticReady")
    }

    /// Single-band HEVC. Never treat a tile as an entire desktop.
    @discardableResult
    func feed(_ update: DesktopVideoUpdates.Complete, size: CGSize) -> Bool {
        guard permitted, playing, update.buffers.count == 1, let image = update.buffers.first,
              image.origin == .zero, CVPixelBufferGetWidth(image.buffer) == Int(size.width),
              CVPixelBufferGetHeight(image.buffer) == Int(size.height) else { return false }
        let background = UIApplication.shared.applicationState == .background
        guard !background || allowBackground else { return false }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            report("flush")
        }
        guard renderer.isReadyForMoreMediaData else { return false }
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image.buffer, formatDescriptionOut: &description) == noErr, let description else { return false }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image.buffer, formatDescription: description, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return false }
        guard let properties = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
            as? [NSMutableDictionary], let first = properties.first else { return false }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true
        renderer.enqueue(sample)
        enqueued += 1
        if background { backgroundFrames += 1 }
        return true
    }

    func resumeInline() {
        if active { pip?.stopPictureInPicture() }
        playing = true
        pip?.invalidatePlaybackState()
    }

    func retire() {
        guard !retired else { return }
        retired = true
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true)
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        if active || changing { pip?.stopPictureInPicture() }
        pip?.delegate = nil
        pip?.contentSource = nil
        pip = nil
        layer.removeFromSuperlayer()
        if let setup {
            setup.cancel()
            self.setup = nil
            Task { [audioOwner] in
                await setup.value
                await ReturnAudio.shared.release(audioOwner)
            }
        }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = true
        report("pipWillStart")
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = false
        guard permitted, Self.optedIn else { controller.stopPictureInPicture(); return }
        starts += 1
        report("pipStarted")
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: any Error) {
        failed = true
        changing = false
        report("pipFailed \((error as NSError).code)")
        onClose?()
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        changing = false
        report("pipStopped")
        onClose?()
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        done(permitted && layer.superlayer != nil)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying value: Bool) {
        playing = value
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
