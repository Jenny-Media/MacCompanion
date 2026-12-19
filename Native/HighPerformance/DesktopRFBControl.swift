#if HP_ROUTE_ENGINE_QA || (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA)
import Foundation
@preconcurrency import NIO
import RFBProtocol
import RFBTransport

/// The startup owner has already checked the parent and connected TCP.
/// RFB's connect is a single-use transfer of this stream, never a dial.
actor DesktopRFBControl: RFBConnection {
    private let stream: DesktopControlStream
    private let expected: SocketAddress
    private enum State { case idle, claiming, connected, closed }
    private var state = State.idle

    init(open stream: DesktopControlStream, expected: SocketAddress) async throws {
        try await stream.claim(expected: expected)
        self.stream = stream
        self.expected = expected
    }

    private static func failure(_ error: Error) -> VNCProtocolError {
        switch error as? DesktopControlStream.Failure {
        case .closed: return .connectionClosed
        case .deadline: return .timeout
        case .endpoint, .consumed, .overlap, .bounds: return .protocolViolation("Invalid control stream")
        default: return .ioError("Control stream unavailable")
        }
    }

    func connect() async throws {
        guard state == .idle else { throw VNCProtocolError.connectionClosed }
        state = .claiming
        guard await stream.peer() == expected, state == .claiming, !Task.isCancelled else {
            await close()
            throw VNCProtocolError.connectionClosed
        }
        state = .connected
    }

    func remoteEndpointHost() async -> String? {
        guard state == .connected, let peer = await stream.peer(), peer == expected,
              state == .connected else { return nil }
        return Self.numericHost(peer)
    }

    static func numericHost(_ peer: SocketAddress) -> String? {
        guard let address = peer.ipAddress else { return nil }
        if case let .v6(v6) = peer, v6.address.sin6_scope_id != 0 {
            return address + "%" + String(v6.address.sin6_scope_id)
        }
        return address
    }

    func read(exactly count: Int) async throws -> Data {
        guard state == .connected else { throw VNCProtocolError.connectionClosed }
        do { return try await stream.read(exactly: count) }
        catch { throw Self.failure(error) }
    }

    func read(upTo count: Int) async throws -> Data {
        guard state == .connected else { throw VNCProtocolError.connectionClosed }
        do { return try await stream.read(upTo: count) }
        catch { throw Self.failure(error) }
    }

    func send(_ data: Data) async throws {
        guard state == .connected else { throw VNCProtocolError.connectionClosed }
        do { try await stream.send(data) }
        catch { throw Self.failure(error) }
    }

    func close() async {
        state = .closed
        await stream.close()
    }

    func setDisconnectHandler(_ handler: (@Sendable (VNCProtocolError) -> Void)?) async {
        guard state != .closed else { return }
        if let handler {
            await stream.setDisconnectHandler { handler(Self.failure($0)) }
        } else {
            await stream.setDisconnectHandler(nil)
        }
    }
}

#if os(iOS) && MACCOMPANION_PROTECTED_TRANSPORT_QA
extension DesktopRFBControl: ProtectedRecordConnection {
    func readServerInitHeader(exactly count: Int) async throws -> Data {
        guard state == .connected else { throw VNCProtocolError.connectionClosed }
        do { return try await stream.readServerInitHeader(exactly: count) }
        catch { throw Self.failure(error) }
    }

    func readNextProtectedRecord(upTo count: Int) async throws -> Data {
        guard state == .connected else { throw VNCProtocolError.connectionClosed }
        do { return try await stream.readNextProtectedRecord(upTo: count) }
        catch { throw Self.failure(error) }
    }
}
#endif
#endif
