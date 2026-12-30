#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit
#if targetEnvironment(simulator)
@preconcurrency import NIO
#endif

/// One connection action. SSH, credentials, Files and the viewer remain
/// owned by the normal coordinator. No policy is installed by the app.
@MainActor final class DesktopProtectedLaunch {
    struct Policy {
        // nil revokes access. Eligibility changes alone affect future
        // attempts, never the engine on an already presented desktop.
        let eligibility: @MainActor () -> HighPerformanceRoute.Eligibility?
        let replacement: DesktopReplacementPolicy
        let setup, operation, media, presentation, cleanup: Duration
        var observePresentation: DesktopPresentationMetrics.Observer?
        var makeRenderer: @MainActor (HighPerformanceLayout) -> HighPerformanceVideo.Renderer? = {
            HighPerformanceVideo.Renderer($0)
        }
        // Exercise the same post-presentation rules in hosted QA as on both devices.
        static func phoneTrial(eligibility: @escaping @MainActor () -> HighPerformanceRoute.Eligibility?) -> Self {
            // A fast SSH key query can precede slow capture startup. The
            // initial wait plus audio grace must fit inside the control read.
            .init(eligibility: eligibility, replacement: .staged,
                  setup: .seconds(25), operation: .seconds(10), media: .seconds(3),
                  presentation: .seconds(10), cleanup: .seconds(4))
        }
        // With the opening video burst lost, a static Mac desktop took
        // over five seconds to send another packet. Only extend the
        // deadline when authenticated audio proves media is arriving.
        var audioLeadGrace: Duration { replacement.stagesReplacement ? .seconds(5) : .zero }
#if targetEnvironment(simulator)
        var loopbackSocket: ((SocketAddress, Int) throws -> DesktopMediaSocket)?
#endif
    }

    @MainActor struct Request {
        let preset: Int
        let layout: HighPerformanceLayout
        let policy: Policy
        private(set) var selection: HighPerformanceRoute.Eligibility
        let resizingVirtual: Bool

        init?(viewer: CompanionVNCViewer?, policy: Policy?) {
            guard let policy, let viewer, !viewer.inputOnly,
                  let conditions = policy.eligibility(),
                  conditions.admitsVideo || viewer.reopeningPausedDesktop else { return nil }
            preset = viewer.freshVideoPreset
            resizingVirtual = viewer.restartingProtectedVirtualDisplay
            let session = viewer.session
            let viewport = preset == Int(CompanionVNCDesktopPortrait)
                ? session.devicePortraitViewportPixels : session.deviceLandscapeViewportPixels
            if viewer.freshVideoMirror {
                guard preset == 0, conditions.desktop == .mirror else { return nil }
                layout = .pendingMirror()
            } else {
                guard conditions.desktop == .virtual, preset > 0,
                      let resolved = HighPerformanceLayout.resolve(preset: preset, viewportPixels: viewport),
                      resolved.fitsFixedProfile else { return nil }
                layout = resolved
            }
            self.policy = policy
            selection = conditions
        }

        // The viewer exposes the confirmed preset and viewport only during
        // connectHandler. Keep those frozen while SSH resolves the actual peer.
        func selectingVerifiedReturn() -> Self? {
            guard let current = policy.eligibility(), current.desktop == selection.desktop,
                  current.admitsVideo else { return nil }
            var updated = self
            updated.selection = current
            return updated
        }
    }

    private enum Phase { case pending, active, ended }
    private var phase = Phase.pending
    private let request: Request
    private weak var metrics: DesktopLaunchMetrics?
    private weak var viewer: CompanionVNCViewer?
    private weak var expected: (any CompanionDesktopSession)?
    private let ownsConnection: @MainActor () -> Bool
    private let takeStandard: @MainActor (DirectDesktopSSHTunnel) -> Void
    private var pendingLogin: String?
    private var confirmation: CheckedContinuation<Bool, Never>?
    private var checking: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    var restartAfterSSHClosure: (@MainActor (DesktopProtectedSession) -> Bool)?

    init(request: Request, viewer: CompanionVNCViewer, initial: CompanionVNCSession,
         metrics: DesktopLaunchMetrics?,
         ownsConnection: @escaping @MainActor () -> Bool,
         takeStandard: @escaping @MainActor (DirectDesktopSSHTunnel) -> Void) {
        self.request = request
        self.metrics = metrics
        self.viewer = viewer
        expected = initial
        self.ownsConnection = ownsConnection
        self.takeStandard = takeStandard
    }

