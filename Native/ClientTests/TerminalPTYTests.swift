import XCTest
import NIO
import NIOConcurrencyHelpers
@preconcurrency import NIOSSH
@preconcurrency @testable import Citadel
#if os(iOS)
@testable import Mac_Companion
#else
@testable import MacCompanion
#endif

/// The test owns both ends of a real loopback SSH connection. Nothing replies
/// automatically: each test controls the PTY and shell decisions separately.
private final class TerminalPTYPeer: ChannelInboundHandler, Sendable {
    typealias InboundIn = SSHChannelData
    enum Request: String, Decodable { case environment, pty, shell }
    let requests = NIOLockedValueBox<[Request]>([])
    let child = NIOLockedValueBox<Channel?>(nil)

    func handlerAdded(context: ChannelHandlerContext) { child.withLockedValue { $0 = context.channel } }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case is SSHChannelRequestEvent.EnvironmentRequest: requests.withLockedValue { $0.append(.environment) }
        case let event as SSHChannelRequestEvent.PseudoTerminalRequest:
            XCTAssertTrue(event.wantReply)
            requests.withLockedValue { $0.append(.pty) }
        case let event as SSHChannelRequestEvent.ShellRequest:
            XCTAssertTrue(event.wantReply)
            requests.withLockedValue { $0.append(.shell) }
        default: context.fireUserInboundEventTriggered(event)
        }
    }
    func reply(accept: Bool = true) async throws {
        let channel = try XCTUnwrap(child.withLockedValue { $0 })
        if accept { try await channel.triggerUserOutboundEvent(ChannelSuccessEvent()).get() }
        else { try await channel.triggerUserOutboundEvent(ChannelFailureEvent()).get() }
    }
}

