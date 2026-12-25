#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
import UIKit

/// One startup owner, one decoder binding at a time. The video session
/// forwards videoSurface and desktopFrameReady to surface and frameReady.
@MainActor final class HighPerformanceVideo {
    struct Source: Equatable {
        let attempt, generation: UUID
        let layout: HighPerformanceLayout
    }

    /// An unattached surface has no decoder, pixels or session authority.
    @MainActor struct Renderer {
        let id = UUID()
        let surface: DesktopVideoSurface

        init?(_ layout: HighPerformanceLayout) {
            let size = CGSize(width: layout.width, height: layout.height)
            guard let surface = DesktopVideoSurface(pixelSize: size, generation: id) else { return nil }
            self.surface = surface
        }
    }

    /// Capture before starting decode. The decoder must return the original
    /// binding with every band, even across a same-size resize or rekey.
    struct Binding: Equatable {
        let source: Source
        fileprivate let id: UUID

        func band(buffer: CVPixelBuffer, origin: CGPoint, update: UInt64) -> DesktopVideoBand {
            DesktopVideoBand(buffer: buffer, origin: origin, generation: id, update: update)
        }
    }

    private weak var startup: HighPerformanceStartup?
    private weak var viewer: CompanionVNCViewer?
    private weak var session: (any CompanionDesktopVideoSession)?
    private var binding: Binding?
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    var observeRetirement: (() -> Void)?
    var observeComplete: ((DesktopVideoUpdates.Complete, Binding) -> Void)?
#endif
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    private(set) var pictureInPicture: DesktopPictureInPicture?
    private var playbackFailed = false
    var makePlayer: @MainActor () -> DesktopPictureInPicture? = {
        DesktopPictureInPicture.supported ? DesktopPictureInPicture() : nil
    }
    private(set) var skippedInlinePicture = false
    private var returnFence: UInt64?
    private var returnWatch: Task<Void, Never>?
    var waitingForInlineFrame: Bool { returnFence != nil }

    func stopPictureInPicture() {
        pictureInPicture?.retire()
        pictureInPicture = nil
    }

    func retryPictureInPictureOnActivation() {
        guard playbackFailed else { return }
        playbackFailed = false
        preparePictureInPicture()
    }

    func pictureInPicturePreferenceChanged() {
        // UserDefaults notifications also arrive for unrelated preferences.
        // Only a new opt-in or foreground activation permits another attempt.
        if !DesktopPictureInPicture.optedIn { playbackFailed = false }
        else { preparePictureInPicture() }
    }

    func suspendInlineRendering() {
        guard let surface else { return }
        if !frameReady, startup?.phase == .waiting {
            mirrorReveal?.cancel()
            mirrorReveal = nil
            coveredMirrorReceipt = nil
            surface.suspendCoveredRendering()
            return
        }
        if frameReady && surface.hasUnpresentedUpdate { skippedInlinePicture = true }
        surface.isRenderingSuspended = true
    }

    // Protected transport owns its decoder. A locally attached decoder
    // instead reports through updates. Both count before main-actor delivery.
    private var completedUpdate: UInt64 {
        max(startup?.completedPictures ?? 0, updates?.completedCount ?? 0)
    }

    func hasUnpresentedPicture(after lastPresented: UInt64) -> Bool {
        frameReady && completedUpdate > lastPresented
    }

