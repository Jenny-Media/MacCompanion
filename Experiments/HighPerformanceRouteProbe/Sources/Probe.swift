import SwiftUI
import UIKit
import CryptoKit
import CoreVideo
import CoreImage
import RFBProtocol
import RFBTransport
import rootshellVNC

@MainActor @Observable
final class Probe {
    var proof = Proof()
    var viewer: VNCSession?
    var busy = false
    var closing = false
    var reportFailed = false
    private(set) var saved = false
    private(set) var loginMessage: String?
    private(set) var pauseSeconds = 0
    private var pendingSave: ProbeLogin?
    private var batchLogin: ProbeLogin?
    private var batchActive = false
    private var pause: Task<Void, Never>?
    private var automated = AutomatedObservation()
    private var lit: Bool?
    private var tunnel: DirectDesktopSSHTunnel?
    private var media: MediaPath?
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var metrics: Task<Void, Never>?
    private typealias Reading = (total: Int, dropped: Int, corrupted: Int, delay: Double)
    private var baseline: (time: Int, reading: Reading)?
    private var lastReading: Reading?
    private var lastLightMS = -5000
    private var lightContext: CIContext?
    private var started = 0.0
    private var videoStart: Double?
    private var previousFrames: UInt64 = 0
    private var previousIdle = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func refreshLogin() {
        guard !busy, ProbeLoginStore.available else { return }
        do {
            saved = try ProbeLoginStore.containsLogin()
            loginMessage = nil
        } catch { loginMessage = "Test Keychain unavailable." }
    }

    func forgetLogin() {
        guard !busy else { return }
        do {
            try ProbeLoginStore.forget()
            refreshLogin()
        } catch { loginMessage = "Couldn’t remove the test login." }
    }

