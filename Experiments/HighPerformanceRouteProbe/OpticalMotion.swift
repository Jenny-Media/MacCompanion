// Offline Mac tool for an independently timed view of MotionTarget.html.
// No capture session, playback, transport dependencies or saved frames.
import AVFoundation
import Foundation

private enum Failure: String, Error {
    case usage = "Usage: optical-motion MOVIE [--rect X Y WIDTH HEIGHT] [--move MILLISECONDS left|center]"
    case asset = "Use a silent local MOV or MP4 with one unrotated video track in real time."
    case image = "Use an upright, fixed target area of at least 400 by 200 pixels."
    case clock = "The observation needs strictly increasing presentation times."
    case insufficient = "Fewer than two consistent samples. Check framing and contrast."
}

private struct Area: Equatable {
    let x, y, width, height: Int
}

private struct Action {
    let ms, marker: Int
}

private struct Draw: Equatable {
    let counter, marker: Int

    init?(levels: [Int], row: Int) {
        // Use the prefix and suffix to calibrate contrast independently in each row.
        let bright = [0, 1, 3, 36, 39].map { levels[$0] }.min()!
        let dark = [2, 4, 5, 35, 37, 38].map { levels[$0] }.max()!
        guard bright - dark >= 64 else { return nil }
        var payload = 0
        var check = 0
        for index in 6..<35 {
            let value = levels[index] - dark
            guard value * 3 <= bright - dark || value * 3 >= 2 * (bright - dark) else { return nil }
            let bit = value * 2 > bright - dark ? 1 : 0
            if index < 27 { payload = payload << 1 | bit }
            let carry = check >> 7
            check = (check << 1 | bit) & 255
            if carry == 1 { check ^= 7 }
        }
        guard check == 0, payload >> 19 == row else { return nil }
        counter = (payload >> 2) & 0x1ffff
        marker = payload & 3
        guard counter < 100_000, marker < 3 else { return nil }
    }
}

private enum Reading {
    case unclear, mixed, consistent(Draw)

    static func read(_ buffer: CVPixelBuffer, rect: Area?) throws -> Reading {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let area = rect ?? Area(x: 0, y: 0, width: w, height: h)
        guard area.x >= 0, area.y >= 0, area.width >= 400, area.height >= 200,
              area.x <= w - area.width, area.y <= h - area.height,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw Failure.image }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure.image }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let dx = area.width / 250, dy = area.height / 160
        var rows = [Draw]()
        for (row, perMille) in [150, 605, 850].enumerated() {
            let y = area.y + area.height * perMille / 1000
            var levels = [Int]()
            for index in 0..<40 {
                let x = area.x + area.width * (11 + 2 * index) / 100
                func level(_ x: Int, _ y: Int) -> Int {
                    let p = base.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
                    return (Int(p[0]) + 2 * Int(p[1]) + Int(p[2])) / 4
                }
                let taps = [level(x, y), level(x - dx, y), level(x + dx, y), level(x, y - dy), level(x, y + dy)]
                levels.append(taps.sorted()[2])
            }
            guard let draw = Draw(levels: levels, row: row + 1) else { return .unclear }
            rows.append(draw)
        }
        return rows[0] == rows[1] && rows[1] == rows[2] ? .consistent(rows[0]) : .mixed
    }
}

private struct Report: Encodable {
    var samples = 0, consistent = 0, mixed = 0, unreadable = 0
    var changes = 0, reversedOrAmbiguous = 0, longHolds = 0, clockGaps = 0
    var durationMS = 0.0, largestSampleGapMS = 0.0, longestHoldMS = 0.0
    var observedChangesPerSecond: Double?
    var delayRangeMS: [Double]?
}

private struct Observation {
    let action: Action?
    private var first: CMTime?
    private var previous: Double?
    private var lastDraw: Draw?
    private var holdStart: Double?
    private var actionClosed = false
    private var report = Report()

    init(action: Action?) { self.action = action }

