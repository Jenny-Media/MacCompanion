#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
@preconcurrency import NIO
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
import RFBTransport
#endif

/// One coordinator-owned attempt. This policy consumes evidence from a
/// transport and a presenter. It cannot establish cryptographic proof itself.
@MainActor final class HighPerformanceStartup {
    struct Owner: Equatable {
        let parent, mac, attempt: UUID
        let account: String

        static func == (lhs: Owner, rhs: Owner) -> Bool {
            lhs.parent == rhs.parent && lhs.mac == rhs.mac && lhs.attempt == rhs.attempt &&
                lhs.account.utf8.elementsEqual(rhs.account.utf8)
        }
    }

    typealias Layout = HighPerformanceLayout

    struct Presentation {
        let attempt, generation: UUID
        let layout: Layout
        let attached, complete, displayed: Bool
    }

    enum Phase: Equatable {
        case idle, querying(UUID), connecting, comparing, login, verifying, configuring, waiting, active
        case retiring(UUID), openingStandard(UUID), standard, recovering, stopped
    }

    enum Failure {
        case refused, udpUnavailable, exactGeometryUnavailable, decoderUnavailable
        case trust, login, forwarding, ambiguousSession, integrity, malformed, unknown, cancelled, lostAccess
    }

    enum Resource: CaseIterable { case channel, tcp, udp, renderer, display, input, timers }
    enum Control { case verifiedCurrent, unconfirmed }
    enum Authentication { case existingDesktop, denied, requiresChoice }

    let owner: Owner
    let route: HighPerformanceRoute
    private(set) lazy var video = HighPerformanceVideo(startup: self)
    // screensharingd ignores pointer motion for about two seconds after
    // setting the initial cursor on a physical desktop. Count setup and
    // decoding toward that window. Never retain user input for replay.
    private static let mirrorInputWindow: Duration = .seconds(2)
    private(set) var mirrorInputReadyAt: ContinuousClock.Instant?
    private(set) var generation = UUID()
    private(set) var phase = Phase.idle {
        didSet {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            if phase == .stopped || phase == .recovering, let ended = returnEnded {
                returnEnded = nil
                Task { @MainActor in ended() }
            }
#endif
            if (oldValue == .waiting || oldValue == .active) && phase != .active {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                // A live change retires the old picture, but keeps the
                // same session behind its input fence until presentation.
                if phase != .waiting || liveResize == nil { retireInput() }
#endif
                video.retire()
            }
        }
    }
    private(set) var layout: Layout
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    private(set) var mirrorGreetingRetries: [Duration] = []
#endif
    private(set) var committed = false
    private let currentOwner: () -> Owner?
    private var reference: DesktopPublicKey?
    private var comparison: DesktopKeyComparison?
    private weak var stream: AnyObject?
    private var canUseStandard = false
    private var protectedReturn = false
    private var mediaDeadline: ContinuousClock.Instant?
    private var retiringGeneration: UUID?
    private weak var verifiedParent: DesktopSSHSession?
    private var control: DesktopControlStream?
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    weak var metrics: DesktopLaunchMetrics?
    private(set) var rejectedStep: TransportSession.RejectedStep?
    private var transport: DesktopProtectedTransport?
    private var pendingHandoff: MediaHandoff?
    private var mediaTimeout: Task<Void, Never>?
    private var captureTimeout: Task<Void, Never>?
    private(set) var coveredCapture = false
    private(set) var confirmedDisplay: DesktopProtectedTransport.Display?
    private var displayBinding: Task<Void, Never>?
    private(set) var receiverInstalled = false
    private var needsProtectedCleanup = false
    @MainActor private final class LiveResize {
        let target: Layout
        let current: DesktopProtectedTransport.Current
        let completion: (Bool) -> Void
        var retiring = false
        init(_ target: Layout, current: @escaping DesktopProtectedTransport.Current,
             completion: @escaping (Bool) -> Void) {
            self.target = target
            self.current = current
            self.completion = completion
        }
    }
    private var liveResize: LiveResize?
    /// Transient counters for the verified first media exchange only.
    var initialAudio: (packets: UInt64, wireBytes: UInt64)? {
        get async {
            guard let engine = transport, phase == .waiting, authorized,
                  !coveredCapture, !receivedVideo, mediaDeadline != nil else { return nil }
            let result = await engine.initialAudio
            guard transport === engine, phase == .waiting, authorized,
                  !coveredCapture, !receivedVideo, mediaDeadline != nil else { return nil }
            return result
        }
    }
#if targetEnvironment(simulator)
    private var loopbackSocket: ((SocketAddress, Int) throws -> DesktopMediaSocket)?
    var beforeLoopbackBind: ((DesktopControlStream) async throws -> Void)?
    var firstCreationFailure: OSStatus?
    var pictureForTesting: DesktopProtectedPicture? { transport?.pictureForTesting }
#endif
#endif
    private var transferredPorts: Set<Int> = []
    private(set) var receivedVideo = false
    private var presentationDeadline: ContinuousClock.Instant?

    var awaitingPresentation: Bool {
        phase == .waiting && receivedVideo && !decoderFailed &&
            presentationDeadline.map { ContinuousClock.now < $0 } == true
    }
    private var presentationBudget: Duration = .zero

    init(owner: Owner, route: HighPerformanceRoute, currentOwner: @escaping () -> Owner?) {
        self.owner = owner
        self.route = route
        self.layout = route.initialLayout
        self.currentOwner = currentOwner
    }

    enum Launch {
        case standard(DirectDesktopSSHTunnel)
        case highPerformance(HighPerformanceStartup)
    }

    /// Only an explicitly confirmed size change can wait for a restarting
    /// Screen Sharing listener. This budget belongs to one SSH parent.
    struct VirtualResize {
        static let settle: Duration = .seconds(1)
        static let greetingDelays: [Duration] = [.seconds(1), .seconds(2)]
        let didForward: () -> Void
    }

    /// Decide before consuming the initial stream. On any thrown error
    /// the caller retains the SSH parent and performs terminal teardown.
    static func prepare(child: DirectDesktopSSHTunnel, owner: Owner, layout: Layout?,
                        conditions: HighPerformanceRoute.Eligibility, deadline: ContinuousClock.Instant,
                        resize: VirtualResize? = nil,
                        beforeQuery: () -> Void = {}, portsBusy: () -> Void = {},
                        isCurrent: @escaping () -> Bool) async throws -> Launch {
        let selection = HighPerformanceRoute.select(verifiedPeer: child.session.peer,
            screenPort: child.session.screenSharingPort, conditions: conditions, layout: layout)
        if case .attempt(let route) = selection {
            guard try DesktopMediaSocket.hasLocalCapacity(for: route.peer) else {
                portsBusy()
                return try await prepare(child: child, owner: owner, selection: .standard,
                                         deadline: deadline, isCurrent: isCurrent)
            }
            beforeQuery()
        }
        return try await prepare(child: child, owner: owner, selection: selection,
                                 deadline: deadline, resize: resize, isCurrent: isCurrent)
    }

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    static func prepareLoopbackTest(child: DirectDesktopSSHTunnel, owner: Owner, layout: Layout,
                                    make: @escaping (SocketAddress, Int) throws -> DesktopMediaSocket,
                                    resize: VirtualResize? = nil,
                                    isCurrent: @escaping () -> Bool) async throws -> HighPerformanceStartup {
        guard let route = HighPerformanceRoute.testLoopback(peer: child.session.peer,
            screenPort: child.session.screenSharingPort, layout: layout),
              case let .highPerformance(start) = try await prepare(child: child, owner: owner,
                selection: .attempt(route), deadline: .now + .seconds(5), resize: resize, isCurrent: isCurrent)
        else { throw CancellationError() }
        start.loopbackSocket = make
        return start
    }
#endif