    func start(forwarded: Bool, macAuthentication: Bool, account: String, password: String,
               fps: Int, remember: Bool = false, run: Int? = nil) {
#if HP_ROUTE_COMPILE_ONLY
        guard !LocalTarget.pins.isEmpty else { return }
#endif
        let direct = !forwarded && macAuthentication
        guard !busy, ProbeLoginStore.available, fps == 30 || (fps == 60 && direct),
              run.map({ direct && fps == 30 && (1...3).contains($0) }) ?? true else { return }
        let login: ProbeLogin
        if saved {
            do { login = try ProbeLoginStore.read(verifiedDirect: direct) }
            catch {
                loginMessage = "Saved login unavailable or target changed. Forget it to enter a new login."
                return
            }
        } else {
            login = ProbeLogin(account: account, password: password, binding: ProbeLoginStore.binding)
        }
        let account = login.account, password = login.password
        guard !account.isEmpty, !password.isEmpty else { return }
        if macAuthentication {
            guard Proof.fitsMacField(account), Proof.fitsMacField(password) else {
                proof = Proof(stage: "Mac Authentication requires SSH and fields of at most 63 bytes")
                return
            }
        }
        busy = true
        closing = false
        loginMessage = nil
        batchActive = run != nil
        batchLogin = batchActive && !saved ? login : nil
        pendingSave = remember && direct && !saved ? login : nil
        automated = AutomatedObservation()
        lit = nil
        proof = Proof(forwarded: forwarded, macAuthentication: macAuthentication, targetFPS: fps)
        proof.automatedRun = run
        baseline = nil
        lastReading = nil
        lastLightMS = -5000
        reportFailed = false
        started = now
        videoStart = nil
        previousFrames = 0
        previousIdle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        let id = proof.attempt
        let needsSSH = forwarded || macAuthentication
        record(needsSSH ? "Connecting to Remote Login" : "Direct reference")
        timer = Task {
            while current(id) {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard current(id) else { return }
                await sample(id)
            }
        }
        work = Task {
            do {
                if needsSSH {
                    let opened = try await DirectDesktopSSHTunnel.open(
                        addresses: [LocalTarget.address], sshPort: 22, screenSharingPort: 5900,
                        username: account, password: password,
                        validateHost: { [weak probe = self] presented in
                            guard let probe, probe.current(id) else { throw CancellationError() }
                            let fields = presented.split(separator: " ")
                            guard fields.count >= 2, let key = Data(base64Encoded: String(fields[1])) else {
                                throw ProbeError.denied
                            }
                            let digest = "SHA256:" + Data(SHA256.hash(data: key))
                                .base64EncodedString().replacingOccurrences(of: "=", with: "")
                            guard LocalTarget.pins.contains(digest) else {
                                probe.record("SSH host key mismatch")
                                throw ProbeError.denied
                            }
                            probe.proof.pinned = true
                            probe.record("SSH identity verified")
                        },
                        progress: { [weak probe = self] stage in
                            guard let probe, probe.current(id) else { return }
                            probe.record(stage)
                        })
                    guard current(id), proof.pinned else { await opened.close(); return }
                    tunnel = opened
                }
                guard current(id) else { return }
                if forwarded && macAuthentication && !proof.allowsMacAuthentication(channelOpen: tunnel?.remote.isActive == true) {
                    throw ProbeError.denied
                }
                let host = tunnel?.endpoint.address ?? LocalTarget.address
                let path = MediaPath(host)
                media = path
                var config = VNCConfiguration(displaySizingMode: .matchClient,
                    enableRemoteAudio: false, cursorRendering: .server, targetFrameRate: fps,
                    reconnectionPolicy: .init(isEnabled: false, maximumAttempts: 0),
                    datagramProvider: { try path.open($0, $1, $2) },
                    securityPolicy: macAuthentication ? .macAuthentication : .appleSRP)
                config.fixedVirtualDisplayPointSize = CGSize(width: 1280, height: 800)
                config.requiresProtectedHighPerformance = true
                if proof.verifiedDirectTrial {
                    guard let ssh = tunnel, proof.pinned, ssh.remote.isActive else {
                        throw ProbeError.denied
                    }
                    record("Reading Screen Sharing key through SSH")
                    let reference = try await readReference(ssh)
                    guard current(id) else { return }
                    proof.referenceReceived = true
                    // Hand sole ownership to this task during retirement. Stop waits for work.
                    tunnel = nil
                    await ssh.close()
                    proof.sshChannelsClosed = !ssh.remote.isActive && !ssh.bridge.isActive
                    guard current(id) else { return }
                    guard proof.sshChannelsClosed == true else { throw ProbeError.unavailable }
                    config.directKeyCheck = { [weak probe = self] peer, key in
                        guard let probe, probe.current(id), !Task.isCancelled,
                              UIApplication.shared.applicationState == .active else { throw CancellationError() }
                        guard probe.proof.acceptsDirectKey(active: true, expectedPeer: host,
                                                           peer: peer, reference: reference, presented: key) else {
                            probe.record("Direct peer or RSA key mismatch")
                            throw ProbeError.denied
                        }
                        probe.proof.directKeyMatched = true
                        probe.record("Direct Screen Sharing key verified")
                    }
                }
                if forwarded {
                    guard let tunnel else { throw ProbeError.unavailable }
                    config.transportProvider = { requested, port in
                        guard requested == host, port == 5900, tunnel.remote.isActive else {
                            throw ProbeError.invalidPeer
                        }
                        return ForwardedStream(tunnel)
                    }
                }
                guard config.videoQualityMode == .adaptive else { throw ProbeError.unavailable }
                record(forwarded ? "SSH channel open" : "Direct Screen Sharing")
                let session = VNCSession(configuration: config)
                viewer = session
                try await session.connect(credentials: .init(host: host, port: 5900,
                                                              password: password, username: account))
                guard current(id) else { return }
                await sample(id)
            } catch {
                guard current(id) else { return }
                if let error = viewer?.lastError {
                    stop(failure(error))
                } else {
                    stop("Stopped at " + proof.stage)
                }
            }
        }
    }

