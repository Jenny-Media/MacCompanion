#if os(iOS) && MACCOMPANION_VNC_DEVELOPMENT && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_PROTECTED_TRANSPORT_QA
import Foundation
@preconcurrency import NIO
import RFBProtocol
import RFBTransport

/// One attempt in the opt-in QA host. This wrapper owns no dialer, fallback,
/// credential store, clipboard, file transfer or upstream viewer.
@MainActor final class DesktopProtectedTransport {
    enum Failure: Error, Equatable { case peer, retired, key, denied, invalidHandshake }
    struct Display: Equatable {
        let stream, source: UInt32
        let generation: UInt64
        let preciseScroll: Bool
        let layout: HighPerformanceLayout
        var monitors: [TransportSession.MirrorMonitor] = []

        var regions: [UInt32: CGRect] {
            [source: CGRect(x: 0, y: 0, width: layout.width, height: layout.height)]
        }
    }
    enum Progress: Equatable {
        case desktop, verifiedControl, portOccupied, media(Int), initialCapture, display(Display)
        case cursor(Display, [TransportSession.CursorRectangle], UInt64)
        case decoderUnavailable(Display)
        case alternateSize(TransportSession.AlternateSize)
    }
    enum Unavailable: Equatable {
        case portOccupied, silent, decoder(Display), geometry(TransportSession.AlternateSize)
    }
    typealias Handler = @MainActor @Sendable (Progress) async throws -> Void
    typealias Current = @MainActor @Sendable () -> Bool
    typealias Media = @MainActor @Sendable (SocketAddress, Int) async throws -> Int32

    private let session: TransportSession
    private(set) var rejectedStep: TransportSession.RejectedStep?
    private let stream: DesktopControlStream
    private weak var parent: DesktopSSHSession?
    private var pendingVirtualExit = false
    private let current: Current
    private let layout: HighPerformanceLayout
    private let configuration: Configuration
    private var picture: DesktopProtectedPicture?
    private var firstPictureRecovery: Task<Void, Never>?
    private var lossObserver: Task<Void, Never>?
    private var lossRecovery: DesktopVideoLossRecovery?
    var videoInputBlocked: Bool { lossRecovery?.blocksInput == true }

    var completedPictures: UInt64 { picture?.videoProgress.complete ?? 0 }

    func refreshInlinePicture() async {
        guard !Task.isCancelled, current(), retirement == nil, picture?.acceptsVideo == true,
              !terminalFailure, lossRecovery?.allowsInlineRefresh != false else { return }
        await session.requestVideoKeyframe()
    }

    func presentedVideo(_ update: UInt64) {
        guard videoInputBlocked, current(), retirement == nil, picture?.acceptsVideo == true else { return }
        lossRecovery?.presented(update)
    }
    // Revoking a failed picture must not reopen input while its display
    // is still being released on the original control stream.
    private var retiredFailedPicture = false
    var pictureRevoked: Bool { retirement != nil || picture?.active == false }
    var terminalFailure: Bool { retiredFailedPicture || picture?.terminalFailure == true }
    private var unavailableDecoder: Display?
    var initialAudio: (packets: UInt64, wireBytes: UInt64)? {
        get async { await session.initialAudio }
    }
#if targetEnvironment(simulator)
    var firstCreationFailure: OSStatus?
    var pictureForTesting: DesktopProtectedPicture? { picture }
    var setupForTesting: (writes: Int, rejection: String?) {
        get async { (await session.initialSetupWrites, await session.rejectedStep?.rawValue) }
    }
#endif
    private var consumed = false
    private var retirement: Task<Bool, Never>?
    private var monitor: Task<Void, Never>?
    private let report: Handler
    private let ended: @MainActor @Sendable () -> Void
    @MainActor private final class Configuration {
        var expectedGeneration: UInt64 = 2
        var requested: HighPerformanceLayout?
        var ready = false
        var covered = false
        var display: Display?
        var alternate: TransportSession.AlternateSize?
    }

