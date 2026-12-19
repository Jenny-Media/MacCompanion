import XCTest
import Foundation
import Security
import CommonCrypto
import Synchronization
import Darwin
import RFBProtocol
@testable import RFBTransport

final class ProtectedTransportTests: XCTestCase {
    private struct Packet: Decodable { let plain, protected: String }
    private struct Step: Decodable {
        let index: Int
        let accepted: Bool
        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            index = try values.decode(Int.self)
            accepted = try values.decode(Bool.self)
        }
    }
    private struct Example: Decodable {
        struct Keys: Decodable { let publicTestMaterial: String; let ssrc: UInt32 }
        struct Login: Decodable { let session, stream, iv: String }
        struct Transition: Decodable { let offer, frame, payload: String }
        struct Epochs: Decodable {
            let first, rotated: Transition
            let unexpectedInitialCounter: String
            let malformedLengths: [UInt16]
        }
        struct Media: Decodable {
            let video, feedback: [String: Packet]
            let anotherVideoSource, anotherFeedbackSource, unencryptedFeedback: Packet
            let videoSteps, feedbackSteps: [Step]
        }
        struct Limits: Decodable { let sources, controlKeys, packetWindow: Int; let feedbackMaximum: UInt32 }
        struct Binding: Decodable { let audio, video: UInt16; let accept: Bool }
        let knownAnswer: Keys
        let controlExample: Login
        let controlEpochs: Epochs
        let authenticatedMedia: Media
        let candidateLimits: Limits
        let candidateBindings: [Binding]
        let offlineRestrictions: [String]
        let sessionBinding: [String: String]
        struct Delivery: Decodable {
            let sources, compoundSources, arrival: [UInt32]
            let regionLight: [TaggedVideoTests.Light]
            let timestamp: UInt32
            let cases: [String: String]
        }
        let videoDelivery: Delivery
        let disabledDiagnostics: [String]
    }
    private func example() throws -> Example {
        struct Index: Decodable {
            struct Item: Decodable { let kind, path: String }
            let fixtures: [Item]
        }
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["HP_PROBE_FIXTURES"])
        let root = URL(fileURLWithPath: directory)
        let json = JSONDecoder()
        let index = try json.decode(Index.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        let item = try XCTUnwrap(index.fixtures.first { $0.kind == "experiment.iosHPRoute.v1" })
        return try json.decode(Example.self, from: Data(contentsOf: root.appendingPathComponent(item.path)))
    }
    private func bytes(_ hex: String) throws -> Data {
        let source = Array(hex.utf8)
        guard source.count.isMultiple(of: 2) else { throw CocoaError(.fileReadCorruptFile) }
        return try Data(stride(from: 0, to: source.count, by: 2).map {
            try XCTUnwrap(UInt8(String(decoding: source[$0...$0+1], as: UTF8.self), radix: 16))
        })
    }

    func testDebugSwitchesAndHostRelayCannotEnableSensitiveLogging() throws {
        let options = try example().disabledDiagnostics
        XCTAssertEqual(Set(options).count, 12)
        XCTAssertFalse(VNCDiagnostics.allowsSensitiveDiagnostics)
        for option in options {
            let environment = [option: "1"]
            XCTAssertNil(VNCDiagnostics.value(for: option, environment: environment))
            XCTAssertFalse(VNCDiagnostics.isEnabled(option, environment: environment))
        }
        VNCLogRelay.install(minimumLevel: .trace) { _, _, _ in XCTFail("Unexpected log delivery") }
        defer { VNCLogRelay.install(sink: nil) }
        XCTAssertFalse(VNCLogRelay.isInstalled)
        let logger = VNCLogger(category: "Offline")
        logger.trace("test")
        logger.debug("test")
        logger.info("test")
        logger.warning("test")
        logger.error("test")
        logger.hexDump("test", data: Data([0]))
    }

    func testCurrentRecordRequiredAfterEveryTransition() throws {
        let fixture = try example()
        let session = try bytes(fixture.controlExample.session)
        var epoch = ProtectedControlEpoch()
        for vector in [fixture.controlEpochs.first, fixture.controlEpochs.rotated] {
            _ = try epoch.install(bytes(vector.offer), session: session)
            XCTAssertFalse(epoch.confirmed)
            let body = Data(try bytes(vector.payload).suffix(36))
            XCTAssertThrowsError(try epoch.ports(in: body))
            let framed = try bytes(vector.frame)
            var input = Data()
            for byte in framed.dropLast() {
                input.append(byte)
                XCTAssertNil(try epoch.next(in: &input))
                XCTAssertFalse(epoch.confirmed)
            }
            input.append(try XCTUnwrap(framed.last))
            let record = try XCTUnwrap(epoch.next(in: &input))
            XCTAssertTrue(input.isEmpty)
            XCTAssertEqual(record.payload, try bytes(vector.payload))
            XCTAssertTrue(epoch.confirmed)
            XCTAssertEqual(try epoch.ports(in: body), [5900, 5901])
        }
        XCTAssertThrowsError(try epoch.install(bytes(fixture.controlEpochs.first.offer), session: session))
        XCTAssertFalse(epoch.confirmed)
    }

    func testInvalidRecordCannotResumeOrAuthorizeFallback() throws {
        let fixture = try example()
        let epochs = fixture.controlEpochs
        let session = try bytes(fixture.controlExample.session)
        let first = try bytes(epochs.first.frame)
        let rotated = try bytes(epochs.rotated.frame)
        var damaged = first
        damaged[damaged.count-1] ^= 1
        var bad = epochs.malformedLengths.map { withUnsafeBytes(of: $0.bigEndian) { Data($0) } }
        bad.append(contentsOf: [damaged, rotated, try bytes(epochs.unexpectedInitialCounter)])
        for invalid in bad {
            var epoch = ProtectedControlEpoch()
            _ = try epoch.install(bytes(epochs.first.offer), session: session)
            var input = invalid
            XCTAssertThrowsError(try epoch.next(in: &input))
            XCTAssertFalse(epoch.confirmed)
            input = first
            XCTAssertThrowsError(try epoch.next(in: &input))
            XCTAssertThrowsError(try epoch.install(bytes(epochs.rotated.offer), session: session))
        }
        for changeKey in [false, true] {
            var epoch = ProtectedControlEpoch()
            _ = try epoch.install(bytes(epochs.first.offer), session: session)
            var input = first
            XCTAssertNotNil(try epoch.next(in: &input))
            if changeKey { _ = try epoch.install(bytes(epochs.rotated.offer), session: session) }
            input = first
            XCTAssertThrowsError(try epoch.next(in: &input))
            XCTAssertFalse(epoch.confirmed)
        }
    }

    func testOnlyVerifiedSingleDisplayPortsAreEligible() throws {
        let fixture = try example()
        var epoch = ProtectedControlEpoch()
        let first = fixture.controlEpochs.first
        _ = try epoch.install(bytes(first.offer), session: bytes(fixture.controlExample.session))
        var input = try bytes(first.frame)
        let record = try XCTUnwrap(epoch.next(in: &input))
        for binding in fixture.candidateBindings {
            var body = Data(record.payload.suffix(36))
            for (index, port) in [(8, binding.audio), (14, binding.video)] {
                body[index] = UInt8(port >> 8)
                body[index + 1] = UInt8(truncatingIfNeeded: port)
            }
            if binding.accept {
                XCTAssertEqual(try epoch.ports(in: body), [binding.audio, binding.video])
            } else {
                XCTAssertThrowsError(try epoch.ports(in: body))
            }
        }
        var twoDisplays = Data(record.payload.suffix(36))
        twoDisplays[20] = 1
        XCTAssertThrowsError(try epoch.ports(in: twoDisplays))
    }

    func testVideoRolloverAndFeedbackReplayWindowsUseAuthenticatedIndices() throws {
        let fixture = try example()
        let media = fixture.authenticatedMedia
        var store = AppleMediaSRTPReceiveContextStore(enforceReplay: true)
        let key = try bytes(fixture.knownAnswer.publicTestMaterial)
        store.beginRebuild()
        let video = try store.context(forMediaKey: key)
        let feedback = try store.feedbackContext(key, role: .receive)
        store.finishRebuild()
        func run(_ steps: [Step], _ packets: [String: Packet], open: (Data) throws -> Data) throws {
            for step in steps {
                let packet = try XCTUnwrap(packets[String(step.index)])
                let wire = try bytes(packet.protected)
                if step.accepted {
                    var altered = wire
                    altered[altered.endIndex - 1] ^= 1
                    XCTAssertThrowsError(try open(altered))
                    XCTAssertEqual(try open(wire), try bytes(packet.plain))
                } else {
                    XCTAssertThrowsError(try open(wire))
                }
            }
        }
        XCTAssertThrowsError(try feedback.unprotect(bytes(media.unencryptedFeedback.protected)))
        try run(media.videoSteps, media.video, open: video.unprotect)
        try run(media.feedbackSteps, media.feedback, open: feedback.unprotect)
        XCTAssertEqual(try video.unprotect(bytes(media.anotherVideoSource.protected)),
                       try bytes(media.anotherVideoSource.plain))
        XCTAssertEqual(try feedback.unprotect(bytes(media.anotherFeedbackSource.protected)),
                       try bytes(media.anotherFeedbackSource.plain))
    }

    func testAnswerRebuildKeepsCurrentKeyHistoryAndFeedbackCounter() throws {
        let fixture = try example()
        let key = try bytes(fixture.knownAnswer.publicTestMaterial)
        let media = fixture.authenticatedMedia
        let video = try bytes(XCTUnwrap(media.video["65535"]).protected)
        let first = try XCTUnwrap(media.feedback["1"])
        let next = try XCTUnwrap(media.feedback["2"])
        let ssrc = fixture.knownAnswer.ssrc
        var store = AppleMediaSRTPReceiveContextStore(enforceReplay: true)
        func rebuild() throws -> (AppleSRTPContext, AppleSRTCPContext, AppleSRTCPContext) {
            store.beginRebuild()
            defer { store.finishRebuild() }
            return try (store.context(forMediaKey: key), store.feedbackContext(key, role: .receive),
                        store.feedbackContext(key, role: .send))
        }
        let (v1, r1, s1) = try rebuild()
        _ = try v1.unprotect(video)
        _ = try r1.unprotect(bytes(first.protected))
        XCTAssertThrowsError(try r1.protect(bytes(first.plain), senderSSRC: ssrc))
        XCTAssertThrowsError(try s1.unprotect(bytes(first.protected)))
        XCTAssertThrowsError(try s1.protect(bytes(first.plain), senderSSRC: ssrc + 1))
        XCTAssertEqual(try s1.protect(bytes(first.plain), senderSSRC: ssrc), try bytes(first.protected))
        let (v2, r2, s2) = try rebuild()
        XCTAssertTrue(v1 === v2 && r1 === r2 && s1 === s2)
        XCTAssertThrowsError(try v2.unprotect(video))
        XCTAssertThrowsError(try r2.unprotect(bytes(first.protected)))
        XCTAssertEqual(try s2.protect(bytes(next.plain), senderSSRC: ssrc), try bytes(next.protected))
        store.removeAll()
        let (v3, r3, s3) = try rebuild()
        XCTAssertFalse(v1 === v3 || r1 === r3 || s1 === s3)
        XCTAssertEqual(AppleMediaSRTPDecryptor.disposition(
            ofPacketAuthenticatedBy: v2, batchGeneration: 2,
            activeGeneration: 3, activeContexts: [v3]), .drop)
    }

    func testExhaustionAndSourceBoundDoNotReopenIndices() throws {
        let limits = try example().candidateLimits
        XCTAssertEqual(ProtectedControlEpoch.maximumKeys, limits.controlKeys)
        XCTAssertEqual(ProtectedMediaHistory.maximumSources, limits.sources)
        var counter = FeedbackCounter(last: limits.feedbackMaximum - 1)
        XCTAssertEqual(try counter.next(), limits.feedbackMaximum)
        XCTAssertThrowsError(try counter.next())
        var history = ProtectedMediaHistory()
        for i in 0..<limits.sources { try history.commit(100, source: UInt32(i), kind: .video) }
        XCTAssertThrowsError(try history.commit(99, source: UInt32(limits.sources), kind: .video))
        XCTAssertThrowsError(try history.commit(100, source: 0, kind: .video))
        XCTAssertThrowsError(try history.commit(100 - UInt64(limits.packetWindow), source: 0, kind: .video))
        try history.commit(101 - UInt64(limits.packetWindow), source: 0, kind: .video)
    }
}