    private func current(_ id: UUID) -> Bool {
        busy && !closing && pauseSeconds == 0 && id == proof.attempt && ProbeLoginStore.available
    }
    private func readReference(_ ssh: DirectDesktopSSHTunnel) async throws -> Data {
        let stream = ForwardedStream(ssh)
        do {
            try await stream.connect()
            let key = try await MacAuthenticator.probeReference(over: stream)
            await stream.close()
            return key
        } catch {
            await stream.close()
            throw error
        }
    }
    private func failure(_ error: VNCProtocolError?) -> String {
        let step = viewer?.probeMilestones.snapshot.last ?? proof.stage
        switch error {
        case .authenticationFailed: return "Screen Sharing login or proof rejected"
        case .unsupportedVersion: return "Unsupported Screen Sharing server"
        case .timeout: return "Screen Sharing timeout"
        case .protocolViolation(let reason):
            return Proof.protocolStop(reason, after: step)
        case .ioError: return "Network error after " + step
        case .unexpectedMessage: return "Unexpected reply after " + step
        case .unsupportedEncoding: return "Unsupported media after " + step
        default: return "Disconnected after " + step
        }
    }
    private func record(_ stage: String) {
        proof.stage = stage
        proof.elapsedMS = Int((now - started) * 1000)
        do { try proof.save() } catch { reportFailed = true }
    }
    private func sample(_ id: UUID) async {
        guard current(id), UIApplication.shared.applicationState == .active else { return }
        if (videoStart == nil && now - started >= 30) || now - started >= 91 {
            stop("Timeout at " + proof.stage)
            return
        }
        guard let session = viewer else { return }
        let totals = try? await tunnel?.counts()
        let protection = await session.routeProbeCounts()
        let stats = await session.currentStatistics()
        guard current(id) else { return }
        proof.milestones = session.probeMilestones.snapshot
#if HP_ROUTE_DISPLAY_OBSERVATION
        proof.observe(session.probeMilestones.displaySequence)
#endif
        if let totals {
            proof.controlOut = totals.outbound
            proof.controlIn = totals.inbound
        }
        if let tunnel, !tunnel.remote.isActive { stop("SSH channel closed"); return }
        let diagnostics = session.getDiagnostics()
        let expected: SecurityType = proof.macAuthentication ? .macAuthentication : .appleSRP
        if session.connectionState.isConnected && diagnostics.selectedSecurityType == expected {
            proof.authenticated = true
        }
        proof.udpSockets = media?.sockets ?? 0
        if let (record, sent, raw, video, bad) = protection {
            proof.protectedRecord = proof.protectedRecord || record
            proof.configurationSent = proof.configurationSent || sent
            proof.udpReceived = raw
            proof.videoSRTP = video
            proof.rejectedPackets = bad
        }
        if let stats {
            proof.decoded = max(proof.decoded, stats.framesDecoded)
        }
        proof.balanced = false
        if session.hasProtectedHighPerformanceFrame && session.isHighPerformanceMode {
            proof.completeFrames = session.videoBandRenderer.completeProbeFrames
            if let frame = session.videoBandRenderer.latestComposedFrame {
                proof.balanced = CVPixelBufferGetWidth(frame) == 2560 && CVPixelBufferGetHeight(frame) == 1600
            }
        }
        switch session.connectionState {
        case .failed, .disconnected: stop(failure(session.lastError)); return
        case .reconnecting: stop("Unexpected reconnect"); return
        default: break
        }
        if let login = pendingSave, proof.canRemember {
            pendingSave = nil
            do {
                try ProbeLoginStore.remember(login, proof: proof)
                saved = true
                batchLogin = nil
            } catch {
                loginMessage = "Couldn’t save the test login."
                stop("Test Keychain unavailable")
                return
            }
        }
        if proof.canPresent {
            if videoStart == nil {
                videoStart = now
                proof.firstVideoMS = Int((now - started) * 1000)
                previousFrames = proof.completeFrames
            }
            let previousSamples = proof.lightSamples
            checkDisplay(session, id: id)
            proof.writtenMoves = session.probeMilestones.writtenMoves
            if let videoStart, Int(now - videoStart) > proof.videoSeconds {
                proof.videoSeconds = Int(now - videoStart)
                if proof.completeFrames > previousFrames { proof.freshIntervals += 1 }
                previousFrames = proof.completeFrames
            }
            if let videoStart, proof.automatedRun != nil {
                guard proof.playbackFailed != true, proof.rejectedPackets == 0, !reportFailed else {
                    stop("Automatic checks failed")
                    return
                }
                let ready = proof.balanced && proof.layerAttached == true && proof.layerReady == true
                let action = automated.step(ms: Int((now - videoStart) * 1000), ready: ready, light: lit,
                                            frames: proof.completeFrames, writes: proof.writtenMoves ?? 0,
                                            freshSample: previousSamples != proof.lightSamples)
#if !HP_ROUTE_DISPLAY_OBSERVATION
                proof.lightRechecks = automated.rechecks
                proof.lightRecoveries = automated.recovered
#endif
                switch action {
                case .wait: break
                case .left, .center: movePointer(left: action == .left)
                case .stop:
                    if !ready { stop("Display not ready") }
                    else if automated.checkingLight { stop("Brightness recheck failed") }
                    else if lit != true { stop(lit == false ? "Dark video detected" : "Video check unavailable") }
                    else { stop("Frame or pointer check stalled") }
                    return
                case .finish: stop("Observation finished"); return
                }
            } else if proof.videoSeconds >= 60 {
                stop("Observation finished")
                return
            }
            if automated.checkingLight { record("Checking video brightness") }
            else { record(proof.balanced ? "Protected stream · Balanced" : "Protected stream · waiting for size") }
        } else if proof.videoSRTP > 0 { record("Video authenticated · waiting for decode") }
        else if proof.configurationSent { record("Protected control · waiting for video") }
        else if proof.protectedRecord { record("Protected control") }
        else if proof.authenticated { record("Screen Sharing authenticated") }
        else { record(proof.milestones.last ?? "Screen Sharing negotiation") }
    }

