#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit
import os
import RFBTransport

/// One viewer and one protected attempt. No dialer, Standard socket or login.
@MainActor final class DesktopProtectedSession: NSObject, @preconcurrency CompanionDesktopVideoRecovery {
    let startup: HighPerformanceStartup
    let presentationMetrics: DesktopPresentationMetrics?
    var recoveryPolicy: DesktopProtectedRecovery.Policy?
    var pendingReturn: DesktopProtectedRecovery?
    private(set) var backgroundDrain: Task<Bool, Never>?
    private(set) var stopDrain: Task<Void, Never>?
    private var returnRequested = false
    private var retired = false
    private var interrupted = false
    private var reviewing = false
    private var reservation: Group?
    private var epoch = OSAllocatedUnfairLock(initialState: true)
    nonisolated private static let capacity = 512
    private(set) var ordinaryControlInputRevision: UInt = 0

    init(startup: HighPerformanceStartup, observePresentation: DesktopPresentationMetrics.Observer? = nil) {
        self.startup = startup
        presentationMetrics = observePresentation.map { DesktopPresentationMetrics(observer: $0) }
        super.init()
    }

    // Copy Text keeps the app foregrounded while the desktop is covered.
    // Count only opportunities to present on this viewer, even if a modal
    // presentation leaves the underlying view attached to its window.
    var canObserveLossPresentation: Bool {
        running && !interrupted && !reviewing && startup.video.isVisible
    }

    func recordPresentation(update: UInt64, time: TimeInterval) {
        startup.presentedVideo(update, from: self)
        // A cursor can arrive before the return picture or a loss-recovery
        // receipt. Recheck its revision after both input gates have cleared.
        if cursor.dirty { publishCursor() }
        guard let presentationMetrics else { return }
        guard running, !interrupted, !reviewing, !displayHandoffInputBlocked,
              startup.committed, startup.phase == .active, startup.video.isVisible else {
            presentationMetrics.finish(.hidden)
            return
        }
        presentationMetrics.presented(update: update, time: time)
    }