extension ProtectedTransportTests {
    // No network path. The synthetic server owns a new transient key pair.
    // Never read the credential fields, dump the login, or print any keys.
    private struct TestStream: RFBConnection {
        let wire: ScriptedRFBConnection
        let peer: String?
        func remoteEndpointHost() async -> String? { peer }
        func connect() async throws { try await wire.connect() }
        func read(exactly count: Int) async throws -> Data { try await wire.read(exactly: count) }
        func read(upTo max: Int) async throws -> Data { try await wire.read(upTo: max) }
        func send(_ data: Data) async throws { try await wire.send(data) }
        func close() async { await wire.close() }
        func setDisconnectHandler(_ handler: (@Sendable (VNCProtocolError) -> Void)?) async {
            await wire.setDisconnectHandler(handler)
        }
    }

    private actor Handoff {
        private var waiter: CheckedContinuation<Void, Never>?
        private var finished = false
        var suspended: Bool { waiter != nil }
        func pause() async {
            guard !finished else { return }
            await withCheckedContinuation { waiter = $0 }
        }
        func resume() {
            finished = true
            waiter?.resume()
            waiter = nil
        }
    }

    private final class Retirements: Sendable {
        private let total = Mutex(0)
        var count: Int { total.withLock { $0 } }
        func record() { total.withLock { $0 += 1 } }
    }