    mutating func sample(_ reading: Reading, at pts: CMTime) throws {
        guard pts.isNumeric else { throw Failure.clock }
        let origin = first ?? pts
        first = origin
        let ms = CMTimeSubtract(pts, origin).seconds * 1000
        guard ms.isFinite, ms >= 0 else { throw Failure.clock }
        report.samples += 1
        report.durationMS = ms
        let gap = ms - (previous ?? 0)
        if previous != nil && gap <= 0 { throw Failure.clock }
        report.largestSampleGapMS = max(report.largestSampleGapMS, gap)
        if gap > 100.000001 {
            report.clockGaps += 1
            holdStart = nil
        }
        defer { previous = ms }
        switch reading {
        case .unclear: report.unreadable += 1
        case .mixed: report.mixed += 1
        case let .consistent(draw):
            report.consistent += 1
            let delta = (draw.counter + 100_000 - (lastDraw?.counter ?? draw.counter)) % 100_000
            let ambiguous = delta >= 50_000 || (delta == 0 && lastDraw != nil && lastDraw != draw)
            if ambiguous { report.reversedOrAmbiguous += 1 }
            else if delta > 0 { report.changes += 1 }
            if let action, ms >= Double(action.ms), !actionClosed {
                let start = Double(action.ms)
                if ambiguous || holdStart == nil || lastDraw?.marker == action.marker {
                    actionClosed = true
                } else if draw.marker != lastDraw?.marker {
                    actionClosed = true
                    // Both ends of the response bracket must follow the action.
                    if draw.marker == action.marker, let previous, previous >= start {
                        report.delayRangeMS = [previous - start, ms - start]
                    }
                }
            }
            if let start = holdStart, draw == lastDraw, let previous {
                let held = ms - start
                report.longestHoldMS = max(report.longestHoldMS, held)
                if held >= 249.999999 && previous - start < 249.999999 { report.longHolds += 1 }
            } else { holdStart = ms }
            lastDraw = draw
            return
        }
        holdStart = nil
        if let action, ms >= Double(action.ms) { actionClosed = true }
    }

    func finish() throws -> Report {
        guard report.consistent >= 2, report.durationMS > 0 else { throw Failure.insufficient }
        var result = report
        if result.reversedOrAmbiguous == 0 && result.clockGaps == 0 {
            result.observedChangesPerSecond = Double(report.changes) * 1000 / report.durationMS
        }
        return result
    }
}

@main private enum OpticalMotion {
    static func main() async {
        do {
            var args = CommandLine.arguments.dropFirst()
            guard let path = args.popFirst() else { throw Failure.usage }
            var area: Area?
            var action: Action?
            while let option = args.popFirst() {
                switch option {
                case "--rect" where area == nil:
                    let a = args.prefix(4).compactMap { Int($0) }
                    guard a.count == 4 else { throw Failure.usage }
                    area = Area(x: a[0], y: a[1], width: a[2], height: a[3])
                    args = args.dropFirst(4)
                case "--move" where action == nil:
                    guard let time = args.popFirst(), let ms = Int(time), ms > 0,
                          let label = args.popFirst(), label == "left" || label == "center" else { throw Failure.usage }
                    action = Action(ms: ms, marker: label == "left" ? 1 : 2)
                default: throw Failure.usage
                }
            }
            let result = try await analyze(URL(fileURLWithPath: path), area, action)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            print(String(decoding: try encoder.encode(result), as: UTF8.self))
            if result.observedChangesPerSecond == nil || (action != nil && result.delayRangeMS == nil) { exit(1) }
        } catch {
            let reason = (error as? Failure) ?? .asset
            FileHandle.standardError.write(Data((reason.rawValue + "\n").utf8))
            exit(2)
        }
    }

    private static func analyze(_ url: URL, _ rect: Area?, _ action: Action?) async throws -> Report {
        guard ["mov", "mp4"].contains(url.pathExtension.lowercased()),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Failure.asset }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let video = try await asset.loadTracks(withMediaType: .video)
        guard video.count == 1, let track = video.first,
              try await asset.loadTracks(withMediaType: .audio).isEmpty,
              try await track.load(.preferredTransform).isIdentity else { throw Failure.asset }
        for segment in try await track.load(.segments) where !segment.isEmpty {
            let mapping = segment.timeMapping
            guard CMTimeCompare(mapping.target.duration, mapping.source.duration) == 0 else { throw Failure.asset }
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.asset }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        var observation = Observation(action: action)
        var original: Area?
        while let frame = try await provider.next() {
            let reading = try frame.withUnsafeSampleBuffer { buffer in
                guard let image = buffer.imageBuffer else { throw Failure.image }
                let size = Area(x: 0, y: 0, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
                guard original == nil || original == size else { throw Failure.image }
                original = size
                return try Reading.read(image, rect: rect)
            }
            try observation.sample(reading, at: frame.presentationTimeStamp)
        }
        guard reader.status == .completed else { throw Failure.asset }
        return try observation.finish()
    }
}