    init(parent: DesktopSSHSession, stream: DesktopControlStream, comparison: DesktopKeyComparison,
         password: String, layout: HighPerformanceLayout, isCurrent: @escaping Current,
         cursorClock: DesktopCursorClock? = nil,
         matched: @escaping @MainActor @Sendable () throws -> Void, report: @escaping Handler,
         ended: @escaping @MainActor @Sendable () -> Void,
         openMedia: @escaping Media) async throws {
        var expected = parent.peer
        expected.port = parent.screenSharingPort
        let live: Current = { [weak parent] in
            !Task.isCancelled && parent?.isActive == true && isCurrent()
        }
        guard live(), layout.fitsFixedProfile || layout.isPendingMirror, let port = UInt16(exactly: parent.screenSharingPort),
              port != 0 else {
            await stream.close()
            throw Failure.retired
        }
        let connection: DesktopRFBControl
        do {
            connection = try await DesktopRFBControl(open: stream, expected: expected)
        } catch DesktopControlStream.Failure.consumed {
            // Another owner already holds this stream.
            throw Failure.retired
        } catch {
            await stream.close()
            throw Failure.peer
        }
        guard live(), let host = DesktopRFBControl.numericHost(expected) else {
            await connection.close()
            throw Failure.retired
        }
        let peer = expected
        self.stream = stream
        self.parent = parent
        self.current = live
        self.layout = layout
        let configuration = Configuration()
        self.configuration = configuration
        self.report = report
        self.ended = ended
        let engine = TransportSession(host: host, port: port, password: password, username: parent.account,
            connection: connection, datagramProvider: { address, remote, local in
                guard address == host, remote == local, (5900...5902).contains(local) else { throw Failure.peer }
                var target = peer
                target.port = Int(remote)
                guard await live() else { throw Failure.retired }
                // The owner checks the current generation and protected
                // configuration again at adoption, after the actor hop.
                do {
                    return try await openMedia(target, Int(local))
                } catch DesktopMediaSocket.Failure.occupied {
                    guard await live() else { throw Failure.retired }
                    throw TransportSession.LocalMediaBindError.occupied
                } catch {
                    // The read loop interprets CancellationError as an
                    // already joined shutdown. Provider rejection must
                    // still notify the owner and can never grant fallback.
                    throw Failure.retired
                }
            }, directKeyCheck: { address, bytes in
                guard live() else { throw Failure.retired }
                guard address == host else { throw Failure.peer }
                guard comparison.consume(bytes, on: stream) else { throw Failure.key }
                try matched()
                guard live() else { throw Failure.retired }
            }, pointerRevision: { cursorClock?.sample() }, report: { stage in
                guard live() else { throw Failure.retired }
                switch stage {
                case let .cursor(rectangles, revision):
                    // Cursor messages between two virtual layouts have no
                    // current coordinate space. Never replay them on the new one.
                    if configuration.requested != nil && configuration.display == nil { return }
                    guard let display = configuration.display else { throw Failure.invalidHandshake }
                    try await report(.cursor(display, rectangles, revision))
                case .desktop: try await report(.desktop)
                case .verifiedControl: try await report(.verifiedControl)
                case .media(let port):
                    guard !configuration.ready else { throw Failure.invalidHandshake }
                    try await report(.media(Int(port)))
                    configuration.ready = true
                case .initialCapture:
                    guard configuration.ready, !configuration.covered else { throw Failure.invalidHandshake }
                    configuration.covered = true
                    try await report(.initialCapture)
                case .requestingDisplay:
                    // Revalidate ownership on the main actor after the coalescing delay.
                    guard configuration.ready else { throw Failure.retired }
                case let .physicalDisplay(width, height, scale, stream, source, preciseScroll, monitors):
                    let native = HighPerformanceLayout(id: UUID(), width: Int(width), height: Int(height),
                        scale: Int(scale), landscape: width >= height, mirror: true)
                    guard layout.isPendingMirror, native.fitsMirror, source != 0, configuration.ready,
                          !configuration.covered, configuration.display == nil else { throw Failure.invalidHandshake }
                    configuration.covered = true
                    try await report(.initialCapture)
                    guard live() else { throw Failure.retired }
                    let display = Display(stream: stream, source: source, generation: 1,
                                          preciseScroll: preciseScroll, layout: native, monitors: monitors)
                    configuration.display = display
                    try await report(.display(display))
                case let .virtualDisplay(width, height, generation, stream, source, preciseScroll):
                    let layout = configuration.requested ?? layout
                    guard !layout.mirror, configuration.ready, configuration.covered, configuration.display == nil,
                          generation == configuration.expectedGeneration, source != 0, width == layout.width, height == layout.height
                    else { throw Failure.invalidHandshake }
                    let confirmed = HighPerformanceLayout(id: UUID(), width: layout.width, height: layout.height,
                        scale: layout.scale, landscape: layout.landscape)
                    let display = Display(stream: stream, source: source,
                                          generation: generation, preciseScroll: preciseScroll, layout: confirmed)
                    configuration.display = display
                    try await report(.display(display))
                }
                guard live() else { throw Failure.retired }
            })
        self.session = engine
        do {
            if layout.isPendingMirror {
                try await engine.requestPhysicalDisplay()
                guard live() else { throw Failure.retired }
                return
            }
            // The requested size stays pending until the server confirms
            // virtual-display support. Do not equate staging with readiness.
            let result = try await engine.requestRemoteDisplaySize(
                pixelWidth: UInt16(layout.width), pixelHeight: UInt16(layout.height),
                pointWidth: UInt16(layout.width / 2), pointHeight: UInt16(layout.height / 2))
            guard result == .waitingForServerSupport, live() else { throw Failure.retired }
        } catch {
            await close()
            throw Failure.retired
        }
    }

