#if (os(iOS) || os(macOS)) && MACCOMPANION_VNC_DEVELOPMENT
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct DirectFilesView: View {
    // The owner is the source of truth even when the library or parent changes.
    var mac: DirectMacRecordV1 { session.mac }
    var contextProvider: (@MainActor () -> DirectFilesConnectionContext?)? = nil
    let retainWhenDismissed: Bool
    private let closeOwnerWindow: (@MainActor () -> Void)?
    var accessAllowed: @MainActor () -> Bool = { DirectAppLockV1.shared.canAccess }
    var sessionAvailable: @MainActor () -> Bool = { DirectClientPlatformV1.sessionAvailable }
    @State private var session: DirectFilesSession
    private var draft: DirectFilesLoginDraft {
        get { session.loginDraft }
        nonmutating set { session.loginDraft = newValue }
    }
    @State private var key: TerminalNamedKey?
    @State private var keyName = ""
    @State private var preparingKey = false
    #if os(iOS)
    @State private var contextBlocked = false
    @State private var standaloneSSH = false
    @State private var hasSSHOverride = false
    @State private var hasMacLogin = false
    #endif
    @State private var preparation = UUID()
    #if os(macOS)
    var selectedKeyFile: @MainActor (UUID) throws -> (file: MacSSHKeyFileReference, username: String)? = { try MacSSHKeyFileStore.selected($0) }
    @State private var keyFile: MacSSHKeyFileReference?
    @State private var savePicker = DirectFilesMacPicker()
    #endif
    @State private var sheet: Sheet?
    @State private var picker = false
    @State private var newFolder = false
    @State private var folderName = ""
    @State private var confirmation: Confirmation?
    @State private var saving = false
    private var uploadURLs: [URL] { session.preparedUploads }
    @State private var uploadFolder = ""
    @State private var export: Export?
    @State private var pro = DirectProAccess.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private enum Sheet: String, Identifiable { case keys, setup, upload, pro, access, identity, connectionDetails; var id: String { rawValue } }
    private enum Confirmation {
        case disconnect, close, discard
        var title: String { switch self { case .disconnect: "Disconnect Files?"; case .close: "Close Files?"; case .discard: "Discard pending transfers?" } }
        var action: String { switch self { case .disconnect: "Disconnect"; case .close: "Close Files"; case .discard: "Discard" } }
    }
    private struct Export: Identifiable { let id = UUID(); let resultID: UUID; let url: URL }
    init(mac: DirectMacRecordV1, session: DirectFilesSession? = nil, retainWhenDismissed: Bool = false,
         closeOwnerWindow: (@MainActor () -> Void)? = nil) {
        self.retainWhenDismissed = retainWhenDismissed
        self.closeOwnerWindow = closeOwnerWindow
        _session = State(initialValue: session ?? DirectFilesSession(mac: mac))
    }
    private func finishDismissal() {
        if let closeOwnerWindow { closeOwnerWindow() }
        else { dismiss() }
    }
    private var canConnect: Bool {
        !session.isClosed && !session.macRemoved && accessAllowed() && sessionAvailable() && !draft.isSuspended &&
        !draft.username.isEmpty && !session.busy && !preparingKey &&
        (draft.method == .password ? !draft.password.isEmpty : !keyName.isEmpty)
    }
    private var preventsDismissal: Bool {
        DirectFilesPolicy.preventsDismissal(retained: retainWhenDismissed, active: session.transferActive, pending: session.hasPendingResults)
    }
    var body: some View {
        let conflict = session.conflict
        let trust = session.trust
        NavigationStack {
            VStack(spacing: 0) {
                identity
                Divider()
                if session.macRemoved {
                    Label("Connection ended", systemImage: "info.circle").font(.headline).padding(.top)
                    Text("Save or discard your downloads to close Files.").font(.subheadline).foregroundStyle(.secondary).padding()
                }
                else if session.phase == .ready {
                    #if os(iOS)
                    if contextBlocked || needsSessionReconnect { signIn } else { browser }
                    #else
                    browser
                    #endif
                }
                else { signIn }
                if !session.results.isEmpty { transferResults }
            }
            .background(background)
            .navigationTitle("Files")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") {
                    if preventsDismissal { confirmation = .close }
                    else { finishDismissal() }
                }.accessibilityIdentifier("files-done") }
                ToolbarItem(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis.circle") {
                        if !session.macRemoved {
                            Button("Connection Details", systemImage: "info.circle") {
                                if session.phase != .connecting { sheet = .connectionDetails }
                            }
                                .disabled(session.phase == .connecting)
                                .accessibilityIdentifier("files-connection-details")
                        }
                        Button("Setup Guide", systemImage: "questionmark.circle") { sheet = .setup }
                        #if os(iOS)
                        if standaloneRecovery?.reason == .rejectedLogin, !session.busy, !session.macRemoved {
                            Button("Try Again", systemImage: "arrow.clockwise") { connectCompanion() }
                                .accessibilityIdentifier("files-retry-saved-login")
                        }
                        #endif
                        if session.phase == .ready { Button("Disconnect Files", systemImage: "power") {
                            if session.transferActive { confirmation = .disconnect } else { session.disconnect() }
                        } }
                    }
                }
            }
            .sheet(item: $sheet) { destination in
                switch destination {
                case .connectionDetails:
                    DirectConnectionInfo(mac: mac, activeEndpoint: session.activeEndpoint, context: session.connectionSummary)
                        #if os(macOS)
                        .modifier(MacSheetPrivacyCover())
                        #else
                        .directAppearance()
                        #endif
                case .keys:
                    #if os(macOS)
                    MacSSHKeyManager(mac: mac, changed: { loadLogin(preferSelected: true, includePassword: false, preserveUnchangedSelection: true) }).modifier(MacSheetPrivacyCover())
                    #else
                    TerminalKeySettings(mac: mac, changed: { loadLogin(preferSelected: true, includePassword: false, preserveUnchangedSelection: true) }).directAppearance()
                    #endif
                case .setup: DirectMacSetupGuide().directAppearance()
                case .identity:
                    TerminalIdentityGuide(macName: mac.name, presentedIdentity: session.connectionRecovery?.presentedIdentity).directAppearance()
                case .upload: uploadReview
                case .pro: DirectProView().directAppearance()
                case .access:
                    #if os(iOS)
                    DirectMacAccessView(mac: mac, profileSaved: savedCompanionLogin)
                    #else
                    EmptyView()
                    #endif
                }
            }
            .sheet(item: Binding(get: {
                session.trust?.id == trust?.id ? trust : nil
            }, set: { selected in
                if selected == nil, let trust { session.answerTrust(false, requestID: trust.id) }
            })) { trust in
                TerminalServerTrustView(macName: mac.name, fingerprint: trust.fingerprint) {
                    session.answerTrust($0, requestID: trust.id)
                }.id(trust.id).directAppearance()
            }
            .confirmationDialog(conflict?.title ?? "Replace file?",
                isPresented: Binding(get: { conflict != nil && session.conflict?.id == conflict?.id }, set: { shown in
                    if !shown, let conflict { Task { @MainActor in session.answerConflict(.cancel, requestID: conflict.id) } }
                }), titleVisibility: .visible, presenting: conflict) { prompt in
                Button("Keep Both") { session.answerConflict(.keepBoth, requestID: prompt.id) }
                if prompt.replaceAllowed {
                    Button("Replace", role: .destructive) { session.answerConflict(.replace, requestID: prompt.id) }
                }
                Button("Cancel", role: .cancel) { session.answerConflict(.cancel, requestID: prompt.id) }
            }
            .alert("New Folder", isPresented: $newFolder) {
                TextField("Folder name", text: $folderName)
                Button("Create") { session.createFolder(folderName); folderName = "" }.disabled(!DirectFilesPolicy.validName(folderName))
                Button("Cancel", role: .cancel) { folderName = "" }
            }
            .confirmationDialog(confirmation?.title ?? "Files", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible, presenting: confirmation) { intent in
                Button(intent.action, role: .destructive) {
                    confirmation = nil
                    if intent == .discard { session.discardResults() }
                    else if session.confirmExit(intent == .close ? .close : .disconnect, retainWhenDismissed: retainWhenDismissed) { finishDismissal() }
                }
                Button("Cancel", role: .cancel) { confirmation = nil }
            } message: { intent in
                if intent == .disconnect { Text("Stop the current transfer. Downloads and unfinished files stay here so you can Save or reconnect and Retry.") }
                else if intent == .discard { Text("Unsaved downloads and retry entries will be removed from this device. Files already uploaded or exported are kept.") }
                else { Text("Transfers will stop. Unsaved downloads and retry entries will be removed from this device. Files already uploaded or exported are kept.") }
            }
            #if os(iOS)
            .sheet(isPresented: $picker) { DirectFilesDocumentPicker { result in picker = false; selected(result) } }
            .sheet(item: $export, onDismiss: { saving = false }) { item in DirectFilesDocumentPicker(exporting: item.url) { result in
                export = nil; saving = false
                if case .success = result { session.markSaved(item.resultID) }
            } }
            #else
            .fileImporter(isPresented: $picker, allowedContentTypes: [.item], allowsMultipleSelection: true, onCompletion: selected)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
                guard session.phase == .ready, !session.busy, !session.hasPendingResults, !saving, providers.count <= DirectFilesPolicy.maximumBatch else { return false }
                uploadFolder = session.directory?.path ?? ""
                let token = preparation
                Task { @MainActor in
                    var urls: [URL] = []
                    for provider in providers {
                        let url: URL? = await withCheckedContinuation { continuation in
                            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                                continuation.resume(returning: url)
                            }
                        }
                        guard preparation == token, accessAllowed() else { return }
                        if let url { urls.append(url) }
                    }
                    selected(.success(urls))
                }
                return true
            }
            #endif
        }
        .directAppearance()
        .task {
            #if os(iOS)
            refreshCompanionAccounts(restoreSelection: true)
            if contextProvider == nil && session.phase != .ready && !session.busy && !pro.ready { await pro.refresh() }
            if contextProvider != nil || session.phase != .ready { connectCompanion(automatically: true) }
            #else
            if contextProvider != nil { connectParent() }
            else { resumeSignIn(); if !pro.ready { await pro.refresh() } }
            #endif
        }
        #if os(iOS)
        .presentationSizing(.form)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .onChange(of: sheet) { _, value in
            #if os(iOS)
            if value == nil { refreshCompanionAccounts() }
            #endif
        }
        .onChange(of: draft.method) { _, _ in prepareSignIn() }
        .onChange(of: session.phase) { _, phase in
            if phase == .connecting, sheet == .connectionDetails { sheet = nil }
            if phase != .ready { refreshSignIn() }
        }
        .onChange(of: session.busy) { _, busy in
            if !busy { refreshSignIn() }
        }
        .onChange(of: session.shouldCloseAfterRemoval, initial: true) { _, close in
            if close { finishDismissal() }
        }
        .onChange(of: session.macRemoved) { _, removed in
            if removed { suspendSignIn(); sheet = nil; key = nil; keyName = "" }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: MacSSHKeyFileStore.changed)) { _ in
            refreshSelectedKeyFile()
        }
        #endif
        .onChange(of: accessAllowed()) { _, allowed in
            if !allowed {
                suspendSignIn()
                session.pauseConnection(message: "Files stopped when the app locked. Reconnect after unlocking.")
                sheet = nil
                key = nil; keyName = ""; newFolder = false; folderName = ""
            }
            else { resumeSignIn() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DirectClientPlatformV1.didEnterBackground)) { _ in
            suspendSignIn()
        }
        .onReceive(NotificationCenter.default.publisher(for: DirectClientPlatformV1.didBecomeActive)) { _ in
            resumeSignIn()
        }
        #if os(macOS)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in
            resumeSignInIfAllowed()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)) { _ in
            resumeSignInIfAllowed()
        }
        #endif
        .onDisappear {
            suspendSignIn()
            if !retainWhenDismissed { session.close() }
        }
        .interactiveDismissDisabled(preventsDismissal)
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 720, minHeight: 480, idealHeight: 640)
        #endif
    }
    private var background: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
    private var identity: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    identityDetails
                    if showsIdentityStatus { connectionStatus }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    identityDetails
                    Spacer()
                    if showsIdentityStatus { connectionStatus }
                }
            }
        }.padding().accessibilityElement(children: .combine)
    }
    private var identityDetails: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: mac.family.symbol).font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(mac.name).font(.headline).lineLimit(2)
                Text(session.account.isEmpty ? "SSH · Port \(mac.sshPort)" : "Account: " + session.account)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.layoutPriority(1)
        }
    }
    private var connectionStatus: some View {
        HStack(spacing: 6) {
            if session.busy { ProgressView().controlSize(.small) }
            Text(session.connectionStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var showsIdentityStatus: Bool {
        #if os(iOS)
        session.phase != .connecting && standaloneRecovery == nil && !needsSessionReconnect
        #else
        true
        #endif
    }
    #if os(iOS)
    private var standaloneRecovery: DirectFilesSession.ConnectionRecovery? {
        contextProvider == nil ? session.connectionRecovery : nil
    }
    private var requiresSavedLogin: Bool {
        standaloneRecovery?.reason == .missingLogin || standaloneRecovery?.reason == .rejectedLogin
    }
    private var needsSessionReconnect: Bool {
        guard let contextProvider else { return false }
        return contextProvider()?.isCurrent() != true
    }
    #endif
    @ViewBuilder private var signIn: some View {
        #if os(iOS)
        Form {
            Section {
                if session.phase == .connecting {
                    HStack(spacing: 12) {
                        ProgressView().accessibilityHidden(true)
                        Text(session.connectionStatus).font(.headline)
                    }.accessibilityIdentifier("files-connection-progress")
                } else if needsSessionReconnect {
                    Label("Mac session ended", systemImage: "rectangle.connected.to.line.below")
                    Text("Reconnect your Mac session, then reopen Files.").foregroundStyle(.secondary)
                } else if let recovery = standaloneRecovery, recovery.reason == .identityChanged {
                    Label("Verify your Mac", systemImage: "lock.shield")
                    Text(recovery.message).foregroundStyle(.secondary)
                } else {
                    Label(requiresSavedLogin ? "Check your Mac login" : "Files for " + mac.name,
                          systemImage: requiresSavedLogin ? "person.badge.key" : "folder")
                    if let message = standaloneRecovery?.message ?? session.message {
                        Text(standaloneRecovery?.reason == .rejectedLogin
                            ? message + " If you changed Remote Login on your Mac, choose More → Try Again."
                            : message).foregroundStyle(.secondary)
                    } else {
                        Text(contextProvider == nil ? "Uses this Mac’s Saved Login settings and Remote Login." : "Uses your current session’s account. No additional sign-in is needed.").foregroundStyle(.secondary)
                    }
                    if contextProvider == nil, hasMacLogin, hasSSHOverride {
                        Toggle("Use Terminal Sign-In", isOn: $standaloneSSH).disabled(session.busy)
                            .accessibilityIdentifier("files-ssh-override")
                            .onChange(of: standaloneSSH) { previous, _ in
                                guard requiresSavedLogin, let profile = try? DirectMacAccessStore.load(mac.id) else { return }
                                refreshSavedLoginRequirement(previous: profile, previouslyUsedSSH: previous, current: profile)
                            }
                    }
                    if !session.busy, contextProvider == nil, !requiresSavedLogin {
                        Button("Saved Login", systemImage: "person.badge.key") { sheet = .access }
                    }
                }
            }
        }.formStyle(.grouped)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                DirectConnectionFooter {
                    if session.busy {
                        Button("Cancel") { session.disconnect() }.font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                            .accessibilityIdentifier("files-cancel-connection")
                    } else if needsSessionReconnect {
                        filesConnectionButton("Back to Session", symbol: "arrow.backward", identifier: "files-back-to-session", action: finishDismissal)
                    } else if standaloneRecovery?.reason == .identityChanged {
                        filesConnectionButton("How to Verify", symbol: "lock.shield", identifier: "files-verify-identity") { sheet = .identity }
                    } else if requiresSavedLogin {
                        filesConnectionButton("Saved Login", symbol: "person.badge.key", identifier: "files-saved-login") { sheet = .access }
                    } else {
                        let retry = session.phase == .interrupted && session.message != nil
                        filesConnectionButton(retry ? "Try Again" : "Open Files", symbol: retry ? "arrow.clockwise" : "folder", identifier: "files-connect") {
                            connectCompanion()
                        }
                    }
                }
            }
        #else
        if contextProvider != nil {
            Form {
                Section {
                    Label(session.busy ? "Opening Files…" : "Files for " + mac.name, systemImage: "folder")
                    if let message = session.message { Text(message).foregroundStyle(.secondary) }
                    else { Text("Uses the account connected in this Terminal.").foregroundStyle(.secondary) }
                    if session.busy { ProgressView(); Button("Cancel") { session.disconnect() } }
                    else { Button("Open Files", systemImage: "folder") { connectParent() }.accessibilityIdentifier("files-connect") }
                }
            }.formStyle(.grouped)
        } else { Form {
            Section {
                Label("Requires Remote Login", systemImage: "terminal").font(.headline)
                Text("Enable Remote Login in System Settings → General → Sharing. Allow your account.").font(.subheadline).foregroundStyle(.secondary)
                Text("Uses your Terminal login settings. Other sessions stay connected.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Sign In to " + mac.name) {
                Picker("Sign in with", selection: Binding(get: { draft.method }, set: { draft.selectMethod($0) })) {
                    ForEach(TerminalLoginMethod.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                #if os(macOS)
                MacCredentialFields(username: $session.loginDraft.username, password: $session.loginDraft.password, showsPassword: draft.method == .password,
                                    enabled: !session.busy && !preparingKey && accessAllowed(), prefix: "files", submit: connect)
                    .frame(height: draft.method == .password ? 104 : 45)
                #else
                TextField("Mac account", text: $session.loginDraft.username).textContentType(DirectConnectionStyle.remoteCredentialContentType).directNoAutocapitalization().autocorrectionDisabled().accessibilityIdentifier("files-account")
                #endif
                if draft.method == .password {
                    #if os(iOS)
                    SecureField("Password", text: $session.loginDraft.password).textContentType(DirectConnectionStyle.remoteCredentialContentType).accessibilityIdentifier("files-password")
                    #endif
                    Toggle("Save SSH login on this device", isOn: $session.loginDraft.remember).accessibilityIdentifier("files-remember-login")
                } else {
                    Button { sheet = .keys } label: { Label(keyName.isEmpty ? "Choose SSH Key" : keyName, systemImage: "key") }
                        .accessibilityIdentifier("files-choose-key")
                    #if os(macOS)
                    if keyFile != nil { SecureField("Key passphrase, if needed", text: $session.loginDraft.passphrase).accessibilityIdentifier("files-key-passphrase") }
                    #endif
                }
            }.disabled(session.busy || preparingKey)
            Section {
                if session.busy || preparingKey { Button("Cancel Connection") {
                    preparation = UUID(); preparingKey = false; session.disconnect()
                }.accessibilityIdentifier("files-cancel-connection") }
                else { Button("Connect Files", systemImage: "folder") { connect() }.buttonStyle(.borderedProminent).disabled(!canConnect).accessibilityIdentifier("files-connect") }
            }
            if let message = session.message { Section { Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) } }
        }.formStyle(.grouped) }
        #endif
    }
    private var browser: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Home", systemImage: "house") { session.browse(session.home) }
                Button("Up", systemImage: "arrow.up") { if let path = session.directory?.path { session.browse(DirectFilesPolicy.parent(path)) } }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { if let path = session.directory?.path { session.browse(path) } }
            }.buttonStyle(.borderless).padding(.horizontal).padding(.vertical, 10).disabled(session.busy)
            Text(session.directory?.path ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                .lineLimit(2).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).textSelection(.enabled)
            if !uploadURLs.isEmpty { Text("Choose a folder, then tap Upload Here to review \(uploadURLs.count) selected files.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
            if let message = session.message { Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary).padding() }
            List {
                if session.directory?.entries.isEmpty == true { ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Upload a file here or create a folder.")) }
                ForEach(session.directory?.entries ?? []) { entry in
                    HStack {
                        Button {
                            if entry.kind == .folder, let path = session.directory?.path, let child = try? DirectFilesPolicy.child(entry.name, of: path) { session.browse(child) }
                            else if entry.kind == .file { session.download(entry) }
                        } label: {
                            Label { VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).foregroundStyle(.primary).lineLimit(2)
                                if entry.kind == .file, let size = entry.size { Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                                if entry.kind == .other { Text("Link or special file").font(.caption).foregroundStyle(.secondary) }
                            } } icon: { Image(systemName: entry.symbol).foregroundStyle(.tint) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).disabled(entry.kind == .other || session.busy || (entry.kind == .file && (session.hasPendingResults || saving)))
                        if entry.kind == .folder { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                        else if entry.kind == .file { Button("Download", systemImage: "arrow.down.to.line") { session.download(entry) }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(session.busy || session.hasPendingResults || saving) }
                    }
                }
            }.accessibilityIdentifier("files-list")
            HStack {
                Button("New Folder", systemImage: "folder.badge.plus") { folderName = ""; newFolder = true }
                Spacer()
                Button("Upload Here", systemImage: "arrow.up.doc") { uploadFolder = session.directory?.path ?? ""; if uploadURLs.isEmpty { picker = true } else { sheet = .upload } }
                    .buttonStyle(.borderedProminent).disabled(session.hasPendingResults || saving).accessibilityIdentifier("files-upload")
            }.padding().disabled(session.busy)
        }
    }
    private var transferResults: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text(session.macRemoved ? "Downloads" : "Transfers").font(.headline)
                Spacer()
                if session.transferActive { Button("Cancel") { session.disconnect(message: "Transfer stopped. Reconnect and Retry when ready.") } }
            }
            Text("Account: " + session.resultsAccount).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(session.results.filter { !session.macRemoved || $0.localDownload != nil }) { result in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.destinationName ?? result.name).font(.subheadline).lineLimit(1)
                                Text(result.message).font(.caption).foregroundStyle(.secondary)
                                if result.outcome == .transferring {
                                    if let total = result.total, total > 0 { ProgressView(value: min(1, Double(result.bytes) / Double(total))) }
                                    else { ProgressView() }
                                }
                            }
                            Spacer()
                            if let url = result.localDownload { Button(result.saved ? "Save Again…" : "Save…") { saveDownload(result.id, url: url) }.disabled(saving || !accessAllowed()) }
                            if !session.macRemoved, result.outcome == .interrupted { Button("Retry") { session.retry(result.id) }.disabled(session.busy || session.phase != .ready || session.account != session.resultsAccount) }
                        }
                    }
                }
            }.frame(maxHeight: 160)
            if session.hasPendingResults && !session.busy {
                if !session.macRemoved { Text("Save downloads or retry unfinished files before starting another transfer.").font(.caption).foregroundStyle(.secondary) }
                Button(session.macRemoved ? "Discard Downloads…" : "Discard Pending Transfers…", role: .destructive) { confirmation = .discard }.disabled(saving).accessibilityIdentifier("files-discard")
            }
            if session.phase == .ready && session.account != session.resultsAccount { Text("Reconnect as \(session.resultsAccount) to retry these transfers.").font(.caption).foregroundStyle(.secondary) }
            #if os(iOS)
            if session.transferActive { Text("Keep the app open until the transfer finishes.").font(.caption).foregroundStyle(.secondary) }
            #endif
        }.padding(.horizontal).padding(.bottom, 12)
    }
    private var uploadReview: some View {
        NavigationStack {
            Form {
                Section("Upload to") {
                    Label(mac.name + " · " + session.account, systemImage: "desktopcomputer")
                    Text(uploadFolder).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Change Folder") { sheet = nil }
                }
                Section("Files") { ForEach(uploadURLs, id: \.self) { url in Label(url.lastPathComponent, systemImage: "doc") } }
            }
            .navigationTitle("Upload Files")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { session.discardPreparedUploads(); sheet = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Upload") { session.upload(uploadURLs, to: uploadFolder); sheet = nil }.disabled(session.phase != .ready || session.busy || session.hasPendingResults) }
            }
        }.directAppearance()
    }
    private func selected(_ result: Result<[URL], Error>) {
        guard accessAllowed(), !saving else { return }
        switch result {
        case .success(let urls):
            let token = preparation
            Task { @MainActor in
                do {
                    let staged = try await session.prepare(urls)
                    guard preparation == token, accessAllowed() else { session.discardPreparedUploads(staged); return }
                    sheet = .upload
                }
                catch { if preparation == token, accessAllowed(), !(error is CancellationError) { session.message = DirectFilesSession.operationMessage(error) } }
            }
        case .failure(let error): if !(error is CancellationError) { session.message = "These files could not be selected. Try again." }
        }
    }
    private func saveDownload(_ id: UUID, url: URL) {
        guard accessAllowed(), !saving else { return }
        saving = true
        #if os(iOS)
        export = .init(resultID: id, url: url)
        #else
        let token = preparation
        savePicker.save(url) { result in
            guard preparation == token, accessAllowed() else { return }
            saving = false
            if case .success = result { session.markSaved(id) }
            else if case .failure(let error) = result, !(error is CancellationError) { session.message = "The downloaded file could not be saved. Choose another destination." }
        }
        #endif
    }
    #if os(macOS)
    @discardableResult private func refreshSelectedKeyFile() -> Bool {
        guard contextProvider == nil, !session.isClosed, !session.macRemoved, !draft.isSuspended, sessionAvailable(), accessAllowed(), session.phase != .ready, !session.busy else { return false }
        do {
            guard try selectedKeyFile(mac.id)?.file != keyFile else { return false }
            preparation = UUID(); preparingKey = false
            loadLogin(preferSelected: true, includePassword: false, preserveUnchangedSelection: true)
            return true
        } catch { session.message = "Saved SSH settings could not be read. Existing data is kept."; return false }
    }
    #endif
    private func suspendSignIn() {
        draft.suspend()
        preparation = UUID(); preparingKey = false; saving = false; confirmation = nil
        picker = false; export = nil
        #if os(macOS)
        savePicker.cancel()
        #endif
    }
    private func resumeSignIn() {
        guard !session.isClosed, !session.macRemoved else { return }
        draft.resume()
        refreshSignIn()
    }
    private func refreshSignIn() {
        prepareSignIn()
        #if os(macOS)
        refreshSelectedKeyFile()
        #endif
        // Only reconcile an already initialized key selection here. User input
        // before initialization must not be replaced by delayed defaults.
        if draft.hasKeySnapshot {
            loadLogin(preferSelected: true, includePassword: false, preserveUnchangedSelection: true)
        }
    }
    private func resumeSignInIfAllowed() {
        guard accessAllowed(), sessionAvailable() else { return }
        resumeSignIn()
    }
    private func connectParent() {
        guard accessAllowed(), sessionAvailable(), !session.busy, !session.isClosed, !session.macRemoved else { return }
        guard let context = contextProvider?(), context.isCurrent() else {
            session.message = "Reconnect Terminal, then open Files from that window again."
            return
        }
        session.connectBorrowed(context)
    }
    #if os(iOS)
    private func filesConnectionButton(_ title: String, symbol: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline).frame(maxWidth: .infinity, minHeight: 32)
        }.buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier(identifier)
    }
    private func usableSavedKey() throws -> TerminalSSHKey? {
        guard let selected = try TerminalKeyLibraryStore.selected(mac.id), try TerminalKeyLibraryStore.canUse(selected) else { return nil }
        return selected.key
    }
    private func refreshSavedLoginRequirement(previous: DirectMacAccessProfile, previouslyUsedSSH: Bool, current: DirectMacAccessProfile) {
        guard requiresSavedLogin else { return }
        let oldLogin = DirectFilesSession.SavedLogin(profile: previous, useSSH: previouslyUsedSSH || previous.login == nil)
        var newLogin = DirectFilesSession.SavedLogin(profile: current, useSSH: standaloneSSH || current.login == nil)
        if case .key = newLogin, (try? usableSavedKey()) == nil {
            newLogin = .missing("Choose an available SSH key in Saved Login.")
        }
        session.updateSavedLoginRecovery(previous: oldLogin, current: newLogin)
    }
    private func savedCompanionLogin(previous: DirectMacAccessProfile, current: DirectMacAccessProfile) {
        let previouslyUsedSSH = standaloneSSH
        refreshCompanionAccounts()
        refreshSavedLoginRequirement(previous: previous, previouslyUsedSSH: previouslyUsedSSH, current: current)
    }
    private func refreshCompanionAccounts(restoreSelection: Bool = false) {
        guard contextProvider == nil, accessAllowed(), sessionAvailable(), let profile = try? DirectMacAccessStore.load(mac.id) else { return }
        hasMacLogin = profile.login != nil; hasSSHOverride = profile.sshMethod != .inherit
        if !hasMacLogin { standaloneSSH = true }
        else if !hasSSHOverride { standaloneSSH = false }
        else if restoreSelection, let signIn = session.standaloneSignIn {
            standaloneSSH = signIn.usesTerminalSignIn
        }
    }
    private func connectCompanion(automatically: Bool = false) {
        let context = contextProvider?()
        if let context, !session.account.isEmpty {
            contextBlocked = session.account != context.account
            if contextBlocked && session.busy { session.message = "A transfer is still running for " + session.account + ". Finish or cancel it before opening another account." }
        }
        guard accessAllowed(), sessionAvailable(), !session.busy, !session.isClosed, !session.macRemoved else { return }
        if contextProvider == nil { session.beginStandaloneAttempt() }
        guard contextProvider == nil || context?.isCurrent() == true else {
            session.message = "Reconnect your Mac session, then reopen Files."
            return
        }
        let library = DirectMacLibraryV1(url: session.libraryURL)
        guard library.readable, library.macs.contains(where: { $0.id == mac.id }) else {
            session.clearConnectionRecovery()
            session.message = "This Mac is unavailable in My Macs."
            return
        }
        guard pro.ready, pro.canUseMac(mac.id, among: library.macs.map(\.id)) else { sheet = .pro; return }
        if let context {
            session.connectBorrowed(context)
            contextBlocked = session.account != context.account
            return
        }
        do {
            let profile = try DirectMacAccessStore.load(mac.id)
            let useSSH = profile.sshMethod != .inherit && (standaloneSSH || profile.login == nil)
            let login = DirectFilesSession.SavedLogin(profile: profile, useSSH: useSSH)
            if automatically, let previous = session.standaloneSignIn, login.signIn(useSSH: useSSH) != previous {
                if session.connectionRecovery?.reason != .identityChanged {
                    session.clearConnectionRecovery()
                    session.message = "Your previous Files sign-in changed or is unavailable. Review Saved Login before opening Files again."
                }
                return
            }
            switch login {
            case .key(_, let account):
                guard let key = try usableSavedKey() else {
                    session.reportConnectionRecovery(.missingLogin, message: "Choose an available SSH key in Saved Login.")
                    return
                }
                session.connect(username: account, password: "", key: key, remember: false)
            case .password(let login):
                session.connect(username: login.username, password: login.password, key: nil, remember: true, useMacLogin: !useSSH)
            case .missing(let message):
                session.reportConnectionRecovery(.missingLogin, message: message)
            }
        } catch {
            session.clearConnectionRecovery()
            session.message = "Saved access settings could not be read. Existing settings are kept."
        }
    }
    #endif
    private func prepareSignIn() {
        #if os(iOS)
        return
        #endif
        guard contextProvider == nil, !session.isClosed, !session.macRemoved else { return }
        let active = sessionAvailable(), allowed = accessAllowed()
        let signIn = session.phase != .ready && !session.busy
        if draft.needsInitialLoad(active: active, allowed: allowed, signIn: signIn) {
            loadLogin(preferSelected: true)
        }
        do {
            try draft.restorePassword(active: active, allowed: allowed, signIn: signIn) { try TerminalSecretStore.login(mac.id) }
        } catch { session.message = "Saved SSH settings could not be read. Existing data is kept." }
    }
    private func loadLogin(preferSelected: Bool = false, includePassword: Bool = true, preserveUnchangedSelection: Bool = false) {
        guard contextProvider == nil, !session.isClosed, !session.macRemoved, !draft.isSuspended, sessionAvailable(),
              accessAllowed(), session.phase != .ready, !session.busy else { return }
        do {
            // Read the complete selection before applying initialization. A
            // failed read must not partially reset an existing login draft.
            let saved = includePassword ? try TerminalSecretStore.login(mac.id) : nil
            #if os(macOS)
            let fileSelection = try selectedKeyFile(mac.id)
            let namedSelection = fileSelection == nil ? try TerminalKeyLibraryStore.selected(mac.id) : nil
            #else
            let namedSelection = try TerminalKeyLibraryStore.selected(mac.id)
            #endif
            if includePassword { draft.initialize(saved: saved) }
            #if os(macOS)
            let fileChanged = draft.updateKeyFile(fileSelection?.file)
            keyFile = fileSelection?.file
            if let fileSelection {
                key = nil; keyName = fileSelection.file.name
                if !preserveUnchangedSelection || fileChanged {
                    draft.loadKeyAccount(fileSelection.username, preferSelected: preferSelected)
                }
                return
            }
            let previousFileRemoved = fileChanged
            #else
            let previousFileRemoved = false
            #endif
            let identity = namedSelection.map { DirectFilesLoginDraft.NamedKeyIdentity(id: $0.id, fingerprint: $0.key.fingerprint) }
            let namedChanged = draft.updateNamedKey(identity)
            let keyChanged = previousFileRemoved || namedChanged
            key = namedSelection; keyName = namedSelection?.name ?? ""
            // Names and free-key eligibility can change without selecting a
            // different key. Refresh labels without replacing the account draft.
            if !preserveUnchangedSelection || keyChanged {
                draft.loadKeyAccount(namedSelection?.key.username, preferSelected: preferSelected)
            }
        } catch { session.message = "Saved SSH settings could not be read. Existing data is kept." }
    }
    private func connect() {
        guard canConnect, accessAllowed() else { return }
        #if os(macOS)
        if refreshSelectedKeyFile() { session.message = "SSH key selection changed. Review the login and connect again."; return }
        #endif
        let token = UUID()
        preparation = token; preparingKey = true
        Task { @MainActor in
            defer { if preparation == token { preparingKey = false } }
            if !pro.ready { await pro.refresh() }
            guard preparation == token, accessAllowed() else { return }
            let library = DirectMacLibraryV1(url: session.libraryURL)
            guard library.readable else { session.message = "Saved Macs could not be read. Retry when device storage is available."; return }
            guard library.macs.contains(where: { $0.id == mac.id }), !session.macRemoved, !session.isClosed else {
                session.message = "This Mac was removed from My Macs."; return
            }
            guard pro.canUseMac(mac.id, among: library.macs.map(\.id)) else { sheet = .pro; return }
            if draft.method == .sshKey {
                #if os(macOS)
                if let file = keyFile {
                    do {
                        guard try MacSSHKeyFileStore.canUse(file) else { sheet = .pro; return }
                        let account = draft.username, secret = draft.passphrase
                        draft.passphrase = ""
                        let parsed = try await Task.detached { try file.read(passphrase: secret) }.value
                        guard preparation == token, accessAllowed() else { return }
                        guard try selectedKeyFile(mac.id)?.file == file else {
                            refreshSelectedKeyFile()
                            session.message = "SSH key selection changed. Review the login and connect again."
                            return
                        }
                        guard try MacSSHKeyFileStore.canUse(file) else { sheet = .pro; return }
                        session.connect(username: account, password: "", key: parsed, remember: false, keyFileID: file.id)
                    } catch { if preparation == token, accessAllowed() { session.message = error.localizedDescription } }
                    return
                }
                #endif
                do {
                    guard let key, try TerminalKeyLibraryStore.canUse(key) else { sheet = .pro; return }
                    session.connect(username: draft.username, password: "", key: key.key, remember: false)
                } catch { session.message = "The selected key is unavailable. Choose an SSH key and retry." }
            } else { session.connect(username: draft.username, password: draft.password, key: nil, remember: draft.remember) }
        }
    }
}
#endif

#if (os(iOS) || os(macOS)) && MACCOMPANION_VNC_DEVELOPMENT
extension DirectFilesView {
    func usingConnection(_ provider: @escaping @MainActor () -> DirectFilesConnectionContext?) -> Self {
        var result = self; result.contextProvider = provider; return result
    }
}
#endif
