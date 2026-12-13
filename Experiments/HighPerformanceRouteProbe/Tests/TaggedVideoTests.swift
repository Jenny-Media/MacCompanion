import XCTest
import VideoToolbox
import CoreImage
import Metal
@testable import RFBRendering

/// Local synthetic pixels only. This never opens an RFB connection.
final class TaggedVideoTests: XCTestCase {
    func testSubmissionLookupIsBoundedSingleUseAndGenerationLocal() {
        var timeline = HEVCPresentationTimeline()
        let early = timeline.nextTagged(source: 11, timestamp: 23)
        let late = timeline.nextTagged(source: 12, timestamp: 23)
        XCTAssertEqual(timeline.take(late, source: 12), 23)
        XCTAssertNil(timeline.take(late, source: 12))
        XCTAssertEqual(timeline.take(early, source: 11), 23)
        let mismatch = timeline.nextTagged(source: 11, timestamp: 24)
        XCTAssertNil(timeline.take(mismatch, source: 12))
        XCTAssertNil(timeline.take(mismatch, source: 11))
        let keys = (0...64).map { timeline.nextTagged(source: 12, timestamp: UInt32($0)) }
        XCTAssertNil(timeline.take(keys[0], source: 12))
        XCTAssertEqual(timeline.take(keys[1], source: 12), 1)
        timeline.reset()
        XCTAssertNil(timeline.take(keys[64], source: 12))
    }

    private final class Encoded: @unchecked Sendable {
        private let lock = NSLock()
        private var sample: CMSampleBuffer?
        func store(_ value: CMSampleBuffer?) { lock.withLock { sample = value } }
        func get() -> CMSampleBuffer? { lock.withLock { sample } }
    }

    struct Light: Decodable, Hashable {
        let top, bottom: Bool
        static let standard = Light(top: true, bottom: false)
    }

