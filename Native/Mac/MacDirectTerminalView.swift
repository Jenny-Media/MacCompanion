#if os(macOS) && MACCOMPANION_VNC_DEVELOPMENT
import AppKit
import SwiftUI
import SwiftTerm

struct MacDirectTerminalView: View {
    @Environment(\.openWindow) private var openWindow
    let mac: DirectMacRecordV1
    let sessionID: UUID
    private let sessionLibraryURL: URL
    @State private var session: DirectTerminalSession
    @State private var draft: DirectFilesLoginDraft
    @State private var loginAttempt: DirectFilesLoginDraft.AuthenticationAttempt?
    private var password: String { draft.password }
    private var remember: Bool { draft.remember }
    @State private var key: TerminalSSHKey?
    @State private var keyName = ""
    @State private var keyFile: MacSSHKeyFileReference?
    @State private var keyPassphrase = ""
    @State private var needsPassphrase = false
    @State private var preparingKey = false
    @State private var preparation = UUID()
    @State private var sheet: Sheet?
    @State private var issue: DirectRecoveryNotice?
    @State private var window = MacWindowHandle()
    @State private var surface = MacTerminalHandle()
    @State private var actions: [VNCQuickAction] = []
    @State private var keyboard = TerminalKeyboardPreferences()
    @State private var appearance = DirectAppearanceV1.shared
    @State private var loadedInitialLogin = false
    @State private var storedFontSize: Double
    @State private var closed = false
    @Environment(\.colorScheme) private var colorScheme
    private enum Sheet: String, Identifiable { case keys, controls, keyboard, install, manual, identity, pro, connectionDetails; var id: String { rawValue } }
    init(mac: DirectMacRecordV1, sessionID: UUID = UUID(), libraryURL: URL = DirectMacLibraryV1.defaultURL,
         session: DirectTerminalSession? = nil, loginDraft: DirectFilesLoginDraft = DirectFilesLoginDraft()) {
        self.mac = mac; self.sessionID = sessionID; self.sessionLibraryURL = libraryURL; _session = State(initialValue: session ?? DirectTerminalSession(mac: mac, libraryURL: libraryURL))
        _draft = State(initialValue: loginDraft)
        _storedFontSize = State(initialValue: UserDefaults.standard.object(forKey: "mac-terminal-font-size-v1") as? Double ?? 14)
    }
    private var fontSize: Double { storedFontSize.isFinite ? min(28, max(10, storedFontSize)) : 14 }
    private var busy: Bool { session.connecting || preparingKey }
    private var phase: MacConnectionPhase { session.connected ? .connected : busy ? .connecting : session.recovery != nil ? .disconnected : .signIn }
    var body: some View {
        ZStack {
            MacTerminalSurface(session: session, handle: surface, colors: appearance.terminal, fontSize: fontSize)
                .padding(8).background(Color(nsColor: .textBackgroundColor))
                .environment(\.colorScheme, appearance.terminal == .app ? colorScheme : appearance.terminal == .dark ? .dark : .light)
                .opacity(session.connected ? 1 : 0)
            if !session.connected {
                MacSignInPanel(mac: mac, mode: .terminal) {
                        Picker("Sign in with", selection: Binding(get: { draft.method }, set: { draft.selectMethod($0); keyPassphrase = ""; needsPassphrase = false; loadLogin() })) {
                            ForEach(TerminalLoginMethod.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).disabled(busy)
                        MacCredentialFields(username: $draft.username, password: $draft.password, showsPassword: draft.method == .password,
                                            enabled: !busy && DirectAppLockV1.shared.canAccess, prefix: "mac-terminal", submit: connect)
                            .frame(height: draft.method == .password ? 104 : 45)
                        if draft.method == .sshKey {
                            HStack {
                                Label(key == nil && keyFile == nil ? "No SSH key selected" : keyName, systemImage: keyFile == nil ? "key" : "doc")
                                Spacer()
                                Button("Choose…") { sheet = .keys }
                            }.disabled(busy)
                            if keyFile != nil {
                                Text("Read from the original file when connecting.").font(.caption).foregroundStyle(.secondary)
                                if needsPassphrase { SecureField("Key passphrase", text: $keyPassphrase).onSubmit(connect).disabled(busy) }
                            } else {
                                Menu("Key Setup") {
                                    Button("Install Public Key") { sheet = DirectProAccess.shared.hasPro ? .install : .pro }
                                    Button("Manual Key Setup") { sheet = .manual }
                                }.disabled(busy)
                            }
                        } else { Toggle("Save login on this Mac", isOn: $draft.remember).disabled(busy).help("Store this Mac’s Terminal credentials in Keychain.") }
                        DisclosureGroup("Connection Details") { DirectConnectionDetailsRows(mac: mac, desktop: false, context: session.connectionSummary, notice: session.recovery) }
                            .font(.subheadline)
                        if let issue { DirectRecoveryCard(notice: issue, primary: .init(title: "Retry") { loadLogin() }) }
                        if let recovery = session.recovery {
                            DirectRecoveryCard(notice: recovery, primary: recoveryAction(recovery), secondary: recovery.reason == .keyRejected ? .init(title: "Use Password") { draft.selectMethod(.password); loadLogin(); session.clearRecovery() } : nil)
                        }
                } status: {
                    HStack {
                        if busy {
                            ProgressView().controlSize(.small)
                            Text(preparingKey ? "Reading key file…" : session.connectionStatus)
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                .help(preparingKey ? "Reading key file…" : session.connectionStatus)
                            Spacer()
                            Button("Cancel") { cancelPreparation(); session.cancelConnection(); loginAttempt = nil }
                        } else {
                            Button("Cancel") { window.window?.performClose(nil) }.keyboardShortcut(.cancelAction)
                                .accessibilityIdentifier("mac-terminal-login-cancel")
                            Spacer()
                            Button("Connect", systemImage: "arrow.right", action: connect).buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                                .disabled(draft.username.isEmpty || (draft.method == .sshKey ? key == nil && keyFile == nil : password.isEmpty))
                                .accessibilityIdentifier("mac-terminal-connect")
                        }
                    }.frame(height: 36)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MacConnectionStatusBar(phase: phase, service: "Remote Login · SSH", addresses: mac.addresses) }
        .frame(minWidth: 520, minHeight: 360)
        .navigationTitle(mac.name + " · Terminal")
        .toolbar {
            Button("Files", systemImage: "folder") {
                guard let context = session.filesContext else { return }
                openWindow(id: "direct-files", value: DirectFilesWindowRequest(macID: mac.id, terminalID: sessionID, connectionGeneration: context.generation))
            }
                .disabled(!session.connected)
                .help("Browse files using this Terminal connection").accessibilityIdentifier("session-files")

            if session.connected {
                Button("Connection Details", systemImage: "info.circle") { sheet = .connectionDetails }
                    .help(session.activeEndpoint?.inUseLabel ?? "Connection Details")
                Button("Disconnect", systemImage: "power") { session.stop() }
                    .labelStyle(.titleAndIcon).help("End this SSH connection and keep its window open")
                Menu("Text Size", systemImage: "textformat.size") {
                    Button("Larger Text") { storedFontSize = min(28, fontSize + 1) }.disabled(fontSize >= 28)
                    Button("Smaller Text") { storedFontSize = max(10, fontSize - 1) }.disabled(fontSize <= 10)
                    Button("Reset Text Size") { storedFontSize = 14 }
                    Divider()
                    Text("\(Int(fontSize)) pt")
                }.help("Adjust terminal text size on this Mac")
                Menu("Quick Actions", systemImage: "keyboard") {
                    MacQuickActionsMenu(actions: actions, perform: { if window.acceptsActions { surface.view?.perform($0) } }, customize: { sheet = .controls })
                    if DirectProAccess.shared.hasPro {
                        Divider()
                        ForEach(keyboard.keys) { key in Button(key.title) { surface.view?.sendAccessory(key) } }
                        ForEach(keyboard.snippets) { snippet in Button(snippet.name) { surface.view?.sendText(snippet.text) } }
                    }
                    Divider()
                    Button("Customize Keys & Snippets") { sheet = .keyboard }
                }.help("Send a configured key, shortcut or snippet")
                Button(window.fullScreen ? "Exit Full Screen" : "Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { window.toggleFullScreen() }.help("Toggle full screen for this window")
            }
            Button("Controls", systemImage: "slider.horizontal.3") { sheet = .controls }.help("Configure terminal appearance and quick actions")
        }
        .sheet(item: $sheet, onDismiss: { loadKey(); loadControls() }) { item in
            Group {
                switch item {
                case .keys: MacSSHKeyManager(mac: mac, changed: { loadKey(preferSelected: true); session.clearRecovery() })
                case .controls: MacDesktopSettings(mode: .terminal, changed: loadControls)
                case .keyboard: TerminalKeyboardSettings(macID: mac.id, changed: loadControls)
                case .install: TerminalKeyInstallView(mac: mac, initialUsername: draft.username, changed: { loadKey(preferSelected: true) })
                case .manual: TerminalManualKeySetupView(mac: mac)
                case .identity: TerminalIdentityGuide(macName: mac.name)
                case .pro: DirectProView()
                case .connectionDetails: DirectConnectionInfo(mac: session.mac, activeEndpoint: session.activeEndpoint, context: session.connectionSummary)
                }
            }.frame(minWidth: 520).modifier(MacSheetPrivacyCover())
        }
        .sheet(item: Binding(get: { session.trust }, set: { if $0 == nil { session.answerTrust(false) } })) { request in
            TerminalServerTrustView(macName: mac.name, fingerprint: request.fingerprint) { session.answerTrust($0) }
                .frame(width: 480, height: 410).modifier(MacSheetPrivacyCover())
        }
        .background(MacWindowLifetime { closed = true; MacTerminalFilesRegistry.shared.remove(session, windowID: sessionID); cancelPreparation(); draft.invalidate(); key = nil; session.stop(); MacConnectionRegistry.shared.remove(sessionID) }.frame(width: 0, height: 0))
        .background(MacWindowReader(handle: window).frame(width: 0, height: 0))
        .onAppear {
            MacTerminalFilesRegistry.shared.register(session, windowID: sessionID, libraryURL: sessionLibraryURL)
            loadInitialLogin(); publishStatus()
        }
        .onChange(of: phase) { _, _ in publishStatus() }
        .onChange(of: session.macRemoved) { _, removed in
            if removed { sheet = nil; cancelPreparation(); draft.invalidate(); key = nil; window.window?.close() }
        }
        .onChange(of: storedFontSize) { _, value in UserDefaults.standard.set(value, forKey: "mac-terminal-font-size-v1") }
        .onReceive(NotificationCenter.default.publisher(for: VNCSessionPreferences.actionsChanged)) { _ in loadControls() }
        .onChange(of: session.connected) { _, connected in
            if connected {
                draft.authenticationSucceeded(loginAttempt, retention: session.savedPasswordForConnection ? .saved : .notRequested)
                loginAttempt = nil; keyPassphrase = ""
            } else {
                draft.passwordSessionEnded()
                loadLogin()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MacSSHKeyFileStore.changed)) { _ in
            if !session.connected && !busy {
                do { if try MacSSHKeyFileStore.selected(mac.id)?.file != keyFile { loadKey(preferSelected: true) } }
                catch { issue = .make(.savedDataUnavailable) }
            }
        }
        .modifier(MacTerminalLifecycle(canResume: { !closed && DirectAppLockV1.shared.canAccess }, suspend: {
            cancelPreparation(); draft.suspend(); session.background()
        }, resume: { draft.resume(); session.foreground(); loadLogin() }))
        .onChange(of: DirectAppLockV1.shared.canAccess) { _, allowed in
            if !allowed { sheet = nil; cancelPreparation(); draft.suspend(); key = nil; surface.view?.lockLocalActions(); session.background() }
            else { draft.resume(); session.foreground(); if loadedInitialLogin { loadLogin(); loadControls() } else { loadInitialLogin() } }
        }
    }
    private func publishStatus() {
        guard !closed else { return }
        MacConnectionRegistry.shared.update(id: sessionID, macID: mac.id, mode: .terminal, phase: phase, window: window)
    }
    private func loadInitialLogin() {
        guard !session.macRemoved, !loadedInitialLogin, DirectAppLockV1.shared.canAccess else { return }
        loadedInitialLogin = true; loadLogin(preferSelected: true); loadControls()
        // Match iPhone's single initial attempt. Cancellation, disconnect and
        // later unlocks still require an explicit request for a new shell.
        if issue == nil, session.recovery == nil, !draft.username.isEmpty,
           (draft.method == .sshKey ? key != nil || keyFile != nil : !password.isEmpty) { connect() }
    }
    private func loadLogin(preferSelected: Bool = false) {
        guard !closed, !session.macRemoved, DirectAppLockV1.shared.canAccess, !session.connected, !busy else { return }
        issue = nil
        do {
            if draft.needsInitialLoad(active: true, allowed: true, signIn: true) {
                draft.initialize(saved: try TerminalSecretStore.login(mac.id))
            }
            try draft.restorePassword(active: true, allowed: true, signIn: true) { try TerminalSecretStore.login(mac.id) }
            loadKey(preferSelected: preferSelected)
        } catch { issue = .make(.savedDataUnavailable) }
    }
    private func loadKey(preferSelected: Bool = false) {
        guard DirectAppLockV1.shared.canAccess else { return }
        do {
            let selection = try MacSSHKeyFileStore.selected(mac.id)
            if keyFile != selection?.file {
                keyPassphrase = ""; needsPassphrase = false
                if issue?.reason == .importUnlock { issue = nil }
            }
            let fileChanged = draft.updateKeyFile(selection?.file)
            if let selection {
                keyFile = selection.file; key = nil; keyName = selection.file.name
                if fileChanged || preferSelected { draft.loadKeyAccount(selection.username, preferSelected: preferSelected) }
                return
            }
            keyFile = nil; keyPassphrase = ""; needsPassphrase = false
            let selected = try TerminalKeyLibraryStore.selected(mac.id)
            key = selected?.key; keyName = selected?.name ?? ""
            let identity = selected.map { DirectFilesLoginDraft.NamedKeyIdentity(id: $0.id, fingerprint: $0.key.fingerprint) }
            if draft.updateNamedKey(identity) || fileChanged || preferSelected { draft.loadKeyAccount(selected?.key.username, preferSelected: preferSelected) }
        } catch { issue = .make(.savedDataUnavailable) }
    }
    private func loadControls() {
        guard DirectAppLockV1.shared.canAccess else { return }
        actions = VNCSessionPreferences.actions(.terminal)
        do { keyboard = try TerminalKeyboardPreferences.load(mac.id) }
        catch { session.controlsRecovery = .make(.controlsUnavailable) }
    }
    private func connect() {
        issue = nil
        guard !closed, DirectAppLockV1.shared.canAccess, !session.connected, !busy else { return }
        if draft.method == .sshKey {
            if let keyFile {
                connectFile(keyFile); return
            } else {
                guard let key else { return }
                do { guard try MacLoginPolicy.canUseSSHKey(key) else { sheet = .pro; return } }
                catch { issue = .make(.savedDataUnavailable, message: "The selected SSH key is unavailable. Existing keys are kept; choose a key and retry."); return }
            }
        }
        loginAttempt = draft.authenticationAttempt(account: draft.username, password: draft.method == .password ? password : nil, remember: remember)
        session.connect(username: draft.username, password: password, remember: remember,
                        key: draft.method == .sshKey ? key : nil)
    }
    private func cancelPreparation() { preparation = UUID(); preparingKey = false; keyPassphrase = "" }
    private func connectFile(_ file: MacSSHKeyFileReference) {
        let selection: MacSSHKeyFileStore.LoginSelection
        do {
            guard try MacSSHKeyFileStore.canUse(file) else { sheet = .pro; return }
            guard let current = try MacSSHKeyFileStore.loginSelection(fileID: file.id, macID: mac.id, fingerprint: file.fingerprint),
                  current.file == file else { throw MacSSHKeyFileStore.Failure.unavailable }
            selection = current
        } catch { issue = .make(.savedDataUnavailable, message: error.localizedDescription); return }
        let token = UUID(), account = draft.username, passphrase = keyPassphrase
        preparingKey = true; preparation = token; keyPassphrase = ""
        Task {
            let result = await Task.detached(priority: .userInitiated) { try file.read(passphrase: passphrase) }.result
            guard preparation == token, !closed, DirectAppLockV1.shared.canAccess else { return }
            preparingKey = false
            do {
                guard keyFile == file, try MacSSHKeyFileStore.selected(mac.id)?.file == file else { throw MacSSHKeyFileStore.Failure.unavailable }
                guard try MacSSHKeyFileStore.canUse(file) else { sheet = .pro; return }
                let parsed = try result.get()
                loginAttempt = draft.authenticationAttempt(account: account, password: nil, remember: false)
                session.connect(username: account, key: parsed, fileSelection: selection)
            } catch TerminalSSHKey.KeyFailure.passphrase {
                needsPassphrase = true
                issue = .make(.importUnlock, message: "Enter the passphrase for this key file. It is used for this connection only.")
            } catch { issue = .make(.savedDataUnavailable, message: error.localizedDescription) }
        }
    }
    private func recoveryAction(_ notice: DirectRecoveryNotice) -> DirectRecoveryAction {
        switch notice.reason {
        case .keyRejected:
            if keyFile != nil { .init(title: "Choose Key File") { sheet = .keys } }
            else { .init(title: "Set Up Key", pro: true) { sheet = DirectProAccess.shared.hasPro ? .install : .pro } }
        case .serverChanged: .init(title: "How to Verify", perform: { sheet = .identity })
        case .savedDataUnavailable: .init(title: "Retry") { loadLogin(); session.clearRecovery() }
        case .terminalEnded, .inputPaused: .init(title: "Open New Shell", perform: reconnect)
        case .connectionCancelled: .init(title: "Return to Login", perform: session.clearRecovery)
        default: .init(title: "Try Again", perform: connect)
        }
    }
    private func reconnect() {
        if draft.method == .password, password.isEmpty { loadLogin() }
        if draft.method == .sshKey, key == nil { loadKey() }
        if issue == nil { connect() }
    }
}

/// System sleep suspends every session, including when app unlock is disabled.
/// Switching apps or terminal windows does not suspend an established shell.
struct MacTerminalLifecycle: ViewModifier {
    let canResume: @MainActor () -> Bool
    let suspend: @MainActor () -> Void
    let resume: @MainActor () -> Void
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: DirectClientPlatformV1.didEnterBackground)) { _ in suspend() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in resumeIfAllowed() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)) { _ in resumeIfAllowed() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in resumeIfAllowed() }
    }
    private func resumeIfAllowed() { if canResume() { resume() } }
}

