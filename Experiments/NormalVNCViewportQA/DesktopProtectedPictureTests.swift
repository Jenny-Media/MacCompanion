#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
import CommonCrypto
import CoreImage
import Foundation
import Security
import UIKit
import XCTest
@preconcurrency import NIO
import RFBProtocol
@testable import RFBTransport
@testable import Mac_Companion

/// No test service is exposed on the LAN. The test provider substitutes
/// connected ephemeral loopback pairs for both negotiated UDP port pairs.
@MainActor final class PictureDatagrams {
    private(set) var refreshRequests = 0
    private var senders: [Int: Int32] = [:]
    private var readers: [SocketAddress] = []
    private(set) var opened = [Int]()

    func open(_ target: SocketAddress, _ local: Int) throws -> Int32 {
        guard target.ipAddress == "127.0.0.1", local == target.port, senders[local] == nil,
              [5900, 5901].contains(local) else { throw PictureError.transport }
        let receive = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        let send = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        do {
            let loop = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
            func bind(_ fd: Int32) throws -> sockaddr_in {
                guard fd >= 0, loop.withSockAddr({ Darwin.bind(fd, $0, socklen_t($1)) }) == 0 else { throw PictureError.transport }
                var address = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let rc = withUnsafeMutablePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
                }
                guard rc == 0, address.sin_port != 0, address.sin_addr.s_addr == inet_addr("127.0.0.1")
                else { throw PictureError.transport }
                return address
            }
            let reader = try bind(receive)
            let writer = try bind(send)
            guard SocketAddress(reader, host: "").withSockAddr({ Darwin.connect(send, $0, socklen_t($1)) }) == 0,
                  SocketAddress(writer, host: "").withSockAddr({ Darwin.connect(receive, $0, socklen_t($1)) }) == 0
            else { throw PictureError.transport }
            senders[local] = send
            readers.append(SocketAddress(reader, host: ""))
            opened.append(local)
            return receive
        } catch {
            if receive >= 0 { Darwin.close(receive) }
            if send >= 0 { Darwin.close(send) }
            throw error
        }
    }

    func send(_ data: Data, port: Int) throws {
        let fd = try XCTUnwrap(senders[port])
        guard data.withUnsafeBytes({ Darwin.send(fd, $0.baseAddress, $0.count, 0) }) == data.count
        else { throw PictureError.transport }
    }

    /// Read only from the synthetic peer's connected loopback sockets.
    /// Leave unrelated receiver reports and retransmissions out of the count.
    func ratePackets() throws -> [Data] {
        var packets = [Data]()
        for port in [5900, 5901] {
            let socket = try XCTUnwrap(senders[port])
            var bytes = [UInt8](repeating: 0, count: 2048)
            var pending = 128
            while pending > 0 {
                let length = bytes.withUnsafeMutableBytes { Darwin.recv(socket, $0.baseAddress, $0.count, MSG_DONTWAIT) }
                if length < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) { break }
                guard length >= 2, length < bytes.count else { throw PictureError.transport }
                pending -= 1
                // Full Intra Request, distinct from ordinary loss feedback.
                if bytes[0] == 0x84 && bytes[1] == 206 {
                    XCTAssertEqual(port, 5901)
                    refreshRequests += 1
                }
                // RTCP APP with a 32-byte body and the negotiated SRTCP trailer.
                guard bytes[1] == 204, length == 46 else { continue }
                guard port == 5901 else {
                    XCTFail("Video rate report arrived on the audio socket")
                    throw PictureError.invalidConfiguration
                }
                packets.append(Data(bytes.prefix(length)))
            }
            guard pending > 0 else { throw PictureError.transport }
        }
        return packets
    }

    func close() {
        for fd in senders.values { Darwin.close(fd) }
        senders.removeAll()
    }

    func bothReadersReleased() -> Bool {
        released(count: 2)
    }

    func released(count: Int) -> Bool {
        readers.count == count && readers.allSatisfy { address in
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            return address.withSockAddr { Darwin.bind(fd, $0, socklen_t($1)) } == 0
        }
    }

    // Run the production bind against a real collision. Keep the port
    // ephemeral so the test does not compete with Screen Sharing.
    func occupiedPort() throws -> Never {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw PictureError.transport }
        defer { Darwin.close(fd) }
        let loop = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
        guard loop.withSockAddr({ Darwin.bind(fd, $0, socklen_t($1)) }) == 0 else { throw PictureError.transport }
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        let remote = SocketAddress(address, host: "")
        guard result == 0, let port = remote.port, port > 0 else { throw PictureError.transport }
        _ = try DesktopMediaSocket.connect(to: remote, port: port)
        XCTFail("A second owner acquired an exclusive UDP port")
        throw PictureError.transport
    }
}

enum PictureError: Error { case transport, framing, invalidConfiguration }

