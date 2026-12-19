#if HP_ROUTE_ENGINE_QA || (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_HEVC_DECODER_QA)
import Foundation
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
@testable import RFBRendering
#else
import RFBRendering
#endif
#if HP_ROUTE_ENGINE_QA || MACCOMPANION_PROTECTED_TRANSPORT_QA
import RFBTransport
#endif

/// The lifetime of this decoder is exactly one protected layout binding.
/// Never reconfigure a running decoder to deliver to another binding.
final class DesktopHEVCDecoder: Sendable {
    fileprivate let manager = VideoStreamManager()
    private let output: DesktopVideoUpdates

    init?(streamID: UInt32, output: DesktopVideoUpdates) {
        guard output.sourceCount == 1 || output.sourceCount == 4 else { return nil }
        self.output = output
        manager.startStream(streamID: streamID, width: Int(output.size.width), height: Int(output.size.height),
                            usesDecodingOrderNumbers: output.sourceCount == 4, numberOfTiles: output.sourceCount,
                            taggedFrame: { buffer, source, timestamp, stream, media in
            output.offer(buffer, source: source, timestamp: timestamp, stream: stream, media: media)
        }, frameCallback: { _, _ in
            // Untagged output has no authority to replace a current frame.
        })
        guard manager.decodeProgress.streamGeneration == output.stream,
              manager.currentMediaGeneration == output.media else {
            manager.stopStream()
            return nil
        }
    }

#if HP_ROUTE_ENGINE_QA
    /// Raw, locally encoded RTP is available only to the offline test suite.
    func feedSynthetic(_ packet: Data) -> VideoStreamFeedResult {
        manager.feedRTPData(packet, streamGeneration: output.stream)
    }
#endif

#if HP_ROUTE_ENGINE_QA || MACCOMPANION_PROTECTED_TRANSPORT_QA
    fileprivate func submit(_ packets: [Data]) {
        _ = manager.feedRTPBatch(packets, streamGeneration: output.stream)
    }
#endif

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    fileprivate func observeInitialFailure(_ notify: @escaping @Sendable (Bool) -> Void) {
        let size = output.size
        manager.onInitialSessionFailure = { failure in
            switch failure {
            case let .unavailable(width, height):
                notify(Int(width) == Int(size.width) && Int(height) == Int(size.height))
            case .other: notify(false)
            }
        }
    }
#if targetEnvironment(simulator)
    fileprivate func simulateFirstCreationFailure(_ status: OSStatus) {
        manager.simulateFirstCreationFailure(status)
    }
#endif
#endif

    func stop() {
        manager.stopStream()
    }
}

#if HP_ROUTE_ENGINE_QA || MACCOMPANION_PROTECTED_TRANSPORT_QA
/// A protected batch can only be submitted to its original session's decoder.
final class ProtectedDesktopDecoder: Sendable {
    private let owner: ProtectedVideoOwner
    private let decoder: DesktopHEVCDecoder
    private let output: DesktopVideoUpdates
    let sources: Set<UInt32>

    init?(session: TransportSession, streamID: UInt32, size: CGSize, regions: [UInt32: CGRect],
          nativeMirror: Bool = false, deliver: @escaping @MainActor @Sendable (DesktopVideoUpdates.Complete) -> Void) {
        guard let updates = DesktopVideoUpdates(size: size, regions: regions, stream: 1, media: 1,
                                               nativeMirror: nativeMirror, deliver: deliver),
              let decoder = DesktopHEVCDecoder(streamID: streamID, output: updates) else { return nil }
        self.owner = session.videoOwner
        self.sources = Set(regions.keys)
        self.decoder = decoder
        self.output = updates
    }

    func receive(_ batch: borrowing ProtectedVideoBatch) -> Bool {
        batch.deliver(to: owner, decoder.submit)
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    var terminalFailure: Bool { decoder.manager.hasLatchedDecoderFailure }

    var videoProgress: DesktopVideoLossRecovery.Progress {
        let progress = decoder.manager.decodeProgress
        let loss = decoder.manager.lossStatsSnapshot
        return .init(submitted: progress.submittedFrameCount + UInt64(loss.framesDroppedWhileGated),
                     decoded: progress.decoderOutputCount, complete: output.completedCount, gaps: loss.gapsDetected)
    }

    func observeLoss(_ notify: @escaping @Sendable () -> Void) {
        decoder.manager.onLossDetected = { _ in notify() }
    }

    func observeTerminalFailure(_ notify: @escaping @Sendable () -> Void) {
        decoder.manager.onDecoderFailure = { _ in notify() }
    }

    func observeInitialFailure(_ notify: @escaping @Sendable (Bool) -> Void) {
        decoder.observeInitialFailure(notify)
    }
#if targetEnvironment(simulator)
    func simulateRuntimeFailure(_ status: OSStatus) -> Bool {
        guard let source = sources.first else { return false }
        decoder.manager.simulateDecoderFailureForTesting(status: status, ssrc: source)
        return terminalFailure
    }

    func simulateFirstCreationFailure(_ status: OSStatus) {
        decoder.simulateFirstCreationFailure(status)
    }
#endif
#endif

    func revoke() { output.discardPendingOutput() }
    func stop() {
        revoke()
#if MACCOMPANION_DEVICE_TRIAL && DEBUG
        // Differentiate an incomplete access unit from decoder output that
        // never reached the viewer. No dimensions, timestamps or video data.
        let progress = decoder.manager.decodeProgress
        if progress.decoderOutputCount > 0 { print("DesktopDecode \(output.trialProgress)") }
        else if progress.submittedFrameCount > 0 { print("DesktopDecode submitted") }
        else { print("DesktopDecode waiting") }
#endif
        decoder.stop()
    }
}
#endif
#endif