    private static func prepare(child: DirectDesktopSSHTunnel, owner: Owner,
                                selection: HighPerformanceRoute.Selection, deadline: ContinuousClock.Instant,
                                resize: VirtualResize? = nil,
                                protectedReturn: Bool = false,
                                isCurrent: @escaping () -> Bool) async throws -> Launch {
        let parent = child.session
        let live: () -> Owner? = { [weak parent] in
            guard let parent, parent.isActive, isCurrent(), parent.id == owner.parent,
                  parent.macID == owner.mac, parent.account.utf8.elementsEqual(owner.account.utf8)
            else { return nil }
            return owner
        }
        try Task.checkCancellation()
        guard live() != nil else { throw CancellationError() }
        // The Mac can close the greeting while the renderer is being built.
        // Only a resize reference reader can inspect a retired channel.
        if !child.remote.isActive || !child.bridge.isActive {
            guard case .attempt = selection, resize != nil else { throw CancellationError() }
        }
        switch selection {
        case .stop: throw DesktopKeyFailure.transport
        case .standard: return .standard(child)
        case .attempt(let route):
            let start = HighPerformanceStartup(owner: owner, route: route, currentOwner: live)
            start.protectedReturn = protectedReturn
            guard let token = start.beginQuery() else { throw CancellationError() }
            let reply = try await reference(child, owner: owner, deadline: deadline, resize: resize,
                                            isCurrent: { live() != nil })
            start.finishQuery(token, reply: reply)
            guard start.phase != .stopped else { throw CancellationError() }
            start.verifiedParent = parent
            return .highPerformance(start)
        }
    }

    private static func reference(_ first: DirectDesktopSSHTunnel, owner: Owner,
                                  deadline: ContinuousClock.Instant, resize: VirtualResize?,
                                  isCurrent: () -> Bool) async throws -> DesktopKeyReply {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if let resize {
            var child = first
            var delays = VirtualResize.greetingDelays.makeIterator()
            while true {
                do {
                    guard child.remote.isActive, child.bridge.isActive else { throw DesktopKeyFailure.transport }
                    return try await ScreenSharingKeyQuery.read(child, until: deadline)
                } catch DesktopKeyFailure.transport {
                    // Join even if EOF beat the reader. Only a clean peer EOF
                    // before security negotiation can authorize another greeting.
                    let clean = await child.retiredAtGreeting()
                    guard !Task.isCancelled, isCurrent() else { throw CancellationError() }
                    guard clean, let delay = delays.next(), ContinuousClock.now + delay < deadline else {
                        throw DesktopKeyFailure.transport
                    }
                    try await Task.sleep(for: delay)
                    try await withReplacement(on: first.session, owner: owner, forResizeGreeting: true, isCurrent: {
                        isCurrent() && ContinuousClock.now < deadline
                    }) { next in
                        child = next
                        resize.didForward()
                        return true
                    }
                }
            }
        }
#endif
        return try await ScreenSharingKeyQuery.read(first, until: deadline)
    }

    private var authorized: Bool { !Task.isCancelled && currentOwner() == owner }

    var decoderFailed: Bool {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        transport?.terminalFailure == true
#else
        false
#endif
    }

    // Receiver retirement precedes the asynchronous disconnect callback.
    // A Metal receipt already queued on the main actor must lose authority too.
    private var presentationAllowed: Bool {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if transport?.pictureRevoked == true { return false }
        if let liveResize, liveResize.retiring || !liveResize.current() { return false }
#endif
        return !decoderFailed
    }

    var policyAllowsInput: Bool {
        guard phase == .active, presentationAllowed else { return false }
        guard authorized, stream != nil else { stop(); return false }
        return true
    }

    private var videoInputBlocked: Bool {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        video.waitingForRedraw || transport?.videoInputBlocked == true
#else
        false
#endif
    }

    var admitsInput: Bool { policyAllowsInput && !videoInputBlocked && video.isVisible }

    func acceptsVideo(_ source: HighPerformanceVideo.Source) -> Bool {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        guard !coveredCapture, presentationAllowed else { return false }
#endif
        guard phase == .waiting || phase == .active, source.attempt == owner.attempt,
              source.generation == generation, source.layout == layout else { return false }
        guard authorized, stream != nil else { stop(); return false }
        return true
    }

    // Reserve the attempt before awaiting the SSH child. A second completion
    // cannot install or consume another attempt's reference.
    func beginQuery() -> UUID? {
        guard phase == .idle else { return nil }
        guard authorized else { stop(); return nil }
        let query = UUID()
        phase = .querying(query)
        return query
    }

    func finishQuery(_ query: UUID, reply: DesktopKeyReply) {
        guard phase == .querying(query) else { return }
        guard authorized else { return stop() }
        switch reply {
        case .standardOnly:
            canUseStandard = true
            retireForStandard()
        case let .key(key, standard):
            reference = key
            canUseStandard = standard
            phase = .connecting
        }
    }

    func connected(_ connection: AnyObject, actual: SocketAddress) {
        guard phase == .connecting else { return }
        guard authorized, route.matchesControl(actual), let key = reference else { return stop() }
        reference = nil
        comparison = DesktopKeyComparison(reference: key, stream: connection)
        stream = connection
        phase = .comparing
    }

    /// Reserve the one direct transport before suspension. Only prepare()
    /// supplies a live owner after joining the key query's forwarded child.
    func openControl(until deadline: ContinuousClock.Instant, operationBudget: Duration) async throws -> DesktopControlStream {
        guard phase == .connecting, control == nil else { throw DesktopControlStream.Failure.consumed }
        guard authorized, let parent = verifiedParent, parent.peer == route.peer,
              parent.screenSharingPort == route.screenPort else {
            stop()
            throw CancellationError()
        }
        let direct = DesktopControlStream(parent: parent, until: deadline, operationBudget: operationBudget) { [weak self] in
            self?.fail(.lostAccess)
        }
        control = direct
        do {
            let peer = try await direct.connect()
            guard phase == .connecting, authorized, control === direct, route.matchesControl(peer) else {
                throw CancellationError()
            }
            connected(direct, actual: peer)
            guard phase == .comparing else { throw CancellationError() }
            return direct
        } catch {
            if control === direct, phase == .connecting {
                if error as? DesktopControlStream.Failure == .refused {
                    fail(.refused)
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                    if case .retiring = phase { metrics?.fallback(.connectionRefused) }
#endif
                } else { stop() }
            }
            await direct.close()
            throw error
        }
    }