    private func checkDisplay(_ session: VNCSession, id: UUID) {
        guard UIApplication.shared.applicationState == .active else { return }
        let ms = Int((now - started) * 1000)
        let renderer = session.videoBandRenderer
        let state = renderer.probeDisplayState
        proof.layerAttached = state.attached
        proof.layerReady = state.ready
        proof.playbackFailed = (proof.playbackFailed == true) || state.failed
        if proof.balanced {
            if proof.firstBalancedMS == nil { proof.firstBalancedMS = ms }
            if proof.verifiedDirectTrial, proof.targetFPS == 30,
               ms - lastLightMS >= (batchActive ? 1000 : 5000) {
                lastLightMS = ms
                lit = nil
                if let light = renderer.probeLight(sampleLight) {
                    lit = light.decoded && light.composed
                    proof.lightSamples = (proof.lightSamples ?? 0) + 1
                    proof.litDecoded = (proof.litDecoded ?? 0) + (light.decoded ? 1 : 0)
                    proof.litComposed = (proof.litComposed ?? 0) + (light.composed ? 1 : 0)
                }
            }
        } else { lit = nil }
        guard proof.balanced, state.attached, state.ready, !state.failed else {
            baseline = nil
            lastReading = nil
            metrics?.cancel()
            metrics = nil
            return
        }
        if proof.firstReadyMS == nil { proof.firstReadyMS = ms }
        guard metrics == nil else { return }
        // A slow metrics query must not prevent the timer from retiring the session.
        metrics = Task {
            let result = await renderer.probeDisplayMetrics()
            guard !Task.isCancelled, current(id) else { return }
            metrics = nil
            guard let result, proof.balanced, UIApplication.shared.applicationState == .active else { return }
            observe(result, ms: Int((now - started) * 1000))
        }
    }

    private func observe(_ value: Reading, ms: Int) {
        guard value.total > value.dropped, value.dropped >= 0, value.corrupted >= 0,
              value.delay.isFinite, value.delay >= 0, value.delay < 1e9 else {
            baseline = nil
            lastReading = nil
            return
        }
        if proof.firstRenderedMS == nil { proof.firstRenderedMS = ms }
        defer { lastReading = value }
        guard let previous = lastReading, let base = baseline,
              value.total >= previous.total, value.dropped >= previous.dropped,
              value.corrupted >= previous.corrupted, value.delay >= previous.delay,
              value.total - previous.total >= value.dropped - previous.dropped,
              let rate = DisplaySample.rate(elapsedMS: ms - base.time,
                                            totals: [base.reading.total, value.total],
                                            drops: [base.reading.dropped, value.dropped]) else {
            baseline = (ms, value)
            return
        }
        // Retain the longest contiguous interval, never join counters across a reset.
        guard ms - base.time > (proof.rendererSampleMS ?? 0) else { return }
        proof.rendererFPS = rate
        proof.rendererSampleMS = ms - base.time
        proof.rendererDrops = value.dropped - base.reading.dropped
        proof.rendererCorruption = value.corrupted - base.reading.corrupted
        proof.rendererDelayMS = Int((value.delay - base.reading.delay) * 1000)
    }

    private func sampleLight(_ frame: CVPixelBuffer) -> Bool? {
        let image = CIImage(cvPixelBuffer: frame)
        guard !image.extent.isEmpty, let color = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        if lightContext == nil { lightContext = CIContext(options: [.cacheIntermediates: false]) }
        let small = image.clampedToExtent().transformed(by: .init(
            scaleX: 32 / image.extent.width, y: 20 / image.extent.height))
        var rgba = [UInt8](repeating: 0, count: 32 * 20 * 4)
        rgba.withUnsafeMutableBytes { bytes in
            lightContext?.render(small, toBitmap: bytes.baseAddress!, rowBytes: 32 * 4,
                                 bounds: CGRect(x: 0, y: 0, width: 32, height: 20),
                                 format: .RGBA8, colorSpace: color)
        }
        return DisplaySample.lit(rgba)
    }

