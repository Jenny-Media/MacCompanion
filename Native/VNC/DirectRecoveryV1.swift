import Foundation

/// Presentation only. Local details never include raw errors, secrets or input.
struct DirectRecoveryNotice: Equatable, Sendable {
    enum Reason: String, Sendable {
        case terminalConnection, keyRejected, loginRejected, unsupportedConnection
        case addressNotFound, macUnreachable, desktopUnavailable, desktopDisconnected, terminalEnded, inputPaused
        case serverChanged, connectionCancelled, savedDataUnavailable, saveFailed, removeFailed
        case setupIncomplete, setupUncertain, setupLoginUnverified, setupPreferenceUnverified, setupVerified
        case importUnsupported, importInvalid, importTooLarge, importUnlock, importWorkLimit
        case exportCancelled, exportFailed, controlsUnavailable, cloudUnavailable, cloudRemoval
        case storeUnavailable, purchasePending, purchaseUnconfirmed, restoreFailed, noPurchase, trialEnded
    }
    enum Severity: Sendable { case information, warning, critical, success }
    struct Detail: Equatable, Sendable { let name: String; let value: String }
    let reason: Reason
    let title: String
    let message: String
    var severity: Severity = .warning
    var details: [Detail] = []
    static func macSaveFailed(loginRequested: Bool) -> Self {
        .init(reason: .saveFailed, title: "Mac wasn’t saved",
            message: "Your connection is open, but this Mac couldn’t be added to My Macs."
                + (loginRequested ? " Your login wasn’t saved." : "")
                + " You can keep using this session.")
    }
    static func make(_ reason: Reason, message: String? = nil, details: [Detail] = []) -> Self {
        let copy: (String, String, Severity)
        switch reason {
        case .terminalConnection: copy = ("Couldn’t connect to Terminal", "The connection ended before a Terminal session could open.", .warning)
        case .keyRejected: copy = ("SSH key wasn’t accepted", "The Mac didn’t accept this key for the account. Its public key may need to be added, or the account’s Remote Login access may need checking.", .warning)
        case .loginRejected: copy = ("Mac login wasn’t accepted", "Check the account and password, and that this account is allowed to use the sharing service.", .warning)
        case .unsupportedConnection: copy = ("This connection isn’t supported", "The server didn’t accept the authentication method used by this app. Check the Mac setup guide.", .warning)
        case .addressNotFound: copy = ("Address couldn’t be found", "Check the saved hostname or use a reachable local or private VPN address.", .warning)
        case .macUnreachable: copy = ("Couldn’t reach this Mac", "The sharing service didn’t respond. Check the Mac’s network route, sharing settings and service port.", .warning)
        case .desktopUnavailable: copy = ("Couldn’t open the desktop", "Screen Sharing ended before the desktop was ready. Your login and view settings are kept.", .warning)
        case .desktopDisconnected: copy = ("Screen Sharing disconnected", "Your display and zoom will be restored if the Mac’s display layout still matches.", .warning)
        case .terminalEnded: copy = ("Terminal session ended", "Open a new shell to continue. The previous shell won’t be restored and input won’t be replayed.", .information)
        case .inputPaused: copy = ("Input paused", "The connection couldn’t accept more input. Reconnect before continuing; input won’t be replayed.", .warning)
        case .serverChanged: copy = ("This Mac’s identity changed", "Login was stopped because the SSH server key differs from the one you trusted. Independently verify the Mac before changing saved server trust.", .critical)
        case .connectionCancelled: copy = ("Connection cancelled", "The server key wasn’t trusted. No login was sent.", .information)
        case .savedDataUnavailable: copy = ("Saved data unavailable", "The saved data couldn’t be read. Existing data has been kept. Retry when device storage is available; unreadable data won’t be replaced.", .warning)
        case .saveFailed: copy = ("Couldn’t save this change", "Your draft is kept. Check device storage, then retry.", .warning)
        case .removeFailed: copy = ("Removal didn’t finish", "Some saved entries may already have been removed. Review what remains, then retry.", .warning)
        case .setupIncomplete: copy = ("Key setup didn’t finish", "No installation command was sent. Correct the login or connection before trying again.", .warning)
        case .setupUncertain: copy = ("Key setup wasn’t verified", "The public key may already have been added. Your preferred login hasn’t changed. Test key login before repeating setup.", .warning)
        case .setupLoginUnverified: copy = ("Key was added; login wasn’t verified", "The Mac confirmed the public key was present, but key login hasn’t been verified. Your preferred login hasn’t changed.", .warning)
        case .setupPreferenceUnverified: copy = ("Key login worked; preference wasn’t saved", "The key signed in, but the app couldn’t save it as preferred. Test key login again when device storage is available.", .warning)
        case .setupVerified:
            #if os(macOS)
            copy = ("Public key installed", "A fresh key-only login worked and the preferred Terminal key was saved. Your private key stays on this Mac.", .success)
            #else
            copy = ("Public key installed", "A fresh key-only login worked and the preferred Terminal key was saved. Your private key stays on this iPhone.", .success)
            #endif
        case .importUnsupported: copy = ("This key format isn’t supported", "Use an Ed25519 private key in OpenSSH format. RSA, ECDSA and hardware-backed keys aren’t currently supported.", .warning)
        case .importInvalid: copy = ("Key couldn’t be imported", "The file isn’t a valid supported OpenSSH private key. Choose another file; no key was added.", .warning)
        case .importTooLarge: copy = ("Key file is too large", "Choose an Ed25519 OpenSSH private key no larger than 32 KiB.", .warning)
        case .importUnlock: copy = ("Key couldn’t be unlocked", "The passphrase may be incorrect, or the encrypted file may be damaged. Re-enter the passphrase or choose another file.", .warning)
        case .importWorkLimit: copy = ("Key encryption settings aren’t supported", "Re-export this key with supported OpenSSH encryption settings, then import again.", .warning)
        case .exportCancelled:
            #if os(macOS)
            copy = ("Export cancelled", "No backup was exported. The original key is still available on this Mac.", .information)
            #else
            copy = ("Export cancelled", "No backup was exported. The original key is still available on this iPhone.", .information)
            #endif
        case .exportFailed: copy = ("Backup wasn’t exported", "The backup couldn’t be prepared or saved. Your original key is kept; try exporting again.", .warning)
        case .controlsUnavailable: copy = ("Saved controls unavailable", "The app couldn’t read your custom controls. Existing data is kept; standard controls remain available where safe.", .warning)
        case .cloudUnavailable: copy = ("iCloud Sync unavailable", "The app couldn’t access sync data. Local Macs and logins are kept. Check iCloud Keychain in Settings, then retry.", .warning)
        case .cloudRemoval: copy = ("Cloud removal didn’t finish", "Sync is off and local data is kept. Some cloud copies may remain; retry removal when Keychain is available.", .warning)
        case .storeUnavailable: copy = ("App Store unavailable", "Purchases couldn’t be loaded. Try again; free features remain available.", .warning)
        case .purchasePending: copy = ("Purchase awaiting approval", "Apple hasn’t completed this purchase yet. Pro will unlock when a verified purchase is available. You don’t need to buy again.", .information)
        case .purchaseUnconfirmed: copy = ("Purchase couldn’t be confirmed", "Check your Apple purchase history before buying again, or restore purchases. Saved data and previously verified access are kept.", .warning)
        case .restoreFailed: copy = ("Couldn’t restore Pro", "Your current access and saved data are kept. Check your Apple Account and internet access, then restore again.", .warning)
        case .noPurchase: copy = ("No Pro purchase found", "No verified Pro purchase was found for this Apple Account. Check the account used for the purchase.", .information)
        case .trialEnded: copy = ("Your Pro trial has ended", "Basic features remain free. Your saved Macs, keys and settings are kept.", .information)
        }
        return .init(reason: reason, title: copy.0, message: message ?? copy.1, severity: copy.2, details: details)
    }
}

enum TerminalSetupPhase: String, Sendable {
    case notSent, sent, acknowledged, verified
    var failure: DirectRecoveryNotice.Reason {
        switch self {
        case .notSent: .setupIncomplete
        case .sent: .setupUncertain
        case .acknowledged: .setupLoginUnverified
        case .verified: .setupPreferenceUnverified
        }
    }
    var mayBeInstalled: Bool { self != .notSent }
}

#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import SwiftUI
#if os(iOS) || os(visionOS)
import UIKit
#else
import AppKit
#endif
import LocalAuthentication
import StoreKit

struct DirectRecoveryAction {
    let title: String
    var symbol: String? = nil
    var pro = false
    let perform: @MainActor () -> Void
}

struct DirectGuidanceRow: View {
    let title: String
    let detail: String
    let symbol: String
    @ScaledMetric(relativeTo: .title3) private var symbolWidth = 26
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(width: symbolWidth).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 3)
    }
}

struct DirectMacSetupGuide: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("1. Enable access on your Mac") {
                    #if os(iOS) || os(visionOS)
                    DirectGuidanceRow(title: "Remote Login · All modes", detail: "Turn on Remote Login and allow your Mac account.", symbol: "terminal")
                    DirectGuidanceRow(title: "Screen Sharing & Trackpad", detail: "Also turn on Screen Sharing and allow your Mac account.", symbol: "macwindow")
                    #else
                    DirectGuidanceRow(title: "Screen Sharing", detail: "Turn on Screen Sharing and allow your Mac account.", symbol: "macwindow")
                    DirectGuidanceRow(title: "Terminal", detail: "Turn on Remote Login and allow your Mac account.", symbol: "terminal")
                    #endif
                    Label("System Settings → General → Sharing", systemImage: "gearshape").font(.footnote).foregroundStyle(.secondary)
                }
                Section("2. Add its address") {
                    DirectGuidanceRow(title: "Mac address", detail: "Use the hostname or IP address shown in Sharing settings.", symbol: "network")
                    DirectGuidanceRow(title: "Using a private VPN?", detail: "Connect both devices to the same private VPN.", symbol: "lock.shield")
                }
                Section("3. Sign in") {
                    DirectGuidanceRow(title: "Your Mac account", detail: "Enter your Mac username and password.", symbol: "person.badge.key")
                }
                Section {} footer: { Text("Uses built-in Mac services. No helper installation needed.") }
            }.directGroupedForm().navigationTitle("Set Up Your Mac").directInlineNavigationTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

