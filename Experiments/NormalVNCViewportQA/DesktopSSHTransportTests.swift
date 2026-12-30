import XCTest
import UIKit
import SwiftUI
import Crypto
import Security
@preconcurrency import NIO
@preconcurrency import NIOSSH
@preconcurrency import Citadel
import Darwin
@testable import Mac_Companion

@MainActor private final class DesktopOpeningInterruptionViewer: CompanionVNCViewer {
    var openingHook: (() -> Void)?
    var verificationHook: (() -> Void)?
    override func showConnectionProgress(_ message: String) {
        super.showConnectionProgress(message)
        if message == "Verifying SSH server…", let hook = verificationHook { verificationHook = nil; hook() }
        if message == "Opening encrypted connection…", let hook = openingHook { openingHook = nil; hook() }
    }
}

/// Generated interoperability workload, never an additional golden corpus.
/// SSH authenticates a synthetic account. The RFB peer completes ARD's client
/// exchange but does not claim to validate macOS account authentication.
private final class DesktopSSHRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [String: Int]()
    private var challenge: (@Sendable () -> Void)?
    func holdChallenge(_ send: @escaping @Sendable () -> Void) { lock.withLock { challenge = send } }
    var challengeHeld: Bool { lock.withLock { challenge != nil } }
    func deliverChallenge() {
        let send = lock.withLock { defer { challenge = nil }; return challenge }
        send?()
    }
    func add(_ key: String, by amount: Int = 1) { lock.lock(); values[key, default: 0] += amount; lock.unlock() }
    func count(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; return values[key, default: 0] }
}
/// Holds a write completion without making the channel itself unwritable.
/// A read counter lets the test distinguish local backpressure from a reverse
/// direction being incorrectly stalled by that held completion.
private final class DesktopHeldRelayWrites: ChannelOutboundHandler, @unchecked Sendable {
    typealias OutboundIn = ByteBuffer
    private var completions: [EventLoopPromise<Void>] = []
    private(set) var reads = 0
    private let forwardReads: Bool
    init(forwardReads: Bool = false) { self.forwardReads = forwardReads }
    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        if let promise { completions.append(promise) }
    }
    func read(context: ChannelHandlerContext) {
        reads += 1
        if forwardReads { context.read() }
    }
    func releaseWrites() {
        let pending = completions; completions.removeAll()
        for promise in pending { promise.succeed(()) }
    }
    func handlerRemoved(context: ChannelHandlerContext) { releaseWrites() }
}
private final class DesktopSSHAuth: NIOSSHServerUserAuthenticationDelegate, @unchecked Sendable {
    let record: DesktopSSHRecord
    init(_ record: DesktopSSHRecord) { self.record = record }
    var supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods { .password }
    func requestReceived(request: NIOSSHUserAuthenticationRequest, responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>) {
        record.add("auth")
        if request.username == "synthetic", case .password(let login) = request.request, login.password == "synthetic-only" {
            responsePromise.succeed(.success)
        } else { responsePromise.succeed(.failure) }
    }
}
private final class DesktopSSHEcho: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    let record: DesktopSSHRecord
    init(_ record: DesktopSSHRecord) { self.record = record }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        if case .byteBuffer(let bytes) = unwrapInboundIn(data).data { record.add("echoBytes", by: bytes.readableBytes) }
        context.writeAndFlush(data, promise: nil)
    }
}
private enum DesktopStartupSizeAnnouncement: Equatable, Sendable {
    case newFBSize, repeatedNewFBSize, extendedDesktopSize(screenID: UInt8)

    var update: [UInt8] {
        // One size rectangle announcing a 256 x 128 desktop.
        let header: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 128]
        switch self {
        case .newFBSize, .repeatedNewFBSize:
            return header + [255, 255, 255, 33]
        case .extendedDesktopSize(let screenID):
            let oneScreen: [UInt8] = [1, 0, 0, 0, 0, 0, 0, screenID, 0, 0, 0, 0, 1, 0, 0, 128, 0, 0, 0, 0]
            return header + [255, 255, 254, 204] + oneScreen
        }
    }
}
/// Only the hosted readiness tests drive this peer. The XCTest task controls
/// when the last scanline is sent without stalling the SSH event loop.
private final class DesktopStandardPicture: @unchecked Sendable {
    let initiallyVirtual: Bool
    let deferSourceLayout: Bool
    init(initiallyVirtual: Bool, deferSourceLayout: Bool = false) {
        self.initiallyVirtual = initiallyVirtual
        self.deferSourceLayout = deferSourceLayout
    }
    private let lock = NSLock()
    private var child: Channel?
    private var resize: [UInt8]?
    private var corner: [UInt8]?
    func matchesCorner(_ bytes: [UInt8]) -> Bool {
        lock.withLock { corner == Array(bytes.dropFirst(2)) }
    }
    func attach(_ channel: Channel) { lock.withLock { child = channel } }
    var attached: Bool { lock.withLock { child != nil } }
    func requested(_ bytes: [UInt8]) { lock.withLock { resize = bytes } }
    var request: [UInt8]? { lock.withLock { resize } }

    private static func pair(_ n: Int) -> [UInt8] {
        [UInt8(n >> 8), UInt8(truncatingIfNeeded: n)]
    }
    private static func rectangle(_ width: Int, _ height: Int, y: Int, encoding: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0, 0, 0, 1, 0, 0]
        bytes += pair(y) + pair(width) + pair(height)
        bytes += pair(Int(encoding >> 16)) + pair(Int(encoding & 65535))
        return bytes
    }
    static func layout(width: Int, height: Int, virtual: Bool) -> [UInt8] {
        var body = [UInt8](repeating: 0, count: 76)
        func field(_ offset: Int, _ value: Int) {
            body.replaceSubrange(offset..<(offset + 2), with: pair(value))
        }
        field(0, 5); field(2, width / 2); field(4, height / 2)
        field(6, width); field(8, height); field(18, 1)
        body[13] = 5; body[39] = 5; body[17] = virtual ? 1 : 0
        field(44, height / 2); field(46, width / 2)
        field(52, height); field(54, width)
        return rectangle(width, height, y: 0, encoding: 1105) + pair(body.count) + body
    }
    private func write(_ bytes: [UInt8]) async throws {
        guard let channel = lock.withLock({ child }) else { throw POSIXError(.ENOTCONN) }
        try await channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes)))).get()
    }
    func sourceRow(_ row: Int, width: Int) async throws {
        try await write(Self.rectangle(width, 1, y: row, encoding: 0) + [UInt8](repeating: 0, count: 4 * width))
    }
    func announceSource(width: Int, height: Int) async throws {
        try await write(Self.layout(width: width, height: height, virtual: false))
    }
    func announceSource(width: Int, height: Int, catalogue: Data) async throws {
        try await write(Self.rectangle(width, height, y: 0, encoding: 1105) + Self.pair(catalogue.count) + catalogue)
    }
    func configure(width: Int, height: Int) async throws {
        lock.withLock { corner = Self.pair(width - 1) + Self.pair(height - 1) }
        // NewFBSize must precede a layout that extends beyond the old canvas.
        try await write(Self.rectangle(width, height, y: 0, encoding: UInt32(bitPattern: -223)))
        try await write(Self.layout(width: width, height: height, virtual: true))
    }
    func region(width: Int, height: Int, last: Bool) async throws {
        let rows = last ? 1 : height - 1
        var bytes = Self.rectangle(width, rows, y: last ? height - 1 : 0, encoding: 5)
        // Hextile background in the negotiated little-endian pixel format.
        // Subsequent tiles inherit the same color within this rectangle.
        bytes += last ? [2, 30, 90, 180, 0] : [2, 180, 90, 30, 0]
        let tiles = ((width + 15) / 16) * ((rows + 15) / 16)
        bytes += repeatElement(UInt8(0), count: tiles - 1)
        try await write(bytes)
    }
}

private final class DesktopSyntheticRFB: ChannelInboundHandler, @unchecked Sendable {
    enum Greeting: Sendable { case normal, empty, version, partial, malformed, securityByte, rejected, silent, denied, delayedChallenge }
    var greeting: Greeting = .normal
    typealias InboundIn = SSHChannelData
    typealias OutboundOut = SSHChannelData
    let record: DesktopSSHRecord
    private var input = ByteBuffer()
    private var stage = 0
    private let cursorPackets: [[UInt8]]
    private var sentCursorPackets = false
    private var sentDisplayLayout = false
    private let serverInitSize: (UInt16, UInt16)
    private let startupSize: DesktopStartupSizeAnnouncement?
    var picture: DesktopStandardPicture?
    var keyProbe: (request: [UInt8], reply: [UInt8])?
    init(_ record: DesktopSSHRecord, cursorPackets: [[UInt8]] = [], serverInitSize: (UInt16, UInt16) = (256, 128),
         startupSize: DesktopStartupSizeAnnouncement? = nil) {
        self.record = record; self.cursorPackets = cursorPackets; self.serverInitSize = serverInitSize
        self.startupSize = startupSize
    }
    private func send(_ bytes: [UInt8], _ context: ChannelHandlerContext) {
        context.writeAndFlush(wrapOutboundOut(.init(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes)))), promise: nil)
    }
    func channelActive(context: ChannelHandlerContext) {
        context.fireChannelActive()
        switch greeting {
        case .silent: return
        case .empty, .partial:
            if greeting == .partial { send(Array("RFB 003.".utf8), context) }
            // A successful SSH open followed by EOF, not a forwarding refusal.
            let channel = context.channel
            context.eventLoop.scheduleTask(in: .milliseconds(60)) { channel.close(promise: nil) }
        case .malformed: send(Array("RFB 003.889!".utf8), context)
        default: send(Array("RFB 003.889\n".utf8), context)
        }
    }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .byteBuffer(var buffer) = unwrapInboundIn(data).data else { context.close(promise: nil); return }
        input.writeBuffer(&buffer)
        guard input.readableBytes <= 32768 else { context.close(promise: nil); return }
        while true {
            switch stage {
            case 0:
                guard input.readBytes(length: 12) != nil else { return }
                if greeting == .version || greeting == .malformed || greeting == .securityByte {
                    if greeting == .version { record.add("versionOnly") }
                    if greeting == .securityByte { send([1], context) }
                    context.close(promise: nil)
                    return
                }
                if keyProbe != nil { send([2, 30, 33], context); stage = 10; continue }
                send([1, 30], context); stage = 1
            case 10:
                guard let keyProbe, let query = input.readBytes(length: keyProbe.request.count) else { return }
                guard query == keyProbe.request else { context.close(promise: nil); return }
                record.add("keyQuery")
                send(keyProbe.reply, context)
                stage = 11
            case 11:
                if input.readableBytes > 0 { record.add("unexpectedLogin") }
                return
            case 1:
                guard let choice: UInt8 = input.readInteger() else { return }
                guard choice == 30 else { context.close(promise: nil); return }
                // RFC 2409 1024-bit group; server exponent one, disposable test only.
                let hex = "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DDEF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7EDEE386BFB5A899FA5AE9F24117C4B1FE649286651ECE65381FFFFFFFFFFFFFFFF"
                let prime = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
                    let start = hex.index(hex.startIndex, offsetBy: i)
                    return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
                }
                let challenge: [UInt8] = [0, 2, 0, 128] + prime + [UInt8](repeating: 0, count: 127) + [2]
                stage = 2
                if greeting == .delayedChallenge {
                    let channel = context.channel
                    record.holdChallenge {
                        channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: challenge))), promise: nil)
                    }
                } else { send(challenge, context) }
            case 2:
                guard input.readBytes(length: 256) != nil else { return }
                record.add("ardExchange")
                if greeting == .rejected { send([0, 0, 0, 1, 0, 0, 0, 0], context); return }
                send([0, 0, 0, 0], context); stage = 3
            case 3:
                guard input.readBytes(length: 1) != nil else { return }
                let name = Array("Synthetic Desktop".utf8)
                let (width, height) = serverInitSize
                send([UInt8(width >> 8), UInt8(width & 255), UInt8(height >> 8), UInt8(height & 255), 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0,
                      0, 0, 0, UInt8(name.count)] + name, context); stage = 4
            default:
                guard let kind: UInt8 = input.getInteger(at: input.readerIndex) else { return }
                let count: Int
                switch kind {
                case 0: count = 20
                case 2:
                    guard let encodings: UInt16 = input.getInteger(at: input.readerIndex + 2) else { return }
                    count = 4 + Int(encodings) * 4
                case 3: count = 10
                case 4: count = 8
                case 5: count = 6
                case 9: count = 16 // Apple automatic framebuffer delivery, enabled after valid layout metadata.
                case 29: count = 196 // Virtual display configuration.
                case 6:
                    guard let length: UInt32 = input.getInteger(at: input.readerIndex + 4) else { return }
                    guard length <= 16384 else { context.close(promise: nil); return }; count = 8 + Int(length)
                default: context.close(promise: nil); return
                }
                guard let bytes = input.readBytes(length: count) else { return }
                if kind == 2 {
                    for offset in stride(from: 4, to: bytes.count, by: 4) {
                        let encoding = bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                        record.add("encoding.\(Int32(bitPattern: encoding))")
                    }
                } else if kind == 3 {
                    record.add("update")
                    let onePixel = bytes[2...9].elementsEqual([0, 0, 0, 0, 0, 1, 0, 1])
                    if record.count("update") == 1 && onePixel && bytes[1] == 0 { record.add("initialLayoutProbe") }
                    if let picture {
                        if !sentDisplayLayout {
                            sentDisplayLayout = true
                            picture.attach(context.channel)
                            if !picture.deferSourceLayout {
                                send(DesktopStandardPicture.layout(width: Int(serverInitSize.0), height: Int(serverInitSize.1),
                                                                   virtual: picture.initiallyVirtual), context)
                            }
                        }
                        input.discardReadBytes(); continue
                    }
                    guard serverInitSize == (256, 128) || startupSize != nil else { record.add("unexpectedVideoRequest"); context.close(promise: nil); return }
                    if !onePixel && record.count("virtualResize") == 0 { record.add("physicalFrameRequest") }
                    if let startupSize, record.count("update") == 1 {
                        // The first probe only discovers the framebuffer size. A new
                        // probe at that geometry must solicit its physical layout.
                        send(startupSize.update, context)
                        if startupSize == .repeatedNewFBSize {
                            let channel = context.channel, record = self.record, notice = startupSize.update
                            context.eventLoop.scheduleRepeatedTask(initialDelay: .milliseconds(150), delay: .milliseconds(150)) { task in
                                guard channel.isActive, record.count("physicalFrameRequest") == 0,
                                      record.count("duplicateSizeNotices") < 20 else { task.cancel(); return }
                                record.add("duplicateSizeNotices")
                                channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: notice))), promise: nil)
                            }
                        }
                        input.discardReadBytes(); continue
                    }
                    if startupSize != nil && !sentDisplayLayout {
                        // An idle desktop has no changes to satisfy an incremental request.
                        if bytes[1] != 0 { input.discardReadBytes(); continue }
                        if onePixel {
                            record.add("layoutReprobe")
                            // This peer supplies layout only on an explicit full-canvas fallback.
                            if startupSize == .repeatedNewFBSize { input.discardReadBytes(); continue }
                        } else if bytes[2...9].elementsEqual([0, 0, 0, 0, 1, 0, 0, 128]) {
                            record.add("fullLayoutProbe")
                        }
                    }
                    if !sentDisplayLayout && record.count("encoding.1105") > 0 {
                        sentDisplayLayout = true
                        var layout = DesktopStandardPicture.layout(width: 256, height: 128, virtual: false)
                        if onePixel { layout[3] = 2 }
                        if onePixel { layout += [0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 180, 90, 30, 0] }
                        send(layout, context)
                    }
                    if onePixel || startupSize == .repeatedNewFBSize { input.discardReadBytes(); continue }
                    // 256 x 128 raw BGRA image, with a distinct synthetic color.
                    var frame: [UInt8] = [0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 128, 0, 0, 0, 0]
                    for _ in 0..<32768 { frame += [180, 90, 30, 0] }
                    send(frame, context)
                    if !sentCursorPackets && !cursorPackets.isEmpty {
                        sentCursorPackets = true
                        for packet in cursorPackets { send(packet, context) }
                        record.add("cursorPacketsSent")
                    }
                } else if kind == 29 {
                    picture?.requested(bytes)
                    record.add("virtualResize")
                }
                else if kind == 9 { record.add(bytes[4...7].allSatisfy { $0 == 0 } ? "automaticUpdatesStart" : "automaticUpdatesStop") }
                else if kind == 4 { record.add(bytes[1] == 0 ? "keyUp" : "keyDown") }
                else if kind == 5 {
                    record.add(bytes[1] == 0 ? "pointerUp" : "pointerDown")
                    if picture?.matchesCorner(bytes) == true {
                        record.add(bytes[1] == 0 ? "cornerUp" : "cornerDown")
                    }
                }
            }
            input.discardReadBytes()
        }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
}
// A real SSH peer delays cleanup after forwarded EOF, exposing a parent that
// closes before the old Screen Sharing socket has finished retiring.
private final class DesktopRetiringPeer: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    let record: DesktopSSHRecord
    let responds: Bool
    init(_ record: DesktopSSHRecord, responds: Bool) { self.record = record; self.responds = responds }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? ChannelEvent, case .inputClosed = event {
            record.add("forwardedEOF")
            if responds {
                let channel = context.channel, record = record
                context.eventLoop.scheduleTask(in: .milliseconds(80)) {
                    record.add(channel.isActive ? "peerCleanup" : "prematureParentClose")
                    channel.close(promise: nil)
                }
            }
        } else { context.fireUserInboundEventTriggered(event) }
    }
}
private final class DesktopSSHServer: @unchecked Sendable {
    var returnProbe: (request: [UInt8], reply: [UInt8])?
    var thirdProbe: (request: [UInt8], reply: [UInt8])?
    enum Mode: Sendable { case echo, rfb, denied, silent, retiring, stalledRetirement }
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let key = NIOSSHPrivateKey(ed25519Key: .init())
    let files = FilesDirectoryTestProbe()
    var heldRead: EventLoopPromise<Void>?
    var heldReplacement: EventLoopPromise<Void>?
    var initialGreeting: DesktopSyntheticRFB.Greeting = .normal
    var replacementGreeting: (@Sendable (Int) -> DesktopSyntheticRFB.Greeting)?
    var keyProbe: (request: [UInt8], reply: [UInt8])?
    let record = DesktopSSHRecord()
    var picture: DesktopStandardPicture?
    let mode: Mode
    let screenPort: Int
    let serverInitSize: (UInt16, UInt16)
    let startupSize: DesktopStartupSizeAnnouncement?
    let cursorPackets: [[UInt8]]
    var listener: Channel!
    private var clients: [Channel] = [] // Sole server event loop.
    init(_ mode: Mode, screenPort: Int = 5900, cursorPackets: [[UInt8]] = [], serverInitSize: (UInt16, UInt16) = (256, 128),
         startupSize: DesktopStartupSizeAnnouncement? = nil) {
        self.mode = mode; self.screenPort = screenPort; self.cursorPackets = cursorPackets; self.serverInitSize = serverInitSize
        self.startupSize = startupSize
    }
    var port: Int { listener.localAddress!.port! }
    var hostKey: String { String(openSSHPublicKey: key.publicKey) }
    func start(loopback: String = "127.0.0.1") async throws {
        precondition(loopback == "127.0.0.1" || loopback == "::1")
        listener = try await ServerBootstrap(group: group).childChannelInitializer { [self] channel in
            clients.append(channel); record.add("tcp")
            if mode == .silent { return channel.eventLoop.makeSucceededFuture(()) }
            let handler = NIOSSHHandler(role: .server(.init(hostKeys: [key], userAuthDelegate: DesktopSSHAuth(record))),
                allocator: channel.allocator, inboundChildChannelInitializer: { [self] child, type in
                    if case .session = type, let heldRead = self.heldRead {
                        self.files.openedChild(child)
                        return installFilesTestChild(child, probe: self.files,
                                                     downloadBytes: Data(repeating: 42, count: 4096),
                                                     releaseRead: heldRead.futureResult)
                    }
                    guard mode != .denied, case .directTCPIP(let request) = type,
                          request.targetHost == "127.0.0.1", request.targetPort == screenPort else {
                        return child.eventLoop.makeFailedFuture(DesktopSSHFailure.forwarding)
                    }
                    record.add("forward")
                    if let gate = self.heldReplacement, record.count("forward") == 2 {
                        child.closeFuture.whenComplete { _ in self.record.add("lateClose") }
                        return gate.futureResult.flatMap { child.pipeline.addHandler(DesktopSSHEcho(self.record)) }
                    }
                    let ordinal = record.count("forward")
                    if ordinal >= 2, let greeting = self.replacementGreeting?(ordinal - 1), greeting != .normal {
                        if greeting == .denied { return child.eventLoop.makeFailedFuture(DesktopSSHFailure.forwarding) }
                        let peer = DesktopSyntheticRFB(self.record, serverInitSize: self.serverInitSize)
                        peer.greeting = greeting
                        return child.pipeline.addHandler(peer)
                    }
                    let probe = ordinal == 1 ? self.keyProbe : ordinal == 3 ? self.thirdProbe : self.returnProbe
                    if let keyProbe = probe {
                        let peer = DesktopSyntheticRFB(self.record)
                        peer.keyProbe = keyProbe
                        return child.pipeline.addHandler(peer)
                    }
                    if self.mode == .retiring || self.mode == .stalledRetirement {
                        return child.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).flatMap {
                            child.pipeline.addHandler(DesktopRetiringPeer(self.record, responds: self.mode == .retiring))
                        }
                    }
                    return child.getOption(SSHChildChannelOptions.peerMaximumMessageLength).flatMap { maximum in
                        self.record.add("peerPacket.\(maximum)")
                        if self.mode == .echo { return child.pipeline.addHandler(DesktopSSHEcho(self.record)) }
                        let peer = DesktopSyntheticRFB(self.record, cursorPackets: self.cursorPackets,
                                                     serverInitSize: self.serverInitSize, startupSize: self.startupSize)
                        peer.picture = self.picture
                        if ordinal == 1 { peer.greeting = self.initialGreeting }
                        return child.pipeline.addHandler(peer)
                    }
                })
            return channel.pipeline.addHandler(handler)
        }.bind(host: loopback, port: 0).get()
    }
    func activeClients() async throws -> Int { try await group.next().submit { self.clients.filter(\.isActive).count }.get() }
    func disconnectClients() async throws {
        for client in try await group.next().submit({ self.clients }).get() { try? await client.close().get() }
    }
    func close() async throws { try await disconnectClients(); try await listener.close().get(); try await group.shutdownGracefully() }
}
private func desktopWriterFinished(_ group: DispatchGroup) -> Bool { group.wait(timeout: .now() + 6) == .success }

@MainActor final class DesktopSSHTransportTests: XCTestCase {
    private func wait(_ label: String, _ predicate: () -> Bool) async throws {
        for _ in 0..<400 { if predicate() { return }; try await Task.sleep(for: .milliseconds(25)) }
        XCTFail(label); throw POSIXError(.ETIMEDOUT)
    }
    private func open(_ server: DesktopSSHServer, password: String = "synthetic-only",
                      coordinatorOwnsParent: Bool = false, macID: UUID? = nil) async throws -> DirectDesktopSSHTunnel {
        let trusted = server.hostKey
        return try await DirectDesktopSSHTunnel.open(addresses: ["127.0.0.1"], sshPort: server.port, screenSharingPort: server.screenPort,
            username: "synthetic", password: password, coordinatorOwnsParent: coordinatorOwnsParent, macID: macID, validateHost: { key in
                guard key == trusted else { throw TerminalSecretStore.Failure.changedKey }
            })
    }
    func testSavedFallbackOwnsTheOnlyVerifiedSSHConnection() async throws {
        let server = DesktopSSHServer(.echo)
        try await server.start(loopback: "127.0.0.1")
        let trusted = server.hostKey
        do {
            let routes = ["192.0.2.1", "127.0.0.2", "127.0.0.1", "127.0.0.3"]
            var tried: [String] = []
            let tunnel = try await DirectDesktopSSHTunnel.open(
                addresses: routes, sshPort: server.port, screenSharingPort: server.screenPort,
                username: "synthetic", password: "synthetic-only", coordinatorOwnsParent: true,
                validateHost: { key in
                    guard key == trusted else { throw TerminalSecretStore.Failure.changedKey }
                }, attemptingAddress: { tried.append($0) })
            XCTAssertEqual(tried, Array(routes.prefix(3)))
            XCTAssertEqual(tunnel.session.endpoint.address, routes[2])
            XCTAssertEqual(tunnel.session.peer.ipAddress, routes[2])
            XCTAssertEqual(server.record.count("auth"), 1)
            XCTAssertEqual(server.record.count("forward"), 1)
            await tunnel.close()
        } catch { try? await server.close(); throw error }
        try await server.close()
    }

    func testDualStackNameKeepsTheConnectedPeerSeparateFromItsDisplayAddress() async throws {
        // Each listener accepts only one family. Resolve the same label in
        // both cases so a second lookup cannot stand in for the socket peer.
        for address in ["::1", "127.0.0.1"] {
            let server = DesktopSSHServer(.echo)
            try await server.start(loopback: address)
            let trusted = server.hostKey
            do {
                let tunnel = try await DirectDesktopSSHTunnel.open(
                    addresses: ["localhost"], sshPort: server.port, screenSharingPort: server.screenPort,
                    username: "synthetic", password: "synthetic-only", coordinatorOwnsParent: true,
                    validateHost: { key in
                        guard key == trusted else { throw TerminalSecretStore.Failure.changedKey }
                    })
                let parent = tunnel.session
                XCTAssertEqual(parent.endpoint.address, "localhost")
                XCTAssertEqual(parent.peer.ipAddress, address)
                XCTAssertEqual(parent.peer.port, server.port)
                XCTAssertEqual(server.record.count("auth"), 1)
                XCTAssertEqual(server.record.count("forward"), 1)
                await tunnel.close()
                XCTAssertFalse(parent.isActive)
            } catch { try? await server.close(); throw error }
            try await server.close()
        }
    }

    func testLocalBridgeCannotSupplyTheNumericSSHPeer() throws {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return XCTFail("socketpair") }
        defer { for fd in pair { Darwin.close(fd) } }
        XCTAssertThrowsError(try DesktopSSHSession.connectedPeer(pair[0]))
    }

    func testProgressOnlyClaimsSecurityAfterTrustAndSSHKeyExchange() async throws {
        let server = DesktopSSHServer(.echo); try await server.start()
        var trusted = false, messages: [String] = []
        do {
            let tunnel = try await DirectDesktopSSHTunnel.open(addresses: ["127.0.0.1"], sshPort: server.port,
                screenSharingPort: server.screenPort, username: "synthetic", password: "synthetic-only", validateHost: { key in
                    XCTAssertEqual(key, server.hostKey)
                    XCTAssertEqual(server.record.count("auth"), 0)
                    XCTAssertFalse(messages.contains("Signing in to Remote Login…"))
                    trusted = true
                }, attemptingAddress: { address in
                    messages.append(DirectConnectionEndpoint.tryingLabel(address))
                }, progress: { message in
                    if message == "Signing in to Remote Login…" { XCTAssertTrue(trusted) }
                    messages.append(message)
                })
            try await wait("The real SSH user-authentication request reports progress") { messages.contains("Signing in to Remote Login…") }
            XCTAssertEqual(Array(messages.prefix(3)), ["Connecting to Remote Login…", "Trying 127.0.0.1", "Verifying SSH server…"])
            XCTAssertTrue(messages.contains("Opening encrypted connection…"))
            XCTAssertEqual(server.record.count("auth"), 1, "Observing progress must not change the authentication offer")
            await tunnel.close()
        } catch { try? await server.close(); throw error }
        try await server.close()
    }
    func testBoundedEncryptedBridgePreservesFourMiBAndCloses() async throws {
        let server = DesktopSSHServer(.echo); try await server.start()
        do {
            let tunnel = try await open(server), fd = tunnel.takeSocket()
            let valid = await Task.detached {
                var timeout = timeval(tv_sec: 5, tv_usec: 0)
                _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                let count = 4 * 1024 * 1024, group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    var buffer = [UInt8](repeating: 0x5a, count: 16384), sent = 0
                    while sent < count {
                        for i in buffer.indices { buffer[i] = UInt8((sent + i) % 251) }
                        let n = Darwin.write(fd, &buffer, buffer.count)
                        if n < 0 && errno == EINTR { continue }; if n <= 0 { break }; sent += n
                    }
                    group.leave()
                }
                var received = 0, valid = true, buffer = [UInt8](repeating: 0, count: 16384)
                while received < count {
                    let n = Darwin.read(fd, &buffer, buffer.count)
                    if n < 0 && errno == EINTR { continue }; if n <= 0 { valid = false; break }
                    for i in 0..<n where buffer[i] != UInt8((received + i) % 251) { valid = false }; received += n
                }
                let finished = desktopWriterFinished(group)
                Darwin.close(fd); return finished && valid && received == count
            }.value
            XCTAssertTrue(valid)
            let counts = try await tunnel.counts()
            XCTAssertEqual(counts.outbound, 4 * 1024 * 1024); XCTAssertEqual(counts.inbound, 4 * 1024 * 1024)
            let diagnostics = try await tunnel.diagnosticCounters()
            XCTAssertEqual(diagnostics["outboundBytes"], Double(counts.outbound))
            XCTAssertEqual(diagnostics["inboundBytes"], Double(counts.inbound))
            for key in ["outboundQueuedBytes", "inboundQueuedBytes", "outboundPeakQueuedBytes", "inboundPeakQueuedBytes"] {
                let value = try XCTUnwrap(diagnostics[key]); XCTAssertGreaterThanOrEqual(value, 0)
                XCTAssertLessThanOrEqual(value, Double(DesktopSSHRelay.limit))
            }
            for key in ["outboundWriteMaxMS", "inboundWriteMaxMS"] {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(diagnostics[key]), 0)
            }
            XCTAssertTrue(JSONSerialization.isValidJSONObject(diagnostics))
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
            let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let policy = try XCTUnwrap(fixture["sshTransportPolicy"] as? [String: Any])
            XCTAssertEqual(DesktopSSHRelay.limit, policy["queueLimitBytes"] as? Int)
            let retirement = try XCTUnwrap(policy["retirement"] as? [String: Any])
            XCTAssertEqual(DirectDesktopSSHTunnel.retirementSeconds, (retirement["maximumSeconds"] as? NSNumber)?.int64Value)
            let packetLimit = try XCTUnwrap(policy["maximumSSHPacketBytes"] as? Int)
            XCTAssertEqual(server.record.count("peerPacket.\(packetLimit)"), 1)
            XCTAssertEqual(policy["receiveWindowBytes"] as? Int, packetLimit)
            XCTAssertEqual(policy["backpressureScope"] as? String, "perDirection")
            XCTAssertEqual(policy["sourceReadRequiresOwnQueueBelowHighWatermark"] as? Bool, true)
            XCTAssertEqual(policy["sourceReadRequiresDestinationWritable"] as? Bool, true)
            XCTAssertEqual(policy["reversePendingWritesBlockSourceRead"] as? Bool, false)
            XCTAssertLessThanOrEqual(counts.peak, DesktopSSHRelay.limit)
            XCTAssertEqual(policy["plaintextFallback"] as? Bool, false)
            await tunnel.close(); await tunnel.close()
            XCTAssertFalse(tunnel.bridge.isActive); XCTAssertFalse(tunnel.remote.isActive)
            try await server.close()
        } catch { try? await server.close(); throw error }
    }
    func testBackpressureIsIndependentInBothRelayDirections() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        do {
            for stalledDirection in 0..<2 {
                let relays = DesktopSSHRelay.pair()
                let relayList = [relays.0, relays.1]
                let gates = [DesktopHeldRelayWrites(), DesktopHeldRelayWrites()]
                var channels: [Channel] = [], peers: [Int32] = []
                do {
                    for direction in 0..<2 {
                        var pair: [Int32] = [-1, -1]
                        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw DesktopSSHFailure.socket }
                        peers.append(pair[0])
                        let gate = gates[direction], relay = relayList[direction]
                        let channel = try await ClientBootstrap(group: group)
                            .channelOption(ChannelOptions.autoRead, value: false)
                            .channelInitializer { $0.pipeline.addHandlers(gate, relay) }
                            .withConnectedSocket(pair[1]).get()
                        channels.append(channel)
                    }
                    let source = channels[stalledDirection], reverse = channels[1 - stalledDirection]
                    let sourceGate = gates[stalledDirection], destinationGate = gates[1 - stalledDirection]
                    let sourceRelay = relayList[stalledDirection]
                    try await source.eventLoop.submit {
                        let sourceBefore = sourceGate.reads, reverseBefore = destinationGate.reads
                        var frame = ByteBufferAllocator().buffer(capacity: 65536)
                        frame.writeRepeatingByte(0x5a, count: 65536)
                        source.pipeline.fireChannelRead(NIOAny(frame))
                        source.pipeline.fireChannelReadComplete()
                        XCTAssertEqual(sourceRelay.queuedBytes, 65536)
                        XCTAssertTrue(source.isWritable); XCTAssertTrue(reverse.isWritable)
                        source.read(); reverse.read()
                        XCTAssertEqual(sourceGate.reads, sourceBefore, "This direction must pause at its own queue watermark")
                        XCTAssertEqual(destinationGate.reads, reverseBefore + 1,
                            "A held write in one direction must not block reading input in the reverse direction")
                        destinationGate.releaseWrites()
                        XCTAssertEqual(sourceRelay.queuedBytes, 0)
                        XCTAssertEqual(sourceGate.reads, sourceBefore + 1, "Write completion must resume its own blocked reader")
                    }.get()
                    for channel in channels { try? await channel.close().get() }
                    for peer in peers { Darwin.close(peer) }
                } catch {
                    for channel in channels { try? await channel.close().get() }
                    for peer in peers { Darwin.close(peer) }
                    throw error
                }
            }
            try await group.shutdownGracefully()
        } catch { try? await group.shutdownGracefully(); throw error }
    }
    func testEncryptedTunnelDeliversReverseInputWhileVideoWritesAreHeld() async throws {
        let server = DesktopSSHServer(.echo); try await server.start()
        do {
            let tunnel = try await open(server), fd = tunnel.takeSocket()
            let heldVideo = DesktopHeldRelayWrites(forwardReads: true)
            try await tunnel.bridge.pipeline.addHandler(heldVideo, position: .first).get()
            var video = [UInt8](repeating: 0x5a, count: 65536)
            XCTAssertEqual(Darwin.write(fd, &video, video.count), video.count)
            var queued = false
            for _ in 0..<100 {
                if try await tunnel.diagnosticCounters()["inboundQueuedBytes"] == 65536 { queued = true; break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(queued, "The encrypted video path must actually be stalled for this test")
            // Repeated separate writes prevent an already-permitted socket read
            // from making a direction-coupling regression appear to pass.
            var input = [UInt8](repeating: 0x31, count: 16)
            for index in 1...4 {
                XCTAssertEqual(Darwin.write(fd, &input, input.count), input.count)
                try await Task.sleep(for: .milliseconds(50))
                XCTAssertEqual(server.record.count("echoBytes"), 65536 + 16 * index,
                    "The synthetic SSH peer must receive each input while video delivery is blocked")
            }
            try await tunnel.bridge.eventLoop.submit { heldVideo.releaseWrites() }.get()
            Darwin.close(fd); await tunnel.close(); try await server.close()
        } catch { try? await server.close(); throw error }
    }
    func testIdentityRejectionHappensBeforePasswordOrForwarding() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for row in try XCTUnwrap(fixture["sshTransportCases"] as? [[String: Any]]) {
            let server = DesktopSSHServer(.echo); try await server.start()
            let accept = row["authenticate"] as? Bool == true
            do {
                let tunnel = try await DirectDesktopSSHTunnel.open(addresses: ["127.0.0.1"], sshPort: server.port,
                    screenSharingPort: 5900, username: "synthetic", password: "synthetic-only", validateHost: { _ in
                        if !accept { throw TerminalSecretStore.Failure.rejectedKey }
                    })
                await tunnel.close(); XCTAssertTrue(accept)
            } catch { XCTAssertFalse(accept) }
            XCTAssertEqual(server.record.count("auth"), accept ? 1 : 0)
            XCTAssertEqual(server.record.count("forward"), accept ? 1 : 0)
            try await server.close()
        }
    }
    func testCustomScreenSharingPortUsesTheSameFixedLoopbackForward() async throws {
        let server = DesktopSSHServer(.echo, screenPort: 5902); try await server.start()
        let tunnel = try await open(server)
        XCTAssertEqual(server.record.count("forward"), 1)
        await tunnel.close(); try await server.close()
    }
    func testWrongLoginAndDeniedForwardingHaveActionableStages() async throws {
        for mode in [DesktopSSHServer.Mode.echo, .denied] {
            let server = DesktopSSHServer(mode); try await server.start()
            do { let tunnel = try await open(server, password: mode == .echo ? "wrong-synthetic" : "synthetic-only"); await tunnel.close(); XCTFail("Must fail closed") }
            catch { XCTAssertEqual(DirectDesktopSSHTunnel.failureStage(error), mode == .echo ? 111 : 114) }
            XCTAssertEqual(server.record.count("tcp"), 1); XCTAssertEqual(server.record.count("forward"), 0)
            try await server.close()
        }
        let viewer = CompanionVNCViewer(); viewer.servicePort = 5900; viewer.sshPort = 2222; viewer.loadViewIfNeeded()
        viewer.showConnectionFailureStage(10)
        let details = try XCTUnwrap(viewer.value(forKey: "loginIssueDetails") as? String)
        XCTAssertTrue(details.contains("Remote Login (SSH)")); XCTAssertTrue(details.contains("Port: 2222"))
        viewer.stop()
    }
    func testEstablishedRetirementForwardsEOFAndWaitsForPeerCleanupBeforeReplacement() async throws {
        let server = DesktopSSHServer(.retiring); try await server.start()
        let tunnel = try await open(server)
        await tunnel.close()
        XCTAssertEqual(server.record.count("forwardedEOF"), 1)
        XCTAssertEqual(server.record.count("peerCleanup"), 1)
        XCTAssertEqual(server.record.count("prematureParentClose"), 0)
        let active = try await server.activeClients(); XCTAssertEqual(active, 0)
        try await server.close()
    }
    func testCoordinatorOwnedParentKeepsAnotherSSHChannelAliveAfterTheDesktopEnds() async throws {
        let server = DesktopSSHServer(.retiring); try await server.start()
        let tunnel = try await open(server, coordinatorOwnsParent: true)
        let connection = try await tunnel.client.createDirectTCPIPChannel(using: .init(
            targetHost: "127.0.0.1", targetPort: server.screenPort,
            originatorAddress: SocketAddress(ipAddress: "127.0.0.1", port: 0))) { @Sendable channel in
                channel.eventLoop.makeSucceededFuture(())
            }
        let consumer = tunnel.takeSocket()
        XCTAssertGreaterThanOrEqual(consumer, 0)
        Darwin.close(consumer) // The native worker has already exited.
        tunnel.retireDesktopStream()
        try await wait("The desktop channel should finish its EOF exchange") { !tunnel.remote.isActive }
        XCTAssertEqual(server.record.count("forwardedEOF"), 1)
        XCTAssertTrue(connection.isActive)
        let active = try await server.activeClients(); XCTAssertEqual(active, 1)
        await tunnel.close()
        XCTAssertFalse(connection.isActive)
        try await server.close()
    }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    private func makePublicKeyQuery(temporary: SecKey? = nil) throws -> (goals: [String: Any], query: [UInt8], reply: [UInt8], der: Data) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let policy = try XCTUnwrap(fixture["sshTransportPolicy"] as? [String: Any])
        let goals = try XCTUnwrap(policy["ownership"] as? [String: Any])
        let query = try XCTUnwrap(goals["keyOnlyRequest"] as? [UInt8])
        let key = try XCTUnwrap(temporary ?? SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                                       kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        func length(_ n: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(n).bigEndian) { Array($0) } }
        let reply = length(der.count + 7) + [1, 0] + length(der.count) + Array(der) + [0]
        return (goals, query, reply, der)
    }

    func testSSHParentLossRetiresDirectControlAfterKeyOnlyChild() async throws {
        // Exercise transport ownership only. The ordinary eligibility check
        // continues to keep loopback out of automatic high performance.
        let (_, query, reply, der) = try makePublicKeyQuery()
        let peer = DesktopControlPeer()
        let address = try await peer.start("127.0.0.1")
        let ssh = DesktopSSHServer(.rfb, screenPort: try XCTUnwrap(address.port))
        ssh.keyProbe = (query, reply)
        try await ssh.start()
        do {
            let initial = try await open(ssh, coordinatorOwnsParent: true, macID: UUID())
            let parent = initial.session
            let response = try await ScreenSharingKeyQuery.read(initial, until: .now + .seconds(3))
            guard case let .key(key, _) = response else { throw DesktopKeyFailure.capability }
            XCTAssertFalse(initial.remote.isActive)
            XCTAssertTrue(parent.isActive)
            XCTAssertEqual(key.der, der)
            XCTAssertEqual(peer.accepted, 0)
            let revoked = expectation(description: "Direct control lost its SSH parent")
            revoked.assertForOverFulfill = true
            let stream = DesktopControlStream(parent: parent, until: .now + .seconds(5),
                                              operationBudget: .seconds(3)) { revoked.fulfill() }
            let actual = try await stream.connect()
            XCTAssertEqual(actual, address)
            let direct = try await peer.connection()
            try await direct.writeAndFlush(ByteBuffer(bytes: reply)).get()
            let prefix = try await stream.read(exactly: 4)
            let length = try DesktopPublicKey.bodyCount(Array(prefix))
            let body = try await stream.read(exactly: length)
            XCTAssertEqual(try DesktopPublicKey(prefix: Array(prefix), body: Array(body)), key)
            let read = Task { try await stream.read(exactly: 1) }
            try await ssh.disconnectClients()
            await fulfillment(of: [revoked], timeout: 2)
            switch await read.result {
            case .success: XCTFail("Stale read completed after parent loss")
            case let .failure(error): XCTAssertEqual(error as? DesktopControlStream.Failure, .closed)
            }
            await stream.close()
            XCTAssertFalse(parent.isActive)
            XCTAssertEqual(peer.accepted, 1)
            XCTAssertEqual(ssh.record.count("keyQuery"), 1)
            XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
            await parent.close()
        } catch {
            await peer.close()
            try? await ssh.close()
            throw error
        }
        await peer.close()
        try await ssh.close()
    }

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    private struct ReturnRules: Decodable {
        let preActivationDecode, freshInlineReceipt, releaseStillPending: String
        let idleSSHClosedBeforeReservation, forwardAlreadyReserved, secondInterruption: String
        let changedPathBeforeIdleRedial, changedPathDuringIdleRedial, changedHostKeyDuringIdleRedial: String
        let inactiveDuringIdleRedial, backgroundDuringIdleRedial, revokedDuringIdleRedial: String
        let silentPiPAudioSession: String
        let freshLoginSaveCount: Int
    }

    private func returnRules() throws -> ReturnRules {
        struct Fixture: Decodable { let protectedReturn: ReturnRules }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-high-performance-v1", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).protectedReturn
    }

    func testSilentPiPOnlyPreparesAudioAfterOptIn() async throws {
        XCTAssertEqual(try returnRules().silentPiPAudioSession, "mixWhilePreparingOrPlaying")
        let key = DesktopPictureInPicture.key
        let original = UserDefaults.standard.object(forKey: key)
        let host = UIView(), canvas = UIView()
        host.addSubview(canvas)
        let player = DesktopPictureInPicture()
        defer {
            player.retire()
            UserDefaults.standard.set(original, forKey: key)
        }
        var activations = 0, denied = 0
        player.testActivation = { activations += 1 }
        player.onFailure = { denied += 1 }
        UserDefaults.standard.set(false, forKey: key)
        player.configure(behind: canvas)
        XCTAssertEqual(denied, 1)
        XCTAssertEqual(activations, 0)
        UserDefaults.standard.set(true, forKey: key)
        player.configure(behind: canvas)
        player.configure(behind: canvas)
        try await wait("Prepare inline playback once") { activations == 1 }
        player.retire()
        player.configure(behind: canvas)
        XCTAssertEqual(host.subviews, [canvas])
    }

    func testIdleRedialAcceptsEarlierPathChangeAndRechecksTrust() async throws {
        let rules = try returnRules()
        XCTAssertEqual(rules.changedPathBeforeIdleRedial, "oneVerifiedDial")
        XCTAssertEqual(rules.changedPathDuringIdleRedial, "reevaluateRoute")
        XCTAssertEqual(rules.changedHostKeyDuringIdleRedial, "reject")
        for scenario in [IdleReturn.normal, .newRoute, .wrongKey] { try await checkIdleRedial(scenario) }
    }

    func testIdleRedialHoldsSSHUntilActiveAndCancelsOnRevocation() async throws {
        let rules = try returnRules()
        XCTAssertEqual(rules.inactiveDuringIdleRedial, "holdVerifiedSSH")
        XCTAssertEqual(rules.backgroundDuringIdleRedial, "explicitRetry")
        XCTAssertEqual(rules.revokedDuringIdleRedial, "cancel")
        for scenario in [IdleReturn.inactive, .background, .revoked, .end] { try await checkIdleRedial(scenario) }
    }

    private enum IdleReturn: String {
        case normal, newRoute, wrongKey, inactive, background, revoked, end
        var interrupts: Bool { [.inactive, .background, .revoked, .end].contains(self) }
        var recovers: Bool { [.normal, .newRoute, .inactive].contains(self) }
    }

    private func checkIdleRedial(_ scenario: IdleReturn) async throws {
        let server = DesktopSSHServer(.rfb)
        if scenario == .inactive { server.initialGreeting = .delayedChallenge }
        try await server.start()
        do { try await checkIdleRedial(server, scenario: scenario) }
        catch { try? await server.close(); throw error }
        try await server.close()
    }

    private func checkIdleRedial(_ server: DesktopSSHServer, scenario: IdleReturn) async throws {
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic return", addresses: ["127.0.0.1"],
                                                   port: server.screenPort, sshPort: server.port)
        let pin = scenario == .wrongKey ? String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: .init()).publicKey)
            : server.hostKey
        try TerminalSecretStore.approveHostKey(pin, id: mac.id)
        defer { try? TerminalSecretStore.remove(mac.id) }
        let state = LaunchState()
        let policy = DesktopProtectedLaunch.Policy.phoneTrial {
            guard state.allowed else { return nil }
            return .init(enabled: true, desktop: .mirror, network: state.network, testedDevice: true,
                  decoderAvailable: true, pathGeneration: state.pathGeneration)
        }
        let peer = try SocketAddress(ipAddress: "192.168.1.20", port: 22)
        guard case let .attempt(route) = HighPerformanceRoute.select(verifiedPeer: peer, screenPort: 5900,
            conditions: try XCTUnwrap(policy.eligibility()), layout: .pendingMirror()) else {
            return XCTFail("Expected an eligible original route")
        }
        let owner = HighPerformanceStartup.Owner(parent: UUID(), mac: mac.id, attempt: UUID(), account: "synthetic")
        let old = DesktopProtectedSession(startup: HighPerformanceStartup(owner: owner, route: route,
                                                                        currentOwner: { owner }))
        let viewer = DesktopOpeningInterruptionViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        defer { viewer.stop(); coordinator.disconnect(); coordinator.stopObserving() }
        viewer.preventsAutomaticConnection = true
        viewer.savedUsername = owner.account
        viewer.savedPassword = "synthetic-only"
        viewer.loadViewIfNeeded()
        let login = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
        _ = login.beginLogin()
        login.authenticated()
        viewer.session = old
        viewer.restoredDesktopSizePreset = 0
        old.stop()
        let status = try XCTUnwrap(viewer.value(forKey: "status") as? UILabel)
        let indicator = try XCTUnwrap(viewer.value(forKey: "statusBackdrop") as? UIView)
        var window: UIWindow?, prior: UIWindow?
        defer { window?.isHidden = true; window?.rootViewController = nil; prior?.makeKeyAndVisible() }
        if scenario == .inactive {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            prior = scene.keyWindow
            window = UIWindow(windowScene: scene)
            window?.rootViewController = viewer
            window?.makeKeyAndVisible()
            try XCTUnwrap(viewer.value(forKey: "login") as? UIView).isHidden = true
            viewer.setValue(false, forKey: "foreground")
            viewer.setValue(true, forKey: "inputInactive")
            viewer.setValue(CompanionVNCRecoveryPhase.backgroundResumable.rawValue, forKey: "recoveryPhase")
        } else {
            viewer.setValue(CompanionVNCRecoveryPhase.replacing.rawValue, forKey: "recoveryPhase")
        }
        coordinator.viewer = viewer
        coordinator.videoPolicy = policy
        if scenario.interrupts {
            // Real loopback SSH, with the same viewer event that Control Center
            // sends before the authentication challenge can complete.
            viewer.verificationHook = { [weak viewer] in viewer?.becameInactive() }
        }
        viewer.openingHook = { state.ready += 1 }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        viewer.connectHandler = { [weak viewer] user, password, remember in
            MainActor.assumeIsolated {
                state.starts += 1
                if scenario == .newRoute {
                    state.network = .untested
                    state.pathGeneration = nil
                }
                coordinator.connect(user: user, password: password, remember: remember)
                let pending = viewer?.session as? CompanionVNCSession
                XCTAssertEqual(pending?.authorizeFallbackLogin?(), true)
                if scenario == .newRoute {
                    let intent = DesktopProtectedLaunch.Request(viewer: viewer, policy: policy)
                    XCTAssertNotNil(intent)
                    XCTAssertNil(intent?.selectingVerifiedReturn())
                    state.network = .validatedLAN
                    state.pathGeneration = UUID()
                    XCTAssertEqual(intent?.selectingVerifiedReturn()?.selection.pathGeneration, state.pathGeneration)
                    XCTAssertEqual(viewer?.validateVideoStartup(), true)
                    state.network = .untested
                    state.pathGeneration = nil
                    XCTAssertNil(intent?.selectingVerifiedReturn())
                    XCTAssertEqual(viewer?.validateVideoStartup(), true)
                }
            }
        }
        // The transport test below independently verifies closure before reservation.
        let recovery = DesktopProtectedRecovery(viewer: viewer, session: old, policy: .init(
            ownsConnection: { true }, eligibility: policy.eligibility, replacement: .staged,
            restartAfterSSHClosure: { [weak viewer] in viewer?.restartPausedDesktop($0, retire: {}) == true }))
        old.pendingReturn = recovery
        if scenario == .inactive {
            // Start the viewer's actual one-second timer before the replacement
            // SSH connection, just as a return to a retired desktop would.
            viewer.foregrounded()
            XCTAssertTrue(indicator.isHidden)
        }
        recovery.begin(after: Task { @MainActor in state.pathGeneration = UUID(); return true }, password: "synthetic-only")
        try await wait("Change during cleanup permits one fresh dial") { state.starts == 1 }
        if scenario.interrupts {
            try await wait("SSH finished while inactive") { state.ready == 1 }
            try await Task.sleep(for: .milliseconds(scenario == .inactive ? 1_350 : 140))
            let clients = try await server.activeClients()
            XCTAssertEqual(clients, 1)
            XCTAssertFalse(viewer.connectionForegroundAvailable)
            XCTAssertEqual(server.record.count("auth"), 1)
            XCTAssertEqual(server.record.count("forward"), 0)
            XCTAssertFalse(viewer.session.desktopFrameReady)
            switch scenario {
            case .inactive:
                XCTAssertTrue(indicator.isHidden)
                state.pathGeneration = UUID()
                viewer.foregrounded()
                XCTAssertFalse(indicator.isHidden, "The original deadline expired while inactive")
                try await wait("Screen Sharing waiting for the challenge") { server.record.challengeHeld }
                XCTAssertFalse(status.isHidden)
                XCTAssertFalse(indicator.isHidden)
                XCTAssertEqual(status.text, "Resuming desktop…")
                XCTAssertFalse(viewer.controlsInputAvailable())
                viewer.view.layoutIfNeeded()
                XCTAssertNotNil(indicator.window)
                XCTAssertFalse(indicator.bounds.isEmpty)
                server.record.deliverChallenge()
            case .background: await viewer.background()
            case .revoked: state.allowed = false
            case .end: coordinator.endSession()
            default: XCTFail("Unexpected interruption")
            }
            if !scenario.recovers {
                for _ in 0..<100 {
                    if try await server.activeClients() == 0 { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                let remaining = try await server.activeClients()
                XCTAssertEqual(remaining, 0, scenario.rawValue)
                viewer.foregrounded()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        if scenario == .wrongKey {
            try await wait("Reject a changed key before authentication") { viewer.identityVerificationGuide != nil }
        } else if scenario.recovers {
            try await wait("Fresh Standard picture over verified loopback SSH") { viewer.session.desktopFrameReady }
            if scenario == .inactive {
                try await wait("Fresh desktop replaces progress") { indicator.isHidden && viewer.controlsInputAvailable() }
            }
            XCTAssertNil(viewer.videoStartupCheck)
        }
        XCTAssertEqual(state.starts, 1)
        XCTAssertEqual(try TerminalSecretStore.hostKey(mac.id), pin)
        XCTAssertEqual(server.record.count("tcp"), 1)
        XCTAssertEqual(server.record.count("auth"), scenario == .wrongKey ? 0 : 1)
        XCTAssertEqual(server.record.count("forward"), scenario.recovers ? 1 : 0)
    }

    func testReturnClassifiesOnlyCurrentIdleLossBeforeForward() async throws {
        let (_, query, reply, _) = try makePublicKeyQuery()
        let server = DesktopSSHServer(.rfb)
        server.keyProbe = (query, reply)
        try await server.start()
        do {
            let mac = UUID()
            let first = try await open(server, coordinatorOwnsParent: true, macID: mac)
            let parent = first.session
            _ = try await ScreenSharingKeyQuery.read(first, until: .now + .seconds(3))
            let owner = HighPerformanceStartup.Owner(parent: parent.id, mac: mac, attempt: UUID(), account: "synthetic")
            try await server.disconnectClients()
            try await wait("Idle loss before return preflight") { parent.lostIdleConnection }
            for current in [false, true] {
                do {
                    try await HighPerformanceStartup.withReplacement(on: parent, owner: owner, isCurrent: { current }) { _ in
                        XCTFail("Closed parent delivered a forward")
                        return false
                    }
                    XCTFail("Unexpected replacement")
                } catch DesktopSSHFailure.closedBeforeForward {
                    XCTAssertTrue(current, "A cancelled attempt cannot redial")
                } catch is CancellationError {
                    XCTAssertFalse(current, "A current attempt must see an idle loss")
                }
            }
            XCTAssertEqual(server.record.count("forward"), 1)
            await parent.close()
            try await server.close()
        } catch { try? await server.close(); throw error }
    }

    func testModeSwitchRecoversOnlyIdleParentLossAndChecksTheNewReference() async throws {
        let decisions = try returnRules()
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let rule = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
            .iosTransportQA.viewerSwitch.protectedModeSwitch
        let (_, query, reply, _) = try makePublicKeyQuery()
        let replacement = try makePublicKeyQuery()
        for scenario in ["active", "closedBeforeForward", "deniedForward", "partialKey", "failedRecovery"] {
            let server = DesktopSSHServer(.rfb)
            server.keyProbe = (query, reply)
            server.returnProbe = (query, scenario == "partialKey" ? Array(replacement.reply.prefix(2)) : replacement.reply)
            if scenario == "deniedForward" { server.replacementGreeting = { _ in .denied } }
            try await server.start()
            do {
                let mac = UUID()
                let first = try await open(server, coordinatorOwnsParent: true, macID: mac)
                let parent = first.session
                _ = try await ScreenSharingKeyQuery.read(first, until: .now + .seconds(3))
                if scenario == "closedBeforeForward" || scenario == "failedRecovery" {
                    try await server.disconnectClients()
                    try await wait("Idle SSH connection closed") { !parent.isActive }
                    XCTAssertEqual(parent.lostIdleConnection ? "oneVerifiedDial" : "explicitRetry",
                                   decisions.idleSSHClosedBeforeReservation)
                }
                do {
                    let next: DirectDesktopSSHTunnel
                    if let child = try await parent.openModeSwitchStream() {
                        next = child
                        XCTAssertTrue(next.session === parent)
                    } else {
                        XCTAssertEqual(rule.freshLogins[scenario], 1)
                        XCTAssertFalse(parent.isActive)
                        if scenario == "failedRecovery" { server.replacementGreeting = { _ in .denied } }
                        next = try await open(server, coordinatorOwnsParent: true, macID: mac)
                        XCTAssertFalse(next.session === parent)
                    }
                    let proof = try await ScreenSharingKeyQuery.read(next, until: .now + .seconds(3))
                    guard case let .key(key, _) = proof else { throw DesktopKeyFailure.capability }
                    XCTAssertEqual(key.der, replacement.der, "The replacement must read its own key")
                    XCTAssertTrue(["active", "closedBeforeForward"].contains(scenario))
                    await next.close()
                } catch {
                    XCTAssertEqual(parent.lostIdleConnection ? "oneVerifiedDial" : "explicitRetry",
                                   decisions.forwardAlreadyReserved, "A failed forward cannot authorize another login")
                    let expectedStage = scenario == "partialKey" ? 122 : 114
                    XCTAssertTrue(["deniedForward", "partialKey", "failedRecovery"].contains(scenario), scenario)
                    XCTAssertEqual(DirectDesktopSSHTunnel.failureStage(error), expectedStage, scenario)
                }
                XCTAssertEqual(server.record.count("auth"), 1 + (try XCTUnwrap(rule.freshLogins[scenario])), scenario)
                XCTAssertEqual(server.record.count("forward"), 2, scenario)
                XCTAssertEqual(server.record.count("unexpectedLogin"), 0)
                await parent.close()
                XCTAssertFalse(parent.lostIdleConnection)
                do {
                    _ = try await parent.openModeSwitchStream()
                    XCTFail("Intentional close cannot authorize a redial")
                } catch DesktopSSHFailure.forwarding {}
                try await server.close()
            } catch { try? await server.close(); throw error }
        }
    }

#endif
    func testSequentialDesktopStreamsKeepAnInflightSFTPReadAndIgnoreOldClose() async throws {
        let (goals, query, reply, der) = try makePublicKeyQuery()
        let server = DesktopSSHServer(.rfb)
        server.keyProbe = (query, reply)
        let release = server.group.next().makePromise(of: Void.self)
        server.heldRead = release
        try await server.start()
        var released = false
        do {
            let mac = UUID()
            let first = try await open(server, coordinatorOwnsParent: true, macID: mac)
            let owner = first.session
            XCTAssertEqual(owner.peer.ipAddress, "127.0.0.1")
            XCTAssertEqual(owner.peer.port, server.port)
            XCTAssertEqual(owner.account, "synthetic")
            XCTAssertEqual(owner.endpoint.address, "127.0.0.1")
            let sftp = try await owner.client.openSFTP()
            let file = try await sftp.openFile(filePath: "/synthetic/download", flags: [.read])
            let transfer = Task { try await file.read(length: 4096) }
            try await wait("SFTP request reached the shared peer") { server.files.reads == 1 }
            do {
                _ = try await owner.openDesktopStream()
                XCTFail("Overlapping desktop admission")
            } catch DesktopSSHFailure.forwarding {}
            XCTAssertEqual(server.record.count("forward"), goals["maximumConcurrentDesktopChannels"] as? Int)
            // Drive the indexed public-key-only exchange over the actual bridge.
            let response = try await ScreenSharingKeyQuery.read(first, until: .now + .seconds(5))
            guard case let .key(reference, supportsStandard) = response else { return XCTFail("Expected key") }
            XCTAssertEqual(reference.der, der)
            XCTAssertTrue(supportsStandard)
            XCTAssertFalse(first.remote.isActive)
            XCTAssertEqual(server.record.count("keyQuery"), 1)
            XCTAssertEqual(server.record.count("unexpectedLogin"), 0)
            XCTAssertEqual(server.record.count("ardExchange"), 0)
            let attempt = HighPerformanceStartup.Owner(parent: owner.id, mac: mac, attempt: UUID(), account: "synthetic")
            var accepted: DirectDesktopSSHTunnel?
            try await HighPerformanceStartup.withReplacement(on: owner, owner: attempt, isCurrent: { true }) { child in
                accepted = child
                return true
            }
            let next = try XCTUnwrap(accepted)
            XCTAssertNotEqual(first.id, next.id)
            XCTAssertTrue(owner === next.session)
            await first.close() // A delayed teardown cannot close the successor.
            XCTAssertTrue(next.remote.isActive)
            let standard = CompanionVNCSession()
            defer { standard.stop() }
            standard.connectSocket(next.takeSocket(), username: "synthetic", password: "synthetic-only")
            try await wait("Standard desktop established") { standard.established }
            XCTAssertEqual(server.record.count("ardExchange"), 1)
            release.succeed(())
            released = true
            let data = try await transfer.value
            XCTAssertEqual(Array(data.readableBytesView), [UInt8](repeating: 42, count: 4096))
            XCTAssertEqual(server.record.count("tcp"), goals["verifiedParents"] as? Int)
            XCTAssertEqual(server.record.count("auth"), goals["verifiedParents"] as? Int)
            XCTAssertEqual(server.record.count("forward"), goals["sequentialDesktopChannels"] as? Int)
            XCTAssertEqual(server.files.childOpens, 1)
            try await file.close()
            try await sftp.close()
            standard.stop()
            try await wait("Standard disconnected") { !standard.running }
            await next.close()
            XCTAssertFalse(owner.isActive)
            try await server.close()
        } catch {
            if !released { release.succeed(()) }
            try? await server.close()
            throw error
        }
    }
    func testIneligiblePeerKeepsOriginalStreamWithoutProbingAndRequiresLiveOwner() async throws {
        let server = DesktopSSHServer(.rfb)
        try await server.start()
        do {
            let mac = UUID()
            let child = try await open(server, coordinatorOwnsParent: true, macID: mac)
            let owner = HighPerformanceStartup.Owner(parent: child.session.id, mac: mac, attempt: UUID(), account: "synthetic")
            let layout = try XCTUnwrap(HighPerformanceStartup.Layout.resolve(preset: 2, viewportPixels: .zero))
            let eligible = HighPerformanceRoute.Eligibility(enabled: true, desktop: .virtual, network: .validatedLAN,
                                                             testedDevice: true, decoderAvailable: true, pathGeneration: UUID())
            do {
                _ = try await HighPerformanceStartup.prepare(child: child, owner: owner, layout: layout,
                    conditions: eligible, deadline: .now + .seconds(5), isCurrent: { false })
                XCTFail("Stale attempt admitted")
            } catch is CancellationError {}
            let launch = try await HighPerformanceStartup.prepare(child: child, owner: owner, layout: layout,
                conditions: eligible, deadline: .now + .seconds(5), isCurrent: { true })
            guard case let .standard(original) = launch else { return XCTFail("Loopback was admitted") }
            XCTAssertTrue(child === original)
            XCTAssertEqual(original.session.screenSharingPort, server.screenPort)
            let standard = CompanionVNCSession()
            defer { standard.stop() }
            standard.connectSocket(original.takeSocket(), username: "synthetic", password: "synthetic-only")
            try await wait("Original Standard socket usable") { standard.established }
            XCTAssertEqual(server.record.count("ardExchange"), 1)
            XCTAssertEqual(server.record.count("forward"), 1)
            XCTAssertEqual(server.record.count("keyQuery"), 0)
            standard.stop()
            try await wait("Standard disconnected") { !standard.running }
            await child.close()
            try await server.close()
        } catch { try? await server.close(); throw error }
    }
    func testKeyQueryRejectsPartialOversizedOrCancelledRepliesAndJoinsChild() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let policy = try XCTUnwrap(fixture["sshTransportPolicy"] as? [String: Any])
        let goals = try XCTUnwrap(policy["ownership"] as? [String: Any])
        let query = try XCTUnwrap(goals["keyOnlyRequest"] as? [UInt8])
        for mode in ["deadline", "oversize", "cancel", "standardOnly"] {
            let server = DesktopSSHServer(.rfb)
            if mode != "standardOnly" {
                server.keyProbe = (query, mode == "oversize" ? [0, 0, 32, 1] : [0, 0, 1])
            }
            try await server.start()
            do {
                let child = try await open(server, coordinatorOwnsParent: true)
                let deadline = ContinuousClock.now + (mode == "deadline" ? .seconds(1) : .seconds(5))
                let read = Task { try await ScreenSharingKeyQuery.read(child, until: deadline) }
                if mode == "cancel" {
                    try await wait("Query waiting on partial reply") { server.record.count("keyQuery") == 1 }
                    read.cancel()
                }
                switch await read.result {
                case .success(.standardOnly) where mode == "standardOnly": break
                case .failure(DesktopKeyFailure.deadline) where mode == "deadline": break
                case .failure(DesktopKeyFailure.framing) where mode == "oversize": break
                case .failure(is CancellationError) where mode == "cancel": break
                default: XCTFail("Incorrect query result for \(mode)")
                }
                XCTAssertFalse(child.remote.isActive)
                XCTAssertTrue(child.session.isActive)
                XCTAssertEqual(server.record.count("keyQuery"), mode == "standardOnly" ? 0 : 1)
                XCTAssertEqual(server.record.count("unexpectedLogin"), 0)
                XCTAssertEqual(server.record.count("ardExchange"), 0)
                await child.close()
                try await server.close()
            } catch { try? await server.close(); throw error }
        }
    }
#endif
    func testUnconfirmedChildRetirementSealsDesktopButDoesNotCancelParent() async throws {
        let server = DesktopSSHServer(.stalledRetirement)
        try await server.start()
        do {
            let first = try await open(server, coordinatorOwnsParent: true)
            async let a = first.closeStream()
            async let b = first.closeStream()
            let results = await [a, b]
            XCTAssertEqual(results, [false, false])
            XCTAssertTrue(first.session.isActive)
            do {
                _ = try await first.session.openDesktopStream()
                XCTFail("Unconfirmed retirement permitted replacement")
            } catch DesktopSSHFailure.forwarding {}
            XCTAssertEqual(server.record.count("forward"), 1)
            await first.close()
            XCTAssertFalse(first.session.isActive)
            try await server.close()
        } catch { try? await server.close(); throw error }
    }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    func testRevokedReplacementRetiresOnlyItsFreshChildWhileFilesKeepsReading() async throws {
        let server = DesktopSSHServer(.rfb)
        let gate = server.group.next().makePromise(of: Void.self)
        let read = server.group.next().makePromise(of: Void.self)
        server.heldReplacement = gate
        server.heldRead = read
        try await server.start()
        var releasedGate = false, releasedRead = false
        do {
            let mac = UUID()
            let first = try await open(server, coordinatorOwnsParent: true, macID: mac)
            let parent = first.session
            let sftp = try await parent.client.openSFTP()
            let file = try await sftp.openFile(filePath: "/synthetic/download", flags: [.read])
            let transfer = Task { try await file.read(length: 4096) }
            try await wait("Files read pending before query") { server.files.reads == 1 }
            let reply = try await ScreenSharingKeyQuery.read(first, until: .now + .seconds(5))
            guard case .standardOnly = reply else { throw DesktopKeyFailure.capability }
            let stale = HighPerformanceStartup.Owner(parent: parent.id, mac: mac, attempt: UUID(), account: "other")
            do {
                try await HighPerformanceStartup.withReplacement(on: parent, owner: stale, isCurrent: { true }) { _ in
                    XCTFail("Account mismatch delivered a channel")
                    return false
                }
                XCTFail("Unexpected opening")
            } catch is CancellationError {}
            XCTAssertEqual(server.record.count("forward"), 1)
            let owner = HighPerformanceStartup.Owner(parent: parent.id, mac: mac, attempt: UUID(), account: "synthetic")
            final class Attempt { var current = true }
            let attempt = Attempt()
            let pending = Task {
                try await HighPerformanceStartup.withReplacement(on: parent, owner: owner, isCurrent: { attempt.current }) { _ in
                    XCTFail("Retired attempt delivered a socket")
                    return false
                }
            }
            try await wait("Replacement deferred") { server.record.count("forward") == 2 }
            attempt.current = false
            gate.succeed(())
            releasedGate = true
            do {
                try await pending.value
                XCTFail("Revoked attempt succeeded")
            } catch is CancellationError {}
            try await wait("Undelivered child closed") { server.record.count("lateClose") == 1 }
            XCTAssertTrue(parent.isActive)
            XCTAssertEqual(server.record.count("ardExchange"), 0)
            XCTAssertEqual(server.record.count("forward"), 2)
            XCTAssertEqual(server.record.count("auth"), 1)
            read.succeed(())
            releasedRead = true
            let data = try await transfer.value
            XCTAssertEqual(Array(data.readableBytesView), [UInt8](repeating: 42, count: 4096))
            try await file.close()
            try await sftp.close()
            await parent.close()
            try await server.close()
        } catch {
            if !releasedGate { gate.succeed(()) }
            if !releasedRead { read.succeed(()) }
            try? await server.close()
            throw error
        }
    }
#endif
    func testCancellingReplacementOpenClosesOnlyTheLateChild() async throws {
        let server = DesktopSSHServer(.echo)
        let gate = server.group.next().makePromise(of: Void.self)
        server.heldReplacement = gate
        try await server.start()
        var released = false
        do {
            let first = try await open(server, coordinatorOwnsParent: true)
            let retired = await first.closeStream()
            XCTAssertTrue(retired)
            let pending = Task { try await first.session.openDesktopStream() }
            try await wait("Server deferred the second channel") { server.record.count("forward") == 2 }
            let start = ProcessInfo.processInfo.systemUptime
            pending.cancel()
            do {
                _ = try await pending.value
                XCTFail("Cancelled opener published a stream")
            } catch is CancellationError {}
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
            gate.succeed(())
            released = true
            try await wait("A late channel is retired") { server.record.count("lateClose") == 1 }
            XCTAssertTrue(first.session.isActive)
            XCTAssertEqual(server.record.count("auth"), 1)
            await first.session.close()
            try await server.close()
        } catch {
            if !released { gate.succeed(()) }
            try? await server.close()
            throw error
        }
    }
    func testUnresponsiveRetirementIsBoundedAndClosesEveryOwnedChannel() async throws {
        let server = DesktopSSHServer(.stalledRetirement); try await server.start()
        let tunnel = try await open(server), started = ProcessInfo.processInfo.systemUptime
        await tunnel.close()
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertEqual(server.record.count("forwardedEOF"), 1)
        XCTAssertLessThan(elapsed, 4)
        XCTAssertFalse(tunnel.bridge.isActive); XCTAssertFalse(tunnel.remote.isActive)
        try await server.close()
    }
    func testCancellationDuringHandshakeClosesParent() async throws {
        let server = DesktopSSHServer(.silent); try await server.start()
        let opening = Task { try await open(server) }
        try await wait("SSH connected before cancellation") { server.record.count("tcp") == 1 }
        opening.cancel()
        do { let tunnel = try await opening.value; await tunnel.close(); XCTFail("Cancelled handshake connected") } catch {}
        let active = try await server.activeClients(); XCTAssertEqual(active, 0)
        try await server.close()
    }
    func testOversizedRelayClosesBothEndpointsAndParentDisconnectClosesConsumer() async throws {
        let server = DesktopSSHServer(.echo); try await server.start()
        let tunnel = try await open(server), fd = tunnel.takeSocket()
        try await tunnel.bridge.eventLoop.submit {
            var buffer = ByteBufferAllocator().buffer(capacity: DesktopSSHRelay.limit + 1)
            buffer.writeRepeatingByte(0, count: DesktopSSHRelay.limit + 1)
            tunnel.bridge.pipeline.fireChannelRead(NIOAny(buffer))
        }.get()
        try? await tunnel.bridge.closeFuture.get(); try? await tunnel.remote.closeFuture.get()
        XCTAssertFalse(tunnel.bridge.isActive); XCTAssertFalse(tunnel.remote.isActive)
        var byte: UInt8 = 0; XCTAssertEqual(Darwin.read(fd, &byte, 1), 0); Darwin.close(fd)
        await tunnel.close(); try await server.close()
        let next = DesktopSSHServer(.echo); try await next.start()
        let other = try await open(next), socket = other.takeSocket()
        try await next.disconnectClients(); try? await other.bridge.closeFuture.get()
        XCTAssertFalse(other.bridge.isActive); XCTAssertFalse(other.remote.isActive)
        XCTAssertEqual(Darwin.read(socket, &byte, 1), 0); Darwin.close(socket)
        await other.close(); try await next.close()
    }
    func testDesktopQuickConnectMacSaveFailureWarnsWithoutRetainingLogin() async throws {
        for (saveMacRequested, remember) in [(true, false), (true, true), (false, false)] {
            let server = DesktopSSHServer(.rfb); try await server.start()
            let mac = try DirectMacRecordV1.normalized(name: "Synthetic Desktop Save", addresses: ["127.0.0.1"], sshPort: server.port)
            try TerminalSecretStore.approveHostKey(server.hostKey, id: mac.id)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
            let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
            viewer.macName = mac.name; viewer.preferenceID = mac.id.uuidString
            viewer.preventsLoginRetention = !saveMacRequested
            viewer.sshPort = mac.sshPort; viewer.servicePort = mac.port; coordinator.viewer = viewer
            coordinator.saveMacRequested = saveMacRequested
            var commits = 0
            coordinator.connectionEstablished = { commits += 1; return false }
            viewer.connectHandler = { user, password, retain in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: retain) } }
            viewer.connectedHandler = { MainActor.assumeIsolated { coordinator.saveSuccessfulLogin() } }
            viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
            window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
            defer {
                coordinator.disconnect(); viewer.stop(); coordinator.stopObserving()
                window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible()
                try? TerminalSecretStore.remove(mac.id)
            }
            do {
                viewer.reloadAccessUsername("synthetic", password: "synthetic-only")
                let toggle = try XCTUnwrap(viewer.value(forKey: "remember") as? UISwitch)
                toggle.isOn = remember; toggle.sendActions(for: .valueChanged)
                _ = viewer.perform(NSSelectorFromString("start"))
                try await wait("save decision follows a complete native desktop") { commits > 0 && viewer.session.desktopFrameReady }
                XCTAssertNil(DesktopCredentialStoreV1.read(mac.id), "A failed or intentionally omitted Mac save must not retain the login")
                XCTAssertEqual(viewer.value(forKey: "recoveryController") != nil, saveMacRequested,
                    "Requested saves must report failure even with Save Login off; intentional temporary sessions stay quiet")
                XCTAssertTrue(viewer.session.connected)
                if saveMacRequested {
                    let warning = try XCTUnwrap(viewer.value(forKey: "recoveryController") as? UIViewController)
                    viewer.session.stateHandler?("Connected", viewer.session.diagnosticCounters)
                    XCTAssertEqual(commits, 1, "Routine reports must not repeat a failed save")
                    XCTAssertTrue((viewer.value(forKey: "recoveryController") as? UIViewController) === warning,
                        "Routine Connected reports must keep the existing warning until Continue")
                    _ = viewer.perform(NSSelectorFromString("clearRecovery"))
                    coordinator.saveSuccessfulLogin()
                    XCTAssertNil(viewer.value(forKey: "recoveryController"), "Continue must remain dismissed for this authenticated attempt")
                }
                viewer.session.key(0x61, down: true); viewer.session.key(0x61, down: false)
                try await wait("save failure leaves remote input usable") { server.record.count("keyDown") > 0 }
                if saveMacRequested && !remember {
                    let authentications = server.record.count("auth")
                    coordinator.disconnect()
                    try await wait("the first authenticated native owner retires") { !viewer.session.running }
                    viewer.reloadAccessUsername("synthetic", password: "synthetic-only")
                    toggle.isOn = false; toggle.sendActions(for: .valueChanged)
                    _ = viewer.perform(NSSelectorFromString("start"))
                    try await wait("a new authenticated attempt can report its own save failure") {
                        server.record.count("auth") == authentications + 1 && viewer.session.desktopFrameReady
                            && viewer.value(forKey: "recoveryController") != nil
                    }
                    XCTAssertNil(DesktopCredentialStoreV1.read(mac.id))
                }
                coordinator.disconnect(); viewer.stop(); try await server.close()
            } catch { coordinator.disconnect(); viewer.stop(); try? await server.close(); throw error }
        }
    }
    func testFirstUseTrustAppearsInsideTheExistingConnectionSheetBeforeLogin() async throws {
        try await checkFirstUseTrustInConnectionSheet(action: "approve")
    }
    func testDecliningFirstUseTrustCanRetryInTheSameConnectionSheet() async throws {
        try await checkFirstUseTrustInConnectionSheet(action: "reject-retry")
    }
    func testCancellingFirstUseTrustCannotApproveOrAuthenticateLater() async throws {
        try await checkFirstUseTrustInConnectionSheet(action: "cancel")
    }
    private func checkFirstUseTrustInConnectionSheet(action: String) async throws {
        let server = DesktopSSHServer(.rfb); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Quick Connect", addresses: ["127.0.0.1"], sshPort: server.port)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(), panel = DirectConnectionPanelHost()
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.connectionPanelHost = panel; viewer.macName = mac.name; viewer.sshPort = mac.sshPort
        coordinator.viewer = viewer
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        let navigation = CompanionVNCTextNavigation(rootViewController: viewer)
        window.rootViewController = root; window.makeKeyAndVisible(); root.loadViewIfNeeded()
        root.addChild(navigation); navigation.view.frame = root.view.bounds
        root.view.addSubview(navigation.view); navigation.didMove(toParent: root)
        panel.attach(root)
        defer {
            coordinator.disconnect(); coordinator.stopObserving(); viewer.stop(); panel.close()
            window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible()
        }
        do {
            try await wait("initial login sheet is mounted") { root.presentedViewController != nil }
            let sheet = try XCTUnwrap(root.presentedViewController)
            let expectedTrust = UIHostingController(rootView: TerminalServerTrustView(macName: mac.name, fingerprint: "synthetic-only", answer: { _ in }).directAppearance())
            let trustIsVisible = {
                sheet.children.contains { ObjectIdentifier(type(of: $0)) == ObjectIdentifier(type(of: expectedTrust)) && $0.viewIfLoaded?.window != nil }
            }
            viewer.reloadAccessUsername("synthetic", password: "synthetic-only")
            viewer.perform(NSSelectorFromString("start"))
            try await wait("fingerprint or a premature rejection") {
                trustIsVisible() ||
                (viewer.value(forKey: "loginIssueDetails") as? String)?.contains("Stage:") == true
            }
            XCTAssertTrue(trustIsVisible(), "The existing login sheet must not be mistaken for an unrelated modal and reject first-use trust")
            XCTAssertTrue(root.presentedViewController === sheet, "Trust reuses the connection sheet")
            XCTAssertTrue(sheet.isModalInPresentation)
            XCTAssertEqual(server.record.count("auth"), 0, "No login precedes explicit server trust")
            XCTAssertNil(try TerminalSecretStore.hostKey(mac.id))
            guard trustIsVisible() else { throw POSIXError(.ECONNREFUSED) }
            window.layoutIfNeeded()
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) })
            attachment.name = "quick-connect-first-use-trust"; attachment.lifetime = .keepAlways; add(attachment)
            if action == "cancel" {
                coordinator.disconnect(); coordinator.answerTrust(true)
                XCTAssertFalse(trustIsVisible()); XCTAssertNil(try TerminalSecretStore.hostKey(mac.id))
                XCTAssertEqual(server.record.count("auth"), 0)
            } else {
                if action == "reject-retry" {
                    coordinator.answerTrust(false)
                    try await wait("declining trust returns to sign-in") {
                        (viewer.value(forKey: "loginIssueDetails") as? String)?.contains("Stage: 113") == true
                    }
                    XCTAssertFalse(trustIsVisible()); XCTAssertFalse(sheet.isModalInPresentation)
                    XCTAssertNil(try TerminalSecretStore.hostKey(mac.id)); XCTAssertEqual(server.record.count("auth"), 0)
                    viewer.reloadAccessUsername("synthetic", password: "synthetic-only")
                    viewer.perform(NSSelectorFromString("start"))
                    try await wait("retry offers explicit verification again") { trustIsVisible() }
                    XCTAssertEqual(server.record.count("auth"), 0)
                    XCTAssertTrue(root.presentedViewController === sheet)
                }
                coordinator.answerTrust(true)
                try await wait("approval starts the native desktop connection") { viewer.session.connected }
                XCTAssertEqual(server.record.count("auth"), 1)
                XCTAssertEqual(try TerminalSecretStore.hostKey(mac.id), server.hostKey)
            }
            coordinator.disconnect(); try await server.close()
            _ = await DirectMacConnections.shared.disconnect(mac.id)
            try TerminalSecretStore.remove(mac.id)
        } catch {
            coordinator.disconnect(); try? await server.close()
            _ = await DirectMacConnections.shared.disconnect(mac.id)
            try? TerminalSecretStore.remove(mac.id)
            throw error
        }
    }
    func testFirstUseTrustApprovalCancellationAndChangedKeyInNormalCoordinator() async throws {
        for scenario in ["approve", "reject", "cancel", "lost", "changed"] {
            let server = DesktopSSHServer(.rfb); try await server.start()
            let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
            let terminalLogin = TerminalSecretStore.Login(username: "separate-terminal", password: "separate-synthetic")
            // Explicit SSH override under the shared Login & Access profile.
            try DirectMacAccessStore.setMacLogin(.init(username: "desktop-saved", password: "desktop-synthetic"), id: mac.id)
            try TerminalSecretStore.save(terminalLogin, id: mac.id)
            XCTAssertEqual(try DirectMacAccessStore.load(mac.id).sshMethod, .password)
            if scenario == "changed" {
                let other = NIOSSHPrivateKey(ed25519Key: .init())
                try TerminalSecretStore.write(Data(String(openSSHPublicKey: other.publicKey).utf8), id: mac.id, kind: "host-key")
            }
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
            let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
            viewer.macName = mac.name; viewer.sshPort = mac.sshPort; coordinator.viewer = viewer
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
            var samples = [DesktopLaunchMetrics.Sample]()
            coordinator.observeLaunch = { samples.append($0) }
            viewer.connectedHandler = { [weak coordinator] in
                MainActor.assumeIsolated { coordinator?.saveSuccessfulLogin() }
            }
#endif
            viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
            viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
            window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
            (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
            (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
            _ = viewer.perform(NSSelectorFromString("start"))
            do {
                if scenario == "changed" {
                    try await wait("changed identity recovery is shown") { (viewer.value(forKey: "loginIssueDetails") as? String)?.contains("Stage: 112") == true }
                } else {
                    try await wait("first-use fingerprint is visible before login") { viewer.presentedViewController != nil }
                    XCTAssertEqual(server.record.count("auth"), 0)
                    XCTAssertNil(try TerminalSecretStore.hostKey(mac.id))
                    if scenario == "cancel" || scenario == "reject" || scenario == "lost" {
                        if scenario == "lost" { try await server.disconnectClients() }
                        else if scenario == "cancel" { coordinator.disconnect() }
                        else { coordinator.answerTrust(false) }
                        try await wait("cancel dismisses pending verification") { viewer.presentedViewController == nil }
                        coordinator.answerTrust(true) // A late answer cannot save a cancelled pin.
                        XCTAssertNil(try TerminalSecretStore.hostKey(mac.id))
                    } else {
                        XCTAssertNotNil(viewer.presentedViewController)
                        try await Task.sleep(for: .milliseconds(500)); window.layoutIfNeeded()
                        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                        let attachment = XCTAttachment(image: image); attachment.name = "SSH-first-use-verification"; attachment.lifetime = .keepAlways; add(attachment)
                        coordinator.answerTrust(true)
                        try await wait("explicit approval permits the normal native owner") { viewer.session.connected }
                        XCTAssertEqual(try TerminalSecretStore.hostKey(mac.id), server.hostKey)
                    }
                }
                XCTAssertEqual(server.record.count("auth"), scenario == "approve" ? 1 : 0)
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
                if scenario == "approve" || scenario == "changed" || scenario == "reject" {
                    try await wait("One first-use launch result") { !samples.isEmpty }
                    XCTAssertEqual(samples.count, 1)
                    let sample = try XCTUnwrap(samples.first)
                    XCTAssertEqual(sample.outcome, scenario == "approve" ? .standard : .trust)
                    XCTAssertNil(sample.offsetsMS[.selection])
                    if scenario == "approve" {
                        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
                        let rule = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
                        try verifyStages(sample, rule.iosTransportQA.launchMeasurement.firstTrust)
                        XCTAssertGreaterThan(try XCTUnwrap(sample.trustMS), 0)
                    } else {
                        XCTAssertNil(sample.offsetsMS[.forwarded])
                        XCTAssertEqual(sample.trustMS == nil, scenario == "changed")
                    }
                }
#endif
                XCTAssertEqual(try TerminalSecretStore.login(mac.id)?.username, terminalLogin.username)
                XCTAssertEqual(try TerminalSecretStore.login(mac.id)?.password, terminalLogin.password)
                coordinator.disconnect(); try await server.close()
            } catch { coordinator.disconnect(); try? await server.close(); window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id); throw error }
            window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id)
        }
    }
    func testRealConnectionSetupNegotiatesAndRendersHostCursorPositionOverSSH() async throws {
        let bundle = Bundle(for: Self.self)
        let indexURL = try XCTUnwrap(bundle.url(forResource: "manifest", withExtension: "json"))
        let index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        let entries = try XCTUnwrap(index["fixtures"] as? [[String: Any]])
        let entry = try XCTUnwrap(entries.first { $0["path"] as? String == "vnc-desktop-tunnel-v0.1.json" })
        XCTAssertEqual(entry["expect"] as? String, "valid")
        let fixtureURL = bundle.resourceURL!.appendingPathComponent(try XCTUnwrap(entry["path"] as? String))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
        let shapes = try XCTUnwrap(fixture["appleCursorCases"] as? [[String: Any]])
        let shape = try XCTUnwrap(shapes.first)
        let size = try XCTUnwrap(shape["size"] as? [UInt16]), hotspot = try XCTUnwrap(shape["hotspot"] as? [UInt16])
        let payload = try XCTUnwrap(shape["payload"] as? [UInt8])
        let positionPolicy = try XCTUnwrap(fixture["appleCursorPosition"] as? [String: Any])
        let positions = try XCTUnwrap(positionPolicy["cases"] as? [[String: Any]])
        let position = try XCTUnwrap(positions.first { $0["known"] as? Bool == true })
        let rect = try XCTUnwrap(position["rect"] as? [UInt16])
        func packet(_ rect: [UInt16], encoding: UInt32, payload: [UInt8] = []) -> [UInt8] {
            [0, 0, 0, 1] + rect.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] } +
                [24, 16, 8, 0].map { UInt8((encoding >> $0) & 255) } + payload
        }
        let packets = [packet([hotspot[0], hotspot[1], size[0], size[1]], encoding: 1104, payload: payload),
                       packet(rect, encoding: 1100)]
        let server = DesktopSSHServer(.rfb, cursorPackets: packets); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic cursor Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.macName = mac.name; viewer.sshPort = mac.sshPort; coordinator.viewer = viewer
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
        defer {
            coordinator.disconnect(); window.isHidden = true; window.rootViewController = nil
            prior?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id)
        }
        do {
            (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
            (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
            _ = viewer.perform(NSSelectorFromString("start"))
            try await wait("normal owner presents the desktop and host cursor") {
                viewer.session.connected && viewer.value(forKey: "lastFramebuffer") != nil &&
                    viewer.value(forKey: "remoteCursorImage") != nil &&
                    viewer.session.diagnosticCounters["cursorPositionUpdates"] as? Int == 1
            }
            XCTAssertEqual(server.record.count("tcp"), 1); XCTAssertEqual(server.record.count("forward"), 1)
            XCTAssertEqual(server.record.count("ardExchange"), 1)
            for encoding in try XCTUnwrap(fixture["cursorNegotiationEncodings"] as? [Int]) + [1104] {
                XCTAssertGreaterThan(server.record.count("encoding.\(encoding)"), 0, "Missing actual handshake encoding \(encoding)")
            }
            XCTAssertEqual(server.record.count("cursorPacketsSent"), 1)
            XCTAssertEqual(viewer.value(forKey: "cursorPositionKnown") as? Bool, true)
            XCTAssertEqual((viewer.value(forKey: "cursorPosition") as? NSValue)?.cgPointValue,
                           CGPoint(x: Int(rect[0]), y: Int(rect[1])))
            window.layoutIfNeeded()
            try await wait("host cursor presentation catches up with protocol diagnostics") {
                (viewer.value(forKey: "cursorIndicator") as? UIView)?.isHidden == false &&
                    (viewer.value(forKey: "fallbackCursor") as? CAShapeLayer)?.isHidden == true
            }
            XCTAssertEqual((viewer.value(forKey: "cursorIndicator") as? UIView)?.isHidden, false)
            XCTAssertEqual((viewer.value(forKey: "fallbackCursor") as? CAShapeLayer)?.isHidden, true)
            coordinator.disconnect()
            try await wait("cursor connection closes") { !viewer.session.running }
            try await server.close()
        } catch { coordinator.disconnect(); try? await server.close(); throw error }
    }
    func testNormalDesktopAndTrackpadViewsRenderAndReleaseInputOverSSH() async throws {
        for inputOnly in [false, true] {
            let server = DesktopSSHServer(.rfb); try await server.start()
            let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
            try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
            let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
            viewer.macName = mac.name; viewer.inputOnly = inputOnly; viewer.sshPort = mac.sshPort; viewer.servicePort = mac.port
            coordinator.viewer = viewer
            viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
            viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
            window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
            (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
            (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
            _ = viewer.perform(NSSelectorFromString("start"))
            do {
                try await wait("native desktop becomes ready through SSH") { viewer.session.connected }
                if inputOnly {
                    try await wait("input-only controls become ready without pixels") {
                        (viewer.value(forKey: "loginScroll") as? UIScrollView)?.isHidden == true &&
                        (viewer.value(forKey: "starting") as? Bool) == false
                    }
                    XCTAssertNil(viewer.value(forKey: "lastFramebuffer"))
                    XCTAssertEqual((viewer.session.diagnosticCounters["presentedFrames"] as? NSNumber)?.intValue, 0)
                    // An input-only connection must not request an initial image.
                    XCTAssertEqual(server.record.count("update"), 0, "Geometry-only initialization requests no image")
                    XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 0)
                    XCTAssertEqual(viewer.session.diagnosticCounters["baselineExpectedPixels"] as? Int, 0)
                    let crop = try XCTUnwrap(viewer.value(forKey: "activeCrop") as? NSValue).cgRectValue
                    XCTAssertEqual(crop, CGRect(x: 0, y: 0, width: 256, height: 128), "Pointer bounds come from ServerInit")
                } else { try await wait("normal view presents framebuffer") { viewer.value(forKey: "lastFramebuffer") != nil } }
                XCTAssertEqual(server.record.count("auth"), 1); XCTAssertEqual(server.record.count("forward"), 1)
                XCTAssertEqual(server.record.count("ardExchange"), 1)
                if !inputOnly { try await wait("normal desktop arms automatic delivery") { server.record.count("automaticUpdatesStart") > 0 } }
                viewer.session.key(0xffe3, down: true)
                _ = viewer.session.tryClickX(20, y: 20, mask: 1)
                try await wait("ordered native input reaches encrypted channel") { server.record.count("keyDown") > 0 && server.record.count("pointerDown") > 0 }
                viewer.session.pause { server.record.add("paused") }
                try await wait("balanced native input pause completes") { server.record.count("paused") == 1 }
                try await wait("held modifiers release through same SSH channel") { server.record.count("keyUp") > 0 }
                viewer.session.resume()
                try await wait("same owner resumes") { viewer.session.connected }
                XCTAssertEqual(server.record.count("tcp"), 1)
                if inputOnly {
                    XCTAssertEqual(server.record.count("update"), 0, "Resume remains geometry-only")
                    XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 0)
                    viewer.inputOnly = false
                    try await wait("deferred video allocates and presents on the same owner") { viewer.session.desktopFrameReady }
                    XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 1)
                    XCTAssertEqual(server.record.count("tcp"), 1)
                    XCTAssertEqual(server.record.count("auth"), 1)
                }
                try await wait("connected UI dismisses sign-in progress") {
                    (viewer.value(forKey: "loginScroll") as? UIScrollView)?.isHidden == true &&
                    (viewer.value(forKey: "starting") as? Bool) == false
                }
                try await Task.sleep(for: .milliseconds(500)); window.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                let attachment = XCTAttachment(image: image); attachment.name = inputOnly ? "SSH-synthetic-trackpad" : "SSH-synthetic-desktop"; attachment.lifetime = .keepAlways; add(attachment)
                coordinator.disconnect()
                try await wait("native owner closes") { !viewer.session.running }
                for _ in 0..<100 { if try await server.activeClients() == 0 { break }; try await Task.sleep(for: .milliseconds(25)) }
                let remaining = try await server.activeClients(); XCTAssertEqual(remaining, 0)
                try await server.close()
            } catch { coordinator.disconnect(); try? await server.close(); window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id); throw error }
            window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id)
        }
    }
    func testVirtualStartupSolicitsOnePixelAndSendsResizeWithoutPhysicalDesktop() async throws {
        try await assertVirtualStartupWithoutPhysicalDesktop()
    }
    func testVirtualStartupAfterFramebufferSizeAnnouncementStillRequestsOnlyOnePixel() async throws {
        for announcement: DesktopStartupSizeAnnouncement in [.newFBSize, .extendedDesktopSize(screenID: 5)] {
            try await assertVirtualStartupWithoutPhysicalDesktop(startupSize: announcement)
        }
    }
    func testSavedFallbackWaitsForLateLayoutAndOpensOneVirtualDesktop() async throws {
        let picture = DesktopStandardPicture(initiallyVirtual: false, deferSourceLayout: true)
        let server = DesktopSSHServer(.rfb)
        server.picture = picture
        try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Virtual Mac", addresses: ["127.0.0.2", "127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        defer { try? TerminalSecretStore.remove(mac.id) }
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.restoredDesktopSizePreset = 1
        coordinator.viewer = viewer
        viewer.connectHandler = { user, password, remember in
            MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) }
        }
        viewer.loadViewIfNeeded()
        (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
        (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
        _ = viewer.perform(NSSelectorFromString("start"))
        do {
            try await wait("source probe reached the fallback") { picture.attached }
            XCTAssertEqual(viewer.connectionPeerIP, "127.0.0.1")
            // Cross eight seconds with distinct rows but no usable layout.
            for row in 0..<10 {
                try await picture.sourceRow(row, width: 256)
                try await Task.sleep(for: .milliseconds(850))
            }
            XCTAssertTrue(viewer.session.displayHandoffInputBlocked)
            XCTAssertNil(picture.request)
            XCTAssertNil(viewer.value(forKey: "lastFramebuffer"))
            try await picture.announceSource(width: 256, height: 128)
            try await wait("confirmed physical layout permits one resize") { picture.request != nil }
            try await picture.configure(width: 2048, height: 1280)
            try await picture.region(width: 2048, height: 1280, last: false)
            try await picture.region(width: 2048, height: 1280, last: true)
            try await wait("complete virtual image presented on fallback") {
                viewer.session.connected && !viewer.session.displayHandoffInputBlocked && viewer.value(forKey: "lastFramebuffer") != nil
            }
            XCTAssertEqual(server.record.count("auth"), 1)
            XCTAssertEqual(server.record.count("forward"), 1)
            XCTAssertEqual(server.record.count("virtualResize"), 1)
            XCTAssertEqual(server.record.count("pointerDown"), 0)
        } catch { coordinator.disconnect(); try? await server.close(); throw error }
        coordinator.disconnect(); try await server.close()
    }
    func testVirtualStartupDoesNotSendPointerBeforeFirstImage() async throws {
        for announcement: DesktopStartupSizeAnnouncement? in [nil, .newFBSize, .extendedDesktopSize(screenID: 5)] {
            try await assertVirtualStartupWithoutPhysicalDesktop(startupSize: announcement) { record in
                XCTAssertEqual(record.count("pointerDown"), 0)
                XCTAssertEqual(record.count("pointerUp"), 0)
            }
        }
    }
    func testVirtualStartupReprobesIdlePeerAfterUnchangedExtendedDesktopSize() async throws {
        try await assertVirtualStartupWithoutPhysicalDesktop(startupSize: .extendedDesktopSize(screenID: 5), serverInitSize: (256, 128))
    }
    func testVirtualStartupReprobesUnchangedExtendedDesktopSizeWithScreenIDZero() async throws {
        // The announcement always reports 256 × 128. Exercise an unchanged
        // framebuffer first, then a geometry correction with the same screen ID.
        for size: (UInt16, UInt16) in [(256, 128), (128, 128)] {
            try await assertVirtualStartupWithoutPhysicalDesktop(startupSize: .extendedDesktopSize(screenID: 0), serverInitSize: size)
        }
    }
    func testRepeatedSameSizeNewFBSizePreservesVirtualStartupFallback() async throws {
        try await assertVirtualStartupWithoutPhysicalDesktop(startupSize: .repeatedNewFBSize, serverInitSize: (256, 128), expectedFullRequests: 1) { record in
            XCTAssertEqual(record.count("fullLayoutProbe"), 1)
            let duplicates = record.count("duplicateSizeNotices")
            XCTAssertGreaterThan(duplicates, 0, "The peer must repeat the announcement before the full fallback")
            XCTAssertLessThan(duplicates, 20, "The fallback must run while the peer is still announcing the same size")
        }
    }
    private func assertVirtualStartupWithoutPhysicalDesktop(startupSize: DesktopStartupSizeAnnouncement? = nil,
                                                           serverInitSize: (UInt16, UInt16)? = nil,
                                                           expectedFullRequests: Int = 0,
                                                           verify: (DesktopSSHRecord) -> Void = { _ in }) async throws {
        let initialSize: (UInt16, UInt16) = serverInitSize ?? (startupSize == nil ? (256, 128) : (128, 128))
        let server = DesktopSSHServer(.rfb, serverInitSize: initialSize, startupSize: startupSize)
        try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Virtual Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        defer { try? TerminalSecretStore.remove(mac.id) }
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.restoredDesktopSizePreset = 1; coordinator.viewer = viewer
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
        viewer.loadViewIfNeeded()
        (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
        (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
        _ = viewer.perform(NSSelectorFromString("start"))
        do {
            try await wait("virtual resize reaches the authenticated SSH peer") { server.record.count("virtualResize") == 1 }
            XCTAssertEqual(server.record.count("initialLayoutProbe"), 1)
            if startupSize != nil { XCTAssertEqual(server.record.count("layoutReprobe"), 1) }
            XCTAssertEqual(server.record.count("physicalFrameRequest"), expectedFullRequests)
            XCTAssertEqual(server.record.count("automaticUpdatesStart"), 0)
            XCTAssertEqual(viewer.session.diagnosticCounters["framebufferWidth"] as? Int, 256)
            XCTAssertEqual(viewer.session.diagnosticCounters["presentedFrames"] as? Int, 0)
            XCTAssertTrue(viewer.session.displayHandoffInputBlocked)
            verify(server.record)
        } catch { coordinator.disconnect(); try? await server.close(); throw error }
        coordinator.disconnect(); try await server.close()
    }
    func testLargeDesktopTrackpadAuthenticatesAndControlsWithoutVideoAllocation() async throws {
        let server = DesktopSSHServer(.rfb, serverInitSize: (8192, 8192)); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Large Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        defer { try? TerminalSecretStore.remove(mac.id) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.inputOnly = true; viewer.sshPort = mac.sshPort; viewer.servicePort = mac.port; coordinator.viewer = viewer
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: remember) } }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
        defer { window.isHidden = true; window.rootViewController = nil; prior?.makeKeyAndVisible() }
        (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
        (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
        _ = viewer.perform(NSSelectorFromString("start"))
        do {
            try await wait("large desktop input-only UI ready") { viewer.session.connected && (viewer.value(forKey: "loginScroll") as? UIScrollView)?.isHidden == true }
            XCTAssertEqual((viewer.value(forKey: "activeCrop") as? NSValue)?.cgRectValue, CGRect(x: 0, y: 0, width: 8192, height: 8192))
            XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 0)
            XCTAssertEqual(viewer.session.diagnosticCounters["baselineExpectedPixels"] as? Int, 0)
            XCTAssertNil(viewer.value(forKey: "lastFramebuffer")); XCTAssertFalse(viewer.session.desktopFramebufferAvailable)
            viewer.session.key(97, down: true); viewer.session.key(97, down: false)
            XCTAssertTrue(viewer.session.tryClickX(8191, y: 8191, mask: 1))
            try await wait("large desktop key and pointer reach SSH peer") { server.record.count("keyDown") > 0 && server.record.count("pointerDown") > 0 }
            viewer.inputOnly = false
            XCTAssertTrue(viewer.inputOnly); XCTAssertTrue(viewer.session.inputOnly); XCTAssertTrue(viewer.session.connected)
            viewer.session.pause { server.record.add("paused") }
            try await wait("large desktop paused") { server.record.count("paused") == 1 }
            viewer.session.resume(); try await wait("large desktop resumes without an image") { viewer.session.connected }
            XCTAssertEqual(server.record.count("update"), 0); XCTAssertEqual(server.record.count("unexpectedVideoRequest"), 0)
            XCTAssertEqual(server.record.count("auth"), 1); XCTAssertEqual(server.record.count("ardExchange"), 1)
            XCTAssertEqual(server.record.count("tcp"), 1)
            XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 0)
            coordinator.disconnect(); try await wait("large desktop closes") { !viewer.session.running }; try await server.close()
        } catch { coordinator.disconnect(); try? await server.close(); throw error }
    }
    private final class PriorVirtualDesktop: CompanionVNCSession {
        override var diagnosticCounters: [AnyHashable: Any]! { ["layoutVirtual": true] }
    }

    func testVirtualReleaseDeadlineSurvivesRelaunchWithoutExtending() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let mac = UUID(), other = UUID(), date = Date.now, now = ContinuousClock.now
        func load(_ seconds: TimeInterval) -> PendingVirtualReleases {
            PendingVirtualReleases(file: file, interval: 16, date: date.addingTimeInterval(seconds),
                                   now: now + .seconds(seconds))
        }
        var first = load(0)
        first.record(mac, date: date, now: now)
        var second = load(5)
        XCTAssertEqual(second.deadline(for: mac, now: now), now + .seconds(16))
        XCTAssertNil(second.deadline(for: other, now: now))
        second.record(other, date: date.addingTimeInterval(5), now: now + .seconds(5))
        let third = load(16)
        XCTAssertNil(third.deadline(for: mac, now: now))
        XCTAssertEqual(third.deadline(for: other, now: now), now + .seconds(21))
        XCTAssertNil(third.deadline(for: other, now: now + .seconds(21)))
        XCTAssertNil(load(-1).deadline(for: other, now: now))
        try Data("invalid".utf8).write(to: file)
        XCTAssertNil(load(0).deadline(for: mac, now: now))
    }

    func testFreshMirrorHonorsOnlyTheSameMacsPendingVirtualRelease() async throws {
        let server = DesktopSSHServer(.rfb)
        try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Virtual", addresses: ["127.0.0.1"], sshPort: server.port)
        let other = try DirectMacRecordV1.normalized(name: "Separate", addresses: ["127.0.0.1"], sshPort: server.port)
        func openViewer(_ record: DirectMacRecordV1, preset: Int) -> (CompanionVNCViewer, VNCRemoteDesktopView.Coordinator) {
            let viewer = CompanionVNCViewer()
            let coordinator = VNCRemoteDesktopView.Coordinator(mac: record)
            coordinator.viewer = viewer
            viewer.restoredDesktopSizePreset = preset
            viewer.preventsAutomaticConnection = true
            viewer.loadViewIfNeeded()
            viewer.connectHandler = { user, password, _ in
                MainActor.assumeIsolated { coordinator.connect(user: user, password: password, remember: false) }
            }
            return (viewer, coordinator)
        }
        func start(_ viewer: CompanionVNCViewer) {
            (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
            (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
            _ = viewer.perform(NSSelectorFromString("start"))
        }
        let (source, original) = openViewer(mac, preset: 1)
        let prior = PriorVirtualDesktop()
        source.prepareConnection(with: prior)
        original.trackStandardDesktop(prior)
        XCTAssertFalse(prior.desktopFrameReady)
        // Cancel after layout metadata, before the successful-login callback.
        original.disconnect()
        source.stop()
        let (mirror, waiting) = openViewer(mac, preset: 0)
        let (separate, immediate) = openViewer(other, preset: 0)
        defer { try? TerminalSecretStore.remove(other.id) }
        do {
            try TerminalSecretStore.approveHostKey(server.hostKey, id: other.id)
            start(mirror)
            try await wait("The previous virtual desktop is retiring") { mirror.mirrorRetirementDelay > 0 }
            XCTAssertEqual(server.record.count("tcp"), 0)
            start(separate)
            try await wait("An unrelated saved Mac opens immediately") { separate.session.desktopFrameReady }
            XCTAssertEqual(separate.mirrorRetirementDelay, 0)
            XCTAssertEqual(server.record.count("tcp"), 1)
            waiting.disconnect(); mirror.stop()
            immediate.disconnect(); separate.stop()
            try await server.close()
        } catch {
            waiting.disconnect(); mirror.stop()
            immediate.disconnect(); separate.stop()
            try? await server.close()
            throw error
        }
    }

    func testMirrorRestartKeepsTransportClosedForWholeCleanupIntervalBeforeFreshAuthentication() async throws {
        let server = DesktopSSHServer(.rfb); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.loadViewIfNeeded(); coordinator.viewer = viewer; viewer.restoredDesktopSizePreset = 0
        coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
        do {
            try await wait("initial encrypted desktop") { viewer.session.desktopFrameReady }
            let previous = viewer.session
            viewer.setValue(true, forKey: "starting")
            viewer.setValue(CompanionVNCDisplayHandoffPhase.waitingForCleanup.rawValue, forKeyPath: "displayHandoff.phase")
            viewer.setValue(true, forKeyPath: "displayHandoff.fullRestart")
            coordinator.disconnect()
            let started = ContinuousClock.now
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            try await Task.sleep(for: .milliseconds(1200))
            XCTAssertEqual(server.record.count("tcp"),1, "No replacement may keep the old host display alive")
            XCTAssertEqual(server.record.count("auth"),1); XCTAssertTrue(viewer.session.displayHandoffInputBlocked)
            XCTAssertFalse(previous.running)
            let active = try await server.activeClients(); XCTAssertEqual(active,0, "The preceding SSH owner must be fully closed during cleanup")
            let remaining = try XCTUnwrap(viewer.value(forKeyPath: "displayHandoff.cleanupRemaining") as? Int)
            XCTAssertGreaterThan(remaining,13); XCTAssertLessThanOrEqual(remaining,16)
            try await Task.sleep(for: .seconds(15))
            try await wait("one fresh SSH authentication after cleanup") { server.record.count("auth") == 2 }
            XCTAssertGreaterThanOrEqual(started.duration(to: .now), .seconds(16))
            try await wait("fresh native framebuffer after restart") { viewer.session.desktopFrameReady }
            XCTAssertEqual(server.record.count("tcp"),2); XCTAssertEqual(server.record.count("forward"),2)
            XCTAssertEqual(viewer.value(forKeyPath: "displayHandoff.cleanupRemaining") as? Int,0)
            XCTAssertEqual(viewer.mirrorRetirementDelay,0)
            coordinator.disconnect(); viewer.stop(); try await server.close(); try? TerminalSecretStore.remove(mac.id)
        } catch { coordinator.disconnect(); viewer.stop(); try? await server.close(); try? TerminalSecretStore.remove(mac.id); throw error }
    }
    func testMirrorCleanupCannotOpenConnectionAfterExitReplacementOrLossOfForeground() async throws {
        for reason in ["exit", "replacement", "inactive", "background"] {
            let server = DesktopSSHServer(.rfb); try await server.start()
            let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
            let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
            viewer.loadViewIfNeeded(); coordinator.viewer = viewer
            viewer.setValue(true, forKey: "starting")
            viewer.setValue(CompanionVNCDisplayHandoffPhase.waitingForCleanup.rawValue, forKeyPath: "displayHandoff.phase")
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            try await Task.sleep(for: .milliseconds(150))
            switch reason {
            case "exit": viewer.stop()
            case "replacement": coordinator.disconnect(); viewer.prepareConnection()
            case "inactive": viewer.becameInactive()
            default: await viewer.background()
            }
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(server.record.count("tcp"),0, reason); XCTAssertEqual(server.record.count("auth"),0, reason)
            coordinator.disconnect(); viewer.stop(); try await server.close()
        }
    }

    func testMirrorInactivityRetainsTransientRecoveryAndRestartsQuietInterval() async throws {
        let server = DesktopSSHServer(.rfb); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.loadViewIfNeeded(); coordinator.viewer = viewer
        let login = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
        login.edit(username: "synthetic", password: "synthetic-only", remember: false)
        _ = login.beginLogin(); login.authenticated()
        viewer.restoredDesktopSizePreset = 0
        viewer.setValue(true, forKey: "starting")
        viewer.setValue(CompanionVNCDisplayHandoffPhase.waitingForCleanup.rawValue, forKeyPath: "displayHandoff.phase")
        viewer.setValue(true, forKeyPath: "displayHandoff.fullRestart")
        viewer.setValue(0, forKeyPath: "displayHandoff.targetPreset"); viewer.setValue(2, forKeyPath: "displayHandoff.previousPreset")
        var recoveries = 0
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated {
            recoveries += 1; XCTAssertEqual(user,"synthetic"); XCTAssertEqual(password,"synthetic-only"); XCTAssertFalse(remember)
            coordinator.connect(user: user, password: password, remember: remember)
        } }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        coordinator.observeActivity()
        do {
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            let retired = viewer.session
            try await Task.sleep(for: .milliseconds(150))
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(server.record.count("tcp"),0); XCTAssertEqual(server.record.count("auth"),0)
            XCTAssertEqual(login.loginForResume()?["password"],"synthetic-only", "Temporary inactivity is not explicit cancellation")
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(recoveries,1); XCTAssertFalse(viewer.session === retired)
            XCTAssertNil(viewer.value(forKeyPath: "displayHandoff.failedPreset")); XCTAssertTrue(viewer.value(forKey: "starting") as? Bool == true)
            XCTAssertEqual(login.loginForResume()?["password"],"synthetic-only")
            XCTAssertEqual(server.record.count("tcp"),0); XCTAssertEqual(server.record.count("auth"),0)
            let remaining = try XCTUnwrap(viewer.value(forKeyPath: "displayHandoff.cleanupRemaining") as? Int)
            XCTAssertGreaterThan(remaining,13); XCTAssertLessThanOrEqual(remaining,16)
            coordinator.disconnect(); viewer.stop(); XCTAssertNil(login.loginForResume()); try await server.close()
        } catch {
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            coordinator.disconnect(); viewer.stop(); try? await server.close()
            coordinator.stopObserving(); viewer.connectHandler = nil; viewer.disconnectHandler = nil; throw error
        }
        coordinator.stopObserving(); viewer.connectHandler = nil; viewer.disconnectHandler = nil
    }

    func testActivationDuringRejectedOpeningRetirementKeepsTransientRecovery() async throws {
        let server = DesktopSSHServer(.retiring); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        try TerminalSecretStore.write(Data(server.hostKey.utf8), id: mac.id, kind: "host-key")
        let viewer = DesktopOpeningInterruptionViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.loadViewIfNeeded(); coordinator.viewer = viewer
        let login = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
        login.edit(username: "synthetic", password: "synthetic-only", remember: false)
        _ = login.beginLogin(); login.authenticated()
        viewer.setValue(true, forKey: "starting")
        viewer.setValue(CompanionVNCDisplayHandoffPhase.connecting.rawValue, forKeyPath: "displayHandoff.phase")
        viewer.setValue(true, forKeyPath: "displayHandoff.fullRestart")
        viewer.restoredDesktopSizePreset = 2; viewer.setValue(2, forKeyPath: "displayHandoff.targetPreset"); viewer.setValue(0, forKeyPath: "displayHandoff.previousPreset")
        var recoveries = 0
        viewer.connectHandler = { user, password, remember in MainActor.assumeIsolated {
            recoveries += 1; XCTAssertEqual(user,"synthetic"); XCTAssertEqual(password,"synthetic-only"); XCTAssertFalse(remember)
            coordinator.connect(user: user, password: password, remember: remember)
        } }
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        coordinator.observeActivity()
        var activation: Task<Void, Error>?
        viewer.openingHook = {
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            activation = Task { @MainActor in
                try await self.wait("rejected opening sends forwarded EOF") { server.record.count("forwardedEOF") > 0 }
                XCTAssertEqual(server.record.count("peerCleanup"),0,"Return while retirement is still pending")
                XCTAssertEqual(server.record.count("tcp"),1,"No overlapping replacement before retirement")
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            }
        }
        do {
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            try await wait("foreground recovery survives rejected-opening retirement") { recoveries == 1 }
            try await activation?.value
            try await wait("retiring peer finishes before replacement transport") { server.record.count("peerCleanup") >= 1 }
            XCTAssertEqual(login.loginForResume()?["password"],"synthetic-only")
            XCTAssertNil(viewer.value(forKeyPath: "displayHandoff.failedPreset"))
            XCTAssertGreaterThanOrEqual(server.record.count("peerCleanup"),1)
            coordinator.disconnect(); viewer.stop(); try await server.close()
        } catch {
            activation?.cancel(); NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            coordinator.disconnect(); viewer.stop(); try? await server.close()
            coordinator.stopObserving(); viewer.connectHandler = nil; viewer.disconnectHandler = nil; try? TerminalSecretStore.remove(mac.id); throw error
        }
        coordinator.stopObserving(); viewer.connectHandler = nil; viewer.disconnectHandler = nil; try? TerminalSecretStore.remove(mac.id)
    }

    func testPendingOpeningRetiresBeforeReplacementAndCannotOverwriteIt() async throws {
        let server = DesktopSSHServer(.silent); try await server.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"], sshPort: server.port)
        let viewer = CompanionVNCViewer(), coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.loadViewIfNeeded(); coordinator.viewer = viewer
        do {
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            try await wait("first pending SSH handshake") { server.record.count("tcp") == 1 }
            let old = viewer.session
            coordinator.disconnect()
            viewer.setValue(true, forKey: "starting")
            viewer.setValue(CompanionVNCDisplayHandoffPhase.connecting.rawValue, forKeyPath: "displayHandoff.phase")
            viewer.setValue(2, forKeyPath: "displayHandoff.targetPreset")
            coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
            try await wait("replacement after joined pending retirement") { server.record.count("tcp") == 2 }
            let active = try await server.activeClients()
            XCTAssertEqual(active,1, "The old pending opener must not survive the replacement")
            XCTAssertFalse(old.running); XCTAssertFalse(viewer.session === old)
            XCTAssertTrue(viewer.session.displayHandoffInputBlocked)
            XCTAssertNil(viewer.value(forKeyPath: "displayHandoff.failedPreset"), "The cancelled opener must not fail the replacement")
            XCTAssertTrue(viewer.value(forKey: "starting") as? Bool == true)
            coordinator.disconnect(); viewer.stop(); try await server.close()
        } catch { coordinator.disconnect(); viewer.stop(); try? await server.close(); throw error }
    }

}

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
/// Compare only the public query. Count and discard the synthetic login.
/// None of these responses supplies a protected offer.
private final class RejectingControlPeer: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    private let expected: [UInt8]
    private let reply: [UInt8]
    private let afterLogin: [UInt8]?
    private let revoke: Bool
    private let lock = NSLock()
    // Synthetic peer only. Keep the setup separate from the login envelope,
    // and allow any TCP segmentation of the single setup write.
    private var setup = [UInt8]()
    var afterLoginHex: String { lock.withLock { setup.map { String(format: "%02x", $0) }.joined() } }
    private var counts = (query: 0, login: 0, live: true, closed: false)
    var snapshot: (query: Int, login: Int, live: Bool, closed: Bool) { lock.withLock { counts } }

    init(query: [UInt8], reply: [UInt8], revoke: Bool, afterLogin: [UInt8]?) {
        expected = Array("RFB 003.889\n".utf8) + query
        self.reply = reply
        self.revoke = revoke
        self.afterLogin = afterLogin
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var bytes = unwrapInboundIn(data)
        let previous = snapshot
        let count = min(expected.count - previous.query, bytes.readableBytes)
        if count > 0 {
            let end = previous.query + count
            guard bytes.readBytes(length: count) == Array(expected[previous.query..<end]) else {
                XCTFail("Unexpected type 33 query")
                return context.close(promise: nil)
            }
            lock.withLock {
                counts.query = end
                if revoke && end == expected.count { counts.live = false }
            }
            guard end == expected.count else { return }
            XCTAssertEqual(bytes.readableBytes, 0)
            context.channel.writeAndFlush(ByteBuffer(bytes: reply.prefix(3)), promise: nil)
            context.channel.writeAndFlush(ByteBuffer(bytes: reply.dropFirst(3)), promise: nil)
            return
        }
        if afterLogin != nil && previous.login == 398 {
            lock.withLock { setup.append(contentsOf: bytes.readableBytesView) }
            return
        }
        lock.withLock { counts.login += bytes.readableBytes }
        if previous.login < 398, snapshot.login >= 398 {
            context.channel.writeAndFlush(ByteBuffer(bytes: afterLogin ?? [0, 0, 0, 1]), promise: nil)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        lock.withLock { counts.closed = true }
        context.fireChannelInactive()
    }
}

extension DesktopSSHTransportTests {
    private struct TransportProfile: Decodable {
        struct Expectation: Decodable { let query, login: Int; let outcome: String }
        struct Boundary: Decodable { let reply: String; let events: [String] }
        struct Profile: Decodable {
            let displayCount, targetFrameRate: Int
            let sessions: [String: Expectation]
            let afterLogin: [String: Boundary]
            let initialProtection, initialViewer, initialUpdate: String
        }
        let iosTransportQA: Profile
    }

    func testIntegratedSSHAndDirectLogin() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let policy = try JSONDecoder().decode(TransportProfile.self, from: Data(contentsOf: url)).iosTransportQA
        XCTAssertEqual(policy.displayCount, 1)
        XCTAssertEqual(policy.targetFrameRate, 60)
        XCTAssertEqual(policy.sessions.count, 7)
        for (name, expected) in policy.sessions.sorted(by: { $0.key < $1.key }) {
            try await exerciseIntegratedSession(name, expected: expected)
        }
    }

    func testIntegratedHandshakeCannotAuthorizeMedia() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let policy = try JSONDecoder().decode(TransportProfile.self, from: Data(contentsOf: url)).iosTransportQA
        XCTAssertEqual(policy.afterLogin.count, 10)
        for (name, response) in policy.afterLogin.sorted(by: { $0.key < $1.key }) {
            let outcome = response.events.contains("desktop") ? "withheld" : "protocol"
            try await exerciseIntegratedSession(name, expected: .init(query: 27, login: 398, outcome: outcome),
                                                boundary: response, setupPolicy: policy)
        }
    }

    @MainActor private final class Stages {
        var events = [String]()
        var ended = false
    }

    private func exerciseIntegratedSession(_ name: String, expected: TransportProfile.Expectation,
                                           boundary: TransportProfile.Boundary? = nil,
                                           setupPolicy: TransportProfile.Profile? = nil) async throws {
        let (_, query, reply, _) = try makePublicKeyQuery()
        let body: [UInt8]
        switch name {
        case "sameKeyRejected", "ownerRevoked", "differentPort", "observeOnly", "sessionSelection",
             "noDisplayCommand", "noProtectedOffer", "noCapabilities", "cancelAfterLogin", "sshLostAfterLogin",
             "mediaBeforeProtection", "legacyResize", "setupUpdateBudget":
            body = reply
        case "changedKey": body = try makePublicKeyQuery().reply
        case "invalidLength": body = [0, 0, 32, 1]
        case "invalidTerminator": body = Array(reply.dropLast()) + [1]
        case "invalidDER": body = [0, 0, 0, 8, 1, 0, 0, 0, 0, 1, 0, 0]
        default: return XCTFail("Unknown transport case")
        }
        let afterLogin = try boundary.map { boundary in
            let hex = Array(boundary.reply.utf8)
            XCTAssertTrue(hex.count.isMultiple(of: 2))
            return try stride(from: 0, to: hex.count, by: 2).map { offset in
                try XCTUnwrap(UInt8(String(decoding: hex.dropFirst(offset).prefix(2), as: UTF8.self), radix: 16))
            }
        }
        let stages = Stages()
        let counter = RejectingControlPeer(query: query, reply: body, revoke: name == "ownerRevoked", afterLogin: afterLogin)
        let tcp = DesktopControlPeer()
        let address = try await tcp.start("127.0.0.1")
        let port = try XCTUnwrap(address.port)
        let otherPort = port == 65535 ? port - 1 : port + 1
        let ssh = DesktopSSHServer(.rfb, screenPort: name == "differentPort" ? otherPort : port)
        ssh.keyProbe = (query, reply)
        do {
            try await ssh.start()
            let child = try await open(ssh, coordinatorOwnsParent: true, macID: UUID())
            let parent = child.session
            let result = try await ScreenSharingKeyQuery.read(child, until: .now + .seconds(4))
            guard case let .key(key, _) = result else { throw DesktopKeyFailure.capability }
            XCTAssertFalse(child.remote.isActive)
            XCTAssertEqual(tcp.accepted, 0)
            // Both timeouts must outlive the test except the absolute
            // deadline in the stalled-offer case.
            let deadline = ContinuousClock.now + (name == "noProtectedOffer" ? .seconds(1) : .seconds(10))
            let stream: DesktopControlStream
            if name == "differentPort" {
                // Supply an already connected, wrong port to the adapter.
                stream = DesktopControlStream(target: address, until: deadline, operationBudget: .seconds(2),
                                              live: { parent.isActive })
            } else {
                stream = DesktopControlStream(parent: parent, until: deadline, operationBudget: .seconds(10),
                                              authorityLost: {})
            }
            let actual = try await stream.connect()
            XCTAssertEqual(actual, address)
            let direct = try await tcp.connection()
            try await direct.pipeline.addHandler(counter).get()
            try await direct.setOption(ChannelOptions.autoRead, value: true).get()
            try await direct.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
            let check = DesktopKeyComparison(reference: key, stream: stream)
            let layout = HighPerformanceLayout(id: UUID(), width: 2560, height: 1600, scale: 2, landscape: true)
            do {
                let adapter = try await DesktopProtectedTransport(parent: parent, stream: stream, comparison: check,
                    password: "synthetic-only", layout: layout, isCurrent: { counter.snapshot.live },
                    matched: { stages.events.append("key") }, report: { stage in
                        switch stage {
                        case .desktop: stages.events.append("desktop")
                        case .verifiedControl, .media, .initialCapture, .display, .portOccupied, .decoderUnavailable, .alternateSize, .cursor:
                            XCTFail("No control proof was sent")
                        }
                    }, ended: { stages.ended = true },
                    openMedia: { _, _ in
                        XCTFail("Media requested before successful protected negotiation")
                        throw DesktopControlStream.Failure.endpoint
                    })
                do {
                    try await adapter.connect()
                    XCTAssertEqual(expected.outcome, "withheld")
                    let setup = await adapter.setupForTesting
                    XCTAssertEqual(setup.writes, 1, name)
                    switch name {
                    case "noProtectedOffer":
                        let policy = try XCTUnwrap(setupPolicy)
                        try await wait("Handshake alone cannot lift the absolute setup deadline") { stages.ended }
                        // The peer also receives ClientInit (Apple media, shared)
                        // between login and the single post-ServerInit write.
                        let setup = counter.afterLoginHex
                        XCTAssertTrue(setup.hasPrefix("c1" + policy.initialProtection))
                        XCTAssertEqual(setup.components(separatedBy: policy.initialProtection).count, 2)
                        // The ordinary RFB update request can follow the media request.
                        let media = policy.initialViewer + policy.initialUpdate
                        XCTAssertEqual(setup.components(separatedBy: media).count, 2)
                    case "legacyResize", "setupUpdateBudget":
                        // Neither update may wait for pixel bytes or the ten-second
                        // setup timeout. The latter is exactly 16 MiB before headers.
                        try await wait("Rejected setup update: " + name) { stages.ended }
                    case "mediaBeforeProtection":
                        try await wait("Video setup arrived before protected control") { stages.ended }
                        let stopped = await adapter.setupForTesting
                        XCTAssertEqual(stopped.rejection, "mediaBeforeProtection")
                        XCTAssertEqual(adapter.rejectedStep, .mediaBeforeProtection)
                    case "cancelAfterLogin":
                        await adapter.close()
                        XCTAssertFalse(stages.ended)
                    case "sshLostAfterLogin":
                        try await ssh.disconnectClients()
                        try await wait("SSH loss must terminate the direct connection") { stages.ended }
                    default:
                        try await wait("Handshake alone cannot lift the absolute setup deadline") { stages.ended }
                    }
                } catch {
                    do {
                        try await adapter.connect()
                        XCTFail("A retired adapter cannot reconnect")
                    } catch DesktopProtectedTransport.Failure.retired {}
                    await adapter.close()
                    throw error
                }
                await adapter.close()
            } catch let reason as DesktopProtectedTransport.Failure {
                let outcome: String
                switch reason {
                case .retired: outcome = "retired"
                case .peer: outcome = "peer"
                case .key: outcome = "key"
                case .denied: outcome = "denied"
                case .invalidHandshake: outcome = "protocol"
                }
                XCTAssertEqual(outcome, expected.outcome, name)
                if expected.outcome == "key" { XCTAssertEqual(DirectDesktopSSHTunnel.failureStage(reason), 122, name) }
            }
            XCTAssertEqual(stages.events, boundary?.events ?? (expected.login == 398 ? ["key"] : []), name)
            try await wait("Direct transport did not retire") { counter.snapshot.closed }
            XCTAssertEqual(counter.snapshot.query, expected.query, name)
            XCTAssertEqual(counter.snapshot.login, expected.login, name)
            XCTAssertEqual(ssh.record.count("keyQuery"), 1, name)
            XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0, name)
            XCTAssertEqual(tcp.accepted, 1, name)
            XCTAssertEqual(parent.isActive, name != "sshLostAfterLogin", name)
            await parent.close()
        } catch {
            await tcp.close()
            try? await ssh.close()
            throw error
        }
        await tcp.close()
        try await ssh.close()
    }
}
#endif

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
extension DesktopSSHTransportTests {
    func testEarlyStandardHandoff() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.earlyHandoff
        XCTAssertEqual(Set(cases.keys), ["standardOnly", "refused", "refusedThenIntegrity"])
        for (name, rule) in cases.sorted(by: { $0.key < $1.key }) {
            let tcp = DesktopControlPeer()
            let address = try await tcp.start("127.0.0.1")
            let ssh = DesktopSSHServer(.rfb, screenPort: try XCTUnwrap(address.port))
            if name != "standardOnly" {
                let (_, query, reply, _) = try makePublicKeyQuery()
                ssh.keyProbe = (query, reply)
            }
            try await ssh.start()
            var initial: DirectDesktopSSHTunnel?
            var replacement: DirectDesktopSSHTunnel?
            let standard = CompanionVNCSession()
            func finish() async throws {
                standard.stop()
                await replacement?.close()
                await initial?.session.close()
                await tcp.close()
                try await ssh.close()
            }
            do {
                let mac = UUID()
                let child = try await open(ssh, coordinatorOwnsParent: true, macID: mac)
                initial = child
                let owner = HighPerformanceStartup.Owner(parent: child.session.id, mac: mac,
                    attempt: UUID(), account: child.session.account)
                let layout = HighPerformanceLayout(id: UUID(), width: vectors.iosTransportQA.picture.width,
                    height: vectors.iosTransportQA.picture.height, scale: 2, landscape: true)
                let start = try await HighPerformanceStartup.prepareLoopbackTest(child: child, owner: owner,
                    layout: layout, make: { _, _ in
                        XCTFail("Early exit opened UDP")
                        throw PictureError.transport
                    }, isCurrent: { true })
                XCTAssertFalse(child.remote.isActive)
                let epoch = start.generation
                if name != "standardOnly" {
                    await tcp.close()
                    do {
                        try await start.connectProtected(password: "synthetic-only", until: .now + .seconds(5),
                            operationBudget: .seconds(5), mediaBudget: .seconds(2), presentationBudget: .seconds(2))
                        XCTFail("Expected refusal")
                    } catch DesktopControlStream.Failure.refused {}
                }
                guard case let .retiring(ticket) = start.phase else { throw PictureError.invalidConfiguration }
                if name == "refusedThenIntegrity" { start.mediaFailure(.integrity, generation: epoch) }
                // The key child closed above. No decoder, display, media,
                // input or timer ever started. startStandard joins TCP.
                let joined = Set(HighPerformanceStartup.Resource.allCases)
                do {
                    try await start.startStandard(ticket, joined: joined) { next in
                        XCTAssertNil(replacement)
                        XCTAssertTrue(next.session === child.session)
                        XCTAssertNotEqual(next.id, child.id)
                        replacement = next
                        standard.connectSocket(next.takeSocket(), username: "synthetic", password: "synthetic-only")
                    }
                    XCTAssertEqual(rule.handshakes, 1)
                    try await wait("Standard after early exit") { standard.established }
                } catch is CancellationError {
                    XCTAssertEqual(rule.handshakes, 0)
                    await start.joinControl()
                }
                do {
                    try await start.startStandard(ticket, joined: joined) { _ in XCTFail("Duplicate delivery") }
                    XCTFail("Ticket reused")
                } catch is CancellationError {}
                XCTAssertEqual(start.phase, rule.handshakes == 1 ? .standard : .stopped)
                XCTAssertEqual(tcp.accepted, 0)
                XCTAssertEqual(ssh.record.count("auth"), 1)
                XCTAssertEqual(ssh.record.count("forward"), 1 + rule.handshakes)
                XCTAssertEqual(ssh.record.count("keyQuery"), rule.keyQueries)
                XCTAssertEqual(ssh.record.count("ardExchange"), rule.handshakes)
                XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
                standard.stop()
                try await wait("Standard disconnected") { !standard.running }
            } catch {
                try? await finish()
                throw error
            }
            try await finish()
        }
    }

    func testProtectedSilentHandoffWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.silentHandoff.cases
        XCTAssertEqual(Set(cases.keys), ["silent", "badTag", "cleanupFailed", "revoked", "cancelled", "lateIntegrity",
            "noAnswer", "partialAnswer", "partialNext", "corruptAnswer", "otherSocket", "emptyDatagram", "viewerChanged",
            "viewerDuringCleanup", "stopDuringWait", "revokeDuringWait", "viewerDuringOpen", "integrityDuringOpen"])
        let handoff = vectors.iosTransportQA.silentHandoff
        XCTAssertFalse(handoff.bindBeforeMedia)
        XCTAssertTrue(handoff.requiresPhysicalLayout)
        XCTAssertEqual(handoff.requiredMediaAnswer, 1)
        XCTAssertEqual(Set(handoff.delayedChild), ["viewerDuringOpen", "integrityDuringOpen"])
        XCTAssertEqual(Set(handoff.cleanupChecks.keys), Set(cases.keys))
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .silence) }
            catch { XCTFail("Silent handoff stopped in " + name); throw error }
        }
    }

    func testProtectedAudioOnlyWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.audioHandoff.cases
        XCTAssertEqual(Set(cases.keys), ["audioSingle", "audioBatch", "wrongContext", "wrongPort",
            "wrongType", "replayAudio", "damagedTag", "secondAudioSource", "audioThenEmpty",
            "audioThenVideoNoise", "missingAnswer", "cleanupRefused"])
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .audio) }
            catch { XCTFail("Audio-only startup stopped in " + name); throw error }
        }
    }

    private func sendAudio(_ name: String, peer: PictureControlPeer, udp: PictureDatagrams,
                           vectors: PictureVectors) throws -> (packets: UInt64, wireBytes: UInt64) {
        let audio = vectors.iosTransportQA.audioHandoff
        let payload = try vectors.bytes(audio.payload)
        let count = name == "audioBatch" ? audio.packets : 1
        var bytes: UInt64 = 0
        for sequence in 1...count {
            var packet = try peer.audioPacket(source: audio.source, sequence: UInt16(sequence),
                type: name == "wrongType" ? 100 : audio.payloadType, payload: payload,
                wrongKey: name == "wrongContext")
            if name == "damagedTag" { packet[packet.count - 1] ^= 1 }
            try udp.send(packet, port: name == "wrongPort" ? 5901 : 5900)
            bytes += UInt64(packet.count)
            if name == "replayAudio" { try udp.send(packet, port: 5900) }
        }
        if name == "secondAudioSource" {
            try udp.send(peer.audioPacket(source: audio.source + 1, sequence: 2,
                type: audio.payloadType, payload: payload, wrongKey: false), port: 5900)
        }
        if name == "audioThenEmpty" { try udp.send(Data(), port: 5900) }
        if name == "audioThenVideoNoise" { try udp.send(Data([1]), port: 5901) }
        return (UInt64(count), bytes)
    }

    func testProtectedPortHandoffWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let profile = vectors.iosTransportQA.portHandoff
        XCTAssertGreaterThan(profile.mediaBudgetMS, 10000)
        XCTAssertEqual(Set(profile.cases.keys), ["firstBusy", "secondBusy", "closedBeforeBusy", "unclassified", "changedOffer",
            "revokedAtBind", "cleanupRefused", "changedViewer", "lateFailure", "noHandoff",
            "cancelledProvider", "queuedPacket", "partialControl"])
        for name in profile.cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .port) }
            catch { XCTFail("Port handoff stopped in " + name); throw error }
        }
    }

    func testInitialCaptureWithoutReceiver() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let requests = vectors.iosTransportQA.initialCapture.requests
        XCTAssertEqual(Set(requests.keys), ["complete", "retired", "single", "lostAccess", "expired"])
        for name in requests.keys.sorted() {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .initial)
        }
    }

    private func checkInitialCapture(_ name: String, vectors: PictureVectors, startup: HighPerformanceStartup,
                                     peer: PictureControlPeer, udp: PictureDatagrams, revoke: () -> Void) async throws {
        let profile = vectors.iosTransportQA.initialCapture
        let delivery = vectors.videoDelivery
        let expected = try XCTUnwrap(profile.requests[name])
        let delay = Duration.milliseconds(profile.settleMS)
        let sources = name == "single" ? delivery.sources : delivery.arrival
        XCTAssertEqual(sources.count, name == "single" ? 1 : profile.sources)
        XCTAssertEqual(Set(sources).count, sources.count)
        let last = try XCTUnwrap(sources.last)
        func packet(_ source: UInt32, _ seq: UInt16) throws -> Data {
            try peer.packet(source: source, timestamp: delivery.timestamp, sequence: seq,
                            nal: Data([2, 1, 0xd0, 0x80]), last: true)
        }
        func checkCovered() {
            XCTAssertEqual(startup.phase, .waiting, name)
            XCTAssertFalse(startup.receivedVideo, name)
            XCTAssertEqual(startup.committed, profile.allowsPresentation, name)
            XCTAssertEqual(startup.video.isVisible, profile.allowsPresentation, name)
            XCTAssertEqual(startup.admitsInput, profile.allowsInput, name)
        }
        var damaged = try packet(last, 1)
        damaged[damaged.count - 1] ^= 1
        try udp.send(damaged, port: 5901)
        let misrouted = try packet(last, 2)
        try udp.send(misrouted, port: 5900)
        if sources.count > 1 {
            XCTAssertEqual(sources.dropLast().count, profile.beforeLast)
            for source in sources.dropLast() { try udp.send(packet(source, 3), port: 5901) }
            let duplicate = try packet(XCTUnwrap(sources.first), 4)
            try udp.send(duplicate, port: 5901)
            try udp.send(duplicate, port: 5901)
        }
        try await Task.sleep(for: delay)
        XCTAssertEqual(peer.displayRequests, 0, name)
        XCTAssertEqual(startup.coveredCapture, sources.count > 1, name)
        checkCovered()
        // The wrong socket cannot consume the last source's first valid index.
        try udp.send(misrouted, port: 5901)
        if expected == 0 {
            try await Task.sleep(for: .milliseconds(30))
        } else {
            for _ in 0..<80 where !peer.requestedDisplay { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertEqual(peer.displayRequests, expected, name)
            for source in sources { try udp.send(packet(source, 6), port: 5901) }
            if name != "expired" { try await Task.sleep(for: delay) }
        }
        XCTAssertTrue(startup.coveredCapture, name)
        let source = HighPerformanceVideo.Source(attempt: startup.owner.attempt,
            generation: startup.generation, layout: startup.layout)
        XCTAssertFalse(startup.acceptsVideo(source))
        startup.authenticatedVideo(generation: startup.generation, layoutID: startup.layout.id, now: .now)
        startup.noMediaTimer(generation: startup.generation, now: .now + .seconds(2))
        checkCovered()
        if name == "lostAccess" { revoke() }
        if name == "expired" || name == "lostAccess" {
            try await wait("Unconfirmed capture retired automatically") { startup.phase == .stopped }
        }
        await startup.joinControl()
        startup.fail(.cancelled)
        await startup.video.join()
        try await wait("Covered capture disconnected") { peer.ended }
        if expected == 0 { try await Task.sleep(for: delay) }
        XCTAssertEqual(peer.displayRequests, expected, name)
        XCTAssertEqual(peer.receivedWake, expected > 0, name)
        XCTAssertEqual(startup.phase == .standard, profile.standard, name)
    }

    func testProtectedViewerInputWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.viewerInput.cases
        XCTAssertEqual(cases, ["inputPresented", "inputOldPackets", "inputOwnerLost", "inputIntegrity"])
        for name in cases {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .transition)
        }
    }

    func testProtectedFailureDetailsFollowTheCurrentAttempt() {
        let conflict = DesktopLaunchMetrics(start: .now) { _ in }
        conflict.mark(.desktopAccepted)
        conflict.fallback(.portsBusy)
        XCTAssertEqual(conflict.failureStage(), 143)
        conflict.mark(.standardStarted)
        XCTAssertEqual(conflict.failureStage(), 0)
        let silent = DesktopLaunchMetrics(start: .now) { _ in }
        silent.mark(.udpReady)
        silent.fallback(.silent)
        silent.finish(.cleanupUnconfirmed)
        XCTAssertEqual(silent.failureStage(), 144)
        let recovered = DesktopLaunchMetrics(start: .now) { _ in }
        recovered.fallback(.silent)
        recovered.mark(.standardStarted)
        XCTAssertEqual(recovered.failureStage(), 0)
        let trace = DesktopLaunchMetrics(start: .now) { _ in }
        XCTAssertEqual(trace.failureStage(), 0)
        let steps: [(DesktopLaunchMetrics.Stage, Int)] = [
            (.desktopAccepted, 125), (.controlVerified, 126), (.udpReady, 127),
            (.layoutConfirmed, 128), (.videoAccepted, 129), (.decoded, 130), (.presented, 0)
        ]
        for (step, expected) in steps {
            trace.mark(step)
            XCTAssertEqual(trace.failureStage(), expected)
            if step == .desktopAccepted {
                XCTAssertEqual(trace.failureStage(rejection: .mediaBeforeProtection), 124)
            }
            if step == .udpReady {
                XCTAssertEqual(trace.failureStage(rejection: .displayLength), 147)
                XCTAssertEqual(trace.failureStage(rejection: .displayPixels), 148)
                XCTAssertEqual(trace.failureStage(rejection: .displayFlags), 149)
                XCTAssertEqual(trace.failureStage(rejection: .answerStreams), 150)
                XCTAssertEqual(trace.failureStage(rejection: .record), 127)
            } else {
                XCTAssertEqual(trace.failureStage(rejection: .displayLength), expected)
            }
        }
        for code in 123...150 {
            let details = DirectRecoveryBridgeV1.desktopDetails(stage: code, hadFrame: false, port: 5900)
            XCTAssertFalse(details.contains("Screen Sharing ended before"))
            XCTAssertFalse(details.contains("over SSH"))
            XCTAssertTrue(details.contains(String(code)))
        }
    }

    func testDisplayFailureCodesAppearOnTheCollapsedLoginCard() throws {
        let viewer = CompanionVNCViewer()
        viewer.preventsAutomaticConnection = true
        viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let login = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        let trace = DesktopLaunchMetrics(start: .now) { _ in }
        trace.mark(.desktopAccepted)
        trace.mark(.controlVerified)
        XCTAssertEqual(trace.failureCounters(rejection: .displayState), ["failureStage": 126])
        trace.mark(.udpReady)
        let cases = [
            ("149-F", trace.failureCounters(rejection: .displayFlags)),
            ("149-S", trace.failureCounters(rejection: .displayState)),
            ("149-R", trace.failureCounters(rejection: .unexpectedResize)),
            ("149-M", trace.failureCounters(rejection: .missingOriginal)),
            ("149-C", trace.failureCounters(rejection: .changedOriginal)),
            ("149-O", trace.failureCounters(rejection: .originalState)),
            ("149-H3", trace.failureCounters(rejection: .initialVirtualFlags3)),
            ("149-H7", trace.failureCounters(rejection: .initialVirtualFlags7)),
            ("149-D", trace.failureCounters(rejection: .initialVirtualDouble)),
            ("149-X", trace.failureCounters(rejection: .initialVirtualScale)),
            ("149-V", trace.failureCounters(rejection: .replacement))
        ]
        XCTAssertEqual(cases.count, DesktopDisplayFailure.allCases.count)
        for (code, counters) in cases {
            XCTAssertEqual(counters["failureStage"], 149)
            viewer.session.stateHandler?("Disconnected", counters)
            XCTAssertFalse(login.expanded)
            let snapshot = try XCTUnwrap(login.snapshot)
            let notice = try XCTUnwrap(snapshot.notice)
            XCTAssertTrue(notice.connectionMessage.hasPrefix(code + " · "), code)
            XCTAssertTrue(snapshot.summary.contains(notice.connectionMessage))
            let details = try XCTUnwrap(viewer.value(forKey: "loginIssueDetails") as? String)
            XCTAssertTrue(details.contains(notice.connectionMessage))
            XCTAssertTrue(details.contains("Stage: 149"))
            if code == "149-H7" {
                let card = DirectConnectionNotice(notice: notice).frame(width: 320)
                    .padding().background(Color(uiColor: .systemGroupedBackground))
                let preview = XCTAttachment(image: try XCTUnwrap(ImageRenderer(content: card).uiImage))
                preview.name = "Synthetic display failure before expanding details"
                preview.lifetime = .keepAlways
                add(preview)
            }
        }
        for counters in [["failureStage": 149], ["failureStage": 149, "displayFailure": 999]] {
            viewer.session.stateHandler?("Disconnected", counters)
            let fallback = try XCTUnwrap(login.snapshot?.notice?.connectionMessage)
            XCTAssertTrue(fallback.hasPrefix("149 · "))
            XCTAssertFalse(fallback.contains("999"))
        }
        trace.mark(.layoutConfirmed)
        XCTAssertEqual(trace.failureCounters(rejection: .replacement), ["failureStage": 128])
        viewer.session.stateHandler?("Disconnected", trace.failureCounters(rejection: .replacement))
        XCTAssertFalse(try XCTUnwrap(login.snapshot).summary.contains("149-"))
    }

    func testLaunchMeasurementIsRelativeAndOneShot() async throws {
        let start = ContinuousClock.now - .seconds(4)
        var samples = [DesktopLaunchMetrics.Sample]()
        let trace = DesktopLaunchMetrics(start: start) { samples.append($0) }
        trace.mark(.trustPrompt, at: start - .seconds(1))
        trace.mark(.trustPrompt, at: start + .microseconds(125_999))
        trace.mark(.trustPrompt, at: start + .milliseconds(900))
        trace.mark(.trustDecision, at: start + .milliseconds(1_750))
        trace.mark(.sshReady, at: start + .seconds(2))
        trace.failedOpening(DesktopSSHFailure.forwarding)
        trace.mark(.forwarded)
        trace.finish(.standard)
        try await wait("One measurement after a forwarding failure") { !samples.isEmpty }
        await Task.yield()
        XCTAssertEqual(samples.count, 1)
        let sample = try XCTUnwrap(samples.first)
        XCTAssertEqual(sample.offsetsMS[.trustPrompt], 125)
        XCTAssertEqual(sample.trustMS, 1_625)
        XCTAssertEqual(sample.offsetsMS[.sshReady], 2_000)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(sample.offsetsMS[.finished]), 4_000)
        XCTAssertEqual(sample.outcome, .forwarding)
        XCTAssertEqual(sample.childrenOpened, 0)
        XCTAssertNil(sample.selectionToReadyMS)
    }

    func testProtectedCoordinatorLaunch() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.coordinator.cases.filter {
            !$0.key.hasPrefix("path") && vectors.iosTransportQA.decoderRuntime[$0.key] == nil &&
                vectors.iosTransportQA.adaptiveFeedback.cases[$0.key] == nil
        }
        XCTAssertEqual(Set(cases.keys), ["fresh", "mirrorToVirtual", "trackpad", "ineligible", "standardOnly",
            "refused", "keyMismatch", "silent", "cleanupDenied", "cleanupExpired", "cancelCleanup",
            "accessLost", "retryFresh", "cancelCovered", "afterReady", "backgroundCleanup", "backgroundCovered",
            "revokePresented", "revokeBeforePresentation", "existingVirtual", "differentVirtual",
            "cancelStandard", "ineligiblePortrait", "unsupportedPeer", "rendererUnavailable"])
        for name in cases.keys.sorted() {
            if name == "ineligiblePortrait" && UIDevice.current.userInterfaceIdiom != .phone { continue }
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Coordinator stopped in " + name); throw error }
        }
    }

    func testProtectedAdaptiveFeedback() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.adaptiveFeedback.cases
        XCTAssertEqual(cases.mapValues(\.missing), ["adaptiveClean": 0, "adaptiveLoss": 3, "adaptiveReorder": 0])
        XCTAssertEqual(cases.filter { $0.value.swapFirstTwo }.keys.sorted(), ["adaptiveReorder"])
        for name in cases.keys.sorted() {
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Adaptive feedback stopped in " + name) }
        }
    }

    func testProtectedDecoderRuntime() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.decoderRuntime
        XCTAssertEqual(Set(cases.keys), ["decoderCovered", "decoderPresented", "decoderRecoverable", "decoderRetired"])
        for name in cases.keys.sorted() {
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Runtime decoder check stopped in " + name) }
        }
    }

    func testProtectedPathChanges() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let names = vectors.iosTransportQA.coordinator.cases.keys.filter { $0.hasPrefix("path") }
        XCTAssertEqual(Set(names), ["pathMissing", "pathBeforeQuery", "pathBeforeLogin",
                                    "pathCovered", "pathCleanup", "pathEstablished"])
        for name in names.sorted() {
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Path change stopped in " + name) }
        }
    }

    func testProtectedPresentationMeasurements() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.presentationMeasurement
        XCTAssertEqual(rule.thresholdMS, DesktopPresentationMetrics.gapThresholdMS)
        var reports = [DesktopPresentationMetrics.Sample]()
        let meter = DesktopPresentationMetrics { reports.append($0) }
        let start = ContinuousClock.now
        for time in [0, -1, .nan, .infinity] as [Double] {
            meter.presented(update: 1, time: time, at: start)
        }
        meter.finish(.hidden, at: start)
        let interval = rule.interval
        let count = interval.updates.count
        guard count == 4, interval.drawableMS.count == count, interval.callbackMS.count == count else {
            return XCTFail("Incomplete presentation fixture")
        }
        for index in 0..<count {
            let update = interval.updates[index]
            let time = interval.drawableMS[index] / 1000
            let callback = start + .milliseconds(interval.callbackMS[index])
            meter.presented(update: update, time: time, at: callback)
            meter.presented(update: update, time: time + 10, at: callback)
            meter.presented(update: update + 1, time: time - 1, at: callback)
            meter.presented(update: update + 1, time: time + 10, at: callback - .seconds(1))
        }
        meter.finish(.displayChange, at: start + .milliseconds(interval.endMS))
        meter.finish(.retired, at: start + .seconds(2))
        try await wait("Single elapsed interval") { !reports.isEmpty }
        let first = try XCTUnwrap(reports.first)
        XCTAssertEqual(first.end, .displayChange)
        XCTAssertEqual(first.frames, interval.frames)
        XCTAssertEqual(first.unpresentedBetween, interval.unpresented)
        XCTAssertEqual(first.framesPerSecond, interval.rate)
        XCTAssertEqual(first.longestGapMS, interval.longestMS)
        XCTAssertEqual(first.gapsAtLeast250MS, interval.gaps)
        XCTAssertEqual(first.callbackWindowMS, interval.endMS)
        XCTAssertEqual(first.callbackTailMS, interval.tailMS)
        meter.presented(update: 1, time: 1, at: start + .seconds(2))
        meter.finish(.retired, at: start + .seconds(5))
        try await wait("Single receipt") { reports.count >= 2 }
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports.last?.callbackTailMS, 3000)
        XCTAssertNil(reports.last?.framesPerSecond)
        XCTAssertNil(reports.last?.longestGapMS)
        XCTAssertEqual(Set(rule.hostedCases.keys), ["cadence", "cadencePause", "cadenceHidden", "cadenceResume"])
        for name in rule.hostedCases.keys.sorted() {
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Presentation measurement stopped in " + name); throw error }
        }
    }

    func testProtectedCopyText() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.copyText.cases
        XCTAssertEqual(Set(cases.keys), ["reviewPendingEnd", "reviewRemoteEnd", "reviewBack", "reviewInactive",
            "reviewBackground", "reviewReplacement", "reviewClose"])
        for name in cases.keys.sorted() {
            do {
                try await coordinatorLaunch(name, vectors: vectors, navigation: true)
                if name == "reviewRemoteEnd" || name == "reviewBack" {
                    try await coordinatorLaunch(name, vectors: vectors)
                }
            } catch { XCTFail("Copy Text stopped in " + name); throw error }
        }
    }

    private func checkCopyText(_ name: String, vectors: PictureVectors, fixture: PictureWindow,
                               peer: PictureControlPeer, channel: Channel) async throws {
        let viewer = fixture.viewer
        let navigation = fixture.window.rootViewController as? CompanionVNCTextNavigation
        let video = try XCTUnwrap(viewer.session as? DesktopProtectedSession)
        let surface = try XCTUnwrap(video.startup.video.surface)
        XCTAssertTrue(viewer.controlsCopyTextAvailable(), name)
        viewer.setValue(0, forKey: "nextPreviewTime")
        _ = viewer.perform(NSSelectorFromString("showDesktopVisibilityBadge"))
        let preview = try XCTUnwrap(viewer.value(forKeyPath: "desktopOverview.preview") as? UIImage)
        _ = viewer.perform(NSSelectorFromString("showDesktopVisibilityBadge"))
        XCTAssertTrue(viewer.value(forKeyPath: "desktopOverview.preview") as? UIImage === preview)
        try fixture.checkCopyImage(preview, vectors: vectors, preview: true)
        _ = viewer.perform(NSSelectorFromString("showCopyScreenText"))
        let review = try XCTUnwrap(viewer.value(forKey: "textReview") as? UIViewController)
        func attached() -> Bool {
            if let navigation { return navigation.topViewController === review }
            return viewer.presentedViewController === review
        }
        func back() {
            if let navigation { XCTAssertTrue(navigation.popViewController(animated: false) === review) }
            else { _ = review.perform(NSSelectorFromString("returnToDesktop")) }
        }
        XCTAssertFalse(attached())
        XCTAssertNil(viewer.presentedViewController)
        XCTAssertNil(viewer.value(forKeyPath: "desktopOverview.preview"))
        XCTAssertFalse(viewer.controlsCopyTextAvailable())
        XCTAssertNil(viewer.value(forKey: "desktopSnapshot"))
        XCTAssertFalse(video.composedTextReady)
        XCTAssertFalse(video.tryClickX(1, y: 1, mask: 1))
        try fixture.checkCopyImage(review.value(forKey: "snapshot"), vectors: vectors)
        if name == "reviewPendingEnd" {
            // Deliver loss synchronously, before the release barrier can
            // dispatch its completion back to the main actor.
            video.retire()
            video.stateHandler?("Disconnected", ["failureStage": 102])
            await video.stopDrain?.value
            XCTAssertFalse(review.isViewLoaded)
            XCTAssertNil(viewer.value(forKey: "deferredTextReviewFailure"))
            XCTAssertNotNil(viewer.value(forKey: "recoveryController"))
        } else {
            try await wait("Attached local review") {
                attached() && review.viewIfLoaded?.window != nil
                    && viewer.transitionCoordinator == nil && review.transitionCoordinator == nil
            }
            XCTAssertFalse(video.ordinaryControlInputAvailable)
            switch name {
            case "reviewBack":
                // Sample the real viewer's presentation eligibility without
                // sleeping through a loss timeout or impairing the network.
                let rule = vectors.iosTransportQA.videoLossRecovery
                XCTAssertTrue(rule.pauseDuringTextReview)
                var loss = DesktopVideoLossRecovery(.init(submitted: 1, decoded: 1, complete: 1, gaps: 1))
                let submitted = UInt64(1 + rule.minimumNewSubmissions)
                XCTAssertEqual(loss.sample(.init(submitted: submitted, decoded: 1, complete: 1, gaps: 1)), .refresh)
                try fixture.sendSecondPicture(peer, vectors: vectors)
                try await wait("Newer complete picture") { fixture.decoded == 2 }
                surface.presented(2, time: 2)
                let progress = DesktopVideoLossRecovery.Progress(submitted: submitted + 1, decoded: 2, complete: 2, gaps: 1)
                for _ in 0...rule.presentationLimit {
                    XCTAssertEqual(loss.sample(progress, foreground: video.canObserveLossPresentation), .observe)
                }
                XCTAssertTrue(loss.blocksInput)
                try fixture.checkCopyImage(review.value(forKey: "snapshot"), vectors: vectors)
                XCTAssertFalse(video.ordinaryControlInputAvailable)
                back()
                try await wait("Input restored to same desktop") { video.ordinaryControlInputAvailable }
                XCTAssertEqual(loss.sample(progress, foreground: video.canObserveLossPresentation), .redraw(after: 1))
                XCTAssertTrue(loss.blocksInput)
                loss.presented(2)
                XCTAssertFalse(loss.blocksInput)
                XCTAssertTrue(viewer.session === video)
                XCTAssertTrue(viewer.controlsCopyTextAvailable())
                try fixture.checkCopyImage(viewer.value(forKey: "desktopSnapshot"), vectors: vectors, newer: true)
            case "reviewRemoteEnd":
                try await channel.close().get()
                try await wait("Deferred failure") { viewer.value(forKey: "deferredTextReviewFailure") != nil }
                XCTAssertFalse(video.running)
                XCTAssertTrue(surface.isRetired)
                XCTAssertNil(viewer.value(forKey: "recoveryController"))
                try fixture.checkCopyImage(review.value(forKey: "snapshot"), vectors: vectors)
                back()
                // A navigation pop calls didMove(toParent: nil) when
                // UIKit finishes removing the review from its parent.
                try await wait("Review retired after Back") {
                    review.parent == nil && review.value(forKey: "invalidated") as? Bool == true
                }
                XCTAssertNotNil(viewer.value(forKey: "recoveryController"))
            case "reviewInactive": viewer.becameInactive()
            case "reviewBackground": await viewer.background()
            case "reviewReplacement": viewer.prepareConnection(with: SurfaceSession())
            case "reviewClose": viewer.stop()
            default: XCTFail(name)
            }
        }
        XCTAssertNil(viewer.value(forKey: "textReview"), name)
        XCTAssertNil(review.value(forKey: "snapshot"), name)
        XCTAssertNil(viewer.value(forKey: "deferredTextReviewFailure"), name)
        // The private content must disappear synchronously. UIKit can
        // finish the nonanimated dismissal on the next main actor turn.
        try await wait("Review dismissed for " + name) { !attached() }
        XCTAssertFalse(attached(), name)
        if let navigation { XCTAssertTrue(navigation.topViewController === viewer, name) }
        if name != "reviewBack" {
            XCTAssertFalse(viewer.controlsCopyTextAvailable(), name)
            XCTAssertFalse(video.ordinaryControlInputAvailable, name)
        }
        XCTAssertEqual(peer.inputs, 0, name)
    }

    @MainActor private final class LaunchState {
        var allowed = true, checking = false, release = false, testedDevice = true
        var network = HighPerformanceRoute.Network.validatedLAN
        var pathGeneration: UUID? = UUID()
        var samples = [DesktopLaunchMetrics.Sample]()
        var intervals = [DesktopPresentationMetrics.Sample]()
        var starts = 0, ready = 0, ends = 0
        var landscape: CGSize?, portrait: CGSize?
        var saved = [Int]()
        var verified = [CGSize]()
        let replacement = PictureDatagrams()
    }

    func testReconnectButtonAfterProtectedStartupCloses() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("fresh", vectors: vectors, retryAfterClose: true)
    }

    func testChangedPathBeforeStandardChallengeDoesNotSubmitLogin() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("standardOnly", vectors: vectors, phoneTrial: true, interruption: .beforeChallenge)
    }

    func testChangedPathDuringStandardFallbackRefusesFirstPicture() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("standardOnly", vectors: vectors, phoneTrial: true, invalidateFallback: true)
    }

    func testWideMirrorHandoffDuringHostRelease() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for index in vectors.iosTransportQA.displayTransition.mirrorBusyTrials.indices {
            try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, mirrorHandoff: .busy(index))
        }
        for scenario in [MirrorHandoff.pathChanged, .cancelRetry, .changeDuringRetry] {
            try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, mirrorHandoff: scenario)
        }
    }

    func testMirrorHandoffDoesNotRepeatAmbiguousOrRejectedLogin() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for failure in [DesktopSyntheticRFB.Greeting.partial, .malformed, .securityByte, .rejected, .denied, .silent] {
            try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, mirrorHandoff: .stop(failure))
        }
    }

    func testProtectedStartupInterruptionAndRevokedPresentation() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, interruption: .duringQuery)
        try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, interruption: .revokedPicture)
    }

    private enum StartupInterruption { case duringQuery, revokedPicture, beforeChallenge, beforeSource }
    private enum MirrorHandoff: Equatable, Sendable {
        case busy(Int), pathChanged, cancelRetry, changeDuringRetry, stop(DesktopSyntheticRFB.Greeting)
    }

    private func coordinatorLaunch(_ name: String, vectors: PictureVectors, navigation: Bool = false,
                                   retryAfterClose: Bool = false, phoneTrial: Bool = false,
                                   wake: WakeReply = .silent, liveOffer: LiveOffer? = nil, invalidateFallback: Bool = false,
                                   interruption: StartupInterruption? = nil, mirrorHandoff: MirrorHandoff? = nil,
                                   foldAfterConfirmation: Bool = false, restart: VirtualRestart? = nil,
                                   stallResize: ResizeStall? = nil, initialVideoDelay: Duration = .zero,
                                   delayedFirstReceipt: Bool = false) async throws {
        let priorAttempts = retryAfterClose ? 2 : 0
        let interruptedSockets = (0..<priorAttempts).map { _ in PictureDatagrams() }
        let profile = vectors.iosTransportQA.coordinator
        let reconnect = vectors.iosTransportQA.virtualReconnect[name]
        let reviewTrial = vectors.iosTransportQA.copyText.cases[name]
        let feedback = vectors.iosTransportQA.adaptiveFeedback.cases[name]
        let cadence = vectors.iosTransportQA.presentationMeasurement
        let endings = cadence.hostedCases[name]
        let trial = try XCTUnwrap(profile.cases[reconnect == nil ? name : "fresh"] ?? reviewTrial ?? (endings != nil ? cadence.hosted : nil))
        // Exercise both directions on a phone using the same indexed layouts.
        let fromPortrait = phoneTrial && name == "protectedLandscape" && UIDevice.current.userInterfaceIdiom == .phone
        let initialPortrait = fromPortrait ? try XCTUnwrap(vectors.iosTransportQA.virtualReconnect["protectedPortrait"]) : nil
        let preset = mirrorHandoff != nil ? 0 : (initialPortrait?.preset ?? trial.picture?.preset ?? profile.preset)
        let previous = preset == profile.previous ? profile.preset : profile.previous
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let (_, query, reply, _) = try makePublicKeyQuery(temporary: key)
        let peer = try PictureControlPeer(query: query, reply: reply, key: key, vectors: vectors, changed: false,
                                          wideDesktop: mirrorHandoff != nil, backgroundInput: name == "fresh" && mirrorHandoff == nil,
                                          cornerClick: feedback == nil ? nil : vectors.iosTransportQA.viewerInput.records[1],
                                          checksFeedback: feedback != nil)
        let tcp = DesktopControlPeer()
        let address = try await tcp.start("127.0.0.1")
        let initial: (UInt16, UInt16)
        switch trial.picture?.initial {
        case .matching: initial = (2560, 1600)
        case .different: initial = (2048, 1280)
        default: initial = mirrorHandoff != nil ? (8144, 2134) : (256, 128)
        }
        let ssh = DesktopSSHServer(.rfb, screenPort: try XCTUnwrap(address.port), serverInitSize: initial)
        if let mirrorHandoff {
            let rule = vectors.iosTransportQA.displayTransition
            let busy: Duration
            if case .busy(let index) = mirrorHandoff { busy = .milliseconds(rule.mirrorBusyTrials[index].busyMS) }
            else { busy = .milliseconds(rule.mirrorBusyMS) }
            ssh.replacementGreeting = { attempt in
                switch mirrorHandoff {
                case .stop(let failure): return failure
                case .cancelRetry, .changeDuringRetry: return .version
                default:
                    if let end = peer.endedAt, end.duration(to: .now) >= busy { return .normal }
                    return attempt == 1 ? .empty : .version
                }
            }
            ssh.picture = DesktopStandardPicture(initiallyVirtual: false, deferSourceLayout: true)
        }
        if let picture = trial.picture {
            ssh.picture = DesktopStandardPicture(initiallyVirtual: picture.initial != .physical)
        }
        if let reconnect {
            switch reconnect.result {
            case .standard, .fallback: ssh.picture = DesktopStandardPicture(initiallyVirtual: false)
            case .keyMismatch: ssh.returnProbe = (query, try makePublicKeyQuery().reply)
            case .protected, .lostControl: ssh.returnProbe = (query, reply)
            }
        }
        let udp = PictureDatagrams()
        switch name {
        case "mirrorToVirtual": ssh.returnProbe = (query, reply)
        case "retryFresh": ssh.thirdProbe = (query, reply)
        case "standardOnly", "ineligible", "ineligiblePortrait", "trackpad",
             "existingVirtual", "differentVirtual", "cancelStandard", "unsupportedPeer", "rendererUnavailable",
             "pathMissing", "pathBeforeQuery": break
        case "keyMismatch": ssh.keyProbe = (query, try makePublicKeyQuery().reply)
        default: ssh.keyProbe = (query, reply)
        }
        if let restart {
            let busy = Duration.milliseconds(vectors.iosTransportQA.virtualRestart.listenerUnavailableMS)
            ssh.thirdProbe = ssh.returnProbe
            ssh.replacementGreeting = { attempt in
                switch restart {
                case .listener:
                    guard let end = peer.endedAt, end.duration(to: .now) >= busy else { return .denied }
                    return .normal
                case .greeting: return attempt == 1 ? .empty : attempt == 2 ? .version : .normal
                case .manual: return attempt == 1 ? .partial : attempt == 2 ? .denied : attempt == 3 ? .empty : .normal
                case .exhausted, .path: return .version
                case .security: return .securityByte
                }
            }
        }
        if interruption == .beforeChallenge { ssh.replacementGreeting = { _ in .delayedChallenge } }
        if interruption == .duringQuery { ssh.keyProbe = (query, [0, 0, 1]) }
        if retryAfterClose {
            ssh.returnProbe = (query, reply)
            ssh.thirdProbe = (query, reply)
        }
        if name == "refused" { await tcp.close() }
        try await ssh.start()
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"],
                                                  port: ssh.screenPort, sshPort: ssh.port)
        try TerminalSecretStore.write(Data(ssh.hostKey.utf8), id: mac.id, kind: "host-key")
        defer { try? TerminalSecretStore.remove(mac.id) }
        let coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let prior = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let viewer = HostedVideoViewer()
        viewer.preventsAutomaticConnection = true
        viewer.macName = mac.name
        viewer.connectionAddresses = mac.addresses
        viewer.servicePort = mac.port
        viewer.sshPort = mac.sshPort
        viewer.inputOnly = name == "trackpad"
        if let viewport = initialPortrait?.viewport {
            viewer.testPortraitViewport = CGSize(width: viewport[0], height: viewport[1])
            viewer.testOrientationPreset = preset
        }
        viewer.verifiedVirtualDesktopSizePreset = previous
        viewer.restoredDesktopSizePreset = name == "mirrorToVirtual" ? 0 : preset
        coordinator.viewer = viewer

        let state = LaunchState()
        state.testedDevice = !name.hasPrefix("ineligible")
        if name == "pathMissing" { state.pathGeneration = nil }
        var policy = DesktopProtectedLaunch.Policy(eligibility: {
            guard state.allowed else { return nil }
            return .init(enabled: true, desktop: mirrorHandoff != nil ? .mirror : .virtual, network: state.network,
                         testedDevice: state.testedDevice, decoderAvailable: true, pathGeneration: state.pathGeneration)
        }, replacement: .independent {
            XCTAssertTrue(udp.bothReadersReleased(), name)
            XCTAssertEqual(ssh.record.count("forward"), 1, name)
            state.checking = true
            do { while !state.release { try await Task.sleep(for: .milliseconds(10)) } }
            catch { return false }
            return name != "cleanupDenied"
        }, setup: .seconds(6), operation: .seconds(5),
           media: .milliseconds(profile.mediaMilliseconds), presentation: .seconds(5),
           cleanup: .milliseconds(profile.cleanupMilliseconds))
        if phoneTrial {
            policy = .phoneTrial(eligibility: policy.eligibility)
            XCTAssertTrue(policy.replacement.stagesReplacement)
        }
        policy.loopbackSocket = { remote, local in
            let sockets = interruptedSockets.indices.contains(state.starts - 1)
                ? interruptedSockets[state.starts - 1] : (reconnect != nil && state.starts >= 2 ? state.replacement : udp)
            let fd = try sockets.open(remote, local)
            return DesktopMediaSocket(owning: fd, localPort: local, peer: remote)
        }
        if name == "unsupportedPeer" { policy.loopbackSocket = nil }
        if name == "rendererUnavailable" { policy.makeRenderer = { _ in nil } }
        policy.observePresentation = { state.intervals.append($0) }
        coordinator.videoPolicy = policy
        coordinator.observeLaunch = { state.samples.append($0) }
        viewer.connectHandler = { [weak viewer] user, password, remember in
            MainActor.assumeIsolated {
                state.starts += 1
                if phoneTrial && state.starts == 2 {
                    XCTAssertTrue(udp.bothReadersReleased(), "Release both old media sockets before reconnecting")
                }
                coordinator.connect(user: user, password: password, remember: remember)
                // connect prepares the viewport synchronously before its SSH task runs.
                if name == "pathBeforeQuery" { state.pathGeneration = UUID() }
                state.landscape = viewer?.session.deviceLandscapeViewportPixels
                state.portrait = viewer?.session.devicePortraitViewportPixels
            }
        }
        viewer.disconnectHandler = {
            MainActor.assumeIsolated { state.ends += 1; coordinator.disconnect() }
        }
        viewer.connectedHandler = { [weak coordinator] in
            MainActor.assumeIsolated {
                state.ready += 1
                coordinator?.saveSuccessfulLogin()
            }
        }
        viewer.desktopSizeSelectionHandler = { state.saved.append($0) }
        viewer.desktopSizeVerifiedHandler = { _, pixels in state.verified.append(pixels) }
        let visible = expectation(description: "Coordinator viewer attached")
        viewer.onAppearance = { visible.fulfill() }
        window.rootViewController = navigation ? CompanionVNCTextNavigation(rootViewController: viewer) : viewer
        window.makeKeyAndVisible()
        await fulfillment(of: [visible], timeout: 3)
        func connect() {
            (viewer.value(forKey: "username") as? UITextField)?.text = "synthetic"
            (viewer.value(forKey: "password") as? UITextField)?.text = "synthetic-only"
            _ = viewer.perform(NSSelectorFromString("start"))
        }
        func checkDetails(_ engine: String?) {
            guard let snapshot = viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot else {
                return XCTFail("Missing Connection Details")
            }
            XCTAssertEqual(snapshot.engine, engine)
            let message = snapshot.summary
            XCTAssertFalse(message.contains("synthetic-only"))
            if engine != nil {
                XCTAssertTrue(message.contains("Mac: Synthetic Mac"))
                XCTAssertTrue(message.contains("Username: synthetic"))
                XCTAssertEqual(viewer.connectionPeerIP, "127.0.0.1")
                XCTAssertTrue(message.contains("127.0.0.1"))
            }
            XCTAssertEqual(message.contains("SSH identity verified"), engine != nil)
            for choice in ["High Performance", "Standard"] {
                XCTAssertEqual(message.contains("Screen Sharing · " + choice), choice == engine, name)
            }
        }
        func finish() async throws {
            viewer.disconnectHandler = nil
            viewer.connectHandler = nil
            coordinator.disconnect()
            if let video = viewer.session as? DesktopProtectedSession { await video.stopDrain?.value }
            viewer.stop()
            window.isHidden = true
            window.rootViewController = nil
            prior?.makeKeyAndVisible()
            udp.close()
            state.replacement.close()
            interruptedSockets.forEach { $0.close() }
            await tcp.close()
            try await ssh.close()
        }
        do {
            connect()
            if interruption == .beforeChallenge {
                try await wait("Standard waiting for ARD") { ssh.record.challengeHeld }
                state.pathGeneration = nil
                ssh.record.deliverChallenge()
                try await wait("Rejected stale login") { state.ends == 1 && !viewer.session.running }
                XCTAssertEqual(ssh.record.count("ardExchange"), 0)
                XCTAssertEqual(ssh.record.count("forward"), 2)
                XCTAssertEqual(state.ready, 0)
                try await finish()
                return
            }
            if interruption == .duringQuery {
                try await wait("Partial Screen Sharing query") { ssh.record.count("keyQuery") == 1 }
                await viewer.background()
                viewer.foregrounded()
                let button = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
                try assertRetry(viewer, stage: 102)
                XCTAssertEqual(button.currentTitle, "Reconnect")
                XCTAssertFalse(button.isHidden)
                // Backgrounding clears an unsaved password. Require fresh
                // input before offering a user-initiated connection.
                let password = try XCTUnwrap(viewer.value(forKey: "password") as? UITextField)
                XCTAssertTrue(password.text?.isEmpty == true)
                XCTAssertFalse(button.isEnabled)
                password.text = "synthetic-only"
                password.sendActions(for: .editingChanged)
                XCTAssertTrue(button.isEnabled)
                XCTAssertEqual(state.starts, 1)
                XCTAssertEqual(state.ready, 0)
                XCTAssertEqual(ssh.record.count("forward"), 1)
                XCTAssertEqual(tcp.accepted, 0)
                try await finish()
                return
            }
            for index in interruptedSockets.indices {
                // Fail both the initial connection and its first manual retry before presentation.
                let first = try await tcp.connection(index: index)
                let retired = try XCTUnwrap(viewer.session as? DesktopProtectedSession)
                let interrupted = try PictureControlPeer(query: query, reply: reply, key: key, vectors: vectors, changed: false)
                try await first.pipeline.addHandler(interrupted).get()
                try await first.setOption(ChannelOptions.autoRead, value: true).get()
                try await first.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
                try await wait("Protected startup reached media") { interrupted.configured && retired.startup.phase == .waiting }
                try await first.close().get()
                let button = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
                try await wait("Reconnect offered after protected startup failed") {
                    !retired.running && button.currentTitle == "Reconnect" && !button.isHidden && button.isEnabled
                }
                XCTAssertEqual(state.starts, index + 1)
                XCTAssertEqual(state.ready, 0)
                XCTAssertEqual(ssh.record.count("keyQuery"), index + 1)
                XCTAssertTrue(interruptedSockets[index].bothReadersReleased())
                button.sendActions(for: .touchUpInside)
                button.sendActions(for: .touchUpInside)
                XCTAssertEqual(state.starts, index + 2, "Reconnect must start exactly one new connection")
                XCTAssertFalse(viewer.session === retired)
                XCTAssertFalse(retired.ordinaryControlInputAvailable)
            }
            if name == "mirrorToVirtual" {
                try await wait("Initial Mirror") { state.ready == 1 && viewer.session.desktopSizeAvailable }
                checkDetails("Standard")
                XCTAssertEqual(ssh.record.count("keyQuery"), 0)
                XCTAssertEqual(tcp.accepted, 0)
                let alert = try XCTUnwrap(viewer.testMirror(profile.preset))
                XCTAssertEqual(alert.actions.last?.title, "Switch & Reconnect")
                XCTAssertTrue(viewer.testAccept(try XCTUnwrap(viewer.value(forKey: "displayConfirmation"))))
                XCTAssertEqual(state.saved, [0])
                state.saved.removeAll()
            } else if name == "retryFresh" {
                try await wait("Standard after capability refusal") { ssh.record.count("virtualResize") == 1 }
                XCTAssertTrue(state.saved.isEmpty)
                XCTAssertEqual(state.ready, 0)
                coordinator.disconnect()
                try await wait("First Standard owner stopped") { !viewer.session.running }
                connect()
            }
            if trial.direct == 1 {
                let channel = try await tcp.connection(index: priorAttempts)
                let video = try XCTUnwrap(viewer.session as? DesktopProtectedSession)
                XCTAssertTrue(video.displayHandoffInputBlocked)
                XCTAssertFalse(video.ordinaryControlInputAvailable)
                try await channel.pipeline.addHandler(peer).get()
                try await channel.setOption(ChannelOptions.autoRead, value: true).get()
                if name == "pathBeforeLogin" { state.pathGeneration = UUID() }
                try await channel.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
                if name == "keyMismatch" || name == "pathBeforeLogin" {
                    try await wait("Stopped before submitting a login in " + name) { peer.ended && !video.running }
                    XCTAssertFalse(peer.receivedLogin)
                    XCTAssertTrue(udp.opened.isEmpty)
                    if name == "keyMismatch" {
                        try await wait("Screen Sharing key failure shown") {
                            (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage != nil
                        }
                        let stopped = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
                        XCTAssertEqual(stopped.stage, 122)
                        XCTAssertFalse(stopped.summary.contains("Remote Login"))
                    }
                } else {
                    try await wait("Coordinator received media setup") {
                        (video.startup.phase == .waiting && peer.configured) || peer.ended
                    }
                    XCTAssertTrue(peer.configured)
                    if let mirrorHandoff {
                        let rule = vectors.iosTransportQA.displayTransition
                        let records = try XCTUnwrap(rule.mirror["wideSignedExtended"])
                        for record in records.prefix(2) {
                            try await channel.writeAndFlush(ByteBuffer(bytes: try vectors.bytes(record.frame))).get()
                        }
                        try await wait("Protected Mirror retired") { peer.ended && udp.bothReadersReleased() }
                        XCTAssertFalse(peer.requestedDisplay || peer.receivedWake)
                        XCTAssertEqual(state.ready, 0)
                        XCTAssertFalse(viewer.session.ordinaryControlInputAvailable)
                        switch mirrorHandoff {
                        case .pathChanged:
                            state.pathGeneration = UUID()
                            try await wait("Route change stops handoff") { !video.running }
                            XCTAssertEqual(ssh.record.count("forward"), 1)
                            XCTAssertEqual(ssh.record.count("ardExchange"), 0)
                            XCTAssertEqual(state.ready, 0)
                        case .cancelRetry, .changeDuringRetry:
                            let attempts = mirrorHandoff == .cancelRetry ? 1 : 2
                            try await wait("Pending retry after greeting EOF") {
                                ssh.record.count("forward") == 1 + attempts &&
                                    (viewer.session as? CompanionVNCSession)?.awaitingMirrorGreeting == true
                            }
                            try await Task.sleep(for: .milliseconds(100))
                            if mirrorHandoff == .cancelRetry { coordinator.disconnect() }
                            else { state.pathGeneration = UUID() }
                            try await wait("Interrupted greeting stops") { !viewer.session.running }
                            XCTAssertEqual(ssh.record.count("forward"), 1 + attempts)
                            XCTAssertEqual(ssh.record.count("ardExchange"), 0)
                            XCTAssertEqual(state.ready, 0)
                        case .stop(let failure):
                            try await wait("First channel attempted") { ssh.record.count("forward") >= 2 }
                            try await wait("Terminal Mirror failure \(failure)") { state.ends > 0 && !viewer.session.running }
                            XCTAssertEqual(ssh.record.count("forward"), 2, "\(failure)")
                            XCTAssertEqual(ssh.record.count("ardExchange"), failure == .rejected ? 1 : 0)
                            XCTAssertEqual(state.ready, 0)
                        case .busy(let index):
                            let trial = rule.mirrorBusyTrials[index]
                            let picture = try XCTUnwrap(ssh.picture)
                            try await wait("Standard Mirror or exhausted greeting budget") {
                                picture.attached || state.ends > 0
                            }
                            XCTAssertEqual(ssh.record.count("forward"), 1 + trial.attempts)
                            XCTAssertEqual(picture.attached, trial.ready)
                            let minimum = rule.mirrorReleaseMS + rule.mirrorRetryMS.prefix(trial.attempts - 1).reduce(0, +)
                            XCTAssertGreaterThanOrEqual(try XCTUnwrap(peer.endedAt).duration(to: .now), .milliseconds(minimum))
                            guard trial.ready else {
                                XCTAssertEqual(ssh.record.count("ardExchange"), 0)
                                XCTAssertEqual(state.ready, 0)
                                XCTAssertFalse(viewer.session.ordinaryControlInputAvailable)
                                break
                            }
                            guard picture.attached else { throw POSIXError(.ECONNREFUSED) }
                            let catalogue = try vectors.bytes(records[0].plain).dropFirst(18)
                            try await picture.announceSource(width: 8144, height: 2134, catalogue: Data(catalogue))
                            try await picture.region(width: 8144, height: 2134, last: false)
                            try await picture.region(width: 8144, height: 2134, last: true)
                            try await wait("Standard desktop after Mirror") { state.ready == 1 && !state.samples.isEmpty }
                            checkDetails("Standard")
                            let sample = try XCTUnwrap(state.samples.first)
                            XCTAssertEqual(sample.fallback, .geometry)
                            XCTAssertGreaterThanOrEqual(try XCTUnwrap(sample.retirementMS), rule.mirrorReleaseMS)
                            XCTAssertTrue(viewer.session.ordinaryControlInputAvailable)
                            XCTAssertEqual(sample.childrenOpened, 1 + trial.attempts)
                            XCTAssertEqual(ssh.record.count("ardExchange"), 1)
                        }
                        XCTAssertEqual(ssh.record.count("auth"), 1)
                        XCTAssertEqual(ssh.record.count("virtualResize"), 0)
                        try await finish()
                        return
                    }
                    if ["silent", "cleanupDenied", "cleanupExpired", "cancelCleanup", "accessLost", "backgroundCleanup", "pathCleanup"].contains(name) {
                        // Complete the encrypted setup reply. Only UDP is silent.
                        for frame in vectors.iosTransportQA.displayTransition.before {
                            try await channel.writeAndFlush(ByteBuffer(bytes: try vectors.bytes(frame.frame))).get()
                        }
                        if phoneTrial {
                            try await wait("Trial media drain") { udp.bothReadersReleased() && !video.running }
                            XCTAssertFalse(state.checking)
                        } else {
                            try await wait("Coordinator waiting for restoration") { state.checking || !video.running }
                            XCTAssertTrue(state.checking, name)
                            XCTAssertEqual(ssh.record.count("forward"), 1)
                            if name == "cancelCleanup" { coordinator.disconnect() }
                            if name == "backgroundCleanup" {
                                await viewer.background()
                                viewer.foregrounded()
                                XCTAssertEqual(viewer.value(forKey: "starting") as? Bool, false)
                            }
                            if name == "accessLost" { state.allowed = false }
                            if name == "pathCleanup" { state.pathGeneration = UUID() }
                            state.release = name != "cleanupExpired"
                        }
                        if name == "silent" {
                            try await wait("Standard after silence") { ssh.record.count("virtualResize") == 1 }
                            XCTAssertTrue(viewer.session is CompanionVNCSession)
                        } else {
                            try await wait("Unconfirmed replacement stopped") { !video.running }
                            try await Task.sleep(for: .milliseconds(100))
                        }
                    } else {
                        let initialLayout = try initialPortrait.map { portrait in
                            let pixels = try XCTUnwrap(portrait.videoPixels)
                            return HighPerformanceLayout(id: UUID(), width: pixels[0], height: pixels[1],
                                                         scale: 2, landscape: false)
                        }
                        let fixture = PictureWindow(viewer: viewer, session: video, window: window, udp: udp,
                                                    expectedReplacement: initialLayout)
                        try await transition(interruption == .beforeSource ? "cancelBeforeSource" : "coordinatorCovered",
                                             vectors: vectors, startup: video.startup,
                                             peer: peer, tcp: tcp, window: fixture, udp: udp,
                                             replacementRecords: initialPortrait?.records, connectionIndex: priorAttempts,
                                             replayBeforePicture: phoneTrial, initialVideoDelay: initialVideoDelay)
                        if interruption == .beforeSource {
                            XCTAssertNil(video.startup.confirmedDisplay)
                            XCTAssertTrue(video.startup.coveredCapture)
                            coordinator.disconnect()
                            await video.stopDrain?.value
                            try await wait("Pending virtual request released on exit") { peer.ended }
                            XCTAssertTrue(peer.receivedWake)
                            XCTAssertEqual(peer.inputs, 0)
                            XCTAssertEqual(ssh.record.count("auth"), 1)
                            XCTAssertEqual(ssh.record.count("forward"), 1)
                            XCTAssertTrue(udp.bothReadersReleased())
                            try await finish()
                            return
                        }
                        let surface = try XCTUnwrap(video.startup.video.surface)
                        XCTAssertFalse(video.startup.committed)
                        XCTAssertFalse(viewer.controlsCopyTextAvailable())
                        XCTAssertTrue(state.intervals.isEmpty)
                        XCTAssertFalse(video.ordinaryControlInputAvailable)
                        checkDetails(nil)
                        XCTAssertFalse(state.samples.contains { $0.outcome == .highPerformance })
                        XCTAssertEqual(state.ready, name == "mirrorToVirtual" ? 1 : 0)
                        XCTAssertTrue(state.saved.isEmpty && state.verified.isEmpty)
                        XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, profile.previous)
                        let failures = vectors.iosTransportQA.decoderRuntime[name]
                        func signalDecoder(_ terminal: Bool) throws {
                            let picture = try XCTUnwrap(video.startup.pictureForTesting)
                            let codes = try XCTUnwrap(failures)
                            XCTAssertFalse(codes.isEmpty)
                            for status in codes {
                                XCTAssertEqual(picture.simulateRuntimeFailure(status), terminal, name)
                            }
                        }
                        func verifyDecoderEnd() async throws {
                            XCTAssertFalse(video.ordinaryControlInputAvailable, name)
                            XCTAssertFalse(video.tryClickX(1, y: 1, mask: 1), name)
                            try await wait("Recovery after " + name) {
                                state.ends == 1 && !video.running && peer.ended
                            }
                            XCTAssertTrue(surface.isRetired)
                            XCTAssertTrue(peer.receivedWake)
                            XCTAssertTrue(udp.bothReadersReleased())
                            XCTAssertFalse(state.checking)
                            XCTAssertEqual(peer.inputs, 0)
                            XCTAssertEqual(state.ends, 1)
                        }
                        if interruption == .revokedPicture {
                            // A receipt already queued on the main actor can precede
                            // the asynchronous termination callback.
                            try XCTUnwrap(video.startup.pictureForTesting).revoke()
                            surface.presented(1, time: 1)
                            XCTAssertFalse(video.startup.committed)
                            XCTAssertFalse(video.ordinaryControlInputAvailable)
                            XCTAssertTrue(state.saved.isEmpty && state.verified.isEmpty)
                            XCTAssertEqual(state.ready, 0)
                            try await finish()
                            return
                        } else if name == "decoderCovered" {
                            try signalDecoder(true)
                            // Do not yield between the decoder latch and a late drawable callback.
                            surface.presented(1, time: 1)
                            XCTAssertFalse(video.startup.committed)
                            try await verifyDecoderEnd()
                        } else if name == "revokeBeforePresentation" || name == "pathCovered" {
                            if name == "pathCovered" { state.pathGeneration = UUID() }
                            else { state.allowed = false }
                            surface.presented(1, time: 1)
                            try await wait("No display after " + name) { state.ends == 1 }
                            XCTAssertTrue(surface.isRetired)
                            XCTAssertFalse(video.ordinaryControlInputAvailable)
                        } else if name == "cancelCovered" || name == "backgroundCovered" {
                            if name == "backgroundCovered" {
                                await viewer.background()
                                viewer.foregrounded()
                                XCTAssertEqual(viewer.value(forKey: "starting") as? Bool, false)
                            } else { coordinator.disconnect() }
                            await video.stopDrain?.value
                            surface.presented(1, time: 1)
                            XCTAssertFalse(video.ordinaryControlInputAvailable)
                            try await wait("Covered display closed") { peer.ended }
                            XCTAssertTrue(peer.receivedWake)
                        } else {
                            if delayedFirstReceipt {
                                // A static desktop has only this one decoded picture. After
                                // layer replacement a delayed receipt still belongs to draw 3.
                                let original = surface.layer
                                try await wait("Covered layer replacement") { surface.layer !== original }
                                try await Task.sleep(for: .milliseconds(1_250))
                                XCTAssertEqual((surface.value(forKey: "drawEpoch") as? NSNumber)?.uint64Value, 3)
                                XCTAssertFalse(video.startup.committed)
                                XCTAssertFalse(video.ordinaryControlInputAvailable)
                                XCTAssertEqual(peer.inputs, 0)
                                XCTAssertEqual(state.ready, 0)
                            }
                            surface.presented(1, time: 1)
                            XCTAssertTrue(video.startup.committed)
                            XCTAssertTrue(video.ordinaryControlInputAvailable)
                            checkDetails("High Performance")
                            XCTAssertEqual(state.saved, [preset], name)
                            XCTAssertEqual(state.verified, [surface.pixelSize])
                            XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, preset)
                            if fromPortrait { XCTAssertGreaterThan(surface.pixelSize.height, surface.pixelSize.width) }
                            surface.presented(1, time: 1)
                            if let reconnect {
                                let indicator = try XCTUnwrap(viewer.value(forKey: "cursorIndicator") as? UIView)
                                XCTAssertTrue(indicator.isHidden, "A protected picture already includes the pointer")
                                let next = try PictureControlPeer(query: query, reply: reply, key: key, vectors: vectors,
                                                                  changed: false, cornerClick: reconnect.cornerClick)
                                try await virtualReconnect(name, reconnect, vectors: vectors, state: state, window: window,
                                    viewer: viewer, original: video, first: peer, second: next, tcp: tcp, ssh: ssh,
                                    phoneTrial: phoneTrial, fixture: fixture, wake: wake, liveOffer: liveOffer,
                                    foldAfterConfirmation: foldAfterConfirmation, restart: restart, stallResize: stallResize)
                                try await finish()
                                return
                            } else if let feedback {
                                try await fixture.checkFeedback(peer, vectors: vectors, trial: feedback)
                                try await wait("Second picture after rate reports") { fixture.decoded == 2 }
                                surface.presented(2, time: cadence.secondMS / 1000)
                                XCTAssertTrue(video.running && video.ordinaryControlInputAvailable)
                                XCTAssertTrue(viewer.session === video)
                                let corner = vectors.iosTransportQA.viewerInput.position
                                // The viewer's right button is mask 4. The
                                // indexed Apple record expects wire mask 2.
                                XCTAssertTrue(video.tryClickX(corner[0], y: corner[1], mask: 4))
                                try await wait("Click after adaptive feedback") { peer.inputs == 1 || peer.ended }
                                XCTAssertEqual(peer.inputs, 1)
                                XCTAssertEqual(peer.configurations, 2)
                                XCTAssertEqual(peer.displayRequests, 1)
                                XCTAssertEqual(state.ends, 0)
                                coordinator.disconnect()
                                await video.stopDrain?.value
                                try await wait("Release after feedback") { peer.ended }
                                XCTAssertTrue(peer.receivedWake)
                                XCTAssertTrue(udp.bothReadersReleased())
                                _ = try udp.ratePackets()
                                try await Task.sleep(for: .milliseconds(160))
                                XCTAssertTrue(try udp.ratePackets().isEmpty)
                            } else if name == "decoderPresented" {
                                // Enqueue a click before the decoder fails, without
                                // letting the writer reach the transport first.
                                XCTAssertTrue(video.tryClickX(1, y: 1, mask: 1))
                                try signalDecoder(true)
                                // A failure latched while live must not be
                                // reclassified by a subsequent pause.
                                video.startup.beginPause(video)
                                XCTAssertEqual(video.startup.failedReleaseCheck, .terminalDecoder)
                                try await verifyDecoderEnd()
                            } else if name == "decoderRetired" {
                                try signalDecoder(true)
                                coordinator.disconnect()
                                await video.stopDrain?.value
                                try await wait("Teardown owns release") { peer.ended }
                                XCTAssertTrue(peer.receivedWake)
                                XCTAssertEqual(state.ends, 0)
                                XCTAssertFalse(video.ordinaryControlInputAvailable)
                            } else if endings != nil || name == "pathEstablished" || name == "decoderRecoverable" {
                                if name == "decoderRecoverable" { try signalDecoder(false) }
                                if name == "pathEstablished" {
                                    state.network = .untested
                                    state.pathGeneration = nil
                                }
                                if name == "cadencePause" || name == "cadenceResume" {
                                    viewer.becameInactive()
                                    XCTAssertFalse(video.ordinaryControlInputAvailable)
                                    viewer.foregrounded()
                                }
                                if name != "cadencePause" {
                                    try fixture.sendSecondPicture(peer, vectors: vectors)
                                    try await wait("Decoded second picture") { fixture.decoded == 2 }
                                    viewer.view.isHidden = name == "cadenceHidden"
                                    surface.presented(2, time: cadence.secondMS / 1000)
                                    surface.presented(2, time: 2)
                                    viewer.view.isHidden = false
                                }
                                XCTAssertTrue(video.running)
                                XCTAssertTrue(video.ordinaryControlInputAvailable)
                            } else if reviewTrial != nil {
                                try await checkCopyText(name, vectors: vectors, fixture: fixture, peer: peer, channel: channel)
                            } else if name == "afterReady" || name == "revokePresented" {
                                if name == "afterReady" { try await channel.close().get() }
                                else {
                                    state.allowed = false
                                    XCTAssertFalse(video.tryClickX(1, y: 1, mask: 1))
                                    XCTAssertEqual(peer.inputs, 0)
                                }
                                try await wait("Protected connection ended") {
                                    state.ends == 1 && !video.running && viewer.value(forKey: "starting") as? Bool == false
                                }
                                let stopped = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
                                XCTAssertEqual(stopped.stage, 142, name)
                                XCTAssertTrue(stopped.summary.contains("after the desktop opened"), name)
                                XCTAssertTrue(surface.isRetired)
                                XCTAssertFalse(video.ordinaryControlInputAvailable)
                            } else {
                                // The coordinator advances its generation before stopping
                                // the viewer. Only the old display may release held input.
                                if name == "fresh" { try await holdInput(video, peer: peer, vectors: vectors) }
                                coordinator.disconnect()
                                await video.stopDrain?.value
                                try await wait("Released confirmed display") { peer.ended }
                                XCTAssertTrue(peer.receivedWake)
                                if name == "fresh" {
                                    XCTAssertEqual(peer.inputs, vectors.iosTransportQA.viewerRecovery.releaseInputIndices.count)
                                }
                            }
                        }
                    }
                }
            } else if name == "trackpad" {
                try await wait("Trackpad ready") { viewer.session.connected && state.ready > 0 }
                XCTAssertTrue(viewer.session.inputOnly)
                checkDetails("Standard")
                XCTAssertEqual(ssh.record.count("update"), 0)
                viewer.session.stateHandler?("Connected", viewer.session.diagnosticCounters)
            }
            if let picture = trial.picture {
                XCTAssertGreaterThan(try XCTUnwrap(state.landscape).width, 0)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    XCTAssertGreaterThan(try XCTUnwrap(state.portrait).height, 0)
                }
                let target = try await standardPicture(name, profile: picture, viewer: viewer, ssh: ssh,
                    beforeFinalRow: { if invalidateFallback { state.pathGeneration = nil } }) {
                    checkDetails(nil)
                    XCTAssertTrue(state.samples.isEmpty, name)
                    XCTAssertEqual(viewer.session.deviceLandscapeViewportPixels, state.landscape, name)
                    XCTAssertEqual(viewer.session.devicePortraitViewportPixels, state.portrait, name)
                    XCTAssertEqual(state.ready, 0, name)
                    XCTAssertTrue(state.saved.isEmpty && state.verified.isEmpty, name)
                    XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, previous, name)
                }
                if invalidateFallback {
                    try await wait("Changed path stops fallback") { state.ends == 1 && !viewer.session.running }
                    XCTAssertEqual(state.ready, 0)
                    XCTAssertFalse(viewer.session.ordinaryControlInputAvailable)
                    XCTAssertTrue(state.saved.isEmpty && state.verified.isEmpty)
                    XCTAssertEqual(ssh.record.count("forward"), 2)
                    XCTAssertEqual(ssh.record.count("pointerDown"), 0)
                    try await finish()
                    return
                }
                if name == "cancelStandard" {
                    coordinator.disconnect()
                    try await wait("Canceled partial Standard picture") { !viewer.session.running }
                    try? await ssh.picture?.region(width: target.width, height: target.height, last: true)
                    XCTAssertFalse(viewer.session.ordinaryControlInputAvailable)
                } else {
                    try await wait("Usable Standard picture in " + name) {
                        state.ready > 0 && viewer.session.ordinaryControlInputAvailable
                    }
                    XCTAssertFalse(viewer.session.displayHandoffInputBlocked)
                    try verifyStandardColors(viewer, target: target)
                    checkDetails("Standard")
                    viewer.session.stateHandler?("Connected", viewer.session.diagnosticCounters)
                    XCTAssertTrue(viewer.session.tryClickX(20, y: 20, mask: 1), name)
                    try await wait("Standard click and updates") {
                        ssh.record.count("pointerDown") > 0 && ssh.record.count("pointerUp") > 0
                            && ssh.record.count("automaticUpdatesStart") > 0
                    }
                    XCTAssertEqual(ssh.record.count("pointerDown"), 1, name)
                    XCTAssertEqual(state.saved, [preset], name)
                    XCTAssertEqual(state.verified, [CGSize(width: target.width, height: target.height)], name)
                    XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, preset, name)
                }
                XCTAssertEqual(ssh.record.count("virtualResize"), picture.resizes, name)
            }
            XCTAssertEqual(state.starts, trial.logins + priorAttempts, name)
            XCTAssertEqual(state.ready, trial.ready, name)
            XCTAssertEqual(ssh.record.count("tcp"), trial.logins + priorAttempts, name)
            XCTAssertEqual(ssh.record.count("auth"), trial.logins + priorAttempts, name)
            XCTAssertEqual(ssh.record.count("forward"), trial.children + priorAttempts, name)
            XCTAssertEqual(ssh.record.count("keyQuery"), name == "refused" ? 1 : trial.direct + priorAttempts, name)
            XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
            XCTAssertEqual(ssh.record.count("ardExchange"), trial.standard, name)
            XCTAssertEqual(tcp.accepted, trial.direct + priorAttempts, name)
            if trial.ready == 0 {
                XCTAssertTrue(state.saved.isEmpty && state.verified.isEmpty)
                XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, previous)
            }
        } catch {
            try? await finish()
            throw error
        }
        try await finish()
        try await wait("Finished measurements for " + name) { state.samples.count >= trial.logins + priorAttempts }
        XCTAssertEqual(state.samples.count, trial.logins + priorAttempts, name)
        let totals = state.samples.reduce(0) { $0 + $1.childrenOpened }
        XCTAssertEqual(totals, trial.children + priorAttempts, name)
        XCTAssertEqual(state.samples.filter { $0.outcome == .standard || $0.outcome == .highPerformance }.count,
                       trial.ready, name)
        let rule = vectors.iosTransportQA.launchMeasurement
        let sample = try XCTUnwrap(state.samples.last)
        if phoneTrial && name == "silent" {
            let ready = try XCTUnwrap(sample.offsetsMS[.udpReady])
            let fallback = try XCTUnwrap(sample.offsetsMS[.fallback])
            // UDP readiness is marked just after the deadline is armed.
            XCTAssertGreaterThanOrEqual(fallback - ready, vectors.iosTransportQA.phoneReplacement.initialMediaMilliseconds - 10)
        }
        let expected = endings?.count ?? (sample.outcome == .highPerformance ? 1 : 0)
        if expected > 0 {
            try await wait("Finished presentation measurement for " + name) { state.intervals.count >= expected }
        }
        XCTAssertEqual(state.intervals.count, expected, name)
        if let endings { XCTAssertEqual(state.intervals.map(\.end.rawValue), endings, name) }
        if reviewTrial != nil { XCTAssertEqual(state.intervals.first?.end, .review, name) }
        for summary in state.intervals {
            XCTAssertGreaterThanOrEqual(summary.callbackWindowMS, summary.callbackTailMS)
            XCTAssertEqual(summary.unpresentedBetween, 0, name)
            if name == "cadence" || name == "pathEstablished" || name == "decoderRecoverable" || feedback != nil {
                XCTAssertEqual(summary.frames, 2)
                XCTAssertEqual(summary.framesPerSecond, cadence.hostedRate)
                XCTAssertEqual(summary.gapsAtLeast250MS, 1)
                XCTAssertEqual(summary.longestGapMS, cadence.secondMS - 1000)
            } else {
                XCTAssertEqual(summary.frames, 1, name)
                XCTAssertNil(summary.framesPerSecond, name)
                XCTAssertNil(summary.longestGapMS, name)
            }
        }
        XCTAssertNil(sample.trustMS)
        if name == "retryFresh" || name == "mirrorToVirtual" {
            let previous = try XCTUnwrap(state.samples.first)
            XCTAssertEqual(previous.outcome, name == "retryFresh" ? .interrupted : .standard)
            XCTAssertEqual(previous.fallback?.rawValue, name == "retryFresh" ? rule.capability : nil)
        }
        switch sample.outcome {
        case .highPerformance:
            var stages = rule.protected
            if delayedFirstReceipt {
                stages.insert("redrawn", at: try XCTUnwrap(stages.firstIndex(of: "presented")))
            }
            try verifyStages(sample, stages)
            XCTAssertEqual(sample.route, .loopback)
            XCTAssertNil(sample.fallback)
            XCTAssertNotNil(sample.selectionToReadyMS)
        case .standard:
            XCTAssertEqual(sample.route, trial.children == 1 ? .standard : .loopback, name)
            if sample.route == .standard {
                try verifyStages(sample, rule.standard)
                XCTAssertNil(sample.fallback)
                XCTAssertNil(sample.selectionToReadyMS)
            } else {
                let boundary = name == "silent" ? "udpReady" : "referenceClosed"
                let index = try XCTUnwrap(rule.protected.firstIndex(of: boundary))
                try verifyStages(sample, Array(rule.protected[...index]) + rule.fallback)
                XCTAssertEqual(sample.fallback?.rawValue, name == "silent" ? rule.silent :
                    name == "refused" ? rule.refused : rule.capability, name)
                XCTAssertNotNil(sample.retirementMS)
                XCTAssertNotNil(sample.selectionToReadyMS)
            }
        default:
            XCTAssertNil(sample.selectionToReadyMS)
            XCTAssertNil(sample.offsetsMS[.presented])
            if name == "keyMismatch" {
                try verifyStages(sample, rule.failureAfterMismatch)
                XCTAssertEqual(sample.outcome, .protectedSetup)
                XCTAssertNil(sample.fallback)
            }
            if name == "cleanupExpired" || name == "cleanupDenied" {
                XCTAssertEqual(sample.outcome, .cleanupUnconfirmed)
                XCTAssertNil(sample.retirementMS)
            }
        }
    }

    private func verifyStages(_ sample: DesktopLaunchMetrics.Sample, _ expected: [String]) throws {
        XCTAssertEqual(Set(sample.offsetsMS.keys.map(\.rawValue)), Set(expected))
        let times = try expected.map { stage in
            try XCTUnwrap(sample.offsetsMS[try XCTUnwrap(DesktopLaunchMetrics.Stage(rawValue: stage))])
        }
        XCTAssertEqual(times, times.sorted())
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(times.first), 0)
    }

    private func standardLayout(_ preset: Int, viewport: CGSize) throws -> HighPerformanceLayout {
        var size = CompanionVNCDesktopSize()
        guard CompanionVNCDesktopSizeForDeviceViewport(Int32(preset), viewport.width, viewport.height, &size)
        else { throw PictureError.transport }
        return HighPerformanceLayout(id: UUID(), width: Int(size.width) * 2, height: Int(size.height) * 2,
            scale: 2, landscape: preset != Int(CompanionVNCDesktopPortrait))
    }

    private func standardPicture(_ name: String, profile: PictureVectors.Profile.Coordinator.Picture,
                                 viewer: CompanionVNCViewer, ssh: DesktopSSHServer,
                                 beforeFinalRow: () -> Void = {}, checkPending: () -> Void) async throws -> HighPerformanceLayout {
        let peer = try XCTUnwrap(ssh.picture)
        try await wait("Standard session in " + name) { ssh.record.count("update") > 0 }
        let session = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        let viewport = profile.preset == Int(CompanionVNCDesktopPortrait)
            ? session.devicePortraitViewportPixels : session.deviceLandscapeViewportPixels
        let target = try standardLayout(profile.preset, viewport: viewport)
        XCTAssertGreaterThan(ssh.record.count("encoding.5"), 0)
        XCTAssertEqual(ssh.record.count("initialLayoutProbe"), 1)

        func holdLastRow(_ width: Int, _ height: Int) async throws {
            try await wait("Virtual layout or stopped session in " + name) {
                if !session.running { return true }
                guard let stats = session.diagnosticCounters else { return false }
                return stats["layoutVirtual"] as? Bool == true && stats["layoutWidth"] as? Int == width
                    && stats["layoutHeight"] as? Int == height && stats["baselineExpectedPixels"] as? Int == width * height
            }
            guard session.running else { throw POSIXError(.ECONNRESET) }
            try await peer.region(width: width, height: height, last: false)
            try await wait("All but last row decoded in " + name) {
                session.diagnosticCounters["baselineReceivedPixels"] as? Int == width * (height - 1)
            }
            XCTAssertEqual(session.diagnosticCounters["baselineReady"] as? Bool, false)
            XCTAssertTrue(session.displayHandoffInputBlocked)
            XCTAssertFalse(session.ordinaryControlInputAvailable)
            XCTAssertFalse(session.tryClickX(20, y: 20, mask: 1))
            XCTAssertEqual(ssh.record.count("pointerDown"), 0)
            checkPending()
        }
        if profile.initial == .different {
            let (w, h) = ssh.serverInitSize
            try await holdLastRow(Int(w), Int(h))
            XCTAssertEqual(ssh.record.count("virtualResize"), 0)
            try await peer.region(width: Int(w), height: Int(h), last: true)
        }
        if profile.resizes == 1 {
            try await wait("Standard resize in " + name) { peer.request != nil }
            checkPending()
            var bytes = [UInt8](repeating: 0, count: Int(CompanionVNCDesktopPacketBytes))
            let points = CompanionVNCDesktopSize(width: UInt16(target.width / 2), height: UInt16(target.height / 2))
            let count = bytes.count
            XCTAssertTrue(CompanionVNCDesktopDisplayPacket(points, &bytes, count))
            XCTAssertEqual(peer.request, bytes, name)
            try await peer.configure(width: target.width, height: target.height)
        }
        try await holdLastRow(target.width, target.height)
        if profile.initial != .different { XCTAssertNil(viewer.value(forKey: "lastFramebuffer")) }
        if name != "cancelStandard" {
            beforeFinalRow()
            try await peer.region(width: target.width, height: target.height, last: true)
        }
        return target
    }

    private func verifyStandardColors(_ viewer: CompanionVNCViewer, target: HighPerformanceLayout) throws {
        let image = try XCTUnwrap((viewer.value(forKey: "lastFramebuffer") as? UIImage)?.cgImage)
        XCTAssertEqual(image.width, target.width)
        XCTAssertEqual(image.height, target.height)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let base = try XCTUnwrap(CFDataGetBytePtr(data))
        let last = image.bytesPerRow * (image.height - 1) + 4 * (image.width - 1)
        guard CFDataGetLength(data) >= last + 4 else { return XCTFail("Incomplete image") }
        XCTAssertEqual([base[0], base[1], base[2]], [180, 90, 30])
        XCTAssertEqual([base[last], base[last + 1], base[last + 2]], [30, 90, 180])
    }

    func testPhoneTrialInitialMediaDeadlineFitsControlRead() {
        let policy = DesktopProtectedLaunch.Policy.phoneTrial { nil }
        XCTAssertEqual(policy.media, .seconds(3))
        XCTAssertEqual(policy.audioLeadGrace, .seconds(5))
        XCTAssertLessThan(policy.media + policy.audioLeadGrace, policy.operation)
        XCTAssertEqual(policy.presentation, .seconds(10))
        XCTAssertEqual(policy.cleanup, .seconds(4))

        let independent = DesktopProtectedLaunch.Policy(eligibility: { nil }, replacement: .independent { true },
            setup: policy.setup, operation: policy.operation, media: policy.media,
            presentation: policy.presentation, cleanup: policy.cleanup)
        XCTAssertEqual(independent.audioLeadGrace, .zero)
    }

    func testCoveredReplacementAllowsDelayedFirstReceipt() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true, delayedFirstReceipt: true)
    }

    func testPhoneTrialKeepsHighPerformanceWhenFirstVideoArrivesLate() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let timing = vectors.iosTransportQA.phoneReplacement
        XCTAssertGreaterThan(timing.delayedVideoMilliseconds, 1500)
        XCTAssertLessThan(timing.delayedVideoMilliseconds, timing.initialMediaMilliseconds)
        try await coordinatorLaunch("fresh", vectors: vectors, phoneTrial: true,
                                    initialVideoDelay: .milliseconds(timing.delayedVideoMilliseconds))
    }

    func testPhoneTrialReplacements() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.phoneReplacement
        for name in rule.startup {
            try await coordinatorLaunch(name, vectors: vectors, phoneTrial: true)
        }
        for name in rule.returning + rule.changing {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .transition, phoneTrial: true)
        }
    }

    func testPhoneTrialVirtualResize() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        if UIDevice.current.userInterfaceIdiom == .phone {
            try await coordinatorLaunch("protectedPortrait", vectors: vectors, phoneTrial: true)
        }
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true)
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, wake: .oldPacket)
    }

    private enum ResizeStall: Sendable { case timeout, interrupted, interruptedDuringDrain, viewerExitDuringDrain, disconnectDuringDrain }
    func testExitAfterVirtualRequestBeforeReplacementSource() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        XCTAssertEqual(vectors.iosTransportQA.viewerSwitch.virtualCleanup.beforeFirstFrame,
                       ["standardVirtual", "protectedPendingSource", "protectedResizeDrain", "protectedResizeExitDrain", "protectedResize"])
        try await coordinatorLaunch("cancelCovered", vectors: vectors, interruption: .beforeSource)
    }
    func testLiveResizeMissingPictureRequiresCleanRelease() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        XCTAssertEqual(DesktopProtectedRecovery.Policy.limit, .milliseconds(vectors.iosTransportQA.liveVirtualResize.deadlineMS))
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true,
                                    foldAfterConfirmation: true, stallResize: .timeout)
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true,
                                    wake: .corrupt, stallResize: .timeout)
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, stallResize: .interrupted)
    }

    func testResizeInterruptedDuringInputDrainWakesOriginalVirtualDisplay() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, stallResize: .interruptedDuringDrain)
    }

    func testForegroundExitDuringResizeInputDrainWakesOriginalVirtualDisplay() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for path in [ResizeStall.viewerExitDuringDrain, .disconnectDuringDrain] {
            try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, stallResize: path)
        }
    }

    private enum VirtualRestart: Sendable { case listener, greeting, manual, exhausted, path, security }
    private func checkRestart(_ cases: [VirtualRestart]) async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.virtualRestart
        XCTAssertEqual(HighPerformanceStartup.VirtualResize.settle, .milliseconds(rule.settleMS))
        XCTAssertEqual(HighPerformanceStartup.VirtualResize.greetingDelays, rule.greetingRetryMS.map { .milliseconds($0) })
        for scenario in cases {
            try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, restart: scenario)
        }
    }
    func testRotationWhileScreenSharingRestarts() async throws { try await checkRestart([.listener, .greeting]) }
    func testRotationAfterKeyAndForwardingFailures() async throws { try await checkRestart([.manual]) }
    func testRotationGreetingStopsOnUncertainty() async throws { try await checkRestart([.exhausted, .path, .security]) }

    func testRotationGreetingAlreadyClosedBeforeRendererReady() async throws {
        let server = DesktopSSHServer(.rfb)
        let key = try makePublicKeyQuery()
        server.replacementGreeting = { $0 == 1 ? .empty : .normal }
        server.thirdProbe = (key.query, key.reply)
        try await server.start()
        do {
            let mac = UUID()
            let first = try await open(server, coordinatorOwnsParent: true, macID: mac)
            _ = try await ScreenSharingKeyQuery.read(first, until: .now + .seconds(5))
            let parent = first.session
            let child = try await parent.openDesktopStream()
            // Force the peer EOF to win the race with local renderer setup.
            try await wait("Screen Sharing closed before the reference check") { !child.remote.isActive }
            let owner = HighPerformanceStartup.Owner(parent: parent.id, mac: mac, attempt: UUID(), account: parent.account)
            let layout = try XCTUnwrap(HighPerformanceLayout.resolve(preset: 2, viewportPixels: .zero))
            var forwards = 0
            let start = try await HighPerformanceStartup.prepareLoopbackTest(child: child, owner: owner,
                layout: layout, make: { _, _ in throw PictureError.transport },
                resize: .init { forwards += 1 }, isCurrent: { true })
            XCTAssertEqual(start.phase, .connecting)
            XCTAssertEqual(forwards, 1)
            XCTAssertEqual(server.record.count("auth"), 1)
            XCTAssertEqual(server.record.count("keyQuery"), 1)
            XCTAssertEqual(server.record.count("unexpectedLogin"), 0)
            start.fail(.cancelled)
            await parent.close()
            try await server.close()
        } catch {
            try? await server.close()
            throw error
        }
    }

    func testConfirmedDeviceSizeSurvivesFoldDuringRelease() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone rotation shortcut") }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        try await coordinatorLaunch("protectedLandscape", vectors: vectors, phoneTrial: true, foldAfterConfirmation: true)
        // The size menu follows the same path. The fallback must inherit
        // the original viewport (2040 px), not the encoder's 2048 px.
        try await coordinatorLaunch("capabilityLandscape", vectors: vectors, foldAfterConfirmation: true)
    }

    private enum LiveOffer: String, CaseIterable {
        case repeated, fragmented, layoutAndRepeat, differentPort, differentBody, answer, corrupted, replay
    }

    func testPhoneTrialLiveOffers() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for trial in LiveOffer.allCases {
            try await coordinatorLaunch("protectedMoreSpace", vectors: vectors, phoneTrial: true, liveOffer: trial)
        }
    }

    // Unlike a wake reply, this arrives on the replacement connection
    // after it has presented the new size. The two offers in "repeat" have
    // the same payload but independent authenticated record positions.
    private func sendLiveOffer(_ trial: LiveOffer, vectors: PictureVectors, channel: Channel) async throws {
        let key = switch trial {
        case .repeated, .fragmented, .corrupted, .replay: "repeat"
        default: trial.rawValue
        }
        let records = try XCTUnwrap(vectors.iosTransportQA.displayTransition.liveOfferReplies[key])
        var frames = try records.map { try vectors.bytes($0) }
        switch trial {
        case .repeated:
            try await Task.sleep(for: .seconds(4))
        case .fragmented:
            try await channel.writeAndFlush(ByteBuffer(bytes: frames[0].prefix(5))).get()
            frames[0].removeFirst(5)
            try await Task.sleep(for: .milliseconds(25))
        case .corrupted:
            var damaged = frames[0]
            damaged[damaged.count - 1] ^= 1
            frames = [damaged]
        case .replay:
            frames = [frames[0], frames[0]]
        default: break
        }
        try await channel.writeAndFlush(ByteBuffer(bytes: frames.reduce(Data(), +))).get()
    }

    private enum WakeReply: String {
        case silent, oldPacket, layout, ports, both, fragmented, differentLayout, differentPort, answer, corrupt, truncated
    }

    func testPhoneTrialWakeReplies() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for reply: WakeReply in [.layout, .ports, .both, .fragmented, .differentLayout, .differentPort, .answer, .corrupt, .truncated] {
            try await coordinatorLaunch("protectedMoreSpace", vectors: vectors, phoneTrial: true, wake: reply)
        }
    }

    func testProtectedVirtualReconnect() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.virtualReconnect
        XCTAssertEqual(Set(cases.keys), ["protectedLargerText", "protectedMoreSpace", "untestedLandscape",
            "protectedLandscape", "protectedPortrait", "capabilityLandscape",
            "untestedPortrait", "capabilityLargerText", "differentKey", "disconnectedBeforeCommit"])
        for name in cases.keys.sorted() {
            if name.hasSuffix("Portrait") && UIDevice.current.userInterfaceIdiom != .phone { continue }
            do { try await coordinatorLaunch(name, vectors: vectors) }
            catch { XCTFail("Virtual reconnect stopped in " + name); throw error }
        }
    }

    private func virtualReconnect(_ name: String, _ trial: PictureVectors.Profile.VirtualReconnect,
                                  vectors: PictureVectors, state: LaunchState, window: UIWindow,
                                  viewer: HostedVideoViewer, original: DesktopProtectedSession,
                                  first: PictureControlPeer, second: PictureControlPeer,
                                  tcp: DesktopControlPeer, ssh: DesktopSSHServer, phoneTrial: Bool,
                                  fixture: PictureWindow, wake: WakeReply, liveOffer: LiveOffer?,
                                  foldAfterConfirmation: Bool, restart: VirtualRestart?, stallResize: ResizeStall?) async throws {
        let prior = viewer.verifiedVirtualDesktopSizePreset
        let old = try XCTUnwrap(original.startup.video.surface)
        let delayedReceipt = try XCTUnwrap(old.didPresent)
        let firstSize = old.pixelSize
        func pending() {
            XCTAssertEqual(state.saved, [prior], name)
            XCTAssertEqual(state.verified, [firstSize], name)
            XCTAssertEqual(state.ready, 1, name)
            XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, prior, name)
            XCTAssertFalse(viewer.session.ordinaryControlInputAvailable, name)
            XCTAssertFalse(viewer.session.tryClickX(1, y: 1, mask: 1), name)
            XCTAssertEqual(second.inputs, 0, name)
            XCTAssertEqual(ssh.record.count("pointerDown"), 0, name)
        }
        viewer.captureMenus = true
        defer { viewer.captureMenus = false; viewer.capturedAlert = nil }
        if let viewport = trial.viewport {
            let pixels = CGSize(width: viewport[0], height: viewport[1])
            if trial.preset == Int(CompanionVNCDesktopPortrait) { viewer.testPortraitViewport = pixels }
            else { viewer.testLandscapeViewport = pixels }
        }
        let modes = try XCTUnwrap(viewer.testDisplaySections().first?["items"] as? [[String: Any]])
        let picker = try XCTUnwrap(modes.first { $0["kind"] as? String == "desktopSizeMenu" })
        let rows = try XCTUnwrap(picker["choices"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first { $0["preset"] as? Int == trial.preset })
        let pixels = row["resizePixels"] as? NSValue
        if let expected = trial.videoPixels {
            XCTAssertEqual(pixels?.cgSizeValue, CGSize(width: expected[0], height: expected[1]))
        }
        if phoneTrial && prior == Int(CompanionVNCDesktopPortrait) {
            // Return through the rotation shortcut. Orientation alone must
            // neither release the active desktop nor start a new login.
            viewer.testOrientationPreset = trial.preset
            viewer.testRefreshRotation()
            let button = try XCTUnwrap(viewer.value(forKey: "desktopRotationButton") as? UIButton)
            XCTAssertFalse(button.isHidden)
            button.sendActions(for: .touchUpInside)
            XCTAssertEqual(viewer.capturedAlert?.preferredStyle, .actionSheet)
            XCTAssertEqual(state.starts, 1)
            XCTAssertFalse(old.isRetired)
        } else {
            if foldAfterConfirmation {
                // A screen change *before* acceptance still invalidates the prompt.
                XCTAssertFalse(viewer.testSize(trial.preset, pixels: pixels))
                let stale = try XCTUnwrap(viewer.value(forKey: "displayConfirmation"))
                let originalViewport = viewer.testLandscapeViewport
                viewer.testLandscapeViewport = CGSize(width: 1600, height: 800)
                XCTAssertFalse(viewer.testAccept(stale))
                XCTAssertFalse(old.isRetired)
                XCTAssertEqual(state.starts, 1)
                viewer.testLandscapeViewport = originalViewport
            }
            XCTAssertFalse(viewer.testSize(trial.preset, pixels: pixels))
        }
        let confirmation = try XCTUnwrap(viewer.capturedAlert?.message)
        XCTAssertTrue(confirmation.contains(try XCTUnwrap(row["title"] as? String)))
        XCTAssertTrue(confirmation.contains(" px)"))
        XCTAssertEqual(viewer.capturedAlert?.actions.last?.title, phoneTrial ? "Switch Display" : "Switch & Reconnect")
        let liveRule = vectors.iosTransportQA.liveVirtualResize
        if stallResize != nil {
            XCTAssertEqual(original.startup.confirmedDisplay?.generation, liveRule.firstVirtualGeneration)
            original.recoveryPolicy?.testBudget = .milliseconds(vectors.iosTransportQA.viewerRecovery.shortBudgetMilliseconds)
        } else if phoneTrial {
            // Keep exercising the preflight fallback with an unavailable renderer.
            original.startup.video.makeRenderer = { _ in nil }
        }
        XCTAssertTrue(viewer.testAccept(try XCTUnwrap(viewer.value(forKey: "displayConfirmation"))))
        if stallResize == .viewerExitDuringDrain || stallResize == .disconnectDuringDrain {
            XCTAssertEqual(original.startup.phase, .active)
            // Intentional exit before the queued resize task gets a turn.
            if stallResize == .viewerExitDuringDrain { viewer.stop() }
            viewer.disconnectHandler?()
            let drain = try XCTUnwrap(original.stopDrain)
            await drain.value
            try await wait("Foreground exit releases the original display") { first.ended }
            XCTAssertTrue(first.receivedWake)
            XCTAssertEqual(first.displayRequests, 1)
            XCTAssertEqual(state.starts, 1)
            XCTAssertEqual(ssh.record.count("auth"), 1)
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            XCTAssertFalse(original.tryClickX(1, y: 1, mask: 1))
            XCTAssertEqual(second.inputs, 0)
            return
        }
        if stallResize == .interruptedDuringDrain {
            // No await between acceptance and interruption. The display
            // request task cannot yet have replaced the active layout.
            XCTAssertEqual(original.startup.phase, .active)
            original.suspendInputForInterruption()
            original.resumeInputAfterInterruption()
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            try await wait("Release before the replacement request") { first.ended && state.ends > 0 }
            XCTAssertTrue(first.receivedWake)
            XCTAssertEqual(first.displayRequests, 1)
            XCTAssertEqual(state.starts, 1)
            XCTAssertEqual(ssh.record.count("auth"), 1)
            XCTAssertNil(viewer.value(forKey: "resizePreview"))
            pending()
            return
        }
        if stallResize != nil {
            // The peer decrypts the live display request, but withholds the new source.
            try await wait("Protected resize on the original channel") { first.displayRequests > 1 || first.ended }
            XCTAssertEqual(first.displayRequests, 1 + liveRule.maxConcurrentRequests)
            XCTAssertTrue(old.isRetired && viewer.session === original)
            XCTAssertFalse(first.receivedWake)
            XCTAssertNotNil(viewer.value(forKey: "resizePreview"))
            XCTAssertFalse(original.videoChangeAvailable)
            delayedReceipt(old, 2, 2)
            pending()
            if stallResize == .interrupted {
                original.suspendInputForInterruption()
                original.resumeInputAfterInterruption()
                try await wait("An interrupted change cannot resume") { first.ended && state.ends > 0 }
                XCTAssertTrue(first.receivedWake)
                XCTAssertEqual(state.starts, 1)
                XCTAssertEqual(ssh.record.count("auth"), 1)
                XCTAssertNil(viewer.value(forKey: "resizePreview"))
                pending()
                return
            }
        }
        if foldAfterConfirmation {
            // The outer screen takes over while the Mac is releasing the old desktop.
            XCTAssertEqual(state.starts, 1)
            viewer.testLandscapeViewport = CGSize(width: 1600, height: 800)
            viewer.testOrientationPreset = Int(CompanionVNCDesktopPortrait)
            viewer.testRefreshRotation()
        }
        if wake != .silent {
            try await wait("Waiting for the protected wake") { first.receivedWake || first.ended }
            XCTAssertTrue(first.receivedWake)
            if wake == .oldPacket {
                try fixture.udp.send(try XCTUnwrap(fixture.coveredPacket), port: 5901)
            } else {
                let key = [.fragmented, .corrupt, .truncated].contains(wake) ? "layout" : wake.rawValue
                let frames = try XCTUnwrap(vectors.iosTransportQA.displayTransition.wakeReplies[key])
                var bytes = try frames.reduce(into: Data()) { $0.append(try vectors.bytes($1)) }
                let channel = try await tcp.connection()
                if wake == .fragmented {
                    try await channel.writeAndFlush(ByteBuffer(bytes: bytes.prefix(5))).get()
                    try await Task.sleep(for: .milliseconds(25))
                    bytes.removeFirst(5)
                }
                if wake == .corrupt { bytes[bytes.count - 1] ^= 1 }
                if wake == .truncated { bytes.removeLast() }
                try await channel.writeAndFlush(ByteBuffer(bytes: bytes)).get()
            }
        }
        if [.oldPacket, .differentLayout, .differentPort, .answer, .corrupt, .truncated].contains(wake) {
            try await wait("A new rejection during release prevents restart") {
                first.ended && (state.ends > 0 || state.starts > 1)
            }
            let expectedStage: Int = switch wake {
            case .oldPacket: 132
            case .differentLayout: 136
            case .differentPort, .answer: 137
            case .corrupt: 138
            case .truncated: 139
            default: 0
            }
            XCTAssertEqual(original.videoChangeFailureStage, expectedStage, wake.rawValue)
            XCTAssertEqual(state.starts, 1)
            XCTAssertEqual(ssh.record.count("auth"), 1)
            XCTAssertEqual(tcp.accepted, 1)
            XCTAssertTrue(fixture.udp.bothReadersReleased())
            pending()
            return
        }
        if phoneTrial {
            try await wait("Phone resize ended or restarted in " + name) {
                first.ended && (state.starts == 2 || state.ends > 0)
            }
            XCTAssertFalse(state.checking)
            XCTAssertEqual(first.displayRequests, stallResize != nil ? 2 : 1)
            XCTAssertEqual(first.configurations, 2)
            XCTAssertNil(viewer.value(forKey: "resizePreview"))
            guard state.starts == 1 + liveRule.verifiedReconnectLimit else {
                let snapshot = viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot
                return XCTFail("Wake \(wake.rawValue) stopped at stage \(snapshot?.stage ?? original.videoChangeFailureStage) in " + name)
            }
        } else {
            try await wait("Protected display released in " + name) { state.checking && first.ended }
            XCTAssertEqual(state.starts, 1)
            XCTAssertEqual(ssh.record.count("auth"), 1)
            XCTAssertEqual(tcp.accepted, 1)
            pending()
            // Eligibility changes during retirement affect the new connection.
            state.testedDevice = trial.result != .standard
            state.release = true
        }
        XCTAssertTrue(old.isRetired && first.receivedWake)
        try await wait("Confirmed virtual restart in " + name) { state.starts == 2 }
        XCTAssertEqual(viewer.mirrorRetirementDelay, 0)
        XCTAssertFalse(viewer.session === original)
        delayedReceipt(old, 2, 2)
        pending()
        let viewport = try XCTUnwrap(trial.preset == Int(CompanionVNCDesktopPortrait) ? state.portrait : state.landscape)
        let standard = trial.result == .standard || trial.result == .fallback
        let layout = try standard ? standardLayout(trial.preset, viewport: viewport)
            : XCTUnwrap(HighPerformanceLayout.resolve(preset: trial.preset, viewportPixels: viewport))
        let target = CGSize(width: layout.width, height: layout.height)
        XCTAssertNotEqual(target, firstSize)
        if let original = trial.viewport, let adapted = trial.videoPixels {
            XCTAssertEqual(viewport, CGSize(width: original[0], height: original[1]))
            XCTAssertEqual([layout.width, layout.height], standard ? original : adapted)
        }
        let success = standard || trial.result == .protected
        let rule = vectors.iosTransportQA.virtualRestart
        let explicitRetries = restart == .manual ? rule.manualRetryStages.count : 0
        let extraChannels = restart == .greeting ? rule.greetingRetryMS.count : restart == .manual ? 1 : 0
        if let restart {
            let button = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
            func stopped() -> Bool {
                viewer.value(forKey: "starting") as? Bool == false && !viewer.session.running
            }
            if restart == .manual {
                for (index, stage) in rule.manualRetryStages.enumerated() {
                    try await wait("Reconnect after interrupted resize") { stopped() }
                    try assertRetry(viewer, stage: stage)
                    XCTAssertEqual(ssh.record.count("forward"), index + 2)
                    XCTAssertEqual(ssh.record.count("keyQuery"), 1)
                    XCTAssertEqual(tcp.accepted, 1)
                    XCTAssertEqual(state.ready, 1)
                    XCTAssertEqual(button.currentTitle, "Reconnect")
                    XCTAssertTrue(button.isEnabled)
                    button.sendActions(for: .touchUpInside)
                    XCTAssertEqual(state.starts, index + 3)
                }
            }
            if restart == .path {
                try await wait("Replacement greeting received") { ssh.record.count("versionOnly") == 1 }
                state.pathGeneration = UUID()
            }
            try await wait("Rotation completed or stopped in " + String(describing: restart)) { stopped() || tcp.accepted == 2 }
            if [.exhausted, .path, .security].contains(restart) {
                try assertRetry(viewer, stage: restart == .path ? 113 : 122)
                XCTAssertEqual(ssh.record.count("auth"), 2)
                XCTAssertEqual(ssh.record.count("forward"), restart == .exhausted ? 2 + rule.greetingRetryMS.count : 2)
                XCTAssertEqual(ssh.record.count("keyQuery"), 1)
                XCTAssertEqual(tcp.accepted, 1)
                XCTAssertEqual(state.ready, 1)
                XCTAssertEqual(state.saved, [prior])
                return
            }
            guard !stopped() else {
                let stage = (viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)?.stage ?? -1
                return XCTFail("Rotation stopped at stage " + String(stage) + " for " + String(describing: restart))
            }
        }
        if standard {
            let profile = PictureVectors.Profile.Coordinator.Picture(preset: trial.preset, resizes: 1, initial: .physical)
            _ = try await standardPicture(name, profile: profile, viewer: viewer, ssh: ssh, checkPending: pending)
            try await wait("Complete Standard replacement in " + name) {
                state.ready == 2 && viewer.session.ordinaryControlInputAvailable
            }
            try verifyStandardColors(viewer, target: layout)
            XCTAssertEqual(ssh.record.count("virtualResize"), 1, name)
        } else {
            let channel = try await tcp.connection(index: 1)
            let current = try XCTUnwrap(viewer.session as? DesktopProtectedSession)
            XCTAssertNotEqual(current.startup.owner.attempt, original.startup.owner.attempt)
            XCTAssertEqual(current.startup.layout.width, layout.width)
            XCTAssertEqual(current.startup.layout.height, layout.height)
            try await channel.pipeline.addHandler(second).get()
            try await channel.setOption(ChannelOptions.autoRead, value: true).get()
            try await channel.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
            if trial.result == .keyMismatch {
                try await wait("Changed replacement key rejected") { second.ended && !current.running }
                XCTAssertFalse(second.receivedLogin)
                XCTAssertTrue(state.replacement.opened.isEmpty)
            } else {
                try await wait("Replacement setup in " + name) {
                    (current.startup.phase == .waiting && second.configured) || second.ended
                }
                XCTAssertTrue(second.configured)
                let fixture = PictureWindow(viewer: viewer, session: current, window: window,
                                            udp: state.replacement, expectedReplacement: layout)
                try await transition("coordinatorCovered", vectors: vectors, startup: current.startup,
                    peer: second, tcp: tcp, window: fixture, udp: state.replacement,
                    replacementRecords: try XCTUnwrap(trial.records))
                let surface = try XCTUnwrap(current.startup.video.surface)
                XCTAssertEqual(surface.pixelSize, target)
                XCTAssertFalse(surface === old)
                XCTAssertNotEqual(current.startup.layout.id, original.startup.layout.id)
                delayedReceipt(old, 3, 3)
                pending()
                if trial.result == .lostControl {
                    try await channel.close().get()
                    try await wait("Lost control before the new picture") { surface.isRetired && !current.running }
                }
                surface.presented(1, time: 4)
                if success {
                    XCTAssertTrue(current.startup.committed && current.ordinaryControlInputAvailable)
                    XCTAssertEqual(second.displayRequests, 1)
                    if let liveOffer {
                        let configurations = second.configurations
                        let decoder = try XCTUnwrap(current.startup.pictureForTesting)
                        XCTAssertEqual(current.cursor.bytes, 0)
                        try await sendLiveOffer(liveOffer, vectors: vectors, channel: channel)
                        switch liveOffer {
                        case .repeated, .fragmented, .layoutAndRepeat:
                            // The trailing cursor must pass through the same authenticated
                            // control stream before the next UDP picture counts.
                            try await wait("Cursor after repeated announcement") {
                                current.cursor.bytes > 0 || second.ended
                            }
                            guard current.connected, !second.ended else {
                                let detail = viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot
                                return XCTFail("A live \(liveOffer) offer stopped the desktop at stage \(detail?.stage ?? 0)")
                            }
                            try fixture.sendSecondPicture(second, vectors: vectors)
                            try await wait("Picture after port announcement") { fixture.decoded == 2 || second.ended }
                            XCTAssertEqual(fixture.decoded, 2)
                            surface.presented(2, time: 5)
                            XCTAssertEqual(surface.presentedCount, 2)
                            XCTAssertTrue(current.startup.pictureForTesting === decoder)
                            XCTAssertTrue(viewer.session === current && current.ordinaryControlInputAvailable)
                        default:
                            try await wait("Invalid live offer stopped the stream") {
                                second.ended && !current.running && surface.isRetired
                            }
                            XCTAssertFalse(viewer.session.ordinaryControlInputAvailable)
                            XCTAssertEqual(second.inputs, 0)
                            let stopped = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
                            XCTAssertEqual(stopped.stage, 142)
                        }
                        XCTAssertEqual(second.configurations, configurations)
                        XCTAssertEqual(second.displayRequests, 1)
                        XCTAssertEqual(state.ready, 2)
                        XCTAssertEqual(state.starts, 2)
                        XCTAssertEqual(state.saved, [prior, trial.preset])
                        XCTAssertEqual(ssh.record.count("forward"), trial.children)
                        XCTAssertEqual(ssh.record.count("ardExchange"), 0)
                        if second.ended { return }
                    }
                    if phoneTrial && name == "protectedPortrait" {
                        // A quiet desktop need not produce an incoming TCP control
                        // record after the new picture. Keep the real phone policy
                        // past its read budget before testing the next input.
                        try await Task.sleep(for: .seconds(11))
                        XCTAssertFalse(second.ended, "A quiet portrait session lost its control stream")
                        XCTAssertTrue(current.connected && current.ordinaryControlInputAvailable)
                        XCTAssertTrue(viewer.session === current && !surface.isRetired)
                    }
                }
            }
        }
        if success {
            XCTAssertEqual(state.ready, 2, name)
            XCTAssertEqual(state.saved, [prior, trial.preset], name)
            XCTAssertEqual(state.verified, [firstSize, target], name)
            XCTAssertEqual(viewer.verifiedVirtualDesktopSizePreset, trial.preset, name)
            XCTAssertFalse(viewer.session.displayHandoffInputBlocked, name)
            let x = layout.width - 1, y = layout.height - 1
            if !standard {
                XCTAssertNotNil(trial.cornerClick)
                XCTAssertFalse(viewer.session.tryClickX(x + 1, y: y, mask: 1))
                XCTAssertFalse(viewer.session.tryClickX(x, y: y + 1, mask: 1))
            }
            XCTAssertTrue(viewer.session.tryClickX(x, y: y, mask: 1), name)
            if standard {
                try await wait("Standard corner press and release in " + name) { ssh.record.count("cornerUp") > 0 }
                XCTAssertEqual(ssh.record.count("cornerDown"), 1, name)
                XCTAssertEqual(ssh.record.count("cornerUp"), 1, name)
            } else {
                try await wait("Protected corner press and release in " + name) { second.inputs > 0 || second.ended }
                XCTAssertEqual(second.inputs, 1, name)
            }
        } else {
            try await wait("Failed size restored in " + name) {
                viewer.restoredDesktopSizePreset == prior && viewer.value(forKey: "starting") as? Bool == false
            }
            pending()
        }
        try await wait("All startup outcomes in " + name) { state.samples.count == 2 + explicitRetries }
        XCTAssertEqual(first.inputs, 0, name)
        XCTAssertEqual(state.samples.first?.outcome, .highPerformance)
        let sample = try XCTUnwrap(state.samples.last)
        XCTAssertEqual(sample.childrenOpened, trial.children - 1 + extraChannels)
        XCTAssertEqual(sample.fallback?.rawValue, trial.result == .fallback ? vectors.iosTransportQA.launchMeasurement.capability : nil)
        if success {
            XCTAssertEqual(sample.outcome, standard ? .standard : .highPerformance)
        } else {
            XCTAssertNil(sample.offsetsMS[.presented])
            XCTAssertNil(sample.selectionToReadyMS)
        }
        XCTAssertEqual(state.starts, 2 + explicitRetries, name)
        XCTAssertEqual(ssh.record.count("auth"), 2 + explicitRetries, name)
        XCTAssertEqual(ssh.record.count("forward"), trial.children + explicitRetries + extraChannels, name)
        XCTAssertEqual(ssh.record.count("keyQuery"), standard ? 1 : 2, name)
        XCTAssertEqual(ssh.record.count("ardExchange"), standard ? 1 : 0, name)
        XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
        XCTAssertEqual(tcp.accepted, standard ? 1 : 2, name)
    }

    private typealias VirtualRelease = PictureVectors.Profile.ViewerSwitch.Release

    func testVirtualReleaseUsesOnlyPresentedSourceForMirror() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.viewerSwitch.virtualRelease
        XCTAssertEqual(cases.count, 8)
        for trial in cases {
            let allowed = trial.target == "switchMirror" &&
                (trial.replay == .beforeSource || trial.replay == .expiredVideo)
            XCTAssertEqual(trial.stage, allowed ? 0 : 132)
            try await checkProtectedStartup(trial.target, vectors: vectors, exercise: .transition,
                                            phoneTrial: true, releaseTrial: trial)
        }
    }

    func testProtectedViewerSwitchWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.viewerSwitch
        let trialOnly = Set(["switchTrackpadCancelled", "switchTrackpadInterrupted"])
        XCTAssertTrue(trialOnly.isSubset(of: vectors.iosTransportQA.phoneReplacement.changing))
        XCTAssertEqual(Set(rule.cases.keys).subtracting(trialOnly), ["switchMirror", "switchTrackpad", "switchLargerText",
            "switchMoreSpace", "switchLandscape", "switchCancel", "switchInactive", "switchOwner",
            "switchTransfer", "switchStaleSize", "switchDenied", "switchCleanup", "switchRevoked",
            "switchInterrupted", "switchPortrait", "switchTimeout", "switchTransferDuringCleanup"])
        for name in rule.cases.keys.sorted() where !trialOnly.contains(name) {
            if name == "switchPortrait" && UIDevice.current.userInterfaceIdiom != .phone { continue }
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .transition) }
            catch { XCTFail("Display change stopped in " + name); throw error }
        }
    }

    private enum Interruption { case exitWithHeldInput, inputFailure, inputFailureWithTransfer, backgroundDuringSwitch, backgroundInPlaceholder }

    func testProtectedExitAndInterruptedWritesAndSwitch() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for scenario in [Interruption.exitWithHeldInput, .inputFailure, .inputFailureWithTransfer, .backgroundDuringSwitch, .backgroundInPlaceholder] {
            try await checkProtectedStartup("switchLargerText", vectors: vectors, exercise: .transition,
                                            phoneTrial: true, interruption: scenario)
        }
    }

    private func holdInput(_ session: DesktopProtectedSession, peer: PictureControlPeer, vectors: PictureVectors) async throws {
        let input = vectors.iosTransportQA.viewerInput
        let x = try XCTUnwrap(input.position.first), y = try XCTUnwrap(input.position.last)
        session.pointerX(x, y: y, mask: 0)
        session.key(input.option, down: true)
        session.pointerX(x, y: y, mask: 1)
        try await wait("Held input") { peer.inputs == 3 }
    }

    private func assertRetry(_ viewer: CompanionVNCViewer, stage: Int) throws {
        let snapshot = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
        XCTAssertEqual(snapshot.stage, stage)
        XCTAssertFalse(viewer.session.running)
        XCTAssertEqual(viewer.value(forKey: "starting") as? Bool, false)
        XCTAssertEqual((viewer.value(forKey: "login") as? UIView)?.isHidden, false)
    }

    private func displaySwitch(_ name: String, vectors: PictureVectors, peer: PictureControlPeer,
                               tcp: DesktopControlPeer, window: PictureWindow, phoneTrial: Bool,
                               interruption: Interruption?, releaseTrial: VirtualRelease?) async throws {
        let profile = vectors.iosTransportQA.viewerSwitch
        let trial = try XCTUnwrap(profile.cases[name])
        let viewer = window.viewer
        let old = window.startup
        let original = try XCTUnwrap(window.session as? DesktopProtectedSession)
        let login = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
        login.edit(username: "synthetic", password: "synthetic-only", remember: false)
        _ = login.beginLogin()
        viewer.restoredDesktopSizePreset = profile.currentPreset
        viewer.verifiedVirtualDesktopSizePreset = profile.currentPreset
        XCTAssertNil(original.desktopDisplayLayout)
        XCTAssertFalse(original.videoChangeAvailable)
        let expiredCases: [VirtualRelease.Timing] = [.expiredVideo, .expiredBadTag, .expiredDuringWake]
        let expired = releaseTrial.map { expiredCases.contains($0.replay) } ?? false
        if expired { window.reserveExpiredVideoProbe() }
        try await transition("returnFirst", vectors: vectors, startup: old,
                             peer: peer, tcp: tcp, window: window, udp: window.udp,
                             replayBeforePicture: releaseTrial != nil && !expired)
        XCTAssertTrue(original.ordinaryControlInputAvailable)
        XCTAssertEqual(original.desktopDisplayLayout?["virtual"] as? Bool, true)
        XCTAssertFalse(original.desktopSizeAvailable)
        XCTAssertFalse(original.videoChangeAvailable)
        @MainActor final class Gate {
            var access = true, files = true, waiting = false, release = false
            var ends = 0, starts = 0, writes = 0
        }
        let gate = Gate()
        gate.files = name != "switchTransfer" && name != "switchTransferDuringCleanup"
        let path = UUID()
        var policy = DesktopProtectedRecovery.Policy(ownsConnection: { true }, eligibility: {
            guard gate.access else { return nil }
            return .init(enabled: true, desktop: .virtual, network: .validatedLAN,
                         testedDevice: true, decoderAvailable: true, pathGeneration: path)
        }, replacement: .independent { [weak old, weak window] in
            guard let old, let window else { return false }
            XCTAssertTrue(old.video.drained, name)
            XCTAssertTrue(window.udp.bothReadersReleased(), name)
            XCTAssertTrue(peer.receivedWake, name)
            gate.waiting = true
            do { while !gate.release { try await Task.sleep(for: .milliseconds(10)) } }
            catch { return false }
            return name != "switchCleanup"
        })
        if name == "switchTimeout" || interruption == .backgroundInPlaceholder {
            policy.testBudget = .milliseconds(vectors.iosTransportQA.viewerRecovery.shortBudgetMilliseconds)
        }
        if phoneTrial {
            let trial = DesktopProtectedLaunch.Policy.phoneTrial(eligibility: policy.eligibility)
            let budget = policy.testBudget
            policy = .init(ownsConnection: policy.ownsConnection, eligibility: trial.eligibility,
                           replacement: trial.replacement)
            policy.testBudget = budget
        }
        original.recoveryPolicy = policy
        if interruption == .exitWithHeldInput {
            try await holdInput(original, peer: peer, vectors: vectors)
            viewer.stop()
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            await original.stopDrain?.value
            try await wait("Closed after release") { peer.ended }
            XCTAssertEqual(peer.inputs, vectors.iosTransportQA.viewerRecovery.releaseInputIndices.count)
            return
        }
        if interruption == .inputFailure || interruption == .inputFailureWithTransfer {
            gate.files = interruption == .inputFailureWithTransfer
            viewer.filesTransferActiveHandler = { gate.files }
            defer { viewer.filesTransferActiveHandler = nil }
            original.observePresentedEnd()
            viewer.disconnectHandler = { gate.ends += 1 }
            defer { viewer.disconnectHandler = nil }
            XCTAssertTrue(original.tryClickX(5, y: 7, mask: 1))
            original.videoSurface?.layer.removeFromSuperlayer()
            await original.joinInput()
            await original.stopDrain?.value
            if gate.files {
                try await wait("Media ended while Files is active") { viewer.value(forKey: "deferredDisplayFailure") != nil || gate.ends != 0 }
                XCTAssertEqual(gate.ends, 0)
                viewer.finishDeferredDisplayFailureAfterFiles()
                XCTAssertEqual(gate.ends, 0)
                gate.files = false
                viewer.finishDeferredDisplayFailureAfterFiles()
            }
            try await wait("Writer reports unexpected end") { gate.ends == 1 }
            try assertRetry(viewer, stage: 142)
            return
        }
        viewer.captureMenus = true
        viewer.filesTransferActiveHandler = { gate.files }
        viewer.desktopSizeSelectionHandler = { _ in gate.writes += 1 }
        viewer.desktopSizeVerifiedHandler = { _, _ in gate.writes += 1 }
        viewer.disconnectHandler = { gate.ends += 1 }
        viewer.connectHandler = { user, password, remember in
            XCTAssertTrue(user == "synthetic" && password == "synthetic-only" && !remember)
            XCTAssertFalse(Task.isCancelled, name)
            XCTAssertEqual(gate.ends, 1, name)
            XCTAssertTrue(gate.release && gate.access && peer.receivedWake && old.video.drained, name)
            XCTAssertFalse(original.running)
            XCTAssertEqual(viewer.switchingProtectedDisplayMode, trial.preset == 0, name)
            gate.starts += 1
        }
        defer {
            viewer.captureMenus = false
            viewer.capturedAlert = nil
            viewer.filesTransferActiveHandler = nil
            viewer.desktopSizeSelectionHandler = nil
            viewer.desktopSizeVerifiedHandler = nil
            viewer.disconnectHandler = nil
            viewer.connectHandler = nil
        }
        let modes = try XCTUnwrap(viewer.testDisplaySections().first?["items"] as? [[String: Any]])
        XCTAssertEqual(modes.compactMap { $0["kind"] as? String }, ["virtualDisplay", "desktopSizeMenu", "mirrorDisplay"])
        XCTAssertEqual(modes.first?["selected"] as? Bool, true)
        XCTAssertTrue(modes.allSatisfy { $0["disabled"] as? Bool == false }, name)
        let rows = try XCTUnwrap(modes[1]["choices"] as? [[String: Any]])
        let choices = profile.sizes.filter { $0 < 5 || UIDevice.current.userInterfaceIdiom == .phone }
        XCTAssertEqual(rows.compactMap { $0["preset"] as? Int }, choices, name)
        if name == "switchCancel" {
            original.localPointerInteractionActive = true
            XCTAssertNil(viewer.testMirror(0))
            original.localPointerInteractionActive = false
            XCTAssertTrue(viewer.testSize(profile.currentPreset, pixels: nil))
            XCTAssertTrue(original.ordinaryControlInputAvailable)
            XCTAssertGreaterThan(gate.writes, 0)
            XCTAssertNil(viewer.capturedAlert)
            gate.writes = 0
        }
        switch trial.preset {
        case -1:
            viewer.inputOnly = true
            XCTAssertFalse(viewer.inputOnly)
        case 0: viewer.capturedAlert = viewer.testMirror(0)
        default:
            let row = try XCTUnwrap(rows.first { $0["preset"] as? Int == trial.preset })
            let pixels = row["resizePixels"] as? NSValue
            if name == "switchStaleSize" {
                var stale = try XCTUnwrap(pixels).cgSizeValue
                stale.width += 8
                viewer.capturedAlert = viewer.testSizeConfirmation(trial.preset, pixels: stale, rotation: false)
            } else {
                XCTAssertFalse(viewer.testSize(trial.preset, pixels: pixels))
            }
        }
        let alert = try XCTUnwrap(viewer.capturedAlert, name)
        let live = phoneTrial && trial.preset > 0
        XCTAssertEqual(alert.actions.compactMap { $0.title }, ["Cancel", live ? "Switch Display" : "Switch & Reconnect"])
        let warning = live ? "Reconnecting will stop file transfers" : "File transfers using this connection will stop"
        XCTAssertEqual(alert.message?.contains(warning), gate.files, name)
        let change = try XCTUnwrap(viewer.value(forKey: "displayConfirmation"))
        switch name {
        case "switchCancel": viewer.testCancel()
        case "switchInactive": viewer.becameInactive(); viewer.foregrounded()
        case "switchOwner": viewer.prepareConnection(with: SurfaceSession())
        case "switchTransfer": gate.files = true
        case "switchDenied": gate.access = false
        default: break
        }
        if expired {
            var packet = try peer.packet(source: vectors.iosTransportQA.displayTransition.source,
                timestamp: vectors.videoDelivery.timestamp, sequence: 2, nal: Data([2, 1, 0xd0, 0x80]), last: true)
            if releaseTrial?.replay == .expiredBadTag { packet[packet.count - 1] ^= 1 }
            window.coveredPacket = packet
        }
        if releaseTrial?.replay == .afterSource || releaseTrial?.replay == .expiredVideo ||
            releaseTrial?.replay == .expiredBadTag {
            try window.udp.send(try XCTUnwrap(window.coveredPacket), port: 5901)
            try await Task.sleep(for: .milliseconds(80))
        }
        XCTAssertEqual(viewer.testAccept(change), trial.accepted, name)
        XCTAssertFalse(viewer.testAccept(change))
        if let releaseTrial, releaseTrial.stage != 0 {
            gate.release = true
            if releaseTrial.replay == .duringWake || releaseTrial.replay == .expiredDuringWake {
                try await wait("Protected wake before late rejection") { peer.receivedWake || peer.ended }
                XCTAssertTrue(peer.receivedWake)
                try window.udp.send(try XCTUnwrap(window.coveredPacket), port: 5901)
            }
            try await wait("Rejected media stops the switch") { peer.ended && gate.ends > 0 }
            try assertRetry(viewer, stage: releaseTrial.stage)
            XCTAssertEqual(gate.starts + gate.writes, 0)
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            XCTAssertTrue(old.video.drained && window.udp.bothReadersReleased())
            return
        }
        if interruption == .backgroundDuringSwitch {
            viewer.captureMenus = false
            await viewer.background()
            _ = await original.backgroundDrain?.value
            viewer.foregrounded()
            try assertRetry(viewer, stage: 123)
            XCTAssertEqual(gate.starts + gate.writes, 0)
            XCTAssertEqual(gate.ends, 1)
            await original.stopDrain?.value
            return
        }
        if trial.accepted && phoneTrial {
            gate.release = true
            if trial.preset == -1 {
                try await wait("Trackpad physical screen check") {
                    viewer.capturedAlert?.actions.last?.title == "Screen Is On" || gate.ends > 0
                }
                XCTAssertEqual(gate.starts + gate.ends, 0)
                XCTAssertTrue(peer.receivedWake && old.video.drained && window.udp.bothReadersReleased())
                XCTAssertFalse(original.ordinaryControlInputAvailable)
                let prompt = try XCTUnwrap(viewer.value(forKey: "displayConfirmation"))
                switch name {
                case "switchTrackpadCancelled": viewer.testCancel()
                case "switchTrackpadInterrupted": viewer.becameInactive(); viewer.foregrounded()
                default: XCTAssertTrue(viewer.testAccept(prompt))
                }
                XCTAssertFalse(viewer.testAccept(prompt))
            }
            try await wait("Staged change finished") { gate.ends > 0 }
            if interruption == .backgroundInPlaceholder {
                XCTAssertEqual(gate.starts, 1)
                viewer.prepareConnection(with: CompanionVNCSession())
                await viewer.background()
                viewer.foregrounded()
                try assertRetry(viewer, stage: 123)
                XCTAssertEqual(gate.starts, 1)
                XCTAssertEqual(gate.ends, 2)
                return
            }
            XCTAssertFalse(gate.waiting)
        } else if trial.accepted {
            try await wait("Independent restoration check") { gate.waiting || gate.ends > 0 }
            XCTAssertTrue(gate.waiting)
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            XCTAssertEqual(gate.ends + gate.starts + gate.writes, 0, name)
            if name == "switchRevoked" { gate.access = false }
            if name == "switchTransferDuringCleanup" { gate.files = true }
            if name == "switchInterrupted" { viewer.becameInactive(); viewer.foregrounded() }
            gate.release = name != "switchTimeout"
            try await wait("Old viewer disconnected") { gate.ends > 0 }
        } else if name != "switchOwner" {
            XCTAssertTrue(original.ordinaryControlInputAvailable, name)
        }
        XCTAssertEqual(gate.ends, trial.accepted ? 1 : 0, name)
        XCTAssertEqual(gate.starts, trial.restart ? 1 : 0, name)
        XCTAssertFalse(viewer.switchingProtectedDisplayMode, "A later reconnect needs a fresh owner")
        XCTAssertEqual(gate.writes, 0, name)
        XCTAssertEqual(viewer.inputOnly, trial.restart && trial.preset == -1, name)
        let staged = trial.restart && trial.preset >= 0
        XCTAssertEqual(viewer.restoredDesktopSizePreset, staged ? trial.preset : profile.currentPreset, name)
        if staged {
            XCTAssertEqual(viewer.value(forKeyPath: "displayHandoff.targetPreset") as? Int, trial.preset)
            XCTAssertEqual(viewer.mirrorRetirementDelay, trial.preset == 0 ? Double(profile.mirrorDelaySeconds) : 0)
        }
        await old.joinControl()
        old.fail(.cancelled)
        await old.video.join()
        try await wait("Display peer ended") { peer.ended }
        try await wait("One display measurement") { !window.presentationLog.samples.isEmpty }
        XCTAssertEqual(window.presentationLog.samples.count, 1, name)
        let measurement = try XCTUnwrap(window.presentationLog.samples.first)
        XCTAssertEqual(measurement.frames, 1)
        if trial.accepted { XCTAssertEqual(measurement.end, .displayChange, name) }
        XCTAssertEqual(peer.inputs, 0)
        XCTAssertEqual(peer.displayRequests, 1)
        XCTAssertTrue(peer.receivedWake, name)
    }

    // The first part holds a Files read through the confirmation and checks
    // the viewer's reconnect request. Continue only after releasing that
    // read and closing the first SSH parent. Never start a real host here.
    private func checkStandardSwitch(_ viewer: HostedVideoViewer, macID: UUID, ssh: DesktopSSHServer,
                                     trackpad: Bool, quietSeconds: Int) async throws {
        let mac = try DirectMacRecordV1.normalized(id: macID, name: "Synthetic Mac", addresses: ["127.0.0.1"],
                                                  port: ssh.screenPort, sshPort: ssh.port)
        try TerminalSecretStore.write(Data(ssh.hostKey.utf8), id: mac.id, kind: "host-key")
        defer { try? TerminalSecretStore.remove(mac.id) }
        let coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        viewer.servicePort = mac.port
        viewer.sshPort = mac.sshPort
        coordinator.viewer = viewer
        viewer.disconnectHandler = { MainActor.assumeIsolated { coordinator.disconnect() } }
        var saved = [Int]()
        viewer.desktopSizeSelectionHandler = { saved.append($0) }
        defer {
            viewer.disconnectHandler = nil
            viewer.desktopSizeSelectionHandler = nil
            coordinator.disconnect()
        }
        XCTAssertEqual(viewer.inputOnly, trackpad)
        XCTAssertEqual(viewer.value(forKey: "starting") as? Bool, true)
        let start = ContinuousClock.now
        coordinator.connect(user: "synthetic", password: "synthetic-only", remember: false)
        let standard = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        var sawFirstImage = false
        if !trackpad {
            let draw = try XCTUnwrap(standard.frameHandler)
            standard.frameHandler = { [weak standard] image in
                draw(image)
                guard let standard, !sawFirstImage else { return }
                sawFirstImage = true
                XCTAssertFalse(standard.desktopFrameReady)
                XCTAssertTrue(standard.displayHandoffInputBlocked)
                XCTAssertTrue(saved.isEmpty)
            }
            XCTAssertEqual(viewer.mirrorRetirementDelay, Double(quietSeconds))
            try await Task.sleep(for: .seconds(quietSeconds - 1))
            XCTAssertEqual(ssh.record.count("auth"), 1)
            XCTAssertTrue(saved.isEmpty)
        }
        try await wait("Fresh Standard connection") { viewer.session.connected }
        if trackpad {
            XCTAssertTrue(viewer.session.inputOnly)
            XCTAssertEqual(viewer.session.diagnosticCounters["framebufferAllocations"] as? Int, 0)
            XCTAssertEqual(ssh.record.count("update"), 0)
            XCTAssertNil(viewer.value(forKey: "lastFramebuffer"))
            XCTAssertTrue(saved.isEmpty)
        } else {
            XCTAssertGreaterThanOrEqual(start.duration(to: .now), .seconds(quietSeconds))
            // The session marks the baseline ready after drawing, then
            // queues the viewer notification that verifies Mirror.
            try await wait("Verified Mirror selection") { !saved.isEmpty }
            XCTAssertTrue(sawFirstImage)
            XCTAssertTrue(viewer.session === standard)
            XCTAssertTrue(standard.desktopFrameReady)
            XCTAssertNotNil(viewer.value(forKey: "lastFramebuffer"))
            XCTAssertFalse(standard.displayHandoffInputBlocked)
            XCTAssertEqual(saved, [0])
        }
        XCTAssertEqual(ssh.record.count("auth"), 2)
        XCTAssertEqual(ssh.record.count("forward"), 2)
        XCTAssertEqual(ssh.record.count("ardExchange"), 1)
        XCTAssertEqual(ssh.record.count("keyQuery"), 1)
        XCTAssertEqual(ssh.record.count("virtualResize"), 0)
    }

    func testProtectedViewerRecoveryWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.viewerRecovery
        XCTAssertEqual(DesktopProtectedRecovery.Policy.limit, .milliseconds(rule.deadlineMilliseconds))
        XCTAssertEqual(Set(rule.cases.keys), ["resumeProtected", "resumeBeforeCleanup", "resumeAccessLost",
            "resumeCleanupRefused", "resumeTimeout", "resumeReplaced", "resumeChangedKey", "resumeNoPicture",
            "resumeCancelled", "resumeIneligible", "resumeClassChange", "resumeNewLAN", "resumeFreshVPN"])
        for name in rule.cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .transition) }
            catch { XCTFail("Protected return stopped in " + name); throw error }
        }
    }

    private func checkAutomaticPiPMenu(_ viewer: HostedVideoViewer) throws {
        let key = DesktopPictureInPicture.key
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        defaults.removeObject(forKey: key)
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", addresses: ["127.0.0.1"],
                                                   port: 5900, sshPort: 22)
        let coordinator = VNCRemoteDesktopView.Coordinator(mac: mac)
        coordinator.viewer = viewer
        func item() throws -> [String: Any] {
            try XCTUnwrap(viewer.testDisplaySections().flatMap { $0["items"] as? [[String: Any]] ?? [] }
                .first { $0["kind"] as? String == "automaticPiP" })
        }
        coordinator.configureDesktopReturn(supportsPiP: false)
        XCTAssertEqual(try item()["disabled"] as? Bool, true)
        coordinator.configureDesktopReturn(supportsPiP: true)
        let row = try item()
        XCTAssertEqual(row["toggle"] as? Bool, false)
        let menu = CompanionVNCMenu()
        menu.sections = [["items": [row]]]
        menu.selectionHandler = { viewer.testControlAction($0) }
        menu.loadViewIfNeeded()
        let cell = menu.tableView(menu.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let toggle = try XCTUnwrap(cell.accessoryView as? UISwitch)
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertFalse(toggle.isOn)
        toggle.isOn = true
        toggle.sendActions(for: .valueChanged)
        XCTAssertTrue(DesktopPictureInPicture.optedIn)
        XCTAssertEqual(try item()["toggle"] as? Bool, true)
        defaults.set(false, forKey: key)
        XCTAssertEqual(try item()["toggle"] as? Bool, false)
        if ProcessInfo.processInfo.environment["MACCOMPANION_SCREENSHOT_REVIEW"] == "1" {
            menu.sections = viewer.testDisplaySections()
            menu.title = "Display"
            let panel = UINavigationController(rootViewController: menu)
            viewer.addChild(panel)
            panel.view.frame = CGRect(x: 0, y: 0, width: 360, height: 690)
            panel.view.backgroundColor = .systemBackground
            viewer.view.addSubview(panel.view)
            panel.didMove(toParent: viewer)
            menu.tableView.reloadData()
            panel.view.layoutIfNeeded()
            attachReturnView(panel.view, name: "Automatic PiP in Display")
            panel.willMove(toParent: nil)
            panel.view.removeFromSuperview()
            panel.removeFromParent()
        }
    }

    private func attachReturnView(_ view: UIView, name: String) {
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func recovery(_ name: String, vectors: PictureVectors, peer: PictureControlPeer,
                          second: PictureControlPeer, tcp: DesktopControlPeer, window: PictureWindow, phoneTrial: Bool) async throws {
        let profile = vectors.iosTransportQA.viewerRecovery
        let decisions = try returnRules()
        let expected = try XCTUnwrap(profile.cases[name])
        let viewer = window.viewer
        let old = window.startup
        let original = try XCTUnwrap(window.session as? DesktopProtectedSession)
        let login = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
        login.edit(username: "synthetic", password: "synthetic-only", remember: false)
        _ = login.beginLogin()
        var saves = 0, ends = 0, starts = 0
        var phases: [String] = []
        viewer.connectedHandler = { saves += 1 }
        viewer.connectHandler = { _, _, _ in starts += 1 }
        viewer.disconnectHandler = {
            if expected.wakeOnReturn { XCTAssertTrue(second.receivedWake, name) }
            ends += 1
        }
        viewer.sessionPhaseHandler = { phases.append($0) }
        defer {
            viewer.connectedHandler = nil
            viewer.connectHandler = nil
            viewer.disconnectHandler = nil
            viewer.sessionPhaseHandler = nil
        }
        try await transition("returnFirst", vectors: vectors, startup: old,
                             peer: peer, tcp: tcp, window: window, udp: window.udp)
        viewer.connectionAddresses = ["first.invalid", "fallback.local"]
        viewer.showAttemptingAddress("fallback.local")
        let surface = try XCTUnwrap(old.video.surface)
        let layout = old.layout
        let source = HighPerformanceVideo.Source(attempt: old.owner.attempt, generation: old.generation, layout: layout)
        XCTAssertTrue(original.ordinaryControlInputAvailable)
        XCTAssertEqual(saves, 1)
        var checks = 0
        @MainActor final class Restoration {
            var ready = false, generation = UUID()
            var network = HighPerformanceRoute.Network.validatedLAN
        }
        let restoration = Restoration()
        restoration.ready = !["resumeBeforeCleanup", "resumeReplaced", "resumeTimeout", "resumeClassChange"].contains(name)
        let mayResume = name != "resumeAccessLost"
        var policy = DesktopProtectedRecovery.Policy(ownsConnection: { true }, eligibility: {
            guard mayResume else { return nil }
            return .init(enabled: name != "resumeIneligible", desktop: .virtual, network: restoration.network,
                         testedDevice: true, decoderAvailable: true, pathGeneration: restoration.generation)
        }, replacement: .independent { [weak old, weak window] in
            guard let old, let window else { return false }
            checks += 1
            XCTAssertTrue(old.video.drained)
            XCTAssertTrue(peer.receivedWake)
            XCTAssertTrue(window.udp.bothReadersReleased())
            do {
                while !restoration.ready { try await Task.sleep(for: .milliseconds(10)) }
            } catch { return false }
            return name != "resumeCleanupRefused"
        })
        if name == "resumeTimeout" { policy.testBudget = .milliseconds(profile.shortBudgetMilliseconds) }
        if name == "resumeNoPicture" { policy.testBudget = .seconds(2) }
        if phoneTrial {
            let trial = DesktopProtectedLaunch.Policy.phoneTrial(eligibility: policy.eligibility)
            let budget = policy.testBudget
            policy = .init(ownsConnection: policy.ownsConnection, eligibility: trial.eligibility,
                           replacement: trial.replacement)
            policy.testBudget = budget
        }
        original.recoveryPolicy = policy
        var landscape = CGSize(width: 1910, height: 968)
        let portrait = CGSize(width: 968, height: 1910)
        original.deviceLandscapeViewportPixels = landscape
        original.devicePortraitViewportPixels = portrait
        if name == "resumeProtected" { try checkAutomaticPiPMenu(viewer) }
        let expectsBackdrop = name == "resumeNoPicture" || name == "resumeFreshVPN"
        if expectsBackdrop { viewer.returnBackdropAllowed = { true } }
        viewer.becameInactive()
        if name == "resumeProtected" {
            let backdrop = try XCTUnwrap(viewer.value(forKey: "returnBackdrop") as? UIImageView)
            let size = try XCTUnwrap(backdrop.image?.size)
            XCTAssertLessThanOrEqual(max(size.width, size.height), 64)
            XCTAssertNil(backdrop.superview)
        }
        XCTAssertFalse(original.ordinaryControlInputAvailable)
        XCTAssertFalse(surface.isRetired)
        viewer.foregrounded()
        XCTAssertNil(viewer.value(forKey: "returnBackdrop"))
        XCTAssertTrue(original.ordinaryControlInputAvailable)
        XCTAssertEqual(tcp.accepted, 1)
        var replies = [Bool]()
        if let status = expected.decoderStatusDuringPause {
            // The receiver still owns held releases when the last in-flight
            // decode completes. No callback here may close its display.
            let picture = try XCTUnwrap(old.pictureForTesting)
            old.video.observeRetirement = {
                XCTAssertFalse(picture.acceptsVideo)
                XCTAssertTrue(picture.active)
                XCTAssertTrue(picture.simulateRuntimeFailure(status))
            }
        }
        if name == "resumeProtected" {
            // Accepting a device preset after a window resize need not change
            // the active pixels. Recovery must still adopt the new viewport.
            landscape = surface.pixelSize
            viewer.testLandscapeViewport = landscape
            XCTAssertTrue(viewer.testSize(4, pixels: NSValue(cgSize: landscape)))
            XCTAssertEqual(original.deviceLandscapeViewportPixels, landscape)
            viewer.setValue(true, forKey: "trackpadMode")
            let point = CGPoint(x: 1420, y: 850)
            // A delayed callback for the last decode before activation must
            // not unlock controls, even when its presentation time is newer.
            let boundary = old.completedPictures
            XCTAssertGreaterThan(boundary, 0)
            // Model a queued decoder delivery. The protected transport, not
            // the viewer, owns this decoder's completed-picture counter.
            XCTAssertTrue(old.video.hasUnpresentedPicture(after: boundary - 1))
            XCTAssertFalse(old.video.hasUnpresentedPicture(after: boundary))
            viewer.becameInactive()
            old.video.returnInline { XCTFail("Unexpected stall on a fresh return") }
            viewer.foregrounded()
            original.receiveCursor([.position(point)], revision: try XCTUnwrap(old.cursorClock.current))
            XCTAssertTrue(original.cursor.dirty)
            let receipt = try XCTUnwrap(surface.didPresent)
            receipt(surface, boundary, 1.1)
            XCTAssertTrue(original.cursor.dirty)
            XCTAssertTrue(old.video.waitingForInlineFrame)
            XCTAssertEqual(viewer.controlsInputAvailable() ? "resumeInput" : "holdInput", decisions.preActivationDecode)
            XCTAssertFalse(original.ordinaryControlInputAvailable)
            receipt(surface, boundary + 1, 1.2)
            XCTAssertFalse(original.cursor.dirty)
            XCTAssertEqual((viewer.value(forKey: "cursorPosition") as? NSValue)?.cgPointValue, point)
            XCTAssertFalse(old.video.waitingForInlineFrame)
            XCTAssertEqual(viewer.controlsInputAvailable() ? "resumeInput" : "holdInput", decisions.freshInlineReceipt)
            XCTAssertTrue(original.ordinaryControlInputAvailable)
            XCTAssertEqual(saves, 1)
            let input = vectors.iosTransportQA.viewerInput
            let x = try XCTUnwrap(input.position.first), y = try XCTUnwrap(input.position.last)
            original.pointerX(x, y: y, mask: 0)
            original.key(input.option, down: true)
            original.pointerX(x, y: y, mask: 1)
            try await wait("Held Option and pointer") { peer.inputs == 3 || peer.ended }
            XCTAssertEqual(peer.inputs, 3)
            await original.joinInput()
            XCTAssertTrue(original.hasPendingInput, "The held key and button still need release after writes finish")
            let pair: [[AnyHashable: Any]] = [["key": input.function, "down": true],
                                              ["key": input.function, "down": false]]
            XCTAssertTrue(original.tryComposedTextEvents(pair) { replies.append($0) })
            // Enter synchronously, before the writer can dequeue the pair.
            viewer.becameInactive()
            XCTAssertNil(viewer.value(forKey: "returnBackdrop"), "Input releases take priority over preview capture")
            XCTAssertEqual(original.canFloatDesktop ? "float" : "pause", decisions.releaseStillPending)
            var completed = false
            let background: (@escaping () -> Void) -> Void = { completion in viewer.background(completion: completion) }
            background { completed = true }
            try await wait("Input barrier") { completed && !replies.isEmpty }
            XCTAssertEqual(replies, [false])
        } else {
            if expectsBackdrop {
                await original.joinInput()
                XCTAssertFalse(original.hasPendingInput)
                viewer.becameInactive()
            }
            await viewer.background()
        }
        XCTAssertTrue(surface.isRetired)
        XCTAssertNil(old.video.surface)
        if expectsBackdrop {
            let backdrop = try XCTUnwrap(viewer.value(forKey: "returnBackdrop") as? UIImageView)
            XCTAssertNil(backdrop.superview)
        }
        XCTAssertFalse(original.ordinaryControlInputAvailable)
        XCTAssertFalse(original.tryClickX(5, y: 7, mask: 1))
        let drain = try XCTUnwrap(original.backgroundDrain)
        if name == "resumeBeforeCleanup" { viewer.foregrounded() }
        let clean = await drain.value
        XCTAssertTrue(clean, "\(name) stage \(old.releaseFailureStage ?? -1) \(old.failedReleaseCheck?.rawValue ?? "-")")
        guard clean else { return }
        XCTAssertEqual(old.decoderFailedDuringRelease, expected.decoderStatusDuringPause != nil, name)
        XCTAssertFalse(old.acceptsVideo(source))
        XCTAssertTrue(old.video.drained)
        XCTAssertEqual(old.phase, .recovering)
        try await wait("Background retires first peer") { peer.ended }
        XCTAssertTrue(window.udp.bothReadersReleased())
        window.udp.close()
        XCTAssertEqual(tcp.accepted, 1)
        if name == "resumeFreshVPN" {
            restoration.network = .validatedVPN
            restoration.generation = UUID()
        }
        if name != "resumeBeforeCleanup" { viewer.foregrounded() }
        viewer.foregrounded()
        if name == "resumeProtected" {
            XCTAssertNil(viewer.value(forKey: "returnBackdrop"))
            let status = try XCTUnwrap(viewer.value(forKey: "status") as? UILabel)
            XCTAssertEqual(status.text, "Resuming desktop…")
            XCTAssertTrue(status.isHidden)
            XCTAssertFalse(viewer.controlsInputAvailable())
        }
        if expectsBackdrop {
            let backdrop = try XCTUnwrap(viewer.value(forKey: "returnBackdrop") as? UIImageView)
            XCTAssertNotNil(backdrop.window)
            XCTAssertFalse(backdrop.isUserInteractionEnabled)
            XCTAssertLessThan(backdrop.alpha, 1)
            XCTAssertFalse(viewer.controlsCopyTextAvailable())
            if ProcessInfo.processInfo.environment["MACCOMPANION_SCREENSHOT_REVIEW"] == "1" {
                attachReturnView(viewer.view, name: "Blurred desktop return")
            }
        }
        if !restoration.ready {
            try await wait("Wait for independent display restoration") { checks == 1 || ends > 0 }
            XCTAssertEqual(checks, 1, name)
            XCTAssertEqual(tcp.accepted, 1)
            if name == "resumeReplaced" {
                viewer.prepareConnection(with: SurfaceSession())
                XCTAssertNil(original.pendingReturn)
            }
            if name == "resumeClassChange" { restoration.network = .validatedVPN }
            if name != "resumeTimeout" { restoration.ready = true }
        }
        surface.presented(2, time: 2)
        XCTAssertFalse(old.admitsInput)
        if expected.controls == 2 {
            let channel = try await tcp.connection(index: 1)
            let next = try XCTUnwrap(viewer.session as? DesktopProtectedSession)
            XCTAssertFalse(original === next)
            let startup = next.startup
            XCTAssertNotEqual(startup.owner.attempt, old.owner.attempt)
            XCTAssertEqual(startup.owner.parent, old.owner.parent)
            XCTAssertFalse(next.ordinaryControlInputAvailable)
            try await channel.pipeline.addHandler(second).get()
            try await channel.setOption(ChannelOptions.autoRead, value: true).get()
            let beforeLogin = name == "resumeChangedKey" || name == "resumeNewLAN"
            if name == "resumeNewLAN" { restoration.generation = UUID() }
            try await channel.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
            if !beforeLogin {
                try await wait("New protected media") { second.configured || second.ended }
                XCTAssertTrue(second.configured)
                window.startup = startup
                window.session = next
                window.received = 0
                window.decoded = 0
                try await transition(expected.presented ? "returnFresh" : "returnCovered", vectors: vectors,
                    startup: startup, peer: second, tcp: tcp, window: window, udp: window.udp)
                XCTAssertNotEqual(startup.layout.id, layout.id)
                XCTAssertEqual(startup.layout.width, layout.width)
                XCTAssertEqual(startup.layout.height, layout.height)
                XCTAssertFalse(startup.acceptsVideo(source))
                if name == "resumeCancelled" {
                    // Return in the same turn before the wake/close task
                    // can publish its terminal callback.
                    viewer.background(completion: {})
                    viewer.foregrounded()
                }
            }
            if expected.presented {
                XCTAssertTrue(next.ordinaryControlInputAvailable)
                XCTAssertEqual(viewer.value(forKey: "activeConnectionAddress") as? String, "fallback.local")
                XCTAssertEqual(startup.phase, .active)
                XCTAssertTrue(startup.committed)
                XCTAssertTrue(startup.video.isVisible)
                XCTAssertNil(viewer.value(forKey: "returnBackdrop"))
                XCTAssertEqual(next.deviceLandscapeViewportPixels, landscape)
                XCTAssertEqual(next.devicePortraitViewportPixels, portrait)
                XCTAssertEqual(phases.filter { $0 == "connected" }.count, name == "resumeProtected" ? 3 : 2)
                XCTAssertEqual(ends, 0)
                await startup.joinControl()
                startup.fail(.cancelled)
            } else {
                try await wait("Return rejected") { !next.running }
                XCTAssertFalse(next.ordinaryControlInputAvailable)
                XCTAssertFalse(startup.committed)
                await startup.joinControl()
            }
            await startup.video.join()
            try await wait("Second control retired") { second.ended }
            XCTAssertEqual(second.inputs, 0)
            XCTAssertEqual(second.receivedLogin, !beforeLogin, name)
            if beforeLogin { XCTAssertFalse(second.configured) }
            XCTAssertEqual(second.receivedWake, expected.wakeOnReturn, name)
            if !expected.presented { try await wait("Single terminal notification") { ends == 1 } }
            if name == "resumeCancelled" {
                viewer.foregrounded()
                try assertRetry(viewer, stage: 102)
                XCTAssertEqual(starts == 0 ? "explicitRetry" : "redial", decisions.secondInterruption)
                XCTAssertEqual(ends, 1)
            }
        } else if name != "resumeReplaced" {
            try await wait("Return declined without a new connection") { ends == 1 }
            XCTAssertNil(original.pendingReturn)
        }
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(saves - 1, decisions.freshLoginSaveCount)
        XCTAssertNil(viewer.value(forKey: "returnBackdrop"), name)
        XCTAssertLessThanOrEqual(checks, 1)
        if phoneTrial {
            XCTAssertEqual(checks, 0)
            XCTAssertTrue(peer.receivedWake)
            XCTAssertTrue(old.video.drained)
        }
        XCTAssertEqual(peer.inputs, name == "resumeProtected" ? profile.releaseInputIndices.count : 0)
        XCTAssertEqual(window.presentations, 1)
        XCTAssertEqual(tcp.accepted, expected.controls)
        let inlineReturns = name == "resumeProtected" ? 1 : 0
        let receipts = 1 + inlineReturns + (expected.presented ? 1 : 0)
        try await wait("Independent return measurements") { window.presentationLog.samples.count >= receipts }
        let intervals = window.presentationLog.samples
        XCTAssertEqual(intervals.count, receipts, name)
        for sample in intervals.prefix(1 + inlineReturns) {
            XCTAssertEqual(sample.end, .interruption, name)
        }
        XCTAssertTrue(intervals.allSatisfy { $0.frames == 1 && $0.framesPerSecond == nil })
        if expected.presented { XCTAssertEqual(intervals.last?.end, .retired, name) }
    }

    func testProtectedViewerCursorWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.viewerCursor.cases
        XCTAssertEqual(Set(cases.keys), ["cursorLive", "cursorMixed", "cursorTrailing", "cursorLength",
                                         "cursorCompression", "cursorHotspot", "cursorCount", "cursorSize"])
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .transition) }
            catch { XCTFail("Protected cursor stopped in " + name); throw error }
        }
    }

    func testProtectedCursorEvictionAndLocalRevision() throws {
        func shape(_ size: Int) throws -> DesktopProtectedCursor.Shape {
            let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return .init(image: try XCTUnwrap(context.makeImage()), hotspot: .zero)
        }
        let small = try shape(2), large = try shape(256)
        var cursor = DesktopProtectedCursor()
        func apply(_ change: DesktopProtectedCursor.Change) {
            cursor.apply([change], revision: 3, width: 200, height: 100)
        }
        for id in UInt32(0)..<64 { apply(.apple(id, small)) }
        apply(.apple(0, nil))
        apply(.apple(64, small))
        apply(.apple(1, nil))
        XCTAssertNil(cursor.shape)
        apply(.apple(0, nil))
        XCTAssertNotNil(cursor.shape)
        XCTAssertEqual(cursor.bytes, 64 * small.cost)
        for id in UInt32(0)..<17 { apply(.apple(id, large)) }
        XCTAssertEqual(cursor.bytes, 4 * 1024 * 1024)
        apply(.apple(0, nil))
        XCTAssertNil(cursor.shape)
        apply(.apple(1, nil))
        XCTAssertNotNil(cursor.shape)
        apply(.position(.zero))
        apply(.shape(nil))
        XCTAssertEqual(cursor.takePosition(revision: 3), .zero)
        XCTAssertNil(cursor.takePosition(revision: 3))
        apply(.position(.zero))
        XCTAssertNil(cursor.takePosition(revision: 4))
        XCTAssertNil(cursor.takePosition(revision: 3))
    }

    private func viewerCursor(_ name: String, vectors: PictureVectors, window: PictureWindow,
                              peer: PictureControlPeer, channel: Channel) async throws {
        struct Reference: Decodable {
            struct Image: Decodable {
                let name: String
                let hotspot: [Int]
                let rgba: [UInt8]
            }
            struct Positions: Decodable { let firstHostPoint, nextHostPoint: [Int] }
            let cursorPositionOwnership: Positions
            let appleCursorCases, cursorWireCases: [Image]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "vnc-desktop-tunnel-v0.1", withExtension: "json"))
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
        let shapes = reference.appleCursorCases + reference.cursorWireCases
        func point(_ value: [Int]) -> CGPoint { CGPoint(x: value[0], y: value[1]) }
        let first = point(reference.cursorPositionOwnership.firstHostPoint)
        let second = point(reference.cursorPositionOwnership.nextHostPoint)
        let session = try XCTUnwrap(window.session as? DesktopProtectedSession)
        let startup = window.startup
        let frames = try XCTUnwrap(vectors.iosTransportQA.viewerCursor.cases[name])
        let handler = try XCTUnwrap(session.cursorHandler)
        var calls = 0
        var last: (image: UIImage?, hot: CGPoint, position: CGPoint?)?
        session.cursorHandler = { image, hot, position, known in
            handler(image, hot, position, known)
            calls += 1
            last = (image, hot, known ? position : nil)
        }
        func check(_ count: Int, _ shape: String?, _ position: CGPoint? = nil) throws {
            XCTAssertEqual(calls, count)
            let value = try XCTUnwrap(last)
            XCTAssertEqual(value.position, position)
            if let position {
                let host = try XCTUnwrap(window.viewer.value(forKey: "hostCursorPosition") as? NSValue)
                XCTAssertEqual(host.cgPointValue, position)
            }
            let displayed = window.viewer.value(forKey: "remoteCursorImage") as? UIImage
            XCTAssertTrue(displayed === value.image)
            let arrow = try XCTUnwrap(window.viewer.value(forKey: "cursorIndicator") as? UIView)
            XCTAssertTrue(arrow.isHidden, "The Mac draws the protected cursor, including its accessibility size")
            if let shape {
                let expected = try XCTUnwrap(shapes.first { $0.name == shape })
                XCTAssertEqual(value.hot, point(expected.hotspot))
                let pixels = try XCTUnwrap(value.image?.cgImage?.dataProvider?.data)
                XCTAssertEqual(pixels as Data, Data(expected.rgba))
            } else {
                XCTAssertNil(value.image)
                XCTAssertEqual(value.hot, .zero)
            }
        }
        func write(_ index: Int) async throws {
            let bytes = try vectors.bytes(frames[index])
            try await channel.writeAndFlush(ByteBuffer(bytes: bytes)).get()
        }
        func next(_ index: Int) async throws {
            let before = calls
            try await write(index)
            try await wait("Cursor delivered") { calls > before || peer.ended }
            XCTAssertFalse(peer.ended)
        }
        try await write(0)
        if name != "cursorLive" {
            try await wait("Malformed cursor rejected") { startup.phase == .stopped }
            XCTAssertEqual(calls, 0)
            XCTAssertFalse(startup.committed)
            XCTAssertEqual(window.decoded, 0)
            return
        }
        XCTAssertEqual(frames.count, 12)
        try await wait("Cursor received under cover") { session.cursor.dirty || peer.ended }
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(startup.phase, .waiting)
        XCTAssertFalse(startup.receivedVideo)
        XCTAssertFalse(startup.admitsInput)
        XCTAssertEqual(window.presentations, 0)
        try window.sendReplacementPicture(peer, vectors: vectors)
        try await wait("Picture decoded beneath cover") { window.decoded > 0 || peer.ended }
        XCTAssertEqual(calls, 0)
        let surface = try XCTUnwrap(startup.video.surface)
        surface.presented(1, time: 1)
        XCTAssertEqual(window.presentations, 1)
        try check(1, "fractional-alpha", first)
        try await next(1)
        try check(2, "sync-flushed")
        try await next(2)
        try check(3, "x-cursor-colors-and-row-padding")
        try await next(3)
        try check(4, "sync-flushed")
        try await next(4)
        try check(5, nil)
        try await next(5)
        try check(6, nil, second)
        let reads = startup.cursorClock.reads
        try await write(6)
        try await wait("Reader sampled revision for split update") { startup.cursorClock.reads > reads }
        XCTAssertEqual(calls, 6)
        session.localPointerInteractionActive = true
        session.localPointerInteractionActive = false
        try await next(7)
        try check(7, "rich-mask-row-padding")
        try await next(8)
        try check(8, "transparent-rich-cursor")
        try await next(9)
        try check(9, nil)
        try await next(10)
        try check(10, nil)
        try await next(11)
        try check(11, nil, first)
        XCTAssertEqual(window.presentations, 1)
        XCTAssertEqual(window.decoded, 1)
        XCTAssertEqual(startup.phase, .active)
        XCTAssertEqual(peer.inputs, 0)
        XCTAssertEqual(peer.configurations, 2)
        let revision = try XCTUnwrap(startup.cursorClock.current)
        window.viewer.prepareConnection(with: SurfaceSession())
        session.receiveCursor([.position(second)], revision: revision)
        XCTAssertNil(startup.cursorClock.current)
        XCTAssertEqual(session.cursor.bytes, 0)
        XCTAssertEqual(calls, 11)
    }

    func testProtectedViewerGesturesWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.viewerGestures.cases
        XCTAssertEqual(Set(cases.keys), ["gesturePointer", "gestureShortcut", "gestureViewer",
                                         "gestureCancellation", "gesturePressure", "gestureInactive",
                                         "gestureCommand16", "gestureWheel"])
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .transition) }
            catch { XCTFail("Protected gesture stopped in " + name) }
        }
    }

    private func gestures(_ name: String, vectors: PictureVectors, window: PictureWindow,
                          peer: PictureControlPeer, pair: [[AnyHashable: Any]]) async throws {
        let viewer = window.viewer
        let session = try XCTUnwrap(viewer.session)
        let profile = vectors.iosTransportQA
        let x = try XCTUnwrap(profile.viewerGestures.anchor.first)
        let y = try XCTUnwrap(profile.viewerGestures.anchor.last)
        func received(_ count: Int) async throws {
            try await wait("Protected input count in " + name) { peer.inputs >= count || peer.ended }
            XCTAssertEqual(peer.inputs, count, name)
            XCTAssertFalse(peer.ended, name)
        }
        func begin() -> Bool { session.beginScrollX(x, y: y) }
        func move() -> Bool { session.changeScrollX(12, y: 24) }
        if name == "gesturePointer" {
            session.pointerX(x, y: y, mask: 1)
            session.pointerX(x, y: y, mask: 0)
            session.pointerX(x + 1, y: y + 1, mask: 0)
            session.pointerX(x + 3, y: y + 2, mask: 0)
            try await received(peer.expectedInputs)
            return
        }
        if name == "gestureShortcut" {
            XCTAssertTrue(session.tryKeyEvents(pair))
            XCTAssertTrue(begin())
            XCTAssertTrue(move())
            let sequence = try XCTUnwrap(session.beginControlSequence())
            var cancelled = [Bool]()
            XCTAssertTrue(session.tryControlSequenceEvents(pair, identifier: sequence) { cancelled.append($0) })
            XCTAssertFalse(begin())
            session.cancelNativeGestures()
            session.cancelControlSequence(sequence)
            XCTAssertTrue(session.tryKeyEvents(pair))
            try await wait("Shortcut cancellation") { !cancelled.isEmpty }
            XCTAssertEqual(cancelled, [false])
            try await received(peer.expectedInputs)
            return
        }
        if name == "gestureWheel" {
            XCTAssertFalse(session.nativeScrollingSupported)
            XCTAssertFalse(begin())
        } else if !session.nativeScrollingSupported { return XCTFail("No precise scroll on presented desktop") }
        XCTAssertFalse(session.nativeMagnificationSupported)
        XCTAssertFalse(session.beginMagnificationX(x, y: y))
        XCTAssertFalse(session.beginScrollX(-1, y: y))
        XCTAssertFalse(session.beginScrollX(x, y: window.startup.layout.height))
        XCTAssertFalse(move())
        switch name {
        case "gestureCommand16":
            session.pointerX(x, y: y, mask: 0)
            let keyboard = CompanionVNCKeyboard { events in XCTAssertTrue(session.tryKeyEvents(events)) }
            keyboard.toggleModifier(profile.viewerInput.option)
            keyboard.toggleModifier(profile.viewerInput.command)
            keyboard.pressKey(profile.viewerInput.function)
            XCTAssertTrue(begin())
            XCTAssertTrue(move())
            session.endScroll()
        case "gestureViewer", "gestureWheel":
            let canvas = try XCTUnwrap(viewer.value(forKey: "canvas") as? UIScrollView)
            XCTAssertTrue(canvas.pinchGestureRecognizer?.isEnabled == true)
            let remote = try XCTUnwrap(viewer.value(forKey: "remotePinch") as? UIPinchGestureRecognizer)
            XCTAssertFalse(remote.isEnabled)
            viewer.setValue(NSValue(cgPoint: CGPoint(x: x, y: y)), forKey: "cursorPosition")
            viewer.setValue(true, forKey: "cursorPositionKnown")
            let pan = SyntheticScroll()
            func sample(_ state: UIGestureRecognizer.State, _ dx: Double, _ dy: Double) {
                pan.syntheticState = state
                pan.delta = CGPoint(x: dx, y: dy)
                viewer.testScroll(pan)
            }
            viewer.scrollSpeed = 1
            sample(.began, 0, 0)
            if name == "gestureWheel" {
                sample(.changed, 0, -6)
                sample(.ended, 0, 0)
                break
            }
            sample(.changed, 4, 8)
            viewer.setValue(NSValue(cgPoint: CGPoint(x: 50, y: 40)), forKey: "cursorPosition")
            viewer.scrollSpeed = 2
            sample(.changed, -2, -4)
            sample(.changed, 6000, -6000)
            sample(.ended, 0, 0)
        case "gestureCancellation":
            XCTAssertTrue(begin())
            XCTAssertFalse(session.changeScrollX(.nan, y: 0))
            XCTAssertTrue(begin())
            XCTAssertFalse(begin())
            XCTAssertTrue(session.changeScrollX(0.25, y: -0.25))
            session.endScroll()
            XCTAssertTrue(begin())
            XCTAssertTrue(move())
            session.cancelNativeGestures()
            try await received(3)
            XCTAssertTrue(begin())
            try await received(4)
            XCTAssertTrue(move())
            XCTAssertFalse(session.changeScrollX(0, y: 2049))
            session.cancelNativeGestures()
            session.endScroll()
            XCTAssertFalse(move())
            XCTAssertTrue(session.tryKeyEvents(pair))
        case "gesturePressure":
            XCTAssertTrue(begin())
            try await received(1)
            for _ in 0..<profile.viewerInput.capacity { XCTAssertTrue(move()) }
            session.endScroll()
            XCTAssertFalse(move())
            XCTAssertTrue(begin())
            XCTAssertTrue(move())
            session.endScroll()
        case "gestureInactive":
            XCTAssertTrue(begin())
            try await received(1)
            XCTAssertTrue(move())
            viewer.becameInactive()
            XCTAssertFalse(begin())
            try await received(2)
            viewer.foregrounded()
            XCTAssertFalse(move())
            XCTAssertTrue(session.tryKeyEvents(pair))
        default: return XCTFail(name)
        }
        try await received(peer.expectedInputs)
        XCTAssertTrue(window.startup.admitsInput)
    }

    private func viewerInput(_ name: String, vectors: PictureVectors, window: PictureWindow,
                             peer: PictureControlPeer) async throws {
        let profile = vectors.iosTransportQA.viewerInput
        let session = try XCTUnwrap(window.viewer.session)
        let startup = window.startup
        let x = try XCTUnwrap(profile.position.first), y = try XCTUnwrap(profile.position.last)
        let pair: [[AnyHashable: Any]] = [["key": profile.function, "down": true],
                                         ["key": profile.function, "down": false]]
        XCTAssertFalse(session.tryClickX(x, y: y, mask: 1))
        XCTAssertFalse(session.tryKeyEvents(pair))
        XCTAssertFalse(session.beginScrollX(x, y: y))
        XCTAssertNil(session.beginControlSequence())
        XCTAssertEqual(peer.inputs, 0)
        let surface = try XCTUnwrap(startup.video.surface)
        surface.presented(1, time: 1)
        XCTAssertEqual(window.presentations, 1)
        XCTAssertEqual(startup.phase, .active)
        XCTAssertTrue(session.ordinaryControlInputAvailable)
        if vectors.iosTransportQA.viewerGestures.cases[name] != nil {
            return try await gestures(name, vectors: vectors, window: window, peer: peer, pair: pair)
        }
        XCTAssertFalse(session.tryClickX(x + 1, y: y, mask: 1))
        XCTAssertFalse(session.tryClickX(x, y: y + 1, mask: 1))
        XCTAssertFalse(session.tryClickX(-1, y: 0, mask: 1))
        XCTAssertFalse(session.tryKeyEvents([["key": 0, "down": true]]))
        XCTAssertFalse(session.tryKeyEvents(Array(repeating: pair[0], count: profile.capacity + 1)))
        var replies = [Bool]()
        if name == "inputOwnerLost" || name == "inputIntegrity" {
            XCTAssertTrue(session.tryComposedTextEvents(pair) { replies.append($0) })
            if name == "inputOwnerLost" { window.viewer.prepareConnection(with: SurfaceSession()) }
            else { startup.mediaFailure(.integrity, generation: startup.generation) }
            try await wait("Discard pending text after invalidation") { !replies.isEmpty }
            XCTAssertEqual(replies, [false])
            XCTAssertFalse(session.tryKeyEvents(pair))
            XCTAssertFalse(startup.admitsInput)
            return
        }
        let revision = session.ordinaryControlInputRevision
        XCTAssertTrue(session.performWithOrdinaryControlInput(atRevision: revision) {
            session.pointerX(1, y: 1, mask: 0)
            session.pointerX(x, y: y, mask: 0)
        })
        XCTAssertTrue(session.tryClickX(x, y: y, mask: 4))
        XCTAssertTrue(session.tryClickX(x, y: y, mask: 2))
        let keyboard = CompanionVNCKeyboard { events in XCTAssertTrue(session.tryKeyEvents(events)) }
        keyboard.toggleModifier(profile.command)
        keyboard.toggleModifier(profile.option)
        keyboard.pressKey(profile.function)
        let identifier = try XCTUnwrap(session.beginControlSequence())
        XCTAssertFalse(session.tryClickX(x, y: y, mask: 1))
        XCTAssertFalse(session.tryKeyEvents(pair))
        XCTAssertFalse(session.tryControlSequenceEvents(pair, identifier: "stale") { _ in XCTFail() })
        XCTAssertTrue(session.tryControlSequenceEvents(pair, identifier: identifier) { replies.append($0) })
        try await wait("Protected local completion") { !replies.isEmpty }
        XCTAssertEqual(replies, [true])
        session.endControlSequence(identifier)
        XCTAssertFalse(session.performWithOrdinaryControlInput(atRevision: revision) { XCTFail() })
        let cancelled = try XCTUnwrap(session.beginControlSequence())
        XCTAssertTrue(session.tryControlSequenceEvents(pair, identifier: cancelled) { replies.append($0) })
        session.cancelControlSequence(cancelled)
        try await wait("Cancelled shortcut completion") { replies.count == 2 }
        XCTAssertEqual(replies, [true, false])
        session.key(profile.option, down: true)
        session.pointerX(x, y: y, mask: 1)
        try await wait("Drag and modifier down") { peer.inputs == 7 || peer.ended }
        XCTAssertEqual(peer.inputs, 7)
        window.viewer.becameInactive()
        XCTAssertFalse(session.tryKeyEvents(pair))
        try await wait("Release held input") { peer.inputs == 8 || peer.ended }
        window.viewer.foregrounded()
        XCTAssertTrue(session.tryComposedTextEvents(pair) { replies.append($0) })
        XCTAssertNil(session.beginControlSequence())
        try await wait("Final pair and completion") { replies.count == 3 && peer.inputs == 9 }
        XCTAssertEqual(replies, [true, false, true])
        for mask in [8, 0, 16, 0] { session.pointerX(x, y: y, mask: mask) }
        try await wait("Wheel pulses") { peer.inputs == profile.records.count }
        let full = Array(repeating: pair, count: profile.capacity / 2).flatMap { $0 }
        XCTAssertTrue(session.tryComposedTextEvents(full) { replies.append($0) })
        XCTAssertFalse(session.tryKeyEvents(pair))
        var reviews = 0
        XCTAssertTrue(session.suspendInput(forReview: { reviews += 1 }))
        XCTAssertFalse(session.tryKeyEvents(pair))
        try await wait("Review discarded pending group") { replies.count == 4 && reviews == 1 }
        XCTAssertEqual(replies, [true, false, true, false])
        session.resumeInputAfterReview()
        XCTAssertTrue(session.ordinaryControlInputAvailable)
        XCTAssertEqual(window.presentations, 1)
        XCTAssertTrue(startup.admitsInput)
    }

    func testProtectedDisplayTransition() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.displayTransition.rejected.keys
        XCTAssertEqual(Set(cases), ["staleID", "physical", "wrongBacking", "wrongPoints", "locked", "cropped",
            "incomplete", "revision", "earlyOffer", "earlyAnswer", "extraRectangle"])
        let sessions = vectors.iosTransportQA.displayTransition.sessions.keys
        XCTAssertEqual(Set(sessions), ["confirmed", "conflict", "viewerReplaced", "noPresentation",
                                       "firstPicture", "firstPictureReplaced"])
        for name in sessions.sorted() + cases.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .transition) }
            catch { XCTFail("Display transition stopped in " + name); throw error }
        }
    }

    func testHeadlessMirrorAndVirtualDisplayWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let profiles = vectors.iosTransportQA.displayTransition.headlessVirtualFrames.keys.sorted()
        XCTAssertEqual(profiles, ["headless", "headlessCombined"])
        for name in profiles {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .mirror)
            try await checkProtectedStartup(name, vectors: vectors, exercise: .transition)
        }
    }

    func testVirtualDisplayFromMultipleMonitors() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let layouts = vectors.iosTransportQA.displayTransition.wideVirtualFrames.keys
        XCTAssertEqual(Set(layouts), ["wideSigned", "wideSignedExtended", "wideMultiple"])
        for layout in layouts.sorted() {
            try await checkProtectedStartup(layout, vectors: vectors, exercise: .transition)
        }
    }

    func testProtectedDecoderHandoffWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.decoderHandoff.cases
        XCTAssertEqual(Set(cases.keys), ["temporarilyUnavailable", "decoderMissing", "decoderWakeRepeat", "decoderWakeChange",
            "unknownStatus", "wrongDimensions",
            "partialRecord", "partialDuringWake", "stalePackets", "noHandoff", "cleanupRefused",
            "lateIntegrity", "viewerDuringCleanup"])
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .decoder) }
            catch { XCTFail("Decoder handoff stopped in " + name); throw error }
        }
    }

    func testProtectedGeometryHandoffWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.geometryHandoff.cases
        XCTAssertEqual(Set(cases.keys), ["smaller", "larger", "repeated", "conflicting", "afterExact", "reserved",
            "tooSmall", "rotated", "misaligned", "noAnswer", "badAnswer", "partialDuringWake",
            "viewerDuringCleanup", "lateIntegrity", "cleanupRefused", "noHandoff", "lostAccess"])
        for name in cases.keys.sorted() {
            do { try await checkProtectedStartup(name, vectors: vectors, exercise: .geometry) }
            catch { XCTFail("Geometry handoff stopped in " + name); throw error }
        }
    }

    private func transition(_ name: String, vectors: PictureVectors, startup: HighPerformanceStartup,
                            peer: PictureControlPeer, tcp: DesktopControlPeer, window: PictureWindow,
                            udp: PictureDatagrams, geometry: PictureVectors.Profile.GeometryHandoff.Trial? = nil,
                            replacementRecords: String? = nil, connectionIndex: Int? = nil,
                            replayBeforePicture: Bool = false, initialVideoDelay: Duration = .zero) async throws {
        let rule = vectors.iosTransportQA.displayTransition
        let second = replacementRecords != nil || name == "returnFresh" || name == "returnCovered"
        let channel = try await tcp.connection(index: connectionIndex ?? (second ? 1 : 0))
        func write(_ record: PictureVectors.Profile.DisplayTransition.Record) async throws {
            let bytes = try vectors.bytes(record.frame)
            try await channel.writeAndFlush(ByteBuffer(bytes: bytes)).get()
        }
        func packet(_ id: UInt32, _ sequence: UInt16) throws -> Data {
            try peer.packet(source: id, timestamp: vectors.videoDelivery.timestamp,
                sequence: sequence, nal: Data([2, 1, 0xd0, 0x80]), last: true)
        }
        func covered() {
            XCTAssertNil(startup.confirmedDisplay, name)
            XCTAssertNil(startup.video.surface, name)
            XCTAssertFalse(startup.receivedVideo, name)
            XCTAssertFalse(startup.committed, name)
            XCTAssertFalse(startup.admitsInput, name)
        }
        let old = HighPerformanceVideo.Source(attempt: startup.owner.attempt,
            generation: startup.generation, layout: startup.layout)
        let wideFrames = rule.wideVirtualFrames[name]
        let virtualFrames = rule.headlessVirtualFrames[name] ?? wideFrames
        let before: [PictureVectors.Profile.DisplayTransition.Record]
        if virtualFrames != nil {
            let native = try XCTUnwrap(rule.nativeMirror.cases[name]?.records ?? rule.mirror[name])
            before = Array(native.prefix(2))
        } else {
            before = rule.before
        }
        for record in before { try await write(record) }
        if initialVideoDelay > .zero {
            try await wait("UDP ready before delaying first video") { startup.phase == .waiting }
            try await Task.sleep(for: initialVideoDelay)
            XCTAssertEqual(startup.phase, .waiting)
            XCTAssertFalse(startup.coveredCapture)
            covered()
        }
        // Explicit replay cases must also inject the packet with the real
        // viewer session installed, including the pending decoder handoff.
        let replay = replayBeforePicture || name == "inputOldPackets" || name == "stalePackets" ||
            (!(window.session is DesktopProtectedSession) && vectors.iosTransportQA.decoderHandoff.cases[name] == nil)
        let previous = try packet(rule.source, 2)
        if replayBeforePicture { window.coveredPacket = previous }
        if wideFrames != nil {
            let sources = vectors.videoDelivery.arrival
            for id in sources.dropLast() { try udp.send(packet(id, 1), port: 5901) }
            try await wait("Wide capture stays covered") { startup.coveredCapture || peer.ended }
            XCTAssertNil(startup.rejectedStep, name)
            guard !peer.ended else { throw POSIXError(.ECONNRESET) }
            covered()
            XCTAssertEqual(peer.displayRequests, 0)
            try udp.send(packet(XCTUnwrap(sources.last), 1), port: 5901)
        } else {
            try udp.send(packet(rule.initialSource, 1), port: 5901)
        }
        try await wait("Initial display request") { peer.requestedDisplay || peer.ended }
        XCTAssertTrue(peer.requestedDisplay, name)
        covered()
        if let geometry {
            let records = try XCTUnwrap(vectors.iosTransportQA.geometryHandoff.records[geometry.records])
            var frames = try records.map { try vectors.bytes($0.frame) }
            if geometry.configurations == 1 {
                try await channel.writeAndFlush(ByteBuffer(bytes: frames.reduce(Data(), +))).get()
                return
            }
            guard frames.count >= 3 else { throw POSIXError(.EINVAL) }
            var answer = frames.removeLast()
            try await channel.writeAndFlush(ByteBuffer(bytes: frames.reduce(Data(), +))).get()
            try await wait("Alternative layout negotiation") { peer.configurations == 2 || peer.ended }
            XCTAssertEqual(peer.configurations, 2, name)
            covered()
            XCTAssertEqual(startup.layout, old.layout)
            guard !peer.ended, name != "noAnswer" else { return }
            if name == "badAnswer" { answer[answer.count - 1] ^= 1 }
            try await channel.writeAndFlush(ByteBuffer(bytes: answer)).get()
            if name == "partialDuringWake" {
                try await wait("Geometry wake started") { peer.receivedWake || peer.ended }
                if !peer.ended { try await channel.writeAndFlush(ByteBuffer(bytes: answer.prefix(3))).get() }
            }
            return
        }
        if let invalid = rule.rejected[name] {
            try await write(invalid)
            try await wait("Invalid layout rejected") { startup.phase == .stopped }
            XCTAssertEqual(peer.configurations, 1, name)
            covered()
        } else {
            let records: [PictureVectors.Profile.DisplayTransition.Record]
            if let replacementRecords {
                records = try XCTUnwrap(vectors.iosTransportQA.geometryHandoff.records[replacementRecords])
            } else if let virtualFrames {
                records = zip(rule.after, virtualFrames).map { .init(plain: $0.plain, frame: $1) }
            } else {
                records = rule.after
            }
            guard records.count == 3 else { throw POSIXError(.EINVAL) }
            try await write(records[0])
            try await write(records[1])
            try await wait("Replacement media configuration") {
                peer.configurations == rule.configurations || peer.ended
            }
            XCTAssertEqual(peer.configurations, rule.configurations, name)
            if replay {
                try udp.send(packet(rule.initialSource, 1), port: 5901)
                try await Task.sleep(for: .milliseconds(80))
                covered()
            }
            try await write(records[2])
            if replay { try udp.send(previous, port: 5901) }
            // Clear queued reports for the initial capture. The new source
            // has not identified the replacement video socket yet.
            if peer.checksFeedback { _ = try udp.ratePackets() }
            try await Task.sleep(for: .milliseconds(80))
            if peer.checksFeedback { XCTAssertTrue(try udp.ratePackets().isEmpty) }
            covered()
            if name == "cancelBeforeSource" { return }
            let replaced = name == "viewerReplaced" || name == "firstPictureReplaced"
            if replaced { window.viewer.prepareConnection(with: SurfaceSession()) }
            // A real encoder can start with the HEVC parameter sets and a
            // single image. It need not announce the SSRC in a throwaway RTP packet.
            if name == "firstPicture" || name == "firstPictureReplaced" {
                try window.sendReplacementPicture(peer, vectors: vectors)
            } else {
                try udp.send(packet(rule.source, window.sourceSequence), port: 5901)
            }
            try await wait("Automatic replacement receiver") { startup.receiverInstalled || peer.ended }
            if replaced {
                try await wait("Stale viewer refused") { startup.phase == .stopped }
                XCTAssertFalse(startup.receiverInstalled)
                XCTAssertEqual(window.decoded, 0)
                covered()
            } else {
                let display = try XCTUnwrap(startup.confirmedDisplay)
                XCTAssertEqual(display.source, rule.source)
                XCTAssertEqual(display.layout, startup.layout)
                XCTAssertEqual(display.generation, rule.mediaGeneration)
                XCTAssertNotEqual(display.layout.id, old.layout.id)
                XCTAssertFalse(startup.acceptsVideo(old))
                if name != "firstPicture" { XCTAssertFalse(startup.receivedVideo) }
                XCTAssertTrue(startup.receiverInstalled)
                XCTAssertNotNil(startup.video.surface)
                if window.session is DesktopProtectedSession {
                    XCTAssertFalse(window.session.tryClickX(1, y: 1, mask: 1))
                }
                if let trial = vectors.iosTransportQA.decoderHandoff.cases[name] {
                    XCTAssertEqual(startup.firstCreationFailure, trial.status)
                    if name == "partialRecord" {
                        let fragment = try vectors.bytes(rule.after[2].frame).prefix(3)
                        try await channel.writeAndFlush(ByteBuffer(bytes: fragment)).get()
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    try window.sendReplacementPicture(peer, vectors: vectors, wrongSize: name == "wrongDimensions")
                    if name == "decoderWakeRepeat" || name == "decoderWakeChange" {
                        try await wait("Decoder release wake") { peer.receivedWake }
                        let key = name == "decoderWakeRepeat" ? "both" : "differentLayout"
                        for frame in try XCTUnwrap(rule.wakeReplies[key]) {
                            try await channel.writeAndFlush(ByteBuffer(bytes: try vectors.bytes(frame))).get()
                        }
                    }
                    if name == "partialDuringWake" {
                        try await wait("Protected display release started") { peer.receivedWake }
                        let fragment = try vectors.bytes(rule.after[2].frame).prefix(3)
                        try await channel.writeAndFlush(ByteBuffer(bytes: fragment)).get()
                    }
                    return
                }
                if name == "returnCovered" {
                    XCTAssertFalse(window.session.ordinaryControlInputAvailable)
                    return
                } else if vectors.iosTransportQA.viewerCursor.cases[name] != nil {
                    try await viewerCursor(name, vectors: vectors, window: window, peer: peer, channel: channel)
                } else if name == "conflict" {
                    try udp.send(packet(rule.initialSource, 3), port: 5901)
                    try await wait("Conflicting source retired") { startup.phase == .stopped }
                    XCTAssertEqual(window.decoded, 0)
                } else {
                    if name == "confirmed" {
                        XCTAssertNil(startup.mirrorInputReadyAt)
                        try window.sendIncompletePicture(peer, vectors: vectors)
                        let deadline = ContinuousClock.now + .seconds(2)
                        while udp.refreshRequests == 0 && ContinuousClock.now < deadline {
                            try await Task.sleep(for: .milliseconds(40))
                            _ = try udp.ratePackets()
                        }
                        XCTAssertEqual(udp.refreshRequests, 1)
                        XCTAssertEqual(window.decoded, 0)
                        XCTAssertFalse(startup.admitsInput)
                    }
                    if name != "firstPicture" { try window.sendReplacementPicture(peer, vectors: vectors) }
                    try await wait("Complete replacement decoded") { window.decoded > 0 || peer.ended }
                    XCTAssertEqual(window.decoded, rule.updates)
                    if name == "confirmed" {
                        // Waiting for the viewer is not a reason to ask the
                        // decoder for another keyframe.
                        try await Task.sleep(for: .seconds(1))
                        _ = try udp.ratePackets()
                        XCTAssertEqual(udp.refreshRequests, 1)
                    }
                    XCTAssertTrue(startup.receivedVideo)
                    XCTAssertEqual(startup.phase, .waiting)
                    if name == "noPresentation" {
                        try await wait("Missing presentation retired the receiver") { startup.phase == .stopped }
                        XCTAssertNil(startup.video.surface)
                    }
                }
            }
            if name == "coordinatorCovered" { return }
            if name == "returnFirst" || name == "returnFresh" {
                XCTAssertFalse(window.session.ordinaryControlInputAvailable)
                let surface = try XCTUnwrap(startup.video.surface)
                surface.presented(1, time: 1)
                if name == "returnFirst" { window.session.stateHandler?("Connected", [:]) }
                return
            } else if vectors.iosTransportQA.viewerCursor.cases[name] != nil {
                XCTAssertEqual(startup.committed, name == "cursorLive")
            } else if window.session is DesktopProtectedSession {
                try await viewerInput(name, vectors: vectors, window: window, peer: peer)
            } else {
                XCTAssertEqual(startup.admitsInput, rule.input)
                XCTAssertEqual(startup.committed, rule.presentation)
            }
        }
        await startup.joinControl()
        startup.fail(.cancelled)
        await startup.video.join()
        try await wait("Transition peer ended") { peer.ended }
        XCTAssertEqual(peer.displayRequests, 1)
        let wrote = name == "inputPresented" || name == "inputOldPackets"
        let gestureCount = vectors.iosTransportQA.viewerGestures.cases[name]?.count
        XCTAssertEqual(peer.inputs, gestureCount ?? (wrote ? vectors.iosTransportQA.viewerInput.records.count : 0))
        if window.session is DesktopProtectedSession {
            if name != "inputIntegrity" && (vectors.iosTransportQA.viewerCursor.cases[name] == nil || name == "cursorLive") {
                XCTAssertTrue(peer.receivedWake)
            }
            XCTAssertFalse(window.session.tryClickX(1, y: 1, mask: 1))
        }
        if rule.sessions[name] == "wake" { XCTAssertTrue(peer.receivedWake, name) }
        XCTAssertEqual(startup.phase, .stopped)
        XCTAssertNil(startup.confirmedDisplay)
        XCTAssertFalse(startup.receiverInstalled)
    }

    func testNativeMirrorWithFiles() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        for name in ["single", "fractional", "multiple", "truncated", "corrupted", "replayed",
                     "wideMultiple", "wideSigned", "wideSignedExtended", "wideOutOfBounds", "wideDamagedAnswer"] {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .mirror)
        }
    }

    func testPrimaryAnd5KMirror() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.displayTransition
        for name in rule.nativeMirror.cases.keys.sorted() where rule.headlessVirtualFrames[name] == nil {
            try await checkProtectedStartup(name, vectors: vectors, exercise: .mirror)
        }
    }

    private enum Exercise { case silence, audio, initial, transition, port, decoder, geometry, mirror }

    private func checkProtectedStartup(_ name: String, vectors: PictureVectors, exercise: Exercise,
                                       phoneTrial: Bool = false, interruption: Interruption? = nil,
                                       releaseTrial: VirtualRelease? = nil) async throws {
        let returnTrial = vectors.iosTransportQA.viewerRecovery.cases[name]
        let switchTrial = vectors.iosTransportQA.viewerSwitch.cases[name]
        let profile = vectors.iosTransportQA
        let rules = profile.silentHandoff
        let portTrial = exercise == .port ? try XCTUnwrap(profile.portHandoff.cases[name]) : nil
        let decoderTrial = exercise == .decoder ? try XCTUnwrap(profile.decoderHandoff.cases[name]) : nil
        let geometryTrial = exercise == .geometry ? try XCTUnwrap(profile.geometryHandoff.cases[name]) : nil
        let audioTrial = exercise == .audio ? try XCTUnwrap(profile.audioHandoff.cases[name]) : nil
        let expected: Bool
        switch exercise {
        case .audio: expected = try XCTUnwrap(audioTrial).standard
        case .port: expected = try XCTUnwrap(portTrial).standard
        case .geometry: expected = try XCTUnwrap(geometryTrial).standard
        case .decoder: expected = try XCTUnwrap(decoderTrial).standard
        case .silence: expected = rules.cases[name] == "standard"
        case .initial, .transition: expected = false
        case .mirror:
            expected = ["fractional", "multiple", "wideMultiple", "wideSigned", "wideSignedExtended",
                        "over5K", "ambiguousOrigin", "duplicateID", "noReply"].contains(name)
        }
        let opensReturnMedia = returnTrial?.controls == 2 && name != "resumeChangedKey" && name != "resumeNewLAN"
        let readers = portTrial?.adopted.count ?? (opensReturnMedia ? 4 : 2)
        let delayedChild = rules.delayedChild.contains(name)
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let (_, query, reply, _) = try makePublicKeyQuery(temporary: key)
        let wideMirror = exercise == .mirror && name.hasPrefix("wide")
        let native = profile.displayTransition.nativeMirror
        let trial = exercise == .mirror || profile.displayTransition.headlessVirtualFrames[name] != nil ? native.cases[name] : nil
        let peer = try PictureControlPeer(query: query, reply: reply, key: key, vectors: vectors, changed: name == "changedOffer",
                                          largeDesktop: exercise == .initial && name != "single",
                                          wideDesktop: wideMirror || (exercise == .transition && profile.displayTransition.wideVirtualFrames[name] != nil),
                                          mirrorReply: trial?.reply, partialControl: name == "partialControl",
                                          gestureCase: profile.viewerGestures.cases[name] == nil ? nil : name,
                                          backgroundInput: name == "resumeProtected" || interruption == .exitWithHeldInput)
        let tcp = DesktopControlPeer()
        let address = try await tcp.start("127.0.0.1")
        let ssh = DesktopSSHServer(.rfb, screenPort: try XCTUnwrap(address.port))
        ssh.keyProbe = (query, reply)
        let rotate = name == profile.viewerRecovery.rotatedServerKey
        let secondKey = rotate ? try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)) : key
        let secondReply = rotate ? try makePublicKeyQuery(temporary: secondKey).reply : reply
        if rotate { XCTAssertFalse(secondReply == reply) }
        if let returnTrial, returnTrial.queries == 2 {
            let next = name == "resumeChangedKey" ? try makePublicKeyQuery().reply : secondReply
            ssh.returnProbe = (query, next)
        }
        let release = ssh.group.next().makePromise(of: Void.self)
        let gate = delayedChild ? ssh.group.next().makePromise(of: Void.self) : nil
        var openedGate = false
        ssh.heldReplacement = gate
        ssh.heldRead = release
        try await ssh.start()
        let udp = PictureDatagrams()
        var start: HighPerformanceStartup?
        var presentation: PictureWindow?
        var parent: DesktopSSHSession?
        var replacement: DirectDesktopSSHTunnel?
        let standard = CompanionVNCSession()
        var released = false
        func finish() async throws {
            if !openedGate { gate?.succeed(()) }
            if !released { release.succeed(()) }
            standard.stop()
            await replacement?.close()
            start?.fail(.cancelled)
            await start?.joinControl()
            await presentation?.retire()
            udp.close()
            await parent?.close()
            await tcp.close()
            try await ssh.close()
        }

        do {
            let mac = UUID()
            let child = try await open(ssh, coordinatorOwnsParent: true, macID: mac)
            let session = child.session
            parent = session
            let sftp = try await session.client.openSFTP()
            let file = try await sftp.openFile(filePath: "/synthetic/download", flags: [.read])
            let length = try XCTUnwrap(UInt32(exactly: rules.sftpBytes))
            let read = Task { try await file.read(length: length) }
            try await wait("Files is reading") { ssh.files.reads == 1 }
            let owner = HighPerformanceStartup.Owner(parent: session.id, mac: mac,
                attempt: UUID(), account: session.account)
            let layout = exercise == .mirror ? HighPerformanceLayout.pendingMirror() :
                HighPerformanceLayout(id: UUID(), width: profile.picture.width,
                                      height: profile.picture.height, scale: 2, landscape: true)
            var authorized = true
            var attempted = [Int]()
            let startup = try await HighPerformanceStartup.prepareLoopbackTest(child: child, owner: owner,
                layout: layout, make: { remote, local in
                    attempted.append(local)
                    if let portTrial, local == portTrial.attempted.last {
                        if name == "unclassified" { throw DesktopMediaSocket.Failure.transport }
                        if name == "cancelledProvider" { throw CancellationError() }
                        if name == "revokedAtBind" { authorized = false }
                        try udp.occupiedPort()
                    }
                    let fd = try udp.open(remote, local)
                    let socket = DesktopMediaSocket(owning: fd, localPort: local, peer: remote)
                    if name == "queuedPacket" { try udp.send(Data([1]), port: local) }
                    return socket
                }, isCurrent: { authorized })
            start = startup
            if name == "closedBeforeBusy" {
                startup.beforeLoopbackBind = { stream in
                    let channel = try await tcp.connection()
                    try await channel.close().get()
                    // Observe the FIN on the client before returning the bind error.
                    let deadline = ContinuousClock.now + .seconds(2)
                    while !(await stream.failedRemotely) {
                        guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
                        try await Task.sleep(for: .milliseconds(1))
                    }
                }
            }
            startup.firstCreationFailure = decoderTrial?.status
            XCTAssertFalse(child.remote.isActive)
            XCTAssertEqual(tcp.accepted, 0)
            let testInput = profile.viewerInput.cases.contains(name) || profile.viewerGestures.cases[name] != nil
                || profile.viewerCursor.cases[name] != nil || returnTrial != nil || switchTrial != nil
                || decoderTrial != nil
            let window = try PictureWindow(startup: startup, udp: udp, testInput: testInput)
            presentation = window
            await window.show(in: self)
            let hello = Task {
                let channel = try await tcp.connection()
                try await channel.pipeline.addHandler(peer).get()
                try await channel.setOption(ChannelOptions.autoRead, value: true).get()
                try await channel.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
            }
            defer { hello.cancel() }
            let presentationBudget: Duration
            switch name {
            case "noAnswer" where exercise == .geometry:
                presentationBudget = .milliseconds(profile.geometryHandoff.deadlineMS)
            case "expired": presentationBudget = .milliseconds(profile.initialCapture.presentationMS)
            case "noPresentation": presentationBudget = .milliseconds(profile.displayTransition.deadlineMS)
            default: presentationBudget = .seconds(5)
            }
            var checks = 0
            let epoch = startup.generation
            let handoff = HighPerformanceStartup.MediaHandoff(
                confirmCleanup: { [weak startup, weak window] in
                    guard let startup, let window else { return [] }
                    checks += 1
                    XCTAssertTrue(startup.video.drained)
                    XCTAssertFalse(startup.admitsInput)
                    XCTAssertFalse(startup.committed)
                    XCTAssertEqual(ssh.record.count("forward"), 1)
                    XCTAssertTrue(udp.released(count: readers))
                    XCTAssertTrue(session.isActive)
                    do { try await self.wait("Direct peer closed before Standard") { peer.ended } }
                    catch { return [] }
                    let display = exercise == .decoder || exercise == .geometry || (exercise != .mirror && rules.displayRequested)
                    XCTAssertEqual(peer.requestedDisplay, display, name)
                    XCTAssertEqual(peer.receivedWake, display, name)
                    if name == "lateIntegrity" || name == "lateFailure" { startup.mediaFailure(.integrity, generation: epoch) }
                    if name == "viewerDuringCleanup" || name == "changedViewer" {
                        window.viewer.prepareConnection(with: SurfaceSession())
                    }
                    if name == "revoked" || name == "lostAccess" { authorized = false }
                    if name == "cancelled" { startup.fail(.cancelled) }
                    return name == "cleanupFailed" || name == "cleanupRefused" ? [.timers, .input] : [.timers, .input, .display]
                }, takeStandard: { next in
                    XCTAssertNil(replacement)
                    XCTAssertTrue(next.session === session)
                    XCTAssertNotEqual(next.id, child.id)
                    XCTAssertTrue(peer.ended)
                    replacement = next
                    standard.connectSocket(next.takeSocket(), username: "synthetic", password: "synthetic-only")
                })
            let mediaBudget = exercise == .port ? profile.portHandoff.mediaBudgetMS : rules.mediaBudgetMS
            let allowHandoff = exercise == .silence || exercise == .audio || profile.viewerCursor.cases[name] != nil ||
                ([.port, .decoder, .geometry, .mirror].contains(exercise) && name != "noHandoff")
            try await startup.connectProtected(password: "synthetic-only", until: .now + .seconds(10),
                operationBudget: .seconds(15), mediaBudget: .milliseconds(mediaBudget),
                presentationBudget: presentationBudget,
                audioLeadGrace: name == "audioSingle" ? .seconds(1) : .zero,
                presenting: .init(viewer: window.viewer, session: window.session,
                    first: { [weak window] in
                        guard testInput else { return XCTFail("Simulator cannot confirm physical presentation") }
                        window?.presentations += 1
                    }),
                onMediaUnavailable: allowHandoff ? handoff : nil)
            try await hello.value
            if exercise != .port {
                try await wait("Protected receiver ready") {
                    startup.phase == .stopped || (startup.phase == .waiting && peer.configured)
                }
                XCTAssertEqual(startup.phase, .waiting, name)
                XCTAssertEqual(udp.opened, profile.picture.ports, name)
                XCTAssertFalse(udp.bothReadersReleased())
            }
            switch exercise {
            case .mirror:
                let channel = try await tcp.connection()
                let recordName = name == "wideDamagedAnswer" ? "wideMultiple" :
                    (name == "corrupted" || name == "replayed" ? "single" : name)
                let records = try XCTUnwrap(trial?.records ?? profile.displayTransition.mirror[recordName])
                var first = try vectors.bytes(records[0].frame)
                if name == "corrupted" { first[first.count - 1] ^= 1 }
                if wideMirror {
                    try await channel.writeAndFlush(ByteBuffer(bytes: first)).get()
                    if name != "wideOutOfBounds" {
                        try await Task.sleep(for: .milliseconds(50))
                        XCTAssertEqual(startup.phase, .waiting, name)
                        XCTAssertNil(replacement)
                        XCTAssertFalse(startup.receiverInstalled)
                        XCTAssertFalse(startup.admitsInput)
                        var answer = try vectors.bytes(records[1].frame)
                        if name == "wideDamagedAnswer" { answer[answer.count - 1] ^= 1 }
                        try await channel.writeAndFlush(ByteBuffer(bytes: answer)).get()
                    }
                } else {
                    first.append(try vectors.bytes(records[1].frame))
                    try await channel.writeAndFlush(ByteBuffer(bytes: first)).get()
                }
                let expectsSelection = records.count == 4 || ["wideSigned", "wideSignedExtended", "noReply"].contains(name)
                if expectsSelection {
                    try await wait("Primary monitor selection") { !peer.monitorRequests.isEmpty || peer.ended }
                    XCTAssertFalse(startup.receiverInstalled || startup.admitsInput, name)
                    XCTAssertNil(startup.confirmedDisplay, name)
                    if records.count == 4 {
                        let ack = try vectors.bytes(records[2].frame)
                        try await channel.writeAndFlush(ByteBuffer(bytes: ack)).get()
                        try await Task.sleep(for: .milliseconds(50))
                    }
                }
                if ["single", "headless", "headlessCombined", "replayed", "native5K", "portrait5K", "primary", "primaryReordered"].contains(name) {
                    for _ in 0..<50 {
                        if await startup.initialAudio != nil { break }
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    let packet = try peer.packet(source: profile.displayTransition.initialSource,
                        timestamp: vectors.videoDelivery.timestamp, sequence: 1, nal: Data([2, 1, 0xd0, 0x80]), last: true)
                    try udp.send(packet, port: 5901)
                    try await wait("Native receiver") { startup.receiverInstalled || peer.ended }
                    XCTAssertEqual(startup.confirmedDisplay?.generation, 1)
                    XCTAssertNotNil(startup.mirrorInputReadyAt)
                    XCTAssertTrue(startup.layout.fitsMirror)
                    let pixels: [Int]
                    switch name {
                    case "headless", "headlessCombined":
                        pixels = [1920, 1080]
                        XCTAssertEqual(startup.layout.scale, 1)
                    case "primary", "primaryReordered": pixels = [5120, 2134]
                    case "native5K": pixels = [5120, 2880]
                    case "portrait5K": pixels = [2880, 5120]
                    default: pixels = [2560, 1600]
                    }
                    XCTAssertEqual([startup.layout.width, startup.layout.height], pixels, name)
                    let display = try XCTUnwrap(startup.confirmedDisplay)
                    XCTAssertEqual(display.regions.count, 1)
                    if name == "primary" || name == "primaryReordered" {
                        let screens = display.monitors.sorted { $0.x < $1.x }
                        XCTAssertEqual(screens.map(\.pointX), [-1512, 0])
                        XCTAssertEqual(screens.map(\.width), [3024, 5120])
                        XCTAssertEqual(display.regions[display.source], CGRect(x: 0, y: 0, width: 5120, height: 2134))
                    } else {
                        XCTAssertTrue(display.monitors.isEmpty)
                    }
                    XCTAssertFalse(startup.admitsInput)
                    let announcement = try vectors.bytes(XCTUnwrap(records.last).frame)
                    try await channel.writeAndFlush(ByteBuffer(bytes: announcement)).get()
                    if name == "replayed" {
                        try await channel.writeAndFlush(ByteBuffer(bytes: announcement)).get()
                    } else {
                        try await Task.sleep(for: .milliseconds(100))
                        XCTAssertTrue(startup.receiverInstalled)
                        XCTAssertEqual(startup.phase, .waiting)
                        startup.fail(.cancelled)
                    }
                }
                try await wait("Mirror resolution") { startup.phase == .standard || startup.phase == .stopped }
                await startup.joinControl()
                await startup.video.join()
                try await wait("Mirror closed") { peer.ended }
                let request = try vectors.bytes(native.request)
                XCTAssertEqual(peer.monitorRequests, expectsSelection ? [request] : [], name)
                XCTAssertEqual(peer.displayRequests, 0, name)
                XCTAssertFalse(peer.receivedWake, name)
                XCTAssertFalse(startup.admitsInput)
                XCTAssertEqual(startup.phase, expected ? .standard : .stopped, name)
                XCTAssertEqual(replacement != nil, expected)
                if name == "wideOutOfBounds" { XCTAssertEqual(startup.rejectedStep, .displayPixels) }
                if name == "truncated" { XCTAssertEqual(startup.rejectedStep, .displayLength) }
                if expected { try await wait("Standard mirror") { standard.established } }
            case .geometry:
                let trial = try XCTUnwrap(geometryTrial)
                let limits = profile.geometryHandoff
                XCTAssertEqual(layout.width, limits.width)
                XCTAssertEqual(layout.height, limits.height)
                try await transition(name, vectors: vectors, startup: startup, peer: peer, tcp: tcp,
                                     window: window, udp: udp, geometry: trial)
                try await wait("Alternate size resolved") {
                    startup.phase == .standard || startup.phase == .stopped
                }
                await startup.joinControl()
                await startup.video.join()
                try await wait("Geometry peer ended") { peer.ended }
                XCTAssertEqual(checks, trial.checks, name)
                XCTAssertEqual(peer.configurations, trial.configurations, name)
                XCTAssertEqual(peer.displayRequests, limits.displayRequests, name)
                XCTAssertEqual(peer.receivedWake, trial.wake, name)
                XCTAssertEqual(startup.layout, layout, name)
                XCTAssertNil(startup.confirmedDisplay)
                XCTAssertFalse(startup.receiverInstalled || startup.committed || startup.admitsInput)
                XCTAssertEqual(window.decoded, 0)
                XCTAssertEqual(startup.phase, expected ? .standard : .stopped, name)
                XCTAssertEqual(replacement != nil, expected)
                if replacement != nil { try await wait("Standard after incompatible size") { standard.established } }
            case .decoder:
                let limits = profile.decoderHandoff
                let trial = try XCTUnwrap(decoderTrial)
                try await transition(name, vectors: vectors, startup: startup, peer: peer, tcp: tcp,
                                     window: window, udp: udp)
                try await wait("Initial decoder failure resolved") {
                    startup.phase == .standard || startup.phase == .stopped
                }
                await startup.joinControl()
                await startup.video.join()
                try await wait("Protected decoder attempt closed") { peer.ended }
                XCTAssertEqual(checks, trial.checks, name)
                XCTAssertEqual(peer.configurations, limits.configurations, name)
                XCTAssertEqual(peer.displayRequests, limits.displayRequests, name)
                XCTAssertTrue(peer.receivedWake, name)
                XCTAssertEqual(window.decoded, limits.updates, name)
                XCTAssertEqual(startup.committed, limits.presentation, name)
                XCTAssertEqual(startup.admitsInput, limits.input, name)
                XCTAssertNil(startup.video.surface)
                XCTAssertFalse(startup.receiverInstalled)
                XCTAssertEqual(startup.phase, expected ? .standard : .stopped, name)
                XCTAssertEqual(replacement != nil, expected)
                if replacement != nil { try await wait("Standard after unavailable decoder") { standard.established } }
            case .port:
                let trial = try XCTUnwrap(portTrial)
                try await wait("Socket decision before media timeout") {
                    startup.phase == .standard || startup.phase == .stopped
                }
                await startup.joinControl()
                await startup.video.join()
                try await wait("Protected port attempt closed") { peer.ended }
                XCTAssertEqual(attempted, trial.attempted, name)
                XCTAssertEqual(udp.opened, trial.adopted, name)
                XCTAssertEqual(peer.configurations, profile.portHandoff.configurations, name)
                XCTAssertEqual(peer.displayRequests, profile.portHandoff.displayRequests, name)
                XCTAssertFalse(peer.receivedWake)
                XCTAssertFalse(startup.receiverInstalled || startup.committed || startup.admitsInput)
                XCTAssertNil(startup.video.surface)
                XCTAssertEqual(checks, trial.checks, name)
                XCTAssertEqual(startup.phase, expected ? .standard : .stopped, name)
                XCTAssertEqual(replacement != nil, expected)
                if replacement != nil { try await wait("Standard after busy port") { standard.established } }
            case .transition:
                if switchTrial != nil {
                    try await displaySwitch(name, vectors: vectors, peer: peer, tcp: tcp, window: window,
                                            phoneTrial: phoneTrial, interruption: interruption, releaseTrial: releaseTrial)
                } else if returnTrial != nil {
                    let second = try PictureControlPeer(query: query, reply: secondReply, key: secondKey, vectors: vectors, changed: false)
                    try await recovery(name, vectors: vectors, peer: peer, second: second, tcp: tcp, window: window, phoneTrial: phoneTrial)
                } else {
                    try await transition(name, vectors: vectors, startup: startup, peer: peer, tcp: tcp,
                                         window: window, udp: udp)
                }
            case .initial:
                try await checkInitialCapture(name, vectors: vectors, startup: startup, peer: peer, udp: udp) {
                    authorized = false
                }
            case .silence, .audio:
                let source = try XCTUnwrap(vectors.videoDelivery.sources.first)
                let channel = try await tcp.connection()
                let initial = profile.displayTransition.before
                guard initial.count == 2 else { throw POSIXError(.EINVAL) }
                var records = try vectors.bytes(initial[0].frame)
                var answer = try vectors.bytes(initial[1].frame)
                switch name {
                case "noAnswer", "missingAnswer": answer.removeAll()
                case "partialAnswer": answer.removeLast()
                case "corruptAnswer": answer[answer.count - 1] ^= 1
                default: break
                }
                records.append(answer)
                if name == "partialNext" {
                    records.append(try vectors.bytes(XCTUnwrap(profile.displayTransition.after.first).frame).prefix(3))
                }
                try await channel.writeAndFlush(ByteBuffer(bytes: records)).get()
                XCTAssertFalse(startup.receiverInstalled)
                XCTAssertNil(startup.video.surface)
                if let audioTrial {
                    if name != "missingAnswer" {
                        for _ in 0..<50 {
                            if await startup.initialAudio != nil { break }
                            try await Task.sleep(for: .milliseconds(5))
                        }
                        let ready = await startup.initialAudio
                        XCTAssertEqual(ready?.packets, 0, name)
                    }
                    let sent = try sendAudio(name, peer: peer, udp: udp, vectors: vectors)
                    if audioTrial.checks == 1 {
                        for _ in 0..<50 {
                            if await startup.initialAudio?.packets == sent.packets { break }
                            try await Task.sleep(for: .milliseconds(5))
                        }
                        let received = await startup.initialAudio
                        XCTAssertEqual(received?.packets, sent.packets, name)
                        XCTAssertEqual(received?.wireBytes, sent.wireBytes, name)
                        XCTAssertFalse(startup.coveredCapture || startup.receivedVideo || startup.admitsInput)
                        if name == "audioSingle" {
                            try await Task.sleep(for: .milliseconds(mediaBudget + 100))
                            XCTAssertEqual(startup.phase, .waiting)
                            XCTAssertNil(replacement)
                        }
                    }
                }
                if name == "badTag" {
                    var damaged = try peer.packet(source: source, timestamp: vectors.videoDelivery.timestamp,
                        sequence: 1, nal: Data([2, 1, 0xd0, 0x80]), last: true)
                    damaged[damaged.count - 1] ^= 1
                    try udp.send(damaged, port: 5901)
                }
                if name == "otherSocket" { try udp.send(Data([1]), port: 5900) }
                if name == "emptyDatagram" { try udp.send(Data(), port: 5900) }
                if name == "viewerChanged" { window.viewer.prepareConnection(with: SurfaceSession()) }
                if name == "stopDuringWait" { startup.fail(.cancelled) }
                if name == "revokeDuringWait" { authorized = false }
                if let gate {
                    try await wait("Replacement held at server") { ssh.record.count("forward") == 2 }
                    guard case .openingStandard = startup.phase else { throw POSIXError(.EINVAL) }
                    XCTAssertNil(replacement)
                    if name == "viewerDuringOpen" { window.viewer.prepareConnection(with: SurfaceSession()) }
                    else { startup.mediaFailure(.integrity, generation: epoch) }
                    gate.succeed(())
                    openedGate = true
                    try await wait("Late replacement retired") { ssh.record.count("lateClose") == 1 }
                    XCTAssertEqual(ssh.record.count("echoBytes"), 0)
                }
                try await wait("Startup deadline resolved") {
                    startup.phase == .standard || startup.phase == .stopped
                }
                await startup.joinControl()
                await startup.video.join()
                try await wait("Direct peer retired") { peer.ended }
                XCTAssertEqual(checks, audioTrial?.checks ?? rules.cleanupChecks[name], name)
                let retiredAudio = await startup.initialAudio
                XCTAssertNil(retiredAudio, name)
                XCTAssertEqual(peer.displayRequests, 0)
                XCTAssertFalse(startup.receiverInstalled)
                XCTAssertNil(startup.video.surface)
                XCTAssertFalse(startup.committed)
                XCTAssertFalse(startup.admitsInput)
                XCTAssertEqual(startup.phase, expected ? .standard : .stopped, name)
                XCTAssertEqual(replacement != nil, expected)
                if replacement != nil { try await wait("Fresh Standard handshake") { standard.established } }
            }
            XCTAssertTrue(udp.released(count: readers))
            XCTAssertTrue(startup.video.drained)
            XCTAssertEqual(ssh.record.count("ardExchange"), expected ? 1 : 0)
            XCTAssertEqual(ssh.record.count("forward"), returnTrial?.queries ?? (expected || delayedChild ? 2 : 1))
            XCTAssertEqual(ssh.record.count("auth"), rules.connections)
            XCTAssertEqual(tcp.accepted, returnTrial?.controls ?? rules.connections)
            XCTAssertEqual(ssh.record.count("keyQuery"), returnTrial?.queries ?? rules.keyQueries)
            XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
            XCTAssertEqual(ssh.files.childOpens, 1)
            release.succeed(())
            released = true
            let data = try await read.value
            XCTAssertEqual(Array(data.readableBytesView), [UInt8](repeating: 42, count: rules.sftpBytes))
            try await file.close()
            try await sftp.close()
            XCTAssertTrue(session.isActive)
            standard.stop()
            try await wait("Standard child stopped") { !standard.running }
            if let switchTrial, switchTrial.restart, switchTrial.preset <= 0, (releaseTrial?.stage ?? 0) == 0 {
                await session.close()
                try await checkStandardSwitch(window.viewer, macID: mac, ssh: ssh,
                    trackpad: switchTrial.preset == -1, quietSeconds: profile.viewerSwitch.mirrorDelaySeconds)
                XCTAssertEqual(tcp.accepted, 1)
            }
        } catch {
            try? await finish()
            throw error
        }
        try await finish()
    }

    func testSSHBoundProtectedPicture() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let cases = vectors.iosTransportQA.picture.cases
        XCTAssertEqual(Set(cases.keys), ["single", "regions", "changedRecord"])
        for name in ["changedRecord", "single", "regions"] {
            do { try await pictureSession(name, vectors: vectors) }
            catch { XCTFail("Protected picture scenario stopped: " + name); throw error }
        }
    }

    private func pictureSession(_ name: String, vectors: PictureVectors) async throws {
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let (_, query, reply, _) = try makePublicKeyQuery(temporary: key)
        let peer = try PictureControlPeer(query: query, reply: reply, key: key, vectors: vectors,
                                          changed: name == "changedRecord")
        let tcp = DesktopControlPeer()
        let address = try await tcp.start("127.0.0.1")
        let ssh = DesktopSSHServer(.rfb, screenPort: try XCTUnwrap(address.port))
        ssh.keyProbe = (query, reply)
        try await ssh.start()
        var parent: DesktopSSHSession?
        var transport: DesktopProtectedTransport?
        var presentation: PictureWindow?
        func finish() async throws {
            await transport?.close()
            await presentation?.retire()
            await parent?.close()
            await tcp.close()
            try await ssh.close()
        }
        do {
            let child = try await open(ssh, coordinatorOwnsParent: true, macID: UUID())
            parent = child.session
            let result = try await ScreenSharingKeyQuery.read(child, until: .now + .seconds(5))
            guard case let .key(reference, _) = result else { throw DesktopKeyFailure.capability }
            XCTAssertFalse(child.remote.isActive)
            XCTAssertEqual(tcp.accepted, 0)
            let direct = DesktopControlStream(parent: child.session, until: .now + .seconds(10),
                                              operationBudget: .seconds(15), authorityLost: {})
            let connected = try await direct.connect()
            XCTAssertEqual(connected, address)
            let channel = try await tcp.connection()
            try await channel.pipeline.addHandler(peer).get()
            try await channel.setOption(ChannelOptions.autoRead, value: true).get()
            let rule = vectors.iosTransportQA.picture
            let layout = HighPerformanceLayout(id: UUID(), width: rule.width, height: rule.height,
                                               scale: 2, landscape: true)
            let window = try PictureWindow(parent: child.session, key: reference, direct: direct, layout: layout)
            presentation = window
            await window.show(in: self)
            let startup = window.startup
            let adapter = try await DesktopProtectedTransport(parent: child.session, stream: direct,
                comparison: DesktopKeyComparison(reference: reference, stream: direct),
                password: "synthetic-only", layout: layout, isCurrent: { !window.ended },
                matched: {
                    startup.submitLogin(on: direct, reply: result) { window.events.append("key") }
                    guard startup.phase == .login else { throw PictureError.invalidConfiguration }
                }, report: { event in try await window.accept(event, direct: direct) },
                ended: { window.ended = true }, openMedia: window.openMedia)
            transport = adapter
            try await channel.writeAndFlush(ByteBuffer(bytes: Array("RFB 003.889\n".utf8) + [2, 30, 33])).get()
            try await adapter.connect()
            if name == "changedRecord" {
                try await wait("An invalid control record must end the session") { window.ended }
                XCTAssertTrue(window.udp.opened.isEmpty)
                XCTAssertFalse(startup.receivedVideo)
            } else {
                try await wait("Expected verified control and media configuration") {
                    window.ended || (startup.phase == .waiting && peer.configured)
                }
                XCTAssertFalse(window.ended)
                XCTAssertEqual(window.udp.opened, rule.ports)
                try await window.exercise(adapter: adapter, peer: peer, vectors: vectors, compound: name == "regions")
            }
            XCTAssertEqual(window.events, rule.cases[name])
            if rule.requireDisplayRelease.contains(name) {
                try await wait("Initial video triggered the display request") { peer.requestedDisplay }
                XCTAssertFalse(peer.receivedWake)
            }
            XCTAssertFalse(startup.admitsInput)
            XCTAssertEqual(ssh.record.count("keyQuery"), 1)
            XCTAssertEqual(ssh.record.count("unexpectedLogin"), 0)
            XCTAssertEqual(tcp.accepted, 1)
            await adapter.close()
            try await wait("Direct stream was not joined") { peer.ended }
            if rule.requireDisplayRelease.contains(name) { XCTAssertTrue(peer.receivedWake) }
            XCTAssertTrue(child.session.isActive)
        } catch {
            try? await finish()
            throw error
        }
        try await finish()
    }
}
#endif