    /// The caller must submit the current control proof from this same
    /// transport. A successful TCP handshake never extends the deadline.
    func confirmProtectedControl(_ proof: Control, on direct: DesktopControlStream, generation: UUID) async throws {
        guard self.generation == generation, phase == .verifying, control === direct,
              stream === direct, authorized else { throw CancellationError() }
        guard proof == .verifiedCurrent else { stop(); throw CancellationError() }
        do {
            try await direct.protectedControlConfirmed()
            guard self.generation == generation, phase == .verifying, control === direct,
                  stream === direct, authorized else { throw CancellationError() }
            confirmControl(proof, on: direct, generation: generation)
            guard phase == .configuring else { throw CancellationError() }
        } catch {
            if self.generation == generation, control === direct { stop() }
            throw error
        }
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    struct ViewerTarget {
        weak var viewer: CompanionVNCViewer?
        weak var session: (any CompanionDesktopVideoSession)?
        let first: () -> Void

        @MainActor var attached: Bool {
            guard let viewer, let session else { return false }
            return viewer.session === session && session.running
        }
    }

    private weak var inputOwner: DesktopProtectedSession?
    private weak var pendingViewerSession: DesktopProtectedSession?
    private weak var releaseOwner: DesktopProtectedSession?
    private var pauseComplete = false
    var returnEnded: (() -> Void)?
    private var returnRelease: DesktopProtectedTransport.Display?

    // A failed return must lose admission immediately. Preserve only the
    // identity of this connection's confirmed display for its close path.
    func requestReturnRelease(from session: DesktopProtectedSession) {
        guard protectedReturn, !committed, phase == .waiting, inputOwner === session,
              let display = confirmedDisplay, layout == display.layout else { return }
        returnRelease = display
    }

    private var exitRelease: DesktopProtectedTransport.Display?

    /// A coordinator can invalidate the connection before the async close
    /// starts. Preserve only cleanup on its own protected stream.
    func reserveDisplayRelease(from session: DesktopProtectedSession, interruptingResize: Bool) {
        if phase == .waiting, !layout.mirror, pendingViewerSession === session,
           coveredCapture || confirmedDisplay != nil, verifiedParent?.isActive == true {
            transport?.reserveVirtualExit()
        }
        guard phase == .waiting || phase == .active, inputOwner === session,
              let display = confirmedDisplay, display.layout == layout,
              verifiedParent?.isActive == true else { return }
        // The input drain starts before changeLayout moves to .waiting.
        // Cancellation must leave the original control stream open for
        // disconnect even though it immediately revokes the active display.
        if interruptingResize, phase == .active, committed, !layout.mirror {
            transport?.reserveVirtualExit()
        }
        returnRelease = display
        if phase == .active, committed, authorized, receiverInstalled, presentationAllowed,
           video.ownsPresentedSurface(session, enteringBackground: true) {
            exitRelease = display
        }
    }
    func cancelStalledExit(from session: DesktopProtectedSession) {
        guard inputOwner === session, session.stopDrain != nil else { return }
        exitRelease = nil
        control?.cancel()
    }
    let cursorClock = DesktopCursorClock()
    private var inputDrain: Task<Void, Never>?

    var completedPictures: UInt64 { transport?.completedPictures ?? 0 }

    func refreshInlinePicture(from session: DesktopProtectedSession) async {
        guard !Task.isCancelled, inputOwner === session, phase == .active, committed,
              video.waitingForInlineFrame, session.canObserveLossPresentation, authorized else { return }
        await transport?.refreshInlinePicture()
    }

    func presentedVideo(_ update: UInt64, from session: DesktopProtectedSession) {
        guard videoInputBlocked, inputOwner === session, phase == .active,
              session.canObserveLossPresentation else { return }
        transport?.presentedVideo(update)
    }

    func inputDisplay(for session: DesktopProtectedSession, releasing: Bool = false) -> DesktopProtectedTransport.Display? {
        guard inputOwner === session, receiverInstalled, let display = confirmedDisplay,
              display.layout == layout, transport != nil, phase == .active, presentationAllowed else { return nil }
        // An exit can outlive the coordinator generation. Only the original
        // display's release barrier may finish on the still-live SSH parent.
        if let exitRelease {
            return releasing && exitRelease == display && verifiedParent?.isActive == true ? display : nil
        }
        guard policyAllowsInput, releasing || (releaseOwner == nil && !videoInputBlocked),
              releasing ? (releaseOwner === session || video.ownsPresentedSurface(session)) : video.isVisible
        else { return nil }
        return display
    }

    func beginPause(_ session: DesktopProtectedSession) {
        guard inputOwner === session, phase == .active, committed, receiverInstalled,
              video.ownsPresentedSurface(session, enteringBackground: true),
              let display = confirmedDisplay, let transport else { return }
        if let rejection = transport.beginPause(display) {
            failedReleaseCheck = rejection
            releaseFailureStage = 131
            return
        }
        releaseOwner = session
    }

    private(set) var releaseFailureStage: Int?
    private(set) var failedReleaseCheck: DesktopProtectedTransport.ReleaseCheck?
    private(set) var decoderFailedDuringRelease = false

    /// The control epoch and original viewer stay attached. A fresh layout
    /// identity fences old receipts even if a later change returns to the
    /// exact same pixel size.
    func resizeVirtualDisplay(_ target: Layout, renderer: HighPerformanceVideo.Renderer,
                              from session: DesktopProtectedSession, until deadline: ContinuousClock.Instant,
                              current: @escaping DesktopProtectedTransport.Current,
                              completion: @escaping (Bool) -> Void) async {
        guard liveResize == nil, committed, let engine = transport, let previous = confirmedDisplay,
              !previous.layout.mirror, !target.matchesTarget(previous.layout), target.fitsFixedProfile,
              current(), inputDisplay(for: session) == previous, ContinuousClock.now < deadline
        else { return fail(.cancelled) }
        let change = LiveResize(target, current: current, completion: completion)
        liveResize = change
        guard changeLayout(target, now: .now) else { return fail(.cancelled) }
        receiverInstalled = false
        confirmedDisplay = nil
        coveredCapture = true
        presentationDeadline = deadline
        captureTimeout?.cancel()
        captureTimeout = Task { [weak self, weak change] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, let change, self.liveResize === change, !Task.isCancelled else { return }
            self.captureTimeout = nil
            await self.recoverResize(change, unavailable: nil)
        }
        await video.join()
        guard liveResize === change, !change.retiring else { return }
        guard current(), authorized, phase == .waiting, video.drained,
              transport === engine, ContinuousClock.now < deadline else { return fail(.cancelled) }
        video.reservedRenderer = renderer
        do { try await engine.resize(target, replacing: previous) }
        catch {
            if liveResize === change, !change.retiring { fail(.integrity) }
        }
    }

    private func finishResizeIfPresented() {
        guard let change = liveResize, !change.retiring, phase == .active, receiverInstalled else { return }
        guard change.current(), authorized, video.isVisible, change.target.matchesTarget(layout),
              confirmedDisplay?.layout == layout else { return fail(.cancelled) }
        captureTimeout?.cancel()
        captureTimeout = nil
        liveResize = nil
        change.completion(true)
    }

    /// A timeout can initiate cleanup, but cannot authorize a reconnect.
    /// Require a verified release on the original control stream first.
    private func recoverResize(_ change: LiveResize, unavailable: DesktopProtectedTransport.Unavailable?) async {
        guard liveResize === change, !change.retiring else { return }
        guard change.current(), authorized, let engine = transport,
              phase == .waiting, !engine.terminalFailure else { return fail(.cancelled) }
        change.retiring = true
        captureTimeout?.cancel()
        captureTimeout = nil
        presentationDeadline = nil
        let clean: Bool
        if let unavailable {
            clean = await engine.retireIfUnavailable(unavailable)
        } else {
            clean = await engine.retireResize(change.target)
        }
        guard liveResize === change else { return }
        if !clean { (releaseFailureStage, failedReleaseCheck) = await engine.releaseFailure }
        guard liveResize === change, clean, change.current(), authorized, transport === engine
        else { return fail(.cancelled) }
        video.retire()
        await joinControl()
        await video.join()
        guard liveResize === change else { return }
        guard video.drained, phase == .waiting, authorized, change.current() else { return fail(.cancelled) }
        returnEnded = nil
        seal()
        phase = .recovering
        change.completion(false)
    }

    /// Called after the release barrier. No fresh input, decoder callbacks
    /// or saved frames may outlive the attachment that authorized release.
    func finishPause(_ session: DesktopProtectedSession, resizing: Bool) async -> Bool {
        let epoch = generation
        var clean = false
        if phase == .active, committed, authorized, releaseOwner === session, inputOwner === session,
           let engine = transport, let display = confirmedDisplay {
            retireInput()
            clean = await engine.retirePresented(display, resizing: resizing)
            decoderFailedDuringRelease = engine.decoderFailedDuringRelease
            if !clean { (releaseFailureStage, failedReleaseCheck) = await engine.releaseFailure }
        }
        await joinControl()
        await video.join()
        guard clean, generation == epoch, phase == .active, video.drained, authorized else {
            fail(.cancelled)
            return false
        }
        seal()
        phase = .recovering
        pauseComplete = true
        return true
    }

    struct ReturnParentClosed: Error {}

    /// A resumed viewer always consumes another verified child. It cannot
    /// inherit a previous public key or use an ordinary connection fallback.
    func prepareReturn(conditions: HighPerformanceRoute.Eligibility, until deadline: ContinuousClock.Instant,
                       current: @escaping () -> Bool) async throws -> HighPerformanceStartup {
        guard phase == .recovering, pauseComplete, committed, video.drained, transport == nil, control == nil,
              let parent = verifiedParent, parent.peer == route.peer, parent.screenSharingPort == route.screenPort,
              conditions.admitsVideo, current()
        else { throw CancellationError() }
        pauseComplete = false
        let next = Owner(parent: parent.id, mac: owner.mac, attempt: UUID(), account: owner.account)
        let target = layout.mirror ? Layout.pendingMirror() :
            Layout(id: UUID(), width: layout.width, height: layout.height, scale: layout.scale, landscape: layout.landscape)
        var selection = HighPerformanceRoute.select(verifiedPeer: parent.peer, screenPort: parent.screenSharingPort,
                                                   conditions: conditions, layout: target)
#if targetEnvironment(simulator)
        if loopbackSocket != nil, let test = HighPerformanceRoute.testLoopback(peer: parent.peer,
                screenPort: parent.screenSharingPort, layout: target) { selection = .attempt(test) }
#endif
        guard case .attempt = selection else { throw CancellationError() }
        var forwarded: DirectDesktopSSHTunnel?
        do {
            try await Self.withReplacement(on: parent, owner: owner, isCurrent: current) {
                forwarded = $0
                return true
            }
        } catch DesktopSSHFailure.closedBeforeForward {
            // Only the atomic reservation check can distinguish a lost idle
            // channel from a forward that may already have reached the Mac.
            throw ReturnParentClosed()
        }
        guard let child = forwarded else { throw CancellationError() }
        do {
            guard case let .highPerformance(start) = try await Self.prepare(child: child, owner: next,
                selection: selection, deadline: deadline, protectedReturn: true, isCurrent: current),
                start.phase == .connecting, current() else { throw CancellationError() }
#if targetEnvironment(simulator)
            start.loopbackSocket = loopbackSocket
#endif
            return start
        } catch {
            _ = await child.closeStream()
            throw error
        }
    }

    func write(_ events: [PresentedInputEvent], from session: DesktopProtectedSession,
               display: DesktopProtectedTransport.Display, releasing: Bool,
               validEpoch: @escaping @Sendable () -> Bool,
               admitted: @escaping DesktopProtectedTransport.Current) async throws {
        if releasing {
            for event in events {
                switch event {
                case .key(false, _), .pointer(0, _, _), .scroll(.ended, 0, 0, _, _): break
                default: throw CancellationError()
                }
            }
        }
        guard let engine = transport, inputDisplay(for: session, releasing: releasing) == display
        else { throw CancellationError() }
        let epoch = generation
        try await engine.write(events, for: display, exitRelease: releasing && exitRelease == display,
                               validEpoch: validEpoch) { [weak self, weak session] in
            guard let self, let session, self.generation == epoch, self.transport === engine,
                  self.inputDisplay(for: session, releasing: releasing) == display else { return false }
            return admitted()
        }
    }

    private func retireInput() {
        exitRelease = nil
        releaseOwner = nil
        guard let previous = inputOwner else { return }
        inputOwner = nil
        previous.retire()
        inputDrain = Task { await previous.joinInput() }
    }

    struct MediaHandoff {
        let confirmCleanup: @MainActor () async -> Set<Resource>
        let takeStandard: @MainActor (DirectDesktopSSHTunnel) -> Void
    }

    /// The QA build supplies no UI route to this entry point. Only the
    /// authenticated parent from prepare() may own the engine and its ports.
    func connectProtected(password: String, until deadline: ContinuousClock.Instant,
                          operationBudget: Duration, mediaBudget: Duration, presentationBudget: Duration,
                          audioLeadGrace: Duration = .zero,
                          presenting target: ViewerTarget? = nil,
                          onMediaUnavailable handoff: MediaHandoff? = nil) async throws {
        guard phase == .connecting, transport == nil, control == nil,
              handoff == nil || target?.attached == true,
              let parent = verifiedParent, mediaBudget > .zero, presentationBudget > .zero
        else { throw CancellationError() }
        let epoch = generation
        let direct = try await openControl(until: deadline, operationBudget: operationBudget)
        let live: DesktopProtectedTransport.Current = { [weak self, weak direct] in
            guard let self, let direct else { return false }
            return self.generation == epoch && self.control === direct && self.stream === direct && self.authorized
        }
        do {
            guard live(), let check = comparison else { throw CancellationError() }
            metrics?.mark(.directConnected)
            comparison = nil
            let engine = try await DesktopProtectedTransport(parent: parent, stream: direct, comparison: check,
                password: password, layout: layout, isCurrent: live, cursorClock: cursorClock, matched: { [weak self] in
                    guard let self, live(), self.phase == .comparing else { throw CancellationError() }
                    self.phase = .login
                    self.metrics?.mark(.keyMatched)
                }, report: { [weak self, weak direct] event in
                    guard let self, let direct, live() else { throw CancellationError() }
                    switch event {
                    case let .cursor(display, rectangles, revision):
                        guard self.confirmedDisplay == display, let session = self.inputOwner else { return }
                        let changes = try await DesktopProtectedCursor.decode(rectangles)
                        guard live(), self.confirmedDisplay == display, self.inputOwner === session else { return }
                        session.receiveCursor(changes, revision: revision)
                    case .desktop:
                        guard self.phase == .login else { throw CancellationError() }
                        self.loginResult(.existingDesktop, on: direct)
                        guard self.phase == .verifying else { throw CancellationError() }
                        self.metrics?.mark(.desktopAccepted)
                    case .verifiedControl:
                        try await self.confirmProtectedControl(.verifiedCurrent, on: direct, generation: epoch)
                        self.metrics?.mark(.controlVerified)
                    case .portOccupied:
                        guard self.phase == .configuring, let engine = self.transport,
                              self.mediaDeadline == nil, let target else { throw CancellationError() }
                        await self.finishUnavailable(.portOccupied, engine: engine, target: target,
                                                     handoff: self.pendingHandoff)
                    case .media(let port):
                        guard self.phase == .configuring, self.transferredPorts.count == 2
                        else { throw CancellationError() }
                        var remote = self.route.peer
                        remote.port = port
                        self.mediaReady(generation: epoch, local: port, remote: remote, now: .now,
                                        budget: mediaBudget, presentationBudget: presentationBudget)
                        guard self.phase == .waiting else { throw CancellationError() }
                        self.metrics?.mark(.udpReady)
                        if let target {
                            try self.armInitialVideoDeadline(generation: epoch, target: target, audioLeadGrace: audioLeadGrace)
                        }
                    case .initialCapture:
                        try self.beginCoveredCapture(generation: epoch)
                        self.metrics?.mark(.coveredCapture)
                    case .alternateSize(let size):
                        if let change = self.liveResize {
                            await self.recoverResize(change, unavailable: .geometry(size))
                            return
                        }
                        guard let target, let engine = self.transport else { throw CancellationError() }
                        await self.finishUnavailable(.geometry(size), engine: engine, target: target,
                                                     handoff: self.pendingHandoff)
                    case .display(let display):
                        guard self.phase == .waiting, self.coveredCapture, !self.receivedVideo,
                              self.confirmedDisplay == nil, let deadline = self.presentationDeadline,
                              ContinuousClock.now < deadline else { throw CancellationError() }
                        if let change = self.liveResize {
                            guard !change.retiring, change.current(), change.target.matchesTarget(display.layout)
                            else { throw CancellationError() }
                        }
                        self.layout = display.layout
                        self.confirmedDisplay = display
                        self.metrics?.mark(.layoutConfirmed)
                        self.coveredCapture = false
                        if let target { self.attachConfirmedDisplay(display, to: target) }
                    case .decoderUnavailable(let display):
                        if let change = self.liveResize, self.confirmedDisplay == display {
                            await self.recoverResize(change, unavailable: .decoder(display))
                            return
                        }
                        guard let target, let engine = self.transport, self.confirmedDisplay == display,
                              self.phase == .waiting, self.receivedVideo, !self.committed else {
                            throw CancellationError()
                        }
                        await self.finishUnavailable(.decoder(display), engine: engine, target: target,
                                                     handoff: self.pendingHandoff)
                    }
                }, ended: { [weak self] in
                    // Never turn an unclassified protocol end into a no-media timeout.
                    guard let self, self.generation == epoch else { return }
                    self.rejectedStep = self.transport?.rejectedStep
                    self.fail(.unknown)
                }, openMedia: { [weak self] remote, local in
                    guard let self, live() else { throw CancellationError() }
#if targetEnvironment(simulator)
                    if let before = self.beforeLoopbackBind, let stream = self.control {
                        try await before(stream)
                        guard live() else { throw CancellationError() }
                    }
#endif
                    var descriptor: Int32?
                    // Do not seal the epoch in a provider callback. The
                    // engine must finish adopting or releasing the socket
                    // before it can confirm a local port conflict.
                    try self.transferDatagram(generation: epoch, local: local, remote: remote, make: self.mediaSocket) {
                        descriptor = $0
                        return true
                    }
                    guard let descriptor else { throw CancellationError() }
                    return descriptor
                })
            guard live(), phase == .comparing else {
                await engine.close()
                throw CancellationError()
            }
            transport = engine
            pendingViewerSession = target?.session as? DesktopProtectedSession
#if targetEnvironment(simulator)
            engine.firstCreationFailure = firstCreationFailure
#endif
            pendingHandoff = handoff
            needsProtectedCleanup = true
            try await engine.connect()
            guard live() else { throw CancellationError() }
        } catch {
            if generation == epoch { stop() }
            await joinControl()
            throw error
        }
    }

    private func mediaSocket(_ remote: SocketAddress, _ local: Int) throws -> DesktopMediaSocket {
#if targetEnvironment(simulator)
        if let loopbackSocket {
            guard remote.ipAddress == "127.0.0.1" else { throw CancellationError() }
            return try loopbackSocket(remote, local)
        }
#endif
        return try DesktopMediaSocket.connect(to: remote, port: local)
    }

    /// Leave the transport's notification before calling back into it.
    /// A failing install may need to join the task which sent that notification.
    private func attachConfirmedDisplay(_ display: DesktopProtectedTransport.Display, to target: ViewerTarget) {
        let source = HighPerformanceVideo.Source(attempt: owner.attempt, generation: generation, layout: display.layout)
        displayBinding = Task { [weak self] in
            guard let self, !Task.isCancelled, self.generation == source.generation,
                  self.confirmedDisplay == display else { return }
            do {
                guard let deadline = self.presentationDeadline, ContinuousClock.now < deadline,
                      let viewer = target.viewer, let session = target.session,
                      viewer.session === session, session.running else { throw CancellationError() }
                try await self.bindProtectedVideo(source, streamID: display.stream, regions: display.regions,
                                                  viewer: viewer, session: session, first: target.first)
                guard !Task.isCancelled, self.confirmedDisplay == display else { return }
                self.inputOwner = session as? DesktopProtectedSession
                if self.inputOwner != nil && self.liveResize == nil { self.cursorClock.attach() }
                self.receiverInstalled = true
                self.finishResizeIfPresented()
            } catch {
                guard !Task.isCancelled, self.generation == source.generation else { return }
                // The old viewer can disappear while the Mac owns a display.
                // Release it on the original authorized stream before sealing.
                await self.transport?.close()
                if self.generation == source.generation { self.fail(.unknown) }
            }
        }
    }

    /// Only an authenticated, independently confirmed host layout may
    /// supply this map. There is no default SSRC or inferred geometry.
    func bindProtectedVideo(_ source: HighPerformanceVideo.Source, streamID: UInt32,
                            regions: [UInt32: CGRect], viewer: CompanionVNCViewer,
                            session: any CompanionDesktopVideoSession, first: @escaping () -> Void) async throws {
        guard phase == .waiting, acceptsVideo(source), let engine = transport,
              let binding = video.bind(source, viewer: viewer, session: session, first: first)
        else { throw CancellationError() }
        do {
            try await engine.installVideo(confirmed: source.layout, streamID: streamID, regions: regions,
                authenticated: { [weak self] in
                    self?.authenticatedVideo(generation: source.generation, layoutID: source.layout.id, now: .now)
                }, stalled: { [weak self, weak viewer] in
                    guard let session = self?.inputOwner, viewer?.session === session else { return }
                    session.suspendInputForVideoLoss()
                    viewer?.cancelGesturesForVideoLoss(in: session)
                }, foreground: { [weak self] in
                    self?.inputOwner?.canObserveLossPresentation == true
                }, redraw: { [weak self] threshold in
                    self?.video.redrawAfterLoss(binding, after: threshold)
                }, deliver: { [weak self] update in
                    // Delivery already requires a complete decoded update. A
                    // drawable can still be unavailable or the renderer busy.
                    if let self, self.phase == .waiting, self.generation == source.generation,
                       self.layout == source.layout, self.receivedVideo {
                        self.metrics?.mark(.decoded)
                    }
                    self?.video.submit(update, from: binding)
                })
            // The decoder can fail on the first batch before installation
            // returns. Allow its observer to release the display before seal.
            if engine.terminalFailure { return }
            guard acceptsVideo(source), transport === engine else { throw CancellationError() }
        } catch {
            mediaFailure(.integrity, generation: source.generation)
            await engine.close()
            throw error
        }
    }

    /// This stream is the host's initial capture, with no confirmed viewer
    /// layout. Silence is disproved, but no packet can make this stream visible.
    private func beginCoveredCapture(generation epoch: UUID) throws {
        guard generation == epoch, phase == .waiting, !receivedVideo, !coveredCapture,
              mediaDeadline != nil, presentationDeadline == nil else { throw CancellationError() }
        coveredCapture = true
        mediaTimeout?.cancel()
        mediaTimeout = nil
        mediaDeadline = nil
        let deadline = ContinuousClock.now + presentationBudget
        presentationDeadline = deadline
        captureTimeout = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard let self, self.generation == epoch, self.phase == .waiting,
                  self.presentationDeadline == deadline, !Task.isCancelled else { return }
            self.captureTimeout = nil
            // Give a live protected connection the chance to release the display.
            await self.joinControl()
            if self.generation == epoch { self.fail(.unknown) }
            await self.video.join()
        }
    }

