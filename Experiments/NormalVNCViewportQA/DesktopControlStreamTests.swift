#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
import XCTest
import Foundation
@preconcurrency import NIO
@testable import Mac_Companion

/// The peer does not consume inbound bytes. This also lets the suite
/// force backpressure without transferring any desktop or account data.
final class DesktopControlPeer: @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [Channel] = []
    private var losses = 0
    private var server: Channel?
    var accepted: Int { lock.withLock { clients.count } }
    var notifications: Int { lock.withLock { losses } }
    func notify() { lock.withLock { losses += 1 } }

    func start(_ ip: String) async throws -> SocketAddress {
        guard ip == "127.0.0.1" || ip == "::1" else { throw DesktopControlStream.Failure.endpoint }
        let socket = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelOption(ChannelOptions.autoRead, value: false)
            .childChannelOption(ChannelOptions.socketOption(.so_rcvbuf), value: 4096)
            .childChannelInitializer { [weak self] channel in
                guard let self else { return channel.close() }
                self.lock.withLock { self.clients.append(channel) }
                return channel.eventLoop.makeSucceededVoidFuture()
            }.bind(to: SocketAddress(ipAddress: ip, port: 0)).get()
        server = socket
        return try XCTUnwrap(socket.localAddress)
    }

    func connection(index: Int = 0) async throws -> Channel {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if let client = lock.withLock({ clients.indices.contains(index) ? clients[index] : nil }),
               client.isActive { return client }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw DesktopControlStream.Failure.deadline
    }

    func close() async {
        if let server { try? await server.close().get() }
        for client in lock.withLock({ clients }) { try? await client.close().get() }
    }
}

@MainActor final class DesktopControlStreamTests: XCTestCase {
    private typealias Stream = DesktopControlStream

    func testOnlySilentServerInitCanTriggerOneGreetingOnTheSamePeer() async throws {
        for partial in [false, true] {
            let peer = DesktopControlPeer()
            let address = try await peer.start(partial ? "::1" : "127.0.0.1")
            let stream = Stream(target: address, until: .now + .seconds(6),
                                operationBudget: .seconds(4), live: { true })
            do {
                try await stream.connect()
                try await stream.claim(expected: address)
                let original = try await peer.connection()
                let header = Data(repeating: 42, count: 24)
                let result = Task { try await stream.readServerInitHeader(exactly: header.count) }
                if partial {
                    try await original.writeAndFlush(ByteBuffer(bytes: header.prefix(1))).get()
                    try await Task.sleep(for: .milliseconds(1800))
                } else {
                    let greeting = try await peer.connection(index: 1)
                    try await greeting.writeAndFlush(ByteBuffer(bytes: "RFB 003.889\n".utf8)).get()
                }
                try await original.writeAndFlush(ByteBuffer(bytes: header.dropFirst(partial ? 1 : 0))).get()
                let received = try await result.value
                XCTAssertEqual(received, header)
                XCTAssertEqual(peer.accepted, partial ? 1 : 2)
                let active = await stream.peer()
                XCTAssertEqual(active, address)
            } catch {
                XCTFail("ServerInit handoff failed: \(error)")
            }
            await stream.close()
            await peer.close()
        }
    }

    func testCancelledServerInitCannotOpenAnotherConnection() async throws {
        let peer = DesktopControlPeer()
        let address = try await peer.start("127.0.0.1")
        let stream = Stream(target: address, until: .now + .seconds(6),
                            operationBudget: .seconds(4), live: { true })
        do {
            try await stream.connect()
            try await stream.claim(expected: address)
            _ = try await peer.connection()
            let read = Task { try await stream.readServerInitHeader(exactly: 24) }
            try await Task.sleep(for: .milliseconds(80))
            await stream.close()
            await expect(.closed) { _ = try await read.value }
            try await Task.sleep(for: .milliseconds(1500))
            XCTAssertEqual(peer.accepted, 1)
        } catch {
            XCTFail("Failed to run cancelled handoff: \(error)")
        }
        await stream.close()
        await peer.close()
    }

    private struct Fixture: Decodable {
        struct Control: Decodable {
            let transferLimit, chunkLimit: Int
            let outcomes: [String: String]
        }
        let controlStream: Control
    }

