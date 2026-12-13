import Foundation

/// Only this closed vocabulary can reach an isolated build 7 report.
public enum ProbeDisplayEvent: String, Codable, Sendable, CaseIterable {
    case offer, configuration, answer, offerShape, answerShape, portChange
    case physical, virtual, displayEnvelope, displayVersion, displayCount, displayID
    case displayFlags, displayPoints, displayBacking, displayCrop, displayOutsideCommand
    case displaySameID, displayWithoutBaseline, displayRequest
    case singlePicture, fourPictures, otherPictures, firstSource, multipleSources
    case beforeAnswer, unexpectedSocket, newControlKey, previousControlKey, controlCounter
    case duplicateOffer, overflow
}

/// Per attempt. A diagnostic has no return path into transport decisions.
public final class ProbeDisplaySequence: @unchecked Sendable {
    static let limit = 32
    private let lock = NSLock()
    private var events: [ProbeDisplayEvent] = []
    private var baseline: UInt32?
    private var pair: UInt32?
    private var requested = false
    private var currentRecord = false
    private var retired = false

    public func snapshot(retire: Bool = false) -> [ProbeDisplayEvent] {
        lock.withLock {
            if retire {
                retired = true
                baseline = nil
                pair = nil
            }
            return events
        }
    }

    private func append(_ event: ProbeDisplayEvent) {
        if events.count < Self.limit { events.append(event) }
        else { events[Self.limit - 1] = .overflow }
    }

    func command() {
        lock.withLock {
            guard !retired else { return }
            requested = true
            append(.displayRequest)
        }
    }

    func configuration(tiles: Int) {
        lock.withLock {
            guard !retired else { return }
            append(.configuration)
            append(tiles == 1 ? .singlePicture : tiles == 4 ? .fourPictures : .otherPictures)
        }
    }

    func controlKey(replacing: Bool) {
        lock.withLock {
            guard !retired else { return }
            if replacing { append(.newControlKey) }
            currentRecord = false
        }
    }

    func previousControl() {
        lock.withLock {
            guard !retired else { return }
            if events.last != .previousControlKey { append(.previousControlKey) }
        }
    }

    func controlCounter(unexpected: Bool) {
        lock.withLock {
            guard !retired, !currentRecord else { return }
            if unexpected { append(.controlCounter) }
            currentRecord = true
        }
    }

    func duplicateOffer() {
        lock.withLock { if !retired { append(.duplicateOffer) } }
    }

    func newVideoSource(first: Bool, awaitingAnswer: Bool, videoSocket: Bool) {
        lock.withLock {
            guard !retired else { return }
            if awaitingAnswer { append(.beforeAnswer) }
            if !videoSocket { append(.unexpectedSocket) }
            append(first ? .firstSource : .multipleSources)
        }
    }

    // Compare the pinned QA profile's single ordinary RFB rectangle.
    // Data slices can have a nonzero start index. Never retain their storage.
    private static func framed(_ data: Data, encoding: UInt16) -> Bool {
        guard data.count >= 18, data.starts(with: [0, 0, 0, 1]),
              data.dropFirst(4).prefix(10).allSatisfy({ $0 == 0 }) else { return false }
        let i = data.startIndex
        return (UInt16(data[i+14]) << 8 | UInt16(data[i+15])) == encoding &&
            18 + (Int(data[i+16]) << 8 | Int(data[i+17])) == data.count
    }

    static func displayEnvelope(_ data: Data) -> Bool {
        framed(data, encoding: 1105)
    }

    func media(_ data: Data, kind: UInt16) {
        lock.withLock {
            guard !retired else { return }
            let body = data.dropFirst(18)
            func word(_ i: Int) -> UInt16 {
                let start = body.startIndex + i
                return UInt16(body[start]) << 8 | UInt16(body[start + 1])
            }
            guard Self.framed(data, encoding: 1010), body.count >= 4,
                  word(0) == 1, word(2) == kind else {
                append(kind == 1 ? .offerShape : .answerShape)
                return
            }
            if kind == 1 {
                guard body.count == 36, (5900...5902).contains(word(8)),
                      (5900...5902).contains(word(14)), word(8) != word(14),
                      word(10) == 0, word(16) == 0, word(20) == 0, word(22) == 0
                else { append(.offerShape); return }
                let value = UInt32(word(8)) << 16 | UInt32(word(14))
                if let pair, value != pair { append(.portChange) }
                if pair == nil { pair = value }
                append(.offer)
            } else {
                guard kind == 2, body.count >= 20, word(8) >= 8, word(10) >= 8,
                      word(12) == 0, body.count == 20 + Int(word(8)) + Int(word(10)),
                      body.dropFirst(20).starts(with: "bplist00".utf8),
                      body.dropFirst(20 + Int(word(8))).starts(with: "bplist00".utf8)
                else { append(.answerShape); return }
                append(.answer)
            }
        }
    }

    func display(_ payload: Data, canonical: Bool, width: UInt16, height: UInt16) {
        lock.withLock {
            guard !retired else { return }
            func word(_ i: Int) -> UInt16 {
                let start = payload.startIndex + i
                return UInt16(payload[start]) << 8 | UInt16(payload[start + 1])
            }
            func long(_ i: Int) -> UInt32 { UInt32(word(i)) << 16 | UInt32(word(i + 2)) }
            if !canonical { append(.displayEnvelope) }
            guard payload.count >= 22, Int(word(0)) + 2 == payload.count else {
                if canonical { append(.displayEnvelope) }
                return
            }
            guard word(2) == 5 else { append(.displayVersion); return }
            guard word(20) == 1, payload.count == 78 else { append(.displayCount); return }
            let id = long(12)
            guard id != 0, id != UInt32.max, id == long(38) else { append(.displayID); return }
            let flags = long(16)
            guard flags & ~UInt32(7) == 0 else { append(.displayFlags); return }
            let virtual = flags & 1 != 0
            guard virtual == requested else { append(.displayOutsideCommand); return }
            guard word(4) > 0, word(6) > 0, !virtual || (word(4) == 1280 && word(6) == 800)
            else { append(.displayPoints); return }
            guard word(8) > 0, word(10) > 0, word(8) == (virtual ? 2560 : width),
                  word(10) == (virtual ? 1600 : height) else { append(.displayBacking); return }
            guard long(42) == 0, word(46) == word(6), word(48) == word(4),
                  long(50) == 0, word(54) == word(10), word(56) == word(8)
            else { append(.displayCrop); return }
            if virtual {
                guard let baseline else { append(.displayWithoutBaseline); return }
                append(baseline == id ? .displaySameID : .virtual)
            } else {
                guard baseline == nil || baseline == id else { append(.displayID); return }
                baseline = id
                append(.physical)
            }
        }
    }
}