extension View {
    @ViewBuilder func directGroupedForm() -> some View {
        #if os(macOS)
        formStyle(.grouped)
        #else
        self
        #endif
    }
}

/// Metadata sync and local credentials have separate, explicit explanations.
struct DirectSyncSecurityForm: View {
    @State private var cloud: DirectCloudSyncV1
    @State private var lock = DirectAppLockV1.shared
    #if !os(iOS)
    @State private var enableCloud = false
    #endif
    @State private var sheet: DirectCloudSheet?
    #if os(iOS)
    @State private var recovered: DirectControlsRecoveryLibrary
    init(cloud: DirectCloudSyncV1 = .shared, recovered: DirectControlsRecoveryLibrary = .init()) {
        _cloud = State(initialValue: cloud); _recovered = State(initialValue: recovered)
    }
    #else
    init(cloud: DirectCloudSyncV1 = .shared) { _cloud = State(initialValue: cloud) }
    #endif
    var body: some View {
        Form {
            DirectCloudSettingsSection(cloud: cloud, enable: {
                #if os(iOS)
                sheet = .enableSync
                #else
                enableCloud = true
                #endif
            }, present: { sheet = $0 })
            #if os(iOS)
            if !recovered.entries.isEmpty || recovered.error != nil {
                Section { DirectControlsRecoveryNotice(library: recovered) }
            }
            #endif
            DirectAppUnlockSection()
        }.directGroupedForm()
        .sheet(item: $sheet) { item in
            #if os(iOS)
            if item == .enableSync {
                DirectCloudEnableSheet(cloud: cloud).directAppearance()
            } else {
                DirectCloudInformationSheet(kind: item, cloud: cloud).directAppearance()
            }
            #else
            DirectCloudInformationSheet(kind: item, cloud: cloud).directAppearance()
                #if os(macOS)
                .modifier(MacSheetPrivacyCover())
                #endif
            #endif
        }
        #if !os(iOS)
        .alert("Enable iCloud Sync?", isPresented: $enableCloud) {
            Button("Enable Sync") { if lock.canAccess { cloud.setEnabled(true) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(DirectCloudSyncV1.disclosure) }
        #endif
        .onChange(of: lock.canAccess) { _, allowed in
            if !allowed {
                #if !os(iOS)
                enableCloud = false
                #endif
                sheet = nil
            }
        }
    }
}

private struct DirectCloudSettingsSection: View {
    let cloud: DirectCloudSyncV1
    let enable: () -> Void
    let present: (DirectCloudSheet) -> Void
    @State private var lock = DirectAppLockV1.shared
    private var syncedItems: [String] {
        #if os(iOS)
        ["Saved Macs and connection details", "Per-Mac tap and primary swipe actions", "Screen Sharing preferences",
         "Keyboard layouts and built-in keys", "Saved shortcuts, text and button positions"]
        #else
        ["Saved Macs, names and models", "Addresses and service ports", "My Macs tap and swipe shortcuts",
         "Display selection and fullscreen", "Pointer speed, input mode and cursor following"]
        #endif
    }
    private var localItems: [String] {
        ["Passwords and SSH keys", "Trusted Mac identities", "Appearance and app-lock settings"]
    }
    var body: some View {
        #if os(iOS)
        DirectIOSCloudSettingsSection(cloud: cloud, enable: enable, present: present)
        #else
        Section {
            Toggle("iCloud Sync", isOn: Binding(get: { cloud.enabled }, set: {
                if $0 { enable() } else if lock.canAccess { cloud.setEnabled(false) }
            })).disabled(cloud.busy).accessibilityIdentifier("icloud-library-toggle")
            if let notice = cloud.recovery {
                DirectRecoveryCard(notice: notice, primary: .init(title: notice.reason == .cloudRemoval ? "Retry Removal" : "Retry") {
                    guard lock.canAccess else { return }
                    if notice.reason == .cloudRemoval { present(.deleteData) } else { cloud.retry() }
                })
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    #if os(iOS)
                    Text("Sync Macs, controls and saved text.")
                    if cloud.enabled {
                        if let keyboardStatus = cloud.keyboardSyncStatus { Label(keyboardStatus, systemImage: "keyboard") }
                        if let contentStatus = cloud.savedControlsSyncStatus { Label(contentStatus, systemImage: "text.quote") }
                    }
                    #else
                    Text("Sync saved Macs across your devices.")
                    #endif
                    Text(cloud.status)
                }.font(.footnote).foregroundStyle(.secondary)
            }
            DisclosureGroup("What Syncs") {
                VStack(alignment: .leading, spacing: 12) {
                    DirectInformationGroup(title: "Across devices", symbol: "icloud", items: syncedItems)
                    Divider()
                    #if os(iOS)
                    DirectInformationGroup(title: "On this device", symbol: "icloud.slash", items: localItems)
                    #else
                    DirectInformationGroup(title: "On this device", symbol: "lock.shield", items: [
                        "Passwords and SSH keys", "Trusted Mac identities", "Saved shortcuts, text and their keyboard buttons", "Appearance and app-lock settings"])
                    #endif
                }
            }
            DisclosureGroup("Manage Sync") {
                if cloud.enabled {
                    Button("Refresh iCloud", systemImage: "arrow.triangle.2.circlepath") { if lock.canAccess { cloud.retry() } }.disabled(cloud.busy)
                }
                if cloud.busy { ProgressView("Updating iCloud data…") }
                Button("Delete Mac Data from iCloud…", systemImage: "icloud.slash", role: .destructive) { present(.deleteData) }
                    .disabled(cloud.busy).accessibilityIdentifier("icloud-delete-data")
                Text("Turning sync off doesn’t delete iCloud data.").font(.footnote).foregroundStyle(.secondary)
            }
            Button { present(.credentials) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("Passwords and private keys stay on this device", systemImage: "lock.shield")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Image(systemName: "info.circle").foregroundStyle(.tint)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("icloud-credentials-info")
                .accessibilityHint("Explains which information stays local and why")
        } header: { Text("iCloud") }
        #endif
    }
}

#if os(iOS)
private struct DirectIOSCloudSettingsSection: View {
    let cloud: DirectCloudSyncV1
    let enable: () -> Void
    let present: (DirectCloudSheet) -> Void
    @State private var lock = DirectAppLockV1.shared
    var body: some View {
        Section {
            Toggle("iCloud Sync", isOn: Binding(get: { cloud.enabled }, set: {
                if $0 { enable() } else if lock.canAccess { cloud.setEnabled(false) }
            })).disabled(cloud.busy).accessibilityIdentifier("icloud-library-toggle")
            Text(cloud.summary).font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("icloud-summary")
            NavigationLink { DirectCloudScopeForm(present: present) } label: { Text("What Syncs") }
                .accessibilityIdentifier("icloud-what-syncs")
            NavigationLink { DirectCloudManagementForm(cloud: cloud, present: present) } label: {
                HStack {
                    Text("Manage Sync")
                    if cloud.syncNeedsAttention { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                }
            }.accessibilityIdentifier("icloud-manage-sync")
            if cloud.syncNeedsAttention {
                Button(cloud.recovery?.reason == .cloudRemoval ? "Retry Removal" : "Retry Sync", systemImage: "arrow.clockwise") {
                    if cloud.recovery?.reason == .cloudRemoval { present(.deleteData) } else { cloud.retry() }
                }.disabled(cloud.busy || !lock.canAccess)
            }
        } header: { Text("iCloud") } footer: { Text("Sync Macs, controls and saved text.") }
    }
}

private struct DirectCloudScopeForm: View {
    let present: (DirectCloudSheet) -> Void
    var body: some View {
        Form {
            Section {
                DirectInformationGroup(title: "Across devices", symbol: "icloud", items: [
                    "Saved Macs and connection details", "Per-Mac tap and primary swipe actions", "Screen Sharing preferences",
                    "Keyboard layouts and built-in keys", "Saved shortcuts, text and button positions"])
            }
            Section {
                DirectInformationGroup(title: "On this device", symbol: "icloud.slash", items: [
                    "My Macs defaults, override choices, second shortcuts and specific display modes",
                    "Passwords and SSH keys", "Trusted Mac identities", "Appearance and app-lock settings"])
                Button("About Local Logins", systemImage: "info.circle") { present(.credentials) }
                    .accessibilityIdentifier("icloud-credentials-info")
            }
            Section {
                Text("Uses iCloud Keychain with the same Apple Account on each device.")
                Text("Enable iCloud Keychain on each device. Changes may take a moment to appear.")
            } header: { Text("How it works") }
        }.navigationTitle("What Syncs").directInlineNavigationTitle()
    }
}

private struct DirectCloudManagementForm: View {
    @State private var recovered = DirectControlsRecoveryLibrary()
    let cloud: DirectCloudSyncV1
    let present: (DirectCloudSheet) -> Void
    @State private var lock = DirectAppLockV1.shared
    var body: some View {
        Form {
            Section("Status") {
                Text(cloud.summary)
                if let notice = cloud.recovery {
                    DirectRecoveryCard(notice: notice, primary: nil)
                }
                if cloud.enabled {
                    if let value = cloud.keyboardSyncStatus { Label(value, systemImage: "keyboard") }
                    if let value = cloud.savedControlsSyncStatus { Label(value, systemImage: "text.quote") }
                    Button("Refresh iCloud", systemImage: "arrow.triangle.2.circlepath") { cloud.retry() }
                        .disabled(cloud.syncInProgress || !lock.canAccess)
                }
            }
            if !recovered.entries.isEmpty || recovered.error != nil {
                Section {
                    NavigationLink { DirectRecoveredChangesForm(library: recovered) } label: {
                        Label("Recovered Changes", systemImage: "clock.arrow.circlepath")
                    }.accessibilityIdentifier("icloud-recovered-changes")
                } footer: { Text("Another version was kept. Review or restore it whenever you’re ready.") }
            }
            Section {
                Button(role: .destructive) { present(.deleteData) } label: {
                    Label("Delete Synced Data from iCloud…", systemImage: "trash").foregroundStyle(.red)
                }.disabled(cloud.busy || !lock.canAccess).accessibilityIdentifier("icloud-delete-data")
            } header: { Text("Start over with iCloud") }
            footer: { Text("Deletes the synced copies and turns sync off here. Current data and recovered changes stay on this device.") }
        }.navigationTitle("Manage Sync").directInlineNavigationTitle()
    }
}

private struct DirectControlsRecoveryNotice: View {
    let library: DirectControlsRecoveryLibrary
    private var layout: DirectControlsRecoveredChange? {
        library.error == nil && library.entries.count == 1 && library.entries[0].layout != nil ? library.entries[0] : nil
    }
    var body: some View {
        NavigationLink {
            DirectControlsRecoveryDestination(library: library)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(layout != nil ? "Review Layout" : "Review Recovered Changes")
                    Text(library.error != nil ? "Recovery copies couldn’t be read. Retry here."
                         : layout != nil ? "A keyboard layout was kept for recovery." : "Other versions were kept during sync.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: "clock.arrow.circlepath") }
        }.accessibilityIdentifier("icloud-recovery-notice")
    }
}

/// Keep the selected route stable while restoring/discarding changes the list.
private struct DirectControlsRecoveryDestination: View {
    let library: DirectControlsRecoveryLibrary
    @State private var layout: DirectControlsRecoveredChange?
    init(library: DirectControlsRecoveryLibrary) {
        self.library = library
        _layout = State(initialValue: library.error == nil && library.entries.count == 1 && library.entries[0].layout != nil
            ? library.entries[0] : nil)
    }
    var body: some View {
        if let layout { DirectRecoveredChangeDetail(entry: layout, library: library) }
        else { DirectRecoveredChangesForm(library: library) }
    }
}

struct DirectRecoveredChangesForm: View {
    let library: DirectControlsRecoveryLibrary
    @State private var confirmDiscardAll = false
    @State private var lock = DirectAppLockV1.shared
    var body: some View {
        Form {
            Section {
                if library.entries.isEmpty && library.error == nil {
                    Label("No recovered changes", systemImage: "checkmark.circle")
                } else {
                    ForEach(library.entries) { entry in
                        NavigationLink { DirectRecoveredChangeDetail(entry: entry, library: library) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.title)
                                    Text(entry.location).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: entry.symbol) }
                        }.accessibilityIdentifier("icloud-recovered-" + entry.id)
                    }
                }
            } footer: {
                if !library.entries.isEmpty { Text("These copies were kept so you can review or restore another version.") }
                else if library.error == nil { Text("Your current versions are in use.") }
            }
            if !library.entries.isEmpty {
                Section {
                    Button("Discard All Recovered Changes…", systemImage: "trash", role: .destructive) { confirmDiscardAll = true }
                        .disabled(!lock.canAccess).accessibilityIdentifier("icloud-recovered-discard-all")
                } header: { Text("Keep current versions") }
                footer: { Text("Clears these recovery copies. Your current layouts, shortcuts and saved text stay as they are.") }
            }
            if let error = library.error {
                Section {
                    Label(error, systemImage: "exclamationmark.circle")
                    Button("Reload Recovered Changes", systemImage: "arrow.clockwise") { library.reload() }.disabled(!lock.canAccess)
                }
            }
        }
        .navigationTitle("Recovered Changes").directInlineNavigationTitle()
        .alert("Discard all recovered changes?", isPresented: $confirmDiscardAll) {
            Button("Discard Recovery Copies", role: .destructive) { library.discardAll() }
            Button("Cancel", role: .cancel) { }
        } message: { Text("Only recovery copies are removed. Your current data and iCloud data are kept.") }
    }
}

private struct DirectRecoveredChangeDetail: View {
    let entry: DirectControlsRecoveredChange
    let library: DirectControlsRecoveryLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var lock = DirectAppLockV1.shared
    private enum Confirmation { case layout, discard }
    @State private var confirmation: Confirmation?
    @State private var allRows = false
    var body: some View {
        Form {
            if lock.canAccess {
                Section {
                    Label(entry.location, systemImage: entry.symbol)
                    if entry.layout != nil {
                        Toggle("Show All Rows", isOn: $allRows)
                            .accessibilityIdentifier("icloud-recovery-all-rows")
                    } else if let control = entry.control {
                        if control.action.kind == .text {
                            Text(control.action.text).textSelection(.enabled)
                        } else {
                            if control.action.kind == .shortcut {
                                ForEach(control.action.resolvedSteps) { step in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Label(step.isText ? step.kind.title : step.label, systemImage: step.kind.symbol)
                                        if step.isText { Text(step.text).font(.body.monospaced()).textSelection(.enabled) }
                                    }
                                }
                            } else { Text(control.action.detail) }
                            Text("\(control.bar.count) keyboard buttons · \(control.menus.count) menu favorites")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Recovered version") }
                footer: { Text(entry.layout != nil
                    ? "This is a saved alternative. Your current layout is still in use."
                    : "This copy stays separate until you restore it.") }
                if let layout = entry.layout {
                    if let current = library.profiles[entry.family], let recovered = try? layout.applying(to: current) {
                        DirectRecoveryKeyboardPreview(title: "Current", profile: current, allRows: allRows, identifier: "current")
                        DirectRecoveryKeyboardPreview(title: "Recovered", profile: recovered, allRows: allRows, identifier: "recovered")
                    } else {
                        Section { Label("Preview unavailable. Reload recovered changes.", systemImage: "exclamationmark.circle") }
                    }
                }
                Section {
                    Button(entry.layout != nil ? "Use This Layout…" : "Restore as Copy", systemImage: "arrow.uturn.backward") {
                        if entry.layout != nil { confirmation = .layout }
                        else if library.restore(entry) { dismiss() }
                    }.accessibilityIdentifier("icloud-recovered-restore")
                        .disabled(entry.layout != nil && library.profiles[entry.family] == nil)
                    Button("Discard This Recovery…", systemImage: "trash", role: .destructive) { confirmation = .discard }
                        .accessibilityIdentifier("icloud-recovered-discard")
                } footer: {
                    Text(entry.layout != nil
                        ? "Your current layout will be kept here so you can undo the change. Saved items stay."
                        : "Adds a separate recovered copy, including its button positions. It won’t run a shortcut or send text.")
                }
                if let error = library.error { Section { Label(error, systemImage: "exclamationmark.circle") } }
            } else { Text("Unlock the app to view recovered changes.") }
        }
        .navigationTitle(entry.title).directInlineNavigationTitle()
        .alert(confirmation == .layout ? "Use this keyboard layout?" : "Discard this recovered version?",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })) {
            if confirmation == .layout {
                Button("Use Layout") { if library.restore(entry) { dismiss() }; confirmation = nil }
            } else {
                Button("Discard Recovery Copy", role: .destructive) { if library.discard(entry) { dismiss() }; confirmation = nil }
            }
            Button("Cancel", role: .cancel) { confirmation = nil }
        } message: {
            Text(confirmation == .layout ? "Your current layout stays recoverable. Saved items are kept."
                : "Your current data and iCloud data are kept.")
        }
    }
}

/// Uses the shipping UIKit keyboard. No editor callbacks, terminal or input
/// handler is attached; only row scrolling and view-local expansion are active.
private struct DirectRecoveryKeyboardPreview: View {
    let title: String
    let profile: TerminalControlsProfile
    let allRows: Bool
    let identifier: String
    var body: some View {
        Section {
            TerminalKeyboardBarPreview(profile: profile, allRows: allRows, presentation: true)
                .accessibilityIdentifier("icloud-recovery-preview-" + identifier)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            DisclosureGroup("Layout Details") {
                ForEach(profile.resolvedRows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).font(.subheadline)
                        Text(row.visibility.rawValue + " · " + row.resolvedAlignment.rawValue + " alignment")
                        Text("Starts at: " + (row.scrollStart ?? .automatic).rawValue)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("icloud-recovery-details-" + identifier)
        } header: { Text(title) }
    }
}

#endif

enum DirectCloudSheet: String, Identifiable {
    case credentials, deleteData
    #if os(iOS)
    case enableSync
    #endif
    var id: String { rawValue }
}

#if os(iOS)
private struct DirectCloudEnableSheet: View {
    let cloud: DirectCloudSyncV1
    @State private var lock = DirectAppLockV1.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var symbolWidth = 28

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Enable iCloud Sync?").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                summary("Syncs", symbol: "icloud", detail: "Saved Macs, keyboard layouts, shortcuts and saved text.")
                    .accessibilityIdentifier("icloud-enable-synced")
                summary("Stays on this device", symbol: "icloud.slash", detail: "Passwords, SSH keys and trusted Mac identities.")
                    .accessibilityIdentifier("icloud-enable-local")
                Text("Encrypted iCloud sync").font(.footnote).foregroundStyle(.secondary)
            }.padding(24).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Button {
                    guard lock.canAccess, !cloud.busy else { return }
                    cloud.setEnabled(true)
                    dismiss()
                } label: {
                    Text("Enable Sync").font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(cloud.busy || !lock.canAccess)
                .accessibilityIdentifier("icloud-enable-confirm")
                Button("Cancel", role: .cancel) { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.plain)
                    .accessibilityIdentifier("icloud-enable-cancel")
            }.padding(.horizontal, 24).padding(.vertical, 12).background(.bar)
        }
        .presentationSizing(.form)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(540), .large])
        .presentationDragIndicator(.visible)
    }

    private func summary(_ title: LocalizedStringKey, symbol: String, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
                .frame(width: symbolWidth).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}