@MainActor final class MacTerminalHandle { weak var view: MacRemoteTerminalSurface? }

struct MacTerminalSurface: NSViewRepresentable {
    let session: DirectTerminalSession
    let handle: MacTerminalHandle
    let colors: DirectTerminalAppearance
    var fontSize: Double = 14
    func makeCoordinator() -> Coordinator { Coordinator(session: session) }
    func makeNSView(context: Context) -> MacRemoteTerminalSurface {
        let view = MacRemoteTerminalSurface(frame: CGRect(x: 0, y: 0, width: 700, height: 440), font: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
        view.session = session; view.terminalDelegate = context.coordinator; view.installInputGate()
        view.cancelOpenLink = { [weak coordinator = context.coordinator] in coordinator?.links.cancel() }
        session.suspendInput = { [weak view] in view?.releaseHeldInput() }
        handle.view = view
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Remote SSH terminal")
        view.setAccessibilityIdentifier("mac-terminal-surface")
        session.received = { [weak view] bytes in view?.feed(byteArray: bytes[...]) }
        return view
    }
    func updateNSView(_ view: MacRemoteTerminalSurface, context: Context) {
        if view.font.pointSize != fontSize { view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
        view.setAccessibilityHidden(!session.connected)
        if !session.connected { context.coordinator.links.cancel() }
        view.appearance = colors == .app ? nil : NSAppearance(named: colors == .dark ? .darkAqua : .aqua)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.nativeForegroundColor = .textColor; view.nativeBackgroundColor = .textBackgroundColor
        }
        if session.connecting && !view.wasConnecting { view.releaseHeldInput(); view.resetToInitialState() }
        view.wasConnecting = session.connecting
        if session.connected, view.window?.isKeyWindow == true, view.window?.firstResponder == nil { view.window?.makeFirstResponder(view) }
    }
    static func dismantleNSView(_ view: MacRemoteTerminalSurface, coordinator: Coordinator) {
        coordinator.links.cancel(); view.cancelOpenLink = {}
        view.releaseHeldInput(); view.session?.received = nil; view.session?.suspendInput = nil
        view.detachInputGate(); view.session = nil; view.terminalDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        let links = MacTerminalLinkConfirmation()
        private weak var session: DirectTerminalSession?
        init(session: DirectTerminalSession) { self.session = session }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { session?.resize(columns: newCols, rows: newRows) }
        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            guard let surface = source as? MacRemoteTerminalSurface, surface.admitGeneratedOutput(data) else { return }
            session?.send(Array(data))
        }
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
        func bell(source: TerminalView) { NSSound.beep() }
        func clipboardCopy(source: TerminalView, content: Data) {}
        func clipboardRead(source: TerminalView) -> Data? { nil }
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            guard let surface = source as? MacRemoteTerminalSurface, surface.localActionsAllowed else { return }
            guard let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return }
            guard let window = source.window else { return }
            links.present(url, in: window, canOpen: { [weak surface, weak session] in
                surface?.accessAllowed() == true && session?.connected == true
            })
        }
    }
}

