#if DEBUG && RETURN_QA
import SwiftUI
import Network
import RFBRendering
import AVFoundation
import Darwin

/// The sender transmits only generated colour bars. It has no remote input,
/// login or file operations. TCP controls a UDP test stream for this run.
@MainActor
final class Probe: NSObject, ObservableObject {
    @Published var message = "Ready"
    @Published var count = 0
    @Published var windowed = ReturnPlayback.optedIn
    @Published var running = false
    private var playback: ReturnPlayback?
    private var control: NWConnection?
    private var video: NWConnection?
    private var decoder: VideoStreamManager?
    private var id = UUID()
    private var epoch: UInt8?
    private var away: TimeInterval?
    private var resumed: TimeInterval?
    private var retry: Task<Void, Never>?
    private var transportReady = false
    private var backgroundFrames = 0
    private var connected = 0
    private var once = false
    private var lastBackground: TimeInterval = 0
    private var largestGap: TimeInterval = 0
    private var paused = false
    private var output: FileHandle?
    private let args = CommandLine.arguments
    private var mirror: Bool { args.contains("--mirror") }
    private var size: CGSize { CGSize(width: 640, height: mirror ? 480 : 400) }
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    let container = Preview()

    override init() {
        super.init()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("return-events.txt")
        try? Data().write(to: url, options: .completeFileProtection)
        output = try? FileHandle(forWritingTo: url)
        event("initial enabled=\(windowed) mirror=\(mirror) pid=\(getpid())")
        if args.contains("--enable-pip") { setPreference(true) }
        if args.contains("--disable-pip") { setPreference(false) }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(inactive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(stop), name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        center.addObserver(self, selector: #selector(stop), name: DirectAppLockV1.locked, object: nil)
    }

    func event(_ text: String) {
        let row = "\(Int(Date().timeIntervalSince1970 * 1000)) \(text)"
        print("RETURN",row)
        try? output?.write(contentsOf: Data((row+"\n").utf8))
    }

    func setPreference(_ enabled: Bool) {
        if running { stop() }
        ReturnPlayback.optedIn = enabled
        windowed = enabled
        event("preference enabled=\(enabled)")
    }

    func appear() {
        guard !once else { return }
        once = true
        if args.contains("--start") && UIApplication.shared.applicationState == .active { start() }
    }

    func start() {
        guard !running, UIApplication.shared.applicationState == .active else { return }
        guard let i = args.firstIndex(of: "--stream"), i+2 < args.count,
              let address = IPv4Address(args[i+1]), let port = UInt16(args[i+2]), port > 49000 else {
            message = "Launch from the local test runner"
            return
        }
        let octets = [UInt8](address.rawValue)
        guard octets[0] == 127 || octets[0] == 10 || (octets[0] == 192 && octets[1] == 168) ||
                (octets[0] == 172 && (16...31).contains(octets[1])) else { return }
        running = true
        UIApplication.shared.isIdleTimerDisabled = true
        message = "Receiving test pattern"
        let display = ReturnPlayback { [weak self] in self?.event($0) }
        guard display.permitted else { stop(); return }
        playback = display
        display.onClose = { [weak self] in
            guard let self, UIApplication.shared.applicationState == .background else { return }
            self.pauseSender()
        }
        container.show(display.layer)
        display.configure()
        let endpoint = NWEndpoint.hostPort(host: .ipv4(address), port: NWEndpoint.Port(rawValue: port)!)
        open(endpoint, replacing: false)
        Task { [weak self, weak display] in
            try? await Task.sleep(for: .seconds(410))
            if let self, self.playback === display { self.stop() }
        }
    }

    private func open(_ endpoint: NWEndpoint, replacing: Bool) {
        id = UUID()
        let session = id
        control?.cancel()
        video?.cancel()
        decoder?.stopStream()
        transportReady = false
        epoch = nil
        paused = false
        let manager = VideoStreamManager()
        let width = Int(size.width), height = Int(size.height)
        guard let updates = DesktopVideoUpdates(size: size, regions: [91: CGRect(origin:.zero,size:size)],
            stream: 1, media: 1, nativeMirror: mirror, deliver: { [weak self] update in
                guard let self, self.id == session else { return }
                self.frame(update)
            }) else { stop(); return }
        manager.startStream(streamID: 4, width: width, height: height, usesDecodingOrderNumbers: false,
            numberOfTiles: 1, taggedFrame: { buffer, source, time, stream, media in
                updates.offer(buffer,source:source,timestamp:time,stream:stream,media:media)
            }, frameCallback: { _, _ in })
        decoder = manager
        let tcp = NWConnection(to: endpoint, using: .tcp)
        let udp = NWConnection(to: endpoint, using: .udp)
        control = tcp
        video = udp
        let nonce = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        tcp.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.id == session else { return }
                switch state {
                case .ready:
                    self.connected += 1
                    self.transportReady = true
                    self.event("connected count=\(self.connected) replacement=\(replacing)")
                    self.send((self.mirror ? "M" : "V") + nonce)
                    self.resumeSender(nonce)
                case .failed: self.event("tcpFailed")
                case .waiting: self.event("tcpWaiting")
                default: break
                }
            }
        }
        udp.start(queue: .main)
        receive(session)
        tcp.start(queue: .main)
    }

