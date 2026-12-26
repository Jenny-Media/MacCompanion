#if (os(iOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Darwin
@preconcurrency import Citadel
@preconcurrency import NIO
@preconcurrency import NIOSSH

enum DesktopSSHFailure: Error { case socket, closedBeforeForward, forwarding }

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
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
    // Retain no payload. Compare only the first server greeting, including
    // fragments. A local close or relay error cannot authorize a new stream.
    private static let appleGreeting = Array("RFB 003.889\n".utf8)
    private var greetingMatches = true
    private var pendingInitInbound: Int?
    private var failed = false
    private var peerClosed = false
    // Called on the SSH loop only after LibVNCClient reports successful
    // authentication. ClientInit is one byte. Even a partial reply rules out
    // the specific silent handoff. Neither direction retains any contents.
    fileprivate func takeSilentInit(sent: DesktopSSHRelay) -> Bool {
        defer { sent.pendingInitInbound = nil }
        return !failed && !sent.failed && !peerClosed && greetingMatches &&
            transferred >= Self.appleGreeting.count && queued == 0 && sent.queued == 0 &&
            sent.pendingInitInbound == transferred && context?.channel.isActive == true &&
            sent.context?.channel.isActive == true
    }
    fileprivate func endedAtGreeting(sent: DesktopSSHRelay) -> Bool {
        guard peerClosed, !failed, !sent.failed, greetingMatches else { return false }
        return (transferred == 0 && sent.transferred == 0) ||
            (transferred == Self.appleGreeting.count && sent.transferred == 12)
    }
#endif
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
            failRelay(); return
        }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
        if forwardConsumerEOF {
            pendingInitInbound = count == 1 ? peer.transferred : nil
        }
        if !forwardConsumerEOF && greetingMatches && transferred < Self.appleGreeting.count {
            greetingMatches = buffer.readableBytesView.elementsEqual(Self.appleGreeting.dropFirst(transferred).prefix(count))
        }
#endif
        queued += count; transferred += count; peakQueued = max(peakQueued, queued)
        let completion = context.eventLoop.makePromise(of: Void.self)
        let started = ProcessInfo.processInfo.systemUptime
        completion.futureResult.whenComplete { [weak self] result in
            guard let self else { return }
            self.queued -= count
            self.maxWriteCompletionMS = max(self.maxWriteCompletionMS, (ProcessInfo.processInfo.systemUptime - started) * 1000)
            if case .failure = result { self.failRelay() }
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
        else { receivedEOF() }
        context.fireChannelInactive()
    }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? ChannelEvent, case .inputClosed = event { receivedEOF() }
        else { context.fireUserInboundEventTriggered(event) }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { failRelay() }
    private func failRelay() {
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
        failed = true
#endif
        closeBoth()
    }
    private func receivedEOF() {
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
        if !forwardConsumerEOF && partner?.context?.channel.isActive == true { peerClosed = true }
#endif
        closeBoth()
    }
    private func closeBoth() { context?.close(promise: nil); partner?.context?.close(promise: nil) }
}

/// A single NIO completion wins, including cancellation and deadline races.
/// A late channel is closed by the callback that lost the race.
private final class DesktopSSHResult<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let promise: EventLoopPromise<Value>
    private var finished = false
    init(on loop: EventLoop) { promise = loop.makePromise(of: Value.self) }
    var future: EventLoopFuture<Value> { promise.futureResult }
    @discardableResult
    func complete(_ result: Result<Value, Error>) -> Bool {
        let won = lock.withLock {
            guard !finished else { return false }
            finished = true
            return true
        }
        if won { promise.completeWith(result) }
        return won
    }
}

/// Authenticated desktop SSH lifetime. SFTP borrows this object independently
/// of the single, replaceable desktop channel. No credentials are retained here.
final class DesktopSSHSession: @unchecked Sendable {
    let id = UUID()
    let macID: UUID?
    let account: String
    let peer: SocketAddress
    let endpoint: DirectConnectionEndpoint
    let client: SSHClient
    let screenSharingPort: Int
    fileprivate let channel: Channel
    private let opening: DesktopSSHOpening
    private let reusable: Bool
    private let lock = NSLock()
    private var latest: UUID?
    private var available = true
    private var closing: Task<Void, Never>?