    func returnInline(onStall: @escaping @MainActor () -> Void) {
        pictureInPicture?.onClose = nil
        pictureInPicture?.resumeInline()
        guard let viewer, let session, viewer.session === session, startup != nil else { return }
        // The decoder can have completed a frame whose main-actor delivery
        // is still queued. Neither that frame nor an old receipt unlocks input.
        returnFence = completedUpdate
        skippedInlinePicture = false
        viewer.setInlineReturnPending(true, for: session)
        viewer.sessionPhaseHandler?("paused")
        returnWatch?.cancel()
        returnWatch = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard let self, self.waitingForInlineFrame, let owner = self.session as? DesktopProtectedSession,
                  self.viewer?.session === owner else { return }
            let refresh = Task { await owner.startup.refreshInlinePicture(from: owner) }
            defer { refresh.cancel() }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if self.waitingForInlineFrame { onStall() }
        }
    }

    /// A second frame may already be queued when the first creates the player.
    /// Catch up even on a static desktop, without regressing a newer live feed.
    func preparePictureInPicture() {
        guard let surface, pictureInPicture?.needsFrame(surface.lastPresentedUpdate) != false,
              !playbackFailed, DesktopPictureInPicture.optedIn,
              UIApplication.shared.applicationState == .active,
              let viewer, viewer.connectionForegroundAvailable, let session, viewer.session === session,
              session.running, let startup, startup.phase == .active, startup.committed,
              !waitingForInlineFrame, isVisible, session.videoSurface === surface,
              !surface.isRenderingSuspended, let image = surface.presentedPixelBuffer else { return }
        updatePlayer(image, update: surface.lastPresentedUpdate, viewer: viewer)
    }

    private func updatePlayer(_ image: CVPixelBuffer?, update: UInt64, viewer: CompanionVNCViewer) {
        guard DesktopPictureInPicture.optedIn, !DirectAppLockV1.shared.enabled,
              UIApplication.shared.isProtectedDataAvailable,
              let image else {
            let close = pictureInPicture?.onClose
            stopPictureInPicture()
            close?()
            return
        }
        if UIApplication.shared.applicationState == .active {
            guard isVisible else { return }
            if pictureInPicture == nil {
                guard !playbackFailed, let player = makePlayer() else { return }
                pictureInPicture = player
                player.onFailure = { [weak self, weak player] in
                    guard let self, let player, self.pictureInPicture === player else { return }
                    let close = player.onClose
                    self.playbackFailed = true
                    self.stopPictureInPicture()
                    // Only a floating session installs this callback. Inline
                    // playback failure must leave the Metal desktop intact.
                    close?()
                }
                // Metal remains the only inline viewer and input surface.
                player.configure(behind: viewer.playbackHost)
            }
        }
        pictureInPicture?.feed(image, update: update)
    }
#endif
    private var updates: DesktopVideoUpdates?
#if MACCOMPANION_HEVC_DECODER_QA
    private var decoder: DesktopHEVCDecoder?
#endif
    private var draining: Task<Void, Never>?
    private var redraw: Task<Void, Never>?
    private var mirrorReveal: Task<Void, Never>?
    private var coveredMirrorReceipt: (update: UInt64, time: TimeInterval)?
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    private var presentationWatch: Task<Void, Never>?
    private var redrawFence: UInt64?
    var waitingForRedraw: Bool { redrawFence != nil }
