#if HP_ROUTE_ENGINE_QA || (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT)
import Darwin
import Foundation
import Security
#if HP_ROUTE_ENGINE_QA && canImport(RFBTransport)
@testable import RFBTransport
#endif

enum DesktopKeyFailure: Error {
    case capability, framing, invalidRSA, deadline, transport, retirement
}

struct DesktopSecurityTypes: Sendable {
    let macAuthentication: Bool
    let standard: Bool

    init(_ list: [UInt8]) throws {
        let types = list.dropFirst()
        guard !types.isEmpty, let count = list.first, Int(count) == types.count,
              !types.contains(0), Set(types).count == types.count,
              types.contains(33) || types.contains(30) else { throw DesktopKeyFailure.capability }
        macAuthentication = types.contains(33)
        standard = types.contains(30)
    }
}

/// Only the canonical public representation travels between the two readers.
/// Nothing here accepts a login, retains a private key or confirms possession.
struct DesktopPublicKey: Equatable, Sendable {
    let der: Data

    private static func length(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    static func bodyCount(_ prefix: [UInt8]) throws -> Int {
        guard prefix.count == 4 else { throw DesktopKeyFailure.framing }
        let n = length(prefix[...])
        guard (8...8192).contains(n) else { throw DesktopKeyFailure.framing }
        return n
    }

    init(prefix: [UInt8], body: [UInt8]) throws {
        guard try Self.bodyCount(prefix) == body.count,
              Self.length(body[2..<6]) == body.count - 7, body.last == 0 else {
            throw DesktopKeyFailure.framing
        }
        try self.init(canonicalDER: Data(body.dropFirst(6).dropLast()),
                      version: UInt16(body[0]) << 8 | UInt16(body[1]))
    }

    init(canonicalDER bytes: Data, version: UInt16 = 0x0100) throws {
        guard (1...8185).contains(bytes.count) else { throw DesktopKeyFailure.framing }
        let options = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(bytes as CFData, options as CFDictionary, nil),
              DesktopRSAEnvelope.matches(bytes, version: version, key: key) else {
            throw DesktopKeyFailure.invalidRSA
        }
        der = bytes
    }
}

/// One SSH-derived reference and exactly one checked TCP stream. A failed
/// comparison consumes the reference just as a successful one does.
@MainActor final class DesktopKeyComparison {
    private var reference: DesktopPublicKey?
    private weak var stream: AnyObject?

    init(reference: DesktopPublicKey, stream: AnyObject) {
        self.reference = reference
        self.stream = stream
    }

    func consume(_ candidate: Data, on stream: AnyObject) -> Bool {
        defer { reference = nil; self.stream = nil }
        guard !Task.isCancelled, let reference, self.stream === stream else { return false }
        return candidate == reference.der
    }
}

#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
enum DesktopKeyReply: Sendable {
    case standardOnly
    case key(DesktopPublicKey, standard: Bool)
}

/// The caller owns the authenticated parent. This operation consumes exactly
/// one forwarded child, including on timeout, cancellation or invalid framing.
enum ScreenSharingKeyQuery {
    static func read(_ child: DirectDesktopSSHTunnel, until deadline: ContinuousClock.Instant) async throws -> DesktopKeyReply {
        let result = await withTaskCancellationHandler {
            await Task.detached {
                let fd = child.takeSocket()
                guard fd >= 0 else { throw DesktopKeyFailure.transport }
                defer { Darwin.close(fd) }
                return try Reader(fd: fd, deadline: deadline).exchange()
            }.result
        } onCancel: {
            child.cancelReads()
        }
        let retired = await child.closeStream()
#if MACCOMPANION_DEVICE_TRIAL
        switch result {
        case .success(.key): print("DesktopKey parsed")
        case .success(.standardOnly): print("DesktopKey standard")
        case .failure(let failure as DesktopKeyFailure): print("DesktopKey \(failure)")
        case .failure: print("DesktopKey interrupted")
        }
        if !retired || !child.session.isActive { print("DesktopKey retirement") }
#endif
        guard retired, child.session.isActive else { throw DesktopKeyFailure.retirement }
        try Task.checkCancellation()
        return try result.get()
    }

    private struct Reader {
        let fd: Int32
        let deadline: ContinuousClock.Instant

        func exchange() throws -> DesktopKeyReply {
            var noSignal: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0
            else { throw DesktopKeyFailure.transport }
            let greeting = Array("RFB 003.889\n".utf8)
            guard try receive(greeting.count) == greeting else { throw DesktopKeyFailure.capability }
            try write(greeting)
            let count = try receive(1)
            let types = try DesktopSecurityTypes(count + receive(Int(count[0])))
            guard types.macAuthentication else { return .standardOnly }
            try write([33, 0, 0, 0, 10, 1, 0, 82, 83, 65, 49, 0, 0, 0, 0])
            let prefix = try receive(4)
            let body = try receive(DesktopPublicKey.bodyCount(prefix))
            return .key(try DesktopPublicKey(prefix: prefix, body: body), standard: types.standard)
        }

        func receive(_ count: Int) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: count)
            try bytes.withUnsafeMutableBytes { buffer in
                try transfer(count, event: Int16(POLLIN)) { offset in
                    recv(fd, buffer.baseAddress?.advanced(by: offset), count - offset, MSG_DONTWAIT)
                }
            }
            return bytes
        }

        func write(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBytes { buffer in
                try transfer(buffer.count, event: Int16(POLLOUT)) { offset in
                    send(fd, buffer.baseAddress?.advanced(by: offset), buffer.count - offset, MSG_DONTWAIT)
                }
            }
        }

        func transfer(_ count: Int, event: Int16, operation: (Int) -> Int) throws {
            var position = 0
            while position < count {
                let remaining = ContinuousClock.now.duration(to: deadline)
                guard remaining > .zero else { throw DesktopKeyFailure.deadline }
                let parts = min(remaining, .seconds(1)).components
                let ms = Int32(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
                var item = pollfd(fd: fd, events: event, revents: 0)
                let ready = poll(&item, 1, max(1, ms))
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0, item.revents & event != 0 else { throw DesktopKeyFailure.transport }
                guard ContinuousClock.now < deadline else { throw DesktopKeyFailure.deadline }
                let transferred = operation(position)
                if transferred < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard transferred > 0 else { throw DesktopKeyFailure.transport }
                position += transferred
            }
        }
    }
}
#endif
#endif
