#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import Foundation
import RFBTransport

/// Optional, one-shot observation of a coordinator action. No log sink,
/// address, session ID, error description or frame data crosses this API.
@MainActor final class DesktopLaunchMetrics {
    enum Stage: String, CaseIterable, Sendable {
        case sshStart, trustPrompt, trustDecision, sshReady, forwarded
        case selection, referenceClosed, directConnected, keyMatched, desktopAccepted
        case controlVerified, udpReady, coveredCapture, layoutConfirmed
        case videoAccepted, decoded, submitted, viewerDeferred, redrawn, presented
        case fallback, retired, standardForwarded, standardStarted, finished
    }
    enum Route: Sendable { case standard, lan, vpn, loopback }
    enum Fallback: String, Sendable {
        case standardOnly, connectionRefused, portsBusy, silent, geometry, decoder
    }
    enum Outcome: Sendable {
        case standard, highPerformance, interrupted, trust, ssh, forwarding
        case protectedSetup, cleanupUnconfirmed
    }
    struct Sample: Sendable {
        let route: Route
        let fallback: Fallback?
        let outcome: Outcome
        let offsetsMS: [Stage: Int]

        let childrenOpened: Int
        var trustMS: Int? { duration(.trustPrompt, .trustDecision) }
        var retirementMS: Int? { duration(.fallback, .retired) }
        var selectionToReadyMS: Int? {
            guard outcome == .highPerformance || outcome == .standard else { return nil }
            return duration(.selection, .finished)
        }
        private func duration(_ start: Stage, _ end: Stage) -> Int? {
            guard let a = offsetsMS[start], let b = offsetsMS[end], b >= a else { return nil }
            return b - a
        }
    }

    typealias Observer = @MainActor (Sample) -> Void
    private let start: ContinuousClock.Instant
    private var observer: Observer?
    private var offsets: [Stage: Int] = [:]
    private var childrenOpened = 0
    private var route = Route.standard
    private var reason: Fallback?

    init(start: ContinuousClock.Instant, observer: @escaping Observer) {
        self.start = start
        self.observer = observer
    }

    func mark(_ stage: Stage, at time: ContinuousClock.Instant = .now) {
        guard observer != nil, time >= start else { return }
        if stage == .forwarded || stage == .standardForwarded { childrenOpened += 1 }
        guard offsets[stage] == nil else { return }
        let parts = start.duration(to: time).components
        offsets[stage] = Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    func selecting(_ route: Route) {
        guard observer != nil, offsets[.selection] == nil else { return }
        self.route = route
        mark(.selection)
    }

    func fallback(_ reason: Fallback) {
        guard observer != nil, self.reason == nil else { return }
        self.reason = reason
        mark(.fallback)
    }

    func failedOpening(_ error: Error) {
        if offsets[.selection] != nil { return finish(.protectedSetup) }
        if error is CancellationError { return finish(.interrupted) }
        switch DirectDesktopSSHTunnel.failureStage(error) {
        case 112, 113: finish(.trust)
        case 114: finish(.forwarding)
        default: finish(.ssh)
        }
    }

    /// For the current failure card only. Never used for connection selection.
    func failureStage(rejection: TransportSession.RejectedStep? = nil) -> Int {
        if reason == .portsBusy && offsets[.standardStarted] == nil { return 143 }
        if reason == .silent && offsets[.standardStarted] == nil { return 144 }
        guard offsets[.desktopAccepted] != nil, offsets[.presented] == nil,
              offsets[.fallback] == nil else { return 0 }
        if rejection == .mediaBeforeProtection { return 124 }
        if offsets[.controlVerified] == nil { return 125 }
        if offsets[.udpReady] == nil { return 126 }
        if offsets[.layoutConfirmed] == nil {
            switch rejection {
            case .displayEnvelope, .displayVersion, .displayCount, .displayLength: return 147
            case .displayPoints, .displayPixels, .originalSize: return 148
            case .displayFlags, .displayState, .originalState, .replacement: return 149
            case .answerEnvelope, .answerSequence, .answerStreams, .answerMarker, .answerHeader,
                 .answerTag, .answerAudio, .answerVideo: return 150
            default: return 127
            }
        }
        if offsets[.videoAccepted] == nil { return 128 }
        if offsets[.decoded] == nil { return 129 }
        return 130
    }

    func finish(_ outcome: Outcome) {
        guard let observer else { return }
        mark(.finished)
        self.observer = nil
        let sample = Sample(route: route, fallback: reason, outcome: outcome, offsetsMS: offsets, childrenOpened: childrenOpened)
        // Keep external observation out of the login, save and teardown call stacks.
        Task { @MainActor in observer(sample) }
    }
}
#endif