struct PictureVectors: Decodable {
    struct Delivery: Decodable {
        let sources, compoundSources, arrival: [UInt32]
        let timestamp: UInt32
        let regionLight: [SyntheticPictureSupport.Light]
    }
    struct Profile: Decodable {
        struct Coordinator: Decodable {
            struct Picture: Decodable {
                enum Initial: String, Decodable { case physical, matching, different }
                let preset, resizes: Int
                let initial: Initial
            }
            struct Trial: Decodable {
                let logins, children, direct, standard, ready: Int
                let picture: Picture?
            }
            let preset, previous, mediaMilliseconds, cleanupMilliseconds: Int
            let cases: [String: Trial]
        }
        let coordinator: Coordinator
        struct AdaptiveFeedback: Decodable {
            struct Trial: Decodable {
                let missing: UInt16
                let swapFirstTwo: Bool
            }
            let receiverFlags: UInt32
            let maximumKbps, firstEcho, secondEcho: UInt16
            let cases: [String: Trial]
        }
        let adaptiveFeedback: AdaptiveFeedback
        let decoderRuntime: [String: [Int32]]
        struct CopyText: Decodable {
            let previewLimit: Int
            let replacement: SyntheticPictureSupport.Light
            let cases: [String: Coordinator.Trial]
        }
        let copyText: CopyText
        struct PresentationMeasurement: Decodable {
            struct Interval: Decodable {
                let updates: [UInt64]
                let drawableMS: [Double]
                let callbackMS: [Int]
                let frames, unpresented, gaps: UInt64
                let rate, longestMS: Double
                let endMS, tailMS: Int
            }
            let thresholdMS: Int
            let interval: Interval
            let hosted: Coordinator.Trial
            let hostedCases: [String: [String]]
            let secondMS, hostedRate: Double
        }
        let presentationMeasurement: PresentationMeasurement
        struct Measurement: Decodable {
            let protected, standard, fallback, firstTrust, failureAfterMismatch: [String]
            let capability, refused, silent: String
        }
        let launchMeasurement: Measurement
        struct ViewerGestures: Decodable {
            let anchor: [Int]
            let pointer, command16: [String: String]
            let scrollServer, encryptedServer: String
            let cases: [String: [String]]
        }
        let viewerGestures: ViewerGestures
        struct ViewerCursor: Decodable { let cases: [String: [String]] }
        let viewerCursor: ViewerCursor
        struct PhoneReplacement: Decodable {
            let initialMediaMilliseconds, delayedVideoMilliseconds: Int
            let startup, returning, changing: [String]
        }
        let phoneReplacement: PhoneReplacement
        struct ViewerRecovery: Decodable {
            struct Trial: Decodable {
                let decoderStatusDuringPause: Int32?
                let queries, controls: Int
                let presented, wakeOnReturn: Bool
            }
            let deadlineMilliseconds, shortBudgetMilliseconds: Int
            let releaseInputIndices: [Int]
            let rotatedServerKey: String
            let cases: [String: Trial]
        }
        let viewerRecovery: ViewerRecovery
        struct ViewerSwitch: Decodable {
            struct Release: Decodable {
                enum Timing: String, Decodable {
                    case beforeSource, afterSource, duringWake, expiredVideo, expiredBadTag, expiredDuringWake
                }
                let target: String
                let replay: Timing
                let stage: Int
            }
            struct Trial: Decodable {
                let preset: Int
                let accepted, restart: Bool
            }
            struct ProtectedModeSwitch: Decodable {
                let delayMilliseconds: Int
                let freshLogins: [String: Int]
            }
            let protectedModeSwitch: ProtectedModeSwitch
            struct Cleanup: Decodable {
                let beforeFirstFrame: [String]
                let elapsedSeconds: Int
                let remainingSeconds: [String: Int]
            }
            let virtualCleanup: Cleanup
            let currentPreset, mirrorDelaySeconds: Int
            let virtualRelease: [Release]
            let sizes: [Int]
            let cases: [String: Trial]
        }
        struct VideoLoss: Decodable {
            let observationMS, minimumNewSubmissions, finalWaitMS: Int
            let repeatDelaysMS: [Int]
            let redrawSamples: [Int]
            let presentationLimit: Int
            struct Stall: Decodable { let maxRequests: Int; let minimumFreshPicture: UInt64 }
            let secondStall: Stall
            let missingLiveDrawable: String
            let cancelDragOnLoss, pauseDuringTextReview: Bool
        }
        let videoLossRecovery: VideoLoss
        let viewerSwitch: ViewerSwitch
        struct VirtualReconnect: Decodable {
            enum Result: String, Decodable { case protected, standard, fallback, keyMismatch, lostControl }
            let preset, children: Int
            let viewport, videoPixels: [Int]?
            let result: Result
            let records, cornerClick: String?
        }
        struct VirtualRestart: Decodable {
            let listenerUnavailableMS, settleMS: Int
            let greetingRetryMS, manualRetryStages: [Int]
        }
        struct LiveVirtualResize: Decodable {
            struct Change: Decodable {
                let previous, next: UInt64
                let pixels: [Int]
            }
            let switches: [Change]
            let firstVirtualGeneration: UInt64
            let deadlineMS, maxConcurrentRequests, verifiedReconnectLimit: Int
        }
        let liveVirtualResize: LiveVirtualResize
        let virtualRestart: VirtualRestart
        let virtualReconnect: [String: VirtualReconnect]
        struct ViewerInput: Decodable {
            let capacity: Int
            let position: [Int]
            let option, command, function: UInt32
            let cases, records: [String]
        }
        let viewerInput: ViewerInput
        struct DisplayTransition: Decodable {
            struct Record: Decodable { let plain, frame: String }
            struct InitialVideo: Decodable {
                let maxPackets, maxBytes: Int
                let startupTypes: [UInt8]
            }
            let initialVideo: InitialVideo
            let wakeReplies, liveOfferReplies: [String: [String]]
            let mirror: [String: [Record]]
            struct NativeMirror: Decodable {
                struct Trial: Decodable { let reply: String; let records: [Record] }
                let cases: [String: Trial]
                let request: String
            }
            let nativeMirror: NativeMirror
            let wideMirrorReply: String
            let wideVirtualFrames: [String: [String]]
            let headlessVirtualFrames: [String: [String]]
            let mirrorBusyMS, mirrorReleaseMS: Int
            struct MirrorTrial: Decodable {
                let busyMS, attempts: Int
                let ready: Bool
            }
            let mirrorBusyTrials: [MirrorTrial]
            let mirrorRetryMS: [Int]
            let before, after: [Record]
            let rejected: [String: Record]
            let sessions: [String: String]
            let deadlineMS: Int
            let mediaGeneration: UInt64
            let initialSource, source: UInt32
            let presentation, input: Bool
            let updates, configurations: Int
        }
        let displayTransition: DisplayTransition
        struct GeometryHandoff: Decodable {
            struct Trial: Decodable {
                let records: String
                let configurations, checks: Int
                let standard, wake: Bool
            }
            let width, height, deadlineMS, displayRequests: Int
            let records: [String: [DisplayTransition.Record]]
            let cases: [String: Trial]
        }
        let geometryHandoff: GeometryHandoff
        struct DecoderHandoff: Decodable {
            struct Trial: Decodable {
                let status: OSStatus
                let standard: Bool
                let checks: Int
            }
            let configurations, displayRequests, updates: Int
            let presentation, input: Bool
            let cases: [String: Trial]
        }
        let decoderHandoff: DecoderHandoff
        struct InitialCapture: Decodable {
            let sources, beforeLast, settleMS, presentationMS: Int
            let requests: [String: Int]
            let largeDesktopReply: String
            let allowsInput, allowsPresentation, standard: Bool
        }
        let initialCapture: InitialCapture
        struct Early: Decodable { let keyQueries, handshakes: Int }
        let earlyHandoff: [String: Early]
        struct Handoff: Decodable {
            let mediaBudgetMS, sftpBytes, connections, keyQueries: Int
            let cases: [String: String]
            let displayRequested: Bool
            let bindBeforeMedia, requiresPhysicalLayout: Bool
            let requiredMediaAnswer: UInt64
            let cleanupChecks: [String: Int]
            let delayedChild: [String]
        }
        struct Init: Decodable { let reply: String }
        struct Picture: Decodable {
            let width, height, updates: Int
            let stream: UInt32
            let ports: [Int]
            let cases: [String: [String]]
            let drops: [String]
            let requireDisplayRelease: [String]
            let allowsInput: Bool
        }
        let picture: Picture
        let silentHandoff: Handoff
        struct AudioHandoff: Decodable {
            struct Trial: Decodable {
                let standard: Bool
                let checks: Int
            }
            let source: UInt32
            let payloadType: UInt8
            let payload: String
            let packets: Int
            let cases: [String: Trial]
        }
        let audioHandoff: AudioHandoff
        struct PortHandoff: Decodable {
            struct Trial: Decodable {
                let attempted, adopted: [Int]
                let standard: Bool
                let checks: Int
            }
            let mediaBudgetMS, configurations, displayRequests: Int
            let cases: [String: Trial]
        }
        let portHandoff: PortHandoff
        let afterLogin: [String: Init]
    }
    struct Control: Decodable { let stream, iv: String }
    struct Epochs: Decodable {
        struct Epoch: Decodable { let frame: String }
        let first: Epoch
    }
    let iosTransportQA: Profile
    let controlExample: Control
    let controlEpochs: Epochs
    let videoDelivery: Delivery

