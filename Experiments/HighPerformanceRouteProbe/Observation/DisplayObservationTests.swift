// Appended only to the pinned engine's scripted peer test source.
import Security

extension ScriptedHighPerformanceMac {
    fileprivate static func sample(source: UInt32, material: Data) -> Data {
        protectedVideoPacket(ssrc: source, key: material)
    }
}

final class DisplayObservationTests: XCTestCase {
    private struct Example: Decodable {
        struct Control: Decodable { let stream, iv: String }
        struct Record: Decodable { let frame: String }
        struct Epochs: Decodable { let first: Record }
        struct Transition: Decodable {
            let before, after: [Record]
            let initialSource, source: UInt32
        }
        struct QA: Decodable {
            struct Login: Decodable {
                struct Response: Decodable { let reply: String }
                let noProtectedOffer: Response
            }
            let afterLogin: Login
            let displayTransition: Transition
        }
        struct Observation: Decodable { let expected: [ProbeDisplayEvent] }
        let controlExample: Control
        let controlEpochs: Epochs
        let iosTransportQA: QA
        let displayObservation: Observation
    }

    // INDEXED_PEER

    // Read only the scripted client's replies from this in-memory exchange.
    private func mediaConfigurations(_ data: Data, control: Example.Control) throws -> [Data] {
        let receiver = try AppleComCryptionChannel(key: bytes(control.stream), iv: bytes(control.iv))
        var start = 0, sequence: UInt32 = 0
        var keys = [Data]()
        while data.count - start >= 2 {
            let length = Int(data[start]) * 256 + Int(data[start + 1])
            start += 2
            guard length > 0, length <= data.count - start else { throw CocoaError(.fileReadCorruptFile) }
            let record = try receiver.decryptRecord(Data(data[start..<(start + length)]), expectedPacketID: sequence)
            XCTAssertEqual(record.packetID, sequence)
            start += length
            sequence += 1
            let body = record.payload
            guard body.first == 0x1c, body.count >= 220 else { continue }
            let end = 220 + Int(body[10]) * 256 + Int(body[11])
            guard end <= body.count else { throw CocoaError(.fileReadCorruptFile) }
            keys.append(Data(body[(end - 46)..<end]))
        }
        return keys
    }

    func testProtectedDisplayObservation() async throws {
        let fixture = try example()
        let server = try SyntheticDesktop()
        defer { server.sockets.closeAll() }
        let reply = server.publicReply
        let success = try bytes(fixture.iosTransportQA.afterLogin.noProtectedOffer.reply)
        await server.wire.enqueueServerBytes(server.greeting)
        await server.wire.setOnSend { message in
            if message.count == 14 || message.count == 15 { return reply }
            if message.count == 398 { return success }
            return nil
        }
        let transport = TransportSession(
            host: server.host, port: 5900, password: "synthetic", username: "synthetic",
            preferredEncodings: ScriptedHighPerformanceMac.encodings, requestsVirtualDisplays: true,
            connection: server.wire, datagramProvider: { host, remote, local in
                try server.datagram(host: host, remote: remote, local: local)
            }, securityPolicy: .macAuthentication, milestones: server.marks, requiresProtectedHighPerformance: true)
        let observer = server.marks.displaySequence
        do {
            _ = try await transport.requestRemoteDisplaySize(pixelWidth: 2560, pixelHeight: 1600,
                                                             pointWidth: 1280, pointHeight: 800)
            try await transport.connect()
            let control = fixture.controlExample
            let material = try bytes(control.stream) + bytes(control.iv)
            let envelope = try await server.envelope(material: material, unrelated: false)
            let start = await server.wire.sentBytes().count + 8
            let update = Data([0, 0, 0, 1]) + Data(count: 8) + Data([0, 0, 4, 79])
            await server.wire.enqueueServerBytes(update + envelope)
            try await eventually { await server.wire.sentBytes().count >= start }
            XCTAssertTrue(observer.snapshot().isEmpty)
            try await server.wire.enqueueServerBytes(bytes(fixture.controlEpochs.first.frame))
            try await eventually { observer.snapshot().contains(.configuration) }
            let transition = fixture.iosTransportQA.displayTransition
            var initialMedia: Data?
            for (index, records) in [transition.before, transition.after].enumerated() {
                for record in records.dropLast() {
                    try await server.wire.enqueueServerBytes(bytes(record.frame))
                }
                try await eventually { observer.snapshot().filter { $0 == .configuration }.count == index + 1 }
                let replies = Data(await server.wire.sentBytes().dropFirst(start))
                let keys = try mediaConfigurations(replies, control: control)
                XCTAssertEqual(keys.count, index + 1)
                XCTAssertEqual(Set(keys).count, keys.count)
                if index == 0 { initialMedia = keys.first }
                else { XCTAssertTrue(keys.first == initialMedia) }
                try await server.wire.enqueueServerBytes(bytes(XCTUnwrap(records.last).frame))
                try await eventually { observer.snapshot().filter { $0 == .answer }.count == index + 1 }
                let packet = try ScriptedHighPerformanceMac.sample(
                    source: index == 0 ? transition.initialSource : transition.source, material: XCTUnwrap(keys.last))
                if index == 0 {
                    var invalid = packet
                    invalid[invalid.count - 1] ^= 1
                    try server.sockets.send(invalid, port: 5901)
                    try await eventually { await transport.probeCounts.4 > 0 }
                    XCTAssertFalse(observer.snapshot().contains(.firstSource))
                }
                try server.sockets.send(packet, port: 5901)
                try await eventually { observer.snapshot().last == (index == 0 ? .displayRequest : .firstSource) }
            }
            XCTAssertEqual(observer.snapshot(retire: true), fixture.displayObservation.expected)
            let counts = await transport.probeCounts
            XCTAssertEqual(counts.3, 2)
        } catch {
            XCTFail("Stopped at observation events \(observer.snapshot(retire: true).map(\.rawValue))")
            await transport.disconnect()
            throw error
        }
        await transport.disconnect()
        XCTAssertEqual(observer.snapshot(), fixture.displayObservation.expected)
    }
}
