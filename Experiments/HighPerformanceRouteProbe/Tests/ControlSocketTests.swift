import XCTest
import Foundation
import Security
import Synchronization
@preconcurrency import NIO
import RFBProtocol
@testable import RFBTransport

/// Control stream integration only. All listeners bind loopback on an
/// OS-assigned port. They reject every login and never store its bytes.
final class ControlSocketTests: XCTestCase {
    private struct Case: Decodable { let query, login: Int }
    private struct Profile: Decodable { let controlSocket: [String: Case] }
    private struct Index: Decodable {
        struct Item: Decodable { let kind, path: String }
        let fixtures: [Item]
    }

    private struct Counts: Sendable {
        var connections = 0
        var closes = 0
        var query = 0
        var login = 0
        var checked = 0
        var live = true
    }
    private final class State: Sendable {
        let counts = Mutex(Counts())
        var snapshot: Counts { counts.withLock { $0 } }
    }

    private final class Peer: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        let state: State
        let expected: Data
        let keyReply: Data
        init(_ state: State, expected: Data, keyReply: Data) {
            self.state = state
            self.expected = expected
            self.keyReply = keyReply
        }

        func channelActive(context: ChannelHandlerContext) {
            state.counts.withLock { $0.connections += 1 }
            let initial = ProtocolVersion.apple.wireBytes() + Data([2, 30, 33])
            context.channel.writeAndFlush(ByteBuffer(bytes: initial), promise: nil)
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            var input = unwrapInboundIn(data)
            let before = state.snapshot
            let count = min(input.readableBytes, expected.count - before.query)
            if count > 0 {
                let received = input.readBytes(length: count)
                guard received == Array(expected[before.query..<(before.query + count)]) else {
                    XCTFail("Unexpected public query")
                    context.close(promise: nil)
                    return
                }
                state.counts.withLock { $0.query += count }
                if before.query + count == expected.count {
                    // No delivery is legal before the direct public-key reply.
                    XCTAssertEqual(input.readableBytes, 0)
                    context.channel.writeAndFlush(ByteBuffer(bytes: keyReply.prefix(3)), promise: nil)
                    context.channel.writeAndFlush(ByteBuffer(bytes: keyReply.dropFirst(3)), promise: nil)
                }
            }
            if input.readableBytes > 0 {
                XCTAssertEqual(before.checked, 1)
                XCTAssertTrue(before.live)
                state.counts.withLock { $0.login += input.readableBytes }
                if before.login < 398, state.snapshot.login >= 398 {
                    context.channel.writeAndFlush(ByteBuffer(bytes: [0, 0, 0, 1]), promise: nil)
                }
            }
        }