    private var ownsViewer: Bool {
        guard phase != .ended, ownsConnection(), let viewer, let expected,
              viewer.session === expected else { return false }
        if request.resizingVirtual, phase == .pending, expected is CompanionVNCSession,
           !viewer.canReplacePending(expected, preset: request.preset) { return false }
        // A presented session can still owe input release or display cleanup
        // when the app locks. Foreground checks remain mandatory for startup.
        if phase == .active && !viewer.connectionForegroundAvailable { return true }
        return viewer.connectionForegroundAvailable && DirectAppLockV1.shared.canAccess &&
            DirectClientPlatformV1.sessionAvailable
    }

    private var current: Bool {
        guard ownsViewer, let viewer else { return false }
        if phase == .active && !viewer.connectionForegroundAvailable { return true }
        guard let access = request.policy.eligibility() else { return false }
        return phase == .active || access == request.selection
    }

    /// False means the original Standard child was never consumed.
    func start(child: DirectDesktopSSHTunnel, mac: UUID, user: String, password: String) async throws -> Bool {
        guard phase == .pending, !Task.isCancelled, ownsViewer, let viewer, let initial = expected,
              let eligibility = request.policy.eligibility(),
              child.session.account.utf8.elementsEqual(user.utf8) else { throw CancellationError() }
        // Only here can an authorized launch still use its untouched Standard
        // channel. A change after this check invalidates the pending attempt.
        guard eligibility == request.selection else { return false }
        let owner = HighPerformanceStartup.Owner(parent: child.session.id, mac: mac, attempt: UUID(), account: user)
        let live = { [weak self] in self?.current == true }
        let policy = request.policy
        // Check the actual Metal queue and CI context while Standard still
        // owns an unused forwarded connection. No second login or query.
        // Mirror defers surface creation until the Mac reports its native pixels.
        let renderer = request.layout.mirror ? nil : policy.makeRenderer(request.layout)
        guard request.layout.mirror || renderer != nil else { return false }
        let deadline = ContinuousClock.now + policy.setup
        let launch: HighPerformanceStartup.Launch
        let resize = request.resizingVirtual ? HighPerformanceStartup.VirtualResize { [weak metrics] in
            metrics?.mark(.forwarded)
        } : nil
        let network: DesktopLaunchMetrics.Route = eligibility.network == .validatedVPN ? .vpn : .lan
        var portsOccupied = false
        func portsBusy() {
            portsOccupied = true
            metrics?.fallback(.portsBusy)
        }
        func beforeQuery() {
            viewer.videoStartupCheck = live
            metrics?.selecting(network)
        }
#if targetEnvironment(simulator)
        if let socket = policy.loopbackSocket {
            viewer.videoStartupCheck = live
            metrics?.selecting(.loopback)
            launch = .highPerformance(try await HighPerformanceStartup.prepareLoopbackTest(
                child: child, owner: owner, layout: request.layout, make: socket, resize: resize, isCurrent: live))
        } else {
            launch = try await HighPerformanceStartup.prepare(child: child, owner: owner, layout: request.layout,
                conditions: eligibility, deadline: deadline, resize: resize, beforeQuery: beforeQuery,
                portsBusy: portsBusy, isCurrent: live)
        }
#else
        launch = try await HighPerformanceStartup.prepare(child: child, owner: owner, layout: request.layout,
            conditions: eligibility, deadline: deadline, resize: resize, beforeQuery: beforeQuery,
            portsBusy: portsBusy, isCurrent: live)
#endif
        guard current, !Task.isCancelled else { throw CancellationError() }
        guard case let .highPerformance(startup) = launch else {
            // Local port contention returns the untouched stream to the
            // coordinator before a protected viewer or handoff exists.
            if portsOccupied, let standard = initial as? CompanionVNCSession {
                Self.armHeaderCheck(standard, viewer: viewer, child: child) { [ownsConnection, request] in
                    ownsConnection() && request.policy.eligibility() == request.selection
                }
            }
            return false
        }
        startup.metrics = metrics
        metrics?.mark(.referenceClosed)
        if case .retiring = startup.phase { metrics?.fallback(.standardOnly) }
        let session = DesktopProtectedSession(startup: startup, observePresentation: policy.observePresentation)
        session.recoveryPolicy = .init(ownsConnection: ownsConnection, eligibility: {
            guard DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return nil }
            return policy.eligibility()
        }, replacement: policy.replacement, restartAfterSSHClosure: restartAfterSSHClosure)
        guard viewer.replacePending(initial, with: session, preset: request.preset) else {
            session.stop()
            throw CancellationError()
        }
        expected = session
        pendingLogin = password
        let giveStandard: @MainActor (DirectDesktopSSHTunnel) -> Void = { [weak self] next in
            self?.handoff(next)
        }
        if startup.phase == .connecting {
            startup.video.reservedRenderer = renderer
            startup.video.makeRenderer = policy.makeRenderer
            let target = HighPerformanceStartup.ViewerTarget(viewer: viewer, session: session,
                first: { [weak self] in self?.presented() })
            let handoff = HighPerformanceStartup.MediaHandoff(
                confirmCleanup: { [weak self] in
                    guard let self, await self.confirmCleanup() else { return [] }
                    return [.display, .input, .timers]
                }, takeStandard: giveStandard)
            startup.returnEnded = { [weak self] in self?.failed() }
            do {
                try await startup.connectProtected(password: password, until: deadline, operationBudget: policy.operation,
                    mediaBudget: policy.media, presentationBudget: policy.presentation,
                    audioLeadGrace: policy.audioLeadGrace,
                    presenting: target, onMediaUnavailable: handoff)
                return true
            } catch DesktopControlStream.Failure.refused {
                // Only the startup owner can authorize a new child.
            }
        }
        guard current, case let .retiring(ticket) = startup.phase else { throw CancellationError() }
        // Capability refusal or TCP refusal. No media, display, input,
        // decoder or media timeout has been installed. Join TCP before use.
        try await startup.startStandard(ticket, joined: Set(HighPerformanceStartup.Resource.allCases),
                                        stillCurrent: live, take: giveStandard)
        return true
    }

    private var pendingTargetMatches: Bool {
        guard current, phase == .pending, !Task.isCancelled, let viewer,
              let session = expected as? DesktopProtectedSession,
              viewer.canReplacePending(session, preset: request.preset),
              !session.startup.committed else { return false }
        // The covered and confirmed captures have different generation
        // identifiers. Bind to this session's intent, never a monitor ID.
        if request.layout.isPendingMirror { return request.preset == 0 && session.startup.layout.mirror }
        let viewport = request.layout.landscape ? session.deviceLandscapeViewportPixels : session.devicePortraitViewportPixels
        guard let size = HighPerformanceLayout.resolve(preset: request.preset, viewportPixels: viewport) else { return false }
        return request.layout.matchesTarget(size) && request.layout.matchesTarget(session.startup.layout)
    }

    /// Until the key query, the return belongs to the verified SSH attempt.
    /// A Standard connection over that tunnel does not require Wi-Fi.
    static func guardAutomaticReturn(_ standard: CompanionVNCSession, viewer: CompanionVNCViewer,
                                     policy: Policy?, authorized: @escaping @MainActor () -> Bool) {
        let desktop = policy?.eligibility()?.desktop
        viewer.videoStartupCheck = { [weak viewer, weak standard] in
            guard let viewer, let standard, viewer.session === standard, viewer.reopeningPausedDesktop,
                  let desktop, policy?.eligibility()?.desktop == desktop else { return false }
            return authorized()
        }
        guardStandardLogin(standard, viewer: viewer)
    }

    private static func guardStandardLogin(_ standard: CompanionVNCSession, viewer: CompanionVNCViewer) {
        standard.authorizeFallbackLogin = { [weak viewer, weak standard] in
            MainActor.assumeIsolated {
                guard let viewer, let standard, viewer.session === standard,
                      viewer.connectionForegroundAvailable else { return false }
                return viewer.videoStartupCheck?() == true
            }
        }
    }

    private func handoff(_ child: DirectDesktopSSHTunnel) {
        let standard = CompanionVNCSession()
        guard pendingTargetMatches, let password = pendingLogin, let viewer,
              let session = expected as? DesktopProtectedSession, session.startup.phase == .standard,
              viewer.replacePending(session, with: standard, preset: request.preset) else {
            Task { _ = await child.closeStream() }
            failed()
            return
        }
        session.startup.returnEnded = nil
        pendingLogin = nil
        // The coordinator releases this launch at handoff. Retain only
        // its admission criteria until the first usable Standard picture.
        viewer.videoStartupCheck = { [weak viewer, weak standard, weak parent = child.session, ownsConnection, request] in
            guard let viewer, let standard, viewer.session === standard, ownsConnection(), parent?.isActive == true,
                  DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return false }
            return request.policy.eligibility() == request.selection
        }
        Self.guardStandardLogin(standard, viewer: viewer)
        phase = .ended
        takeStandard(child)
        metrics?.mark(.standardStarted)
        Self.armMirrorGreeting(standard, viewer: viewer, child: child, owner: session.startup.owner,
                               delays: session.startup.mirrorGreetingRetries[...], metrics: metrics, take: takeStandard)
        standard.connectSocket(child.takeSocket(), username: child.session.account, password: password)
    }

    private static func armHeaderCheck(_ standard: CompanionVNCSession, viewer: CompanionVNCViewer,
                                       child: DirectDesktopSSHTunnel, current: @escaping @MainActor () -> Bool) {
        standard.fallbackHeaderPending = { [weak viewer, weak standard, weak child] in
            Task { @MainActor in
                guard let viewer, let standard, let child,
                      viewer.session === standard, standard.running, !standard.established,
                      viewer.connectionForegroundAvailable, DirectAppLockV1.shared.canAccess,
                      DirectClientPlatformV1.sessionAvailable, current() else { return }
                await child.checkSilentFallbackHeader()
            }
        }
    }

    // Only the geometry handoff supplies a budget. Keep credentials in
    // the original Standard worker and rearm only on a fresh child.
    private static func armMirrorGreeting(_ standard: CompanionVNCSession, viewer: CompanionVNCViewer,
                                          child: DirectDesktopSSHTunnel, owner: HighPerformanceStartup.Owner,
                                          delays: ArraySlice<Duration>, metrics: DesktopLaunchMetrics?,
                                          take: @escaping @MainActor (DirectDesktopSSHTunnel) -> Void) {
        armHeaderCheck(standard, viewer: viewer, child: child) { [weak viewer] in
            viewer?.videoStartupCheck?() == true
        }
        guard let delay = delays.first else { return }
        standard.mirrorGreetingClosed = { [weak viewer, weak standard, weak metrics] reply in
            Task { @MainActor in
                var socket: Int32 = -1
                defer { reply(socket) }
                @MainActor func current() -> Bool {
                    guard let viewer, let standard, standard.awaitingMirrorGreeting,
                          viewer.canReplacePending(standard, preset: 0) else { return false }
                    return viewer.videoStartupCheck?() == true
                }
                guard current(), await child.retiredAtGreeting(), current() else { return }
                do {
                    try await Task.sleep(for: delay)
                    try await HighPerformanceStartup.withReplacement(on: child.session, owner: owner, isCurrent: current) { next in
                        guard let viewer, let standard else { return false }
                        socket = next.takeSocket()
                        guard socket >= 0 else { return false }
                        take(next)
                        metrics?.mark(.standardForwarded)
                        armMirrorGreeting(standard, viewer: viewer, child: next, owner: owner,
                                          delays: delays.dropFirst(), metrics: metrics, take: take)
                        return true
                    }
                } catch {
                    // The worker reports the original failure unless a
                    // verified replacement was delivered synchronously.
                }
            }
        }
    }

    private func presented() {
        guard phase == .pending, current, let session = expected as? DesktopProtectedSession,
              session.connected, session.startup.video.isVisible else { return failed() }
        phase = .active
        metrics?.mark(.presented)
        pendingLogin = nil
        session.observePresentedEnd()
        session.stateHandler?("Connected", session.diagnosticCounters)
    }

    private func failed() {
        guard phase == .pending, let owner = expected as? DesktopProtectedSession else { return }
        let counters = metrics?.failureCounters(rejection: owner.startup.rejectedStep) ?? ["failureStage": 0]
        metrics?.finish(.protectedSetup)
        cancel()
        owner.stop()
        Task { [weak viewer, weak owner, ownsConnection] in
            guard let owner else { return }
            await owner.stopDrain?.value
            guard let viewer, viewer.session === owner, ownsConnection() else { return }
            owner.stateHandler?("Disconnected", counters)
        }
    }

    private func confirmCleanup() async -> Bool {
        guard current, phase == .pending, confirmation == nil else { return false }
        // Called only after retireIfUnavailable has proven no display
        // request or a clean release of the exact protected replacement.
        guard case let .independent(check) = request.policy.replacement else {
            return pendingTargetMatches
        }
        let deadline = ContinuousClock.now + request.policy.cleanup
        let confirmed = await withCheckedContinuation { continuation in
            confirmation = continuation
            timer = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                self?.finishCheck(false)
            }
            checking = Task { [weak self] in
                let answer = await check()
                self?.finishCheck(answer)
            }
        }
        let restored = confirmed && !Task.isCancelled && ContinuousClock.now < deadline && current
        if !restored && phase == .pending { metrics?.finish(.cleanupUnconfirmed) }
        return restored
    }

    private func finishCheck(_ result: Bool) {
        let reply = confirmation
        confirmation = nil
        timer?.cancel()
        timer = nil
        checking?.cancel()
        checking = nil
        reply?.resume(returning: result)
    }

    func cancel() {
        phase = .ended
        pendingLogin = nil
        finishCheck(false)
    }
}
#endif