    private var nonce: String?
    private func send(_ line: String) {
        control?.send(content: Data((line+"\n").utf8), completion:.idempotent)
    }

    private func receive(_ session: UUID) {
        video?.receiveMessage { [weak self] bytes, _, _, error in
            MainActor.assumeIsolated {
                guard let self, self.id == session else { return }
                if error != nil { self.event("udpFailed"); return }
                if let bytes, bytes.count >= 12, bytes.count < 1400, !self.paused,
                   self.epoch == bytes[bytes.startIndex+4] >> 2,
                   UIApplication.shared.applicationState != .background || self.playback?.allowBackground == true {
                    _ = self.decoder?.feedRTPData(bytes)
                }
                self.receive(session)
            }
        }
    }

    private func resumeSender(_ nonce: String) {
        guard transportReady, let tcp = control, let udp = video else { return }
        self.nonce = nonce
        paused = false
        epoch = nil
        let session = id
        send("resume")
        tcp.receive(minimumIncompleteLength:1,maximumLength:1) { [weak self] bytes,_,_,_ in
            MainActor.assumeIsolated {
                guard let self, self.id == session else { return }
                self.epoch = bytes?.first
                self.event(self.epoch == nil ? "controlClosed" : "freshGeneration")
            }
        }
        Task { [weak self] in
            for _ in 0..<4 {
                guard let self, self.id == session, !self.paused else { return }
                udp.send(content: Data(nonce.utf8),completion: .idempotent)
                try? await Task.sleep(for: .milliseconds(230))
            }
        }
    }

    private func pauseSender() {
        guard running, !paused else { return }
        paused = true
        epoch = nil
        send("pause")
        event("pauseRequested")
    }

    @objc private func inactive() {
        if running { event("inactive") }
    }

    @objc private func background() {
        guard running, let playback else { return }
        away = uptime
        retry?.cancel()
        backgroundFrames = playback.backgroundFrames
        largestGap = 0
        lastBackground = uptime
        event("background possible=\(playback.possible) active=\(playback.active)")
        sample("leave")
        guard playback.permitted else { stop(); return }
        if !windowed || !playback.possible && !playback.inTransition && !playback.active {
            pauseSender()
        } else {
            Task { [weak self, weak playback] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, self.away != nil, let playback, self.playback === playback else { return }
                if !playback.active { self.pauseSender() }
            }
        }
    }