    /// A completed handshake alone never authorizes a display or user input.
    func connect() async throws {
        guard !consumed, retirement == nil else { throw Failure.retired }
        consumed = true
        do {
            guard current() else { throw Failure.retired }
            try await session.connect()
            guard current(), retirement == nil else { throw Failure.retired }
            monitor = Task { [weak self, session] in
                for await event in session.events {
                    if Task.isCancelled { return }
                    switch event {
                    case .alternateVirtualSize(let size):
                        guard let self, self.retirement == nil else { return }
                        self.monitor = nil
                        do {
                            if self.layout.isPendingMirror {
                                guard self.current(), self.configuration.ready, !self.configuration.covered,
                                      size.width > 0, size.height > 0 else { throw Failure.invalidHandshake }
                                self.configuration.covered = true
                                try await self.report(.initialCapture)
                            }
                            // Evaluate the reply with the original orientation
                            // and scale. It never replaces the requested layout.
                            let requested = self.configuration.requested ?? self.layout
                            let candidate = HighPerformanceLayout(id: UUID(), width: Int(size.width),
                                height: Int(size.height), scale: requested.scale, landscape: requested.landscape)
                            guard self.current(), self.configuration.ready, self.configuration.covered,
                                  self.configuration.display == nil, self.picture == nil,
                                  self.configuration.alternate == nil, self.layout.isPendingMirror || candidate.fitsFixedProfile,
                                  candidate.width != requested.width || candidate.height != requested.height
                            else { throw Failure.invalidHandshake }
                            self.configuration.alternate = size
                            try await self.report(.alternateSize(size))
                        } catch {
                            await self.close()
                            self.ended()
                            return
                        }
                        await self.close()
                        return
                    case .localMediaPortOccupied:
                        guard let self, self.retirement == nil else { return }
                        // The read loop has exited the failed adoption. Leave
                        // this task out of the retirement it is about to join.
                        self.monitor = nil
                        do {
                            guard self.current(), !self.configuration.ready else { throw Failure.retired }
                            try await self.report(.portOccupied)
                        } catch {
                            self.ended()
                        }
                        await self.close()
                        return
                    case let .error(error):
                        let step = await session.rejectedStep
                        self?.rejectedStep = step
#if MACCOMPANION_DEVICE_TRIAL
                        // Never emit the error's associated message or server data.
                        let category: String
                        switch error {
                        case .connectionClosed: category = "closed"
                        case .timeout: category = "timeout"
                        case .ioError: category = "io"
                        case .unexpectedMessage: category = "unexpected"
                        case .unsupportedEncoding: category = "encoding"
                        case .protocolViolation: category = "protocol"
                        default: category = "transport"
                        }
                        print("DesktopControl \(step?.rawValue ?? category)")
#endif
                        break
                    // A busy Mac will not send a usable media offer on this
                    // connection. Retire it through the normal cleanup path.
                    case .appleMediaInUse, .disconnected:
                        let step = await session.rejectedStep
                        self?.rejectedStep = step
#if MACCOMPANION_DEVICE_TRIAL
                        print("DesktopControl \(step?.rawValue ?? "closed")")
#endif
                        break
                    default: continue
                    }
                    break
                }
                guard let self, !Task.isCancelled, self.retirement == nil else { return }
                self.ended()
                await self.close()
            }
        } catch {
#if MACCOMPANION_DEVICE_TRIAL
            let step = await session.rejectedStep
            print("DesktopControl \(step?.rawValue ?? "connect")")
#endif
            let failure: Failure
            if !current() || retirement != nil { failure = .retired }
            else if let known = error as? Failure { failure = known }
            else if error is MacAuthenticator.InvalidKeyResponse { failure = .key }
            else if case VNCProtocolError.authenticationFailed = error { failure = .denied }
            else { failure = .invalidHandshake }
            await close()
            throw failure
        }
    }