    var frameHandler: ((UIImage?) -> Void)!
    var cursorHandler: ((UIImage?, CGPoint, CGPoint, Bool) -> Void)!
    var stateHandler: ((String?, [AnyHashable: Any]?) -> Void)!
    var displayLayoutHandler: (([AnyHashable: Any]?) -> Void)!
    var videoSurfaceHandler: (((any CompanionDesktopVideoSurface)?) -> Void)? {
        didSet {
            if oldValue != nil && videoSurfaceHandler == nil {
                pendingReturn?.cancel()
                // An explicit exit may still owe releases on the original stream.
                if stopDrain == nil { retire() }
            }
        }
    }
    var videoSurface: (any CompanionDesktopVideoSurface)? { startup.video.surface }
    var desktopFrameReady: Bool { running && startup.video.frameReady }
    var desktopFramebufferAvailable: Bool { running && videoSurface != nil }
    var running: Bool {
        guard !retired, backgroundDrain == nil, stopDrain == nil else { return false }
        switch startup.phase {
        case .stopped, .recovering, .standard: return false
        default: return true
        }
    }
    var established: Bool { running && (startup.phase == .waiting || startup.phase == .active) }
    var connected: Bool { established && desktopFrameReady && startup.committed }
    var connectionIdentifier: String! { startup.owner.attempt.uuidString }
    private var presentedDisplay: DesktopProtectedTransport.Display? {
        guard connected, let display = startup.confirmedDisplay, display.layout == startup.layout,
              videoSurface?.isPresented == true, videoSurface?.isRetired == false else { return nil }
        return display
    }
    var diagnosticCounters: [AnyHashable: Any]! {
        guard let layout = presentedDisplay?.layout else { return [:] }
        return ["layoutVirtual": !layout.mirror, "layoutCount": 1,
                "framebufferWidth": layout.width, "framebufferHeight": layout.height,
                "layoutWidth": layout.width, "layoutHeight": layout.height]
    }
    var localPointerInteractionActive = false {
        didSet { if oldValue != localPointerInteractionActive { startup.cursorClock.advance() } }
    }
    private(set) var cursor = DesktopProtectedCursor()
    func receiveCursor(_ changes: [DesktopProtectedCursor.Change], revision: UInt64) {
        guard running, !interrupted, !reviewing, !displayHandoffInputBlocked,
              startup.phase == .waiting || startup.phase == .active else { return }
        cursor.apply(changes, revision: revision, width: startup.layout.width, height: startup.layout.height)
        publishCursor()
    }
    func publishCursor() {
        guard cursor.dirty, let cursorHandler, composedTextReady, startup.committed else { return }
        let position = cursor.takePosition(revision: localPointerInteractionActive ? nil : startup.cursorClock.current)
        let image = cursor.shape.map { UIImage(cgImage: $0.image) }
        cursorHandler(image, cursor.shape?.hotspot ?? .zero, position ?? .zero, position != nil)
    }
    var inputOnly = false {
        didSet { if inputOnly { retire() } }
    }
    var displayHandoffInputBlocked = false {
        didSet {
            if displayHandoffInputBlocked && !oldValue {
                presentationMetrics?.finish(.displayChange)
                invalidate()
            }
        }
    }
    var deviceLandscapeViewportPixels = CGSize.zero
    var devicePortraitViewportPixels = CGSize.zero
    var prioritizeVirtualDisplayHandoff = false
    var replacementVirtualDisplayPreset = 0
    var replacementVirtualDisplayPixels = CGSize.zero
    var waitingForReplacementVirtualImage: Bool { false }
    var waitingForVirtualStartupImage: Bool { established && !desktopFrameReady }
    func expiredVirtualDisplayHandoffStage(atTime now: TimeInterval) -> Int { 0 }
    // Protected virtual changes have their own confirmation and delivery path.
    // Never imply that a Standard live-resize command can be sent here.
    var desktopSizeAvailable: Bool { false }
    var desktopDisplayLayout: [AnyHashable: Any]! {
        guard let display = presentedDisplay else { return nil }
        let layout = display.layout
        // Only the primary is present in the video. Never give the renderer or
        // input mapping the aggregate bounds of the menu's physical catalogue.
        let view: [String: Any] = ["id": 1, "title": "Display 1",
            "pixelWidth": layout.width, "pixelHeight": layout.height,
            "x": 0, "y": 0, "width": 1, "height": 1]
        var result: [AnyHashable: Any] = ["virtual": !layout.mirror,
            "aspectRatio": Double(layout.width) / Double(layout.height),
            "backingScale": layout.scale, "views": [view]]
        if layout.mirror, display.monitors.count > 1 {
            let w = Double(display.monitors.map { $0.x + $0.width }.max() ?? 1)
            let h = Double(display.monitors.map { $0.y + $0.height }.max() ?? 1)
            result["monitorAspect"] = w / h
            result["monitors"] = display.monitors.enumerated().map { index, screen -> [String: Any] in
                ["id": index + 1, "pointX": screen.pointX, "pointY": screen.pointY,
                 "pixelWidth": Int(screen.width), "pixelHeight": Int(screen.height),
                 "x": Double(screen.x) / w, "y": Double(screen.y) / h,
                 "width": Double(screen.width) / w, "height": Double(screen.height) / h]
            }
        }
        return result
    }
    func requestDesktopSizePreset(_ preset: Int) -> Bool { false }
    func requestDesktopSizePreset(forHandoff preset: Int) -> Bool { false }
    func requestDesktopDisplayID(_ identifier: UInt32) -> Bool { false }
    private var displayChange: Task<Void, Never>?
    private var changeTimeout: Task<Void, Never>?
    private var releasedSelection: HighPerformanceRoute.Eligibility?
    var requiresTrackpadConfirmation: Bool { recoveryPolicy?.replacement.stagesReplacement == true && !startup.layout.mirror }
    func consumeTrackpadRelease() -> Bool {
        guard let selected = releasedSelection else { return false }
        releasedSelection = nil
        guard let policy = recoveryPolicy, policy.ownsConnection(), stopDrain == nil,
              startup.phase == .recovering, selected.admitsVideo else { return false }
        return policy.eligibility() == selected
    }
    var videoChangeFailureStage: Int { startup.releaseFailureStage ?? 123 }
    var hasPendingInput: Bool { writer != nil || !held.releases(for: nil).isEmpty }
    var canFloatDesktop: Bool {
        // The normal pause reserves release-only authority while a control
        // write drains. Floating must never strand a late key-up or drag.
        connected && interrupted && !hasPendingInput &&
            !inputOnly && !reviewing && !resizing && !displayHandoffInputBlocked &&
            !returnRequested && displayChange == nil && startup.phase == .active &&
            startup.video.ownsPresentedSurface(self, enteringBackground: true)
    }