private func waitForPTY(_ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while try await !condition() {
        guard ContinuousClock.now < deadline else { throw ChannelError.connectTimeout(.seconds(3)) }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func withPTYPeer(watchdogTimeout: TimeAmount = .seconds(8),
                         _ body: (SSHClient, TerminalPTYPeer) async throws -> Void) async throws {
    let peer = TerminalPTYPeer(), probe = FilesDirectoryTestProbe()
    let server = try await filesDirectoryTestServer(probe: probe, initializeChild: { $0.pipeline.addHandler(peer) })
    do {
        let port = try XCTUnwrap(server.localAddress?.port)
        let client = try await SSHClient.connect(to: .init(host: "127.0.0.1", port: port,
            authenticationMethod: { .passwordBased(username: "synthetic", password: "synthetic-only") },
            hostKeyValidator: .acceptAnything()))
        let transport = client.session.channel
        let watchdog = transport.eventLoop.scheduleTask(in: watchdogTimeout) { transport.close(promise: nil) }
        defer { watchdog.cancel() }
        do { try await body(client, peer) }
        catch { try? await client.close(); throw error }
        try await client.close()
    } catch {
        try? await server.close()
        await probe.shutdown()
        throw error
    }
    try await server.close()
    await probe.shutdown()
}

private func terminalRequest() -> SSHChannelRequestEvent.PseudoTerminalRequest {
    .init(wantReply: true, term: "xterm", terminalCharacterWidth: 80, terminalRowHeight: 24,
          terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: .init([:]))
}

final class TerminalPTYTests: XCTestCase {
    func testIndexedInteractiveSetupCases() async throws {
        struct Profile: Decodable {
            struct Setup: Decodable {
                struct Case: Decodable {
                    enum Reply: String, Decodable { case accept, refuse, silence, cancel }
                    enum Outcome: String, Decodable { case ready, refused, timedOut, cancelled }
                    let replies: [Reply]
                    let outcome: Outcome
                }
                let deadlineSeconds: Int64
                let requestOrder: [TerminalPTYPeer.Request]
                let cases: [Case]
            }
            let terminalSetup: Setup
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let setup = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: url)).terminalSetup
        for scenario in setup.cases {
            try await withPTYPeer(watchdogTimeout: .seconds(setup.deadlineSeconds + 5)) { client, peer in
                let ready = NIOLockedValueBox(false)
                let task = Task { try await client.withPTY(terminalRequest()) { _, _ in ready.withLockedValue { $0 = true } } }
                defer { task.cancel() }
                for (index, reply) in scenario.replies.enumerated() {
                    try await waitForPTY { peer.requests.withLockedValue { $0.count > index } }
                    XCTAssertEqual(peer.requests.withLockedValue { $0 }, Array(setup.requestOrder.prefix(index + 1)))
                    XCTAssertFalse(ready.withLockedValue { $0 })
                    switch reply {
                    case .accept: try await peer.reply()
                    case .refuse: try await peer.reply(accept: false)
                    case .silence: break
                    case .cancel: task.cancel()
                    }
                }
                let outcome: Profile.Setup.Case.Outcome
                do {
                    _ = try await task.value
                    outcome = .ready
                } catch CitadelError.channelFailure { outcome = .refused }
                catch ChannelError.connectTimeout(let timeout) {
                    XCTAssertEqual(timeout, .seconds(setup.deadlineSeconds))
                    outcome = .timedOut
                } catch is CancellationError { outcome = .cancelled }
                XCTAssertEqual(outcome, scenario.outcome)
                XCTAssertEqual(ready.withLockedValue { $0 }, scenario.outcome == .ready)
                try await waitForPTY { peer.child.withLockedValue { $0?.isActive == false } }
            }
        }
    }

    func testReadinessRequiresEnvironmentPTYAndShellReplies() async throws {
        try await withPTYPeer { client, peer in
            let ready = NIOLockedValueBox(false)
            let task = Task { try await client.withPTY(terminalRequest(),
                environment: [.init(wantReply: true, name: "SYNTHETIC", value: "1")]) { _, _ in
                    ready.withLockedValue { $0 = true }
                }
            }
            for expected in [[.environment], [.environment, .pty], [.environment, .pty, .shell]] as [[TerminalPTYPeer.Request]] {
                try await waitForPTY { peer.requests.withLockedValue { $0.count >= expected.count } }
                XCTAssertEqual(peer.requests.withLockedValue { $0 }, expected)
                XCTAssertFalse(ready.withLockedValue { $0 })
                try await peer.reply()
            }
            _ = try await task.value
            XCTAssertTrue(ready.withLockedValue { $0 })
        }
    }

    func testRefusalAtEitherRequestNeverEntersShell() async throws {
        for refuseShell in [false, true] {
            try await withPTYPeer { client, peer in
                let task = Task { try await client.withPTY(terminalRequest()) { _, _ in XCTFail("Refused shell became ready") } }
                try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty] } }
                if refuseShell {
                    try await peer.reply()
                    try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty, .shell] } }
                }
                try await peer.reply(accept: false)
                do { _ = try await task.value; XCTFail("Expected refusal") } catch CitadelError.channelFailure { }
                try await waitForPTY { peer.child.withLockedValue { $0?.isActive == false } }
                XCTAssertTrue(client.isConnected)
            }
        }
    }

    func testSilentShellTimesOutAndCancellationWakesSetup() async throws {
        for cancel in [false, true] {
            try await withPTYPeer { client, peer in
                let timeout: TimeAmount = cancel ? .seconds(30) : .milliseconds(400)
                let task = Task { try await client.withPTY(terminalRequest(), setupTimeout: timeout) { _, _ in
                    XCTFail("Unacknowledged shell became ready")
                } }
                try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty] } }
                try await peer.reply()
                try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty, .shell] } }
                let started = ContinuousClock.now
                if cancel { task.cancel() }
                do { _ = try await task.value; XCTFail("Expected setup to end") }
                catch is CancellationError { XCTAssertTrue(cancel) }
                catch ChannelError.connectTimeout { XCTAssertFalse(cancel) }
                XCTAssertLessThan(started.duration(to: .now), .seconds(2))
                try await waitForPTY { peer.child.withLockedValue { $0?.isActive == false } }
                XCTAssertTrue(client.isConnected)
            }
        }
    }

    func testCancellingStalledRendererRetiresBackpressuredChild() async throws {
        try await withPTYPeer { client, peer in
            let consumerChannel = NIOLockedValueBox<Channel?>(nil)
            let shell = Task { try await client.withPTY(terminalRequest()) { output, writer in
                for try await _ in output {
                    consumerChannel.withLockedValue { $0 = writer.channel }
                    try await Task.sleep(for: .seconds(30))
                }
            } }
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty] } }
            try await peer.reply()
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty, .shell] } }
            try await peer.reply()
            let remote = try XCTUnwrap(peer.child.withLockedValue { $0 })
            let sender = Task {
                let bytes = SSHChannelData(type: .stdErr, data: .byteBuffer(ByteBuffer(repeating: 42, count: 8192)))
                for _ in 0..<384 { try await remote.writeAndFlush(bytes).get() }
            }
            try await waitForPTY {
                guard let channel = consumerChannel.withLockedValue({ $0 }) else { return false }
                return try await !channel.getOption(ChannelOptions.autoRead).get()
            }
            let started = ContinuousClock.now
            shell.cancel()
            do { _ = try await shell.value; XCTFail("Expected cancellation") } catch is CancellationError { }
            try await waitForPTY { !remote.isActive }
            XCTAssertLessThan(started.duration(to: .now), .seconds(2))
            do { try await sender.value; XCTFail("Stalled writes must retire when the child closes") } catch { }
            XCTAssertTrue(client.isConnected)
        }
    }

    func testBackgroundPauseSurvivesChildLowWaterReadAndForegroundDeliversEveryByte() async throws {
        try await withPTYPeer { client, peer in
            let parent = client.session.channel
            try await parent.pipeline.addHandler(TerminalSocketReadGate(), position: .first).get()
            let renderer = parent.eventLoop.makePromise(of: Void.self)
            let reader = NIOLockedValueBox<Channel?>(nil)
            let consumed = NIOLockedValueBox(0)
            let shell = Task {
                var result = Data()
                let status = try await client.withPTY(terminalRequest()) { output, writer in
                    reader.withLockedValue { $0 = writer.channel }
                    try await renderer.futureResult.get()
                    for try await item in output {
                        guard case .stdout(let bytes) = item else { XCTFail("Expected stdout"); continue }
                        result.append(contentsOf: bytes.readableBytesView)
                        consumed.withLockedValue { $0 += bytes.readableBytes }
                    }
                }
                XCTAssertEqual(status, 0)
                return result
            }
            var released = false
            defer { if !released { renderer.succeed(()) }; shell.cancel() }
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty] } }
            try await peer.reply()
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty, .shell] } }
            try await peer.reply()
            let remote = try XCTUnwrap(peer.child.withLockedValue { $0 })
            let chunkBytes = 8192, chunks = 512
            let sender = Task {
                for index in 0..<chunks {
                    let data = ByteBuffer(repeating: UInt8(truncatingIfNeeded: index), count: chunkBytes)
                    try await remote.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(data))).get()
                }
                try await remote.triggerUserOutboundEvent(SSHChannelRequestEvent.ExitStatus(exitStatus: 0)).get()
                try await remote.close().get()
            }

            try await waitForPTY {
                guard let child = reader.withLockedValue({ $0 }) else { return false }
                return try await !child.getOption(ChannelOptions.autoRead).get()
            }
            // Enter background with a full child queue. As the renderer drains
            // admitted data, NIOSSH re-enables child reads and calls parent.read().
            try await parent.setOption(ChannelOptions.autoRead, value: false).get()
            released = true
            renderer.succeed(())
            let child = try XCTUnwrap(reader.withLockedValue { $0 })
            try await waitForPTY {
                guard consumed.withLockedValue({ $0 }) >= InteractivePTY.highWatermark else { return false }
                return try await child.getOption(ChannelOptions.autoRead).get()
            }
            try await Task.sleep(for: .milliseconds(100))
            let backgroundBytes = consumed.withLockedValue { $0 }
            XCTAssertLessThanOrEqual(backgroundBytes, InteractivePTY.highWatermark + 2 * 128 * 1024)
            parent.read()
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(consumed.withLockedValue { $0 }, backgroundBytes)
            XCTAssertTrue(remote.isActive)

            try await parent.setOption(ChannelOptions.autoRead, value: true).get()
            try await sender.value
            let result = try await shell.value
            var expected = Data(capacity: chunks * chunkBytes)
            for index in 0..<chunks { expected.append(Data(repeating: UInt8(truncatingIfNeeded: index), count: chunkBytes)) }
            XCTAssertEqual(result, expected)
        }
    }

    func testSlowReaderStopsSSHWindowAndDrainsOrderedOutputThroughClose() async throws {
        try await withPTYPeer { client, peer in
            let loop = client.eventLoop
            let pty = InteractivePTY(loop: loop, request: terminalRequest(), environment: [])
            let opening = Task { try await pty.open(session: client.session, logger: client.logger, timeout: .seconds(5)) }
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty] } }
            try await peer.reply()
            try await waitForPTY { peer.requests.withLockedValue { $0 == [.pty, .shell] } }
            try await peer.reply()
            let channel = try await opening.value
            let remote = try XCTUnwrap(peer.child.withLockedValue { $0 })
            let chunkBytes = 8192, chunks = 384
            let deliveredToSSH = NIOLockedValueBox(0)
            let sender = Task {
                for index in 0..<chunks {
                    let bytes = ByteBuffer(repeating: UInt8(truncatingIfNeeded: index), count: chunkBytes)
                    try await remote.writeAndFlush(SSHChannelData(type: index.isMultiple(of: 2) ? .channel : .stdErr,
                                                                 data: .byteBuffer(bytes))).get()
                    deliveredToSSH.withLockedValue { $0 += chunkBytes }
                }
                try await remote.triggerUserOutboundEvent(SSHChannelRequestEvent.ExitStatus(exitStatus: 0)).get()
                try await remote.close().get()
            }
            // Leave the renderer stopped. The pinned NIOSSH child advertises a
            // 128 KiB receive window; an outstanding read may finish after pausing.
            try await waitForPTY { deliveredToSSH.withLockedValue { $0 >= InteractivePTY.highWatermark } }
            try await Task.sleep(for: .milliseconds(100))
            let reading = try await channel.getOption(ChannelOptions.autoRead).get()
            XCTAssertFalse(reading)
            let buffered = try await loop.submit { pty.bufferedBytes }.get()
            XCTAssertGreaterThanOrEqual(buffered, InteractivePTY.highWatermark)
            XCTAssertLessThanOrEqual(buffered, InteractivePTY.highWatermark + 128 * 1024)
            XCTAssertLessThan(deliveredToSSH.withLockedValue { $0 }, chunks * chunkBytes)

            var position = 0
            while let item = try await pty.next() {
                let bytes: ByteBuffer
                let isStdout: Bool
                switch item {
                case .stdout(let buffer): (bytes, isStdout) = (buffer, true)
                case .stderr(let buffer): (bytes, isStdout) = (buffer, false)
                }
                let index = position / chunkBytes
                XCTAssertEqual(isStdout, index.isMultiple(of: 2))
                XCTAssertTrue(bytes.readableBytesView.allSatisfy { $0 == UInt8(truncatingIfNeeded: index) })
                position += bytes.readableBytes
            }
            try await sender.value
            XCTAssertEqual(position, chunks * chunkBytes)
            let status = try await pty.close()
            XCTAssertEqual(status, 0)
        }
    }
}