    func movePointer(left: Bool) {
        guard busy, !closing, proof.canPresent, proof.balanced,
              proof.layerAttached == true, proof.layerReady == true,
              viewer?.connectionState.isConnected == true,
              ProbeLoginStore.available else { return }
        viewer?.sendPointerEvent(buttonMask: 0, x: left ? 640 : 1280, y: 800)
        if proof.pointerMS == nil { proof.pointerMS = Int((now - started) * 1000) }
        proof.pointerRequested = true
    }

    func cancel(_ reason: String) {
        batchActive = false
        batchLogin = nil
        pendingSave = nil
        if pauseSeconds > 0 {
            pause?.cancel()
            pause = nil
            pauseSeconds = 0
            loginMessage = "Sequence stopped."
            finish()
        } else {
            stop(reason)
        }
    }

    private func finish() {
        pendingSave = nil
        batchLogin = nil
        batchActive = false
        UIApplication.shared.isIdleTimerDisabled = previousIdle
        busy = false
        closing = false
    }

    private func scheduleNext(after run: Int) {
        let prior = proof.attempt
        pauseSeconds = 60
        closing = false
        pause = Task {
            while pauseSeconds > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !Task.isCancelled, batchActive, proof.attempt == prior else { return }
                guard ProbeLoginStore.available else { cancel("Interrupted"); return }
                pauseSeconds -= 1
            }
            let login = batchLogin
            pause = nil
            finish()
            start(forwarded: false, macAuthentication: true, account: login?.account ?? "",
                  password: login?.password ?? "", fps: 30, run: run + 1)
        }
    }

    private func stop(_ reason: String) {
        guard busy, !closing else { return }
        let stopping = now
        closing = true
        pendingSave = nil
        metrics?.cancel()
        metrics = nil
        lightContext = nil
        timer?.cancel()
        work?.cancel()
        let session = viewer, ssh = tunnel, opening = work, path = media
        if let session {
            proof.milestones = session.probeMilestones.snapshot
#if HP_ROUTE_DISPLAY_OBSERVATION
            proof.observe(session.probeMilestones.displaySequence, retire: true)
#endif
        }
        media?.retire()
        viewer = nil
        tunnel = nil
        media = nil
        work = nil
        timer = nil
        record(reason)
        Task {
            if let totals = try? await ssh?.counts() {
                proof.controlOut = totals.outbound
                proof.controlIn = totals.inbound
            }
            await session?.disconnectAndWait()
            await ssh?.close()
            await opening?.value
            if let ssh { proof.sshChannelsClosed = !ssh.remote.isActive && !ssh.bridge.isActive }
            proof.udpReleased = path?.portsReleased()
            proof.ended = true
            proof.retirementMS = Int((now - stopping) * 1000)
            record(proof.udpReleased == false ? "Media port still busy" : reason)
            if batchActive, let run = proof.automatedRun, proof.mayContinueBatch,
               ProbeLoginStore.available, !reportFailed {
                scheduleNext(after: run)
            } else {
                finish()
            }
        }
    }
}

