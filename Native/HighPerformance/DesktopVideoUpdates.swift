#if (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT) || HP_ROUTE_ENGINE_QA
import CoreVideo
import Foundation

/// Both the decoder and the Core Image compositor consume the native
/// surface. Never assume a lossless surface has directly readable planes.
@objc(DesktopVideoPixelFormat) final class DesktopVideoPixelFormat: NSObject {
    @objc(acceptsBuffer:) static func accepts(_ buffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        if format == kCVPixelFormatType_32BGRA { return true }
        guard CVPixelBufferGetPlaneCount(buffer) == 2 else { return false }
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
             kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
             kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange,
             kCVPixelFormatType_444YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange,
             kCVPixelFormatType_444YpCbCr10BiPlanarFullRange,
             kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarVideoRange,
             kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarVideoRange,
             kCVPixelFormatType_Lossless_420YpCbCr10PackedBiPlanarFullRange,
             // Lossless 4:4:4 decoder surfaces without named SDK constants.
             0x26387634, 0x26386634, // &8v4, &8f4
             0x26787634, 0x26786634: // &xv4, &xf4
            return true
        default: return false
        }
    }
}

/// One immutable, verified source map per decoder binding. The decoder
/// retains no write access to a pixel buffer after offering it. The lock
/// protects partial updates, the single queued update and the stop fence.
final class DesktopVideoUpdates: @unchecked Sendable {
    struct Complete {
        let number: UInt64
        let timestamp: UInt32
        let buffers: [(origin: CGPoint, buffer: CVPixelBuffer)]
    }

    let stream, media: UInt64
    let size: CGSize
    var sourceCount: Int { regions.count }
    private let regions: [UInt32: CGRect]
    private let lock = NSLock()
    private var partial: [UInt32: [UInt32: CVPixelBuffer]] = [:]
    private var discardThrough: UInt32?
    private var sequence: UInt64 = 0
    var completedCount: UInt64 { lock.withLock { sequence } }
    private var queued: Complete?
    private var deliver: (@MainActor @Sendable (Complete) -> Void)?
#if MACCOMPANION_DEVICE_TRIAL && DEBUG
    private var firstTaggedResult: String?
    var trialProgress: String {
        lock.withLock { sequence > 0 ? "complete" : firstTaggedResult ?? "untagged" }
    }
#endif

    private func reject(_ stage: String) -> Bool {
#if MACCOMPANION_DEVICE_TRIAL && DEBUG
        lock.withLock { if firstTaggedResult == nil { firstTaggedResult = stage } }
#endif
        return false
    }

    static let nativeMirrorPixels = 5120 * 2880

    init?(size: CGSize, regions: [UInt32: CGRect], stream: UInt64, media: UInt64,
          nativeMirror: Bool = false,
          deliver: @escaping @MainActor @Sendable (Complete) -> Void) {
        guard (1...32).contains(regions.count), size.width > 0, size.height > 0,
              size.width.rounded() == size.width, size.height.rounded() == size.height,
              size.width <= 5120, size.height <= 5120, !nativeMirror || regions.count == 1,
              size.width * size.height <= CGFloat(nativeMirror ? Self.nativeMirrorPixels : 3840 * 2160)
        else { return nil }
        let extent = CGRect(origin: .zero, size: size)
        var area: CGFloat = 0
        var seen = [CGRect]()
        for rect in regions.values {
            guard rect.size.width > 0, rect.size.height > 0, rect == rect.integral, extent.contains(rect),
                  !seen.contains(where: { $0.intersects(rect) }) else { return nil }
            seen.append(rect)
            area += rect.width * rect.height
        }
        guard area == size.width * size.height else { return nil }
        self.size = size
        self.stream = stream
        self.media = media
        self.regions = regions
        self.deliver = deliver
    }

    private func after(_ a: UInt32, _ b: UInt32) -> Bool {
        let distance = a &- b
        return distance != 0 && distance < 0x8000_0000
    }

    /// Return true only on completing a distinct source update. This is
    /// neither a GPU submission count nor a presentation count.
    @discardableResult
    func offer(_ buffer: CVPixelBuffer, source: UInt32, timestamp: UInt32, stream: UInt64, media: UInt64) -> Bool {
        guard self.stream == stream, self.media == media, let rect = regions[source]
        else { return reject("binding") }
        guard CVPixelBufferGetWidth(buffer) == Int(rect.width),
              CVPixelBufferGetHeight(buffer) == Int(rect.height) else { return reject("geometry") }
        guard DesktopVideoPixelFormat.accepts(buffer) else { return reject("format") }
        return lock.withLock {
#if MACCOMPANION_DEVICE_TRIAL && DEBUG
            if firstTaggedResult == nil { firstTaggedResult = "assembly" }
#endif
            guard deliver != nil, sequence < UInt64.max,
                  discardThrough.map({ after(timestamp, $0) }) ?? true,
                  partial[timestamp]?[source] == nil else { return false }
            if partial[timestamp] == nil {
                // All live timestamps must be comparable in serial order.
                let keys = Array(partial.keys)
                guard !keys.contains(where: { timestamp &- $0 == 0x8000_0000 }) else { return false }
                if keys.count == 2 {
                    let oldest = after(keys[0], keys[1]) ? keys[1] : keys[0]
                    guard after(timestamp, oldest) else { return false }
                    discardThrough = oldest
                    partial.removeValue(forKey: oldest)
                }
            }
            partial[timestamp, default: [:]][source] = buffer
            guard partial[timestamp]?.count == regions.count,
                  let buffers = partial.removeValue(forKey: timestamp) else { return false }
            discardThrough = timestamp
            partial = partial.filter { after($0.key, timestamp) }
            sequence += 1
            let schedule = queued == nil
            queued = Complete(number: sequence, timestamp: timestamp, buffers: buffers.map {
                (regions[$0.key]!.origin, $0.value)
            })
            // Do not capture the buffers separately in queued tasks. Slow
            // viewers need only the latest complete update for this binding.
            if schedule { Task { @MainActor [weak self] in self?.drain() } }
            return true
        }
    }

    @MainActor private func drain() {
        let (update, callback) = lock.withLock {
            defer { queued = nil }
            return (queued, deliver)
        }
        if let update { callback?(update) }
    }

    @MainActor func retire() { discardPendingOutput() }

    // The offline transport can fence queued frames before yielding its actor.
    // A presentation already executing on the main actor must finish there.
    func discardPendingOutput() {
        lock.withLock {
            partial.removeAll()
            queued = nil
            deliver = nil
        }
    }
}
#endif