    private func expect(_ reason: Stream.Failure, _ action: () async throws -> Void) async {
        do {
            try await action()
            XCTFail("Expected a control failure")
        } catch {
            XCTAssertEqual(error as? Stream.Failure, reason)
        }
    }

    func testIndexedControlOperations() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-high-performance-v1", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).controlStream
        XCTAssertEqual(fixture.transferLimit, Stream.transferLimit)
        XCTAssertEqual(fixture.chunkLimit, Stream.chunkLimit)
        XCTAssertEqual(fixture.outcomes.count, 21)
        for (name, expected) in fixture.outcomes.sorted(by: { $0.key < $1.key }) {
            let peer = DesktopControlPeer()
            let destination = try await peer.start(name == "orderedIPv6" ? "::1" : "127.0.0.1")
            let deadline: Duration
            switch name {
            case "expiredBeforeDial": deadline = .zero
            case "partialExactRead": deadline = .milliseconds(500)
            default: deadline = .seconds(5)
            }
            let shortBudget = name.hasPrefix("presented") || name == "unpresentedBoundary" || name == "blockedWriter"
            let stream = Stream(target: destination, until: .now + deadline,
                                operationBudget: shortBudget ? .milliseconds(500) : .seconds(3),
                                live: { true })
            await stream.setDisconnectHandler { _ in peer.notify() }
            do {
                let result = try await exercise(name, stream: stream, destination: destination, peer: peer)
                XCTAssertEqual(result, expected, name)
            } catch {
                XCTFail("Unexpected result in control case " + name)
            }
            await stream.close()
            await stream.close()
            let closed = await stream.peer()
            XCTAssertNil(closed, name)
            await expect(.closed) { try await stream.send(Data([1])) }
            await peer.close()
            XCTAssertEqual(peer.notifications, name == "idleRemoteClose" ? 1 : 0, name)
        }
    }

    private func exercise(_ name: String, stream: Stream, destination: SocketAddress,
                          peer: DesktopControlPeer) async throws -> String {
        if name == "explicitRefusal" {
            await peer.close()
            await expect(.refused) { _ = try await stream.connect() }
            return "refused"
        }
        if name == "expiredBeforeDial" {
            await expect(.deadline) { _ = try await stream.connect() }
            XCTAssertEqual(peer.accepted, 0)
            return "deadline"
        }
        let actual = try await stream.connect()
        XCTAssertEqual(actual, destination)
        let server = try await peer.connection()
        if name.hasPrefix("presented") || name == "unpresentedBoundary" {
            try await stream.claim(expected: destination)
            try await stream.protectedControlConfirmed()
            if name != "unpresentedBoundary" && name != "presentedPendingBoundary" {
                stream.desktopPresented()
            }
        }
        let pending: () -> Task<Data, Error> = {
            Task { try await stream.read(exactly: 64) }
        }
        switch name {
        case "unpresentedBoundary":
            await expect(.deadline) { _ = try await stream.readNextProtectedRecord(upTo: 64) }
            return "deadline"
        case "presentedPendingBoundary", "presentedNextBoundary":
            let read = Task { try await stream.readNextProtectedRecord(upTo: 64) }
            if name == "presentedPendingBoundary" {
                try await Task.sleep(for: .milliseconds(50))
                stream.desktopPresented()
            }
            try await Task.sleep(for: .milliseconds(700))
            try await stream.send(Data([70]))
            try await server.writeAndFlush(ByteBuffer(bytes: [71])).get()
            let data = try await read.value
            XCTAssertEqual(data, Data([71]))
            return "complete"
        case "presentedFragmentDrip", "presentedNewRecord":
            try await server.writeAndFlush(ByteBuffer(bytes: [1])).get()
            _ = try await stream.readNextProtectedRecord(upTo: 64)
            try await Task.sleep(for: .milliseconds(320))
            try await server.writeAndFlush(ByteBuffer(bytes: [2])).get()
            _ = try await stream.read(upTo: 64)
            let next = Task {
                if name == "presentedNewRecord" { return try await stream.readNextProtectedRecord(upTo: 64) }
                return try await stream.read(upTo: 64)
            }
            try await Task.sleep(for: .milliseconds(320))
            try? await server.writeAndFlush(ByteBuffer(bytes: [3])).get()
            if name == "presentedNewRecord" {
                let byte = try await next.value
                XCTAssertEqual(byte, Data([3]))
                return "complete"
            }
            await expect(.deadline) { _ = try await next.value }
            return "deadline"
        case "presentedPartialRead":
            try await server.writeAndFlush(ByteBuffer(bytes: [1])).get()
            let first = try await stream.readNextProtectedRecord(upTo: 64)
            XCTAssertEqual(first, Data([1]))
            await expect(.deadline) { _ = try await stream.read(upTo: 64) }
            return "deadline"
        case "presentedBlockedWriter":
            let read = Task { try await stream.readNextProtectedRecord(upTo: 64) }
            try await Task.sleep(for: .milliseconds(50))
            await expect(.deadline) { try await stream.send(Data(count: Stream.transferLimit)) }
            await expect(.deadline) { _ = try await read.value }
            return "deadline"
        case "presentedRemoteClose", "presentedLocalClose":
            let read = Task { try await stream.readNextProtectedRecord(upTo: 64) }
            try await Task.sleep(for: .milliseconds(700))
            let remote = name == "presentedRemoteClose"
            if remote { try await server.close().get() } else { await stream.close() }
            await expect(.closed) { _ = try await read.value }
            return remote ? "closed" : "silent"
        case "orderedIPv4", "orderedIPv6":
            try await server.writeAndFlush(ByteBuffer(bytes: [1, 2, 3])).get()
            let exact = Task { try await stream.read(exactly: 7) }
            try await stream.send(Data([0]))
            try await server.writeAndFlush(ByteBuffer(bytes: [4, 5, 6, 7, 8, 9])).get()
            let prefix = try await exact.value
            XCTAssertEqual(prefix, Data(1...7))
            var suffix = try await stream.read(upTo: Int.max)
            while suffix.count < 2 { suffix.append(try await stream.read(upTo: 2)) }
            XCTAssertEqual(suffix, Data([8, 9]))
            try await stream.protectedControlConfirmed()
            XCTAssertEqual(peer.accepted, 1)
            return "complete"
        case "secondConnect":
            await expect(.consumed) { _ = try await stream.connect() }
            XCTAssertEqual(peer.accepted, 1)
            return "reject"
        case "oversize":
            await expect(.bounds) { _ = try await stream.read(exactly: Stream.transferLimit + 1) }
            await expect(.bounds) { _ = try await stream.read(upTo: 0) }
            await expect(.bounds) { try await stream.send(Data(count: Stream.transferLimit + 1)) }
            return "reject"
        case "partialExactRead":
            let read = pending()
            try await server.writeAndFlush(ByteBuffer(bytes: [1, 2])).get()
            try await Task.sleep(for: .milliseconds(200))
            try await server.writeAndFlush(ByteBuffer(bytes: [3, 4])).get()
            await expect(.deadline) { _ = try await read.value }
            return "deadline"
        case "blockedWriter":
            let write = Task { try await stream.send(Data(count: Stream.transferLimit)) }
            try await server.writeAndFlush(ByteBuffer(bytes: [71])).get()
            let reverse = try await stream.read(exactly: 1)
            XCTAssertEqual(reverse, Data([71]))
            await expect(.deadline) { try await write.value }
            return "deadline"
        case "cancelRead", "localClose", "ownerLoss":
            let read = pending()
            try await Task.sleep(for: .milliseconds(20))
            if name == "cancelRead" { read.cancel() }
            else if name == "localClose" { await stream.close() }
            else { stream.cancel() }
            switch await read.result {
            case .success: XCTFail("A closed connection produced bytes")
            case let .failure(error):
                XCTAssertTrue(error is CancellationError || error as? Stream.Failure == .closed)
            }
            return name == "ownerLoss" ? "stop" : "silent"
        case "idleRemoteClose":
            try await server.close().get()
            let limit = ContinuousClock.now + .seconds(2)
            while peer.notifications == 0, .now < limit { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(peer.notifications, 1)
            return "notifyOnce"
        default: throw Stream.Failure.bounds
        }
    }
}
#endif
