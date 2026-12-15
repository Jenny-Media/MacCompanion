#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Crypto
import Observation
#if os(iOS)
import UIKit
#endif
@preconcurrency import Citadel
@preconcurrency import NIO
@preconcurrency import NIOSSH

/// The POSIX parent socket owns the app's foreground/background read policy.
/// An SSH child can request a parent read explicitly even while auto-read is off.
final class TerminalSocketReadGate: ChannelOutboundHandler, Sendable {
    typealias OutboundIn = ByteBuffer

    func read(context: ChannelHandlerContext) {
        do {
            guard let options = context.channel.syncOptions else { throw ChannelError.operationUnsupported }
            if try options.getOption(ChannelOptions.autoRead) { context.read() }
        } catch {
            context.fireErrorCaught(error)
        }
    }
}

final class TerminalSocketOwner: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var descriptor: Int32 = -1
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func register(_ fd: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
        guard !cancelled else { return false }
        if fd >= 0 { descriptor = dup(fd) }
        return true
    }
    func cancel() {
        lock.lock(); cancelled = true
        if descriptor >= 0 { shutdown(descriptor, SHUT_RDWR); Darwin.close(descriptor); descriptor = -1 }
        lock.unlock()
    }
    deinit { cancel() }
}

/// Reports the address entering the resolver while the existing dialer tries the saved routes.
func connectDirectSocket(addresses: [String], port: Int, cancelled: @escaping @Sendable () -> Bool,
                         registerSocket: @escaping @Sendable (Int32) -> Bool,
                         report: @escaping @MainActor @Sendable (String, CompanionVNCRouteResult, Int) -> Void = { _, _, _ in },
                         attemptingAddress: @escaping @MainActor @Sendable (String) -> Void) async -> (Int32, Int, Int) {
    // Eight routes, each with a start and a result. Preserve both in order
    // even when the main actor is busy through several fast misses.
    enum Event: Sendable {
        case started(String)
        case finished(String, CompanionVNCRouteResult, Int)
    }
    let attempts = AsyncStream<Event>.makeStream(bufferingPolicy: .bufferingOldest(16))
    let publishAttempts = Task { @MainActor in
        for await event in attempts.stream {
            switch event {
            case .started(let address): attemptingAddress(address)
            case let .finished(address, result, ms): report(address, result, ms)
            }
        }
    }
    let result = await Task.detached(priority: .userInitiated) {
        var failure = 0, connectedIndex = 0
        let fd = CompanionVNCConnectAddressesReporting(addresses, port, cancelled, registerSocket, { number, _ in
            attempts.continuation.yield(.started(addresses[Int(number) - 1]))
        }, { number, result, ms in
            attempts.continuation.yield(.finished(addresses[Int(number) - 1], result, ms))
        }, &failure, &connectedIndex)
        return (fd, failure, connectedIndex)
    }.value
    attempts.continuation.finish()
    // Drain pending updates before the caller can move to verification or show a failure.
    await publishAttempts.value
    return result
}

/// Runs on the SSH event loop and forwards the original authentication offer
/// unchanged. UI observation never blocks login or owns its promise.
final class TerminalAuthenticationProgress: NIOSSHClientUserAuthenticationDelegate {
    let authentication: SSHAuthenticationMethod
    let started: @MainActor @Sendable () -> Void
    init(authentication: SSHAuthenticationMethod, started: @escaping @MainActor @Sendable () -> Void) {
        self.authentication = authentication; self.started = started
    }
    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        Task { @MainActor [started] in started() }
        authentication.nextAuthenticationType(availableMethods: availableMethods, nextChallengePromise: nextChallengePromise)
    }
}

final class TerminalHostValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let validate: @MainActor @Sendable (String) async throws -> Void
    init(validate: @escaping @MainActor @Sendable (String) async throws -> Void) { self.validate = validate }
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let key = String(openSSHPublicKey: hostKey)
        Task { @MainActor in
            do { try await validate(key); validationCompletePromise.succeed(()) }
            catch { validationCompletePromise.fail(error) }
        }
    }
}

// The writer contains only NIO's thread-safe Channel and no mutable state.
private struct TerminalWriter: @unchecked Sendable {
    let value: TTYStdinWriter
    func write(_ bytes: [UInt8]) async throws { try await value.write(ByteBuffer(bytes: bytes)) }
    func resize(columns: Int, rows: Int) async throws { try await value.changeSize(cols: columns, rows: rows, pixelWidth: 0, pixelHeight: 0) }
}
enum TerminalConnectionFailure: Error, Equatable { case lookup, socket, setupResponse, pausedOutputLimit }

private enum TerminalPTY {
    nonisolated static func run(client: SSHClient, columns: Int, rows: Int,
        ready: @escaping @MainActor @Sendable (TerminalWriter) throws -> Void,
        output: @escaping @MainActor @Sendable ([UInt8]) throws -> Void) async throws -> Int? {
        let request = SSHChannelRequestEvent.PseudoTerminalRequest(wantReply: true, term: "xterm-256color",
            terminalCharacterWidth: columns, terminalRowHeight: rows, terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: .init([.ECHO: 1]))
        return try await client.withPTY(request) { stream, writer in
            try await ready(TerminalWriter(value: writer))
            for try await item in stream {
                try Task.checkCancellation()
                switch item { case .stdout(let buffer), .stderr(let buffer): try await output(Array(buffer.readableBytesView)) }
            }
        }
    }
}

@MainActor @Observable final class DirectTerminalSession {
    @ObservationIgnored var connectionEstablished: (@MainActor () -> Bool)?
    /// False for an intentional temporary Quick Connect session.
    @ObservationIgnored var saveMacRequested = true
    static let maximumPausedOutputBytes = 1_048_576
    static let maximumQueuedInputBytes = 65_536
    // Native windows admit input independently of other active scenes.
    var inputAvailable: @MainActor () -> Bool = { true }
    var suspendInput: (@MainActor () -> Void)?
    var finishControlsCustomization: (@MainActor () -> Void)?
    private enum Lifecycle {
        case active
        case inactive
        case pausing(UUID, resumeRequested: Bool)
        case paused(UUID)
        case resuming(UUID)