    var videoChangeAvailable: Bool {
        guard let policy = recoveryPolicy, policy.ownsConnection(), let eligibility = policy.eligibility(),
              !policy.replacement.stagesReplacement || eligibility.admitsVideo,
              presentedDisplay != nil, !localPointerInteractionActive, activeScroll == nil else { return false }
        return ordinaryControlInputAvailable && !returnRequested && displayChange == nil
    }

    private var resizing = false
    var supportsLiveVirtualResize: Bool {
        recoveryPolicy?.replacement.stagesReplacement == true && presentedDisplay?.layout.mirror == false
    }

    func resizeVirtualDisplay(in viewer: CompanionVNCViewer, pixels: CGSize, landscape: Bool,
                              completion: @escaping (Bool) -> Void) -> Bool {
        guard supportsLiveVirtualResize, videoChangeAvailable, viewer.session === self,
              viewer.connectionForegroundAvailable, let policy = recoveryPolicy,
              let selection = policy.eligibility(), selection.admitsVideo,
              let width = Int(exactly: pixels.width), let height = Int(exactly: pixels.height) else { return false }
        let target = HighPerformanceLayout(id: UUID(), width: width, height: height, scale: 2, landscape: landscape)
        guard target.fitsFixedProfile, !target.matchesTarget(startup.layout) else { return false }
        // Preflight while the old binding can still perform a normal release.
        guard let renderer = startup.video.makeRenderer(target) else {
            return retireForVideoChange(toDesktop: true) { [weak self] clean in
                if clean { completion(false) }
                else { self?.stateHandler?("Disconnected", ["failureStage": self?.videoChangeFailureStage ?? 123]) }
            }
        }
        let deadline = ContinuousClock.now + policy.budget
        let current: DesktopProtectedTransport.Current = { [weak self, weak viewer] in
            guard let self, let viewer, viewer.session === self, viewer.connectionForegroundAvailable,
                  self.resizing, !self.interrupted, !self.reviewing, self.stopDrain == nil,
                  self.backgroundDrain == nil, policy.ownsConnection() else { return false }
            return policy.eligibility() == selection
        }
        resizing = true
        presentationMetrics?.finish(.displayChange)
        invalidate()
        changeTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, self.resizing, self.writer != nil else { return }
            self.startup.fail(.cancelled)
        }
        displayChange = Task { [weak self] in
            guard let self else { return }
            await joinInput()
            // A deliberate stop owns the release and close now. Failing
            // this superseded task could cancel its only protected stream.
            guard resizing, stopDrain == nil else { return }
            changeTimeout?.cancel()
            changeTimeout = nil
            guard current(), !retired, held.releases(for: nil).isEmpty else { return startup.fail(.cancelled) }
            cursor = DesktopProtectedCursor()
            await startup.resizeVirtualDisplay(target, renderer: renderer, from: self, until: deadline,
                                               current: current) { [weak self] presented in
                guard let self, self.resizing else { return }
                self.resizing = false
                self.displayChange = nil
                if presented {
                    self.displayLayoutHandler?(self.desktopDisplayLayout)
                    self.publishCursor()
                } else { self.returnRequested = true }
                completion(presented)
            }
        }
        return true
    }

    func retireForVideoChange(toDesktop desktop: Bool, completion: @escaping (Bool) -> Void) -> Bool {
        guard videoChangeAvailable, let policy = recoveryPolicy, let selection = policy.eligibility() else { return false }
        presentationMetrics?.finish(.displayChange)
        returnRequested = true
        willPauseVideo()
        // Resizing and switching to Mirror both retire the presented virtual
        // source. Trackpad and outgoing Mirror still require zero rejections.
        let useVirtualBaseline = desktop && !startup.layout.mirror && policy.replacement.stagesReplacement
        pause(completion: nil, resizing: useVirtualBaseline)
        guard let drain = backgroundDrain else { return false }
        // The old stream has to finish even if the intent is cancelled.
        // No subsequent operation may use this retirement as a resume.
        displayChange = Task { [weak self] in
            let clean = await drain.value
            guard self?.displayChange != nil, !Task.isCancelled else { return }
            guard clean, policy.ownsConnection(), let current = policy.eligibility(),
                  !policy.replacement.stagesReplacement || (current.admitsVideo && current == selection) else {
                self?.completeChange(false, completion)
                return
            }
            // A clean release only stages the explicit choice. The viewer
            // still verifies the target or asks for physical confirmation.
            guard case let .independent(check) = policy.replacement else {
                if !desktop { self?.releasedSelection = selection }
                self?.completeChange(true, completion)
                return
            }
            let deadline = ContinuousClock.now + policy.budget
            self?.changeTimeout = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                self?.displayChange?.cancel()
                self?.changeTimeout = nil
                self?.completeChange(false, completion)
            }
            let restored = await check()
            guard !Task.isCancelled else { return }
            self?.completeChange(restored && ContinuousClock.now < deadline && policy.ownsConnection() &&
                                 policy.eligibility() != nil, completion)
        }
        return true
    }
    private func completeChange(_ clean: Bool, _ completion: (Bool) -> Void) {
        guard displayChange != nil else { return }
        changeTimeout?.cancel()
        changeTimeout = nil
        // The normal path invokes the viewer from the operation itself.
        // Only the timeout or an external stop should cancel that task.
        displayChange = nil
        completion(clean)
    }
    func viewChanged() {}
    // Desktop pinch zooms the local canvas. Only Standard's input-only
    // mode forwards magnification to the host.
    var nativeMagnificationSupported: Bool { false }
    var nativeScrollingSupported: Bool { composedTextReady && startup.confirmedDisplay?.preciseScroll == true }
    func beginMagnificationX(_ x: Int, y: Int) -> Bool { false }
    func changeMagnification(_ delta: Double) -> Bool { false }
    func endMagnification() {}
    func beginScrollX(_ x: Int, y: Int) -> Bool {
        guard nativeScrollingSupported, ordinaryControlInputAvailable, activeScroll == nil,
              x >= 0, x < startup.layout.width, y >= 0, y < startup.layout.height else { return false }
        let scroll = Scroll(x: UInt16(x), y: UInt16(y))
        guard enqueue([scroll.sample(.began)], group: scroll.group) else { return false }
        activeScroll = scroll
        return true
    }
    func changeScrollX(_ dx: Double, y dy: Double) -> Bool {
        guard let scroll = activeScroll else { return false }
        guard ordinaryControlInputAvailable, dx.isFinite, dy.isFinite, abs(dx) <= 2048, abs(dy) <= 2048,
              enqueue([scroll.sample(.changed, dx, dy)], group: scroll.group) else {
            cancelNativeGestures()
            return false
        }
        return true
    }
    func endScroll() {
        guard let scroll = activeScroll else { return }
        guard ordinaryControlInputAvailable, enqueue([scroll.sample(.ended)], group: scroll.group)
        else { return cancelNativeGestures() }
        activeScroll = nil
    }
    func cancelNativeGestures() {
        guard let scroll = activeScroll else { return }
        activeScroll = nil
        cancel(scroll.group)
        // An unsent begin requires no cleanup. For an in-flight begin,
        // inspect actual held state only after its local write returns.
        if writing === scroll.group || held.scroll?.group === scroll.group {
            _ = enqueue([], group: scroll.group)
        }
    }

    private typealias Event = PresentedInputEvent
    private final class Group: Sendable {
        let id = UUID().uuidString
        let valid = OSAllocatedUnfairLock(initialState: true)
    }
    private struct Scroll {
        let group: Group
        let x, y: UInt16
        init(group: Group = Group(), x: UInt16, y: UInt16) {
            self.group = group
            self.x = x
            self.y = y
        }
        func sample(_ phase: Event.Phase, _ dx: Double = 0, _ dy: Double = 0) -> Event {
            .scroll(phase, dx: dx, dy: dy, x: x, y: y)
        }
    }
    private var activeScroll: Scroll?
    private var writing: Group?
    private var queuedMask: UInt8 = 0
    private struct Batch {
        let epoch: OSAllocatedUnfairLock<Bool>
        let display: DesktopProtectedTransport.Display
        let group: Group?
        let motion: Bool
        let events: [Event]
        let completion: ((Bool) -> Void)?
    }
    private var queue: [Batch] = []
    private var writer: Task<Void, Never>?
    private var awaitingReplies = 0
    private var held = Held()

    var composedTextReady: Bool {
        running && !resizing && !inputOnly && !displayHandoffInputBlocked && !interrupted && !reviewing &&
            !startup.video.waitingForInlineFrame &&
            startup.inputDisplay(for: self) != nil
    }
    var ordinaryControlInputAvailable: Bool { reservation == nil && composedTextReady }
    @objc(performWithOrdinaryControlInputAtRevision:action:)
    func performWithOrdinaryControlInput(atRevision revision: UInt, action: () -> Void) -> Bool {
        guard ordinaryControlInputAvailable, revision == ordinaryControlInputRevision else { return false }
        action()
        return true
    }

    private func pointer(_ x: Int, _ y: Int, _ mask: Int) -> Event? {
        guard x >= 0, x < startup.layout.width, y >= 0, y < startup.layout.height,
              [0, 1, 2, 4, 8, 16].contains(mask) else { return nil }
        return .pointer(buttonMask: UInt8(mask), x: UInt16(x), y: UInt16(y))
    }
    func pointerX(_ x: Int, y: Int, mask: Int) {
        guard ordinaryControlInputAvailable, let event = pointer(x, y, mask) else { return }
        if !enqueue([event]) { invalidate() }
    }
    func tryClickX(_ x: Int, y: Int, mask: Int) -> Bool {
        guard ordinaryControlInputAvailable, [1, 2, 4].contains(mask),
              let press = pointer(x, y, mask), let release = pointer(x, y, 0) else { return false }
        return enqueue([press, release])
    }
    func key(_ key: UInt32, down: Bool) {
        guard key != 0, ordinaryControlInputAvailable else { return }
        if !enqueue([.key(downFlag: down, key: key)]) { invalidate() }
    }
    func keyEvents(_ events: [[AnyHashable: Any]]!) { _ = tryKeyEvents(events) }
    func tryKeyEvents(_ events: [[AnyHashable: Any]]!) -> Bool {
        ordinaryControlInputAvailable && keys(events)
    }
    func tryComposedTextEvents(_ events: [[AnyHashable: Any]]!, completion: ((Bool) -> Void)!) -> Bool {
        guard let completion, ordinaryControlInputAvailable else { return false }
        return keys(events, completion)
    }
    func beginControlSequence() -> String? {
        guard ordinaryControlInputAvailable, awaitingReplies == 0 else { return nil }
        reservation = Group()
        ordinaryControlInputRevision &+= 1
        barrier()
        return reservation?.id
    }
    func ownsControlSequence(_ identifier: String!) -> Bool {
        identifier != nil && reservation?.id == identifier && composedTextReady
    }
    func tryControlSequenceEvents(_ events: [[AnyHashable: Any]]!, identifier: String!,
                                  completion: ((Bool) -> Void)!) -> Bool {
        guard let completion, ownsControlSequence(identifier), let reservation else { return false }
        return keys(events, completion, group: reservation)
    }
    func endControlSequence(_ identifier: String!) {
        guard let identifier, reservation?.id == identifier else { return }
        reservation = nil
        ordinaryControlInputRevision &+= 1
        barrier()
    }
    func cancelControlSequence(_ identifier: String!) {
        guard let identifier, let reservation, reservation.id == identifier else { return }
        cancel(reservation)
        endControlSequence(identifier)
    }
    private func keys(_ values: [[AnyHashable: Any]]?, _ completion: ((Bool) -> Void)? = nil,
                      group: Group? = nil) -> Bool {
        guard let values, (1...Self.capacity).contains(values.count) else { return false }
        var events = [Event]()
        for pair in values {
            guard let key = pair["key"] as? UInt32, key != 0, let down = pair["down"] as? Bool else { return false }
            events.append(.key(downFlag: down, key: key))
        }
        return enqueue(events, completion, group: group)
    }

    // An empty batch is a barrier. Determine releases from successful writes
    // at its turn, including a write already in flight when input was revoked.
    private func barrier(_ completion: ((Bool) -> Void)? = nil) {
        // Seal the earlier prefix. A later recognizer cancellation must
        // not discard a scroll already accepted before a shortcut.
        activeScroll = nil
        localPointerInteractionActive = false
        queuedMask = 0
        if !enqueue([], completion) { completion?(false) }
    }
    private func enqueue(_ events: [Event], _ completion: ((Bool) -> Void)? = nil,
                         group: Group? = nil) -> Bool {
        guard !retired, let display = startup.inputDisplay(for: self, releasing: events.isEmpty) else { return false }
        var mask = queuedMask
        var motion = false
        if case let .pointer(next, _, _) = events.last {
            startup.cursorClock.advance()
            motion = events.count == 1 && next == queuedMask && next <= 1
            mask = next
        }
        let batch = Batch(epoch: epoch, display: display, group: group, motion: motion,
                          events: events, completion: completion)
        if let last = queue.last, last.display == display, last.completion == nil, completion == nil {
            if last.events.isEmpty && events.isEmpty && last.group == nil { return true }
            if motion && last.motion {
                queue[queue.count - 1] = batch
                return true
            }
        }
        // Derive occupancy from the queue. Cleanup markers never consume
        // user capacity or prevent the release of keys at the limit.
        guard events.isEmpty || queue.reduce(0, { $0 + $1.events.count }) <= Self.capacity - events.count
        else { return false }
        queuedMask = mask
        if group != nil && events.isEmpty { queue.insert(batch, at: 0) }
        else { queue.append(batch) }
        if completion != nil { awaitingReplies += 1 }
        if writer == nil { writer = Task { await drain() } }
        return true
    }
    private struct Held {
        var keys = [UInt32]()
        var pointer: Event?
        var scroll: Scroll?

        mutating func apply(_ events: [Event], group: Group?) throws {
            for event in events {
                switch event {
                case let .key(down, key):
                    keys.removeAll { $0 == key }
                    if down { keys.append(key) }
                case let .pointer(mask, x, y):
                    pointer = mask == 0 ? nil : .pointer(buttonMask: 0, x: x, y: y)
                case let .scroll(.began, _, _, x, y):
                    guard let group, scroll == nil else { throw CancellationError() }
                    scroll = Scroll(group: group, x: x, y: y)
                case let .scroll(phase, _, _, x, y):
                    guard let active = scroll, active.x == x, active.y == y,
                          active.group === group || (phase == .ended && group == nil)
                    else { throw CancellationError() }
                    if phase == .ended { scroll = nil }
                }
            }
            // Always leave room for a complete release in one record.
            let count = keys.count + (pointer == nil ? 0 : 1) + (scroll == nil ? 0 : 1)
            guard count <= DesktopProtectedSession.capacity else { throw CancellationError() }
        }
        func releases(for group: Group?) -> [Event] {
            var events = [Event]()
            if let scroll, group == nil || scroll.group === group { events.append(scroll.sample(.ended)) }
            guard group == nil else { return events }
            if let pointer { events.append(pointer) }
            events += keys.reversed().map { .key(downFlag: false, key: $0) }
            return events
        }
    }
    private func drain() async {
        defer { writer = nil }
        while !queue.isEmpty {
            let batch = queue.removeFirst()
            let release = batch.events.isEmpty
            let events = release ? held.releases(for: batch.group) : batch.events
            let validEpoch: @Sendable () -> Bool = { [epoch = batch.epoch, group = batch.group] in
                epoch.withLock { $0 } && (release || group?.valid.withLock { $0 } != false)
            }
            let valid: DesktopProtectedTransport.Current = { [weak self] in
                guard let self, !self.retired, validEpoch() else { return false }
                return release || self.composedTextReady
            }
            var written = false
            do {
                if !events.isEmpty {
                    var nextHeld = held
                    try nextHeld.apply(events, group: batch.group)
                    writing = batch.group
                    defer { writing = nil }
                    try await startup.write(events, from: self, display: batch.display,
                                            releasing: release, validEpoch: validEpoch, admitted: valid)
                    if !retired { held = nextHeld }
                }
                written = valid() && startup.inputDisplay(for: self, releasing: release) == batch.display
            } catch {
                // A latched decoder failure owns protected display release.
                // A rejected queued event must not race it to close control.
                if !retired && validEpoch() && !startup.decoderFailed {
                    // No further writes are safe after an ambiguous write.
                    if startup.committed, backgroundDrain == nil, stopDrain == nil {
                        presentedSessionEnded()
                    } else { stop(releaseInput: false) }
                }
            }
            if let completion = batch.completion {
                awaitingReplies -= 1
                completion(written)
            }
        }
    }
    private func cancel(_ group: Group) {
        group.valid.withLock { $0 = false }
        let dropped = queue.filter { $0.group === group }.compactMap(\.completion)
        queue.removeAll { $0.group === group }
        decline(dropped)
    }
    private func decline(_ replies: [(Bool) -> Void]) {
        awaitingReplies -= replies.count
        if !replies.isEmpty { Task { @MainActor in replies.forEach { $0(false) } } }
    }
    private func invalidate(_ completion: ((Bool) -> Void)? = nil) {
        startup.cursorClock.advance()
        reservation = nil
        activeScroll = nil
        ordinaryControlInputRevision &+= 1
        epoch.withLock { $0 = false }
        epoch = OSAllocatedUnfairLock(initialState: true)
        localPointerInteractionActive = false
        let dropped = queue.compactMap(\.completion)
        queue.removeAll()
        decline(dropped)
        if !retired { barrier(completion) }
    }
    func suspendInputForVideoLoss() {
        // Invalidate queued actions and drain held keys/buttons through the
        // original display. The transport owns the fence until presentation.
        guard running, startup.phase == .active, !resizing, !displayHandoffInputBlocked,
              !interrupted, !reviewing else { return }
        invalidate()
    }
    func suspendInput(forReview completion: (() -> Void)!) -> Bool {
        guard let completion, composedTextReady else { return false }
        reviewing = true
        presentationMetrics?.finish(.review)
        invalidate { if $0 { completion() } }
        return true
    }
    func resumeInputAfterReview() { reviewing = false }
    func suspendInputForInterruption() {
        guard !interrupted else { return }
        interrupted = true
        presentationMetrics?.finish(.interruption)
        invalidate()
        // A later foreground notification must never revive an interrupted
        // confirmation, even if it arrives before the next media callback.
        if resizing {
            reserveDisplayRelease()
            startup.fail(.cancelled)
        }
    }
    func resumeInputAfterInterruption() { interrupted = false }
    func joinInput() async { await writer?.value }
    func reserveDisplayRelease() {
        guard recoveryPolicy?.ownsConnection() == true else { return }
        startup.reserveDisplayRelease(from: self, interruptingResize: resizing)
    }

    /// After the first frame, an unexpected end goes to normal recovery.
    /// A deliberate pause, stop or owner change has its own completion.
    func observePresentedEnd() {
        startup.returnEnded = { [weak self] in self?.presentedSessionEnded() }
    }
    func endStalledPresentation() {
        guard canObserveLossPresentation, startup.video.waitingForRedraw else { return }
        reserveDisplayRelease()
        presentedSessionEnded()
    }
    private func presentedSessionEnded() {
        guard backgroundDrain == nil, stopDrain == nil else { return }
        let stage = resizing ? videoChangeFailureStage : 142
        stop(releaseInput: false)
        Task { [weak self] in
            guard let self else { return }
            await stopDrain?.value
            guard videoSurfaceHandler != nil, recoveryPolicy?.ownsConnection() == true else { return }
            stateHandler?("Disconnected", ["failureStage": stage])
        }
    }
    func retire() {
        guard !retired else { return }
        retired = true
        presentationMetrics?.finish(.retired)
        startup.cursorClock.retire()
        cursor = DesktopProtectedCursor()
        invalidate()
        held = Held()
    }
    func stop() { stop(releaseInput: true) }

    private func stop(releaseInput: Bool) {
        guard stopDrain == nil else { return }
        // Explicit End must clear the last desktop image before joining the
        // input, display release or transport tasks, even while backgrounded.
        startup.video.stopPictureInPicture()
        if releaseInput && !retired && backgroundDrain == nil && pendingReturn == nil {
            reserveDisplayRelease()
        }
        resizing = false
        releasedSelection = nil
        changeTimeout?.cancel()
        changeTimeout = nil
        displayChange?.cancel()
        displayChange = nil
        if let pendingReturn { pendingReturn.cancel(); return }
        returnRequested = true
        if releaseInput && !retired && backgroundDrain == nil {
            if startup.inputDisplay(for: self, releasing: true) != nil {
                interrupted = true
                invalidate()
            } else {
                retire()
            }
        } else if backgroundDrain == nil {
            retire()
        }
        let deadline = ContinuousClock.now + .milliseconds(250)
        stopDrain = Task { [self] in
            if writer != nil {
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard let self, self.writer != nil else { return }
                    self.writer?.cancel()
                    self.startup.cancelStalledExit(from: self)
                }
                await joinInput()
                timeout.cancel()
            }
            // A display switch may already own the protected wake and close.
            _ = await backgroundDrain?.value
            retire()
            await startup.joinControl()
            startup.fail(.cancelled)
            await startup.video.join()
        }
    }
    func willPauseVideo() {
        startup.beginPause(self)
        suspendInputForInterruption()
    }
    func pause(completion: (() -> Void)!) {
        pause(completion: completion, resizing: !startup.layout.mirror && recoveryPolicy?.replacement.stagesReplacement == true)
    }
    private func pause(completion: (() -> Void)?, resizing: Bool) {
        if let pendingReturn {
            // Do not let the viewer tear down SSH ahead of the protected
            // wake. Input cleanup has its own, shorter background budget.
            pendingReturn.interrupt()
            Task { await joinInput(); completion?() }
            return
        }
        guard backgroundDrain == nil else {
            Task { await joinInput(); completion?() }
            return
        }
        suspendInputForInterruption()
        startup.video.retire()
        backgroundDrain = Task {
            await joinInput()
            completion?()
            return await startup.finishPause(self, resizing: resizing)
        }
    }
    func replace(in viewer: CompanionVNCViewer, username: String, password: String) {
        guard viewer.session === self else { return }
        guard !returnRequested else {
            if pendingReturn == nil { viewer.showConnectionFailureStage(102) }
            return
        }
        returnRequested = true
        guard let recoveryPolicy, let backgroundDrain, username.utf8.elementsEqual(startup.owner.account.utf8),
              !password.isEmpty else {
            stateHandler?("Disconnected", ["failureStage": 102])
            return
        }
        let recovery = DesktopProtectedRecovery(viewer: viewer, session: self, policy: recoveryPolicy)
        pendingReturn = recovery
        recovery.begin(after: backgroundDrain, password: password)
    }
    // The old transport cannot resume. Only replace(in:username:password:)
    // may return a fresh protected presentation to this viewer.
    func resume() {}
}
#endif