    @objc private func foreground() {
        if !running && once && !startedOnce && args.contains("--start") { start(); return }
        guard running, let away, let display = playback else { return }
        guard display.permitted else { stop(); return }
        let actual = uptime
        event("return elapsed=\(Int((actual-away)*1000)) active=\(display.active) starts=\(display.starts) backgroundFrames=\(display.backgroundFrames-backgroundFrames) maxGap=\(Int(1000*max(largestGap,actual-lastBackground)))")
        self.away = nil
        resumed = actual
        sample("return")
        display.resumeInline()
        epoch = nil
        if let nonce { resumeSender(nonce) }
        let original = id
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, self.id == original, self.resumed != nil,
                  let endpoint = self.control?.endpoint, UIApplication.shared.applicationState == .active else { return }
            self.event("replace")
            self.open(endpoint, replacing:true)
        }
    }

    private var startedOnce = false
    private func frame(_ update: DesktopVideoUpdates.Complete) {
        guard let epoch, UInt8(update.timestamp >> 26) == epoch, let display = playback,
              display.feed(update, size:size) else { return }
        count += 1
        if away != nil {
            largestGap = max(largestGap,uptime-lastBackground)
            lastBackground = uptime
            if display.backgroundFrames % 100 == 0 { sample("background") }
        } else if let resumed {
            retry?.cancel()
            self.resumed = nil
            event("fresh ms=\(Int((uptime-resumed)*1000)) connections=\(connected) count=\(count)")
        }
        if count == 4 {
            message = "Receiving live HEVC"
            event("ready possible=\(display.possible) enabled=\(windowed)")
        }
    }

    private func sample(_ point: String) {
        guard let display = playback else { return }
        var usage = rusage()
        _ = getrusage(RUSAGE_SELF,&usage)
        let ms = (usage.ru_utime.tv_sec+usage.ru_stime.tv_sec)*1000 +
            Int(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)/1000
        event("sample \(point) enqueued=\(display.enqueued) cpuMS=\(ms) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
        display.layer.sampleBufferRenderer.loadVideoPerformanceMetrics { [weak self] stats in
            guard let stats else { return }
            let total = stats.totalNumberOfFrames, dropped = stats.numberOfDroppedFrames
            Task { @MainActor in self?.event("render \(point) total=\(total) dropped=\(dropped)") }
        }
    }

    @objc func stop() {
        startedOnce = true
        guard running else { return }
        id = UUID()
        retry?.cancel()
        running = false
        playback?.retire()
        playback = nil
        decoder?.stopStream()
        decoder = nil
        control?.cancel()
        video?.cancel()
        nonce = nil
        away = nil
        resumed = nil
        connected = 0
        count = 0
        UIApplication.shared.isIdleTimerDisabled = false
        message = "Stopped"
        event("stopped")
    }
}

final class Preview: UIView {
    weak var display: CALayer?
    func show(_ layer: CALayer) {
        display = layer
        self.layer.addSublayer(layer)
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        display?.frame = bounds
    }
}

struct Pattern: UIViewRepresentable {
    let preview: Preview
    func makeUIView(context: Context) -> Preview { preview }
    func updateUIView(_ view: Preview, context: Context) {}
}

@main struct ReturnLabApp: App {
    @StateObject private var probe = Probe()
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section {
                        Pattern(preview: probe.container)
                            .aspectRatio(4/3, contentMode:.fit)
                            .listRowInsets(EdgeInsets())
                        LabeledContent(probe.message, value: "\(probe.count) frames")
                            .monospacedDigit()
                    } header: { Text("Synthetic desktop") }
                    Section {
                        Toggle("Automatic Picture in Picture", isOn: Binding(
                            get: {probe.windowed}, set: {probe.setPreference($0)}))
                            .accessibilityIdentifier("pipPref")
                    } footer: {
                        Text("Show the test stream when you switch apps. Changing this setting stops the current test.")
                    }
                    Button(probe.running ? "Stop" : "Start") {
                        if probe.running { probe.stop() } else { probe.start() }
                    }
                }.navigationTitle("Return Test")
            }.onAppear { probe.appear() }
        }
    }
}
#endif