    private func retireCoveredCapture() {
        pendingHandoff = nil
        mediaTimeout?.cancel()
        mediaTimeout = nil
        displayBinding?.cancel()
        receiverInstalled = false
        captureTimeout?.cancel()
        captureTimeout = nil
        coveredCapture = false
        confirmedDisplay = nil
    }

    /// Arm at configuration, before a source or decoder can exist. A
    /// positive capture cancels this task and owns a different deadline.
    private func armInitialVideoDeadline(generation epoch: UUID, target: ViewerTarget, audioLeadGrace: Duration) throws {
        guard generation == epoch, phase == .waiting, !receivedVideo, mediaTimeout == nil,
              let deadline = mediaDeadline, let engine = transport else { throw CancellationError() }
        // A decoder can still fail after the first authenticated packet.
        // Keep the handoff only until commitment or retirement.
        mediaTimeout = Task { [weak self, weak engine] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard let self, let engine, !Task.isCancelled, self.generation == epoch,
                  self.phase == .waiting, self.transport === engine, !self.receivedVideo,
                  self.mediaDeadline == deadline else { return }
            // Authenticated audio can precede the first video burst. Give
            // it one bounded grace period, never a rolling idle timeout.
            var cutoff = deadline
            if audioLeadGrace > .zero, let audio = await self.initialAudio, audio.packets > 0 {
                cutoff += audioLeadGrace
                self.mediaDeadline = cutoff
                do { try await Task.sleep(until: cutoff, clock: .continuous) }
                catch { return }
            }
            guard !Task.isCancelled, self.generation == epoch, self.phase == .waiting,
                  self.transport === engine, !self.coveredCapture, !self.receivedVideo,
                  self.mediaDeadline == cutoff else { return }
            // Remove the timer before joining the transport to avoid a self-join.
            self.mediaTimeout = nil
            await self.finishUnavailable(.silent, engine: engine, target: target, handoff: self.pendingHandoff)
        }
    }

