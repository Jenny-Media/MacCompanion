#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import Foundation
import RFBTransport

/// One observation per binding, armed only by a decoder loss notification.
/// Submissions, decoder output, assembled updates and displayed updates
/// are different clocks. A blocked renderer cannot be repaired by an IDR.
struct DesktopVideoLossRecovery {
    struct Progress: Sendable {
        let submitted, decoded, complete: UInt64
        let gaps: Int
    }
    enum Action { case observe, refresh, finish, exhausted }
    static let interval: Duration = .milliseconds(350)
    private static let waits = [2, 4, 6]  // Samples after each request.
    private var baseline: Progress
    private var stableSamples = 0
    private var requests = 0
    private var remaining = 0
    private var frozenAt: UInt64?
    var blocksInput: Bool { frozenAt != nil }

    init(_ progress: Progress) { baseline = progress }

    mutating func presented(_ number: UInt64) {
        guard let frozenAt, number > frozenAt else { return }
        self.frozenAt = nil
        requests = 0
        remaining = 0
    }

    mutating func sample(_ progress: Progress) -> Action {
        // The decoder coalesces gap callbacks for one second. Keep observing
        // across that interval even if one in-flight picture got through.
        stableSamples = progress.gaps == baseline.gaps ? stableSamples + 1 : 0
        if progress.decoded != baseline.decoded || progress.complete != baseline.complete {
            baseline = progress
            remaining = 0
            return !blocksInput && stableSamples >= 4 ? .finish : .observe
        }
        if remaining > 0 {
            remaining -= 1
            guard remaining == 0 else { return .observe }
        } else {
            // The startup watcher owns the first complete picture. Do not
            // turn a static desktop or an isolated missing packet into a stall.
            guard progress.complete > 0, progress.submitted >= baseline.submitted + 3 else { return .observe }
        }
        guard requests < Self.waits.count else { return .exhausted }
        frozenAt = progress.complete
        remaining = Self.waits[requests]
        requests += 1
        return .refresh
    }
}

/// A receiver belongs to a single verified media configuration. Its gate
/// fences main-actor work synchronously when the transport retires it.
final class DesktopProtectedPicture: Sendable {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var live = true
        private var signalled = false
        @MainActor private var reported = false
        private let current: DesktopProtectedTransport.Current
        private let first: @MainActor @Sendable () -> Void

        init(current: @escaping DesktopProtectedTransport.Current, first: @escaping @MainActor @Sendable () -> Void) {
            self.current = current
            self.first = first
        }

        var active: Bool { lock.withLock { live } }
        func revoke() { lock.withLock { live = false } }

        func accepted() {
            let notify = lock.withLock {
                guard live, !signalled else { return false }
                signalled = true
                return true
            }
            if notify { Task { @MainActor [weak self] in _ = self?.beginDelivery() } }
        }

        /// Decode may finish before the task for the first packet runs.
        /// Both paths publish the same one-time progress event.
        @MainActor func beginDelivery() -> Bool {
            guard active, current() else { return false }
            if !reported {
                reported = true
                first()
            }
            return active && current()
        }
    }

    private let gate: Gate
    private let decoder: ProtectedDesktopDecoder

    init(session: TransportSession, layout: HighPerformanceLayout, streamID: UInt32, regions: [UInt32: CGRect],
         current: @escaping DesktopProtectedTransport.Current,
         authenticated: @escaping @MainActor @Sendable () -> Void,
         deliver: @escaping @MainActor @Sendable (DesktopVideoUpdates.Complete) -> Void) throws {
        let gate = Gate(current: current, first: authenticated)
        let size = CGSize(width: layout.width, height: layout.height)
        guard let decoder = ProtectedDesktopDecoder(session: session, streamID: streamID,
                size: size, regions: regions, nativeMirror: layout.fitsMirror, deliver: { update in
                    if gate.beginDelivery() { deliver(update) }
                }) else { throw DesktopProtectedTransport.Failure.invalidHandshake }
        self.gate = gate
        self.decoder = decoder
    }

    var active: Bool { gate.active }
    var terminalFailure: Bool { decoder.terminalFailure }
    var videoProgress: DesktopVideoLossRecovery.Progress { decoder.videoProgress }

    func observeLoss(_ notify: @escaping @MainActor @Sendable () -> Void) {
        decoder.observeLoss { [gate] in
            Task { @MainActor in
                guard gate.active else { return }
                notify()
            }
        }
    }

    func observeTerminalFailure(_ notify: @escaping @MainActor @Sendable () async -> Void) {
        decoder.observeTerminalFailure { [gate] in
            Task { @MainActor in
                // An error does not count as an authenticated packet.
                guard gate.active else { return }
                await notify()
            }
        }
    }

    /// Install before the receiver can feed any packets. A retired gate
    /// cannot report an error on behalf of the next decoder.
    func observeInitialFailure(_ notify: @escaping @MainActor @Sendable (Bool) async -> Void) {
        decoder.observeInitialFailure { [gate] unavailable in
            Task { @MainActor in
                guard gate.beginDelivery() else { return }
                await notify(unavailable)
            }
        }
    }

#if targetEnvironment(simulator)
    func simulateRuntimeFailure(_ status: OSStatus) -> Bool {
        decoder.simulateRuntimeFailure(status)
    }

    func simulateFirstCreationFailure(_ status: OSStatus) {
        decoder.simulateFirstCreationFailure(status)
    }
#endif

    func install(on session: TransportSession) async throws {
        try await session.installProtectedVideo(sources: decoder.sources, receive: { [self] batch in
            if active, !terminalFailure, decoder.receive(batch), !terminalFailure { gate.accepted() }
        }, retire: { [self] in revoke() })
    }

    func revoke() {
        gate.revoke()
        decoder.revoke()
    }

    func stop() {
        revoke()
        decoder.stop()
    }
}
#endif