    func bytes(_ string: String) throws -> Data {
        let hex = Array(string.utf8)
        guard hex.count.isMultiple(of: 2) else { throw PictureError.framing }
        return Data(try stride(from: 0, to: hex.count, by: 2).map { i in
            try XCTUnwrap(UInt8(String(decoding: hex[i..<(i + 2)], as: UTF8.self), radix: 16))
        })
    }
}

/// Scoped to the in-process synthetic client. Never retain login fields
/// or allow an external connection to participate in this exchange.
final class PictureControlPeer: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    private enum Step { case query, syntheticLogin, answer, records }
    private var step = Step.query
    private var input = ByteBuffer()
    private let expected: [UInt8]
    private let reply, success, controlFrame, material: Data
    private let privateKey: SecKey
    private let receiver: AppleComCryptionChannel
    private var counter: UInt32 = 0
    private let lock = NSLock()
    private var configuration: (video: Data?, ended: ContinuousClock.Instant?) = (nil, nil)
    private var audio: Data?
    private var protectedWake = false
    private var protectedDisplays = 0
    private var selections = [Data]()
    var monitorRequests: [Data] { lock.withLock { selections } }
    private let expectedInput: [Data]
    var expectedInputs: Int { expectedInput.count }
    private var inputCount = 0
    private var loginStarted = false
    var receivedLogin: Bool { lock.withLock { loginStarted } }
    var inputs: Int { lock.withLock { inputCount } }
    private var mediaConfigurations = 0
    let checksFeedback: Bool
    private var feedback: AppleSRTCPContext?
    private var flags = [UInt32]()
    var receiverFlags: [UInt32] { lock.withLock { flags } }
    var configurations: Int { lock.withLock { mediaConfigurations } }
    var displayRequests: Int { lock.withLock { protectedDisplays } }
    var requestedDisplay: Bool { displayRequests > 0 }
    var receivedWake: Bool { lock.withLock { protectedWake } }
    var configured: Bool { lock.withLock { configuration.video != nil } }
    var endedAt: ContinuousClock.Instant? { lock.withLock { configuration.ended } }
    var ended: Bool { endedAt != nil }

    init(query: [UInt8], reply: [UInt8], key: SecKey, vectors: PictureVectors, changed: Bool,
         largeDesktop: Bool = false, wideDesktop: Bool = false, mirrorReply: String? = nil,
         partialControl: Bool = false, gestureCase: String? = nil,
         backgroundInput: Bool = false, cornerClick: String? = nil, checksFeedback: Bool = false) throws {
        self.checksFeedback = checksFeedback
        expected = Array("RFB 003.889\n".utf8) + query
        self.reply = Data(reply)
        self.privateKey = key
        let profile = vectors.iosTransportQA
        if let cornerClick {
            expectedInput = [try vectors.bytes(cornerClick)]
        } else if backgroundInput {
            expectedInput = try profile.viewerRecovery.releaseInputIndices.map { try vectors.bytes(profile.viewerInput.records[$0]) }
        } else if let gestureCase, let gestures = profile.viewerGestures.cases[gestureCase] {
            struct Standard: Decodable {
                struct Scroll: Decodable { let name: String, valid: Bool, hex: String? }
                let nativeScrollCases: [Scroll]
            }
            let url = try XCTUnwrap(Bundle(for: DesktopSSHTransportTests.self)
                .url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
            let standard = try JSONDecoder().decode(Standard.self, from: Data(contentsOf: url))
            var examples = profile.viewerGestures.pointer
            examples.merge(profile.viewerGestures.command16) { _, _ in XCTFail("Duplicate vector"); return "" }
            examples["functionPair"] = profile.viewerInput.records[4]
            for item in standard.nativeScrollCases where item.valid {
                examples[item.name] = try XCTUnwrap(item.hex)
            }
            expectedInput = try gestures.map { try vectors.bytes(XCTUnwrap(examples[$0])) }
        } else {
            expectedInput = try profile.viewerInput.records.map { try vectors.bytes($0) }
        }
        switch gestureCase {
        case "gestureCommand16": success = try vectors.bytes(profile.viewerGestures.encryptedServer)
        case nil where mirrorReply != nil: success = try vectors.bytes(XCTUnwrap(mirrorReply))
        case nil where wideDesktop: success = try vectors.bytes(profile.displayTransition.wideMirrorReply)
        case nil, "gestureWheel":
            success = try vectors.bytes(largeDesktop ? profile.initialCapture.largeDesktopReply
                : XCTUnwrap(profile.afterLogin["noProtectedOffer"]?.reply))
        default: success = try vectors.bytes(profile.viewerGestures.scrollServer)
        }
        let stream = try vectors.bytes(vectors.controlExample.stream)
        let iv = try vectors.bytes(vectors.controlExample.iv)
        material = stream + iv
        receiver = try AppleComCryptionChannel(key: stream, iv: iv, allowInitialCounterDiscovery: false)
        var frame = try vectors.bytes(vectors.controlEpochs.first.frame)
        if changed { frame[frame.count - 1] ^= 1 }
        if partialControl {
            frame.append(try vectors.bytes(XCTUnwrap(profile.displayTransition.before.first).frame).prefix(3))
        }
        controlFrame = frame
    }

    // As in the offline test, the ephemeral wrapping key is used only
    // to return the indexed offer to its own synthetic client.
    private func offer(_ wrapped: Data) throws -> Data {
        guard material.count == 32,
              let key = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, wrapped as CFData, nil),
              CFDataGetLength(key) == 16 else { throw PictureError.framing }
        var result = Data(count: 32)
        var count = 0
        let status = result.withUnsafeMutableBytes { destination in
            material.withUnsafeBytes { source in
                CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                        CFDataGetBytePtr(key), 16, nil, source.baseAddress, source.count,
                        destination.baseAddress, destination.count, &count)
            }
        }
        guard status == kCCSuccess, count == 32 else { throw PictureError.framing }
        return Data([0, 0, 0, 1]) + Data(count: 8) + Data([0, 0, 4, 79, 0, 0, 0, 1]) + result
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var bytes = unwrapInboundIn(data)
        do {
            guard input.readableBytes + bytes.readableBytes <= 65536 else { throw PictureError.framing }
            input.writeBuffer(&bytes)
            while true {
                switch step {
                case .query:
                    guard let query = input.readBytes(length: expected.count) else { return }
                    guard query == expected, input.readableBytes == 0 else { throw PictureError.framing }
                    step = .syntheticLogin
                    context.channel.writeAndFlush(ByteBuffer(bytes: reply), promise: nil)
                case .syntheticLogin:
                    if input.readableBytes > 0 { lock.withLock { loginStarted = true } }
                    guard input.readableBytes >= 398 else { return }
                    guard input.readableBytes == 398, input.readInteger(as: UInt32.self) == 394 else {
                        throw PictureError.framing
                    }
                    input.moveReaderIndex(forwardBy: 136)
                    guard input.readInteger(endianness: .little, as: UInt16.self) == 256,
                          let wrapped = input.readBytes(length: 256) else { throw PictureError.framing }
                    input = ByteBuffer()
                    step = .answer
                    let message = try success + offer(Data(wrapped))
                    context.channel.writeAndFlush(ByteBuffer(bytes: message), promise: nil)
                case .answer:
                    // Startup messages precede the eight-byte answer.
                    guard input.readableBytes >= 8 else { return }
                    let prefix = input.getBytes(at: input.readerIndex, length: 4)
                    guard prefix == [18, 0, 0, 2] else { input.moveReaderIndex(forwardBy: 1); continue }
                    guard let answer = input.readBytes(length: 8), answer[6] == 0 else { throw PictureError.framing }
                    step = .records
                    context.channel.writeAndFlush(ByteBuffer(bytes: controlFrame), promise: nil)
                case .records:
                    guard let n: UInt16 = input.getInteger(at: input.readerIndex) else { return }
                    guard n > 0, n.isMultiple(of: 16) else { throw PictureError.framing }
                    guard input.readableBytes >= Int(n) + 2 else { return }
                    input.moveReaderIndex(forwardBy: 2)
                    let ciphertext = try XCTUnwrap(input.readBytes(length: Int(n)))
                    let record = try receiver.decryptRecord(Data(ciphertext), expectedPacketID: counter)
                    guard record.packetID == counter else { throw PictureError.framing }
                    counter += 1
                    let body = record.payload
                    if configured && body.first != 0x1c {
                        let prefix = AppleControlModeProtocol.setModeMessage(.absoluteControl)
                        let type = body.starts(with: prefix) ? body.dropFirst(prefix.count).first : body.first
                        if let type, [4, 5, 16, 23].contains(type) {
                            try lock.withLock {
                                guard inputCount < expectedInput.count, expectedInput[inputCount] == body
                                else { throw PictureError.framing }
                                inputCount += 1
                            }
                        }
                        if type == 13 { lock.withLock { selections.append(body) } }
                        if type == AppleDisplayConfiguration.messageType { lock.withLock { protectedDisplays += 1 } }
                        if type == 2 {
                            // SetEncodings must not turn client cursor rendering
                            // back on in the protected display release.
                            let list = body.starts(with: prefix) ? body.dropFirst(prefix.count) : body[...]
                            var message = ByteBuffer(bytes: list)
                            message.moveReaderIndex(forwardBy: 2)
                            guard let count: UInt16 = message.readInteger(),
                                  message.readableBytes == Int(count) * 4 else { throw PictureError.framing }
                            for _ in 0..<count {
                                guard let encoding: Int32 = message.readInteger(),
                                      ![1100, 1104, -239, -240, -232].contains(encoding)
                                else { throw PictureError.framing }
                            }
                            lock.withLock { protectedWake = true }
                        }
                        continue
                    }
                    guard body.first == 0x1c, body.count >= 220 else { continue }
                    let offset = 128 + Int(body[10]) * 256 + Int(body[11])
                    guard offset + 92 <= body.count else { throw PictureError.invalidConfiguration }
                    let slice = Data(body[(offset + 46)..<(offset + 92)])
                    try lock.withLock {
                        guard configuration.video != slice, mediaConfigurations < 2 else {
                            throw PictureError.invalidConfiguration
                        }
                        configuration.video = slice
                        audio = Data(body[0x52..<0x80])
                        if checksFeedback {
                            flags.append(body[6..<10].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
                            feedback = try AppleSRTCPContext(mediaKey: Data(body[offset..<(offset + 46)]))
                        }
                        mediaConfigurations += 1
                    }
                }
            }
        } catch {
            XCTFail("Invalid synthetic peer exchange at \(step)")
            context.close(promise: nil)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        lock.withLock {
            configuration = (nil, .now)
            audio = nil
            feedback = nil
        }
        context.fireChannelInactive()
    }

    struct RateReport {
        let echo, count, burst, kbps: UInt16
    }

    func rateReport(_ packet: Data) throws -> RateReport {
        let context = try XCTUnwrap(lock.withLock { feedback })
        let plain: Data
        do { plain = try context.unprotect(packet) }
        catch {
            XCTFail("Return report failed authentication with the current display context")
            throw PictureError.framing
        }
        guard plain.count == 32, plain.prefix(4).elementsEqual([0x80, 204, 0, 7]),
              plain[8..<12].elementsEqual("RCTL".utf8), plain[12] == 0x85 else {
            XCTFail("Unexpected rate report layout")
            throw PictureError.framing
        }
        func word(_ offset: Int) -> UInt16 {
            UInt16(plain[offset]) << 8 | UInt16(plain[offset + 1])
        }
        return RateReport(echo: word(16), count: word(28) & 0x0fff, burst: word(28) >> 12, kbps: word(30))
    }

    func packet(source: UInt32, timestamp: UInt32, sequence: UInt16, nal: Data, last: Bool) throws -> Data {
        let video = try XCTUnwrap(lock.withLock { configuration.video })
        return SyntheticPictureSupport.protectedVideoPacket(ssrc: source, key: video, sequence: sequence,
            timestamp: timestamp, marker: last, payload: nal)
    }

    func audioPacket(source: UInt32, sequence: UInt16, type: UInt8, payload: Data, wrongKey: Bool) throws -> Data {
        let material = try XCTUnwrap(lock.withLock { wrongKey ? configuration.video : audio })
        return SyntheticPictureSupport.protectedVideoPacket(ssrc: source, key: material, sequence: sequence,
            timestamp: UInt32(sequence) * 960, payloadType: type, marker: false, payload: payload)
    }
}

