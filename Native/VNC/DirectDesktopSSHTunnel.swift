#if (os(iOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Darwin
@preconcurrency import Citadel
@preconcurrency import NIO
@preconcurrency import NIOSSH

enum DesktopSSHFailure: Error { case socket, forwarding }

/// Owns a duplicate while numeric-address dialing or the SSH handshake blocks.
/// Never closes a descriptor after its number could have been reused.
private final class DesktopSSHOpening: @unchecked Sendable {
    private let lock = NSLock()
    private var parent: Channel?
    private var descriptor: Int32 = -1
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func registerSocket(_ fd: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
        guard !cancelled else { return false }
        if fd >= 0 {
            descriptor = dup(fd)
            guard descriptor >= 0 else { return false }
        }
        return true
    }
    func register(_ channel: Channel) {
        lock.lock(); parent = channel
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
        let shouldClose = cancelled; lock.unlock()
        if shouldClose { channel.close(promise: nil) }
    }
    func cancel() {
        lock.lock(); cancelled = true; let channel = parent
        if descriptor >= 0 { _ = shutdown(descriptor, SHUT_RDWR); Darwin.close(descriptor); descriptor = -1 }
        lock.unlock(); channel?.close(promise: nil)
    }
    deinit { cancel() }
}

// Both handlers live on one event loop. Each source owns its pending writes;
// only its destination channel's writability gates that direction. Fail closed
// at a hard queue limit even if an upstream ignores reads.
// No retries, replay, local TCP listener, or fallback transport.
final class DesktopSSHRelay: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer
    // Leave room for an already permitted SSH packet beyond the write watermark.
    static let limit = 2 * 1024 * 1024
    private weak var partner: DesktopSSHRelay?
    private var context: ChannelHandlerContext?
    // Only the consumer-facing relay initiates graceful forwarded EOF. The
    // remote-facing relay closes both ends when the peer actually retires.
    private var forwardConsumerEOF = false
    private var pendingRead = false
    private var queued = 0
    private(set) var transferred = 0
    private(set) var peakQueued = 0
    private(set) var maxWriteCompletionMS: Double = 0
    var queuedBytes: Int { queued }
    static func pair() -> (DesktopSSHRelay, DesktopSSHRelay) {
        let a = DesktopSSHRelay(), b = DesktopSSHRelay()
        a.partner = b; b.partner = a; a.forwardConsumerEOF = true
        return (a, b)
    }
    func handlerAdded(context: ChannelHandlerContext) {
        self.context = context
        partner?.resumeRead()
    }
    func handlerRemoved(context: ChannelHandlerContext) {
        self.context = nil; partner = nil
    }
    // This channel is the other relay's destination. Its queued bytes belong
    // to traffic in the reverse direction and must not gate that reader.
    private var writable: Bool { context?.channel.isWritable == true }
    private func resumeRead() {
        guard pendingRead, queued < 64 * 1024, partner?.writable == true else { return }
        pendingRead = false; context?.read()
    }
    func read(context: ChannelHandlerContext) {
        if queued < 64 * 1024, partner?.writable == true { context.read() }
        else { pendingRead = true }
    }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let buffer = unwrapInboundIn(data), count = buffer.readableBytes
        guard let peer = partner, let peerContext = peer.context,
              count <= Self.limit, count <= Self.limit - queued else {
            closeBoth(); return
        }
        queued += count; transferred += count; peakQueued = max(peakQueued, queued)
        let completion = context.eventLoop.makePromise(of: Void.self)
        let started = ProcessInfo.processInfo.systemUptime
        completion.futureResult.whenComplete { [weak self] result in
            guard let self else { return }
            self.queued -= count
            self.maxWriteCompletionMS = max(self.maxWriteCompletionMS, (ProcessInfo.processInfo.systemUptime - started) * 1000)
            if case .failure = result { self.closeBoth() }
            else { self.resumeRead(); self.partner?.resumeRead() }
        }
        peerContext.write(peer.wrapOutboundOut(buffer), promise: completion)
    }
    func channelReadComplete(context: ChannelHandlerContext) { partner?.context?.flush() }
    func channelWritabilityChanged(context: ChannelHandlerContext) {
        partner?.resumeRead(); context.fireChannelWritabilityChanged()
    }
    func channelInactive(context: ChannelHandlerContext) {
        if forwardConsumerEOF { partner?.context?.close(mode: .output, promise: nil) }
        else { closeBoth() }
        context.fireChannelInactive()
    }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? ChannelEvent, case .inputClosed = event { closeBoth() }
        else { context.fireUserInboundEventTriggered(event) }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { closeBoth() }
    private func closeBoth() { context?.close(promise: nil); partner?.context?.close(promise: nil) }
}