        func channelInactive(context: ChannelHandlerContext) {
            state.counts.withLock { $0.closes += 1 }
            context.fireChannelInactive()
        }
    }

    private func publicReply(spki: Bool = false) throws -> Data {
        let options = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
        let key = try XCTUnwrap(SecKeyCreateRandomKey(options, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        func length(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
        if spki {
            struct Shape: Decodable {
                struct Reply: Decodable { let spki2048Prefix: String }
                let publicKeyReply: Reply
            }
            let root = try XCTUnwrap(ProcessInfo.processInfo.environment["HP_PROBE_FIXTURES"])
            let folder = URL(fileURLWithPath: root, isDirectory: true)
            let decoder = JSONDecoder()
            let index = try decoder.decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
            let item = try XCTUnwrap(index.fixtures.first { $0.kind == "directScreenSharing.iosHighPerformance.v1" })
            let shape = try decoder.decode(Shape.self, from: Data(contentsOf: folder.appendingPathComponent(item.path)))
            var prefix = shape.publicKeyReply.spki2048Prefix[...]
            var bytes = Data()
            while !prefix.isEmpty {
                bytes.append(try XCTUnwrap(UInt8(prefix.prefix(2), radix: 16)))
                prefix = prefix.dropFirst(2)
            }
            bytes.append(der)
            return length(bytes.count + 7) + Data([0, 1]) + length(bytes.count) + bytes + Data([0])
        }
        return length(der.count + 7) + Data([1, 0]) + length(der.count) + der + Data([0])
    }

    func testDirectKeyComparisonOnOneConnectedStream() async throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["HP_PROBE_FIXTURES"])
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let decoder = JSONDecoder()
        let index = try decoder.decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let item = try XCTUnwrap(index.fixtures.first { $0.kind == "experiment.iosHPRoute.v1" })
        let profile = try decoder.decode(Profile.self, from: Data(contentsOf: folder.appendingPathComponent(item.path)))
        XCTAssertEqual(profile.controlSocket.count, 6)
        for (name, result) in profile.controlSocket.sorted(by: { $0.key < $1.key }) {
            try await exercise(name, result: result)
        }
    }

    private func exercise(_ name: String, result: Case) async throws {
        let host = name == "rejectedLoginIPv6" ? "::1" : "127.0.0.1"
        let state = State()
        let query = ScriptedRFBConnection()
        let reply = try publicReply(spki: name == "rejectedLoginIPv6")
        await query.enqueueServerBytes(ProtocolVersion.apple.wireBytes() + Data([2, 30, 33]) + reply)
        await query.finishServerStream()
        let reference = try await MacAuthenticator.probeReference(over: query)
        let expected = await query.sentBytes()
        await query.close()
        XCTAssertEqual(expected.count, 27)
        let direct: Data
        switch name {
        case "changedKey": direct = try publicReply()
        case "malformedKey": direct = Data([0, 0, 32, 1])
        case "ownerLostAtComparison", "differentPort", "rejectedLoginIPv4", "rejectedLoginIPv6": direct = reply
        default: return XCTFail("Unrecognized control socket case")
        }
        let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                channel.pipeline.addHandler(Peer(state, expected: expected, keyReply: direct))
            }.bind(to: SocketAddress(ipAddress: host, port: 0)).get()
        let target = try XCTUnwrap(server.localAddress)
        let control = DesktopControlStream(target: target, until: .now + .seconds(5),
                                           operationBudget: .seconds(2), live: { state.snapshot.live })
        do {
            let actual = try await control.connect()
            XCTAssertEqual(actual, target)
            let acceptedBy = ContinuousClock.now + .seconds(2)
            while state.snapshot.connections == 0 && .now < acceptedBy { try await Task.sleep(for: .milliseconds(5)) }
            let key = try DesktopPublicKey(prefix: Array(reply.prefix(4)), body: Array(reply.dropFirst(4)))
            XCTAssertEqual(key.der, reference)
            let check = await DesktopKeyComparison(reference: key, stream: control)
            var required = target
            if name == "differentPort" { required.port = 0 }
            do {
                let stream = try await DesktopRFBControl(open: control, expected: required)
                XCTAssertNotEqual(name, "differentPort")
                do {
                    _ = try await DesktopRFBControl(open: control, expected: required)
                    XCTFail("Second adapter took the socket")
                } catch DesktopControlStream.Failure.consumed {}
                let session = TransportSession(
                    host: host, port: UInt16(try XCTUnwrap(target.port)), password: "synthetic", username: "synthetic",
                    preferredEncodings: ScriptedHighPerformanceMac.encodings, requestsVirtualDisplays: true,
                    connection: stream, datagramProvider: { _, _, _ in
                        XCTFail("Media before successful login")
                        throw DesktopControlStream.Failure.endpoint
                    }, securityPolicy: .macAuthentication, directKeyCheck: { peer, der in
                        guard peer == host else { throw DesktopControlStream.Failure.endpoint }
                        state.counts.withLock {
                            $0.checked += 1
                            if name == "ownerLostAtComparison" { $0.live = false }
                        }
                        let matched = check.consume(der, on: control)
                        XCTAssertFalse(check.consume(der, on: control))
                        guard matched else { throw DesktopControlStream.Failure.endpoint }
                    }, requiresProtectedHighPerformance: true)
                do {
                    try await session.connect()
                    XCTFail("Unexpected session success")
                } catch {
                    if result.login > 0 {
                        guard case VNCProtocolError.authenticationFailed = error else {
                            throw error
                        }
                    }
                }
                await session.disconnect()
                let released = await session.authorityReleased
                XCTAssertTrue(released, name)
            } catch DesktopControlStream.Failure.endpoint where name == "differentPort" {}
        } catch {
            await control.close()
            try? await server.close().get()
            throw error
        }
        await control.close()
        try await server.close().get()
        let deadline = ContinuousClock.now + .seconds(2)
        while state.snapshot.closes == 0 && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let total = state.snapshot
        XCTAssertEqual(total.connections, 1, name)
        XCTAssertEqual(total.closes, 1, name)
        XCTAssertEqual(total.checked, name == "differentPort" || name == "malformedKey" ? 0 : 1, name)
        XCTAssertEqual(total.query, result.query, name)
        XCTAssertEqual(total.login, result.login, name)
    }
}