    fileprivate init(client: SSHClient, channel: Channel, opening: DesktopSSHOpening, peer: SocketAddress,
                     endpoint: DirectConnectionEndpoint, port: Int, macID: UUID?, account: String, reusable: Bool) {
        self.client = client
        self.channel = channel
        self.opening = opening
        self.peer = peer
        self.endpoint = endpoint
        self.screenSharingPort = port
        self.macID = macID
        self.account = account
        self.reusable = reusable
    }

    var isActive: Bool { lock.withLock { closing == nil && channel.isActive } }
    var lostIdleConnection: Bool {
        lock.withLock { available && closing == nil && !channel.isActive }
    }

    #if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
    // Pair the authenticated remote address with this same socket's local interface.
    var trialLocalAddress: SocketAddress? { channel.localAddress }
    #endif

    #if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
    #if MACCOMPANION_PROTECTED_TRANSPORT_QA
    // Created only after SSH authentication, immediately before forwarding.
    let authenticatedAt = ContinuousClock.now
    #endif
    /// Only a lost idle SSH parent permits a fresh connection. A local
    /// close, an outstanding child or an uncertain forward must stop here.
    func openModeSwitchStream() async throws -> DirectDesktopSSHTunnel? {
        do { return try await openDesktopStream() }
        catch DesktopSSHFailure.closedBeforeForward {
            await close()
            try Task.checkCancellation()
            return nil
        }
    }

    /// Closing a forwarded child leaves this observer intact. Only the
    /// authenticated parent has authority over the direct connection.
    func onParentClose(_ handler: @escaping @Sendable () -> Void) {
        channel.closeFuture.whenComplete { _ in handler() }
    }
    #endif

    // Read before NIO takes ownership. The sockaddr retains the IPv6 scope,
    // even when the saved endpoint is a hostname with several DNS answers.
    static func connectedPeer(_ fd: Int32) throws -> SocketAddress {
        var address = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        return try withUnsafeMutablePointer(to: &address) { storage in
            let status = storage.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getpeername(fd, $0, &length)
            }
            guard status == 0 else { throw DesktopSSHFailure.socket }
            switch Int32(storage.pointee.ss_family) {
            case AF_INET where length == MemoryLayout<sockaddr_in>.size:
                return storage.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { SocketAddress($0.pointee) }
            case AF_INET6 where length == MemoryLayout<sockaddr_in6>.size:
                return storage.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { SocketAddress($0.pointee) }
            default: throw DesktopSSHFailure.socket
            }
        }
    }

    func openDesktopStream() async throws -> DirectDesktopSSHTunnel {
        try Task.checkCancellation()
        let token = UUID()
        try lock.withLock {
            guard available, closing == nil else { throw DesktopSSHFailure.forwarding }
            // The sole recoverable boundary. Once reserved, even a transport
            // loss cannot prove the Mac didn't receive the forwarding request.
            guard channel.isActive else { throw DesktopSSHFailure.closedBeforeForward }
            available = false
            latest = token
        }
        // An uncertain opening or failed close seals further desktop admission.
        // Only the session owner can end the parent and revoke Files.
        let stream = try await DirectDesktopSSHTunnel.forward(session: self, token: token)
        if !reusable {
            stream.remote.closeFuture.whenComplete { [weak self] _ in
                self?.beginClose(ifLatest: token)
            }
        }
        return stream
    }

    fileprivate func retired(_ token: UUID, clean: Bool) {
        lock.withLock {
            guard latest == token, closing == nil else { return }
            available = reusable && clean
        }
    }

    @discardableResult
    fileprivate func beginClose(ifLatest token: UUID? = nil) -> Task<Void, Never>? {
        lock.withLock {
            if let token, latest != token { return nil }
            if let closing { return closing }
            available = false
            let close = Task { [opening, client, channel] in
                try? await client.close()
                opening.cancel()
                try? await channel.closeFuture.get()
                return ()
            }
            closing = close
            return close
        }
    }

    func close() async { await beginClose()?.value }
}

