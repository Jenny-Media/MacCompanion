#if (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT) || HP_ROUTE_ENGINE_QA
import Foundation

/// Accept verified extended packet indices from the media authenticator.
/// This window cannot authenticate data or infer rollover from a raw sequence.
struct DesktopReplayWindow {
    struct Context: Equatable {
        enum Direction { case incoming, outgoing }
        enum Kind { case video, feedback }
        let generation: UUID
        let source: UInt32
        let direction: Direction
        let kind: Kind
    }
    enum Protection { case authenticated, plaintext, invalidTag }
    let context: Context
    private var newest: UInt64?
    private var occupied: UInt64 = 0

    init(context: Context) { self.context = context }

    mutating func accept(_ index: UInt64, from origin: Context, protection: Protection) -> Bool {
        guard origin == context, protection == .authenticated,
              index < (UInt64(1) << (context.kind == .video ? 48 : 31)) else { return false }
        if let newest, index <= newest {
            let offset = newest - index
            guard offset < 64 else { return false }
            let bit = UInt64(1) << offset
            guard occupied & bit == 0 else { return false }
            occupied |= bit
        } else {
            let distance = index - (newest ?? index)
            occupied = (distance >= 64 ? 0 : occupied << distance) | 1
            newest = index
        }
        return true
    }
}
#endif