#endif
    var reservedRenderer: Renderer?
    var makeRenderer: @MainActor (HighPerformanceLayout) -> Renderer? = { Renderer($0) }
    private(set) var surface: DesktopVideoSurface?
    private(set) var frameReady = false

    init(startup: HighPerformanceStartup) {
        self.startup = startup
    }

    var isVisible: Bool {
        guard frameReady, let viewer, let surface, let session else { return false }
        return viewer.canPresent(surface, for: session, requiringReveal: true)
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    func redrawAfterLoss(_ binding: Binding, after update: UInt64) {
        guard self.binding == binding, let startup, startup.phase == .active,
              startup.acceptsVideo(binding.source), let session, let viewer,
              let surface, session.videoSurface === surface, viewer.session === session,
              isVisible, viewer.canRender(surface, for: session) else { return }
        _ = surface.retryLiveUpdate(after: update)
    }

    /// The viewer closes ordinary input before asking for key/button ups.
    /// A retired, replaced or background surface cannot authorize cleanup.
    func ownsPresentedSurface(_ owner: DesktopProtectedSession, enteringBackground: Bool = false) -> Bool {
        guard frameReady, let viewer, let session, session === owner,
              viewer.session === owner, owner.running, owner.videoSurfaceHandler != nil,
              let surface, surface === owner.videoSurface, surface.isPresented,
              !surface.isRetired, surface.layer.superlayer != nil,
              let scene = viewer.viewIfLoaded?.window?.windowScene else { return false }
        return scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive ||
            (enteringBackground && scene.activationState == .background)
    }
#endif

    /// Only call with the host-confirmed layout and protection generation.
    /// The first decoded size is not a substitute for either observation.
    func bind(_ source: Source, viewer: CompanionVNCViewer, session: any CompanionDesktopVideoSession,
              first: @escaping () -> Void) -> Binding? {
        guard let startup, startup.video === self, startup.phase == .waiting,
              startup.acceptsVideo(source), source.layout.fitsFixedProfile || source.layout.fitsMirror, drained,
              viewer.session === session, session.running, let attach = session.videoSurfaceHandler,
              session.videoSurface == nil else { return nil }
        let size = CGSize(width: source.layout.width, height: source.layout.height)
        let renderer = reservedRenderer ?? makeRenderer(source.layout)
        reservedRenderer = nil
        guard let renderer, renderer.surface.pixelSize == size, !renderer.surface.isRetired,
              renderer.surface.layer.superlayer == nil else {
            startup.fail(.unknown)
            return nil
        }
        let surface = renderer.surface
        let binding = Binding(source: source, id: renderer.id)
        self.viewer = viewer
        self.session = session
        self.binding = binding
        self.surface = surface
        surface.didPresent = { [weak self] surface, update, time in
            self?.presented(surface, binding: binding, update: update, time: time, first: first)
        }
        surface.didFail = { [weak self] surface in
            guard let self, self.surface === surface, self.binding == binding else { return }
            // A GPU failure is not positive evidence of decoder incompatibility.
            self.startup?.mediaFailure(.unknown, generation: source.generation)
        }
        attach(surface)
        guard self.surface === surface, !surface.isRetired, viewer.session === session,
              session.videoSurface === surface, surface.layer.superlayer != nil,
              startup.acceptsVideo(source) else {
            if self.surface === surface { retire() }
            return nil
        }
        return binding
    }

    func submit(_ bands: [DesktopVideoBand], from binding: Binding) -> Bool {
        guard self.binding == binding, let startup, startup.acceptsVideo(binding.source),
              startup.receivedVideo, let surface, let session, viewer?.session === session,
              session.videoSurface === surface else { return false }
        if startup.phase == .waiting, surface.isRenderingSuspended {
            surface.retainCoveredUpdate(bands)
            if redraw == nil { watchFirstPicture(binding) }
            return false
        }
        let submitted = surface.submitCompleteUpdate(bands)
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if submitted, presentationWatch == nil, let after = surface.backloggedAfter {
            watchBacklog(binding, after: after.uint64Value)
        }
#endif
        if startup.phase == .waiting {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            if submitted { startup.metrics?.mark(.submitted) }
#endif
            if redraw == nil { watchFirstPicture(binding) }
        }
        return submitted
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    // A pair of skipped Metal receipts can fill both slots even while the
    // decoder is healthy. Observe only an actual deferred *newer* picture.
    // Do not arm the transport's keyframe recovery on a local render stall.
    private func watchBacklog(_ binding: Binding, after update: UInt64) {
        presentationWatch = Task { @MainActor [weak self] in
            var threshold = update
            var intervals = 0
            defer {
                if self?.binding == binding { self?.presentationWatch = nil }
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: DesktopVideoLossRecovery.interval) } catch { return }
                guard let self, !Task.isCancelled, self.binding == binding,
                      let startup = self.startup, startup.acceptsVideo(binding.source),
                      let session = self.session as? DesktopProtectedSession,
                      let surface = self.surface, !surface.isRetired, session.videoSurface === surface,
                      let viewer = self.viewer, viewer.session === session else { return }
                if self.redrawFence == nil {
                    guard let current = surface.backloggedAfter?.uint64Value else { return }
                    if threshold != current {
                        threshold = current
                        intervals = 0
                        continue
                    }
                }
                guard viewer.canRender(surface, for: session) else { continue }
                if startup.phase == .waiting {
                    // A Mirror receipt may still be under the two-second cover.
                    // Never use its delayed callback to clear a newer fence.
                    guard self.coveredMirrorReceipt != nil || self.redrawFence != nil else { return }
                    self.coveredMirrorReceipt = nil
                    self.mirrorReveal?.cancel()
                    self.mirrorReveal = nil
                } else {
                    guard startup.phase == .active, session.canObserveLossPresentation else { continue }
                }
                if self.redrawFence == nil {
                    self.redrawFence = threshold
                    if startup.phase == .active {
                        session.suspendInputForVideoLoss()
                        viewer.cancelGesturesForVideoLoss(in: session)
                    }
                }
                intervals += 1
                if [1, 3, 6].contains(intervals) {
                    _ = surface.retryLiveUpdate(after: threshold)
                } else if intervals == 12 {
                    if startup.phase == .active { session.endStalledPresentation() }
                    return
                }
            }
        }
    }
