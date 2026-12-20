// Compiled in the offline candidate package only.
import CryptoKit
import Foundation
import RFBProtocol

/// State is confined to the engine actor. Initial envelopes can install a
/// tentative cipher but cannot by themselves authorize a port or user input.
struct ProtectedControlEpoch {
    static let maximumKeys = 64
    private var used: Set<Data> = []
    private(set) var cipher: AppleComCryptionChannel?
    private(set) var confirmed = false
    private var expected: UInt32 = 0
    private(set) var failed = false

    mutating func invalidate() {
        cipher = nil
        confirmed = false
        failed = true
    }

    mutating func install(_ envelope: Data, session: Data) throws -> Data {
        do {
            guard !failed, cipher == nil || confirmed, used.count < Self.maximumKeys,
                  envelope.count == 36, envelope.prefix(4) == Data([0, 0, 0, 1]),
                  session.count == 16 else { throw Self.invalid }
            let wrappedKey = Data(envelope.dropFirst(4).prefix(16))
            let wrappedIV = Data(envelope.suffix(16))
            guard wrappedKey.contains(where: { $0 != 0 }), wrappedIV.contains(where: { $0 != 0 })
            else { throw Self.invalid }
            let wrapper = try AESCBCChannel(sendKey: session, recvKey: session)
            let stream = try wrapper.decryptECBBlock(wrappedKey)
            let iv = try wrapper.decryptECBBlock(wrappedIV)
            guard used.insert(Data(SHA256.hash(data: stream))).inserted else { throw Self.invalid }
            confirmed = false
            expected = 0
            cipher = try AppleComCryptionChannel(key: stream, iv: iv, allowInitialCounterDiscovery: false)
            return stream
        } catch {
            invalidate()
            throw Self.invalid
        }
    }

    /// Leave fragmented records untouched. Once verification fails the
    /// caller must retire this connection, including all pending records.
    mutating func next(in buffer: inout Data) throws -> AppleComCryptionChannel.Record? {
        do {
            guard !failed, let cipher, expected != .max else { throw Self.invalid }
            guard buffer.count >= 2 else { return nil }
            let length = buffer.prefix(2).reduce(0) { ($0 << 8) | Int($1) }
            guard length >= 32, length.isMultiple(of: 16) else { throw Self.invalid }
            guard buffer.count >= 2 + length else { return nil }
            let bytes = Data(buffer.dropFirst(2).prefix(length))
            let record = try cipher.decryptRecord(bytes, expectedPacketID: expected)
            guard record.packetID == expected else { throw Self.invalid }
            buffer.removeFirst(length + 2)
            expected += 1
            confirmed = true
            return record
        } catch {
            invalidate()
            throw Self.invalid
        }
    }

    func ports(in body: Data) throws -> [UInt16] {
        guard confirmed, !failed, body.count == 36, body.starts(with: [0, 1, 0, 1]) else { throw Self.invalid }
        func word(_ offset: Int) -> UInt16 {
            body.dropFirst(offset).prefix(2).reduce(0) { ($0 << 8) | UInt16($1) }
        }
        let audio = word(8), video = word(14)
        guard (5900...5902).contains(audio), (5900...5902).contains(video), audio != video,
              word(10) == 0, word(16) == 0, word(20) == 0, word(22) == 0 else { throw Self.invalid }
        return [audio, video]
    }

    static var invalid: VNCProtocolError {
        .protocolViolation("Protected control unavailable")
    }
}

/// The owning SRTP or SRTCP context holds its lock throughout authentication,
/// decryption and acceptance. A failed packet never allocates a source slot.
struct ProtectedMediaHistory {
    static let maximumSources = 32
    private let generation = UUID()
    private var windows: [UInt32: DesktopReplayWindow] = [:]

    mutating func commit(_ index: UInt64, source: UInt32, kind: DesktopReplayWindow.Context.Kind) throws {
        let origin = DesktopReplayWindow.Context(generation: generation, source: source, direction: .incoming, kind: kind)
        guard windows[source] != nil || windows.count < Self.maximumSources else {
            throw VNCProtocolError.protocolViolation("Media source limit reached")
        }
        var window = windows[source] ?? DesktopReplayWindow(context: origin)
        guard window.accept(index, from: origin, protection: .authenticated) else {
            throw VNCProtocolError.protocolViolation("Stale media index")
        }
        windows[source] = window
    }
}

struct FeedbackCounter {
    private(set) var last: UInt32 = 0
    mutating func next() throws -> UInt32 {
        guard last < 0x7fff_ffff else { throw VNCProtocolError.protocolViolation("Feedback key exhausted") }
        last += 1
        return last
    }
}