    /// The viewer has fenced ordinary input and drained held releases.
    /// Keep the channel and sockets, but revoke every old decoder callback.
    func resize(_ target: HighPerformanceLayout, replacing prior: Display) async throws {
        guard current(), consumed, retirement == nil, !terminalFailure,
              let picture, picture.active, !prior.layout.mirror, target.fitsFixedProfile,
              !target.matchesTarget(prior.layout), configuration.display == prior,
              prior.generation == configuration.expectedGeneration, prior.generation < .max,
              configuration.alternate == nil, unavailableDecoder == nil else { throw Failure.retired }
        configuration.display = nil
        configuration.expectedGeneration += 1
        configuration.requested = target
        self.picture = nil
        picture.revoke()
        let observer = cancelLossObserver()
        await cancelFirstPictureRecovery()?.value
        await observer?.value
        await Task.detached(priority: .userInitiated) { picture.stop() }.value
        guard current(), retirement == nil else { throw Failure.retired }
        try await session.resizeProtectedDisplay(stream: prior.stream, source: prior.source,
            generation: prior.generation, width: UInt16(target.width), height: UInt16(target.height))
    }

    /// A layout is supplied by a separate authority. Never construct a
    /// source map from packet arrival order or a decoded buffer's size.
    func installVideo(confirmed: HighPerformanceLayout, streamID: UInt32, regions: [UInt32: CGRect],
                      authenticated: @escaping @MainActor @Sendable () -> Void,
                      stalled: @escaping @MainActor @Sendable () -> Void = {},
                      foreground: @escaping Current = { true },
                      redraw: @escaping @MainActor @Sendable (UInt64) -> Void = { _ in },
                      deliver: @escaping @MainActor @Sendable (DesktopVideoUpdates.Complete) -> Void) async throws {
        guard current(), retirement == nil, consumed, configuration.ready, picture == nil else { throw Failure.retired }
        if let display = configuration.display {
            guard display.layout == confirmed, display.stream == streamID, display.regions == regions
            else { throw Failure.retired }
        } else {
#if targetEnvironment(simulator)
            guard !configuration.covered, confirmed == layout else { throw Failure.retired }
#else
            throw Failure.retired
#endif
        }
        let binding = try DesktopProtectedPicture(session: session, layout: confirmed, streamID: streamID,
            regions: regions, current: current, authenticated: { [weak self] in
                authenticated()
                self?.watchFirstPicture()
            }, deliver: { [weak self] update in
                self?.cancelFirstPictureRecovery()
                deliver(update)
            })
        picture = binding
        binding.observeLoss { [weak self, weak binding] in
            guard let self, let binding, self.picture === binding, self.current(),
                  self.retirement == nil, !binding.terminalFailure else { return }
            self.watchLoss(binding, stalled: stalled, foreground: foreground, redraw: redraw)
        }
        binding.observeTerminalFailure { [weak self, weak binding] in
            guard let self, let binding, self.picture === binding, binding.active, binding.terminalFailure,
                  self.current(), self.retirement == nil else { return }
            await self.close(releasing: self.configuration.display)
            self.ended()
        }
        binding.observeInitialFailure { [weak self, weak binding] unavailable in
            guard let self, let binding, self.picture === binding, binding.active, !binding.terminalFailure,
                  self.current(), self.retirement == nil else { return }
            do {
                guard unavailable, let display = self.configuration.display,
                      display.layout == confirmed, self.unavailableDecoder == nil else {
                    throw Failure.invalidHandshake
                }
                self.unavailableDecoder = display
                try await self.report(.decoderUnavailable(display))
            } catch {
                // An unrelated decode error may still leave the Mac owning
                // a display. Attempt a normal protected release before stop.
                await self.close()
                self.ended()
            }
        }
#if targetEnvironment(simulator)
        if let firstCreationFailure { binding.simulateFirstCreationFailure(firstCreationFailure) }
#endif
        do {
            try await binding.install(on: session)
            guard current(), retirement == nil, binding.active else { throw Failure.retired }
        } catch {
            await close()
            throw Failure.retired
        }
    }