        var pauseID: UUID? {
            switch self {
            case .pausing(let id, _), .paused(let id), .resuming(let id): id
            case .active, .inactive: nil
            }
        }
        var awaitingPause: Bool { if case .pausing = self { true } else { false } }
    }
    private var lifecycle = Lifecycle.active
    var suspended: Bool { lifecycle.pauseID != nil }
    private var inputInactive: Bool { if case .inactive = lifecycle { true } else { false } }
    private(set) var activity: VNCSessionActivityController?
    private var pausedOutput: [UInt8] = []
    var pausedOutputByteCount: Int { pausedOutput.count }
    private var pauseWork: Task<Void, Never>?
    private var resumeWork: Task<Void, Never>?
    private var pauseDeadline: Task<Void, Never>?
    #if os(iOS)
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var customSequenceOwner: (id: UUID, epoch: UUID, completion: @MainActor (String?) -> Void)?
    @ObservationIgnored private var controlsWriteGeneration: UUID?
    @ObservationIgnored private var controlsGeneration = UUID()
    private var customSequenceTask: Task<Void, Never>?
    var isSendingCustomSequence: Bool { customSequenceOwner?.epoch == writeGeneration }
    /// Cancel keeps this lease; stop, background and replacement input retire it.
    var keyboardPresentationEpoch: UUID { writeGeneration }
    var textSendNotice: DirectRecoveryNotice?
    func interruptComposedText() {
        textSendNotice = .init(reason: .inputPaused, title: "Check the sent text",
            message: "Sending text was interrupted. It may have been partially sent. Check your Mac before sending it again; input won’t be replayed.")
    }
    #endif
    private var writeGeneration = UUID()
    #if os(iOS) || os(visionOS)
    var outputGeneration: UUID { generation }
    #endif
    #if os(iOS)
    var prepareTerminal: (@MainActor (UUID) -> Void)?
    #endif
    #if os(macOS) || os(visionOS)
    private var nativeInputReleaseTail: Task<Void, Never>?
    private var nativeInputReleaseBytes = 0
    #endif
    private let activityDefaults: UserDefaults
    private let activityBackend: any RemoteSessionActivityBackend
    var reloadKeyboard: (@MainActor () -> Void)?
    var toggleKeyboard: (@MainActor () -> Void)?
    var keyboardVisible = false
    #if DEBUG
    // Hosted SSH tests can fail an advisory write before the peer's exit arrives.
    var resizeForTesting: ((Int, Int) async throws -> Void)?
    #endif
    struct TrustRequest: Identifiable { let id = UUID(); let fingerprint: String }
    private(set) var mac: DirectMacRecordV1
    private(set) var macRemoved = false
    @ObservationIgnored private var removalObserver: DirectMacRemovalObservation?
    var status = "Sign in to Remote Login"
    #if os(iOS)
    let connectionProgress = DirectConnectionProgressState()
    #endif
    #if os(macOS)
    private(set) var savedPasswordForConnection = false
    #endif
    var connecting = false
    var connected = false
    private(set) var attemptingAddress: String? {
        didSet {
            #if os(iOS)
            connectionProgress.recordRouteAddress(attemptingAddress)
            #endif
        }
    }
    var connectionStatus: String { attemptingAddress.map(DirectConnectionEndpoint.tryingLabel) ?? status }
    private(set) var activeEndpoint: DirectConnectionEndpoint?
    private(set) var connectionSummary = DirectConnectionSummary(service: .terminal)
    private(set) var completedNormally = false
    var trust: TrustRequest?
    var installedKey: UUID?
    var recovery: DirectRecoveryNotice?
    var controlsRecovery: DirectRecoveryNotice?
    private(set) var setupPhase = TerminalSetupPhase.notSent
    private(set) var phase = "Ready"
    private var settingUp = false
    private var identityDetails: [DirectRecoveryNotice.Detail] = []
    static func reason(for error: Error, keyLogin: Bool) -> DirectRecoveryNotice.Reason {
        if let failure = error as? TerminalSecretStore.Failure {
            switch failure {
            case .changedKey: return .serverChanged
            case .rejectedKey: return .connectionCancelled
            case .locked, .storage: return .savedDataUnavailable
            case .network: return .macUnreachable
            }
        }
        if let failure = error as? TerminalConnectionFailure {
            switch failure { case .lookup: return .addressNotFound; case .socket: return .macUnreachable; case .setupResponse, .pausedOutputLimit: return .terminalConnection }
        }
        if let failure = error as? SSHClientError {
            switch failure {
            case .allAuthenticationOptionsFailed: return keyLogin ? .keyRejected : .loginRejected
            case .unsupportedPasswordAuthentication, .unsupportedPrivateKeyAuthentication, .unsupportedHostBasedAuthentication: return .unsupportedConnection
            case .channelCreationFailed: return .terminalConnection
            }
        }
        if error is AuthenticationFailed { return keyLogin ? .keyRejected : .loginRejected }
        return .terminalConnection
    }
    private func present(_ reason: DirectRecoveryNotice.Reason, message: String? = nil, stage: String? = nil) {
        #if os(iOS)
        let message = reason == .terminalEnded
            ? textSendNotice.map { (message ?? DirectRecoveryNotice.make(reason).message) + " " + $0.message } ?? message : message
        #endif
        recovery = .make(reason, message: message, details: (reason == .serverChanged ? identityDetails : []) + [.init(name: "Service", value: "Remote Login (SSH)"),
            .init(name: "SSH port", value: String(mac.sshPort)), .init(name: "Stage", value: stage ?? phase)])
        if !connecting && !connected && reason != .setupVerified {
            connectionSummary.status = .stopped
            connectionSummary.stage = stage ?? phase
            connectionSummary.failure = reason
        }
        status = recovery?.title ?? ""
    }
    var setupProgress: String {
        switch setupPhase {
        case .notSent: return "Connecting for setup…"
        case .sent: return "Adding the public key…"
        case .acknowledged: return "Public key added · Testing key login…"
        case .verified: return "Key login verified · Saving preference…"
        }
    }
    private func presentSetupFailure(_ outcome: TerminalSetupPhase, cause: DirectRecoveryNotice.Reason? = nil, stage: String) {
        var message: String? = nil
        if let cause {
            let explanation = DirectRecoveryNotice.make(cause)
            if outcome == .acknowledged {
                message = "The public key is on this Mac, but the automatic key-only login test failed. " + explanation.message + " Your previous preferred login is kept."
            } else if outcome == .notSent {
                message = "No public key installation command was sent. " + explanation.message
            }
        }
        present(outcome.failure, message: message, stage: stage)
        if let cause { recovery?.details.append(.init(name: "Cause", value: DirectRecoveryNotice.make(cause).title)) }
    }
    func clearRecovery() {
        recovery = nil
        if !connecting && !connected {
            connectionSummary = .init(service: .terminal, technicalDetails: connectionSummary.technicalDetails)
        }
        status = "Sign in to Remote Login"
    }
    func cancelConnection() {
        let settingUp = self.settingUp, outcome = setupPhase, stage = phase
        stopForRecovery()
        if settingUp { presentSetupFailure(outcome, stage: "Cancelled · " + stage) }
        else { present(.connectionCancelled, message: "The connection was cancelled. Your login fields are kept.", stage: stage) }
    }
    /// Cancel an active setup and keep its outcome visible before the sheet closes.
    func requestSetupDismissal() -> Bool {
        if connecting { cancelConnection(); return false }
        stop()
        return true
    }
    func testKeyLogin(username: String, target: TerminalNamedKey) {
        connect(username: username, password: "", remember: false, installation: target, verificationOnly: true)
    }
    var received: (([UInt8]) -> Void)?
    private var trustReply: CheckedContinuation<Bool, Never>?
    private var work: Task<Void, Never>?
    private var writeTail: Task<Void, Never>?
    private var queuedBytes = 0
    #if os(iOS)
    private var accessLease: UUID?
    #endif
    #if os(iOS) || os(macOS)
    private let accessOwnerID = UUID()
    private var authenticatedAccount = ""
    private var authenticatedKeyID: UUID?
    var filesContext: DirectFilesConnectionContext? {
        guard connected, let client, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return nil }
        let token = generation
        return .init(client: client, macID: mac.id, ownerID: accessOwnerID, account: authenticatedAccount, keyID: authenticatedKeyID, generation: token,
                     endpoint: activeEndpoint,
                     isCurrent: { [weak self] in
                         guard let self else { return false }
                         return self.connected && self.generation == token && !self.macRemoved &&
                             DirectAppLockV1.shared.canAccess && DirectClientPlatformV1.sessionAvailable
                     })
    }
    #endif
    private var client: SSHClient?
    private var channel: Channel?
    private var writer: TerminalWriter?
    private var socketOwner: TerminalSocketOwner?
    private var generation = UUID()
    private var columns = 80
    private var rows = 24
    init(mac: DirectMacRecordV1, activityDefaults: UserDefaults = .standard, activityBackend: any RemoteSessionActivityBackend = ActivityKitSessionBackend(),
         libraryURL: URL = DirectMacLibraryV1.defaultURL) {
        self.mac = mac; self.activityDefaults = activityDefaults; self.activityBackend = activityBackend
        removalObserver = DirectMacRemovalObservation(macID: mac.id, libraryURL: libraryURL) { [weak self] in
            guard let self else { return }
            self.macRemoved = true; self.stop()
        }
    }
    func updateMac(_ record: DirectMacRecordV1) { if record.id == mac.id { mac = record } }
    #if os(macOS)
    func connect(username: String, key: TerminalSSHKey, fileSelection: MacSSHKeyFileStore.LoginSelection) {
        guard fileSelection.macID == mac.id, fileSelection.file.fingerprint == key.fingerprint else {
            present(.savedDataUnavailable); return
        }
        connect(username: username, password: "", remember: false, key: key, installation: nil, verificationOnly: false,
                rememberFileAccount: { try MacSSHKeyFileStore.rememberAccount(username, selection: fileSelection) })
    }
    #endif
    func connect(username: String, password: String, remember: Bool, key: TerminalSSHKey? = nil,
                 installation: TerminalNamedKey? = nil, verificationOnly: Bool = false) {
        connect(username: username, password: password, remember: remember, key: key, installation: installation,
                verificationOnly: verificationOnly, rememberFileAccount: nil)
    }
    private func connect(username: String, password: String, remember: Bool, key: TerminalSSHKey?, installation: TerminalNamedKey?,
                         verificationOnly: Bool, rememberFileAccount: (@MainActor () throws -> Void)?) {
        guard !macRemoved, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable, !connecting, !connected else { return }
        connectionSummary = .init(service: .terminal)
        phase = "Checking login"
        let loginKey = verificationOnly ? installation?.key : key
        #if os(iOS)
        if installation != nil, DirectMacConnections.shared.isActive(mac.id) {
            present(.savedDataUnavailable, message: "Disconnect this Mac before setting up an SSH key."); return
        }
        do { try DirectMacAccessStore.checkConnection(macID: mac.id, username: username, password: password, key: loginKey, ssh: true, ownerID: accessOwnerID) }
        catch { present(.savedDataUnavailable, message: "Disconnect this Mac before changing its login."); return }
        #endif
        guard !username.isEmpty, (loginKey != nil || !password.isEmpty), username.utf8.count <= 255, password.utf8.count <= 4096,
              !username.contains("\0"), !password.contains("\0") else { present(.loginRejected, message: "Enter a Mac account and password or choose an SSH key. Account names must be at most 255 UTF-8 bytes and passwords at most 4 KiB, with no NUL characters."); return }
        let authentication: @Sendable () -> SSHAuthenticationMethod
        if let key = loginKey {
            do { try key.validate(); let parsed = try Curve25519.Signing.PrivateKey(rawRepresentation: key.seed)
                authentication = { .ed25519(username: username, privateKey: parsed) }
            } catch { present(.savedDataUnavailable, message: "The selected SSH key couldn’t be read. Existing keys are kept."); return }
        } else { authentication = { .passwordBased(username: username, password: password) } }
        #if os(macOS)
        let namedKeySelection: TerminalNamedKey?
        let passwordSave: TerminalSecretStore.PendingPasswordSave?
        do {
            let selected = installation == nil && rememberFileAccount == nil && key != nil ? try TerminalKeyLibraryStore.selected(mac.id) : nil
            namedKeySelection = selected?.key.seed == key?.seed ? selected : nil
            passwordSave = installation == nil && key == nil && remember ? try TerminalSecretStore.pendingPasswordSave(mac.id) : nil
        } catch { present(.savedDataUnavailable); return }
        #endif
        #if os(iOS) || os(macOS)
        do {
            if installation == nil && key == nil && !remember { try TerminalSecretStore.forgetLogin(mac.id) }
        } catch { present(.savedDataUnavailable, message: "Disconnect this Mac before changing its saved login."); return }
        #endif
        stop()
        #if os(iOS) || os(macOS)
        authenticatedAccount = username
        #endif
        #if os(iOS)
        authenticatedKeyID = installation?.id ?? (key == nil ? nil : (try? DirectMacAccessStore.load(mac.id).keyID))
        accessLease = DirectMacConnections.shared.begin(macID: mac.id, kind: "terminal", keyID: authenticatedKeyID, ownerID: accessOwnerID,
            pendingAccessChange: installation != nil || DirectMacAccessStore.willRetainChange(macID: mac.id, username: username, password: password, key: loginKey, ssh: true, remember: remember), disconnect: { [weak self] in self?.stop() })
        textSendNotice = nil
        #endif
        identityDetails = []; installedKey = nil; recovery = nil; phase = "Contacting Mac"; setupPhase = .notSent; settingUp = installation != nil; let id = UUID(); generation = id
        let owner = TerminalSocketOwner(); socketOwner = owner
        connectionSummary = .init(service: .terminal, status: .connecting, username: username)
        #if os(iOS)
        connectionProgress.begin(waitingForDisplays: false)
        connectionProgress.submittedUsername = username
        connectionSummary.technicalDetails = connectionProgress.technicalDetails
        #endif
        connecting = true; phase = "Finding a reachable address"; status = "Contacting Remote Login…"
        let addresses = mac.addresses, port = mac.sshPort
        work = Task {
            do {
                #if os(visionOS)
                if installation == nil && key == nil && !remember { try TerminalSecretStore.forgetLogin(mac.id) }
                #endif
                let (client, endpoint) = try await dial(addresses: addresses, port: port, authentication: authentication, owner: owner, id: id)
                self.client = client
                if let installation {
                    let deadline = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        guard let self, self.generation == id else { return }
                        let outcome = self.setupPhase, stage = self.phase; self.stop(); self.presentSetupFailure(outcome, stage: "Timed out · " + stage)
                    }
                    defer { deadline.cancel() }
                    if !verificationOnly {
                        self.phase = "Adding the public key"; self.status = "Installing public key…"
                        self.setupPhase = .sent
                        let result = try await client.executeCommand(TerminalKeyInstallation.command(for: installation), maxResponseSize: 128)
                        let marker = String(decoding: result.readableBytesView, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard ["MC_KEY_INSTALLED", "MC_KEY_PRESENT"].contains(marker) else { throw TerminalConnectionFailure.setupResponse }
                        guard self.generation == id else { throw CancellationError() }
                        self.setupPhase = .acknowledged
                        let endpoint = self.channel?.remoteAddress?.ipAddress
                        try await client.close(); self.client = nil; self.channel = nil
                        self.phase = "Testing key login"; self.status = "Verifying key login…"
                        let target = try Curve25519.Signing.PrivateKey(rawRepresentation: installation.key.seed)
                        let (verification, _) = try await dial(addresses: endpoint.map { [$0] } ?? addresses, port: port,
                            authentication: { .ed25519(username: username, privateKey: target) }, owner: owner, id: id)
                        self.client = verification
                    }
                    self.setupPhase = .verified; self.phase = "Saving the preferred key"
                    guard self.generation == id, DirectAppLockV1.shared.canAccess else { throw CancellationError() }
                    #if os(iOS)
                    if let owner = accessLease, DirectMacConnections.shared.owns(owner, macID: mac.id) {
                        var profile = try DirectMacAccessStore.load(mac.id)
                        profile.keyID = installation.id; profile.keyUsername = username; profile.sshMethod = .key
                        try DirectMacAccessStore.write(profile, id: mac.id)
                    }
                    #else
                    try TerminalKeyLibraryStore.associate(installation.id, macID: mac.id, username: username)
                    #endif
                    stop(); installedKey = installation.id; present(.setupVerified, stage: "Key-only login verified; preference saved")
                    return
                }
                #if os(iOS)
                self.connectionProgress.advance(to: .startingSession)
                #endif
                self.phase = "Opening a new shell"; self.status = "Opening Terminal…"
                let requestedColumns = columns, requestedRows = rows
                let exitStatus = try await TerminalPTY.run(client: client, columns: requestedColumns, rows: requestedRows, ready: { writer in
                    guard self.generation == id, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { throw CancellationError() }
                    #if os(iOS)
                    let canRetain = self.connectionEstablished?() ?? true
                    if !canRetain && self.saveMacRequested {
                        self.textSendNotice = .macSaveFailed(loginRequested: remember)
                    }
                    if canRetain, let owner = self.accessLease {
                        if key != nil { try DirectMacAccessStore.retainKeyAccount(username, macID: self.mac.id, keyID: self.authenticatedKeyID, owner: owner) }
                        else if remember { try DirectMacAccessStore.retain(.init(username: username, password: password), macID: self.mac.id, ssh: true, owner: owner) }
                    }
                    self.prepareTerminal?(id)
                    guard self.generation == id, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { throw CancellationError() }
                    #elseif os(macOS)
                    if let rememberFileAccount {
                        try rememberFileAccount()
                    } else if let namedKeySelection {
                        try TerminalKeyLibraryStore.rememberAccount(username, macID: self.mac.id, selection: namedKeySelection)
                    } else if let passwordSave {
                        self.savedPasswordForConnection = try passwordSave.save(.init(username: username, password: password))
                    }
                    #else
                    if var key { key.username = username; try TerminalSecretStore.saveKey(key, id: self.mac.id) }
                    else if remember { try TerminalSecretStore.save(.init(username: username, password: password), id: self.mac.id) }
                    #endif
                    self.activeEndpoint = endpoint
                    self.connectionSummary.status = .connected
                    self.connectionSummary.encrypted = true
                    self.writer = writer; self.connected = true; self.connecting = false; self.status = "Connected"; self.phase = "Shell open"; self.recovery = nil
                    #if os(iOS) || os(macOS)
                    // The surface may have resized while the shell was opening.
                    // Queue its latest grid ahead of newly admitted typing.
                    if self.columns != requestedColumns || self.rows != requestedRows {
                        self.resize(columns: self.columns, rows: self.rows)
                    }
                    #endif
                    self.activity = VNCSessionActivityController(mac: self.mac, kind: .terminal, defaults: self.activityDefaults, backend: self.activityBackend)
                    self.activity?.setPhase("connected")
                }, output: { bytes in
                    guard self.generation == id else { throw CancellationError() }
                    try self.receiveOutput(bytes)
                })
                guard generation == id else { return }
                if exitStatus == 0 { stop(); completedNormally = true }
                else { stopForRecovery(); present(.terminalEnded, message: "The connection closed unexpectedly. Open a new shell to continue.") }
            } catch {
                guard generation == id else { return }
                let stage = phase, outcome = setupPhase, wasConnected = connected
                stopForRecovery()
                let reason = Self.reason(for: error, keyLogin: loginKey != nil || outcome == .acknowledged || outcome == .verified)
                if [.serverChanged, .connectionCancelled, .savedDataUnavailable].contains(reason) {
                    if installation != nil && outcome.mayBeInstalled && reason == .savedDataUnavailable { presentSetupFailure(outcome, cause: reason, stage: stage) }
                    else { present(reason, stage: stage) }
                } else if installation != nil && !verificationOnly {
                    presentSetupFailure(outcome, cause: reason, stage: stage)
                } else if error as? TerminalConnectionFailure == .pausedOutputLimit {
                    present(.terminalEnded, message: "The shell produced more output than could be kept while paused. Open a new shell to continue; previous input won’t be replayed.", stage: stage)
                } else if wasConnected {
                    let message = error is SSHClient.CommandFailed ? "The shell ended with an error. Open a new shell to continue."
                        : error is SSHClient.CommandSignalled ? "The shell was interrupted. Open a new shell to continue."
                        : "The connection was lost. Open a new shell to continue."
                    present(.terminalEnded, message: message, stage: stage)
                }
                else {
                    #if os(iOS)
                    let message = reason == .macUnreachable ? connectionProgress.sshStartupWait.explanation : nil
                    present(reason, message: message, stage: stage)
                    #else
                    present(reason, stage: stage)
                    #endif
                }
            }
        }
    }
    private func dial(addresses: [String], port: Int, authentication: @escaping @Sendable () -> SSHAuthenticationMethod,
                      owner: TerminalSocketOwner, id: UUID) async throws -> (SSHClient, DirectConnectionEndpoint) {
        let (fd, failure, index) = await connectDirectSocket(addresses: addresses, port: port,
            cancelled: { owner.isCancelled }, registerSocket: { owner.register($0) }, report: { [weak self] address, result, ms in
                guard let self, self.generation == id, !owner.isCancelled, self.attemptingAddress == address else { return }
                self.connectionSummary.reports[address] = DirectRouteReport(outcome: result, elapsedMS: max(0, ms))
                #if os(iOS)
                self.connectionProgress.recordRoute(address, outcome: result, elapsedMS: ms)
                #endif
            }, attemptingAddress: { [weak self] address in
                guard let self, self.generation == id, !owner.isCancelled else { return }
                self.attemptingAddress = address
                if !self.connectionSummary.attempted.contains(address) { self.connectionSummary.attempted.append(address) }
            })
        if generation == id { attemptingAddress = nil }
        guard fd >= 0 else {
            if owner.isCancelled { throw CancellationError() }
            throw failure == 10 ? TerminalConnectionFailure.lookup : TerminalConnectionFailure.socket
        }
        if owner.isCancelled || generation != id { Darwin.close(fd); throw CancellationError() }
        phase = "SSH handshake"
        status = "Verifying SSH server…"
        #if os(iOS)
        connectionProgress.advance(to: .securing)
        #endif
        // The server can send its banner as soon as this socket is registered.
        // Keep it queued until Citadel has installed its SSH parser.
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelOption(ChannelOptions.autoRead, value: false)
            .channelInitializer { $0.pipeline.addHandler(TerminalSocketReadGate(), position: .first) }
            .withConnectedSocket(fd).get()
        guard generation == id, !Task.isCancelled else { try? await channel.close(); throw CancellationError() }
        self.channel = channel
        let validator = TerminalHostValidator { [weak self] key in
            guard let self, self.generation == id, DirectAppLockV1.shared.canAccess else { throw CancellationError() }
            self.phase = "Verifying SSH server identity"
            if let saved = try TerminalSecretStore.hostKey(self.mac.id) {
                guard saved == key else {
                    self.identityDetails = [.init(name: "Previously trusted", value: TerminalSecretStore.fingerprint(saved) ?? "Unavailable"), .init(name: "Presented by server", value: TerminalSecretStore.fingerprint(key) ?? "Unavailable")]
                    throw TerminalSecretStore.Failure.changedKey
                }
            } else {
                guard let fingerprint = TerminalSecretStore.fingerprint(key) else { throw TerminalSecretStore.Failure.rejectedKey }
                self.trust = .init(fingerprint: fingerprint)
                let accepted = await withCheckedContinuation { self.trustReply = $0 }
                self.trust = nil
                guard accepted, self.generation == id, DirectAppLockV1.shared.canAccess else { throw TerminalSecretStore.Failure.rejectedKey }
                try TerminalSecretStore.approveHostKey(key, id: self.mac.id)
            }
            self.phase = "Signing in"
            self.status = "Signing in to Remote Login…"
        }
        #if os(iOS)
        let observedAuthentication: @Sendable () -> SSHAuthenticationMethod = { [weak self] in
            .custom(TerminalAuthenticationProgress(authentication: authentication(), started: { [weak self] in
                guard let self, self.generation == id, self.connecting else { return }
                self.connectionProgress.recordTransportMessage("Signing in to Remote Login…")
            }))
        }
        #else
        let observedAuthentication = authentication
        #endif
        var settings = SSHClientSettings(host: addresses.first ?? mac.address, port: port,
            authenticationMethod: observedAuthentication, hostKeyValidator: .custom(validator))
        settings.connectTimeout = .seconds(60)
        let client = try await SSHClient.connect(on: channel, settings: settings)
        guard generation == id, !Task.isCancelled else { try? await client.close(); throw CancellationError() }
        return (client, DirectConnectionEndpoint(address: addresses[index], port: port, peerIP: channel.remoteAddress?.ipAddress))
    }
    func answerTrust(_ accepted: Bool) {
        let reply = trustReply; trustReply = nil; trust = nil; reply?.resume(returning: accepted)
        if !accepted, reply != nil { stopForRecovery(); present(.connectionCancelled) }
    }
    enum OutputSource { case userInput, emulatorReply }
    private func admits(_ source: OutputSource) -> Bool {
        #if os(visionOS)
        VisionTerminalAdmission.allows(focused: inputAvailable(), emulatorReply: source == .emulatorReply,
                                      suspended: suspended, unlocked: DirectAppLockV1.shared.canAccess)
        #else
        !inputInactive && !suspended && DirectAppLockV1.shared.canAccess && inputAvailable()
        #endif
    }
    var canSendUserInput: Bool { admits(.userInput) && connected && DirectClientPlatformV1.sessionAvailable && writer != nil }
    #if os(iOS)
    var customInputEpoch: UUID? {
        guard canSendUserInput else { return nil }
        if controlsWriteGeneration != writeGeneration {
            controlsWriteGeneration = writeGeneration; controlsGeneration = UUID()
        }
        return controlsGeneration
    }
    #endif
    func send(_ data: [UInt8], source: OutputSource = .userInput) { _ = trySend(data, source: source) }
    /// Immediate local queue admission; no transport acknowledgement is awaited.
    @discardableResult func trySend(_ data: [UInt8], source: OutputSource = .userInput) -> Bool {
        #if os(iOS)
        if source == .userInput && isSendingCustomSequence { return false }
        #endif
        guard admits(source), connected, DirectClientPlatformV1.sessionAvailable, let writer, !data.isEmpty else { return false }
        #if os(macOS) || os(visionOS)
        let releasingBytes = nativeInputReleaseBytes
        #else
        let releasingBytes = 0
        #endif
        guard data.count <= Self.maximumQueuedInputBytes, queuedBytes + releasingBytes + data.count <= Self.maximumQueuedInputBytes else { stopForRecovery(); present(.inputPaused); return false }
        queuedBytes += data.count; let id = generation, writeID = writeGeneration; let previous = writeTail
        #if os(macOS) || os(visionOS)
        let previousRelease = nativeInputReleaseTail
        #endif
        writeTail = Task {
            await previous?.value
            #if os(macOS) || os(visionOS)
            await previousRelease?.value
            #endif
            defer { if generation == id && writeGeneration == writeID { queuedBytes -= data.count } }
            guard admits(source), generation == id, writeGeneration == writeID, !Task.isCancelled, DirectClientPlatformV1.sessionAvailable else { return }
            do { try await writeInput(data, using: writer) }
            catch { if generation == id && writeGeneration == writeID { stopForRecovery(); present(.terminalEnded, message: "The connection ended while sending input. It won’t be replayed. Open a new shell to continue.") } }
        }
        return true
    }
    #if os(iOS)
    var composeGeneration: UUID { generation }
    var canComposeText: Bool { connected && !inputInactive && !suspended && !isSendingCustomSequence && DirectAppLockV1.shared.canAccess && DirectClientPlatformV1.sessionAvailable && writer != nil }
    /// Use the same PTY and write ordering as live typing. A completion confirms
    /// only the local write; the remote program supplies no consumption receipt.
    func sendComposedText(_ data: [UInt8], generation expected: UUID, completion: @escaping DirectTextDeliveryCompletion) {
        guard generation == expected, canComposeText, let writer, !data.isEmpty else {
            completion(.rejected, "The Terminal session changed. Nothing was sent."); return
        }
        guard data.count <= DirectComposedText.terminalMaximumBytes + 12, queuedBytes + data.count <= 65536 else {
            completion(.rejected, "Input is busy or the text is too large. Nothing was queued."); return
        }
        queuedBytes += data.count
        let id = generation, writeID = writeGeneration, previous = writeTail
        writeTail = Task {
            await previous?.value
            defer { if generation == id && writeGeneration == writeID { queuedBytes -= data.count } }
            guard generation == id, writeGeneration == writeID, canSendUserInput, !Task.isCancelled else {
                completion(.rejected, "Sending was interrupted. Check the Terminal before sending again."); return
            }
            do {
                try await writeInput(data, using: writer)
                guard generation == id, writeGeneration == writeID else {
                    completion(.uncertain, "Text may have been partially sent. Check the Terminal before sending again."); return
                }
                completion(.written, nil)
            } catch {
                completion(.uncertain, "Text may have been partially sent. Check the Terminal before sending again.")
                if generation == id && writeGeneration == writeID {
                    stopForRecovery(); present(.terminalEnded, message: "The connection ended while sending text. It may have been partially sent and won’t be replayed. Check the Mac before opening a new shell.")
                }
            }
        }
    }
    #endif
    #if os(iOS)
    /// Immediate shortcuts use the same exclusive owner as timed shortcuts,
    /// retaining their compact ordered packet path and actual-byte budget.
    @discardableResult func sendSequence(_ packets: [[UInt8]], epoch expected: UUID, stillValid: @escaping @MainActor () -> Bool = { true },
        progress: @escaping @MainActor (Int) -> Void = { _ in }, completion: @escaping @MainActor (String?) -> Void) -> Bool {
        let size = packets.reduce(0) { $0 + $1.count }
        guard customInputEpoch == expected, !isSendingCustomSequence, stillValid(), let writer, !packets.isEmpty, packets.allSatisfy({ !$0.isEmpty }),
              size <= 16384, queuedBytes + size <= Self.maximumQueuedInputBytes else {
            completion("Input changed or is busy. Nothing was queued."); return false
        }
        let owner = UUID(), id = generation, writeID = writeGeneration, previous = writeTail
        customSequenceOwner = (owner, writeID, completion); queuedBytes += size
        customSequenceTask = Task {
            await previous?.value
            var charged = true
            let releaseBudget = {
                guard charged else { return }; charged = false
                if self.generation == id && self.writeGeneration == writeID { self.queuedBytes -= size }
            }
            defer { releaseBudget() }
            let finish = { (message: String?) in releaseBudget(); self.finishCustomSequence(owner, message: message) }
            do {
                try await TerminalSequencePump.run(packets.map { TerminalSequenceOperation.input($0) }, current: {
                    self.generation == id && self.writeGeneration == writeID && self.customSequenceOwner?.id == owner && self.canSendUserInput && stillValid()
                }, progress: progress) { _, packet in try await self.writeInput(packet, using: writer) }
                finish(nil)
            } catch is CancellationError {
                finish("Shortcut canceled. Remaining steps were not sent and will not be replayed.")
            } catch {
                let current = customSequenceOwner?.id == owner
                finish("The shortcut may have been partially sent. It will not be replayed.")
                if current && generation == id && writeGeneration == writeID { stopForRecovery(); present(.terminalEnded) }
            }
        }
        writeTail = customSequenceTask
        return true
    }
    /// Reserve user input while allowing terminal protocol replies during waits.
    /// Resolve each input again after waits because terminal modes can change.
    @discardableResult func sendSequencePlan(_ operations: [TerminalSequenceOperation<Int>], epoch expected: UUID,
        resolve: @escaping @MainActor (Int) -> [UInt8]?, stillValid: @escaping @MainActor () -> Bool,
        progress: @escaping @MainActor (Int) -> Void, completion: @escaping @MainActor (String?) -> Void) -> Bool {
        let inputs = operations.compactMap(\.input)
        let waits = operations.compactMap { if case .wait(let value) = $0 { return value }; return nil }
        guard customInputEpoch == expected, !isSendingCustomSequence, stillValid(), let writer,
              (1...32).contains(operations.count), !inputs.isEmpty,
              operations.enumerated().allSatisfy({ index, operation in operation.input.map { $0 == index } ?? true }),
              waits.allSatisfy({ (100...30_000).contains($0) }), waits.reduce(0, +) <= 60_000,
              queuedBytes + 16384 <= Self.maximumQueuedInputBytes else {
            completion("Input changed or is busy. Nothing was queued."); return false
        }
        let owner = UUID(), id = generation, writeID = writeGeneration, previous = writeTail
        customSequenceOwner = (owner, writeID, completion); queuedBytes += 16384
        customSequenceTask = Task {
            await previous?.value
            // Keep the reservation charged until accepted writes drain, even
            // when Cancel has already completed the runner and its UI.
            var charged = true
            let releaseBudget = {
                guard charged else { return }; charged = false
                if self.generation == id && self.writeGeneration == writeID { self.queuedBytes -= 16384 }
            }
            defer { releaseBudget() }
            let finish = { (message: String?) in releaseBudget(); self.finishCustomSequence(owner, message: message) }
            do {
                var sentBytes = 0
                try await TerminalSequencePump.run(operations, current: {
                    self.generation == id && self.writeGeneration == writeID && self.customSequenceOwner?.id == owner && self.canSendUserInput && stillValid()
                }, progress: progress) { index, _ in
                    let priorPacket = self.writeTail
                    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
                        self.writeTail = Task {
                            await priorPacket?.value
                            guard self.generation == id && self.writeGeneration == writeID && self.customSequenceOwner?.id == owner && self.canSendUserInput && stillValid() && !Task.isCancelled else {
                                reply.resume(throwing: CancellationError()); return
                            }
                            guard let bytes = resolve(index), !bytes.isEmpty else {
                                reply.resume(throwing: TerminalSequenceFailure.unsupported); return
                            }
                            guard bytes.count <= 16384 - sentBytes else {
                                reply.resume(throwing: TerminalSequenceFailure.tooLarge); return
                            }
                            sentBytes += bytes.count
                            do { try await self.writeInput(bytes, using: writer); reply.resume() }
                            catch { reply.resume(throwing: error) }
                        }
                    }
                }
                finish(nil)
            } catch is CancellationError { finish("Shortcut canceled. Remaining steps were not sent and will not be replayed.") }
            catch TerminalSequenceFailure.tooLarge { finish("The shortcut reached its input size limit. Remaining steps were not sent and will not be replayed.") }
            catch is TerminalSequenceFailure { finish("The terminal input mode changed. Remaining shortcut steps were not sent.") }
            catch {
                let current = customSequenceOwner?.id == owner
                finish("The shortcut stopped after partial input. Check the session before trying again. It will not be replayed.")
                if current && generation == id && writeGeneration == writeID { stopForRecovery(); present(.terminalEnded) }
            }
        }
        return true
    }
    private func finishCustomSequence(_ owner: UUID, message: String?) {
        guard let current = customSequenceOwner, current.id == owner else { return }
        customSequenceOwner = nil; customSequenceTask = nil
        current.completion(message)
    }
    private func retireCustomSequence() {
        customSequenceTask?.cancel()
        if let owner = customSequenceOwner?.id {
            finishCustomSequence(owner, message: "Shortcut canceled. Remaining steps were not sent and will not be replayed.")
        }
    }
    func cancelSequence(epoch expected: UUID) {
        guard expected == customInputEpoch, isSendingCustomSequence else { return }
        // Retire UI callbacks without dropping the transport tail: NIO writes
        // may ignore task cancellation, so fresh input must remain behind them.
        controlsGeneration = UUID()
        retireCustomSequence()
    }
    #endif
    #if os(macOS) || os(visionOS)
    // This type is constructed only by the native owner ledger. Cleanup is
    // allowed after focus/lock, but remains bounded and tied to this generation.
    func releaseNativeInput(_ releases: MacTerminalInputReleases) {
        let data = releases.packets.flatMap { $0 }
        guard connected, let writer, !data.isEmpty else { return }
        guard data.count <= 16384, queuedBytes + nativeInputReleaseBytes + data.count <= 65536 else { failNativeInputAdmission(); return }
        let id = generation, previous = writeTail, previousRelease = nativeInputReleaseTail
        nativeInputReleaseBytes += data.count
        nativeInputReleaseTail = Task {
            await previous?.value; await previousRelease?.value
            guard generation == id, connected, !Task.isCancelled else { return }
            defer { if generation == id { nativeInputReleaseBytes -= data.count } }
            do { try await writeInput(data, using: writer) }
            catch { if generation == id { stopForRecovery(); present(.terminalEnded, message: "The Terminal ended while releasing held input. Open a new shell to continue.") } }
        }
    }
    func failNativeInputAdmission() { stopForRecovery(); present(.inputPaused) }
    #endif
    func resize(columns: Int, rows: Int) {
        self.columns = max(1, min(500, columns)); self.rows = max(1, min(500, rows))
        guard !inputInactive, inputAvailable(), let writer, connected, !suspended, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
        let cols = self.columns, rows = self.rows, id = generation, writeID = writeGeneration
        let previous = writeTail
        #if os(macOS) || os(visionOS)
        let previousRelease = nativeInputReleaseTail
        #endif
        writeTail = Task {
            await previous?.value
            #if os(macOS) || os(visionOS)
            await previousRelease?.value
            #endif
            guard !inputInactive, inputAvailable(), generation == id, writeGeneration == writeID, !suspended, !Task.isCancelled,
                DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
            // A closing PTY may reject window-change before the reader drains
            // its exit status. This advisory write must not cancel that reader;
            // it owns normal exit versus transport-loss classification.
            try? await writeSize(writer, columns: cols, rows: rows)
        }
    }
    #if DEBUG
    var beforeWriteForTesting: (@MainActor ([UInt8]) async throws -> Void)?
    #endif
    private func writeInput(_ bytes: [UInt8], using writer: TerminalWriter) async throws {
        #if DEBUG
        try await beforeWriteForTesting?(bytes)
        #endif
        try await writer.write(bytes)
    }
    private func writeSize(_ writer: TerminalWriter, columns: Int, rows: Int) async throws {
        #if DEBUG
        if let resizeForTesting { try await resizeForTesting(columns, rows); return }
        #endif
        try await writer.resize(columns: columns, rows: rows)
    }
    /// A failure keeps only the submitted account and local route diagnostics
    /// for the recovery sheet. A regular disconnect discards the entire attempt.
    private func stopForRecovery() {
        let attempt = connectionSummary
        stop()
        connectionSummary = attempt
    }
    func stop() {
        lifecycle = .active
        writeGeneration = UUID()
        #if os(iOS)
        retireCustomSequence()
        #endif
        pauseWork?.cancel(); pauseWork = nil; resumeWork?.cancel(); resumeWork = nil; finishBackgroundWork()
        pausedOutput.removeAll(keepingCapacity: false)
        suspendInput?(); activity?.finish(); activity = nil
        let pendingConnection = work
        generation = UUID(); let reply = trustReply; trustReply = nil; trust = nil; reply?.resume(returning: false); work?.cancel(); work = nil; writeTail?.cancel(); writeTail = nil
        #if os(macOS) || os(visionOS)
        nativeInputReleaseTail?.cancel(); nativeInputReleaseTail = nil; nativeInputReleaseBytes = 0
        #endif
        socketOwner?.cancel(); socketOwner = nil
        let client = self.client, channel = self.channel; self.client = nil; self.channel = nil; writer = nil
        attemptingAddress = nil
        #if os(macOS)
        savedPasswordForConnection = false
        #endif
        activeEndpoint = nil; connected = false; connecting = false; completedNormally = false; queuedBytes = 0
        connectionSummary = .init(service: .terminal)
        #if os(iOS)
        connectionProgress.submittedUsername = nil
        let lease = accessLease; accessLease = nil
        #endif
        #if os(iOS) || os(macOS)
        authenticatedAccount = ""; authenticatedKeyID = nil
        #endif
        Task {
            try? await client?.close(); try? await channel?.close()
            await pendingConnection?.value
            #if os(iOS)
            DirectMacConnections.shared.end(lease)
            #endif
        }
    }
    func receiveOutput(_ bytes: [UInt8]) throws {
        guard !inputInactive, !suspended, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else {
            // A brief inactive transition can retain reads while buffering UI
            // output. Actual background/lock entry separately pauses the channel.
            if !suspended && !(inputInactive && DirectAppLockV1.shared.canAccess) { background() }
            guard bytes.count <= Self.maximumPausedOutputBytes - pausedOutput.count else { throw TerminalConnectionFailure.pausedOutputLimit }
            pausedOutput.append(contentsOf: bytes); return
        }
        if !pausedOutput.isEmpty { let pending = pausedOutput; pausedOutput.removeAll(keepingCapacity: false); received?(pending) }
        received?(bytes)
        if !bytes.isEmpty { activity?.setPhase("connected") }
    }
    func becameInactive() {
        if connecting { cancelConnection(); return }
        guard connected else { return }
        if case .pausing(let token, _) = lifecycle {
            lifecycle = .pausing(token, resumeRequested: false)
        }
        guard case .active = lifecycle else { return }
        lifecycle = .inactive
        retireLifecycleInput()
    }
    private func retireLifecycleInput() {
        writeGeneration = UUID()
        writeTail?.cancel()
        queuedBytes = 0
        #if os(iOS)
        retireCustomSequence()
        #endif
        // Held-input cleanup captures the tail so releases follow any press already in flight.
        suspendInput?()
        writeTail = nil
    }
    func background() {
        if connecting { cancelConnection(); return }
        guard connected else { return }
        switch lifecycle {
        case .pausing(let token, _):
            lifecycle = .pausing(token, resumeRequested: false)
            return
        case .paused:
            return
        case .active, .inactive, .resuming:
            break
        }
        let token = UUID()
        lifecycle = .pausing(token, resumeRequested: false)
        resumeWork?.cancel(); resumeWork = nil
        finishBackgroundWork()
        retireLifecycleInput()
        activity?.setForeground(false); activity?.setPhase("paused")
        let readPause = channel?.setOption(ChannelOptions.autoRead, value: false)
        #if os(iOS)
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Pause SSH session") { [weak self] in
            MainActor.assumeIsolated { self?.expirePause(token) }
        }
        #endif
        pauseWork = Task { [weak self] in
            do {
                try await readPause?.get()
                self?.acknowledgePause(token)
            } catch {
                guard let self, self.lifecycle.pauseID == token else { return }
                self.stopForRecovery(); self.present(.terminalEnded)
            }
        }
        pauseDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.expirePause(token)
        }
    }
    private func acknowledgePause(_ token: UUID) {
        guard case .pausing(let current, let resumeRequested) = lifecycle, current == token else { return }
        lifecycle = .paused(token)
        if resumeRequested, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable {
            beginResume(token)
            return
        }
        // ActivityKit acknowledgement has no bearing on transport resumption.
        Task { [weak self, activity] in
            await activity?.waitForUpdates()
            guard let self, self.lifecycle.pauseID == token else { return }
            self.finishBackgroundWork()
        }
    }
    private func expirePause(_ token: UUID) {
        guard lifecycle.pauseID == token else { return }
        if lifecycle.awaitingPause { stopForRecovery(); present(.terminalEnded) }
        else { finishBackgroundWork() }
    }
    func foreground() {
        guard connected, DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return }
        activity?.setForeground(true)
        switch lifecycle {
        case .active, .inactive:
            let wasInactive = inputInactive
            lifecycle = .active
            do { try receiveOutput([]) } catch { stopForRecovery(); present(.terminalEnded); return }
            if wasInactive { resize(columns: columns, rows: rows) }
            activity?.setPhase("connected", verified: false)
        case .pausing(let token, _):
            // Keep the pause deadline live until the channel acknowledges it.
            lifecycle = .pausing(token, resumeRequested: true)
        case .paused(let token):
            beginResume(token)
        case .resuming:
            break
        }
    }
    private func beginResume(_ token: UUID) {
        lifecycle = .resuming(token)
        finishBackgroundWork()
        let id = generation
        resumeWork = Task { [weak self] in
            guard let self, self.generation == id, self.lifecycle.pauseID == token else { return }
            defer { if self.generation == id && self.lifecycle.pauseID == token { self.resumeWork = nil } }
            guard let channel = self.channel, channel.isActive else { self.stopForRecovery(); self.present(.terminalEnded); return }
            do {
                // The POSIX parent re-arms the socket when auto-read changes to true.
                try await channel.setOption(ChannelOptions.autoRead, value: true).get()
                guard self.generation == id, self.lifecycle.pauseID == token else { return }
                guard DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else {
                    self.background()
                    return
                }
                self.resumeWork = nil
                self.lifecycle = .active
                try self.receiveOutput([])
                self.resize(columns: self.columns, rows: self.rows)
                self.activity?.setPhase("connected", verified: false)
            } catch {
                if self.generation == id && self.lifecycle.pauseID == token { self.stopForRecovery(); self.present(.terminalEnded) }
            }
        }
    }
    func endActivity(_ id: String) -> Bool {
        guard activity?.ownsActivity(id) == true else { return false }
        stop(); return true
    }
    func waitForLifecycleUpdates() async {
        await pauseWork?.value; await resumeWork?.value; await activity?.waitForUpdates()
    }
    private func finishBackgroundWork() {
        pauseDeadline?.cancel(); pauseDeadline = nil
        #if os(iOS)
        if backgroundTask != .invalid { let task = backgroundTask; backgroundTask = .invalid; UIApplication.shared.endBackgroundTask(task) }
        #endif
    }
}
#endif
