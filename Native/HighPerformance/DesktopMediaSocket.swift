#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
import Darwin
import Foundation
@preconcurrency import NIO

/// Short-lived, single-owner lease. An accepting engine assumes responsibility
/// for closure. There is no unconnected or address-resolving send operation.
final class DesktopMediaSocket {
    enum Failure: Error { case occupied, transport }
    let localPort: Int
    let peer: SocketAddress
    private var descriptor: Int32?

    init(owning fd: Int32, localPort: Int, peer: SocketAddress) {
        descriptor = fd
        self.localPort = localPort
        self.peer = peer
    }

    deinit { if let descriptor { Darwin.close(descriptor) } }

    @discardableResult
    func transfer(to adopt: (Int32) -> Bool) -> Bool {
        guard let descriptor else { return false }
        self.descriptor = nil
        if adopt(descriptor) { return true }
        Darwin.close(descriptor)
        return false
    }

    // No negotiated pair exists before the key query. A local bind check
    // cannot take the place of the real, verified offer and connected socket.
    static func hasLocalCapacity(for peer: SocketAddress,
                                 check: (SocketAddress, Int) throws -> Void = checkLocalPort) throws -> Bool {
        do {
            for port in HighPerformanceRoute.mediaPorts {
                try check(peer, port)
            }
            return true
        } catch Failure.occupied {
            return false
        }
    }

    static func checkLocalPort(for peer: SocketAddress, port: Int) throws {
        let fd = try bindLocal(for: peer, port: port)
        guard Darwin.close(fd) == 0 else { throw Failure.transport }
    }

    private static func bindLocal(for remote: SocketAddress, port: Int) throws -> Int32 {
        let family: Int32
        let local: SocketAddress
        switch remote {
        case .v4:
            family = AF_INET
            local = try SocketAddress(ipAddress: "0.0.0.0", port: port)
        case .v6:
            family = AF_INET6
            local = try SocketAddress(ipAddress: "::", port: port)
        default: throw Failure.transport
        }
        let fd = Darwin.socket(family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw Failure.transport }
        do {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.transport }
            let status = local.withSockAddr { Darwin.bind(fd, $0, socklen_t($1)) }
            guard status == 0 else { throw errno == EADDRINUSE ? Failure.occupied : Failure.transport }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    static func connect(to remote: SocketAddress, port: Int) throws -> DesktopMediaSocket {
        let fd = try bindLocal(for: remote, port: port)
        do {
            guard remote.withSockAddr({ Darwin.connect(fd, $0, socklen_t($1)) }) == 0 else { throw Failure.transport }
            let actual = try DesktopSSHSession.connectedPeer(fd)
            var storage = sockaddr_storage()
            var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let bound = try withUnsafeMutablePointer(to: &storage) { buffer in
                let result = buffer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &size)
                }
                let family = Int32(buffer.pointee.ss_family)
                guard result == 0, family == Int32(remote.protocol.rawValue) else { throw Failure.transport }
                if family == AF_INET, size == MemoryLayout<sockaddr_in>.size {
                    return buffer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { SocketAddress($0.pointee) }
                }
                guard family == AF_INET6, size == MemoryLayout<sockaddr_in6>.size else { throw Failure.transport }
                return buffer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { SocketAddress($0.pointee) }
            }
            guard let localPort = bound.port, localPort == port, actual == remote else { throw Failure.transport }
            return DesktopMediaSocket(owning: fd, localPort: localPort, peer: actual)
        } catch {
            Darwin.close(fd)
            throw error
        }
    }
}
#endif
