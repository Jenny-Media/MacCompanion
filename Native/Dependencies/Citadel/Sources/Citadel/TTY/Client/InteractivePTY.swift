import Logging
import NIO
@preconcurrency import NIOSSH

/// All mutable state is confined to the SSH child's event loop. The setup deadline
/// covers channel creation, request writes and the peer's request acknowledgements.
final class InteractivePTY: @unchecked Sendable {
    static let highWatermark = 256 * 1024
    static let lowWatermark = 128 * 1024

    private enum Phase { case opening, requesting, ready, finished }
    private let loop: EventLoop
    private let ready: EventLoopPromise<Channel>
    private var deadline: Scheduled<Void>?
    private var phase = Phase.opening
    private var channel: Channel?
    private var requests: ArraySlice<(event: any Sendable, wantsReply: Bool)>
    private var awaitingReply = false
    private var exitStatus: Int?
    private var signalled = false

    private var output = CircularBuffer<ExecCommandOutput>()
    private(set) var bufferedBytes = 0
    private var paused = false
    private var reader: EventLoopPromise<ExecCommandOutput?>?
    private var closing: EventLoopPromise<Int?>?
    private var endError: Error?

    init(loop: EventLoop, request: SSHChannelRequestEvent.PseudoTerminalRequest,
         environment: [SSHChannelRequestEvent.EnvironmentRequest]) {
        self.loop = loop
        self.ready = loop.makePromise(of: Channel.self)
        var pty = request
        pty.wantReply = true
        self.requests = ArraySlice(environment.map { ($0, $0.wantReply) })
        self.requests.append((pty, true))
        self.requests.append((SSHChannelRequestEvent.ShellRequest(wantReply: true), true))
    }

    func open(session: SSHClientSession, logger: Logger, timeout: TimeAmount) async throws -> Channel {
        loop.execute { [self] in
            guard self.phase == .opening else { return }
            self.deadline = self.loop.scheduleTask(in: timeout) {
                self.finish(error: ChannelError.connectTimeout(timeout), closeChild: true)
            }
            let opened = self.loop.makePromise(of: Channel.self)
            session.sshHandler.value.createChannel(opened) { [self] channel, _ in
                guard self.phase == .opening else { return self.loop.makeFailedFuture(ChannelError.ioOnClosedChannel) }
                self.channel = channel
                return channel.pipeline.addHandler(ExecCommandHandler(logger: logger) { [weak self] _, event in
                    self?.receive(event)
                })
            }
            opened.futureResult.whenComplete { [weak self] result in
                switch result {
                case .success(let child):
                    guard let self, self.phase == .opening else { child.close(promise: nil); return }
                    self.phase = .requesting
                    self.sendNextRequest()
                case .failure(let error):
                    self?.finish(error: error, closeChild: true)
                }
            }
        }
        return try await ready.futureResult.get()
    }

    private func sendNextRequest() {
        guard phase == .requesting, let channel else { return }
        guard let request = requests.popFirst() else {
            phase = .ready
            deadline?.cancel()
            deadline = nil
            ready.succeed(channel)
            return
        }
        // RFC 4254 replies carry no request identifier. Keep at most one
        // acknowledged request outstanding, including optional environment requests.
        awaitingReply = request.wantsReply
        let written = loop.makePromise(of: Void.self)
        channel.triggerUserOutboundEvent(request.event, promise: written)
        written.futureResult.whenComplete { result in
            switch result {
            case .failure(let error): self.finish(error: error, closeChild: true)
            case .success where !request.wantsReply: self.sendNextRequest()
            case .success: break
            }
        }
    }

    private func receive(_ event: ExecCommandHandler.Output) {
        guard phase != .finished else { return }
        switch event {
        case .channelSuccess:
            guard phase == .requesting, awaitingReply else { return }
            awaitingReply = false
            sendNextRequest()
        case .stdout(let bytes): append(.stdout(bytes), count: bytes.readableBytes)
        case .stderr(let bytes): append(.stderr(bytes), count: bytes.readableBytes)
        case .exit(let status): exitStatus = status
        case .signal: signalled = true
        case .eof(let error):
            if let error { finish(error: error, closeChild: true) }
            else if signalled { finish(error: SSHClient.CommandSignalled(), closeChild: false) }
            else if let exitStatus, exitStatus != 0 {
                finish(error: SSHClient.CommandFailed(exitCode: exitStatus), closeChild: false)
            } else { finish(error: nil, closeChild: false) }
        }
    }

    private func append(_ item: ExecCommandOutput, count: Int) {
        guard count > 0 else { return }
        if let reader {
            self.reader = nil
            reader.succeed(item)
            return
        }
        output.append(item)
        bufferedBytes += count
        if !paused, bufferedBytes >= Self.highWatermark, let channel {
            paused = true
            // setOption on the SSH child's own loop takes effect before the next
            // automatic read. One in-flight SSH receive window may still drain.
            channel.setOption(ChannelOptions.autoRead, value: false).whenFailure {
                self.finish(error: $0, closeChild: true)
            }
        }
    }

    func next() async throws -> ExecCommandOutput? {
        try Task.checkCancellation()
        return try await loop.flatSubmit {
            if let item = self.output.popFirst() {
                switch item {
                case .stdout(let bytes), .stderr(let bytes): self.bufferedBytes -= bytes.readableBytes
                }
                if self.paused, self.bufferedBytes <= Self.lowWatermark, let channel = self.channel {
                    self.paused = false
                    channel.setOption(ChannelOptions.autoRead, value: true).whenComplete { result in
                        switch result {
                        case .success: channel.read()
                        case .failure(let error): self.finish(error: error, closeChild: true)
                        }
                    }
                }
                return self.loop.makeSucceededFuture(item)
            }
            if self.phase == .finished {
                if let error = self.endError { return self.loop.makeFailedFuture(error) }
                return self.loop.makeSucceededFuture(nil)
            }
            guard self.reader == nil else { return self.loop.makeFailedFuture(ChannelError.inappropriateOperationForState) }
            let reader = self.loop.makePromise(of: ExecCommandOutput?.self)
            self.reader = reader
            return reader.futureResult
        }.get()
    }

    func cancel() {
        loop.execute { self.finish(error: CancellationError(), closeChild: true) }
    }

    func abort(_ error: Error) async {
        _ = try? await loop.submit { self.finish(error: error, closeChild: true) }.get()
    }

    func close() async throws -> Int? {
        try await loop.flatSubmit {
            guard let channel = self.channel else { return self.loop.makeSucceededFuture(self.exitStatus) }
            // On a normal early return, preserve exit/status events until the
            // remote close. Cancellation can release this wait independently.
            let closing = self.loop.makePromise(of: Int?.self)
            self.closing = closing
            channel.close(promise: nil)
            return closing.futureResult
        }.get()
    }

    private func finish(error: Error?, closeChild: Bool) {
        guard phase != .finished else { return }
        let wasReady = phase == .ready
        phase = .finished
        deadline?.cancel()
        deadline = nil
        if !wasReady { ready.fail(error ?? CitadelError.channelFailure) }
        endError = error
        if let reader {
            self.reader = nil
            if let error { reader.fail(error) } else { reader.succeed(nil) }
        }
        if let closing {
            self.closing = nil
            if closeChild, let error { closing.fail(error) } else { closing.succeed(exitStatus) }
        }
        if closeChild { channel?.close(promise: nil) }
        channel = nil
    }
}