#endif

struct DirectCloudInformationSheet: View {
    let kind: DirectCloudSheet
    let cloud: DirectCloudSyncV1
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeletion = false
    @State private var lock = DirectAppLockV1.shared
    #if os(visionOS)
    @Environment(\.scenePhase) private var phase
    @State private var deletion = VisionCloudDeletion()
    #endif
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if kind == .credentials {
                        DirectInformationGroup(title: "Your logins stay local", symbol: "lock.shield", items: [
                            "Passwords, SSH keys and trusted Mac identities don’t sync.",
                            "Set up a login or SSH key on each device."])
                        #if !os(iOS)
                        DirectInformationGroup(title: "Local storage", symbol: "internaldrive", items: [
                            "Passwords and imported keys use this device’s Keychain.",
                            "Referenced keys stay in their original files."])
                        #endif
                        DirectInformationGroup(title: "How sync works", symbol: "icloud", items: [
                            "Uses iCloud Keychain with your Apple Account.",
                            "Enable iCloud Keychain on each device."])
                        Link("About iCloud Keychain security", destination: URL(string: "https://support.apple.com/en-us/102651")!)
                    } else {
                        #if os(iOS)
                        DirectInformationGroup(title: "Delete from iCloud", symbol: "trash", items: [
                            "Saved Macs, preferences, keyboard layouts, shortcuts and saved text."])
                        #else
                        DirectInformationGroup(title: "Delete from iCloud", symbol: "icloud.slash", items: [
                            "Saved Mac entries and their synced desktop preferences."])
                        #endif
                        DirectInformationGroup(title: "Keep on this device", symbol: "internaldrive", items: [
                            "Your local Macs, controls, text, logins and preferences."])
                        DirectInformationGroup(title: "Before you continue", symbol: "exclamationmark.triangle", items: [
                            "Turn off sync on your other devices first.",
                            "Sync turns off here; cloud deletion may take time.",
                            "Re-enabling sync can upload local data again."])
                    }
                }.padding(24).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
            }.navigationTitle(kind == .credentials ? "Credentials & iCloud" : "Delete iCloud Data")
                .directInlineNavigationTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(kind == .credentials ? "Done" : "Cancel") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    if kind == .deleteData {
                        VStack(spacing: 8) {
                            Button("Continue to Confirmation", role: .destructive) {
                                #if os(visionOS)
                                deletion.review(unlocked: lock.canAccess, busy: cloud.busy)
                                #else
                                confirmDeletion = true
                                #endif
                            }
                                .buttonStyle(.borderedProminent).disabled(cloud.busy || !lock.canAccess)
                                .accessibilityIdentifier("icloud-review-continue")
                        }.padding(16).frame(maxWidth: .infinity).background(.bar)
                    }
                }
        }
        #if os(macOS)
        .frame(width: 540, height: 580)
        #endif
        .background(.background)
        #if os(visionOS)
        .background {
            if let token = deletion.confirmation {
                VisionCloudDeletionAlert(token: token, deletion: deletion, cloud: cloud, done: { dismiss() })
                    .id(token)
            }
        }
        .onAppear { deletion.scenePhase = phase }
        .onChange(of: phase) { _, value in deletion.scenePhase = value }
        .onDisappear { deletion.invalidate() }
        .visionSensitiveState { deletion.invalidate(); dismiss() }
        #else
        .alert("Delete Synced Data from iCloud?", isPresented: $confirmDeletion) {
            Button("Delete iCloud Data", role: .destructive) {
                guard lock.canAccess, !cloud.busy else { return }
                cloud.removeCloudCopies(); dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Synced data is deleted; sync turns off here. Local data is kept. Other devices can upload data again.") }
        #endif
        .onChange(of: lock.canAccess) { _, allowed in if !allowed { confirmDeletion = false; dismiss() } }
    }
}