/// The presentation policy uses a synthetic address, as in the viewer
/// tests. It never dials. The actual transport is SSH-bound to loopback.
@MainActor final class PictureWindow {
    var startup: HighPerformanceStartup
    let viewer: HostedVideoViewer
    var session: any CompanionDesktopVideoSession
    var presentations = 0
    let window: UIWindow
    let previous: UIWindow?
    let udp: PictureDatagrams
    private var expectedReplacement: HighPerformanceLayout?
    var coveredPacket: Data?
    var events = [String]()
    var received = 0
    var decoded = 0
    // Sequence 2 identifies the source before decoder attachment.
    // Only packets starting with sequence 3 enter the quality estimator.
    private static let firstPictureSequence: UInt16 = 3
    private var nextSequence: UInt16 = PictureWindow.firstPictureSequence
    // Leave sequence 2 outside the replay window by the first live picture.
    func reserveExpiredVideoProbe() { nextSequence += 64 }
    var sourceSequence: UInt16 { nextSequence - 1 }
    @MainActor final class PresentationLog {
        var samples = [DesktopPresentationMetrics.Sample]()
    }
    let presentationLog = PresentationLog()
    var ended = false

    convenience init(parent: DesktopSSHSession, key: DesktopPublicKey, direct: DesktopControlStream,
         layout: HighPerformanceLayout) throws {
        let conditions = HighPerformanceRoute.Eligibility(enabled: true, desktop: .virtual,
            network: .validatedLAN, testedDevice: true, decoderAvailable: true, pathGeneration: UUID())
        guard case .standard = HighPerformanceRoute.select(verifiedPeer: parent.peer,
            screenPort: parent.screenSharingPort, conditions: conditions, layout: layout) else {
            throw PictureError.invalidConfiguration
        }
        let synthetic = try SocketAddress(ipAddress: "192.168.1.20", port: 22)
        guard case let .attempt(route) = HighPerformanceRoute.select(verifiedPeer: synthetic,
            screenPort: parent.screenSharingPort, conditions: conditions, layout: layout)
        else { throw PictureError.invalidConfiguration }
        let owner = HighPerformanceStartup.Owner(parent: parent.id, mac: try XCTUnwrap(parent.macID),
            attempt: UUID(), account: parent.account)
        let startup = HighPerformanceStartup(owner: owner, route: route, currentOwner: { [weak parent] in
            parent?.isActive == true ? owner : nil
        })
        startup.finishQuery(try XCTUnwrap(startup.beginQuery()), reply: .key(key, standard: true))
        var logical = synthetic
        logical.port = parent.screenSharingPort
        startup.connected(direct, actual: logical)
        try self.init(startup: startup, udp: PictureDatagrams())
    }