#endif

    // A static Mac may send no new picture after a missed presentation.
    // The existing startup deadline still owns failure and teardown.
    private func watchFirstPicture(_ binding: Binding) {
        redraw = Task { @MainActor [weak self] in
            var attempts = 0
            while attempts < 10 {
                // The third redraw replaces the covered Metal layer. Give
                // its first draw a full backoff interval before invalidating
                // outstanding receipts, then resume one-second retries.
                let delay = attempts <= 3 ? 200 << attempts : 1_000
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled, let self, self.binding == binding,
                      let startup = self.startup, startup.awaitingPresentation,
                      startup.acceptsVideo(binding.source), let surface = self.surface,
                      !surface.isRetired, let viewer = self.viewer, let session = self.session,
                      viewer.session === session, session.videoSurface === surface else { return }
                guard viewer.canRender(surface, for: session), surface.retryCoveredUpdate() else { continue }
                attempts += 1
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                startup.metrics?.mark(.redrawn)
#endif
            }
        }
    }

    @discardableResult
    func submit(_ update: DesktopVideoUpdates.Complete, from binding: Binding) -> Bool {
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
        if self.binding == binding, startup?.receivedVideo == true { observeComplete?(update, binding) }
#endif
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if self.binding == binding, let startup, startup.phase == .active, startup.committed,
           startup.receivedVideo, startup.acceptsVideo(binding.source), let viewer,
           let session, viewer.session === session, session.running, let surface, session.videoSurface === surface {
            if pictureInPicture != nil {
                updatePlayer(DesktopPictureInPicture.wholeFrame(update, size: surface.pixelSize),
                             update: update.number, viewer: viewer)
            }
            // iOS does not allow Metal presentation while in the background.
            if UIApplication.shared.applicationState != .active || !viewer.connectionForegroundAvailable {
                skippedInlinePicture = true
                return false
            }
        }
#endif
        let bands = update.buffers.map {
            binding.band(buffer: $0.buffer, origin: $0.origin, update: update.number)
        }
        return submit(bands, from: binding)
    }

    /// Pass this sink to the timestamped decoder callback for this binding
    /// only. An untagged callback has no path to the surface.
    func decoderOutput(for binding: Binding, stream: UInt64, media: UInt64,
                       regions: [UInt32: CGRect]) -> DesktopVideoUpdates? {
        guard self.binding == binding, updates == nil, let startup,
              startup.acceptsVideo(binding.source), startup.receivedVideo,
              let surface, !surface.isRetired else { return nil }
        let output = DesktopVideoUpdates(size: surface.pixelSize, regions: regions,
                                         stream: stream, media: media, nativeMirror: binding.source.layout.fitsMirror) { [weak self] update in
            guard let self, self.binding == binding else { return }
            self.submit(update, from: binding)
        }
        updates = output
        return output
    }

#if MACCOMPANION_HEVC_DECODER_QA
    func prepareDecoder(for binding: Binding, streamID: UInt32, regions: [UInt32: CGRect]) -> Bool {
        // Each new VideoStreamManager starts at stream and media generation
        // one. The decoder checks both values before accepting any pictures.
        guard decoder == nil, let sink = decoderOutput(for: binding, stream: 1, media: 1, regions: regions)
        else { return false }
        guard let decoder = DesktopHEVCDecoder(streamID: streamID, output: sink) else {
            sink.retire()
            updates = nil
            return false
        }
        self.decoder = decoder
        return true
    }