/// Fixed labels only. The login summary must never contain system error text.
struct DirectRouteReport: Equatable {
    let outcome: CompanionVNCRouteResult
    let elapsedMS: Int

    var label: String {
        switch outcome {
        case .connected: "TCP connected"
        case .notFound: "Name not found"
        case .lookupTimeout: "Name lookup timed out"
        case .lookupFailed: "Name lookup failed"
        case .excluded: "No supported private address"
        case .refused: "Connection refused"
        case .unreachable: "Network unreachable"
        case .denied: "Network access denied"
        case .timedOut: "TCP connection timed out"
        case .socketFailed: "TCP connection failed"
        case .cancelled: "Canceled"
        @unknown default: "Connection failed"
        }
    }

    var duration: String {
        if elapsedMS >= 1000 { return String(format: "%.1f s", Double(elapsedMS) / 1000) }
        return elapsedMS == 0 ? "<1 ms" : "\(elapsedMS) ms"
    }

    var detail: String {
        label + " · " + (elapsedMS == 0 ? "<1 ms" : "\(elapsedMS) ms")
    }
}

/// Shared by the presentations of one attempt, even when the enclosing
/// disclosure or sheet removes its content. Never saved or sent to the clipboard.
@Observable final class DirectTechnicalDetailsState {
    var userChoice: Bool?
}

/// Explicitly submitted account and local route metadata only. This value
/// has no reference to a credential draft, key, terminal buffer or a raw error.
struct DirectConnectionSummary {
    enum Service: String { case terminal = "Terminal", files = "Files", desktop = "Screen Sharing", trackpad = "Trackpad & Keyboard" }
    enum Status: String { case idle = "Not connected", connecting = "Connecting", stopped = "Connection stopped", connected = "Connected" }

    let service: Service
    var status: Status = .idle
    var username: String?
    var attempted: [String] = []
    var reports: [String: DirectRouteReport] = [:]
    var failure: DirectRecoveryNotice.Reason?
    var stage: String?
    var trying: String?
    var encrypted: Bool?
    var engine: String?
    var display: String?
    var resolution: String?
    var displayCount = 0
    var technicalDetails = DirectTechnicalDetailsState()

    func technicalDetailsExpanded(notice: DirectRecoveryNotice? = nil) -> Bool {
        if let choice = technicalDetails.userChoice { return choice }
        // Inline recovery can precede a transport summary. A failed address
        // alone is not a failed attempt while fallback is still in progress.
        let reason = failure ?? notice?.reason
        guard reason != .connectionCancelled, reason != .setupVerified else { return false }
        return status == .stopped || (status == .idle && reason != nil)
    }

