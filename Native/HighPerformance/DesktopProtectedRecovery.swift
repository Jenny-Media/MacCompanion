#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit

/// One return to the same viewer. No generic dialer or saved route choice.
@MainActor final class DesktopProtectedRecovery {
    struct Policy {
        enum VirtualResize { case confirmRestoration, reconnectAfterRelease }
        // Identity is stable through cleanup. Access and eligibility are
        // evaluated separately on foreground return and before admission.
        let ownsConnection: @MainActor () -> Bool
        let eligibility: @MainActor () -> HighPerformanceRoute.Eligibility?
        let restorationConfirmed: @MainActor () async -> Bool
        var virtualResize: VirtualResize = .confirmRestoration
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
                guard current, await drain.value, current, await policy.restorationConfirmed(),
                      current, let eligibility = selection, let previous = owner else {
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
                replacement.returnEnded = { [weak self] in self?.end(notify: true) }
                let remaining = ContinuousClock.now.duration(to: deadline)
                try await replacement.connectProtected(password: password, until: deadline,
                    operationBudget: .seconds(15), mediaBudget: remaining, presentationBudget: remaining,
                    presenting: .init(viewer: viewer, session: next, first: { [weak self] in self?.presented() }))
            } catch {
                end(notify: true)
            }
        }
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
