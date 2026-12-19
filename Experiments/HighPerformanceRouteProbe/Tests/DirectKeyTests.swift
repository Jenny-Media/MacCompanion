import XCTest
import Security
import RFBProtocol
@testable import RFBTransport

// Installed only in the scratch package's test target by prepare.py.
final class DirectKeyTests: XCTestCase {
    private struct Packet: Decodable { let plain, protected: String }
    private struct Fixture: Decodable {
        struct Media: Decodable {
            let publicTestMaterial: String
            let ssrc: UInt32
            let video, feedback: Packet
        }
        struct Control: Decodable {
            let session, stream, iv, wrappedStream, wrappedIV: String
            let records: [Packet]
        }
        let knownAnswer: Media
        let controlExample: Control
    }
    private func bytes(_ hex: String) throws -> Data {
        let input = Array(hex.utf8)
        guard input.count.isMultiple(of: 2) else { throw CocoaError(.fileReadCorruptFile) }
        return try Data(stride(from: 0, to: input.count, by: 2).map { index in
            try XCTUnwrap(UInt8(String(decoding: input[index...index + 1], as: UTF8.self), radix: 16))
        })
    }
    private func fixture() throws -> Fixture {
        struct Index: Decodable {
            struct Entry: Decodable { let kind, path: String }
            let fixtures: [Entry]
        }
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["HP_PROBE_FIXTURES"])
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let decoder = JSONDecoder()
        let index = try decoder.decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let item = try XCTUnwrap(index.fixtures.first { $0.kind == "experiment.iosHPRoute.v1" })
        return try decoder.decode(Fixture.self, from: Data(contentsOf: folder.appendingPathComponent(item.path)))
    }

    func testIndexedControlTransitionAndChainedRecords() throws {
        let vector = try fixture().controlExample
        let session = try bytes(vector.session)
        let blocks = try AESCBCChannel(sendKey: session, recvKey: session)
        let stream = try blocks.decryptECBBlock(bytes(vector.wrappedStream))
        let iv = try blocks.decryptECBBlock(bytes(vector.wrappedIV))
        XCTAssertEqual(stream, try bytes(vector.stream))
        XCTAssertEqual(iv, try bytes(vector.iv))
        let codec = try AppleComCryptionChannel(key: stream, iv: iv)
        XCTAssertEqual(vector.records.count, 2)
        var framed = Data(), expected = Data()
        for (index, pair) in vector.records.enumerated() {
            let payload = try bytes(pair.plain), ciphertext = try bytes(pair.protected)
            XCTAssertEqual(try codec.encryptPayload(payload, packetID: UInt32(index)), ciphertext)
            let record = try codec.decryptRecord(ciphertext, expectedPacketID: UInt32(index))
            XCTAssertEqual(record.packetID, UInt32(index))
            XCTAssertEqual(record.payload, payload)
            framed.append(contentsOf: [UInt8(ciphertext.count >> 8), UInt8(truncatingIfNeeded: ciphertext.count)])
            framed.append(ciphertext)
            expected.append(payload)
        }
        let receiver = try AppleComCryptionChannel(key: stream, iv: iv)
        var offset = 0, packetID: UInt32 = 0, output = Data()
        _ = try receiver.decryptFramedRecords(in: framed.dropLast(), offset: &offset,
                                              expectedPacketID: &packetID, appendingTo: &output)
        XCTAssertEqual(output, try bytes(XCTUnwrap(vector.records.first).plain))
        XCTAssertEqual(packetID, 1)
        _ = try receiver.decryptFramedRecords(in: framed, offset: &offset,
                                              expectedPacketID: &packetID, appendingTo: &output)
        XCTAssertEqual(output, expected)
        XCTAssertEqual(packetID, 2)
        XCTAssertEqual(offset, framed.count)
    }

    func testIndexedControlRejectsWrongSessionChangedRecordAndOutOfOrderCounter() throws {
        let vector = try fixture().controlExample
        let first = try bytes(XCTUnwrap(vector.records.first).protected)
        let second = try bytes(XCTUnwrap(vector.records.last).protected)
        let session = try bytes(vector.session)
        func receiver(_ key: Data) throws -> AppleComCryptionChannel {
            let blocks = try AESCBCChannel(sendKey: key, recvKey: key)
            return try AppleComCryptionChannel(key: blocks.decryptECBBlock(bytes(vector.wrappedStream)),
                                              iv: blocks.decryptECBBlock(bytes(vector.wrappedIV)))
        }
        var wrong = session
        wrong[0] ^= 1
        let stale = try receiver(wrong)
        XCTAssertThrowsError(try stale.decryptRecord(first, expectedPacketID: 0))
        var changed = first
        changed[changed.endIndex - 1] ^= 1
        let altered = try receiver(session)
        XCTAssertThrowsError(try altered.decryptRecord(changed, expectedPacketID: 0))
        let ordered = try receiver(session)
        _ = try ordered.decryptRecord(first, expectedPacketID: 0)
        XCTAssertThrowsError(try ordered.decryptRecord(second, expectedPacketID: 2))
    }

    /// Public RFC 6188 material and synthetic packets generated independently
    /// with LibreSSL and HMAC. No product or device credentials.
    func testIndexedSRTPAndSRTCPKnownAnswers() throws {
        let vector = try fixture().knownAnswer
        let key = try bytes(vector.publicTestMaterial)
        let video = try bytes(vector.video.protected), feedback = try bytes(vector.feedback.protected)
        let videoContext = try AppleSRTPContext(mediaKey: key)
        let feedbackContext = try AppleSRTCPContext(mediaKey: key)
        XCTAssertEqual(try videoContext.unprotect(video), try bytes(vector.video.plain))
        XCTAssertEqual(try feedbackContext.unprotect(feedback), try bytes(vector.feedback.plain))
        XCTAssertEqual(try feedbackContext.protect(bytes(vector.feedback.plain), senderSSRC: vector.ssrc), feedback)
        var wrong = key
        wrong[0] ^= 1
        XCTAssertThrowsError(try AppleSRTPContext(mediaKey: wrong).unprotect(video))
        XCTAssertThrowsError(try AppleSRTCPContext(mediaKey: wrong).unprotect(feedback))
        var altered = feedback
        altered[altered.endIndex - 1] ^= 1
        XCTAssertThrowsError(try feedbackContext.unprotect(altered))
    }

    private func ephemeralPublicKey() throws -> Data {
        let options = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
        let key = try XCTUnwrap(SecKeyCreateRandomKey(options, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        return try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
    }

    private func length(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
    }
    private func reply(_ key: Data) -> Data {
        let body = Data([1, 0]) + length(key.count) + key + Data([0])
        return length(body.count) + body
    }

    func testPublicKeyOnlyAndRejectionBeforeLogin() async throws {
        let first = try ephemeralPublicKey()
        let second = try ephemeralPublicKey()
        let ssh = ScriptedRFBConnection()
        let version = ProtocolVersion.apple.wireBytes()
        await ssh.enqueueServerBytes(version + Data([1, 33]) + reply(first))
        await ssh.finishServerStream()
        let reference = try await MacAuthenticator.probeReference(over: ssh)
        XCTAssertEqual(first, reference)
        let query = await ssh.sentBytes()
        XCTAssertEqual(query.count, version.count + 15)

        let direct = ScriptedRFBConnection()
        await direct.enqueueServerBytes(reply(second) + length(0))
        await direct.finishServerStream()
        var auth = MacAuthenticator(username: "synthetic", password: "synthetic")
        auth.probeKeyCheck = { _, candidate in
            guard candidate == reference else { throw VNCProtocolError.authenticationFailed("mismatch") }
        }
        do {
            _ = try await auth.authenticate(connection: direct)
            XCTFail("A changed key must stop before login")
        } catch VNCProtocolError.authenticationFailed(let reason) {
            XCTAssertEqual(reason, "mismatch")
        }
        let bytes = await direct.sentBytes()
        XCTAssertEqual(bytes, Data(query.dropFirst(version.count)))
    }

    func testMatchingKeyAllowsLoginOnSameConnection() async throws {
        let reference = try ephemeralPublicKey()
        let direct = ScriptedRFBConnection()
        await direct.enqueueServerBytes(reply(reference) + length(0))
        await direct.finishServerStream()
        var auth = MacAuthenticator(username: "synthetic", password: "synthetic")
        auth.probeKeyCheck = { _, candidate in
            guard candidate == reference else { throw VNCProtocolError.authenticationFailed("mismatch") }
        }
        _ = try await auth.authenticate(connection: direct)
        let sent = await direct.sentBytes()
        XCTAssertGreaterThan(sent.count, 15)
    }

    func testInvalidReplyLengthStopsBeforeLogin() async throws {
        let direct = ScriptedRFBConnection()
        await direct.enqueueServerBytes(length(8193))
        await direct.finishServerStream()
        var auth = MacAuthenticator(username: "synthetic", password: "synthetic")
        auth.probeKeyCheck = { _, _ in XCTFail("Invalid key was accepted") }
        do {
            _ = try await auth.authenticate(connection: direct)
            XCTFail("Oversized reply accepted")
        } catch VNCProtocolError.protocolViolation { }
        let sent = await direct.sentBytes()
        XCTAssertEqual(sent.count, 15)
    }

    func testCancelledOwnerCannotSendTheLoginEvenAfterAMatchingKey() async throws {
        let reference = try ephemeralPublicKey()
        let direct = ScriptedRFBConnection()
        await direct.enqueueServerBytes(reply(reference))
        await direct.finishServerStream()
        let run = Task {
            var auth = MacAuthenticator(username: "synthetic", password: "synthetic")
            auth.probeKeyCheck = { _, candidate in
                XCTAssertEqual(candidate, reference)
                withUnsafeCurrentTask { $0?.cancel() }
            }
            _ = try await auth.authenticate(connection: direct)
        }
        do {
            try await run.value
            XCTFail("Cancelled owner completed login")
        } catch is CancellationError {}
        let sent = await direct.sentBytes()
        XCTAssertEqual(sent.count, 15)
    }

    func testMissingTruncatedAndMalformedReferencesCannotAuthorizeLogin() async throws {
        let version = ProtocolVersion.apple.wireBytes()
        for payload in [Data([1, 30]), Data([0]), Data([1, 33]) + length(400) + Data([1]),
                        Data([1, 33]) + reply(Data([0, 1, 2]))] {
            let ssh = ScriptedRFBConnection()
            await ssh.enqueueServerBytes(version + payload)
            await ssh.finishServerStream()
            do {
                _ = try await MacAuthenticator.probeReference(over: ssh)
                XCTFail("Invalid reference accepted")
            } catch {}
            let sent = await ssh.sentBytes()
            XCTAssertLessThanOrEqual(sent.count, version.count + 15)
        }
    }

    func testRejectedLoginIsNotRepeated() async throws {
        let reference = try ephemeralPublicKey()
        let direct = ScriptedRFBConnection()
        await direct.enqueueServerBytes(reply(reference) + length(1))
        await direct.finishServerStream()
        var auth = MacAuthenticator(username: "synthetic", password: "synthetic")
        auth.probeKeyCheck = { _, candidate in XCTAssertEqual(candidate, reference) }
        do {
            _ = try await auth.authenticate(connection: direct)
            XCTFail("Rejected sign-in accepted")
        } catch VNCProtocolError.authenticationFailed {}
        let bytes = await direct.sentBytes()
        guard bytes.count > 19 else { return XCTFail("Missing length-prefixed response") }
        let loginSize = bytes[15..<19].reduce(0) { $0 * 256 + Int($1) }
        XCTAssertEqual(bytes.count, 19 + loginSize)
    }
}
