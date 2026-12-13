#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import Foundation

/// One constant-space accumulator per observed viewer. No frame buffers,
/// owner identities or absolute times leave the current observation.
@MainActor final class DesktopPresentationMetrics {
    enum End: String { case review, interruption, displayChange, hidden, retired }
    struct Sample {
        let end: End
        let frames, unpresentedBetween: UInt64
        let drawableSpanMS: Double
        let longestGapMS: Double?
        let gapsAtLeast250MS: UInt64
        let callbackWindowMS, callbackTailMS: Int

        var framesPerSecond: Double? {
            guard frames > 1, drawableSpanMS > 0 else { return nil }
            return Double(frames - 1) * 1000 / drawableSpanMS
        }
    }
    typealias Observer = @MainActor (Sample) -> Void
    static let gapThresholdMS = 250

    private struct Receipt {
        let update: UInt64
        let drawable: TimeInterval
        let callback: ContinuousClock.Instant
    }
    private struct Interval {
        let first: Receipt
        var last: Receipt
        var frames: UInt64 = 1
        var gaps: UInt64 = 0
        var longest: TimeInterval = 0
    }
    private var interval: Interval?
    let observer: Observer

    init(observer: @escaping Observer) { self.observer = observer }

    func presented(update: UInt64, time: TimeInterval, at now: ContinuousClock.Instant = .now) {
        guard update > 0, time.isFinite, time > 0 else { return }
        let receipt = Receipt(update: update, drawable: time, callback: now)
        guard var current = interval else {
            interval = Interval(first: receipt, last: receipt)
            return
        }
        guard update > current.last.update, time > current.last.drawable, now >= current.last.callback else { return }
        let gap = time - current.last.drawable
        current.frames += 1
        current.longest = max(current.longest, gap)
        if gap * 1000 >= Double(Self.gapThresholdMS) { current.gaps += 1 }
        current.last = receipt
        interval = current
    }

    func finish(_ reason: End, at now: ContinuousClock.Instant = .now) {
        guard let current = interval, now >= current.last.callback else { return }
        interval = nil
        func milliseconds(since start: ContinuousClock.Instant) -> Int {
            let parts = start.duration(to: now).components
            return Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
        }
        // The update sequence advances once per complete decoded desktop,
        // including complete updates coalesced before the main actor drained.
        let sample = Sample(end: reason, frames: current.frames,
            unpresentedBetween: current.last.update - current.first.update - (current.frames - 1),
            drawableSpanMS: (current.last.drawable - current.first.drawable) * 1000,
            longestGapMS: current.frames > 1 ? current.longest * 1000 : nil,
            gapsAtLeast250MS: current.gaps,
            callbackWindowMS: milliseconds(since: current.first.callback),
            callbackTailMS: milliseconds(since: current.last.callback))
        Task { @MainActor [observer] in observer(sample) }
    }
}
#endif