    private static func lineValue(_ value: String?) -> String? {
        guard let value else { return nil }
        let line = value.components(separatedBy: CharacterSet.newlines.union(.controlCharacters))
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    static func header(status: String, macName: String?, addresses: [String], activeAddress: String?,
                       attemptedAddresses: [String], routeReports: [String: DirectRouteReport],
                       username: String?, peerIP: String? = nil) -> [String] {
        let info = Bundle.main.infoDictionary
        var lines = ["Mac Companion"]
        if let version = info?["CFBundleShortVersionString"] as? String, let build = info?["CFBundleVersion"] as? String {
            lines[0] += " \(version) (\(build))"
        }
        lines.append("Status: " + status)
        if let name = Self.lineValue(macName) { lines.append("Mac: " + name) }
        if let activeAddress, let active = Self.lineValue(activeAddress) {
            lines.append("In use: " + active)
            if let report = routeReports[activeAddress] { lines.append("  " + report.detail) }
            if let index = addresses.firstIndex(of: activeAddress) {
                lines.append(index == 0 ? "Address priority: Preferred" : "Address priority: Fallback \(index)")
            }
        }
        for (index, address) in addresses.enumerated() where address != activeAddress {
            guard let value = Self.lineValue(address) else { continue }
            let label = index == 0 ? "Preferred address" : "Fallback \(index)"
            let result = attemptedAddresses.isEmpty ? "" : (attemptedAddresses.contains(address) ? " (tried)" : " (not tried)")
            lines.append("\(label): \(value)\(result)")
            if let report = routeReports[address] { lines.append("  " + report.detail) }
        }
        if let ip = Self.lineValue(peerIP), ip != activeAddress { lines.append("IP: " + ip) }
        if let account = Self.lineValue(username) { lines.append("Username: " + account) }
        return lines
    }

    func text(name: String, addresses: [String], endpoint: DirectConnectionEndpoint? = nil,
              sshPort: Int?, screenPort: Int?) -> String {
        let active = status == .connected ? endpoint : nil
        var lines = Self.header(status: status.rawValue, macName: name, addresses: addresses,
            activeAddress: active?.address, attemptedAddresses: attempted, routeReports: reports, username: username, peerIP: active?.peerIP)
        lines.append("Service: " + service.rawValue)
        if let port = active?.port ?? sshPort { lines.append("SSH \(port)") }
        if let screenPort { lines.append("Screen Sharing \(screenPort)") }
        if status == .connecting, let address = Self.lineValue(trying) { lines.append("Trying: " + address) }
        if status == .connected {
            if sshPort != nil, active != nil { lines.append("SSH identity verified") }
            if let engine { lines.append("Engine: " + engine) }
            if let display { lines.append("Display: " + display) }
            if let resolution { lines.append("Resolution: " + resolution) }
            if displayCount > 1 { lines.append("Displays · \(displayCount)") }
        }
        if let encrypted { lines.append(encrypted ? "Encryption: Enabled" : "Encryption: Establishing") }
        if let stage = Self.lineValue(stage) { lines.append("Stage: " + stage) }
        if let failure { lines.append("Reason: " + DirectRecoveryNotice.make(failure).title) }
        return lines.joined(separator: "\n")
    }
}

struct DirectSummaryDisclosure: View {
    var body: some View {
        Text("Includes Mac name, addresses and username. Passwords are never copied.")
            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
    }
}

struct DirectSummaryButton: View {
    var identifier = "desktop-copy-summary"
    let copy: @MainActor () -> Bool
    @State private var copied = false
    var body: some View {
        Button {
            copied = copy()
        } label: {
            Label(copied ? "Copied" : "Copy Summary", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .tint(.accentColor)
        .accessibilityIdentifier(identifier)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}

/// Route labels are based on saved order, even when a fallback is the active address.
struct DirectAddressDetail: Identifiable, Equatable {
    enum State: Equatable { case saved, untried, trying, attempted, finished(DirectRouteReport), active }
    let address: String
    let position: Int?
    let state: State
    var id: String { address }
    var role: String {
        guard let position else { return "Address" }
        return position == 0 ? "Preferred" : "Fallback \(position)"
    }
    var result: String? {
        switch state {
        case .saved: nil
        case .untried: "Not tried"
        case .trying: "Trying…"
        case .attempted: "Tried"
        case .active: "In use"
        case .finished(let report): report.label + " · " + report.duration
        }
    }
}

extension DirectConnectionSummary {
    func routes(_ addresses: [String], activeAddress: String?) -> [DirectAddressDetail] {
        let active = status == .connected ? activeAddress : nil
        let inProgress = status == .connecting ? trying : nil
        var values = addresses
        if let active, !values.contains(active) { values.append(active) }
        return values.map { address in
            let state: DirectAddressDetail.State
            if address == active { state = .active }
            else if status == .idle { state = .saved }
            else if let report = reports[address] { state = .finished(report) }
            else if address == inProgress { state = .trying }
            else if attempted.contains(address) { state = .attempted }
            else { state = attempted.isEmpty && inProgress == nil && reports.isEmpty ? .saved : .untried }
            return DirectAddressDetail(address: address, position: addresses.firstIndex(of: address), state: state)
        }
    }
}

private enum DirectDetailColor {
    static func success(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.39, green: 0.86, blue: 0.59) : Color(red: 0.05, green: 0.42, blue: 0.25)
    }

    static func warning(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1, green: 0.69, blue: 0.39) : Color(red: 0.63, green: 0.26, blue: 0.04)
    }
}

private struct DirectAddressRow: View {
    let route: DirectAddressDetail
    @Environment(\.colorScheme) private var scheme
    private var tint: Color {
        switch route.state {
        case .active: DirectDetailColor.success(scheme)
        case .trying: .accentColor
        case .finished(let report) where report.outcome != .connected && report.outcome != .cancelled:
            DirectDetailColor.warning(scheme)
        default: .secondary
        }
    }
    private var address: some View {
        Text(route.address).fontWeight(.medium).textSelection(.enabled)
    }
    private var role: some View {
        Text(route.role).font(.footnote).foregroundStyle(.secondary)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    address.fixedSize()
                    Spacer(minLength: 8)
                    role.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    role
                    address.fixedSize(horizontal: false, vertical: true)
                }
            }
            if let result = route.result {
                Text(result).font(.footnote).monospacedDigit().foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10).accessibilityElement(children: .combine)
    }
}

private struct DirectDetailsGroup<Content: View>: View {
    var title: String? = nil
    let inline: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let title {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .textCase(.uppercase).padding(.horizontal, inline ? 0 : 12)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inline ? 0 : 15)
                .background(inline ? Color.clear : background, in: RoundedRectangle(cornerRadius: 17))
        }
    }
    private var background: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #elseif os(visionOS)
        Color.primary.opacity(0.06)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }
}

/// Shared across sheets, login disclosures, progress and post-session recovery.
/// Inline presentations already have an identity and a notice or progress header.
struct DirectConnectionDetailsContent: View {
    let summary: DirectConnectionSummary
    let name: String
    let addresses: [String]
    var activeAddress: String?
    let sshPort: Int?
    let screenPort: Int?
    var inline = true
    var notice: DirectRecoveryNotice?
    var peerIP: String?
    var copyDesktop: (@MainActor () -> Bool)?
    @Environment(\.colorScheme) private var scheme

    private var active: String? { summary.status == .connected ? activeAddress : nil }
    private var headline: String {
        switch summary.status {
        case .connected: "Connected to \(name)"
        case .connecting: "Connecting to \(name)"
        case .stopped: notice?.title ?? summary.failure.map { DirectRecoveryNotice.make($0).title } ?? "Connection stopped"
        case .idle: name
        }
    }
    private var symbol: String {
        switch summary.status {
        case .stopped: "exclamationmark.circle"
        case .connecting: "clock"
        case .idle, .connected:
            switch summary.service {
            case .terminal: "terminal"
            case .desktop: "desktopcomputer"
            case .trackpad: "rectangle.and.hand.point.up.left"
            case .files: "folder"
            }
        }
    }
    private var tint: Color {
        switch summary.status {
        case .connected: DirectDetailColor.success(scheme)
        case .stopped: DirectDetailColor.warning(scheme)
        default: .accentColor
        }
    }
    private var header: some View {
        DirectDetailsGroup(inline: false) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(tint)
                    .frame(minWidth: 42, minHeight: 42)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.headline)
                    Text(summary.status == .stopped ? "\(name) · \(summary.service.rawValue)" :
                            (summary.engine ?? summary.service.rawValue))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 14).accessibilityElement(children: .combine)
            if summary.status == .stopped, let message = notice?.message ?? summary.failure.map({ DirectRecoveryNotice.make($0).message }) {
                Divider()
                Text(message).font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
            }
        }
    }

    private func field(_ label: String, _ value: String, verified: Bool = false) -> some View {
        let key = Text(label).foregroundStyle(.secondary)
        let text = Text(value).foregroundStyle(verified ? DirectDetailColor.success(scheme) : Color.primary).textSelection(.enabled)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { key.fixedSize(); Spacer(minLength: 8); text.fixedSize() }
            VStack(alignment: .leading, spacing: 4) {
                key
                text.fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 10).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func routes(_ rows: [DirectAddressDetail]) -> some View {
        ForEach(rows) { route in
            if route.id != rows.first?.id { Divider() }
            DirectAddressRow(route: route)
        }
    }

    private var connection: some View {
        let rows = summary.routes(addresses, activeAddress: active)
        let current = rows.first { $0.state == .active }
        let others = rows.filter { $0.state != .active }
        let attempts = !summary.attempted.isEmpty || !summary.reports.isEmpty || summary.trying != nil
        let title = current != nil ? "Connection" : attempts ? "Address attempts" : "Saved addresses"
        return DirectDetailsGroup(title: title, inline: inline) {
            if let current {
                DirectAddressRow(route: current)
                if sshPort != nil {
                    Divider()
                    field("SSH identity", "Verified", verified: true)
                }
                if !others.isEmpty {
                    Divider()
                    DisclosureGroup {
                        routes(others)
                    } label: {
                        Text("Other addresses").foregroundStyle(.primary).frame(minHeight: 44)
                    }.tint(.primary)
                }
            } else {
                routes(rows)
            }
        }
    }

    @ViewBuilder private var display: some View {
        if let mode = summary.display, summary.service == .desktop, summary.status == .connected {
            DirectDetailsGroup(title: "Display", inline: inline) {
                field("Mode", mode)
                if let resolution = summary.resolution { Divider(); field("Resolution", resolution) }
                if summary.displayCount > 1 { Divider(); field("Displays", String(summary.displayCount)) }
            }
        }
    }

    private var technical: some View {
        DirectDetailsGroup(inline: inline) {
            DisclosureGroup(isExpanded: Binding(
                get: { summary.technicalDetailsExpanded(notice: notice) },
                set: { summary.technicalDetails.userChoice = $0 }
            )) {
                VStack(alignment: .leading, spacing: 0) {
                    if let sshPort { Divider(); field("SSH port", String(sshPort)) }
                    #if os(macOS)
                    if sshPort == nil { Divider(); field("Service", "Built-in macOS Screen Sharing") }
                    #endif
                    if let screenPort { Divider(); field("Screen Sharing port", String(screenPort)) }
                    if let peerIP, peerIP != active { Divider(); field("IP address", peerIP) }
                    if let active, let report = summary.reports[active], report.outcome == .connected {
                        Divider(); field("TCP connection", report.duration)
                    }
                    if let encrypted = summary.encrypted {
                        Divider(); field("Encryption", encrypted ? "Enabled" : "Establishing…")
                    }
                    if let stage = summary.stage { Divider(); field("Stage", stage) }
                    // Additional local recovery fields may include identity information.
                    // They stay on screen and are never used by the clipboard formatter.
                    ForEach(Array((notice?.details ?? []).enumerated()), id: \.offset) { index, detail in
                        if !["Service", "SSH port", "Screen Sharing port"].contains(detail.name),
                           detail.name != "Stage" || summary.stage == nil {
                            Divider()
                            field(detail.name, detail.value).accessibilityIdentifier("terminal-issue-detail-\(index)")
                        }
                    }
                }.font(.subheadline)
            } label: {
                Text("Technical Details").foregroundStyle(.primary).frame(minHeight: 44)
            }.tint(.primary).accessibilityIdentifier("connection-technical-details")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: inline ? 8 : 16) {
            if !inline { header }
            if !addresses.isEmpty || active != nil { connection }
            display
            if inline { Divider() }
            VStack(spacing: 5) {
                DirectSummaryButton(identifier: copyDesktop == nil ? "connection-copy-summary" : "desktop-copy-summary") {
                    if let copyDesktop { return copyDesktop() }
                    guard DirectAppLockV1.shared.canAccess, DirectClientPlatformV1.sessionAvailable else { return false }
                    DirectClientPlatformV1.copy(summary.text(name: name, addresses: addresses,
                        endpoint: active.flatMap { address in sshPort.map { .init(address: address, port: $0, peerIP: peerIP) } },
                        sshPort: sshPort, screenPort: screenPort))
                    #if os(iOS) || os(visionOS)
                    UIAccessibility.post(notification: .announcement, argument: "Summary copied")
                    #endif
                    return true
                }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))
                DirectSummaryDisclosure()
            }
            technical
        }.font(inline ? .subheadline : .body)
    }
}