    init(viewer: HostedVideoViewer, session: DesktopProtectedSession, window: UIWindow,
         udp: PictureDatagrams, expectedReplacement: HighPerformanceLayout? = nil) {
        startup = session.startup
        self.expectedReplacement = expectedReplacement
        self.viewer = viewer
        self.session = session
        self.window = window
        previous = nil
        self.udp = udp
    }

    init(startup: HighPerformanceStartup, udp: PictureDatagrams, testInput: Bool = false) throws {
        viewer = HostedVideoViewer()
        self.startup = startup
        self.udp = udp
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        previous = scene.keyWindow
        window = UIWindow(windowScene: scene)
        if testInput {
            session = DesktopProtectedSession(startup: startup) { [presentationLog] in
                presentationLog.samples.append($0)
            }
        } else {
            let mock = SurfaceSession()
            mock.getSurface = { [weak startup] in startup?.video.surface }
            mock.getReady = { [weak startup] in startup?.video.frameReady == true }
            session = mock
        }
    }

    func show(in test: XCTestCase) async {
        let visible = test.expectation(description: "Hosted video viewer attached")
        viewer.onAppearance = { visible.fulfill() }
        window.rootViewController = viewer
        window.makeKeyAndVisible()
        await test.fulfillment(of: [visible], timeout: 3)
        viewer.view.layoutIfNeeded()
        viewer.prepareConnection(with: session)
    }

    func openMedia(_ actual: SocketAddress, _ local: Int) throws -> Int32 {
        var logical = startup.route.peer
        logical.port = local
        var result: Int32?
        startup.openDatagram(generation: startup.generation, local: local, remote: logical,
            make: { peer, port in
                let fd = try self.udp.open(actual, port)
                return DesktopMediaSocket(owning: fd, localPort: port, peer: peer)
            }, adopt: { result = $0; return true })
        return try XCTUnwrap(result)
    }

    func accept(_ progress: DesktopProtectedTransport.Progress, direct: DesktopControlStream) async throws {
        switch progress {
        case .initialCapture, .display, .portOccupied, .decoderUnavailable, .alternateSize, .cursor:
            XCTFail("Unexpected initial capture after installation")
        case .desktop:
            startup.loginResult(.existingDesktop, on: direct)
            events.append("desktop")
        case .verifiedControl:
            try await direct.protectedControlConfirmed()
            startup.confirmControl(.verifiedCurrent, on: direct, generation: startup.generation)
            events.append("protected")
        case .media(let port):
            var peer = startup.route.peer
            peer.port = port
            startup.mediaReady(generation: startup.generation, local: port, remote: peer,
                               now: .now, budget: .seconds(6), presentationBudget: .seconds(6))
            events.append("media")
        }
        XCTAssertFalse(startup.admitsInput)
    }

    func retire() async {
        startup.fail(.cancelled)
        await startup.video.join()
        XCTAssertTrue(startup.video.drained)
        XCTAssertFalse(startup.admitsInput)
        viewer.stop()
        window.isHidden = true
        window.rootViewController = nil
        previous?.makeKeyAndVisible()
        udp.close()
    }

    func check(_ update: DesktopVideoUpdates.Complete, binding: HighPerformanceVideo.Binding,
               vectors: PictureVectors, lights: [SyntheticPictureSupport.Light], submitting: Bool = false) {
        decoded += 1
        let rule = vectors.iosTransportQA.picture
        XCTAssertEqual(received, 1)
        XCTAssertTrue(startup.receivedVideo)
        if !submitting {
            XCTAssertFalse(startup.video.submit(update, from: binding), "No physical presentation receipt in Simulator")
        }
        XCTAssertEqual(startup.admitsInput, rule.allowsInput)
        XCTAssertFalse(startup.committed)
        XCTAssertEqual(update.number, 1)
        XCTAssertEqual(update.timestamp, vectors.videoDelivery.timestamp)
        XCTAssertEqual(update.buffers.count, lights.count)
        let bands = update.buffers.map { binding.band(buffer: $0.buffer, origin: $0.origin, update: update.number) }
        guard let surface = startup.video.surface, let image = surface.compose(bands),
              let gpu = MTLCreateSystemDefaultDevice() else { return XCTFail("Incomplete viewer image") }
        // Use the menu target for a size change, independent of the received
        // buffer and surface. All other pictures use the original fixture.
        let width = expectedReplacement?.width ?? rule.width
        let height = expectedReplacement?.height ?? rule.height
        XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: width, height: height))
        let context = CIContext(mtlDevice: gpu)
        let bandHeight = height / lights.count
        for (i, light) in lights.enumerated() {
            for (dy, bright) in [(bandHeight / 4, light.top), (3 * bandHeight / 4, light.bottom)] {
                let y = height - (i * bandHeight + dy)
                var rgba = [UInt8](repeating: 0, count: 4)
                context.render(image, toBitmap: &rgba, rowBytes: 4,
                    bounds: CGRect(x: width / 2, y: y, width: 1, height: 1),
                    format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                XCTAssertTrue(bright ? rgba[0] > 150 : rgba[0] < 90, "Incorrect region or orientation")
            }
        }
    }
}

