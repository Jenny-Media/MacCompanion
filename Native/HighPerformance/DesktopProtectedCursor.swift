#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import UIKit
import RFBTransport
import os

/// Read synchronously by the control reader, including for partial records.
/// A position is a hint about local aim, never an acknowledgement.
final class DesktopCursorClock: Sendable {
    private struct State {
        var revision: UInt64?
        var reads: UInt64 = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var current: UInt64? { state.withLock { $0.revision } }
    var reads: UInt64 { state.withLock { $0.reads } }
    func sample() -> UInt64? {
        state.withLock {
            $0.reads &+= 1
            return $0.revision
        }
    }
    func attach() { state.withLock { $0.revision = 0 } }
    func retire() { state.withLock { $0.revision = nil } }
    func advance() { state.withLock { if let value = $0.revision { $0.revision = value &+ 1 } } }
}

/// Cursor shapes never enter the HEVC queue or participate in its receipts.
struct DesktopProtectedCursor {
    struct Shape: Sendable {
        let image: CGImage
        let hotspot: CGPoint
        var cost: Int { image.bytesPerRow * image.height }
    }
    enum Change: Sendable {
        case position(CGPoint)
        case shape(Shape?)
        case apple(UInt32, Shape?)
    }
    private var cache = [UInt32: Shape]()
    private var recent = [UInt32]()
    private(set) var bytes = 0
    private(set) var shape: Shape?
    private var pending: (point: CGPoint, revision: UInt64)?
    private(set) var dirty = false

    mutating func apply(_ changes: [Change], revision: UInt64, width: Int, height: Int) {
        for change in changes {
            switch change {
            case .position(let point):
                pending = CGRect(x: 0, y: 0, width: width, height: height).contains(point) ? (point, revision) : nil
            case .shape(let value):
                shape = value
            case let .apple(id, value):
                recent.removeAll { $0 == id }
                if let value {
                    bytes -= cache.removeValue(forKey: id)?.cost ?? 0
                    while recent.count >= 64 || bytes + value.cost > 4 * 1024 * 1024 {
                        guard let oldest = recent.first else { break }
                        recent.removeFirst()
                        bytes -= cache.removeValue(forKey: oldest)?.cost ?? 0
                    }
                    cache[id] = value
                    bytes += value.cost
                }
                shape = cache[id]
                if shape != nil { recent.append(id) }
            }
        }
        dirty = true
    }

    mutating func takePosition(revision: UInt64?) -> CGPoint? {
        defer { pending = nil; dirty = false }
        guard let pending, pending.revision == revision else { return nil }
        return pending.point
    }

    // The transport validates dimensions and exact byte counts before
    // constructing a rectangle. Finish the whole group before publishing.
    @concurrent static func decode(_ rectangles: [TransportSession.CursorRectangle]) async throws -> [Change] {
        try rectangles.map { rect in
            let point = CGPoint(x: rect.x, y: rect.y)
            switch rect.encoding {
            case 1100, -232: return .position(point)
            case 1104:
                let id = rect.body.prefix(4).reduce(UInt32.zero) { $0 << 8 | UInt32($1) }
                return .apple(id, rect.body.count == 8 ? nil : try image(rect, point))
            case -239, -240: return .shape(rect.body.isEmpty ? nil : try image(rect, point))
            default: throw Failure.invalid
            }
        }
    }
    private enum Failure: Error { case invalid }

    private static func image(_ rect: TransportSession.CursorRectangle, _ hotspot: CGPoint) throws -> Shape {
        let width = rect.width, height = rect.height
        let w = Int32(width), h = Int32(height), x = Int32(rect.x), y = Int32(rect.y)
        let count = width * height, length = count * 4
        var pixels = [UInt8](repeating: 0, count: length)
        if rect.encoding == 1104 {
            let data = [UInt8](rect.body.dropFirst(8))
            guard CompanionVNCAppleCursorRGBA(w, h, x, y, data, data.count, &pixels, length)
            else { throw Failure.invalid }
        } else {
            let rich = rect.encoding == -239
            let bytes = [UInt8](rect.body)
            let stride = (width + 7) / 8
            let maskOffset = bytes.count - stride * height
            var mask = [UInt8](repeating: 0, count: count)
            var source = rich ? Array(bytes.prefix(length)) : pixels
            for i in 0..<count {
                let offset = (i / width) * stride + (i % width) / 8
                let bit = UInt8(128) >> ((i % width) % 8)
                mask[i] = bytes[maskOffset + offset] & bit
                if !rich {
                    let rgb = bytes[6 + offset] & bit == 0 ? 3 : 0
                    for c in 0..<3 { source[4 * i + c] = bytes[rgb + 2 - c] }
                }
            }
            guard CompanionVNCCursorRGBA(w, h, 4, x, y, source, length, mask, count, &pixels, length)
            else { throw Failure.invalid }
        }
        let bitmap = CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap,
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw Failure.invalid }
        return Shape(image: image, hotspot: hotspot)
    }
}
#endif