struct DirectConnectionDetailsRows: View {
    let mac: DirectMacRecordV1
    let desktop: Bool
    var activeEndpoint: DirectConnectionEndpoint? = nil
    var context: DirectConnectionSummary? = nil
    var inline = true
    var notice: DirectRecoveryNotice?
    private var loginPort: Int? {
        #if os(macOS)
        if desktop { return nil }
        #endif
        return activeEndpoint?.port ?? mac.sshPort
    }
    var body: some View {
        DirectConnectionDetailsContent(summary: context ?? .init(service: desktop ? .desktop : .terminal,
            status: activeEndpoint == nil ? .idle : .connected), name: mac.name, addresses: mac.addresses,
            activeAddress: activeEndpoint?.address, sshPort: loginPort, screenPort: desktop ? mac.port : nil,
            inline: inline, notice: notice, peerIP: activeEndpoint?.peerIP)
    }
}

private struct DirectDetailsSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var content: () -> Content
    var body: some View {
        NavigationStack {
            ScrollView {
                content().frame(maxWidth: 560).padding(16).frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .background(Color(uiColor: .systemGroupedBackground))
            #endif
            .navigationTitle("Connection Details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 370, idealHeight: 540)
        #endif
    }
}

struct DirectConnectionInfo: View {
    let mac: DirectMacRecordV1
    var desktop = false
    var activeEndpoint: DirectConnectionEndpoint? = nil
    var context: DirectConnectionSummary? = nil
    var body: some View {
        DirectDetailsSheet {
            DirectConnectionDetailsRows(mac: mac, desktop: desktop, activeEndpoint: activeEndpoint,
                                        context: context, inline: false)
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}

struct DirectSettingsRow: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack {
            #if os(iOS)
            Label {
                Text(title).foregroundStyle(Color.primary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(.tint)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                .padding(.trailing, 2)
                .accessibilityHidden(true)
            #else
            Label(title, systemImage: symbol)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            #endif
        }.contentShape(Rectangle())
    }
}

struct DirectStoreRecoveryBanner: View {
    let retry: @MainActor () -> Void
    let busy: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("App Store unavailable", systemImage: "exclamationmark.circle").font(.headline)
                Spacer()
                Button("Retry", action: retry).disabled(busy)
            }
            Text("Purchases couldn’t be loaded. Free features remain available.").font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 4).accessibilityIdentifier("recovery-storeUnavailable")
    }
}

/// Preserve every instruction, with one visible row per sentence.
struct DirectNoticeMessage: View {
    let message: String
    var body: some View {
        let parts = message.components(separatedBy: ". ")
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if parts.count > 1 { Image(systemName: "circle.fill").font(.system(size: 4)).accessibilityHidden(true) }
                    Text(part + (index < parts.count - 1 ? "." : "")).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct DirectRecoveryCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let notice: DirectRecoveryNotice
    var primary: DirectRecoveryAction? = nil
    var secondary: DirectRecoveryAction? = nil
    var connectionSymbol: String? = nil
    #if os(iOS)
    var desktopSnapshot: DesktopConnectionSnapshot? = nil
    var copyDesktopSummary: (@MainActor () -> Bool)? = nil
    #endif
    private var color: Color {
        switch notice.severity { case .information: .blue; case .warning: .orange; case .critical: .red; case .success: .green }
    }
    private var symbol: String {
        switch notice.severity { case .information: "info.circle"; case .warning: "exclamationmark.circle"; case .critical: "exclamationmark.shield"; case .success: "checkmark.circle" }
    }
    private var connectionAccent: Color { notice.severity == .critical ? color : .blue }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let connectionSymbol {
                HStack(spacing: 12) {
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: connectionSymbol).font(.title2).foregroundStyle(connectionAccent)
                            .padding(10).background(connectionAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                    }
                    Text(notice.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                }
                Text(notice.message).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label(notice.title, systemImage: symbol).font(.headline).foregroundStyle(.primary)
                DirectNoticeMessage(message: notice.message).font(.subheadline)
            }
            if let primary { action(primary, prominent: true) }
            if let secondary { action(secondary, prominent: false) }
            #if os(iOS)
            if let desktopSnapshot, let copyDesktopSummary {
                DisclosureGroup("Connection Details") {
                    DesktopDetailsContent(snapshot: desktopSnapshot, copy: copyDesktopSummary)
                        .padding(.top, 8)
                }.font(.subheadline).frame(minHeight: 44).tint(.secondary)
            }
            #endif
            if connectionSymbol == nil && !notice.details.isEmpty {
                DisclosureGroup("Details") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(notice.details.enumerated()), id: \.offset) { _, detail in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(detail.name).font(.caption).foregroundStyle(.secondary)
                                Text(detail.value).font(.footnote).textSelection(.enabled)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.top, 8)
                }.font(.footnote).frame(minHeight: 44).tint(.secondary)
            }
        }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: connectionSymbol != nil)
            .background(color.opacity(connectionSymbol == nil ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 18))
            .background(recoveryBackground, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(connectionSymbol == nil ? color.opacity(0.17) : Color.primary.opacity(0.08)))
            .accessibilityIdentifier("recovery-" + notice.reason.rawValue)
            .onAppear { announce() }
            .onChange(of: notice.reason) { _, _ in announce() }
    }
    private var recoveryBackground: Color {
        #if os(iOS) || os(visionOS)
        Color(uiColor: .secondarySystemBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }
    private func announce() {
        #if os(iOS) || os(visionOS)
        UIAccessibility.post(notification: .announcement, argument: notice.title)
        #endif
    }
    @ViewBuilder private func action(_ value: DirectRecoveryAction, prominent: Bool) -> some View {
        let button = Button(action: value.perform) {
            HStack {
                if let symbol = value.symbol { Image(systemName: symbol) }
                Text(value.title).multilineTextAlignment(.center).lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                if value.pro { Spacer(minLength: 4); DirectProBadge() }
            }.frame(maxWidth: .infinity, minHeight: 32)
        }.controlSize(.large)
        if prominent { button.buttonStyle(.borderedProminent) }
        else { button.buttonStyle(.bordered) }
    }
}
struct DirectProBadge: View {
    var body: some View { Text("PRO").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3).background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 5)).accessibilityLabel("Requires Pro or an active trial") }
}
enum DirectCancellation {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let value = error as? StoreKitError, case .userCancelled = value { return true }
        let value = error as NSError
        if value.domain == NSCocoaErrorDomain && value.code == NSUserCancelledError { return true }
        if value.domain == LAError.errorDomain {
            return [LAError.userCancel.rawValue, LAError.appCancel.rawValue, LAError.systemCancel.rawValue].contains(value.code)
        }
        return false
    }
}
struct TerminalServerTrustView: View {
    let macName: String
    let fingerprint: String
    let answer: @MainActor (Bool) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    #if os(iOS)
                    DirectConnectionIdentity(name: macName, service: "Verify Mac", symbol: "lock.shield")
                    #else
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(.blue)
                    #endif
                    Text("Is this your Mac?").font(.title.bold())
                    #if os(iOS)
                    DirectGuidanceRow(title: "1. Check on your Mac", detail: "Compare this fingerprint with the matching SSH server key on \(macName).", symbol: "desktopcomputer")
                    #else
                    Text("You’re connecting to \(macName). Independently check this SSH server fingerprint on your Mac before trusting it.")
                    #endif
                    Text(fingerprint).font(.footnote.monospaced()).textSelection(.enabled).padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    #if os(iOS)
                    Text("ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub")
                        .font(.footnote.monospaced()).textSelection(.enabled)
                    DirectGuidanceRow(title: "2. Match the key type", detail: "For another SSH key type, check its matching host-key file instead.", symbol: "key")
                    #else
                    Text("On the Mac, compare the matching server key with ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub. If the server uses another key type, compare that matching host key instead.")
                        .font(.footnote).foregroundStyle(.secondary)
                    #endif
                    #if !os(iOS)
                    Button("Trust & Connect") { answer(true) }.buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity, minHeight: 44)
                    #endif
                    Text("No login is sent until you approve.").font(.footnote).foregroundStyle(.secondary)
                }.padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .background(Color(uiColor: DirectConnectionStyle.panel))
            .toolbarBackground(Color(uiColor: DirectConnectionStyle.panel), for: .navigationBar)
            #endif
            .navigationTitle("Verify This Mac")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(iOS)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                DirectConnectionFooter {
                    Button { answer(true) } label: { Text("Trust & Connect").font(.headline).frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("server-trust-approve")
                    Button("Cancel") { answer(false) }.font(.headline).foregroundStyle(.blue).frame(maxWidth: .infinity, minHeight: 48).buttonStyle(.plain)
                        .accessibilityIdentifier("server-trust-cancel")
                }
            }
            #else
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { answer(false) } } }
            #endif
        }.interactiveDismissDisabled()
        #if os(iOS)
        .presentationSizing(.form)
        #endif
    }
}
#if os(iOS)
@objc enum DesktopStartupWait: Int {
    case unknown, layout, size, firstPixels, remainingPixels, presentation
    case tcpTimeout, tcpRefused, networkUnreachable, networkDenied, sshHandshake