final class DirectDesktopSSHTunnel: @unchecked Sendable {
    // The pinned NIOSSH library also uses this as its initial receive window.
    // Keep this Desktop-only; Terminal and Files have independent settings.
    static let maximumPacketBytes = 1024 * 1024
    static let retirementSeconds: Int64 = 2
    let session: DesktopSSHSession
    let id: UUID
    var client: SSHClient { session.client }
    var endpoint: DirectConnectionEndpoint { session.endpoint }
    let remote: Channel
    let bridge: Channel
    private let retirement: DesktopSSHResult<Bool>
    private var closeTask: Task<Bool, Never>?
    private var consumerSocket: Int32
    // A duplicate allows cancellation to wake a synchronous LibVNCClient read
    // after ownership of the original descriptor has passed to C.
    private var cancellationSocket: Int32
    private let lock = NSLock()
    private let relays: (DesktopSSHRelay, DesktopSSHRelay)
    private init(session: DesktopSSHSession, token: UUID, remote: Channel, bridge: Channel, socket: Int32,
                 cancellationSocket: Int32, relays: (DesktopSSHRelay, DesktopSSHRelay)) {
        self.session = session
        self.id = token
        self.remote = remote
        self.bridge = bridge
        consumerSocket = socket
        self.cancellationSocket = cancellationSocket
        self.relays = relays
        retirement = DesktopSSHResult(on: remote.eventLoop)
        remote.closeFuture.whenComplete { [retirement] result in
            retirement.complete(result.map { true })
        }
        bridge.closeFuture.whenComplete { [retirement] _ in
            Self.boundRetirement(remote, bridge, retirement)
        }
    }
    private static func boundRetirement(_ remote: Channel, _ bridge: Channel, _ retirement: DesktopSSHResult<Bool>) {
        let watchdog = remote.eventLoop.scheduleTask(in: .seconds(retirementSeconds)) {
            guard retirement.complete(.success(false)) else { return }
            bridge.close(promise: nil)
            remote.close(promise: nil)
        }
        retirement.future.whenComplete { _ in watchdog.cancel() }
    }
    func takeSocket() -> Int32 {
        lock.lock(); defer { lock.unlock() }
        guard closeTask == nil else { return -1 }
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
    /// Await remote EOF/close without ending the parent. A timeout leaves
    /// SFTP alive but does not allow another desktop channel.
    @discardableResult
    func closeStream() async -> Bool {
        let task = lock.withLock {
            if let closeTask { return closeTask }
            let task = Task {
                Self.boundRetirement(remote, bridge, retirement)
                cancelReads()
                let clean = (try? await retirement.future.get()) == true
                try? await bridge.close()
                try? await bridge.closeFuture.get()
                for fd in releaseDescriptors() where fd >= 0 { Darwin.close(fd) }
                session.retired(id, clean: clean)
                return clean
            }
            closeTask = task
            return task
        }
        return await task.value
    }
    /// Compatibility for callers owning both lifetimes. A retired child
    /// cannot close a parent already claimed by its successor.
    func close() async {
        await closeStream()
        await session.beginClose(ifLatest: id)?.value
    }
    private func releaseDescriptors() -> [Int32] {
        lock.lock(); defer { lock.unlock() }
        let descriptors = [consumerSocket, cancellationSocket]
        consumerSocket = -1; cancellationSocket = -1
        return descriptors
    }
    deinit {
        bridge.close(promise: nil); remote.close(promise: nil)
        for fd in [consumerSocket, cancellationSocket] where fd >= 0 {
            _ = shutdown(fd, SHUT_RDWR); Darwin.close(fd)
        }
    }
#if MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
    // The Mac can sleep in its viewer dispatch loop after accepting login.
    // Opening a separate, read-only child wakes it. The original session is
    // the sole owner of authentication, ServerInit, input and the deadline.
    private final class GreetingOnly: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        func handlerAdded(context: ChannelHandlerContext) {
            let channel = context.channel
            let timer = channel.eventLoop.scheduleTask(in: .milliseconds(500)) {
                channel.close(promise: nil)
            }
            channel.closeFuture.whenComplete { _ in timer.cancel() }
        }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            context.close(promise: nil)
        }
    }

    func checkSilentFallbackHeader() async {
        guard session.isActive, remote.isActive, bridge.isActive, !Task.isCancelled else { return }
        let deadline = NIODeadline.now() + .milliseconds(500)
        _ = try? await client.createDirectTCPIPChannel(using: .init(
            targetHost: "127.0.0.1", targetPort: session.screenSharingPort,
            originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: 0))) { [weak self] child in
            // Citadel invokes the initializer before sending the open request.
            guard let self, self.remote.eventLoop.inEventLoop, self.session.isActive,
                  NIODeadline.now() < deadline, self.relays.1.takeSilentInit(sent: self.relays.0) else {
                return child.eventLoop.makeFailedFuture(CancellationError())
            }
            self.remote.closeFuture.whenComplete { [weak child] _ in child?.close(promise: nil) }
            return child.pipeline.addHandler(GreetingOnly())
        }
    }

    func retiredAtGreeting() async -> Bool {
        guard await closeStream() else { return false }
        return (try? await bridge.eventLoop.submit { [relays] in
            relays.1.endedAtGreeting(sent: relays.0)
        }.get()) == true
    }