    /// Receiving authenticated packets doesn't guarantee a complete HEVC
    /// reference picture. Ask for a new one on the existing protected stream
    /// only while the first complete update is missing. Keep the normal
    /// presentation deadline and never retry login or a failed decoder here.
    private func watchFirstPicture() {
        guard firstPictureRecovery == nil, let picture, configuration.display != nil else { return }
        firstPictureRecovery = Task { [weak self, weak picture] in
            for _ in 0..<3 {
                do { try await Task.sleep(for: .milliseconds(900)) }
                catch { return }
                guard let self, let picture, !Task.isCancelled, self.current(), self.picture === picture,
                      self.retirement == nil, picture.acceptsVideo, !picture.terminalFailure,
                      self.unavailableDecoder == nil else { return }
                await self.session.requestVideoKeyframe()
            }
        }
    }

    @discardableResult private func cancelFirstPictureRecovery() -> Task<Void, Never>? {
        guard let recovery = firstPictureRecovery else { return nil }
        firstPictureRecovery = nil
        recovery.cancel()
        return recovery
    }

    /// A gap can heal without intervention. Coalesce further notifications,
    /// and fence input only if new compressed pictures fail to decode.
    private func watchLoss(_ binding: DesktopProtectedPicture,
                           stalled: @escaping @MainActor @Sendable () -> Void,
                           foreground: @escaping Current,
                           redraw: @escaping @MainActor @Sendable (UInt64) -> Void) {
        guard lossObserver == nil, configuration.display != nil else { return }
        lossRecovery = DesktopVideoLossRecovery(binding.videoProgress)
        lossObserver = Task { [weak self, weak binding] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: DesktopVideoLossRecovery.interval) }
                catch { return }
                guard let self, let binding, !Task.isCancelled, self.current(), self.picture === binding,
                      self.retirement == nil, binding.acceptsVideo, !binding.terminalFailure,
                      self.unavailableDecoder == nil else { return }
                // A gap can precede delivery of the first queued picture.
                // Let startup own requests until then, but retain the signal.
                if self.firstPictureRecovery != nil { continue }
                let wasBlocked = self.videoInputBlocked
                let visible = foreground()
                switch self.lossRecovery?.sample(binding.videoProgress, foreground: visible) {
                case .observe: continue
                case .redraw(let threshold): redraw(threshold)
                case .refresh:
                    if !wasBlocked { stalled() }
                    guard !Task.isCancelled, self.current(), self.picture === binding,
                          self.retirement == nil, binding.acceptsVideo, !binding.terminalFailure else { return }
                    await self.session.requestVideoKeyframe()
                case .exhausted:
                    // Retirement joins this task, so relinquish its handle first.
                    self.lossObserver = nil
                    await self.close(releasing: self.configuration.display)
                    self.ended()
                    return
                case .finish, nil:
                    self.lossObserver = nil
                    self.lossRecovery = nil
                    return
                }
            }
        }
    }

    private func cancelLossObserver() -> Task<Void, Never>? {
        let observer = lossObserver
        lossObserver = nil
        lossRecovery = nil
        observer?.cancel()
        return observer
    }

    /// The transport rechecks the exact cause before and after shutdown.
    /// A concurrent close may join but never earn a second permission.
    func retireIfUnavailable(_ reason: Unavailable) async -> Bool {
        let eligible: Bool
        switch reason {
        case .geometry(let size):
            eligible = configuration.ready && configuration.covered && configuration.alternate == size &&
                configuration.display == nil && picture == nil
        case .decoder(let display):
            eligible = configuration.ready && configuration.covered && configuration.display == display &&
                unavailableDecoder == display && picture?.active == true && !terminalFailure
        case .portOccupied, .silent:
            eligible = configuration.ready == (reason == .silent) && !configuration.covered &&
                configuration.display == nil && picture == nil
        }
        guard retirement == nil, eligible else {
            await close()
            return false
        }
        return await retire(check: reason)
    }

    func write(_ events: [PresentedInputEvent], for display: Display, exitRelease: Bool = false,
               validEpoch: @escaping @Sendable () -> Bool,
               admitted: @escaping Current) async throws {
        guard let picture, !picture.terminalFailure else { throw Failure.retired }
        let valid: @Sendable () -> Bool = {
            validEpoch() && picture.active && !picture.terminalFailure
        }
        try await session.sendPresentedInput(events, stream: display.stream,
            source: display.source, generation: display.generation, validEpoch: valid) { [weak self] in
                guard let self, self.retirement == nil, (exitRelease || self.current()), self.picture === picture, valid(),
                      self.configuration.display == display else { return false }
                return admitted()
            }
    }

    // Exit only. An accepted virtual request can precede its first source
    // packet. The engine checks the sent request and the protected epoch
    // again inside disconnect(). This never qualifies as a clean handoff.
    func reserveVirtualExit() {
        guard retirement == nil, !layout.mirror, configuration.ready, configuration.covered,
              parent?.isActive == true, !terminalFailure else { return }
        pendingVirtualExit = true
    }

    var canFinishVirtualExit: Bool { pendingVirtualExit && parent?.isActive == true }

    func close(releasing display: Display? = nil) async {
        let owned = configuration.ready && configuration.covered && configuration.display == display &&
            picture?.active == true
        _ = await retire(check: nil, presented: owned ? display : nil)
    }

    // Stage 131 can also be raised before the engine attempts a display
    // release. Keep the first failing check without logging session data.
    enum ReleaseCheck: String {
        case owner, display, picture, configuration, coverage, retiring, terminalDecoder
        case transportDisplay, noTransportResult
    }
    private var rejectedRelease: ReleaseCheck?
    private(set) var decoderFailedDuringRelease = false

    var releaseFailure: (stage: Int, check: ReleaseCheck?) {
        get async {
            switch await session.releaseIssue {
            case .display: (131, .transportDisplay)
            case nil: (131, rejectedRelease ?? .noTransportResult)
            case .media: (132, nil)
            case .control: (133, nil)
            case .wake: (134, nil)
            case .shutdown: (135, nil)
            case .layoutReply: (136, nil)
            case .mediaReply: (137, nil)
            case .record: (138, nil)
            case .partial: (139, nil)
            case .closed: (140, nil)
            case .changed: (141, nil)
            }
        }
    }

    private func releaseRejection(_ display: Display) -> ReleaseCheck? {
        guard current() else { return .owner }
        guard configuration.display == display else { return .display }
        guard retirement == nil else { return .retiring }
        guard picture?.active == true else { return .picture }
        guard configuration.ready else { return .configuration }
        guard configuration.covered else { return .coverage }
        return nil
    }

    func beginPause(_ display: Display) -> ReleaseCheck? {
        if let rejection = releaseRejection(display) { return rejection }
        guard let picture, picture.beginRelease() else {
            return terminalFailure ? .terminalDecoder : .picture
        }
        return nil
    }

    func retirePresented(_ display: Display, resizing: Bool) async -> Bool {
        if let rejection = releaseRejection(display) {
            rejectedRelease = rejection
            await close()
            return false
        }
        return await retire(check: nil, presented: display, resizing: resizing)
    }

    func retireResize(_ target: HighPerformanceLayout) async -> Bool {
        guard retirement == nil, current(), !terminalFailure,
              configuration.requested == target else { return false }
        if let display = configuration.display {
            return await retirePresented(display, resizing: true)
        }
        return await retire(check: nil, pendingResize: configuration.expectedGeneration)
    }

    private func retire(check: Unavailable?, presented: Display? = nil, resizing: Bool = false,
                        pendingResize: UInt64? = nil) async -> Bool {
        if let retirement {
            _ = await retirement.value
            return false
        }
        monitor?.cancel()
        monitor = nil
        decoderFailedDuringRelease = picture?.decoderFailedDuringRelease == true
        retiredFailedPicture = terminalFailure
        picture?.revoke()
        let recovery = cancelFirstPictureRecovery()
        let observer = cancelLossObserver()
        // A live, configured session may still own a virtual display. Its
        // protected wake message needs the original stream on normal stop.
        if check == nil && presented == nil && !canFinishVirtualExit && (!configuration.ready || !current()) {
            stream.cancel()
        }
        let task = Task { [session, stream, picture] in
            await recovery?.value
            await observer?.value
            let safe: Bool
            switch check {
            case .geometry(let size):
                safe = await session.retireAlternateSize(size)
            case .decoder(let display):
                safe = await session.retireReplacementForDecoder(stream: display.stream, source: display.source)
            case .portOccupied, .silent:
                safe = await session.retireBeforeCapture(portOccupied: check == .portOccupied)
            case nil:
                if let pendingResize {
                    safe = await session.retirePendingResize(generation: pendingResize)
                } else if let presented {
                    safe = await session.retireConfirmedDisplay(stream: presented.stream, source: presented.source,
                                                               resizing: resizing)
                } else {
                    await session.disconnect()
                    safe = false
                }
            }
            await stream.close()
            if let picture { await Task.detached(priority: .userInitiated) { picture.stop() }.value }
            // An Apple FIN can reach the stream before the engine finishes
            // draining the last control record. Never hand off that failure.
            if check != nil, await stream.failedRemotely { return false }
            return safe
        }
        retirement = task
        picture = nil
        return await task.value
    }
}
#endif
