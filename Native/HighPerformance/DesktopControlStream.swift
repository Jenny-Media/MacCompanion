#if HP_ROUTE_ENGINE_QA || (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT)
import Darwin
import Foundation
@preconcurrency import NIO

/// One numeric TCP connection. A disposable RFB adapter may borrow it
/// after connect returns. No DNS, login storage, retry or engine selection.
final class DesktopControlStream: Sendable {
    enum Failure: Error, Equatable {
        case refused, deadline, endpoint, closed, transport, bounds, overlap, consumed
    }
    static let transferLimit = 16 * 1024 * 1024
    static let chunkLimit = 64 * 1024
    private let driver: Driver

    init(target: SocketAddress, until deadline: ContinuousClock.Instant, operationBudget: Duration,
         live: @escaping @Sendable () -> Bool) {
        driver = Driver(target: target, deadline: deadline, budget: operationBudget, live: live)
    }

    #if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
    convenience init(parent: DesktopSSHSession, until deadline: ContinuousClock.Instant, operationBudget: Duration,
                     authorityLost: @escaping @MainActor @Sendable () -> Void) {
        var target = parent.peer
        target.port = parent.screenSharingPort
        self.init(target: target, until: deadline, operationBudget: operationBudget,
                  live: { [weak parent] in parent?.isActive == true })
        parent.onParentClose { [weak self] in
            guard let self else { return }
            self.cancel()
            Task { @MainActor in authorityLost() }
        }
    }
    #endif

    deinit { driver.cancel() }

    @discardableResult
    func connect() async throws -> SocketAddress {
        try await driver.perform { $0.open($1) }
    }

    func read(exactly count: Int) async throws -> Data {
        try await driver.perform { $0.receive(count, exact: true, $1) }
    }

    /// Called only by the authenticated ClientInit → ServerInit transition.
    /// A fresh accept can wake screensharingd when it missed the handoff to
    /// its reader. Only the original socket can supply the desktop header.
    func readServerInitHeader(exactly count: Int) async throws -> Data {
        async let _ = checkSilentHandoff()
        return try await read(exactly: count)
    }

    private func checkSilentHandoff() async {
        do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
        guard !Task.isCancelled,
              let check = await driver.onLoop({ $0.greetingForSilentHeader() }) else { return }
        // No writes, even if the greeting is unexpected. The structured
        // child is cancelled and joined when the header read returns.
        do {
            try Task.checkCancellation()
            try await check.connect()
            _ = try await check.read(exactly: 12)
        } catch { /* A failed greeting has no bearing on the original stream. */ }
        await check.close()
    }

    func read(upTo count: Int) async throws -> Data {
        try await driver.perform { $0.receive(count, exact: false, $1) }
    }

    /// Only the protected parser knows that no record or cursor is incomplete.
    /// Before presentation this is subject to the ordinary operation budget.
    func readNextProtectedRecord(upTo count: Int) async throws -> Data {
        try await driver.perform { $0.receive(count, exact: false, betweenRecords: true, $1) }
    }

    func desktopPresented() { driver.desktopPresented() }

    func send(_ data: Data) async throws {
        try await driver.perform { $0.send(data, $1) }
    }

    func peer() async -> SocketAddress? {
        await driver.onLoop { $0.ready ? $0.channel?.remoteAddress : nil }
    }

    /// A second adapter cannot take the checked socket, even if it has
    /// the same numeric destination.
    func claim(expected: SocketAddress) async throws {
        let _: Void = try await driver.perform { state, completion in
            guard state.ready else { return completion.resume(throwing: state.failure) }
            guard !state.claimed else { return completion.resume(throwing: Failure.consumed) }
            state.claimed = true
            guard state.channel?.remoteAddress == expected else {
                state.cancel()
                return completion.resume(throwing: Failure.endpoint)
            }
            completion.resume()
        }
    }

    func setDisconnectHandler(_ fn: (@Sendable (Failure) -> Void)?) async {
        await driver.onLoop { if $0.terminal == nil { $0.handler = fn } }
    }

    /// Only the owner that verified the protected control record may release
    /// the global setup deadline. In-flight I/O retains its own deadline.
    func protectedControlConfirmed() async throws {
        let _: Void = try await driver.perform { state, completion in
            guard state.ready else { return completion.resume(throwing: state.failure) }
            state.setup = nil
            state.schedule()
            completion.resume()
        }
    }

    func cancel() { driver.cancel() }
    var failedRemotely: Bool {
        get async { await driver.onLoop { $0.failedRemotely } }
    }
    func close() async {
        cancel()
        await driver.join()
    }

    /// Except for the synchronous cancellation fence, all mutable state and
    /// all Channel operations run on this one event loop.
    private final class Driver: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = ByteBuffer
        typealias Completion<T> = CheckedContinuation<T, Error>
        typealias Instant = ContinuousClock.Instant

        private struct Read {
            let count: Int
            let exact: Bool
            let betweenRecords: Bool
            let expiry: Instant
            let completion: Completion<Data>
        }