    private final class SyntheticDesktop: @unchecked Sendable {
        let retirements = Retirements()
        let privateKey: SecKey
        let der: Data
        let sockets = MediaSockets()
        let marks = ProbeMilestones()
        let wire = ScriptedRFBConnection()
        let host = "192.168.1.20"
        let lock = NSLock()
        let handoff = Handoff()
        private var opened: [UInt16] = []
        private var descriptors: [Int32] = []
        var ports: [UInt16] { lock.withLock { opened } }

        func assertClosed() {
            for fd in lock.withLock({ descriptors }) {
                let status = fcntl(fd, F_GETFD)
                let code = errno
                XCTAssertEqual(status, -1)
                XCTAssertEqual(code, EBADF)
            }
        }

        init() throws {
            let settings = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
            privateKey = try XCTUnwrap(SecKeyCreateRandomKey(settings, nil))
            let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
            der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        }

        func datagram(host: String, remote: UInt16, local: UInt16) throws -> Int32 {
            guard host == self.host, remote == local, (5900...5902).contains(remote) else {
                throw ProtectedControlEpoch.invalid
            }
            let fd = try sockets.open(port: remote)
            lock.withLock {
                opened.append(remote)
                descriptors.append(fd)
            }
            return fd
        }

        var greeting: Data { ProtocolVersion.apple.wireBytes() + Data([2, 30, 33]) }