@main struct HPRouteApp: App {
    @State private var probe = Probe()
    @State private var remember = false
    @State private var account = ""
    @State private var password = ""
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Group {
                    if probe.pauseSeconds > 0 {
                        VStack(spacing: 16) {
                            Text("Check the mini’s display and speakers.").font(.headline)
                            Text("Next run in \(probe.pauseSeconds) seconds").monospacedDigit()
                            Button("Stop sequence", role: .destructive) { probe.cancel("Stopped by operator") }
                                .buttonStyle(.borderedProminent)
                        }.padding()
                    } else if probe.busy {
                        observation
                    } else {
                        Form {
                            Section {
                                Text(probe.proof.stage).font(.headline)
                                if let run = probe.proof.automatedRun {
                                    Text("Automatic test · Run \(run) of 3")
                                }
                                if probe.proof.ended {
                                    Text(probe.proof.verifiedDirectTrial ? "Direct · SSH-verified Mac Authentication" :
                                        probe.proof.macAuthentication ? "SSH + UDP · Mac Authentication" :
                                        (probe.proof.forwarded ? "SSH + UDP · Apple SRP" : "Direct reference"))
                                    if probe.proof.directKeyMatched { Text("Screen Sharing key matched") }
                                    Text("UDP sockets \(probe.proof.udpSockets) · Received \(probe.proof.udpReceived)")
                                    Text("Video packets \(probe.proof.videoSRTP) · Decoded \(probe.proof.decoded)")
                                    Text("Complete frames \(probe.proof.completeFrames) · \(probe.proof.videoSeconds)s")
                                    if probe.reportFailed { Text("Couldn’t save the test report.") }
                                }
                            }
                            if let note = probe.loginMessage { Text(note).foregroundStyle(.secondary) }
                            Section {
                                if probe.saved {
                                    Text("Login saved on this device")
                                    Button("Forget saved login", role: .destructive) { probe.forgetLogin() }
                                } else {
                                    TextField("Mac account", text: $account)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    SecureField("Mac password", text: $password)
                                    Toggle(UIDevice.current.userInterfaceIdiom == .pad
                                           ? "Remember on this iPad" : "Remember on this iPhone", isOn: $remember)
                                }
                            } header: { Text("Test Mac · \(LocalTarget.address)") } footer: {
                                Text("Only verified direct tests can save or use the login in this app’s local Keychain.")
                            }
                            Section {
                                Button("Run automatic test") { start(false, macAuthentication: true, automatic: true) }
                                    .fontWeight(.semibold)
                            } footer: {
                                Text("Up to three 60-second runs with one-minute pauses. Moves the pointer twice without clicking. The mini may go dark. Stop if its display doesn’t return.")
                            }.disabled(!ready)
                            Section("Single run") {
                                Button("4 · Verified direct High Performance") { start(false, macAuthentication: true) }
                                Button("5 · Verified direct · 60 fps") { start(false, macAuthentication: true, fps: 60) }
                            }.disabled(!ready)
                            if !probe.saved {
                                Section {
                                    Button("1 · Direct reference") { start(false) }
                                    Button("2 · SSH + UDP · Apple SRP") { start(true) }
                                    Button("3 · SSH + UDP · Mac Authentication") { start(true, macAuthentication: true) }
                                } footer: {
                                    Text("One run at a time. Wait for the Mac display to return before the next run. No Standard fallback.")
                                }.disabled(account.isEmpty || password.isEmpty || phase != .active)
                            }
                        }
                    }
                }
                .navigationTitle("HP Route Test")
                .navigationBarTitleDisplayMode(.inline)
                .privacySensitive()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                account = ""
                password = ""
                probe.cancel("Device locked")
            }
            .onChange(of: phase, initial: true) { _, next in
                if next != .active {
                    password = ""
                    account = ""
                    probe.cancel("Interrupted")
                } else {
                    probe.refreshLogin()
                }
            }
        }
    }

    private var ready: Bool {
        phase == .active && (probe.saved || (!account.isEmpty && !password.isEmpty))
    }

    private var observation: some View {
        VStack(spacing: 12) {
            if let run = probe.proof.automatedRun { Text("Automatic test · \(run) of 3").font(.subheadline) }
            Text(probe.proof.stage).font(.headline).multilineTextAlignment(.center)
            Text("\(probe.proof.targetFPS ?? 30) fps target · \(probe.proof.videoSeconds) of 60 s")
                .monospacedDigit()
            Color.black.aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    if phase == .active, let session = probe.viewer,
                       session.connectionState.isConnected, probe.proof.canPresent {
                        VideoBandView(renderer: session.videoBandRenderer).id(probe.proof.attempt)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .clipped()
            Text("Video packets \(probe.proof.videoSRTP) · Commits \(probe.proof.completeFrames)")
                .font(.caption).monospacedDigit()
            if probe.proof.canPresent {
                Text(probe.proof.layerAttached == true && probe.proof.layerReady == true
                        ? "Video layer ready" : "Waiting for video layer").font(.caption)
                if probe.proof.automatedRun != nil {
                    Text("Pointer writes · \(probe.proof.writtenMoves ?? 0) of 2").monospacedDigit()
                } else {
                    HStack {
                        Button("Move left") { probe.movePointer(left: true) }
                        Button("Move to center") { probe.movePointer(left: false) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(!probe.proof.balanced || probe.proof.layerAttached != true ||
                              probe.proof.layerReady != true || probe.closing)
                }
            }
            if probe.reportFailed { Text("Couldn’t save the test report.") }
            Button(probe.closing ? "Closing · Stop sequence" : "Stop", role: .destructive) {
                probe.cancel("Stopped by operator")
            }.buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private func start(_ forwarded: Bool, macAuthentication: Bool = false, fps: Int = 30, automatic: Bool = false) {
        probe.start(forwarded: forwarded, macAuthentication: macAuthentication, account: account, password: password,
                    fps: fps, remember: remember, run: automatic ? 1 : nil)
        password = ""
        account = ""
    }
}