    static func makePicture(_ light: Light = .standard) throws -> [Data] {
        var encoder: VTCompressionSession?
        XCTAssertEqual(VTCompressionSessionCreate(allocator: nil, width: 640, height: 480,
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &encoder), noErr)
        let session = try XCTUnwrap(encoder)
        defer { VTCompressionSessionInvalidate(session) }
        XCTAssertEqual(VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering,
                                            value: kCFBooleanFalse), noErr)
        var pixel: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, attributes, &pixel), 0)
        let input = try XCTUnwrap(pixel)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(input, []), 0)
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(input))
        let stride = CVPixelBufferGetBytesPerRow(input)
        memset(bytes, light.top ? 220 : 20, stride * 240)
        memset(bytes.advanced(by: stride * 240), light.bottom ? 220 : 20, stride * 240)
        XCTAssertEqual(CVPixelBufferUnlockBaseAddress(input, []), 0)
        let encoded = Encoded()
        XCTAssertEqual(VTCompressionSessionEncodeFrame(session, imageBuffer: input, presentationTimeStamp: .zero,
            duration: .init(value: 1, timescale: 60), frameProperties: nil, infoFlagsOut: nil) { status, _, result in
                if status == noErr { encoded.store(result) }
            }, noErr)
        XCTAssertEqual(VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid), noErr)
        let sample = try XCTUnwrap(encoded.get())
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(sample))
        var units = [Data]()
        for index in 0..<3 {
            var ptr: UnsafePointer<UInt8>?
            var count = 0
            var prefix: Int32 = 0
            XCTAssertEqual(CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: index,
                parameterSetPointerOut: &ptr, parameterSetSizeOut: &count, parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: &prefix), noErr)
            XCTAssertEqual(prefix, 4)
            units.append(Data(bytes: try XCTUnwrap(ptr), count: count))
        }
        let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
        let length = CMBlockBufferGetDataLength(block)
        var data = [UInt8](repeating: 0, count: length)
        XCTAssertEqual(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &data), noErr)
        var offset = 0
        while offset + 4 <= length {
            let size = data[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
            offset += 4
            guard size >= 2, size <= length - offset else { throw CocoaError(.fileReadCorruptFile) }
            if (data[offset] >> 1) & 0x3f < 32 { units.append(Data(data[offset..<(offset + size)])) }
            offset += size
        }
        XCTAssertEqual(offset, length)
        XCTAssertGreaterThan(units.count, 3)
        return units
    }

    static func checkPicture(_ frame: DesktopVideoUpdates.Complete, timestamp: UInt32,
                             lights: [Light] = [.standard]) {
        XCTAssertEqual(frame.number, 1)
        XCTAssertEqual(frame.timestamp, timestamp)
        XCTAssertEqual(frame.buffers.count, lights.count)
        guard let device = MTLCreateSystemDefaultDevice() else { return XCTFail("Missing Metal device") }
        let ci = CIContext(mtlDevice: device)
        let ordered = frame.buffers.sorted { $0.origin.y < $1.origin.y }
        for (index, item) in zip(lights.indices, ordered) {
            XCTAssertEqual(item.origin, CGPoint(x: 0, y: index * 480))
            checkBand(item.buffer, context: ci, light: lights[index])
        }
    }

    private static func checkBand(_ buffer: CVPixelBuffer, context ci: CIContext, light: Light) {
        let image = CIImage(cvPixelBuffer: buffer)
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 640, height: 480))
        for (y, isLight) in [(80, light.bottom), (400, light.top)] {
            var rgba = [UInt8](repeating: 0, count: 4)
            ci.render(image, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 320, y: y, width: 1, height: 1),
                      format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            XCTAssertEqual(rgba[3], 255)
            for component in rgba.prefix(3) {
                if isLight { XCTAssertGreaterThan(component, 185) }
                else { XCTAssertLessThan(component, 60) }
            }
        }
    }

    func testHEVCRoundTripPreservesRTPGroupAndSource() async throws {
        try await checkSingleBand(buffered: false)
    }

    func testBufferedPicturePreservesRTPGroupAndSource() async throws {
        try await checkSingleBand(buffered: true)
    }

    private func checkSingleBand(buffered: Bool) async throws {
        var nals = try Self.makePicture()
        let slices = nals.count - 3
        if buffered { nals = Array(nals.dropFirst(3) + nals.prefix(3)) }
        let manager = VideoStreamManager()
        let receipt = expectation(description: "Complete decoded picture")
        let output = try XCTUnwrap(DesktopVideoUpdates(size: CGSize(width: 640, height: 480),
            regions: [91: CGRect(x: 0, y: 0, width: 640, height: 480)], stream: 1, media: 1) { frame in
                Self.checkPicture(frame, timestamp: 0x1234abcd)
                receipt.fulfill()
            })
        manager.startStream(streamID: 4, width: 640, height: 480, usesDecodingOrderNumbers: false, numberOfTiles: 1,
            taggedFrame: { buffer, source, time, stream, media in
                XCTAssertEqual(source, 91)
                XCTAssertEqual(time, 0x1234abcd)
                XCTAssertTrue(output.offer(buffer, source: source, timestamp: time, stream: stream, media: media),
                    "stream \(stream) media \(media) \(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer)) " +
                    "format \(String(CVPixelBufferGetPixelFormatType(buffer), radix: 16))")
            }, frameCallback: { _, _ in XCTFail("Untagged output") })
        defer { manager.stopStream() }
        let generation = manager.decodeProgress.streamGeneration
        XCTAssertEqual(generation, 1)
        for (index, nal) in nals.enumerated() {
            let last = index == (buffered ? slices : nals.count) - 1
            var packet = Data([0x80, last ? 0xe4 : 0x64, 0, UInt8(index), 0x12, 0x34, 0xab, 0xcd, 0, 0, 0, 91])
            packet.append(nal)
            XCTAssertFalse(manager.feedRTPData(packet, streamGeneration: generation + 1).isActive)
            let result = manager.feedRTPData(packet, streamGeneration: generation)
            XCTAssertTrue(result.isActive)
            XCTAssertNil(result.errorDescription)
        }
        await fulfillment(of: [receipt], timeout: 5)
        await output.retire()
    }

    func testFourSourcesReorderedBeforeDecodeComposeOneUpdate() async throws {
        let nals = try Self.makePicture()
        let receipt = expectation(description: "Four decoded regions")
        let regions = Dictionary(uniqueKeysWithValues: (1...4).map {
            (UInt32($0), CGRect(x: 0, y: 480 * ($0 - 1), width: 640, height: 480))
        })
        let output = try XCTUnwrap(DesktopVideoUpdates(size: CGSize(width: 640, height: 1920),
            regions: regions, stream: 1, media: 1) { frame in
                XCTAssertEqual(frame.number, 1)
                XCTAssertEqual(frame.timestamp, 0xfedcba98)
                XCTAssertEqual(frame.buffers.map { $0.origin.y }.sorted(), [0, 480, 960, 1440])
                receipt.fulfill()
            })
        let decoder = try XCTUnwrap(DesktopHEVCDecoder(streamID: 4, output: output))
        var sequence = [UInt8: UInt8]()
        func feed(_ nal: Data, source: UInt8, end: Bool) {
            sequence[source, default: 0] += 1
            var packet = Data([0x80, end ? 0xe4 : 0x64, 0, sequence[source]!, 0xfe, 0xdc, 0xba, 0x98, 0, 0, 0, source])
            packet.append(nal.prefix(2))
            packet.append(contentsOf: [0, source])
            packet.append(nal.dropFirst(2))
            let result = decoder.feedSynthetic(packet)
            XCTAssertTrue(result.isActive)
            XCTAssertNil(result.errorDescription)
        }
        for nal in nals.prefix(3) { feed(nal, source: 1, end: false) }
        for source: UInt8 in [4, 1, 3, 2] {
            for index in 3..<nals.count {
                feed(nals[index], source: source, end: index == nals.count - 1)
            }
        }
        await fulfillment(of: [receipt], timeout: 5)
        await output.retire()
        decoder.stop()
        XCTAssertFalse(decoder.feedSynthetic(Data()).isActive)
    }
}