extension DesktopSSHTransportTests {
    func testReturnRefreshWaitsForCompletePictureDuringDecoderLoss() {
        typealias Loss = DesktopVideoLossRecovery
        var loss = Loss(.init(submitted: 1, decoded: 1, complete: 1, gaps: 1))
        XCTAssertTrue(loss.allowsInlineRefresh)
        XCTAssertEqual(loss.sample(.init(submitted: 4, decoded: 1, complete: 1, gaps: 1)), .refresh)
        XCTAssertFalse(loss.allowsInlineRefresh)
        _ = loss.sample(.init(submitted: 5, decoded: 2, complete: 1, gaps: 1), foreground: false)
        XCTAssertFalse(loss.allowsInlineRefresh)
        _ = loss.sample(.init(submitted: 6, decoded: 3, complete: 2, gaps: 1), foreground: false)
        XCTAssertTrue(loss.allowsInlineRefresh)
        XCTAssertTrue(loss.blocksInput)
        var stalledAgain = loss
        XCTAssertEqual(stalledAgain.sample(.init(submitted: 9, decoded: 3, complete: 2, gaps: 2)), .refresh)
        XCTAssertFalse(stalledAgain.allowsInlineRefresh)
        loss.presented(1)
        XCTAssertTrue(loss.blocksInput)
        loss.presented(3)
        XCTAssertFalse(loss.blocksInput)
    }

    func testVideoLossWaitsForStalledDecodeThenNewPresentation() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let rule = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url)).iosTransportQA.videoLossRecovery
        typealias Recovery = DesktopVideoLossRecovery
        XCTAssertEqual(Recovery.interval, .milliseconds(rule.observationMS))
        let start = Recovery.Progress(submitted: 10, decoded: 10, complete: 10, gaps: 1)
        var idle = Recovery(start)
        for _ in 0..<30 { XCTAssertEqual(idle.sample(start), .observe) }
        XCTAssertFalse(idle.blocksInput)
        var flowing = Recovery(start)
        for i: UInt64 in 1...4 {
            // Even with no newly assembled or presented frame, decoder
            // progress rules out a missing-reference stall.
            let next = Recovery.Progress(submitted: 10 + i * 6, decoded: 10 + i, complete: 10, gaps: 1)
            XCTAssertEqual(flowing.sample(next), i == 4 ? .finish : .observe)
        }
        var loss = Recovery(start)
        let count = 10 + UInt64(rule.minimumNewSubmissions)
        XCTAssertEqual(loss.sample(.init(submitted: count - 1, decoded: 10, complete: 10, gaps: 1)), .observe)
        let stuck = Recovery.Progress(submitted: count, decoded: 10, complete: 10, gaps: 1)
        XCTAssertEqual(loss.sample(stuck), .refresh)
        XCTAssertTrue(loss.blocksInput)
        loss.presented(10)
        XCTAssertTrue(loss.blocksInput)
        var missing = loss
        for wait in rule.repeatDelaysMS + [rule.finalWaitMS] {
            for _ in 1..<(wait / rule.observationMS) { XCTAssertEqual(missing.sample(stuck), .observe) }
            XCTAssertEqual(missing.sample(stuck), wait == rule.finalWaitMS ? .exhausted : .refresh)
            XCTAssertTrue(missing.blocksInput)
        }
        let renewed = Recovery.Progress(submitted: count + 1, decoded: 11, complete: 11, gaps: 1)
        XCTAssertTrue(rule.cancelDragOnLoss)
        var missed = loss
        for _ in 0..<30 { XCTAssertEqual(missed.sample(renewed, foreground: false), .observe) }
        for tick in 1..<rule.presentationLimit {
            XCTAssertEqual(missed.sample(renewed), rule.redrawSamples.contains(tick) ? .redraw(after: 10) : .observe)
            XCTAssertTrue(missed.blocksInput)
        }
        XCTAssertEqual(missed.sample(renewed), .exhausted)
        XCTAssertTrue(missed.blocksInput)
        var partial = loss
        for step in 1...rule.presentationLimit {
            let n = UInt64(step)
            let progress = Recovery.Progress(submitted: count + n, decoded: 10 + n, complete: 10, gaps: 1)
            XCTAssertEqual(partial.sample(progress), step == rule.presentationLimit ? .exhausted : .observe)
            if step == rule.presentationLimit - 2 {
                var late = partial
                let complete = Recovery.Progress(submitted: count + n + 1, decoded: 11 + n, complete: 11, gaps: 1)
                XCTAssertEqual(late.sample(complete), .redraw(after: 10))
                XCTAssertEqual(late.sample(complete), .exhausted)
            }
        }
        XCTAssertEqual(loss.sample(renewed), .redraw(after: 10))
        loss.presented(10)
        XCTAssertTrue(loss.blocksInput)
        loss.presented(11)
        XCTAssertFalse(loss.blocksInput)
        XCTAssertEqual(loss.sample(.init(submitted: count + 2, decoded: 12, complete: 12, gaps: 1)), .finish)
    }

    func testSecondDecoderStallSupersedesUndeliveredPicture() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let rule = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url)).iosTransportQA.videoLossRecovery
        XCTAssertEqual(rule.missingLiveDrawable, "skipReceipt")
        typealias Recovery = DesktopVideoLossRecovery
        for visible in [false, true] {
            var loss = Recovery(.init(submitted: 10, decoded: 10, complete: 10, gaps: 1))
            XCTAssertEqual(loss.sample(.init(submitted: 13, decoded: 10, complete: 10, gaps: 1), foreground: visible), .refresh)
            let recovered = Recovery.Progress(submitted: 14, decoded: 11, complete: 11, gaps: 1)
            XCTAssertEqual(loss.sample(recovered, foreground: visible), visible ? .redraw(after: 10) : .observe)
            // Three individual submissions, with or without another gap callback.
            for i in 1...rule.minimumNewSubmissions {
                let stalled = Recovery.Progress(submitted: 14 + UInt64(i), decoded: 11, complete: 11, gaps: visible ? 1 : 2)
                let action = loss.sample(stalled, foreground: visible)
                if i == rule.minimumNewSubmissions { XCTAssertEqual(action, .refresh) }
            }
            loss.presented(11)
            XCTAssertTrue(loss.blocksInput)
            let fresh = Recovery.Progress(submitted: 18, decoded: 12, complete: 12, gaps: 2)
            XCTAssertEqual(loss.sample(fresh), .redraw(after: 11))
            var waiting = loss
            let spent = visible ? 2 + rule.minimumNewSubmissions : 1
            for _ in (spent + 1)..<rule.presentationLimit { XCTAssertNotEqual(waiting.sample(fresh), .exhausted) }
            XCTAssertEqual(waiting.sample(fresh), .exhausted)
            var repeated = loss
            for n in 3...rule.secondStall.maxRequests + 1 {
                let frame = UInt64(n + 9)
                let sent = 18 + UInt64(n - 3) * 4
                let action = repeated.sample(.init(submitted: sent + 3, decoded: frame, complete: frame, gaps: n), foreground: false)
                if n > rule.secondStall.maxRequests { XCTAssertEqual(action, .exhausted); break }
                XCTAssertEqual(action, .refresh)
                XCTAssertEqual(repeated.sample(.init(submitted: sent + 4, decoded: frame + 1, complete: frame + 1, gaps: n),
                                                foreground: false), .observe)
            }
            loss.presented(rule.secondStall.minimumFreshPicture)
            XCTAssertFalse(loss.blocksInput)
        }
    }

    func testVirtualReleaseUsesOnlyPinAndScreenPortAcrossRecords() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let rule = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url)).iosTransportQA.viewerSwitch
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let mac = UUID(), alias = UUID(), date = Date.now, now = ContinuousClock.now
        let duration = TimeInterval(rule.mirrorDelaySeconds)
        let elapsed = TimeInterval(rule.virtualCleanup.elapsedSeconds)
        let check = now + .seconds(elapsed)
        typealias Service = PendingVirtualReleases.Service
        func syntheticPin() -> String {
            "ssh-ed25519 " + Data(UUID().uuidString.utf8).base64EncodedString()
        }
        let key = syntheticPin(), other = syntheticPin()
        let service = try XCTUnwrap(Service(key: key, port: 5900))
        var store = PendingVirtualReleases(file: file, interval: duration, date: date, now: now)
        store.record(mac, service: service, date: date, now: now)
        let data = try Data(contentsOf: file)
        XCTAssertNil(data.range(of: Data(key.utf8)))
        let loaded = PendingVirtualReleases(file: file, interval: duration, date: date.addingTimeInterval(elapsed), now: check)
        func remaining(_ id: UUID, _ pin: String?, _ port: Int) -> Int {
            let until = loaded.deadline(for: id, service: Service(key: pin, port: port), now: check)
            return Int(check.duration(to: until ?? check) / .seconds(1))
        }
        XCTAssertEqual(["sameRecord": remaining(mac, nil, 5900),
                        "samePinAndScreenPort": remaining(alias, key, 5900),
                        "differentPin": remaining(alias, other, 5900),
                        "differentScreenPort": remaining(alias, key, 5901),
                        "untrustedAlias": remaining(alias, nil, 5900)], rule.virtualCleanup.remainingSeconds)
        XCTAssertNil(loaded.deadline(for: alias, service: service, now: now + .seconds(duration)))
        try JSONEncoder().encode([mac: date.addingTimeInterval(duration)]).write(to: file)
        let legacy = PendingVirtualReleases(file: file, interval: duration, date: date, now: now)
        XCTAssertEqual(legacy.deadline(for: mac, now: now), now + .seconds(duration))
        XCTAssertNil(legacy.deadline(for: alias, service: service, now: now))
    }

    func testProtectedVideoStartLimits() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.displayTransition.initialVideo
        var pending = TransportSession.ReplacementVideoStart()
        func packet(_ type: UInt8) -> Data {
            Data([0x80, 100] + [UInt8](repeating: 0, count: 10) + [type << 1, 1])
        }
        for type: UInt8 in 0..<64 {
            XCTAssertEqual(pending.admits(packet(type)), rule.startupTypes.contains(type))
            XCTAssertTrue(pending.take().isEmpty)
        }
        let vps = packet(32), next = packet(1)
        XCTAssertFalse(pending.admits(Data()))
        XCTAssertFalse(pending.append(next))
        XCTAssertTrue(pending.admits(vps))
        XCTAssertTrue(pending.append(vps))
        XCTAssertTrue(pending.admits(next))
        XCTAssertTrue(pending.append(next))
        XCTAssertEqual(pending.take(), [vps, next])
        XCTAssertTrue(pending.take().isEmpty)
        XCTAssertFalse(pending.admits(next))
        XCTAssertTrue(pending.admits(vps))
        for _ in 0..<rule.maxPackets { XCTAssertTrue(pending.append(vps)) }
        XCTAssertFalse(pending.append(next))
        XCTAssertTrue(pending.take().isEmpty)
        XCTAssertTrue(pending.admits(vps))
        XCTAssertTrue(pending.append(Data(repeating: 0, count: rule.maxBytes)))
        XCTAssertFalse(pending.append(next))
        XCTAssertTrue(pending.take().isEmpty)
    }
}