#endif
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
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        if error is DesktopKeyFailure { return 122 }
        // The coordinator also catches errors from the direct connection
        // after opening the authenticated SSH parent and forwarded child.
        if let failure = error as? DesktopProtectedTransport.Failure {
            switch failure {
            case .key: return 122
            case .denied: return 7
            case .peer: return 145
            case .retired, .invalidHandshake: return 146
            }
        }
        if error is DesktopControlStream.Failure { return 145 }
        if error is DesktopMediaSocket.Failure { return 146 }
#endif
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
            switch error { case .socket: return 110; case .closedBeforeForward, .forwarding: return 114 }
        }
        if error is AuthenticationFailed { return 111 }
        if let error = error as? SSHClientError, case .allAuthenticationOptionsFailed = error { return 111 }
        return 110
    }
    typealias BeforeForward = @MainActor @Sendable (DesktopSSHSession) async throws -> Void

    static func open(addresses: [String], sshPort: Int, screenSharingPort: Int,
                     username: String, password: String, coordinatorOwnsParent: Bool = false, macID: UUID? = nil,
                     beforeForward: BeforeForward? = nil,
                     validateHost: @escaping @MainActor @Sendable (String) async throws -> Void,
                     attemptingAddress: @escaping @MainActor @Sendable (String) -> Void = { _ in },
                     routeReport: @escaping @MainActor @Sendable (String, CompanionVNCRouteResult, Int) -> Void = { _, _, _ in },
                     progress: @escaping @MainActor @Sendable (String) -> Void = { _ in }) async throws -> DirectDesktopSSHTunnel {
        let opening = DesktopSSHOpening()
        return try await withTaskCancellationHandler {
            do {
                return try await openUnchecked(addresses: addresses, sshPort: sshPort, screenSharingPort: screenSharingPort,
                    username: username, password: password, coordinatorOwnsParent: coordinatorOwnsParent, macID: macID,
                    beforeForward: beforeForward, validateHost: validateHost, attemptingAddress: attemptingAddress,
                    routeReport: routeReport, progress: progress, opening: opening)
            } catch { opening.cancel(); throw error }
        } onCancel: { opening.cancel() }
    }
    private static func openUnchecked(addresses: [String], sshPort: Int, screenSharingPort: Int,
                                      username: String, password: String, coordinatorOwnsParent: Bool, macID: UUID?,
                                      beforeForward: BeforeForward?,
                                      validateHost: @escaping @MainActor @Sendable (String) async throws -> Void,
                                      attemptingAddress: @escaping @MainActor @Sendable (String) -> Void,
                                      routeReport: @escaping @MainActor @Sendable (String, CompanionVNCRouteResult, Int) -> Void,
                                      progress: @escaping @MainActor @Sendable (String) -> Void,
                                      opening: DesktopSSHOpening) async throws -> DirectDesktopSSHTunnel {
        guard (1...65535).contains(sshPort), (1...65535).contains(screenSharingPort),
              (1...8).contains(addresses.count) else { throw DesktopSSHFailure.socket }
        try Task.checkCancellation()
        await progress("Connecting to Remote Login…")
        let (fd, failure, index) = await connectDirectSocket(addresses: addresses, port: sshPort,
            cancelled: { opening.isCancelled }, registerSocket: { opening.registerSocket($0) },
            report: routeReport, attemptingAddress: attemptingAddress)
        guard fd >= 0 else {
            if opening.isCancelled { throw CancellationError() }
            throw failure == 10 ? TerminalConnectionFailure.lookup : DesktopSSHFailure.socket
        }
        if opening.isCancelled || Task.isCancelled { Darwin.close(fd); throw CancellationError() }
        let peer: SocketAddress
        do { peer = try DesktopSSHSession.connectedPeer(fd) }
        catch { Darwin.close(fd); throw error }
        await progress("Verifying SSH server…")
        let parent = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelOption(ChannelOptions.autoRead, value: false).withConnectedSocket(fd).get()
        opening.register(parent)
        var settings = SSHClientSettings(host: addresses[index], port: sshPort,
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
        let endpoint = DirectConnectionEndpoint(address: addresses[index], port: sshPort, peerIP: peer.ipAddress)
        let session = DesktopSSHSession(client: client, channel: parent, opening: opening, peer: peer,
                                        endpoint: endpoint, port: screenSharingPort, macID: macID,
                                        account: username, reusable: coordinatorOwnsParent)
        do {
            // Keep the authenticated parent under the opening cancellation
            // handler until the owner allows Screen Sharing to begin.
            try await beforeForward?(session)
            return try await session.openDesktopStream()
        }
        catch { await session.close(); throw error }
    }

    // Citadel's async channel open has no cancellation handle. Race its
    // completion against a child-only deadline. An eventual late success
    // closes only that channel, never the authenticated SSH connection.
    private static func openRemote(_ session: DesktopSSHSession, relay: DesktopSSHRelay) async throws -> Channel {
        let client = session.client
        let result = DesktopSSHResult<Channel>(on: client.eventLoop)
        let timeout = client.eventLoop.scheduleTask(in: .seconds(10)) {
            result.complete(.failure(DesktopSSHFailure.forwarding))
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            Task { [port = session.screenSharingPort] in
                do {
                    let remote = try await client.createDirectTCPIPChannel(using: .init(
                        targetHost: "127.0.0.1", targetPort: port,
                        originatorAddress: try SocketAddress(ipAddress: "127.0.0.1", port: 0))) {
                        $0.pipeline.addHandler(relay)
                    }
                    if !result.complete(.success(remote)) { remote.close(promise: nil) }
                } catch {
                    result.complete(.failure(error))
                }
            }
            return try await result.future.get()
        } onCancel: {
            result.complete(.failure(CancellationError()))
        }
    }

    fileprivate static func forward(session: DesktopSSHSession, token: UUID) async throws -> DirectDesktopSSHTunnel {
        let client = session.client
        try Task.checkCancellation()
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
            throw DesktopSSHFailure.socket
        }
        for fd in pair {
            var enabled: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        }
        let cancelFD = dup(pair[0])
        guard cancelFD >= 0 else {
            for fd in pair { Darwin.close(fd) }; throw DesktopSSHFailure.socket
        }
        let relays = DesktopSSHRelay.pair()
        var bridge: Channel?
        var opened: Channel?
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
            let remote = try await openRemote(session, relay: relays.1)
            opened = remote
            try await local.setOption(ChannelOptions.autoRead, value: true).get()
            try Task.checkCancellation()
            guard session.isActive else { throw DesktopSSHFailure.forwarding }
            return DirectDesktopSSHTunnel(session: session, token: token, remote: remote, bridge: local, socket: pair[0],
                                           cancellationSocket: cancelFD, relays: relays)
        } catch {
            opened?.close(promise: nil)
            if let bridge { try? await bridge.close() }
            for fd in pair where fd >= 0 { Darwin.close(fd) }
            Darwin.close(cancelFD)
            if error is CancellationError { throw error }
            throw DesktopSSHFailure.forwarding
        }
    }
}

#endif
