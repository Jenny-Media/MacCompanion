#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit

/// The trial can stage a successor after verified release. A successor must
/// prove its own layout before gaining input. No release is reusable or
/// equivalent to evidence that the physical screen is awake.
enum DesktopReplacementPolicy {
    case independent(@MainActor () async -> Bool)
    case staged

    var stagesReplacement: Bool {
        if case .staged = self { return true }
        return false
    }
}

/// One return to the same viewer. No generic dialer or saved route choice.
@MainActor final class DesktopProtectedRecovery {
    struct Policy {
        // Identity is stable through cleanup. Access and eligibility are
        // evaluated separately on foreground return and before admission.
        let ownsConnection: @MainActor () -> Bool
        let eligibility: @MainActor () -> HighPerformanceRoute.Eligibility?
        let replacement: DesktopReplacementPolicy
        var restartAfterSSHClosure: (@MainActor (DesktopProtectedSession) -> Bool)?
        static let limit: Duration = .seconds(9)
#if targetEnvironment(simulator)
        var testBudget: Duration?
        var budget: Duration { min(testBudget ?? Self.limit, Self.limit) }
#else
        var budget: Duration { Self.limit }
#endif
    }
    private weak var viewer: CompanionVNCViewer?
    private weak var owner: DesktopProtectedSession?
    private let policy: Policy
    private let selection: HighPerformanceRoute.Eligibility?
    private let deadline: ContinuousClock.Instant
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var pendingLogin: String?
    private enum Phase { case pending, presented, ended }
    private var phase = Phase.pending

    init(viewer: CompanionVNCViewer, session: DesktopProtectedSession, policy: Policy) {
        self.viewer = viewer
        owner = session
        self.policy = policy
        selection = policy.eligibility()
        deadline = .now + policy.budget
    }

    private var current: Bool {
        guard let viewer, let owner, viewer.session === owner, policy.ownsConnection() else { return false }
        if phase == .presented {
            return !viewer.connectionForegroundAvailable || policy.eligibility() != nil
        }
        guard phase == .pending, !Task.isCancelled, ContinuousClock.now < deadline,
              viewer.connectionForegroundAvailable, owner.pendingReturn === self,
              let selection, selection.admitsVideo else { return false }
        return policy.eligibility() == selection
    }

    func begin(after drain: Task<Bool, Never>, password: String) {
        pendingLogin = password
        timer = Task { [weak self, deadline] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            self?.end(notify: true)
        }
        operation = Task { [self] in
            do {
                guard await drain.value else { throw CancellationError() }
                if restartIfClosed() { return }
                guard current else { throw CancellationError() }
                if case let .independent(check) = policy.replacement {
                    guard await check() else { throw CancellationError() }
                }
                // prepareReturn consumes the completed pause exactly once and
                // repeats the protected exchange, including the physical layout.
                guard current, let eligibility = selection, let previous = owner else {
                    throw CancellationError()
                }
                let replacement = try await previous.startup.prepareReturn(conditions: eligibility,
                    until: deadline, current: { [self] in current })
                guard current, let viewer, let password = pendingLogin else { throw CancellationError() }
                pendingLogin = nil
                let next = DesktopProtectedSession(startup: replacement,
                    observePresentation: previous.presentationMetrics?.observer)
                next.recoveryPolicy = policy
                next.pendingReturn = self
                previous.pendingReturn = nil
                owner = next
                viewer.prepareConnection(with: next)
                guard current, next.running else { throw CancellationError() }
                // prepareConnection samples the current window. Preserve the
                // original desktop's raw pixels if a later return loses SSH.
                next.deviceLandscapeViewportPixels = previous.deviceLandscapeViewportPixels
                next.devicePortraitViewportPixels = previous.devicePortraitViewportPixels
                replacement.returnEnded = { [weak self] in self?.end(notify: true) }
                let remaining = ContinuousClock.now.duration(to: deadline)
                try await replacement.connectProtected(password: password, until: deadline,
                    operationBudget: .seconds(15), mediaBudget: remaining, presentationBudget: remaining,
                    presenting: .init(viewer: viewer, session: next, first: { [weak self] in self?.presented() }))
            } catch is HighPerformanceStartup.ReturnParentClosed {
                if !restartIfClosed() { end(notify: true) }
            } catch {
                end(notify: true)
            }
        }
    }

    // The original route may now be ineligible. A fresh opener resolves
    // addresses and evaluates eligibility again after verifying SSH.
    private func restartIfClosed() -> Bool {
        guard phase == .pending, !Task.isCancelled, ContinuousClock.now < deadline,
              let owner, owner.pendingReturn === self, let viewer, viewer.session === owner,
              viewer.connectionForegroundAvailable, policy.ownsConnection(),
              policy.replacement.stagesReplacement, policy.eligibility() != nil,
              let restart = policy.restartAfterSSHClosure else { return false }
        owner.pendingReturn = nil
        guard restart(owner) else {
            owner.pendingReturn = self
            return false
        }
        phase = .ended
        timer?.cancel()
        timer = nil
        operation = nil
        pendingLogin = nil
        return true
    }

    private func presented() {
        guard current, let owner, owner.connected, owner.startup.video.isVisible else {
            return end(notify: true)
        }
        phase = .presented
        timer?.cancel()
        timer = nil
        operation = nil
        owner.pendingReturn = nil
        owner.observePresentedEnd()
        owner.stateHandler?("Connected", [:])
    }

    func cancel() { end(notify: false) }
    func interrupt() { end(notify: true) }

    private func end(notify: Bool) {
        guard phase == .pending else { return }
        phase = .ended
        pendingLogin = nil
        timer?.cancel()
        timer = nil
        operation?.cancel()
        operation = nil
        guard let owner, owner.pendingReturn === self else { return }
        owner.pendingReturn = nil
        owner.startup.returnEnded = nil
        if viewer?.session === owner, policy.ownsConnection() {
            owner.startup.requestReturnRelease(from: owner)
        }
        owner.stop()
        if notify {
            // The viewer's disconnect handler can close the SSH parent.
            // Finish this attempt's display release before notifying it.
            Task { [weak viewer, weak owner] in
                guard let owner else { return }
                await owner.stopDrain?.value
                guard let viewer, viewer.session === owner, owner.videoSurfaceHandler != nil else { return }
                owner.stateHandler?("Disconnected", ["failureStage": 102])
            }
        }
    }
}
#endif