    private func finishUnavailable(_ reason: DesktopProtectedTransport.Unavailable, engine: DesktopProtectedTransport,
                                   target: ViewerTarget, handoff: MediaHandoff?) async {
        do {
            try await retireUnavailable(reason, engine: engine, target: target, handoff: handoff)
        } catch {
            // The host can own a virtual display even before a receiver
            // exists. Give a current stream the chance to release it.
            if phase == .waiting, coveredCapture || confirmedDisplay != nil { await engine.close() }
            if phase != .stopped { stop() }
            await joinControl()
            await video.join()
        }
    }

    private func retireUnavailable(_ reason: DesktopProtectedTransport.Unavailable, engine: DesktopProtectedTransport,
                                   target: ViewerTarget, handoff: MediaHandoff?) async throws {
        guard let handoff, target.attached, authorized, stream != nil, transport === engine, canUseStandard,
              !committed else { throw CancellationError() }
        switch reason {
        case .geometry:
            guard phase == .waiting, coveredCapture, confirmedDisplay == nil, !receivedVideo,
                  layout == route.initialLayout, !receiverInstalled, video.drained,
                  let deadline = presentationDeadline, .now < deadline else { throw CancellationError() }
        case .decoder(let display):
            guard phase == .waiting, !coveredCapture, confirmedDisplay == display, layout == display.layout,
                  receivedVideo, let deadline = presentationDeadline, .now < deadline,
                  let surface = video.surface, !surface.isRetired, target.session?.videoSurface === surface
            else { throw CancellationError() }
        case .portOccupied, .silent:
            guard !coveredCapture, confirmedDisplay == nil, !receiverInstalled, video.drained else { throw CancellationError() }
        }
        // A decoder can become unavailable after receiver registration.
        // Fence the input binding but keep its never-presented viewer alive
        // until the owner replaces it. No input was admitted before commit.
        if let session = inputOwner {
            guard case .decoder = reason, target.session === session else { throw CancellationError() }
            inputOwner = nil
            cursorClock.retire()
            session.suspendInputForInterruption()
            inputDrain = Task { await session.joinInput() }
        }
        // Seal synchronously so only this caller can retire the generation.
        // Keep TCP open until the protected display release has finished.
        retireForStandard(preserveControl: true)
        guard case let .retiring(ticket) = phase else { throw CancellationError() }
        switch reason {
        case .portOccupied: metrics?.fallback(.portsBusy)
        case .silent: metrics?.fallback(.silent)
        case .geometry: metrics?.fallback(.geometry)
        case .decoder: metrics?.fallback(.decoder)
        }
        let safe = await engine.retireIfUnavailable(reason)
        await joinControl()
        await video.join()
        guard phase == .retiring(ticket), authorized, target.attached, safe, video.drained
        else { throw CancellationError() }
        if case .geometry = reason, layout.isPendingMirror {
            // Screen Sharing can accept a new TCP connection while it is
            // still removing the old viewer, then close it before login.
            // Keep this gap after verified teardown and before the final
            // ownership checks. No new channel or credentials are in flight.
            try await Task.sleep(for: .seconds(1))
            guard phase == .retiring(ticket), authorized, target.attached else { throw CancellationError() }
            mirrorGreetingRetries = [.seconds(1), .seconds(2)]
        }
        let external = await handoff.confirmCleanup()
        guard external == [.display, .input, .timers], phase == .retiring(ticket), authorized,
              target.attached else { throw CancellationError() }
        needsProtectedCleanup = false
        // prepare() joined the query channel. The checks above joined
        // the control stream, every adopted UDP socket, decoder and surface.
        try await startStandard(ticket, joined: external.union([.channel, .tcp, .udp, .renderer]),
                                stillCurrent: { target.attached }, take: handoff.takeStandard)
    }
#endif