#endif

    private func presented(_ surface: DesktopVideoSurface, binding: Binding,
                           update: UInt64, time: TimeInterval, first: @escaping () -> Void) {
        let source = binding.source
        guard self.binding == binding, self.surface === surface,
              let startup, startup.acceptsVideo(source), startup.receivedVideo,
              let viewer, let session else { return }
        guard viewer.canPresent(surface, for: session, requiringReveal: false) else {
            if startup.phase == .waiting {
                surface.withholdFirstPresentation()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                startup.metrics?.mark(.viewerDeferred)
#endif
                return
            }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            if !viewer.connectionForegroundAvailable { skippedInlinePicture = true }
            (session as? DesktopProtectedSession)?.presentationMetrics?.finish(.hidden)
#endif
            return
        }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if let fence = redrawFence {
            guard update > fence else { return }
            if startup.phase == .active {
                guard (session as? DesktopProtectedSession)?.canObserveLossPresentation == true else { return }
            }
            redrawFence = nil
        }
#endif
        // Keep the connecting UI until the Mac accepts pointer movement.
        // A static desktop may never produce a second frame. Recheck the
        // same attached drawable and owner at the end of the window.
        if startup.phase == .waiting, source.layout.mirror,
           let deadline = startup.mirrorInputReadyAt, ContinuousClock.now < deadline {
            // Recovery can finish under the cover. The first receipt may
            // predate the stall and the recovered Mac may now be static.
            coveredMirrorReceipt = (update, time)
            if mirrorReveal == nil {
                mirrorReveal = Task { [weak self, weak surface] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) }
                    catch { return }
                    guard let self, let surface, !Task.isCancelled, self.binding == binding,
                          self.startup?.phase == .waiting, let receipt = self.coveredMirrorReceipt else { return }
                    self.mirrorReveal = nil
                    self.coveredMirrorReceipt = nil
                    self.presented(surface, binding: binding, update: receipt.update, time: receipt.time, first: first)
                }
            }
            return
        }
        if startup.phase == .active {
            if isVisible {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                if let returnFence {
                    guard update > returnFence else { return }
                    self.returnFence = nil
                    returnWatch?.cancel()
                    returnWatch = nil
                    viewer.setInlineReturnPending(false, for: session)
                }
#endif
                session.videoSurfaceHandler?(surface)
                // The activity controller throttles publication. Do not repeat
                // the viewer’s first-frame or credential callbacks.
                if self.binding == binding, viewer.session === session, isVisible, startup.acceptsVideo(source) {
                    viewer.sessionPhaseHandler?("connected")
                }
            }
        } else {
            // The surface only forwards a complete attached update with
            // a positive drawable presentation time.
            startup.present(.init(attempt: source.attempt, generation: source.generation, layout: source.layout,
                                  attached: true, complete: true, displayed: true), now: .now, first: first)
            guard self.binding == binding, self.surface === surface else { return }
            if startup.phase == .waiting {
                surface.withholdFirstPresentation()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                startup.metrics?.mark(.viewerDeferred)
#endif
                return
            }
            redraw?.cancel()
            redraw = nil
            mirrorReveal?.cancel()
            mirrorReveal = nil
            coveredMirrorReceipt = nil
        }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        // The viewer can synchronously replace the binding during reveal.
        if self.binding == binding, self.surface === surface {
            preparePictureInPicture()
            (session as? DesktopProtectedSession)?.recordPresentation(update: update, time: time)
        }
#endif
    }

    func reveal() -> Bool {
        guard let viewer, let session, let surface,
              viewer.canPresent(surface, for: session, requiringReveal: false) else { return false }
        frameReady = true
        session.videoSurfaceHandler?(surface)
        guard isVisible else {
            frameReady = false
            return false
        }
        return true
    }

    var drained: Bool { surface == nil && draining == nil }

    func retire() {
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
        observeRetirement?()
        observeRetirement = nil
#endif
        reservedRenderer = nil
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        stopPictureInPicture()
        playbackFailed = false
        returnWatch?.cancel()
        returnWatch = nil
        returnFence = nil
        skippedInlinePicture = false
        presentationWatch?.cancel()
        presentationWatch = nil
        redrawFence = nil
#endif
        mirrorReveal?.cancel()
        mirrorReveal = nil
        coveredMirrorReceipt = nil
        redraw?.cancel()
        redraw = nil
        guard let surface else { return }
        let previous = session
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        (previous as? DesktopProtectedSession)?.presentationMetrics?.finish(.retired)
#endif
        updates?.retire()
        updates = nil
#if MACCOMPANION_HEVC_DECODER_QA
        let oldDecoder = decoder
        decoder = nil
#endif
        binding = nil
        self.surface = nil
        frameReady = false
        session = nil
        viewer = nil
        surface.retire()
        draining = Task { @MainActor [weak self] in
#if MACCOMPANION_HEVC_DECODER_QA
            if let oldDecoder {
                await Task.detached(priority: .userInitiated) { oldDecoder.stop() }.value
            }
#endif
            await withCheckedContinuation { continuation in
                surface.retire { continuation.resume() }
            }
            self?.draining = nil
        }
        if previous?.videoSurface == nil { previous?.videoSurfaceHandler?(nil) }
    }

    func join() async {
        await draining?.value
    }
}
#endif
