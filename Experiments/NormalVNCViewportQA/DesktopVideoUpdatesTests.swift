#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
import XCTest
import CoreVideo
import CoreImage
import Metal
@testable import Mac_Companion

@MainActor final class DesktopVideoUpdatesTests: XCTestCase {
    private struct Index: Decodable {
        struct Case: Decodable {
            let `case`: String
            let timestamps, sources, expected: [UInt32]
        }
        let decodedUpdates: [Case]
        let pixelFormats: [String: Bool]
        let losslessPixelFormats: [String]
    }

    private let extent = CGRect(x: 0, y: 0, width: 64, height: 48)
    private var halves: [UInt32: CGRect] {
        [1: CGRect(x: 0, y: 0, width: 64, height: 24), 2: CGRect(x: 0, y: 24, width: 64, height: 24)]
    }

    private func makeBuffer(height: Int, format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, height, format, nil, &result), kCVReturnSuccess)
        return try XCTUnwrap(result)
    }

    func testUpdateAndViewerAcceptTheSamePixelFormats() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-high-performance-v1", withExtension: "json"))
        let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: url))
        var formats = index.pixelFormats
        XCTAssertEqual(index.losslessPixelFormats.count, 8)
        for name in index.losslessPixelFormats { formats[name] = true }
        XCTAssertEqual(formats["x420"], true)
        XCTAssertEqual(formats["444f"], true)
        XCTAssertEqual(formats["L008"], false)
        let context = CIContext(mtlDevice: try XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let red = CIImage(color: CIColor(red: 0.9, green: 0.02, blue: 0.01)).cropped(to: extent)
        let generation = UUID()
        let surface = try XCTUnwrap(DesktopVideoSurface(pixelSize: extent.size, generation: generation))
        XCTAssertEqual(formats.count, 18)
        for (name, accepted) in formats {
            XCTAssertEqual(name.utf8.count, 4)
            let format = name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            // Simulators can lack the allocator for hardware-compressed surfaces.
            // Always exercise the uncompressed formats and the negative control.
            if index.losslessPixelFormats.contains(name), !CVIsCompressedPixelFormatAvailable(format) {
                continue
            }
            var result: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
                              kCVPixelBufferMetalCompatibilityKey as String: true] as CFDictionary
            let status = CVPixelBufferCreate(nil, 64, 48, format, attributes, &result)
            XCTAssertEqual(status, kCVReturnSuccess, name)
            let buffer = try XCTUnwrap(result, name)
            if accepted { context.render(red, to: buffer, bounds: extent, colorSpace: space) }
            let sink = try XCTUnwrap(DesktopVideoUpdates(size: extent.size, regions: [1: extent],
                stream: 2, media: 3) { _ in XCTFail("Delivered after retirement") })
            XCTAssertEqual(sink.offer(buffer, source: 1, timestamp: 1, stream: 2, media: 3), accepted, name)
            sink.retire()
            let band = DesktopVideoBand(buffer: buffer, origin: .zero, generation: generation, update: 1)
            let image = surface.compose([band])
            XCTAssertEqual(image != nil, accepted, name)
            guard let image, accepted else { continue }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 32, y: 24, width: 1, height: 1),
                           format: .RGBA8, colorSpace: space)
            XCTAssertGreaterThan(pixel[0], 170, name)
            XCTAssertLessThan(pixel[1], 80, name)
            XCTAssertLessThan(pixel[2], 80, name)
        }
    }

    func testOnlyOneNativeMonitorGets5KBudget() {
        let rect = CGRect(x: 0, y: 0, width: 5120, height: 2880)
        XCTAssertNil(DesktopVideoUpdates(size: rect.size, regions: [1: rect], stream: 1, media: 1) { _ in })
        XCTAssertNotNil(DesktopVideoUpdates(size: rect.size, regions: [1: rect], stream: 1, media: 1,
                                            nativeMirror: true) { _ in })
        let halves = rect.divided(atDistance: 2560, from: .minXEdge)
        XCTAssertNil(DesktopVideoUpdates(size: rect.size, regions: [1: halves.slice, 2: halves.remainder],
                                         stream: 1, media: 1, nativeMirror: true) { _ in })
    }

    func testBoundedCompleteUpdatesAndRollover() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-high-performance-v1", withExtension: "json"))
        let cases = try JSONDecoder().decode(Index.self, from: Data(contentsOf: url)).decodedUpdates
        XCTAssertEqual(cases.count, 9)
        for row in cases {
            let single = row.case == "single"
            let pixel = try makeBuffer(height: single ? 48 : 24)
            let sink = try XCTUnwrap(DesktopVideoUpdates(size: extent.size, regions: single ? [9: extent] : halves,
                stream: 2, media: 3) { _ in XCTFail("Delivered after retirement") })
            XCTAssertEqual(row.timestamps.count, row.sources.count)
            let completed = zip(row.timestamps, row.sources).compactMap { timestamp, source in
                sink.offer(pixel, source: source, timestamp: timestamp, stream: 2, media: 3) ? timestamp : nil
            }
            XCTAssertEqual(completed, row.expected, row.case)
            sink.retire()
            XCTAssertFalse(sink.offer(pixel, source: 9, timestamp: 2, stream: 2, media: 3))
        }
    }

    func testInvalidRegionAndStaleDecoderCannotComplete() throws {
        for map: [UInt32: CGRect] in [[:], [1: extent, 2: extent], [1: extent.offsetBy(dx: 1, dy: 0)],
                                     [1: CGRect(x: 0, y: 0, width: 64, height: 47)]] {
            XCTAssertNil(DesktopVideoUpdates(size: extent.size, regions: map, stream: 1, media: 1) { _ in })
        }
        let sink = try XCTUnwrap(DesktopVideoUpdates(size: extent.size, regions: halves,
                                                    stream: 2, media: 3) { _ in XCTFail() })
        let pixel = try makeBuffer(height: 24)
        XCTAssertFalse(sink.offer(pixel, source: 1, timestamp: 1, stream: 2, media: 3))
        XCTAssertFalse(sink.offer(pixel, source: 2, timestamp: 1, stream: 1, media: 3))
        XCTAssertFalse(sink.offer(pixel, source: 2, timestamp: 1, stream: 2, media: 2))
        XCTAssertFalse(sink.offer(pixel, source: 3, timestamp: 1, stream: 2, media: 3))
        XCTAssertFalse(sink.offer(try makeBuffer(height: 25), source: 2, timestamp: 1, stream: 2, media: 3))
        let unsupported = try makeBuffer(height: 24, format: kCVPixelFormatType_OneComponent8)
        XCTAssertFalse(sink.offer(unsupported, source: 2, timestamp: 1, stream: 2, media: 3))
        XCTAssertTrue(sink.offer(pixel, source: 2, timestamp: 1, stream: 2, media: 3))
        sink.retire()
    }

    func testRetirementDiscardsQueuedAndPartialOutputBeforeMainThreadDelivery() async throws {
        let sink = try XCTUnwrap(DesktopVideoUpdates(size: extent.size, regions: halves, stream: 2, media: 3) { _ in
            XCTFail("Retired output reached the viewer")
        })
        let pixel = try makeBuffer(height: 24)
        XCTAssertFalse(sink.offer(pixel, source: 1, timestamp: 1, stream: 2, media: 3))
        XCTAssertTrue(sink.offer(pixel, source: 2, timestamp: 1, stream: 2, media: 3))
        XCTAssertFalse(sink.offer(pixel, source: 1, timestamp: 2, stream: 2, media: 3))
        sink.discardPendingOutput()
        XCTAssertFalse(sink.offer(pixel, source: 2, timestamp: 2, stream: 2, media: 3))
        XCTAssertFalse(sink.offer(pixel, source: 1, timestamp: 3, stream: 2, media: 3))
        XCTAssertFalse(sink.offer(pixel, source: 2, timestamp: 3, stream: 2, media: 3))
        await Task { @MainActor in sink.retire() }.value
    }

    func testSlowMainThreadTakesNewestCompleteUpdateOnly() async throws {
        let receipt = expectation(description: "Newest complete desktop")
        receipt.assertForOverFulfill = true
        let sink = try XCTUnwrap(DesktopVideoUpdates(size: extent.size, regions: halves, stream: 2, media: 3) { update in
            XCTAssertEqual(update.number, 250)
            XCTAssertEqual(update.timestamp, 250)
            XCTAssertEqual(update.buffers.map { $0.origin.y }.sorted(), [0, 24])
            receipt.fulfill()
        })
        let pixel = try makeBuffer(height: 24)
        for timestamp: UInt32 in 1...250 {
            XCTAssertFalse(sink.offer(pixel, source: 1, timestamp: timestamp, stream: 2, media: 3))
            XCTAssertTrue(sink.offer(pixel, source: 2, timestamp: timestamp, stream: 2, media: 3))
        }
        // All 250 updates count even while main-actor delivery is queued.
        XCTAssertEqual(sink.completedCount, 250)
        XCTAssertFalse(sink.offer(pixel, source: 2, timestamp: 251, stream: 2, media: 3))
        await fulfillment(of: [receipt], timeout: 2)
        sink.retire()
    }
}
#endif