    var explanation: String? {
        switch self {
        case .unknown: nil
        case .layout: "Waiting for the display layout timed out."
        case .size: "The display size didn’t match the image size in time."
        case .firstPixels: "No desktop pixels arrived in time."
        case .remainingPixels: "The desktop image didn’t finish loading in time."
        case .presentation: "The complete desktop image wasn’t displayed in time."
        case .tcpTimeout: "The connection to the Remote Login port timed out before sign-in. Check that the Mac is awake and reachable over Wi-Fi or VPN."
        case .tcpRefused: "The Remote Login port refused the connection. Check Remote Login on the Mac and the saved SSH port."
        case .networkUnreachable: "The network route to the Mac was unavailable. Check your Wi-Fi or VPN connection."
        case .networkDenied: "Network access was denied. Check Local Network access for Mac Companion in Privacy & Security."
        case .sshHandshake: "The connection opened, but SSH setup didn’t finish. Check the Remote Login service and saved SSH port."
        }
    }
}

/// Build the clipboard text from explicit fields, never the rendered rows,
/// a credential object, or transport error text.
@objc(DesktopConnectionSnapshot) @MainActor final class DesktopConnectionSnapshot: NSObject {
    let technicalDetails: DirectTechnicalDetailsState
    let attemptedAddresses: [String]
    let routeReports: [String: DirectRouteReport]
    let engine: String?
    let display: String?
    let resolution: String?
    let displayCount: Int
    let addresses: [String]
    let activeAddress: String?
    let sshPort: Int
    let screenPort: Int
    let stage: Int?
    let macName: String?
    private let username: String?
    let peerIP: String?
    let inputOnly: Bool
    let notice: DirectRecoveryNotice?
    private let failureReason: String?
    var status: String { stage != nil ? "Connection stopped" : engine != nil ? "Connected" : "Not connected" }

    @objc init(ready: Bool, video: Bool, inputOnly: Bool, virtualDisplay: Bool, size: CGSize,
               displayCount: Int, addresses: [String], activeAddress: String?,
               sshPort: Int, screenPort: Int, stage: NSNumber?, macName: String?, username: String?,
               peerIP: String?, hadFrame: Bool, progress: DirectConnectionProgressState? = nil,
               startupWait: DesktopStartupWait = .unknown, displayFailure: Int = 0) {
        let connected = ready && stage == nil
        self.technicalDetails = progress?.technicalDetails ?? .init()
        let attempts = progress?.attemptedAddresses ?? []
        self.inputOnly = inputOnly
        self.attemptedAddresses = connected || stage != nil ? addresses.filter(attempts.contains) : []
        self.routeReports = connected || stage != nil
            ? (progress?.routeReports ?? [:]).filter { addresses.contains($0.key) } : [:]
        self.stage = stage?.intValue
        let failure = stage.map {
            let usesSSHPort = $0.intValue == 10 || $0.intValue == 11 || (110...115).contains($0.intValue)
            return DirectRecoveryBridgeV1.desktopNotice(stage: $0.intValue, hadFrame: hadFrame,
                port: usesSSHPort ? sshPort : screenPort, startupWait: startupWait, displayFailure: displayFailure)
        }
        self.notice = failure
        self.macName = macName
        self.username = username
        self.peerIP = peerIP
        if let stage = stage?.intValue, let failure {
            // Only locally authored reasons can disambiguate failures sharing a title.
            let specificWait = (stage == 110 || (stage == 102 && !hadFrame)) && startupWait != .unknown
            self.failureReason = specificWait || (123...150).contains(stage) ? failure.message : failure.title
        } else { self.failureReason = nil }
        self.engine = connected ? (video ? "High Performance" : "Standard") : nil
        self.display = connected ? (inputOnly ? "Trackpad & Keyboard" :
            (virtualDisplay ? "Virtual Display" : "Mirror Mac Screen")) : nil
        if connected, !inputOnly, let width = Int(exactly: size.width), let height = Int(exactly: size.height),
           width > 0, height > 0 {
            resolution = "\(width) × \(height) px"
        } else { resolution = nil }
        self.displayCount = connected && !inputOnly ? displayCount : 0
        self.addresses = addresses
        self.activeAddress = connected ? activeAddress : nil
        self.sshPort = sshPort
        self.screenPort = screenPort
    }

    @objc var summary: String {
        var lines = DirectConnectionSummary.header(status: status, macName: macName, addresses: addresses,
            activeAddress: activeAddress, attemptedAddresses: attemptedAddresses, routeReports: routeReports,
            username: username, peerIP: peerIP)
        if let engine {
            lines.append("Screen Sharing · " + engine)
            lines.append("SSH identity verified")
            lines.append("Encryption: Enabled")
        }
        if let display { lines.append("Display: " + display) }
        if let resolution { lines.append("Resolution: " + resolution) }
        if displayCount > 1 { lines.append("Displays · \(displayCount)") }
        lines.append("SSH \(sshPort) · Screen Sharing \(screenPort)")
        if let stage { lines.append("Stage \(stage)") }
        if let failureReason { lines.append("Reason: " + failureReason) }
        return lines.joined(separator: "\n")
    }

    @objc func copySummary() {
        UIPasteboard.general.string = summary
        UIAccessibility.post(notification: .announcement, argument: "Summary copied")
    }

    @objc func controller(copy: @escaping @MainActor () -> Bool) -> UIViewController {
        let view = DesktopConnectionSheet(snapshot: self, copy: copy).directAppearance()
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [
            .custom { context in context.maximumDetentValue > 660 ? 620 : nil },
            .large()
        ]
        controller.sheetPresentationController?.prefersGrabberVisible = true
        return controller
    }
}

struct DesktopDetailsContent: View {
    let snapshot: DesktopConnectionSnapshot
    var inline = true
    let copy: @MainActor () -> Bool

    var body: some View {
        let connected = snapshot.engine != nil
        let summary = DirectConnectionSummary(service: snapshot.inputOnly ? .trackpad : .desktop,
            status: snapshot.stage != nil ? .stopped : (connected ? .connected : .idle),
            attempted: snapshot.attemptedAddresses, reports: snapshot.routeReports,
            stage: snapshot.stage.map(String.init), encrypted: connected ? true : nil,
            engine: snapshot.inputOnly ? nil : snapshot.engine, display: snapshot.display,
            resolution: snapshot.resolution, displayCount: snapshot.displayCount,
            technicalDetails: snapshot.technicalDetails)
        DirectConnectionDetailsContent(summary: summary, name: snapshot.macName ?? "Mac",
            addresses: snapshot.addresses, activeAddress: snapshot.activeAddress,
            sshPort: snapshot.sshPort, screenPort: snapshot.screenPort,
            inline: inline, notice: inline ? nil : snapshot.notice, peerIP: snapshot.peerIP, copyDesktop: copy)
    }
}

private struct DesktopConnectionSheet: View {
    let snapshot: DesktopConnectionSnapshot
    let copy: @MainActor () -> Bool
    var body: some View {
        DirectDetailsSheet {
            DesktopDetailsContent(snapshot: snapshot, inline: false, copy: copy)
        }
    }
}