        private let loop = MultiThreadedEventLoopGroup.singleton.next()
        private let target: SocketAddress
        private let budget: Duration
        private let live: @Sendable () -> Bool
        private let lock = NSLock()
        private var cancelled = false
        private var locallyClosed: Bool { lock.withLock { cancelled } }
        var failure: Failure { locallyClosed ? .closed : terminal ?? .closed }
        private var consumed = false
        var claimed = false
        private var connecting = false
        private var openCompletion: Completion<SocketAddress>?
        private var readRequest: Read?
        private var checkedHandoff = false
        private weak var handoffGreeting: DesktopControlStream?
        // A record or cursor can span multiple short reads. Only the
        // parser's next empty boundary grants a new idle wait and budget.
        private var partialExpiry: Instant?
        private var presented = false
        private var writeRequest: (expiry: Instant, completion: Completion<Void>)?
        private var input = ByteBuffer()
        private var reading = false
        private var timer: Scheduled<Void>?
        private var waiters: [CheckedContinuation<Void, Never>] = []
        var setup: Instant?
        var channel: Channel?
        var terminal: Failure?
        private(set) var failedRemotely = false
        var handler: (@Sendable (Failure) -> Void)?

        init(target: SocketAddress, deadline: Instant, budget: Duration, live: @escaping @Sendable () -> Bool) {
            self.target = target
            self.setup = deadline
            self.budget = budget
            self.live = live
        }

        func onLoop<T: Sendable>(_ body: @escaping @Sendable (Driver) -> T) async -> T {
            await withCheckedContinuation { continuation in
                loop.execute { continuation.resume(returning: body(self)) }
            }
        }

        func perform<T: Sendable>(_ body: @escaping @Sendable (Driver, Completion<T>) -> Void) async throws -> T {
            try await withTaskCancellationHandler {
                let value: T = try await withCheckedThrowingContinuation { completion in
                    loop.execute { body(self, completion) }
                }
                try Task.checkCancellation()
                return value
            } onCancel: { self.cancel() }
        }

        func cancel() {
            let first = lock.withLock { () -> Bool in
                guard !cancelled else { return false }
                cancelled = true
                return true
            }
            if first { loop.execute { self.finish(.closed) } }
        }

        func join() async {
            await withCheckedContinuation { waiter in
                loop.execute {
                    self.waiters.append(waiter)
                    self.completeClose()
                }
            }
        }

        private func completeClose() {
            guard terminal != nil, !connecting, channel == nil else { return }
            let joined = waiters
            waiters.removeAll()
            for waiter in joined { waiter.resume() }
        }

        private func finish(_ reason: Failure, remote: Bool = false) {
            guard terminal == nil else { return }
            failedRemotely = remote && !locallyClosed
            // A failed dial or an active I/O operation reports its own error.
            // Only idle loss on an established connection needs a callback.
            let notify = remote && consumed && !connecting && !locallyClosed && openCompletion == nil
                && readRequest == nil && writeRequest == nil ? handler : nil
            terminal = reason
            handoffGreeting?.cancel()
            handler = nil
            timer?.cancel()
            timer = nil
            input = ByteBuffer()
            openCompletion?.resume(throwing: reason)
            openCompletion = nil
            readRequest?.completion.resume(throwing: reason)
            readRequest = nil
            writeRequest?.completion.resume(throwing: reason)
            writeRequest = nil
            channel?.close(promise: nil)
            completeClose()
            notify?(reason)
        }

        func desktopPresented() {
            loop.execute {
                guard self.ready, self.claimed, self.setup == nil, !self.presented else { return }
                // The control loop normally starts waiting before the first
                // UDP picture reaches the screen. Reassess that read too.
                self.presented = true
                self.schedule()
            }
        }

        private var nextDeadline: Instant? {
            let idle = presented && readRequest?.betweenRecords == true
            return [setup, idle ? nil : readRequest?.expiry, writeRequest?.expiry].compactMap { $0 }.min()
        }

        private func check() -> Bool {
            guard terminal == nil else { return false }
            guard !locallyClosed, live() else { finish(.closed); return false }
            if let nextDeadline, .now >= nextDeadline {
                finish(.deadline, remote: true)
                return false
            }
            return true
        }

        private static func delay(to end: Instant) -> TimeAmount {
            let time = min(.seconds(60), max(.zero, Instant.now.duration(to: end))).components
            return .nanoseconds(max(1, time.seconds * 1_000_000_000 + time.attoseconds / 1_000_000_000))
        }

        func schedule() {
            timer?.cancel()
            timer = nil
            guard terminal == nil, let nextDeadline else { return }
            timer = loop.scheduleTask(in: Self.delay(to: nextDeadline)) { [weak self] in
                guard let self, self.check() else { return }
                self.schedule()
            }
        }

        var ready: Bool { check() && !connecting && channel?.isActive == true }

        func greetingForSilentHeader() -> DesktopControlStream? {
            guard !checkedHandoff, claimed, ready, !presented, let setup,
                  let read = readRequest, read.exact, read.count == 24,
                  input.readableBytes == 0, channel?.remoteAddress == target else { return nil }
            checkedHandoff = true
            let limit = min(setup, read.expiry, .now + .milliseconds(500))
            let greeting = DesktopControlStream(target: target, until: limit, operationBudget: .milliseconds(500),
                                               live: { [weak self] in
                guard let self else { return false }
                return !self.locallyClosed && self.live()
            })
            handoffGreeting = greeting
            return greeting
        }