@MainActor final class MacRemoteTerminalSurface: TerminalView {
    @MainActor private final class ReportSink {
        weak var surface: MacRemoteTerminalSurface?
    }
    private nonisolated let reportSink = ReportSink()

    override init(frame: CGRect, font: NSFont?) {
        super.init(frame: frame, font: font)
        reportSink.surface = self
        semanticPromptClickBehavior = .disabled
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        reportSink.surface = self
        semanticPromptClickBehavior = .disabled
    }
    weak var session: DirectTerminalSession?
    var accessAllowed: () -> Bool = { DirectAppLockV1.shared.canAccess }
    var copyPasteboard: NSPasteboard = .general
    var cancelOpenLink: () -> Void = {}
    var wasConnecting = false
    private var inputMonitor: Any?
    private var observations: [NSObjectProtocol] = []
    private var heldInput = MacTerminalHeldInput()
    private var protocolOutputDepth = 0
    private var releasedButton: Int?
    private var admitsInput: Bool { session?.connected == true && accessAllowed() && window?.isKeyWindow == true && window?.firstResponder === self }
    var localActionsAllowed: Bool { admitsInput }
    override var hasFocus: Bool {
        get { super.hasFocus }
        set { if !newValue, session != nil { releaseHeldInput() }; super.hasFocus = newValue }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observations.forEach(NotificationCenter.default.removeObserver); observations = []
        guard let window else { releaseHeldInput(); return }
        for (name, object) in [(NSWindow.didResignKeyNotification, window as AnyObject),
                               (NSApplication.didResignActiveNotification, NSApplication.shared as AnyObject)] {
            observations.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseHeldInput() }
            })
        }
    }
    func releaseHeldInput() {
        session?.releaseNativeInput(heldInput.releaseAll())
        unmarkText(); inputContext?.discardMarkedText()
    }
    func lockLocalActions() {
        cancelOpenLink(); releaseHeldInput(); selectNone()
        func clearFields(_ view: NSView) {
            if let field = view as? NSTextField {
                (field.currentEditor() as? NSTextView)?.string = ""
                field.stringValue = ""
            }
            view.subviews.forEach(clearFields)
        }
        clearFields(self)
        let hide = NSMenuItem(); hide.tag = NSTextFinder.Action.hideFindInterface.rawValue
        super.performTextFinderAction(hide)
        window?.endEditing(for: nil); window?.makeFirstResponder(nil)
    }
    func admitGeneratedOutput(_ data: ArraySlice<UInt8>) -> Bool {
        let mouse = MacTerminalMouseReport.contains(data)
        guard (!mouse && protocolOutputDepth > 0) || admitsInput else { return false }
        guard heldInput.observe(data, keyboardEvents: protocolOutputDepth == 0 && keyboardEnhancementFlags.contains(.reportEvents),
                                releasedButton: releasedButton) else {
            session?.failNativeInputAdmission(); return false
        }
        return true
    }
    // SwiftTerm's keyDown is public, but not open. Gate AppKit event delivery
    // for this responder without changing the pinned dependency or blocking
    // terminal protocol responses generated while a window is in the background.
    func installInputGate() {
        guard inputMonitor == nil else { return }
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .scrollWheel, .mouseMoved]) { [weak self] event in
            let admitted = MainActor.assumeIsolated {
                guard let self else { return true }
                return self.filterInputEvent(event) != nil
            }
            return admitted ? event : nil
        }
    }
    func filterInputEvent(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        if [.keyDown, .keyUp, .flagsChanged].contains(event.type) {
            guard window.firstResponder === self else { return event }
        } else {
            // A wheel event can target an inactive window without changing its
            // first responder. Hit-test the actual surface so this monitor does
            // not swallow scrolling or pointer events in another control.
            guard let content = window.contentView else { return event }
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            guard let target = content.hitTest(point), target === self || target.isDescendant(of: self) else { return event }
        }
        return admitsInput ? event : nil
    }
    func detachInputGate() {
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }; inputMonitor = nil
        observations.forEach(NotificationCenter.default.removeObserver); observations = []
    }
    private var admitsAction: Bool { session?.connected == true && accessAllowed() && window?.isKeyWindow == true }
    func sendText(_ text: String) {
        guard admitsAction, !text.isEmpty, text.utf8.count <= 65536 else { return }
        let payload = terminalInputStateSnapshot()?.bracketedPasteMode == true ? "\u{1b}[200~" + text + "\u{1b}[201~" : text
        session?.send(Array(payload.utf8))
    }
    func sendAccessory(_ key: TerminalAccessoryKey) {
        guard admitsAction else { return }
        session?.send(key.bytes(applicationCursor: terminalInputStateSnapshot()?.applicationCursor == true))
    }
    func perform(_ action: VNCQuickAction) {
        guard admitsAction, action.valid, action.enabled, action.compatible(with: .terminal) else { return }
        switch action.kind {
        case .shortcut: if DirectProAccess.shared.hasPro { session?.send(action.terminalBytes(applicationCursor: terminalInputStateSnapshot()?.applicationCursor == true)) }
        case .text: if DirectProAccess.shared.hasPro { sendText(action.text) }
        case .paste: if let text = NSPasteboard.general.string(forType: .string) { sendText(text) }
        case .interrupt: session?.send([3])
        case .escape: sendAccessory(.escape)
        case .tab: sendAccessory(.tab)
        case .returnKey: session?.send([13])
        default: break
        }
    }
    override func insertText(_ insertString: Any, replacementRange: NSRange) { guard admitsInput else { return }; super.insertText(insertString, replacementRange: replacementRange) }
    override func paste(_ sender: Any) { guard admitsInput else { return }; super.paste(sender) }
    override func copy(_ sender: Any) {
        guard admitsInput, let text = getSelection() else { return }
        copyPasteboard.clearContents(); copyPasteboard.setString(text, forType: .string)
    }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        admitsInput && super.validateUserInterfaceItem(item)
    }
    override func performFindPanelAction(_ sender: Any?) { guard admitsInput else { return }; super.performFindPanelAction(sender) }
    override func performTextFinderAction(_ sender: Any?) { guard admitsInput else { return }; super.performTextFinderAction(sender) }
    override func mouseDown(with event: NSEvent) {
        guard admitsAction else { return }
        window?.makeFirstResponder(self)
        guard admitsInput else { return }
        super.mouseDown(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        guard admitsInput else { return }
        releasedButton = event.buttonNumber; defer { releasedButton = nil }
        super.mouseUp(with: event)
    }
    override func mouseDragged(with event: NSEvent) { guard admitsInput else { return }; super.mouseDragged(with: event) }
    // Preserve the event's button and admission context for synchronous
    // AppKit reports. The parser can also issue protocol replies off-main.
    nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {
        let sink = reportSink
        if Thread.isMainThread {
            MainActor.assumeIsolated { sink.surface?.forwardTerminalReport(data) }
        } else {
            let bytes = Array(data)
            DispatchQueue.main.async { sink.surface?.forwardTerminalReport(bytes[...]) }
        }
    }
    private func forwardTerminalReport(_ data: ArraySlice<UInt8>) {
        guard admitsInput || !MacTerminalMouseReport.contains(data) else { return }
        protocolOutputDepth += 1; defer { protocolOutputDepth -= 1 }
        if let corrected = MacTerminalMouseReport.correctingSGRRelease(data, button: releasedButton) {
            terminalDelegate?.send(source: self, data: corrected[...])
        } else { terminalDelegate?.send(source: self, data: data) }
    }
}
#endif