/// UIKit Desktop uses the same copy and actions as the SwiftUI recovery screens.
@objc(DirectRecoveryBridgeV1) @MainActor final class DirectRecoveryBridgeV1: NSObject {
    static func desktopReason(stage: Int, hadFrame: Bool) -> DirectRecoveryNotice.Reason {
        switch stage {
        case 10: return .addressNotFound
        case 11, 110: return .macUnreachable
        case 2: return .unsupportedConnection
        case 7, 8, 111: return .loginRejected
        case 112: return .serverChanged
        case 113: return .connectionCancelled
        case 114, 116...122: return .desktopUnavailable
        case 115: return .savedDataUnavailable
        case 101: return .inputPaused
        case 142: return .desktopDisconnected
        default: return hadFrame ? .desktopDisconnected : .desktopUnavailable
        }
    }
    fileprivate static func desktopNotice(stage: Int, hadFrame: Bool, port: Int, startupWait: DesktopStartupWait,
                                         displayFailure: Int = 0) -> DirectRecoveryNotice {
#if MACCOMPANION_PROTECTED_TRANSPORT_QA && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
        let videoMessage: String?
        switch stage {
        case 123: videoMessage = "The display change stopped before a new connection started. Your previous size is still saved."
        case 124: videoMessage = "The Mac started video setup before protected control was ready."
        case 125: videoMessage = "Screen Sharing accepted the login, but protected control didn’t finish connecting."
        case 126: videoMessage = "Protected control connected, but the video channels didn’t open."
        case 127: videoMessage = "The video channels opened, but the display wasn’t confirmed."
        case 128: videoMessage = "The display was ready, but no verified video arrived."
        case 129: videoMessage = "Video arrived, but the decoder didn’t assemble a complete picture."
        case 130: videoMessage = "A complete picture was decoded, but the viewer didn’t display it."
        case 131: videoMessage = "The previous virtual display was no longer active when the change started."
        case 132: videoMessage = "The app couldn’t verify all media from the previous virtual display."
        case 133: videoMessage = "The previous display’s control stream was interrupted."
        case 134: videoMessage = "The app couldn’t send the command to wake the Mac’s screen."
        case 135: videoMessage = "The previous display connection didn’t finish closing cleanly."
        case 136: videoMessage = "The Mac reported an unexpected display layout while closing the previous desktop."
        case 137: videoMessage = "The Mac sent an unexpected video setup message while closing the previous desktop."
        case 138: videoMessage = "The app couldn’t verify the Mac’s final control message."
        case 139: videoMessage = "The Mac’s final control message was incomplete."
        case 140: videoMessage = "The connection to the Mac ended during display cleanup."
        case 141: videoMessage = "The protected session changed during display cleanup."
        case 142: videoMessage = "The High Performance connection ended after the desktop opened. Reconnect to start a new session."
        case 143: videoMessage = "Another connection is using a video port. Close the other connection and try again."
        case 144: videoMessage = "No video arrived. Wait for the Mac’s display to return before reconnecting."
        case 145: videoMessage = "SSH connected, but the direct Screen Sharing connection couldn’t open."
        case 146: videoMessage = "SSH connected, but High Performance setup didn’t finish."
        case 147: videoMessage = "Mac Companion couldn’t read the display layout sent by the Mac."
        case 148: videoMessage = "The Mac reported inconsistent display dimensions."
        case 149:
#if MACCOMPANION_DEVICE_TRIAL || targetEnvironment(simulator)
            videoMessage = DesktopDisplayFailure(rawValue: displayFailure)?.message ??
                "149 · The Mac’s display state didn’t match the requested session."
#else
            videoMessage = "The Mac’s display state didn’t match the requested session."
#endif
        case 150: videoMessage = "Mac Companion couldn’t confirm the Mac’s video settings."
        default: videoMessage = nil
        }
        if let videoMessage {
            let changing = stage == 123 || (131...141).contains(stage)
            let title = changing ? "Display change stopped (\(stage))" : stage == 142 ? "Screen Sharing disconnected" : "High Performance stopped"
            return .init(reason: stage == 142 ? .desktopDisconnected : .desktopUnavailable, title: title,
                         message: videoMessage, details: [.init(name: "Stage", value: String(stage))])
        }
#endif
        let reason = desktopReason(stage: stage, hadFrame: hadFrame)
        let message: String?
        switch stage {
        case 102 where !hadFrame: message = startupWait.explanation
        case 110: message = startupWait.explanation ?? "A verified SSH connection couldn’t be established. Enable Remote Login in System Settings → General → Sharing, and check the saved SSH port and network route."
        case 111: message = "The Mac didn’t accept this account and password for Remote Login. Check the login and allow this account in Remote Login settings."
        case 114: message = "SSH connected, but Screen Sharing wasn’t available through it. Enable Screen Sharing, check its saved port, and allow SSH forwarding on the Mac."
        case 115: message = "The SSH server trust couldn’t be read or saved. Unlock this iPhone and retry. The saved Mac is kept."
        case 116: message = "Your Mac is still using a virtual display."
        case 117: message = "Your Mac didn’t finish setting it up."
        case 118: message = "Your Mac didn’t provide the information needed to open this display."
        case 119: message = "The connection ended before the request to switch displays reached your Mac."
        case 120: message = "Your Mac switched displays, but the first image didn’t finish loading."
        case 121: message = "Try again to finish switching displays."
        case 122: message = "SSH connected, but the Screen Sharing key check didn’t finish. The connection stopped before sending your Screen Sharing login."
        case 103: message = "The desktop image couldn’t be decoded. Reconnect to request a fresh image. Your login and view settings are kept."
        case 9: message = "This desktop exceeds the supported size limit. Reduce the Mac’s shared desktop size before retrying."
        default: message = nil
        }
        let notice = DirectRecoveryNotice.make(reason, message: message,
            details: [.init(name: "Service", value: (stage == 10 || stage == 11 || (110...115).contains(stage)) ? "Remote Login (SSH)" : "Screen Sharing over SSH"), .init(name: "Port", value: String(port)), .init(name: "Stage", value: String(stage))])
        let title: String
        switch stage {
        case 116: title = "Mac screen isn’t ready"
        case 117: title = "Virtual display isn’t ready"
        case 118: title = "Display isn’t ready"
        case 119: title = "Connection lost before switching displays"
        case 120: title = "Virtual display image didn’t load"
        case 121: title = "Display switch interrupted"
        case 122: title = "Couldn’t verify Screen Sharing"
        default: return notice
        }
        return .init(reason: reason, title: title, message: notice.message, details: notice.details)
    }
    @objc static func desktopDetails(stage: Int, hadFrame: Bool, port: Int, startupWait: DesktopStartupWait = .unknown,
                                     snapshot: DesktopConnectionSnapshot? = nil) -> String {
        let notice = snapshot?.notice ?? desktopNotice(stage: stage, hadFrame: hadFrame, port: port, startupWait: startupWait)
        return ([notice.title, notice.message] + notice.details.map { "\($0.name): \($0.value)" }).joined(separator: "\n")
    }
    @objc static func desktop(stage: Int, hadFrame: Bool, port: Int, startupWait: DesktopStartupWait = .unknown, textInterrupted: Bool,
                              snapshot: DesktopConnectionSnapshot, copySummary: @escaping @MainActor () -> Bool,
                              retry: @escaping @MainActor @Sendable () -> Void,
                              edit: @escaping @MainActor @Sendable () -> Void,
                              verify: @escaping @MainActor @Sendable () -> Void) -> UIViewController {
        let modeFailure = (116...121).contains(stage)
        let original = snapshot.notice ?? desktopNotice(stage: stage, hadFrame: hadFrame, port: port, startupWait: startupWait)
        let notice = textInterrupted ? DirectRecoveryNotice(reason: original.reason, title: original.title,
            message: original.message + " Text may have been partially sent. Check your Mac before sending it again; input won’t be replayed.",
            severity: original.severity, details: original.details) : original
        let reason = notice.reason
        if !hadFrame {
            if modeFailure {
                let summary = DirectRecoveryNotice(reason: reason, title: notice.title, message: notice.message, severity: notice.severity)
                let controller = UIHostingController(rootView: DirectRecoveryCard(notice: summary, connectionSymbol: "display").directAppearance())
                controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
                return controller
            }
            let controller = UIHostingController(rootView: DirectConnectionNotice(notice: notice).directAppearance())
            controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
            return controller
        }
        let action: DirectRecoveryAction
        let symbol: String
        switch reason {
        case .loginRejected:
            action = .init(title: "Edit Login", perform: edit)
            symbol = "person.badge.key"
        case .serverChanged:
            action = .init(title: "How to Verify", perform: verify)
            symbol = "lock.shield"
        default:
            action = .init(title: modeFailure ? "Try Again" : "Reconnect", symbol: "arrow.clockwise", perform: retry)
            symbol = modeFailure ? "display" : "network.slash"
        }
        let controller = UIHostingController(rootView: DirectRecoveryCard(notice: notice,
            primary: action, connectionSymbol: symbol, desktopSnapshot: snapshot, copyDesktopSummary: copySummary).directAppearance())
        controller.sizingOptions = .intrinsicContentSize
        controller.view.backgroundColor = .clear
        return controller
    }
    @objc static func verificationGuide(macName: String) -> UIViewController {
        verificationGuide(macName: macName, presentedIdentity: nil, temporary: false)
    }
    static func verificationGuide(macName: String, presentedIdentity: TerminalSecretStore.HostIdentity?, temporary: Bool) -> UIViewController {
        let controller = UIHostingController(rootView: TerminalIdentityGuide(macName: macName, presentedIdentity: presentedIdentity, temporary: temporary).directAppearance())
        controller.modalPresentationStyle = .formSheet
        return controller
    }
    @objc static func interruptedText(done: @escaping @MainActor @Sendable () -> Void) -> UIViewController {
        let notice = DirectRecoveryNotice(reason: .inputPaused, title: "Check the sent text",
            message: "Sending text was interrupted. It may have been partially sent. Check your Mac before sending it again; input won’t be replayed.")
        let controller = UIHostingController(rootView: DirectRecoveryCard(notice: notice,
            primary: .init(title: "Continue", perform: done), secondary: nil).directAppearance())
        controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
        return controller
    }
    @objc static func macSaveFailed(loginRequested: Bool, done: @escaping @MainActor @Sendable () -> Void) -> UIViewController {
        let controller = UIHostingController(rootView: DirectRecoveryCard(notice: .macSaveFailed(loginRequested: loginRequested),
            primary: .init(title: "Continue", perform: done), secondary: nil).directAppearance())
        controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
        return controller
    }
    @objc static func savedLogin(connected: Bool, done: @escaping @MainActor @Sendable () -> Void) -> UIViewController {
        if !connected {
            let controller = UIHostingController(rootView: DirectConnectionNotice(notice: .make(.saveFailed,
                message: "The login wasn’t saved, so this connection wasn’t started. Your fields are kept. Review device storage, then retry.")).directAppearance())
            controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
            return controller
        }
        let controller = UIHostingController(rootView: DirectRecoveryCard(notice: .make(.saveFailed,
            message: connected ? "The desktop can still be used, but this login change wasn’t saved. Re-enter it next time if needed." : "The saved login couldn’t be updated, so this connection wasn’t started. Your fields are kept. Review the login and device storage, then retry."), primary: .init(title: connected ? "Continue" : "Review Login", perform: done)).directAppearance())
        controller.sizingOptions = .intrinsicContentSize; controller.view.backgroundColor = .clear
        return controller
    }
}
#endif

#endif