final class DirectDesktopSSHTunnel: @unchecked Sendable {
    // The pinned NIOSSH library also uses this as its initial receive window.
    // Keep this Desktop-only; Terminal and Files have independent settings.
    static let maximumPacketBytes = 1024 * 1024
    static let retirementSeconds: Int64 = 2
    let client: SSHClient
    let endpoint: DirectConnectionEndpoint
    let remote: Channel
    let bridge: Channel
    private var consumerSocket: Int32
    // A duplicate allows cancellation to wake a synchronous LibVNCClient read
    // after ownership of the original descriptor has passed to C.
    private var cancellationSocket: Int32
    private let lock = NSLock()
    private let opening: DesktopSSHOpening
    private let relays: (DesktopSSHRelay, DesktopSSHRelay)
    private init(client: SSHClient, endpoint: DirectConnectionEndpoint, remote: Channel, bridge: Channel, socket: Int32,
                 cancellationSocket: Int32, opening: DesktopSSHOpening, relays: (DesktopSSHRelay, DesktopSSHRelay)) {
        self.client = client; self.endpoint = endpoint; self.remote = remote; self.bridge = bridge
        consumerSocket = socket; self.cancellationSocket = cancellationSocket; self.relays = relays; self.opening = opening
    }
    func takeSocket() -> Int32 {
        lock.lock(); defer { lock.unlock() }
        let fd = consumerSocket; consumerSocket = -1; return fd
    }
    func cancelReads() {
        lock.lock(); defer { lock.unlock() }
        if cancellationSocket >= 0 { _ = shutdown(cancellationSocket, SHUT_RDWR) }
    }
    func retireDesktopStream() {
        cancelReads()
        // Trigger forwarded EOF even when backpressure has stopped bridge reads.
        bridge.close(promise: nil)
    }
    func close() async {
        // Native input has retired. Let the bridge drain to EOF and send SSH
        // EOF before closing the parent; SSH channel close awaits the peer's
        // reply. Closing the parent first aborts that exchange on the host.
        let opening = opening, bridge = bridge, remote = remote
        let watchdog = remote.eventLoop.scheduleTask(in: .seconds(Self.retirementSeconds)) {
            opening.cancel(); bridge.close(promise: nil); remote.close(promise: nil)
        }
        cancelReads()
        try? await remote.closeFuture.get()
        watchdog.cancel()
        try? await bridge.close(); try? await client.close()
        opening.cancel()
        let descriptors = releaseDescriptors()
        for fd in descriptors where fd >= 0 { Darwin.close(fd) }
    }
    private func releaseDescriptors() -> [Int32] {
        lock.lock(); defer { lock.unlock() }
        let descriptors = [consumerSocket, cancellationSocket]
        consumerSocket = -1; cancellationSocket = -1
        return descriptors
    }
    deinit {
        opening.cancel(); bridge.close(promise: nil); remote.close(promise: nil)
        for fd in [consumerSocket, cancellationSocket] where fd >= 0 {
            _ = shutdown(fd, SHUT_RDWR); Darwin.close(fd)
        }
    }
    func counts() async throws -> (outbound: Int, inbound: Int, peak: Int) {
        try await bridge.eventLoop.submit { [relays] in
            (relays.0.transferred, relays.1.transferred, max(relays.0.peakQueued, relays.1.peakQueued))
        }.get()
    }
    // The event loop owns both relays. Completion measures local forwarding,
    // never remote application consumption or end-to-end cursor latency.
    func diagnosticCounters() async throws -> [String: Double] {
        try await bridge.eventLoop.submit { [relays] in
            ["configuredMaximumPacketBytes": Double(Self.maximumPacketBytes),
             "outboundBytes": Double(relays.0.transferred), "inboundBytes": Double(relays.1.transferred),
             "outboundQueuedBytes": Double(relays.0.queuedBytes), "inboundQueuedBytes": Double(relays.1.queuedBytes),
             "outboundPeakQueuedBytes": Double(relays.0.peakQueued), "inboundPeakQueuedBytes": Double(relays.1.peakQueued),
             "outboundWriteMaxMS": relays.0.maxWriteCompletionMS, "inboundWriteMaxMS": relays.1.maxWriteCompletionMS]
        }.get()
    }
    static func failureStage(_ error: Error) -> Int {
        if error is TerminalSecretStore.HostKeyMismatch { return 112 }
        if let error = error as? TerminalSecretStore.Failure {
            switch error {
            case .changedKey: return 112
            case .rejectedKey: return 113
            default: return 115
            }
        }
        if error as? TerminalConnectionFailure == .lookup { return 10 }
        if let error = error as? DesktopSSHFailure {
            switch error { case .socket: return 110; case .forwarding: return 114 }
        }
        if error is AuthenticationFailed { return 111 }
        if let error = error as? SSHClientError, case .allAuthenticationOptionsFailed = error { return 111 }
        return 110
    }
    static func open(addresses: [String], sshPort: Int, screenSharingPort: Int,
                     username: String, password: String, coordinatorOwnsParent: Bool = false,
                     validateHost: @escaping @MainActor @Sendable (String) async throws -> Void,
                     attemptingAddress: @escaping @MainActor @Sendable (String) -> Void = { _ in },
                     progress: @escaping @MainActor @Sendable (String) -> Void = { _ in }) async throws -> DirectDesktopSSHTunnel {
        let opening = DesktopSSHOpening()
        return try await withTaskCancellationHandler {
            do {
                return try await openUnchecked(addresses: addresses, sshPort: sshPort, screenSharingPort: screenSharingPort,
                    username: username, password: password, coordinatorOwnsParent: coordinatorOwnsParent,
                    validateHost: validateHost, attemptingAddress: attemptingAddress,
                    progress: progress, opening: opening)
            } catch { opening.cancel(); throw error }
        } onCancel: { opening.cancel() }
    }
    private static func openUnchecked(addresses: [String], sshPort: Int, screenSharingPort: Int,
                                      username: String, password: String, coordinatorOwnsParent: Bool,
                                      validateHost: @escaping @MainActor @Sendable (String) async throws -> Void,
                                      attemptingAddress: @escaping @MainActor @Sendable (String) -> Void,
                                      progress: @escaping @MainActor @Sendable (String) -> Void,
                                      opening: DesktopSSHOpening) async throws -> DirectDesktopSSHTunnel {
        guard (1...65535).contains(sshPort), (1...65535).contains(screenSharingPort),
              (1...8).contains(addresses.count) else { throw DesktopSSHFailure.socket }
        try Task.checkCancellation()
        await progress("Connecting to Remote Login…")
        let (fd, failure, index) = await connectDirectSocket(addresses: addresses, port: sshPort,
            cancelled: { opening.isCancelled }, registerSocket: { opening.registerSocket($0) }, attemptingAddress: attemptingAddress)
        guard fd >= 0 else {
            if opening.isCancelled { throw CancellationError() }
            throw failure == 10 ? TerminalConnectionFailure.lookup : DesktopSSHFailure.socket
        }
        if opening.isCancelled || Task.isCancelled { Darwin.close(fd); throw CancellationError() }
        await progress("Verifying SSH server…")
        let parent = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelOption(ChannelOptions.autoRead, value: false).withConnectedSocket(fd).get()
        opening.register(parent)
        var settings = SSHClientSettings(host: addresses[0], port: sshPort,
            authenticationMethod: {
                .custom(TerminalAuthenticationProgress(authentication: .passwordBased(username: username, password: password),
                    started: { progress("Signing in to Remote Login…") }))
            },
            hostKeyValidator: .custom(TerminalHostValidator(validate: validateHost)))
        settings.connectTimeout = .seconds(60)
        settings.protocolOptions = [.maximumPacketSize(Self.maximumPacketBytes)]
        let client: SSHClient
        do { try Task.checkCancellation(); client = try await SSHClient.connect(on: parent, settings: settings); try Task.checkCancellation() }
        catch { try? await parent.close(); throw error }
        await progress("Opening encrypted connection…")
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
            try? await client.close(); throw DesktopSSHFailure.socket
        }
        for fd in pair {
            var enabled: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        }
        let cancelFD = dup(pair[0])
        guard cancelFD >= 0 else {
            for fd in pair { Darwin.close(fd) }; try? await client.close(); throw DesktopSSHFailure.socket
        }
        let relays = DesktopSSHRelay.pair()
        var bridge: Channel?
        do {
            // Read only after both directions have handlers. Keeping this on the
            // SSH event loop makes queue accounting and closure deterministic.
            let bridgeFD = pair[1]; pair[1] = -1 // NIO owns the FD even if registration fails.
            let local = try await ClientBootstrap(group: client.eventLoop)
                .channelOption(ChannelOptions.autoRead, value: false)
                .channelOption(ChannelOptions.recvAllocator, value: FixedSizeRecvByteBufferAllocator(capacity: 16 * 1024))
                .channelOption(ChannelOptions.maxMessagesPerRead, value: 1)
                .channelOption(ChannelOptions.writeBufferWaterMark, value: .init(low: 16 * 1024, high: 64 * 1024))
                .channelInitializer { $0.pipeline.addHandler(relays.0) }
                .withConnectedSocket(bridgeFD).get()
            bridge = local
            let deadline = parent.eventLoop.scheduleTask(in: .seconds(10)) { parent.close(promise: nil) }
            defer { deadline.cancel() }
            let remote = try await client.createDirectTCPIPChannel(using: .init(
                targetHost: "127.0.0.1", targetPort: screenSharingPort,
                originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: 0))) {
                $0.pipeline.addHandler(relays.1)
            }
            // Keep the parent alive for the forwarded EOF/close exchange.
            // Local closure alone is not proof the remote socket has retired.
            // The desktop coordinator can retain the SSH parent for a borrowed Files channel.
            // Still bound the desktop channel's own cleanup after consumer closure.
            local.closeFuture.whenComplete { _ in
                let watchdog = parent.eventLoop.scheduleTask(in: .seconds(Self.retirementSeconds)) {
                    if coordinatorOwnsParent { remote.close(promise: nil) }
                    else { parent.close(promise: nil) }
                }
                remote.closeFuture.whenComplete { _ in watchdog.cancel() }
            }
            if !coordinatorOwnsParent { remote.closeFuture.whenComplete { _ in parent.close(promise: nil) } }
            try await local.setOption(ChannelOptions.autoRead, value: true).get()
            try Task.checkCancellation()
            let endpoint = DirectConnectionEndpoint(address: addresses[index], port: sshPort)
            return DirectDesktopSSHTunnel(client: client, endpoint: endpoint, remote: remote, bridge: local, socket: pair[0],
                             cancellationSocket: cancelFD, opening: opening, relays: relays)
        } catch {
            if let bridge { try? await bridge.close() }
            for fd in pair where fd >= 0 { Darwin.close(fd) }
            Darwin.close(cancelFD); try? await client.close()
            if error is CancellationError { throw error }; throw DesktopSSHFailure.forwarding
        }
    }
}

#endif