    func joinControl() async {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        retireInput()
        await inputDrain?.value
        inputDrain = nil
        pendingHandoff = nil
        let firstVideo = mediaTimeout
        firstVideo?.cancel()
        mediaTimeout = nil
        let timeout = captureTimeout
        timeout?.cancel()
        let binding = displayBinding
        binding?.cancel()
        await firstVideo?.value
        await timeout?.value
        await binding?.value
        displayBinding = nil
        receiverInstalled = false
        if let engine = transport {
            let release = (phase == .waiting || phase == .active) && verifiedParent?.isActive == true &&
                returnRelease == confirmedDisplay ? returnRelease : nil
            await engine.close(releasing: release)
            if transport === engine { transport = nil }
        }
        returnRelease = nil
#endif
        guard let direct = control else { return }
        await direct.close()
        if control === direct { control = nil }
    }

    /// Call directly on the checked connection. Never return a reusable
    /// permission or hand credentials to the connection before this point.
    func submitLogin(on connection: AnyObject, reply: DesktopKeyReply, submit: () -> Void) {
        guard phase == .comparing else { return }
        guard authorized, stream === connection, let check = comparison else { return stop() }
        comparison = nil
        switch reply {
        case .standardOnly: return retireForStandard()
        case let .key(actual, standard):
            guard check.consume(actual.der, on: connection) else { return stop() }
            canUseStandard = canUseStandard && standard
        }
        phase = .login
        submit()
    }