        func open(_ completion: Completion<SocketAddress>) {
            guard check() else { return completion.resume(throwing: failure) }
            guard !consumed else { return completion.resume(throwing: Failure.consumed) }
            consumed = true
            openCompletion = completion
            guard let deadline = setup, budget > .zero, budget <= .seconds(60),
                  let port = target.port, (1...65535).contains(port), target.ipAddress != nil
            else { return finish(.endpoint) }
            connecting = true
            schedule()
            ClientBootstrap(group: loop)
                .channelOption(ChannelOptions.autoRead, value: false)
                .channelOption(ChannelOptions.maxMessagesPerRead, value: 1)
                .channelOption(ChannelOptions.recvAllocator, value: FixedSizeRecvByteBufferAllocator(capacity: chunkLimit))
                .connectTimeout(Self.delay(to: min(deadline, .now + budget)))
                .channelInitializer { channel in
                    self.channel = channel
                    channel.closeFuture.whenComplete { _ in
                        self.channel = nil
                        if !self.connecting { self.finish(.closed, remote: true) }
                        self.completeClose()
                    }
                    guard self.check() else { return channel.eventLoop.makeFailedFuture(Failure.closed) }
                    return channel.pipeline.addHandler(self)
                }
                .connect(to: target).whenComplete { result in
                    self.connecting = false
                    defer { self.completeClose() }
                    guard self.check() else {
                        if case let .success(late) = result { late.close(promise: nil) }
                        return
                    }
                    switch result {
                    case let .failure(error):
                        if (error as? IOError)?.errnoCode == ECONNREFUSED { self.finish(.refused) }
                        else if case ChannelError.connectTimeout = error { self.finish(.deadline) }
                        else { self.finish(.transport) }
                    case let .success(connected):
                        guard connected.isActive, let peer = connected.remoteAddress, peer == self.target else {
                            return self.finish(.endpoint)
                        }
                        self.openCompletion = nil
                        completion.resume(returning: peer)
                        self.requestMore()
                    }
                }
        }

        func receive(_ count: Int, exact: Bool, betweenRecords: Bool = false, _ completion: Completion<Data>) {
            guard ready else { return completion.resume(throwing: failure) }
            guard count >= (exact ? 0 : 1), !exact || count <= transferLimit else {
                return completion.resume(throwing: Failure.bounds)
            }
            guard readRequest == nil else { return completion.resume(throwing: Failure.overlap) }
            if betweenRecords { partialExpiry = nil }
            readRequest = Read(count: exact ? count : min(chunkLimit, count), exact: exact, betweenRecords: betweenRecords,
                               expiry: partialExpiry ?? (.now + budget), completion: completion)
            deliver()
            requestMore()
            schedule()
        }

        private func deliver() {
            guard let request = readRequest, check() else { return }
            let available = min(input.readableBytes, request.count)
            guard request.exact ? available == request.count : available > 0 else { return }
            let data = input.readWithUnsafeReadableBytes { buffer in
                (available, Data(buffer.prefix(available)))
            }
            if input.readableBytes == 0 { input = ByteBuffer() }
            else { input.discardReadBytes() }
            if request.betweenRecords || (presented && partialExpiry == nil && !request.exact) {
                partialExpiry = .now + budget
            }
            readRequest = nil
            request.completion.resume(returning: data)
        }

        private func requestMore() {
            guard ready, !reading, readRequest != nil || input.readableBytes == 0 else { return }
            reading = true
            channel?.read()
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            guard check() else { return }
            handoffGreeting?.cancel()
            var bytes = unwrapInboundIn(data)
            guard bytes.readableBytes <= chunkLimit, input.readableBytes <= transferLimit else {
                return finish(.bounds, remote: true)
            }
            input.writeBuffer(&bytes)
            deliver()
        }

        func channelReadComplete(context: ChannelHandlerContext) {
            reading = false
            requestMore()
            schedule()
        }

        func channelInactive(context: ChannelHandlerContext) {
            if !connecting { finish(.closed, remote: true) }
            context.fireChannelInactive()
        }

        func errorCaught(context: ChannelHandlerContext, error: Error) {
            if !connecting { finish(.transport, remote: true) }
        }

        func send(_ data: Data, _ completion: Completion<Void>) {
            guard ready, let channel else { return completion.resume(throwing: failure) }
            guard data.count <= transferLimit else { return completion.resume(throwing: Failure.bounds) }
            guard writeRequest == nil else { return completion.resume(throwing: Failure.overlap) }
            writeRequest = (.now + budget, completion)
            schedule()
            let buffer = channel.allocator.buffer(bytes: data)
            guard check() else { return }
            channel.writeAndFlush(buffer).whenComplete { result in
                guard self.check(), let pending = self.writeRequest else { return }
                guard case .success = result else { return self.finish(.transport, remote: true) }
                self.writeRequest = nil
                pending.completion.resume()
                self.schedule()
            }
        }
    }
}
#endif