extension PictureWindow {
    func sendIncompletePicture(_ peer: PictureControlPeer, vectors: PictureVectors) throws {
        // Only the parameter set survives the first burst. No image can be
        // decoded before the peer answers the request for a fresh picture.
        let units = try SyntheticPictureSupport.makePicture(width: Int32(startup.layout.width),
            height: Int32(startup.layout.height), .standard)
        let packet = try peer.packet(source: vectors.iosTransportQA.displayTransition.source,
            timestamp: vectors.videoDelivery.timestamp &- 3000, sequence: nextSequence,
            nal: XCTUnwrap(units.first), last: false)
        try udp.send(packet, port: 5901)
        nextSequence += 1
    }

    func sendReplacementPicture(_ peer: PictureControlPeer, vectors: PictureVectors, wrongSize: Bool = false) throws {
        let rule = vectors.iosTransportQA.displayTransition
        let units = try SyntheticPictureSupport.makePicture(width: Int32(startup.layout.width - (wrongSize ? 16 : 0)),
            height: Int32(startup.layout.height), .standard)
        startup.video.observeComplete = { [weak self] update, binding in
            guard let self else { return }
            self.received += 1
            self.check(update, binding: binding, vectors: vectors, lights: [.standard], submitting: true)
            if self.session is DesktopProtectedSession {
                let bands = update.buffers.map {
                    binding.band(buffer: $0.buffer, origin: $0.origin, update: update.number)
                }
                XCTAssertTrue(self.startup.video.surface?.enqueue(bands) == true)
            }
        }
        for (index, unit) in units.enumerated() {
            let packet = try peer.packet(source: rule.source, timestamp: vectors.videoDelivery.timestamp,
                sequence: nextSequence + UInt16(index), nal: unit, last: index == units.count - 1)
            try udp.send(packet, port: 5901)
        }
        nextSequence += UInt16(units.count)
    }