        var publicReply: Data {
            func length(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
            let body = Data([1, 0]) + length(der.count) + der + Data([0])
            return length(body.count) + body
        }

        // This helper accepts only the fixed synthetic connection's outbound
        // login. The session used to wrap the offer never leaves this function.
        func envelope(material: Data, unrelated: Bool) async throws -> Data {
            let output = await wire.sentBytes()
            let start = ProtocolVersion.wireSize + 15
            let packet = output.dropFirst(start)
            guard packet.count >= 398, packet.prefix(4) == Data([0, 0, 1, 138]),
                  packet.dropFirst(140).prefix(2) == Data([0, 1]) else { throw ProtectedControlEpoch.invalid }
            let wrapped = Data(packet.dropFirst(142).prefix(256))
            guard let opened = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, wrapped as CFData, nil),
                  CFDataGetLength(opened) == 16 else { throw ProtectedControlEpoch.invalid }
            var session = opened as Data
            if unrelated { session[0] ^= 1 }
            var result = Data(count: 32)
            var count = 0
            let status = result.withUnsafeMutableBytes { destination in
                material.withUnsafeBytes { input in
                    session.withUnsafeBytes { key in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionECBMode), key.baseAddress, key.count, nil,
                                input.baseAddress, input.count, destination.baseAddress, destination.count, &count)
                    }
                }
            }
            guard status == kCCSuccess, count == 32 else { throw ProtectedControlEpoch.invalid }
            return Data([0, 0, 0, 1]) + result
        }
    }

    private func eventually(_ criterion: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await criterion() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw POSIXError(.ETIMEDOUT)
    }

    func testLoginToBoundControlAndAuthenticatedVideo() async throws {
        let fixture = try example()
        for (scenario, expected) in fixture.sessionBinding.sorted(by: { $0.key < $1.key })
            where scenario != "protectedPicture" && scenario != "protectedRegions" {
            try await runBinding(scenario: scenario, expected: expected, fixture: fixture)
        }
    }

    func testProtectedPictureFromSyntheticLoginThroughVideoToolbox() async throws {
        let fixture = try example()
        let expected = try XCTUnwrap(fixture.sessionBinding["protectedPicture"])
        try await runBinding(scenario: "protectedPicture", expected: expected, fixture: fixture)
    }

    func testFourProtectedRegionsUsingIndividualDatagrams() async throws {
        let fixture = try example()
        let expected = try XCTUnwrap(fixture.sessionBinding["protectedRegions"])
        try await runBinding(scenario: "protectedRegions", expected: expected, fixture: fixture)
    }

    func testReceiverRetiresBeforeLoginAndCannotBeReinstalled() async throws {
        let session = TransportSession(host: "192.168.1.20", port: 5900, password: "",
                                       requiresProtectedHighPerformance: true)
        let retirements = Retirements()
        try await session.installProtectedVideo(sources: [1], receive: { _ in XCTFail("Unexpected packet") },
                                                 retire: retirements.record)
        await session.disconnect()
        await session.disconnect()
        XCTAssertEqual(retirements.count, 1)
        await assertCannotInstall(session, sources: [1])
        let standard = TransportSession(host: "192.168.1.20", port: 5900, password: "")
        await assertCannotInstall(standard, sources: [1])
    }

    private func runBinding(scenario: String, expected: String, fixture: Example) async throws {
        let server = try SyntheticDesktop()
        let referenceStream = ScriptedRFBConnection()
        await referenceStream.enqueueServerBytes(server.greeting + server.publicReply)
        await referenceStream.finishServerStream()
        let reference = try await MacAuthenticator.probeReference(over: referenceStream)
        await referenceStream.close()
        let query = await referenceStream.sentBytes()
        XCTAssertEqual(query.count, 27)
        let peer: String?
        switch scenario {
        case "wrongPeer": peer = "192.168.1.21"
        case "noPeer": peer = nil
        case "wrongSession", "changedRecord", "noEnvelope", "current", "wrongPublicKey", "sessionChoice",
             "secondPortBusy", "cancelAdoption", "protectedPicture", "protectedRegions": peer = server.host
        default: return XCTFail("Missing binding scenario")
        }
        let reply = try scenario == "wrongPublicKey" ? SyntheticDesktop().publicReply : server.publicReply
        let initial = ScriptedHighPerformanceMac.login(serverCommands: [AppleServerCapabilities.displayConfigurationCommand])
        // Remove the password-only handshake and trailing selection commands.
        var serverInit = Data(initial.dropFirst(34).dropLast(12 + 64 + 6 + 76))
        let flags = ServerInit.minWireSize + 5
        let selection = UInt8(AppleServerCapabilities.sessionSelectionFlag)
        XCTAssertEqual(serverInit[flags] & selection, selection)
        if scenario != "sessionChoice" { serverInit[flags] &= ~selection }
        let success = Data(count: 8) + serverInit
        await server.wire.enqueueServerBytes(server.greeting)
        await server.wire.setOnSend { message in
            if message.count == 14 || message.count == 15 { return reply }
            if message.count == 398 { return success }
            return nil
        }
        let transport = TransportSession(
            host: server.host, port: 5900, password: "synthetic", username: "synthetic",
            preferredEncodings: ScriptedHighPerformanceMac.encodings, requestsVirtualDisplays: true,
            connection: TestStream(wire: server.wire, peer: peer), datagramProvider: { [server] host, remote, local in
                if remote == 5901 && scenario == "secondPortBusy" { throw POSIXError(.EADDRINUSE) }
                let fd = try server.datagram(host: host, remote: remote, local: local)
                if remote == 5901 && scenario == "cancelAdoption" { await server.handoff.pause() }
                return fd
            }, securityPolicy: .macAuthentication, directKeyCheck: { [server] host, der in
                guard host == server.host, der == reference else { throw ProtectedControlEpoch.invalid }
            }, milestones: server.marks, requiresProtectedHighPerformance: true)
        await transport.setAppleMediaRoutedRTPSink { _, _ in XCTFail("Generic RTP delivery") }
        await transport.setAppleMediaRoutedRTPBatchSink { _ in XCTFail("Generic batch delivery") }
        if scenario == "cancelAdoption" {
            try await transport.installProtectedVideo(sources: [1], receive: { _ in XCTFail("Premature delivery") },
                retire: server.retirements.record)
        }
        let picture = try await preparePicture(transport, scenario: scenario, spec: fixture.videoDelivery)
        let watchdog = Task {
            try await Task.sleep(for: .seconds(picture == nil ? 3 : 10))
            await server.wire.finishServerStream()
        }
        do {
            try await exercise(transport, server: server, scenario: scenario, expected: expected,
                               fixture: fixture, picture: picture)
        } catch {
            XCTFail("Synthetic binding stopped at \(scenario), stages \(server.marks.snapshot)")
        }
        watchdog.cancel()
        await server.handoff.resume()
        await server.wire.setOnSend(nil)
        await transport.disconnect()
        if let picture {
            XCTAssertTrue(picture.revoked)
            XCTAssertEqual(fixture.videoDelivery.cases["afterRetirement"], "drop")
            await assertCannotInstall(transport, sources: picture.current.sources)
            picture.stop()
        }
        server.assertClosed()
        server.sockets.assertNoPlainReports()
        let retired = await transport.authorityReleased
        XCTAssertTrue(retired, scenario)
        await assertNoAuxiliaryWrites(["secondConnect"], on: transport, server: server)
        server.sockets.closeAll()
    }

    private final class Picture: @unchecked Sendable {
        let current, unrelated: ProtectedDesktopDecoder
        let receipt = XCTestExpectation(description: "Authenticated picture")
        let nals: [UInt32: [Data]]
        let sources: [UInt32]
        private let lock = NSLock()
        private var retired = false
        var revoked: Bool { lock.withLock { retired } }

        init(transport: TransportSession, spec: Example.Delivery, sources: [UInt32]) throws {
            self.sources = sources
            let lights = sources.count == 1 ? [.standard] : spec.regionLight
            guard lights.count == sources.count, Set(lights).count == sources.count else {
                throw ProtectedControlEpoch.invalid
            }
            let bounds = CGRect(x: 0, y: 0, width: 640, height: 480 * sources.count)
            var regions: [UInt32: CGRect] = [:]
            var pictures: [UInt32: [Data]] = [:]
            for (index, source) in sources.enumerated() {
                regions[source] = CGRect(x: 0, y: index * 480, width: 640, height: 480)
                let units = try TaggedVideoTests.makePicture(lights[index])
                if let first = pictures.values.first {
                    guard units.prefix(3) == first.prefix(3) else { throw ProtectedControlEpoch.invalid }
                }
                pictures[source] = units
            }
            nals = pictures
            let other = TransportSession(host: "192.168.1.20", port: 5900, password: "",
                                         requiresProtectedHighPerformance: true)
            unrelated = try XCTUnwrap(ProtectedDesktopDecoder(session: other, streamID: 4, size: bounds.size,
                regions: regions) { _ in XCTFail("Cross-session delivery") })
            current = try XCTUnwrap(ProtectedDesktopDecoder(session: transport, streamID: 4, size: bounds.size,
                regions: regions) { [receipt] frame in
                    TaggedVideoTests.checkPicture(frame, timestamp: spec.timestamp, lights: lights)
                    receipt.fulfill()
                })
            receipt.assertForOverFulfill = true
        }

        func receive(_ batch: borrowing ProtectedVideoBatch) {
            XCTAssertFalse(revoked)
            XCTAssertFalse(unrelated.receive(batch))
            XCTAssertTrue(current.receive(batch))
        }

        func revoke() {
            lock.withLock {
                XCTAssertFalse(retired)
                retired = true
            }
            current.revoke()
        }

        func stop() {
            current.stop()
            unrelated.stop()
        }
    }

    private func assertCannotInstall(_ transport: TransportSession, sources: Set<UInt32>) async {
        do {
            try await transport.installProtectedVideo(sources: sources, receive: { _ in
                XCTFail("Receiver should not exist")
            }, retire: {})
            XCTFail("Unexpected receiver registration")
        } catch VNCProtocolError.protocolViolation {
        } catch {
            XCTFail("Unexpected error registering receiver")
        }
    }

    private func preparePicture(_ transport: TransportSession, scenario: String,
                                spec: Example.Delivery) async throws -> Picture? {
        let sources: [UInt32]
        switch scenario {
        case "protectedPicture": sources = spec.sources
        case "protectedRegions":
            sources = spec.compoundSources
            XCTAssertEqual(sources, [1, 2, 3, 4])
            XCTAssertEqual(spec.arrival.sorted(), sources)
            await transport.useIndividualDatagramsForTesting()
        default: return nil
        }
        await assertCannotInstall(transport, sources: [])
        await assertCannotInstall(transport, sources: [1, 2])
        let picture = try Picture(transport: transport, spec: spec, sources: sources)
        try await transport.installProtectedVideo(sources: picture.current.sources,
                                                  receive: picture.receive, retire: picture.revoke)
        await assertCannotInstall(transport, sources: picture.current.sources)
        return picture
    }

    private func exercisePicture(_ picture: Picture, transport: TransportSession, server: SyntheticDesktop,
                                 spec: Example.Delivery, audio: Data, video: Data) async throws {
        let source = try XCTUnwrap(picture.sources.first)
        XCTAssertEqual(spec.cases["otherSession"], "drop")
        XCTAssertEqual(spec.cases["current"], "decode")
        XCTAssertEqual(spec.cases["replay"], "drop")
        await assertCannotInstall(transport, sources: [source])
        let challenges = spec.cases.filter { !["otherSession", "current", "replay", "afterRetirement"].contains($0.key) }
        XCTAssertEqual(challenges.count, 6)
        var sequence: UInt16 = 1
        for (name, expected) in challenges.sorted(by: { $0.key < $1.key }) {
            let before = await transport.probeCounts
            let priorAudio = await transport.protectedAudioCount
            let route: (UInt32, Data, UInt8, UInt16)
            switch name {
            case "audio": route = (source + 10, audio, 101, 5900)
            case "audioKeyForVideo": route = (source, audio, 100, 5901)
            case "videoKeyForAudio": route = (source, video, 101, 5900)
            case "videoOnAudioPort": route = (source, video, 100, 5900)
            case "wrongPayload": route = (source, video, 101, 5901)
            case "unassignedSource": route = (source + 11, video, 100, 5901)
            default: return XCTFail("Unexpected video delivery case")
            }
            let packet = ScriptedHighPerformanceMac.protectedVideoPacket(
                ssrc: route.0, key: route.1, sequence: sequence, payloadType: route.2)
            sequence += 1
            try server.sockets.send(packet, port: route.3)
            try await eventually { await transport.probeCounts.2 > before.2 }
            let counts = await transport.probeCounts
            let audioCount = await transport.protectedAudioCount
            XCTAssertEqual(counts.3, 0, name)
            XCTAssertEqual(counts.4, before.4, name)
            XCTAssertEqual(expected, name == "audio" ? "audioOnly" : "drop")
            XCTAssertEqual(audioCount, priorAudio + (expected == "audioOnly" ? 1 : 0), name)
        }
        var last = Data()
        var sequences = [UInt32: UInt16]()
        let compound = picture.sources.count == 4
        var packetCount: UInt64 = 0
        func send(_ nal: Data, from band: UInt32, marker: Bool) throws {
            let payload = compound ? nal.prefix(2) + Data([0, UInt8(band)]) + nal.dropFirst(2) : nal
            sequences[band, default: sequence] += 1
            last = ScriptedHighPerformanceMac.protectedVideoPacket(
                ssrc: band, key: video, sequence: try XCTUnwrap(sequences[band]),
                timestamp: spec.timestamp, marker: marker, payload: payload)
            try server.sockets.send(last, port: 5901)
            packetCount += 1
        }
        for nal in try XCTUnwrap(picture.nals[source]).prefix(3) { try send(nal, from: source, marker: false) }
        for band in compound ? spec.arrival : [source] {
            let units = try XCTUnwrap(picture.nals[band])
            for index in 3..<units.count {
                try send(units[index], from: band, marker: index == units.count - 1)
            }
        }
        await fulfillment(of: [picture.receipt], timeout: 5)
        let before = await transport.probeCounts
        XCTAssertEqual(before.3, packetCount)
        try server.sockets.send(last, port: 5901)
        try await eventually { await transport.probeCounts.4 > before.4 }
        let after = await transport.probeCounts
        XCTAssertEqual(after.3, before.3)
        XCTAssertFalse(picture.revoked)
    }

    private func assertNoAuxiliaryWrites(_ cases: [String], on transport: TransportSession,
                                         server: SyntheticDesktop) async {
        let before = await server.wire.sentBytes().count
        for operation in cases {
            do {
                switch operation {
                case "pointer": try await transport.sendPointerEvent(buttonMask: 0, x: 0, y: 0)
                case "key": try await transport.sendKeyEvent(downFlag: false, key: 0)
                case "batch": try await transport.sendInputEvents([.pointer(buttonMask: 0, x: 0, y: 0)])
                case "clipboardWrite": try await transport.sendClipboardText("")
                case "clipboardRead": try await transport.requestRemoteClipboard()
                case "sharedClipboard": try await transport.setSharedClipboardEnabled(true)
                case "fileTransfer": try await transport.sendAppleFileTransferMessage(Data([0]))
                case "curtain": try await transport.setCurtainEnabled(true, message: "")
                case "secondConnect": try await transport.connect()
                default: return XCTFail("Unknown offline restriction")
                }
                XCTFail("Unexpected offline action, " + operation)
            } catch VNCProtocolError.protocolViolation {
                continue
            } catch {
                XCTFail("Unexpected failure type, " + operation)
            }
        }
        await transport.restartAppleMediaStream()
        let after = await server.wire.sentBytes().count
        XCTAssertEqual(after, before)
    }

    private func exercise(_ transport: TransportSession, server: SyntheticDesktop, scenario: String,
                          expected: String, fixture: Example, picture: Picture?) async throws {
        do {
            try await transport.connect()
        } catch {
            if scenario == "sessionChoice" {
                XCTAssertEqual(expected, "stop")
                XCTAssertTrue(server.marks.snapshot.contains("Session selection required"))
                XCTAssertTrue(server.ports.isEmpty)
                return
            }
            guard ["wrongPeer", "noPeer", "wrongPublicKey"].contains(scenario) else { throw error }
            XCTAssertEqual(expected, "stop")
            let size = await server.wire.sentBytes().count
            XCTAssertEqual(size, scenario == "wrongPublicKey" ? 27 : 0)
            XCTAssertTrue(server.ports.isEmpty)
            return
        }
        await server.wire.setOnSend(nil)
        let released = await transport.loginReleased
        XCTAssertTrue(released)
        await assertNoAuxiliaryWrites(fixture.offlineRestrictions, on: transport, server: server)
        let setup = fixture.controlEpochs.first
        let material = try bytes(fixture.controlExample.stream) + bytes(fixture.controlExample.iv)
        let envelope = try await server.envelope(material: material, unrelated: scenario == "wrongSession")
        let prefix = await server.wire.sentBytes().count
        if scenario == "noEnvelope" {
            try await server.wire.enqueueServerBytes(bytes(setup.payload))
        } else {
            var update = Data([0, 0, 0, 1]) + Data(count: 8) + Data([0, 0, 4, 79])
            update.append(envelope)
            await server.wire.enqueueServerBytes(update)
            try await eventually { await server.wire.sentBytes().count >= prefix + 8 }
            XCTAssertTrue(server.ports.isEmpty)
            var frame = try bytes(setup.frame)
            if scenario == "changedRecord" { frame[frame.count - 1] ^= 1 }
            await server.wire.enqueueServerBytes(frame)
        }
        if expected == "stop" {
            if scenario == "cancelAdoption" {
                try await eventually { await server.handoff.suspended }
                let stop = Task { await transport.disconnect() }
                try await eventually { await transport.waitingForAdoption }
                let attached = await transport.hasVideoReceiver
                XCTAssertFalse(attached)
                XCTAssertEqual(server.retirements.count, 1)
                await server.handoff.resume()
                await stop.value
                server.assertClosed()
            }
            try await eventually {
                do { try await server.wire.connect(); return false } catch { return true }
            }
            let counts = await transport.probeCounts
            XCTAssertFalse(counts.0 || counts.1)
            switch scenario {
            case "cancelAdoption": XCTAssertEqual(server.ports, [5900, 5901])
            case "secondPortBusy": XCTAssertEqual(server.ports, [5900])
            default: XCTAssertTrue(server.ports.isEmpty)
            }
            XCTAssertFalse(server.marks.snapshot.contains("Media configuration sent"))
            return
        }
        XCTAssertEqual(expected, "media")
        try await eventually { await transport.probeCounts.1 }
        XCTAssertEqual(server.ports, [5900, 5901])
        let receiver = try AppleComCryptionChannel(key: bytes(fixture.controlExample.stream),
                                                   iv: bytes(fixture.controlExample.iv))
        var framed = Data(await server.wire.sentBytes().dropFirst(prefix + 8))
        var counter: UInt32 = 0
        var video: Data?
        var audio: Data?
        while framed.count >= 2 {
            let length = Int(framed[0]) * 256 + Int(framed[1])
            guard length > 0, length <= framed.count - 2 else { throw ProtectedControlEpoch.invalid }
            let record = try receiver.decryptRecord(Data(framed.dropFirst(2).prefix(length)), expectedPacketID: counter)
            guard record.packetID == counter else { throw ProtectedControlEpoch.invalid }
            counter += 1
            framed = Data(framed.dropFirst(length + 2))
            let data = record.payload
            guard data.first == 0x1c, data.count >= 220 else { continue }
            let offset = 128 + Int(data[10]) * 256 + Int(data[11])
            guard offset + 92 <= data.count else { throw ProtectedControlEpoch.invalid }
            let materials = [36, 82, offset, offset + 46].map { Data(data[$0..<$0 + 46]) }
            XCTAssertEqual(Set(materials).count, 4)
            video = materials[3]
            audio = materials[1]
        }
        let key = try XCTUnwrap(video)
        let packet = ScriptedHighPerformanceMac.protectedVideoPacket(ssrc: fixture.knownAnswer.ssrc, key: key)
        var wrong = key
        wrong[0] ^= 1
        let invalid = ScriptedHighPerformanceMac.protectedVideoPacket(ssrc: fixture.knownAnswer.ssrc, key: wrong)
        try server.sockets.send(invalid, port: 5901)
        try await eventually { await transport.probeCounts.4 > 0 }
        let initial = await transport.probeCounts
        XCTAssertEqual(initial.3, 0)
        if let picture {
            try await exercisePicture(picture, transport: transport, server: server, spec: fixture.videoDelivery,
                                      audio: XCTUnwrap(audio), video: key)
            await assertNoAuxiliaryWrites(fixture.offlineRestrictions, on: transport, server: server)
            return
        }
        try server.sockets.send(packet, port: 5901)
        try await eventually { await transport.probeCounts.3 == 1 }
        try server.sockets.send(packet, port: 5901)
        try await eventually { await transport.probeCounts.4 > initial.4 }
        let final = await transport.probeCounts
        XCTAssertEqual(final.3, 1)
        await assertNoAuxiliaryWrites(fixture.offlineRestrictions, on: transport, server: server)
    }
}