    func loginResult(_ result: Authentication, on connection: AnyObject) {
        guard phase == .login else { return }
        guard result == .existingDesktop, stream === connection, authorized else { return stop() }
        phase = .verifying
    }

    func confirmControl(_ proof: Control, on connection: AnyObject, generation: UUID) {
        guard self.generation == generation, phase == .verifying else { return }
        guard authorized, stream === connection, proof == .verifiedCurrent else { return stop() }
        phase = .configuring
    }

    func rotateKeys() {
        guard [.configuring, .waiting, .active].contains(phase) else { return }
        guard authorized, stream != nil else { return stop() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        retireCoveredCapture()
#endif
        generation = UUID()
        transferredPorts.removeAll()
        receivedVideo = false
        presentationDeadline = nil
        mediaDeadline = nil
        phase = .verifying
    }

    /// The engine must close all accepted sockets before reporting retirement.
    /// Validate the offer and the resulting socket independently.
    func openDatagram(generation: UUID, local: Int, remote: SocketAddress,
                      make: (SocketAddress, Int) throws -> DesktopMediaSocket = DesktopMediaSocket.connect,
                      adopt: (Int32) -> Bool) {
        do {
            try transferDatagram(generation: generation, local: local, remote: remote, make: make, adopt: adopt)
        } catch {
            guard self.generation == generation else { return }
            if case DesktopMediaSocket.Failure.occupied = error { fail(.udpUnavailable) }
            else { stop() }
        }
    }

    private func transferDatagram(generation: UUID, local: Int, remote: SocketAddress,
                                  make: (SocketAddress, Int) throws -> DesktopMediaSocket,
                                  adopt: (Int32) -> Bool) throws {
        guard self.generation == generation, phase == .configuring, authorized, stream != nil,
              route.allowsMedia(localPort: local, remote: remote),
              transferredPorts.insert(local).inserted else { throw CancellationError() }
        var target = route.peer
        target.port = local
        let socket = try make(target, local)
        guard self.generation == generation, phase == .configuring, authorized, stream != nil,
              socket.localPort == local, socket.peer == target,
              socket.transfer(to: adopt) else { throw CancellationError() }
    }

    func mediaReady(generation: UUID, local: Int, remote: SocketAddress,
                    now: ContinuousClock.Instant, budget: Duration, presentationBudget: Duration) {
        guard self.generation == generation else { return }
        if phase == .verifying || phase == .login { return stop() }
        guard phase == .configuring else { return }
        guard authorized, stream != nil, transferredPorts.contains(local),
              route.allowsMedia(localPort: local, remote: remote), budget > .zero,
              presentationBudget > .zero else { return stop() }
        self.presentationBudget = presentationBudget
        mirrorInputReadyAt = layout.isPendingMirror ? now + Self.mirrorInputWindow : nil
        mediaDeadline = now + budget
        phase = .waiting
    }

    func authenticatedVideo(generation: UUID, layoutID: UUID, now: ContinuousClock.Instant) {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        guard !coveredCapture else { return }
#endif
        guard self.generation == generation, layout.id == layoutID, phase == .waiting else { return }
        guard authorized, stream != nil else { return stop() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        metrics?.mark(.videoAccepted, at: now)
        mediaTimeout?.cancel()
        mediaTimeout = nil
#endif
        if presentationDeadline == nil { presentationDeadline = now + presentationBudget }
        mediaDeadline = nil
        receivedVideo = true
    }

    /// Declining a resize preserves the working layout and its input epoch.
    func changeLayout(_ requested: Layout, now: ContinuousClock.Instant) -> Bool {
        guard phase == .active else { return false }
        guard authorized, stream != nil else { stop(); return false }
        guard requested.id != layout.id, requested.fitsFixedProfile else { return false }
        layout = requested
        receivedVideo = false
        phase = .waiting
        presentationDeadline = now + presentationBudget
        return true
    }

    func presentationTimer(generation: UUID, layoutID: UUID, now: ContinuousClock.Instant) {
        guard self.generation == generation, layout.id == layoutID, phase == .waiting,
              let presentationDeadline, now >= presentationDeadline else { return }
        fail(.unknown)
    }

    func noMediaTimer(generation: UUID, now: ContinuousClock.Instant) {
        guard self.generation == generation, phase == .waiting,
              let mediaDeadline, now >= mediaDeadline, !receivedVideo else { return }
        guard stream != nil else { return stop() }
        retireForStandard()
    }

    /// Only the first presentation may publish ready and save. After a
    /// rotation, a fresh full presentation reopens input without resaving.
    func present(_ frame: Presentation, now: ContinuousClock.Instant, first: () -> Void) {
        commit(frame, now: now, reveal: video.reveal, first: first)
    }

#if targetEnvironment(simulator)
    /// Pure policy cases cannot grant actual viewer input.
    func simulatePresentation(_ frame: Presentation, now: ContinuousClock.Instant, first: () -> Void) {
        guard video.surface == nil else { return }
        commit(frame, now: now, reveal: { true }, first: first)
    }
#endif

    private func commit(_ frame: Presentation, now: ContinuousClock.Instant, reveal: () -> Bool, first: () -> Void) {
        guard phase == .waiting, presentationAllowed, receivedVideo, frame.attempt == owner.attempt, frame.generation == generation,
              frame.layout == layout, frame.attached, frame.complete, frame.displayed else { return }
        guard authorized, stream != nil else { return stop() }
        guard let deadline = presentationDeadline, now < deadline else {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            // The live resize timer owns cleanup. A late receipt must not
            // short-circuit its release checks or commit the new size.
            if liveResize != nil { return }
#endif
            return fail(.unknown)
        }
        let visible = reveal()
        // Applying the viewport can synchronously retire the owner or replace
        // the surface. Never revive the old phase or commit a requested save.
        guard phase == .waiting, frame.generation == generation, frame.layout == layout else { return }
        guard authorized, stream != nil else { return stop() }
        guard visible, presentationAllowed else { return }
        presentationDeadline = nil
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        pendingHandoff = nil
#endif
        phase = .active
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if liveResize != nil { return finishResizeIfPresented() }
#endif
        if !committed {
            committed = true
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            control?.desktopPresented()
#endif
            first()
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
            inputOwner?.publishCursor()
#endif
        }
    }

    /// Media callbacks must carry the original generation. A late integrity
    /// result may veto that same generation's pending retirement only.
    func mediaFailure(_ failure: Failure, generation: UUID) {
        if generation == self.generation {
            fail(failure)
        } else if generation == retiringGeneration, failure == .integrity {
            switch phase {
            case .retiring, .openingStandard: stop()
            default: break
            }
        }
    }

    func fail(_ failure: Failure) {
        guard phase != .stopped, phase != .standard, phase != .recovering else { return }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        if case .cancelled = failure, transport?.canFinishVirtualExit == true {
            // Fence the interrupted resize synchronously. Its owner joins
            // the protected disconnect before retiring the verified parent.
            seal(preserveControl: true)
            phase = .stopped
            return
        }
#endif
        guard authorized else { return stop() }
        switch failure {
        case .trust, .login, .forwarding, .ambiguousSession, .integrity, .malformed, .cancelled, .lostAccess:
            return stop()
        default: break
        }
        if committed {
            seal()
            phase = .recovering
            return
        }
        switch (phase, failure) {
        case (.connecting, .refused):
            retireForStandard()
        case (.configuring, .udpUnavailable), (.configuring, .exactGeometryUnavailable),
             (.configuring, .decoderUnavailable), (.waiting, .exactGeometryUnavailable),
             (.waiting, .decoderUnavailable):
            guard stream != nil else { return stop() }
            retireForStandard()
        default:
            stop()
        }
    }

    private func seal(preserveControl: Bool = false) {
        video.reservedRenderer = nil
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        liveResize = nil
        retireInput()
        retireCoveredCapture()
#endif
        if !preserveControl { control?.cancel() }
        reference = nil
        comparison = nil
        transferredPorts.removeAll()
        presentationDeadline = nil
        mediaDeadline = nil
        stream = nil
        receivedVideo = false
        generation = UUID()
    }

    private func stop() {
        seal()
        phase = .stopped
    }

    private func retireForStandard(preserveControl: Bool = false) {
        guard authorized, !protectedReturn, !committed, canUseStandard else { return stop() }
        retiringGeneration = generation
        seal(preserveControl: preserveControl)
        phase = .retiring(UUID())
    }

    func reserveStandard(_ ticket: UUID, joined: Set<Resource>) -> Bool {
        guard phase == .retiring(ticket) else { return false }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        guard transport == nil, !needsProtectedCleanup else { stop(); return false }
#endif
        guard authorized, control == nil, video.drained, joined == Set(Resource.allCases) else { stop(); return false }
        phase = .openingStandard(ticket)
        return true
    }

    func deliverStandard(_ ticket: UUID, start: () -> Void) -> Bool {
        guard phase == .openingStandard(ticket) else { return false }
        guard authorized else { stop(); return false }
        retiringGeneration = nil
        phase = .standard
        start()
        return true
    }

    /// ScreenSharingKeyQuery has joined the original channel. The caller
    /// joins the remaining resources before requesting one new stream.
    func startStandard(_ ticket: UUID, joined: Set<Resource>,
                       stillCurrent: () -> Bool = { true },
                       take: (DirectDesktopSSHTunnel) -> Void) async throws {
        guard phase == .retiring(ticket) else { throw CancellationError() }
        await joinControl()
        await video.join()
        guard reserveStandard(ticket, joined: joined) else { throw CancellationError() }
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
        metrics?.mark(.retired)
#endif
        do {
            guard let parent = verifiedParent, parent.peer == route.peer,
                  parent.screenSharingPort == route.screenPort else { throw CancellationError() }
            try await Self.withReplacement(on: parent, owner: owner, isCurrent: {
                self.phase == .openingStandard(ticket) && self.authorized && stillCurrent()
            }, accept: { child in
                self.deliverStandard(ticket) {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA
                    self.metrics?.mark(.standardForwarded)
#endif
                    take(child)
                }
            })
        } catch {
            stop()
            throw error
        }
    }

    /// The coordinator owns the SSH parent, including any concurrent Files
    /// transfer. A losing opener may retire only its freshly obtained child.
    static func withReplacement(on parent: DesktopSSHSession, owner: Owner,
                                forResizeGreeting: Bool = false, isCurrent: () -> Bool,
                                accept: (DirectDesktopSSHTunnel) -> Bool) async throws {
        func current() -> Bool {
            !Task.isCancelled && parent.id == owner.parent && parent.macID == owner.mac &&
                parent.account.utf8.elementsEqual(owner.account.utf8) && isCurrent()
        }
        guard current() else { throw CancellationError() }
        // Only the locked reservation can classify an idle channel loss.
        // Cancellation or a loss after reservation must never trigger a redial.
        let next = try await parent.openDesktopStream()
        guard current(), parent.isActive, next.session === parent,
              forResizeGreeting || (next.remote.isActive && next.bridge.isActive), accept(next) else {
            guard await next.closeStream() else { throw DesktopKeyFailure.retirement }
            throw CancellationError()
        }
    }
}
#endif