    func checkFeedback(_ peer: PictureControlPeer, vectors: PictureVectors,
                       trial: PictureVectors.Profile.AdaptiveFeedback.Trial) async throws {
        let expected = vectors.iosTransportQA.adaptiveFeedback
        XCTAssertEqual(peer.receiverFlags, [expected.receiverFlags, expected.receiverFlags])
        let preceding = nextSequence - Self.firstPictureSequence
        func observe(second: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            var confirmed = false
            var advanced = false
            var clean = 0
            while ContinuousClock.now < deadline {
                for packet in try udp.ratePackets() {
                    let report = try peer.rateReport(packet)
                    XCTAssertLessThanOrEqual(report.kbps, expected.maximumKbps)
                    if report.echo == expected.firstEcho {
                        XCTAssertFalse(advanced, "Rate feedback reverted to the first frame")
                        XCTAssertEqual(report.count, 0)
                        XCTAssertEqual(report.burst, 0)
                        if !second { clean += 1 }
                        continue
                    }
                    guard second, report.echo == expected.secondEcho, report.count == preceding else {
                        XCTAssertTrue(second, "Unexpected echo before the second frame")
                        XCTAssertEqual(report.echo, expected.secondEcho, "Synthetic video timestamp")
                        XCTAssertEqual(report.count, preceding, "Packets before the second timestamp")
                        throw PictureError.invalidConfiguration
                    }
                    advanced = true
                    if report.burst > 0 {
                        XCTAssertEqual(report.burst, trial.missing)
                        XCTAssertFalse(confirmed)
                        confirmed = true
                        clean = 0
                    } else if confirmed || trial.missing == 0 {
                        clean += 1
                    }
                }
                if clean >= 2 { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail(second ? "Missing loss or recovery feedback" : "Missing replacement feedback")
            throw PictureError.transport
        }
        try await observe(second: false)
        nextSequence += trial.missing
        try sendSecondPicture(peer, vectors: vectors, swapFirstTwo: trial.swapFirstTwo)
        try await observe(second: true)
    }

    func sendSecondPicture(_ peer: PictureControlPeer, vectors: PictureVectors, swapFirstTwo: Bool = false) throws {
        let profile = vectors.iosTransportQA
        let units = try SyntheticPictureSupport.makePicture(width: Int32(startup.layout.width),
            height: Int32(startup.layout.height), profile.copyText.replacement)
        startup.video.observeComplete = { [weak self] update, binding in
            guard let self else { return }
            XCTAssertEqual(update.number, 2)
            let bands = update.buffers.map {
                binding.band(buffer: $0.buffer, origin: $0.origin, update: update.number)
            }
            XCTAssertTrue(self.startup.video.surface?.enqueue(bands) == true)
            self.decoded += 1
        }
        var order = Array(units.indices)
        if swapFirstTwo {
            guard order.count >= 2 else { throw PictureError.invalidConfiguration }
            order.swapAt(0, 1)
        }
        for index in order {
            let packet = try peer.packet(source: profile.displayTransition.source,
                timestamp: vectors.videoDelivery.timestamp &+ 3000, sequence: nextSequence &+ UInt16(index),
                nal: units[index], last: index == units.count - 1)
            try udp.send(packet, port: 5901)
        }
        nextSequence &+= UInt16(units.count)
    }

    func checkCopyImage(_ snapshot: Any?, vectors: PictureVectors, newer: Bool = false, preview: Bool = false) throws {
        let image = try XCTUnwrap((snapshot as? UIImage)?.cgImage)
        let profile = vectors.iosTransportQA
        let width = preview ? profile.copyText.previewLimit : profile.picture.width
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, width * profile.picture.height / profile.picture.width)
        let light = newer ? profile.copyText.replacement : .standard
        let context = CIContext()
        for (y, bright) in [(image.height / 4, light.bottom), (3 * image.height / 4, light.top)] {
            var rgba = [UInt8](repeating: 0, count: 4)
            context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
                bounds: CGRect(x: image.width / 2, y: y, width: 1, height: 1),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            XCTAssertTrue(bright ? rgba[0] > 150 : rgba[0] < 90, "Unexpected frozen region")
        }
    }

    func exercise(adapter: DesktopProtectedTransport, peer: PictureControlPeer,
                  vectors: PictureVectors, compound: Bool) async throws {
        let rule = vectors.iosTransportQA.picture
        let delivery = vectors.videoDelivery
        let sources = compound ? delivery.compoundSources : delivery.sources
        let lights: [SyntheticPictureSupport.Light] = compound ? delivery.regionLight : [.standard]
        let height = rule.height / sources.count
        var regions = [UInt32: CGRect]()
        var pictures = [UInt32: [Data]]()
        for (index, source) in sources.enumerated() {
            regions[source] = CGRect(x: 0, y: index * height, width: rule.width, height: height)
            let nals = try SyntheticPictureSupport.makePicture(width: Int32(rule.width), height: Int32(height),
                                                              lights[index])
            if let first = pictures.values.first { XCTAssertTrue(first.prefix(3) == nals.prefix(3)) }
            pictures[source] = nals
        }
        let source = HighPerformanceVideo.Source(attempt: startup.owner.attempt, generation: startup.generation,
                                                 layout: startup.layout)
        let binding = try XCTUnwrap(startup.video.bind(source, viewer: viewer, session: session) {
            XCTFail("No real presentation on this simulator")
        })
        let first = try XCTUnwrap(sources.first)
        let wrong = HighPerformanceLayout(id: UUID(), width: rule.width, height: rule.height, scale: 2, landscape: true)
        do {
            try await adapter.installVideo(confirmed: wrong, streamID: rule.stream, regions: regions,
                authenticated: { XCTFail("Wrong layout") }, deliver: { _ in XCTFail("Wrong layout") })
            XCTFail("Stale layout installed")
        } catch DesktopProtectedTransport.Failure.retired {}
        try await adapter.installVideo(confirmed: startup.layout, streamID: rule.stream, regions: regions,
            authenticated: { [weak self] in
                self?.received += 1
                self?.startup.authenticatedVideo(generation: source.generation, layoutID: source.layout.id, now: .now)
            }, deliver: { [weak self] update in
                self?.check(update, binding: binding, vectors: vectors, lights: lights)
            })
        do {
            try await adapter.installVideo(confirmed: startup.layout, streamID: rule.stream, regions: regions,
                authenticated: { XCTFail("Duplicate owner") }, deliver: { _ in XCTFail("Duplicate owner") })
            XCTFail("Replaced an installed decoder")
        } catch DesktopProtectedTransport.Failure.retired {}
        XCTAssertEqual(rule.drops, ["badTag", "wrongPort", "replay"])
        var bad = try peer.packet(source: first, timestamp: delivery.timestamp, sequence: 2,
                                  nal: Data([2, 1, 0xd0, 0x80]), last: true)
        try udp.send(bad, port: 5900)
        bad[bad.count - 1] ^= 1
        try udp.send(bad, port: 5901)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(received, 0)
        XCTAssertEqual(decoded, 0)
        var sequences = [UInt32: UInt16]()
        var last = Data()
        func send(_ nal: Data, from ssrc: UInt32, marker: Bool) throws {
            let payload = compound ? nal.prefix(2) + Data([0, UInt8(ssrc)]) + nal.dropFirst(2) : nal
            sequences[ssrc, default: 2] += 1
            last = try peer.packet(source: ssrc, timestamp: delivery.timestamp,
                                   sequence: XCTUnwrap(sequences[ssrc]), nal: payload, last: marker)
            try udp.send(last, port: 5901)
        }
        for unit in try XCTUnwrap(pictures[first]).prefix(3) { try send(unit, from: first, marker: false) }
        for index in compound ? delivery.arrival : sources {
            let units = try XCTUnwrap(pictures[index])
            for position in 3..<units.count {
                try send(units[position], from: index, marker: position == units.count - 1)
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while decoded == 0 && !ended && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(received, 1)
        XCTAssertEqual(decoded, rule.updates)
        try udp.send(last, port: 5901)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(decoded, rule.updates)
        XCTAssertFalse(ended)
    }
}
#endif
