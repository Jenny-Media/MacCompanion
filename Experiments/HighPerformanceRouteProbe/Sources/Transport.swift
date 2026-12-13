import Foundation
import Darwin
import RFBTransport
import RFBProtocol

enum ProbeError: Error { case denied, unavailable, invalidPeer }
// The shared tunnel reports this one error without importing Terminal's UI.
enum TerminalConnectionFailure: Error { case lookup }

final class MediaPath: @unchecked Sendable {
    private let lock = NSLock()
    private let address: String
    private var openCount = 0
    private var acquired = Set<UInt16>()
    private var retired = false
    init(_ address: String) { self.address = address }
    var sockets: Int { lock.withLock { openCount } }
    func retire() { lock.withLock { retired = true } }

    // Check only ports actually acquired by this attempt after engine retirement.
    // No reuse flag, peer, traffic or listener. A conflict prevents another run.
    func portsReleased() -> Bool? {
        let ports = lock.withLock { retired ? acquired : [] }
        guard !ports.isEmpty else { return nil }
        return ports.allSatisfy { port in
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            var source = sockaddr_in()
            source.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            source.sin_family = sa_family_t(AF_INET)
            source.sin_addr.s_addr = INADDR_ANY
            source.sin_port = port.bigEndian
            let size = socklen_t(MemoryLayout<sockaddr_in>.size)
            return withUnsafePointer(to: &source) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, size) == 0 }
            }
        }
    }

    func open(_ host: String, _ remote: UInt16, _ local: UInt16) throws -> Int32 {
        try lock.withLock {
            guard !retired, host == address, remote == local, (5900...5902).contains(remote)
                else { throw ProbeError.invalidPeer }
            var peer = sockaddr_in()
            peer.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            peer.sin_family = sa_family_t(AF_INET)
            peer.sin_port = remote.bigEndian
            guard inet_pton(AF_INET, address, &peer.sin_addr) == 1 else { throw ProbeError.invalidPeer }
            var source = peer
            source.sin_addr.s_addr = INADDR_ANY
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { throw ProbeError.unavailable }
            let size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bound = withUnsafePointer(to: &source) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, size) }
            }
            let connected = bound == 0 && withUnsafePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, size) == 0 }
            }
            guard connected else { Darwin.close(fd); throw ProbeError.unavailable }
            openCount += 1
            acquired.insert(local)
            return fd // PosixUDPChannel owns the connected socket from here.
        }
    }
}

// Use the socket pair already connected to the app's SSH direct-tcpip channel.
// Blocking stream operations run on separate serial queues. Each job owns a
// duplicate, so concurrent shutdown can wake it without a descriptor reuse race.
final class ForwardedStream: RFBConnection, @unchecked Sendable {
    private let tunnel: DirectDesktopSSHTunnel
    private let lock = NSLock()
    private var socket: Int32 = -1
    private var closed = false
    private var handler: (@Sendable (VNCProtocolError) -> Void)?
    private let reads = DispatchQueue(label: "probe.read")
    private let writes = DispatchQueue(label: "probe.write")

    init(_ tunnel: DirectDesktopSSHTunnel) { self.tunnel = tunnel }

    func connect() async throws {
        try lock.withLock {
            guard !closed, socket < 0 else { throw VNCProtocolError.connectionClosed }
            socket = tunnel.takeSocket()
            guard socket >= 0 else { throw VNCProtocolError.connectionClosed }
        }
        tunnel.remote.closeFuture.whenComplete { [weak self] _ in self?.finish(remote: true) }
    }
    func remoteEndpointHost() async -> String? { tunnel.endpoint.address }
    func setDisconnectHandler(_ fn: (@Sendable (VNCProtocolError) -> Void)?) async {
        lock.withLock { handler = fn }
    }
    private func finish(remote: Bool) {
        let notify: (@Sendable (VNCProtocolError) -> Void)? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            if socket >= 0 {
                _ = shutdown(socket, SHUT_RDWR)
                Darwin.close(socket)
                socket = -1
            }
            defer { handler = nil }
            return remote ? handler : nil
        }
        notify?(.connectionClosed)
    }
    func close() async { finish(remote: false) }
    deinit { finish(remote: false) }

    private func job<T: Sendable>(_ queue: DispatchQueue, _ action: @escaping @Sendable (Int32) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let fd = lock.withLock { socket < 0 ? Int32(-1) : dup(socket) }
                guard fd >= 0 else {
                    continuation.resume(throwing: VNCProtocolError.connectionClosed)
                    return
                }
                defer { Darwin.close(fd) }
                continuation.resume(with: Result { try action(fd) })
            }
        }
    }
    private func receive(_ count: Int, exact: Bool) async throws -> Data {
        guard (0...16_777_216).contains(count) else { throw VNCProtocolError.unexpectedMessage }
        if count == 0 { return Data() }
        return try await job(reads) { fd in
            var data = Data(count: count)
            let used = try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Int in
                var offset = 0
                repeat {
                    let n = Darwin.recv(fd, buffer.baseAddress!.advanced(by: offset), count - offset, 0)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { throw VNCProtocolError.connectionClosed }
                    offset += n
                    if !exact { break }
                } while offset < count
                return offset
            }
            data.count = used
            return data
        }
    }
    func read(exactly count: Int) async throws -> Data { try await receive(count, exact: true) }
    func read(upTo maxCount: Int) async throws -> Data { try await receive(min(maxCount, 65536), exact: false) }
    func send(_ data: Data) async throws {
        try await job(writes) { fd in
            try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                var offset = 0
                while offset < data.count {
                    let n = Darwin.send(fd, buffer.baseAddress!.advanced(by: offset), data.count - offset, 0)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { throw VNCProtocolError.connectionClosed }
                    offset += n
                }
            }
        }
    }
}
