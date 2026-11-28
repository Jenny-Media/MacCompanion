#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_INTERNAL
import Darwin
import Observation
import SwiftUI
import rootshellVNC

struct DirectHighPerformanceView: View {
    let mac: DirectMacRecordV1
    let connectionEstablished: () -> Void
    let exit: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var appLock = DirectAppLockV1.shared
    @State private var connection = DirectHighPerformanceConnection()
    @State private var keyboard = VNCKeyboardCapture()
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Group {
                if let session = connection.session, session.hasProtectedHighPerformanceFrame,
                   session.connectionState.isConnected, scenePhase == .active, appLock.canResumeRemoteSession {
                    RemoteDesktopView(session: session, keyboardCapture: keyboard, hostOwnsRecoveryChrome: true)
                        .hidesHUD(true)
                } else {
                    Form {
                        Section {
                            Picker("Address", selection: $address) {
                                ForEach(mac.addresses, id: \.self) { Text($0).tag($0) }
                            }
                            TextField("Mac username", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("Mac password", text: $password)
                        } footer: {
                            Text("Enable Screen Sharing on an Apple silicon Mac. Connect from the same network or a private route that supports UDP.")
                        }
                        .disabled(connection.session != nil || connection.retiring)
                        if let notice = connection.notice {
                            Section { Text(notice).accessibilityIdentifier("high-performance-notice") }
                        }
                        if let session = connection.session {
                            Section {
                                HStack {
                                    ProgressView()
                                    Text(session.connectionState.isConnected ? "Waiting for protected video…" : "Connecting…")
                                }
                                Button("Stop", role: .cancel) { connection.stop() }
                            }
                        } else {
                            Button("Connect") {
                                if connection.start(mac: mac, address: address, username: username, password: password) {
                                    password = ""
                                }
                            }
                            .disabled(connection.retiring || username.isEmpty || password.isEmpty || address.isEmpty)
                            .accessibilityIdentifier("high-performance-connect")
                        }
                    }
                }
            }
            .navigationTitle("High Performance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        connection.stop()
                        exit()
                    }
                }
                if connection.session?.hasProtectedHighPerformanceFrame == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(keyboard.softwareKeyboardRequested ? "Hide Keyboard" : "Show Keyboard",
                               systemImage: "keyboard") {
                            keyboard.softwareKeyboardRequested.toggle()
                        }
                        .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .onAppear { if address.isEmpty { address = mac.addresses.first ?? "" } }
        .onDisappear { connection.stop(); password = "" }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { connection.stop(); password = "" }
        }
        .onChange(of: appLock.canResumeRemoteSession) { _, available in
            if !available { connection.stop(); password = "" }
        }
        .onChange(of: connection.session?.connectionState) { _, state in
            if state == .disconnected, connection.session != nil {
                connection.stop(notice: "Screen Sharing disconnected.")
            }
        }
        .onChange(of: connection.session?.hasProtectedHighPerformanceFrame) { _, ready in
            if ready == true, scenePhase == .active, appLock.canResumeRemoteSession {
                connectionEstablished()
            }
        }
        .onChange(of: connection.session == nil) { _, stopped in
            if stopped { keyboard = VNCKeyboardCapture() }
        }
    }
}

@MainActor @Observable private final class DirectHighPerformanceConnection {
    private(set) var session: VNCSession?
    private(set) var notice: String?
    private(set) var retiring = false
    @ObservationIgnored private var attempt: Task<Void, Never>?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var lease: UUID?

    func start(mac: DirectMacRecordV1, address: String, username: String, password: String) -> Bool {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard session == nil, !retiring, DirectAppLockV1.shared.canResumeRemoteSession,
              DirectClientPlatformV1.sessionAvailable, mac.addresses.contains(address),
              let port = UInt16(exactly: mac.port), port > 0 else { return false }
        guard !user.isEmpty, user.utf8.count <= 255, !user.utf8.contains(0),
              !password.isEmpty, password.utf8.count <= 1024, !password.utf8.contains(0) else {
            notice = "Enter a valid Mac username and password."
            return false
        }
        guard !DirectMacConnections.shared.isActive(mac.id) else {
            notice = "Close the other connection to this Mac first."
            return false
        }

        var configuration = VNCConfiguration(enableRemoteAudio: true, targetFrameRate: 30,
                                             reconnectionPolicy: .init(isEnabled: false, maximumAttempts: 0))
        configuration.requiresProtectedHighPerformance = true
        let viewer = VNCSession(configuration: configuration)
        viewer.userDisconnectHandler = { [weak self] in self?.stop() }
        notice = nil
        session = viewer
        lease = DirectMacConnections.shared.begin(macID: mac.id, kind: "high-performance") { [weak self] in
            self?.stop(notice: "This Mac’s access changed.")
        }

        attempt = Task { [weak self, weak viewer] in
            let numeric = await Task.detached { Self.resolve(address, port: port) }.value
            guard let self, let viewer, self.session === viewer, !Task.isCancelled else { return }
            guard DirectAppLockV1.shared.canResumeRemoteSession, DirectClientPlatformV1.sessionAvailable else {
                self.stop()
                return
            }
            guard let numeric else {
                self.stop(notice: "This address could not be resolved to a Mac on a private network.")
                return
            }
            do {
                try await viewer.connect(credentials: .init(host: numeric, port: port, password: password, username: user))
            } catch {
                guard self.session === viewer, !Task.isCancelled else { return }
                self.stop(notice: Self.failureMessage(error))
            }
        }
        deadline = Task { [weak self, weak viewer] in
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            guard let self, let viewer, self.session === viewer, !viewer.hasProtectedHighPerformanceFrame else { return }
            self.stop(notice: viewer.connectionState.isConnected
                ? "Protected video did not start. Check that the connection allows UDP."
                : "Couldn’t reach Screen Sharing. Check the address and the Mac’s Sharing settings.")
        }
        return true
    }

    func stop(notice: String? = nil) {
        guard let viewer = session else { return }
        self.notice = notice
        session = nil
        let lease = self.lease
        self.lease = nil
        attempt?.cancel()
        attempt = nil
        deadline?.cancel()
        deadline = nil
        retiring = true
        viewer.disconnect()
        Task {
            await viewer.disconnectAndWait()
            retiring = false
            DirectMacConnections.shared.end(lease)
        }
    }

    private static func failureMessage(_ error: Error) -> String {
        guard let error = error as? VNCError else { return "Couldn’t open High Performance Screen Sharing." }
        if case .authenticationFailed = error {
            return "The Mac rejected the login or doesn’t support this authentication method. Check the account and Screen Sharing access."
        }
        return "Couldn’t start High Performance Screen Sharing. Check that the Mac is reachable and supports High Performance."
    }

    private nonisolated static func resolve(_ host: String, port: UInt16) -> String? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let list else { return nil }
        defer { freeaddrinfo(list) }
        var candidate: UnsafeMutablePointer<addrinfo>? = list
        while let entry = candidate {
            let address = entry.pointee
            candidate = address.ai_next
            guard CompanionVNCLocalEndpoint(address.ai_addr, Int(address.ai_addrlen)) else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address.ai_addr, address.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0,
               let numeric = String(validating: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) {
                return numeric
            }
        }
        return nil
    }
}
#endif
