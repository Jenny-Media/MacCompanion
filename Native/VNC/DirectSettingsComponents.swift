#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import LocalAuthentication
import SwiftUI

#if os(iOS)
/// Keep discovery's refresh environment inside the list. Presentations attached
/// by callers must not inherit a network scan as their own refresh action.
struct DirectMacDiscoveryList<Rows: View>: View {
    let refresh: @Sendable () async -> Void
    let rows: Rows
    init(refresh: @escaping @Sendable () async -> Void, @ViewBuilder content: () -> Rows) {
        self.refresh = refresh; rows = content()
    }
    var body: some View { List { rows }.refreshable(action: refresh) }
}

/// The list row owns every route, including native full-swipe actions. Each
/// route uses the same admission path supplied by the library, never a direct connect.
struct DirectMacLibraryRow: View {
    let mac: DirectMacRecordV1
    let reordering: Bool
    let canChooseFreeMac: Bool
    let open: (DirectMacLaunchAction) -> Void
    let browseFiles: () -> Void
    let edit: () -> Void
    let remove: () -> Void
    let chooseFreeMac: () -> Void
    @ScaledMetric(relativeTo: .title2) private var menuIconSize = 22
    @AppStorage private var desktopSize: Int
    @AppStorage private var displayShortcutData: Data?
    @AppStorage(VNCSessionPreferences.appShortcutsKey) private var appShortcutData: Data?

    init(mac: DirectMacRecordV1, reordering: Bool, canChooseFreeMac: Bool,
         open: @escaping (DirectMacLaunchAction) -> Void, browseFiles: @escaping () -> Void,
         edit: @escaping () -> Void, remove: @escaping () -> Void, chooseFreeMac: @escaping () -> Void) {
        self.mac = mac; self.reordering = reordering; self.canChooseFreeMac = canChooseFreeMac
        self.open = open; self.browseFiles = browseFiles; self.edit = edit
        self.remove = remove; self.chooseFreeMac = chooseFreeMac
        _desktopSize = AppStorage(wrappedValue: 2, VNCSessionPreferences.desktopSizeKey(mac.id))
        _displayShortcutData = AppStorage(VNCSessionPreferences.displayShortcutsKey(mac.id))
    }
    private var shortcuts: DirectMacShortcuts {
        VNCSessionPreferences.displayShortcuts(from: displayShortcutData).customization(for: mac)
            ?? VNCSessionPreferences.appShortcuts(from: appShortcutData)
    }
    private var displayMode: String { desktopSize == 0 ? "Mirror Mac Screen" : "Virtual Display" }
    var body: some View {
        let actions = shortcuts
        let tapAction = actions.tap
        HStack(spacing: 12) {
            Button { open(tapAction) } label: {
                DirectMacListRowLabel(mac: mac, connectionSummary: tapAction == .desktop ? displayMode : tapAction.title,
                                      tapAction: tapAction)
            }
                .buttonStyle(.plain).disabled(reordering)
                .accessibilityLabel("Connect to " + mac.name + " using " + tapAction.title)
                .accessibilityValue(tapAction == .desktop ? displayMode : "")
                .accessibilityHint(mac.family.title)
                .accessibilityIdentifier("mac-connect-" + mac.id.uuidString)
            if !reordering {
                Menu {
                    Section("Connect") {
                        ForEach([DirectMacLaunchAction.mirror, .virtual, .terminal, .trackpad]) { action in
                            Button(action.title, systemImage: action.symbol) { open(action) }
                        }
                    }
                    Button("Browse Files", systemImage: "folder", action: browseFiles)
                    Section("Manage Mac") {
                        Button("Mac Settings", systemImage: "gearshape", action: edit)
                        if canChooseFreeMac { Button("Use as My Free Mac", action: chooseFreeMac) }
                        Button("Remove Mac", systemImage: "trash", role: .destructive, action: remove)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: min(menuIconSize, 32))).frame(width: 44, height: 44)
                }.accessibilityLabel("Manage " + mac.name)
                    .accessibilityIdentifier("mac-manage-" + mac.id.uuidString)
            }
        }.padding(.vertical, 4)
            .macSwipeActions(reordering ? nil : actions.left, edge: .trailing,
                             id: "mac-swipe-left-" + mac.id.uuidString, perform: open)
            .macSwipeActions(reordering ? nil : actions.right, edge: .leading,
                             id: "mac-swipe-right-" + mac.id.uuidString, perform: open)
    }
}

/// All desktop pickers and the rotation shortcut use the same preset labels and symbols.
@MainActor @objcMembers final class DirectDesktopSizeOption: NSObject {
    let preset: Int
    let title: String
    let symbol: String

    private init(_ preset: Int, _ title: String, _ symbol: String) {
        self.preset = preset
        self.title = title
        self.symbol = symbol
    }

    @objc(optionForPreset:) static func option(for preset: Int) -> DirectDesktopSizeOption? {
        options.first { $0.preset == preset }
    }

    static let options: [DirectDesktopSizeOption] = {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        var options = [
            DirectDesktopSizeOption(Int(CompanionVNCDesktopLargerText), "Larger Text", "textformat.size.larger"),
            DirectDesktopSizeOption(Int(CompanionVNCDesktopBalanced), "Balanced", "display"),
            DirectDesktopSizeOption(Int(CompanionVNCDesktopMoreSpace), "More Space", "arrow.up.left.and.arrow.down.right"),
            DirectDesktopSizeOption(Int(CompanionVNCDesktopMatchDevice), "Device Landscape", phone ? "iphone.landscape" : "ipad.landscape")
        ]
        if phone {
            options.append(DirectDesktopSizeOption(Int(CompanionVNCDesktopPortrait), "Device Portrait", "iphone"))
        }
        return options
    }()
}

/// Both editors show a pending device size without replacing the last working size.
struct DirectDesktopDisplayDraft: Equatable {
    let macID: UUID?
    var selection: Int
    var virtualSize: Int

    @MainActor init(macID: UUID?) {
        self.macID = macID
        let saved = macID.map { VNCSessionPreferences.desktopSize($0) } ?? Int(CompanionVNCDesktopBalanced)
        let pending = macID.flatMap { VNCSessionPreferences.requestedDeviceDesktopSize($0) }
        selection = saved == 0 ? 0 : pending ?? saved
        virtualSize = pending ?? macID.map { VNCSessionPreferences.virtualDesktopSize($0) } ?? Int(CompanionVNCDesktopBalanced)
    }
}

/// A draft binding keeps Cancel independent from the saved per-Mac preference.
struct DirectDesktopDisplaySection: View {
    @Binding var selection: Int
    @Binding var virtualSize: Int
    @State private var previousVirtualSelection: Int?
    var body: some View {
        Section {
            choice("Virtual Display", detail: "A desktop sized for remote use.", symbol: "display", selected: selection != 0) {
                if selection == 0 { selection = previousVirtualSelection ?? virtualSize }
            }
            if selection != 0 {
                Picker("Desktop Size", selection: Binding(get: { selection }, set: { size in
                    virtualSize = size
                    if selection != 0 { selection = size }
                })) {
                    ForEach(DirectDesktopSizeOption.options, id: \.preset) { option in
                        Label(option.title, systemImage: option.symbol).tag(option.preset)
                    }
                }
                .pickerStyle(.menu)
                .padding(.leading, 40)
                .accessibilityValue(Text(DirectDesktopSizeOption.option(for: selection)?.title ?? "Choose"))
                .accessibilityIdentifier("mac-desktop-size")
            }
            choice("Mirror Mac Screen", detail: "Use the Mac’s screen resolution and layout.", symbol: "display.2", selected: selection == 0) {
                if selection != 0 { previousVirtualSelection = selection; selection = 0 }
            }
        } header: { Text("Screen Sharing Display") }
        footer: {
            Text(selection == 0
                 ? "The Mac’s screen stays visible. Large displays may use more data."
                 : "Recommended. The Mac’s screen may go dark while connected. Rotating this device or opening the keyboard won’t resize the desktop.")
        }
    }
    private func choice(_ title: String, detail: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 28).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.accentColor : .secondary)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(selectionID(title))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func selectionID(_ title: String) -> String { title == "Virtual Display" ? "mac-display-virtual" : "mac-display-mirror" }
}

/// Keep each destination's identity consistent in settings, practice and My Macs.
extension DirectMacConnection {
    var shortcutColor: Color {
        switch self { case .desktop: .blue; case .terminal: .purple; case .trackpad: .teal }
    }
}

private extension DirectMacLaunchAction {
    var shortcutColor: Color { fallback.connection?.shortcutColor ?? .secondary }
}

private extension View {
    // SwiftUI gives the first button the full swipe on either edge.
    func macSwipeActions(_ actions: DirectMacSwipeShortcuts?, edge: HorizontalEdge, id: String,
                         perform: @escaping (DirectMacLaunchAction) -> Void) -> some View {
        swipeActions(edge: edge, allowsFullSwipe: true) {
            if let actions, actions.first != .disabled {
                Button(actions.first.title, systemImage: actions.first.symbol) { perform(actions.first) }
                    .tint(actions.first.shortcutColor).accessibilityIdentifier(id)
                if let second = actions.second {
                    Button(second.title, systemImage: second.symbol) { perform(second) }
                        .tint(second.shortcutColor).accessibilityIdentifier(id + "-second")
                }
            }
        }
    }
}

/// All three mappings are edited together; changes remain the editor's draft
/// until Save. Practice has no connection callback or library/session reference.
struct DirectMacShortcutsSection: View {
    let inherits: Bool
    let open: () -> Void
    var body: some View {
        Section {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: "hand.tap").foregroundStyle(.tint).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tap & Swipe Shortcuts").foregroundStyle(Color.primary)
                        Text(inherits ? "Using App Defaults" : "Custom for This Mac")
                            .font(.subheadline).foregroundStyle(Color.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary.opacity(0.5)).accessibilityHidden(true)
                }.padding(.vertical, 4)
            }.accessibilityIdentifier("mac-shortcuts-open")
        } header: { Text("My Macs Shortcuts") }
    }
}

private enum DirectMacShortcutGesture: String, CaseIterable, Identifiable {
    case tap, left, right
    var id: String { rawValue }
    var title: String { switch self { case .tap: "Open on Tap"; case .left: "Swipe Left"; case .right: "Swipe Right" } }
    var symbol: String { switch self { case .tap: "hand.tap"; case .left: "arrow.left"; case .right: "arrow.right" } }
    var identifier: String { switch self { case .tap: "mac-open-on-tap"; case .left: "mac-swipe-left"; case .right: "mac-swipe-right" } }
}

/// This draft never writes into the saved Mac library. An explicit reset only
/// changes which Macs follow the defaults on this device.
struct DirectAppShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let library: DirectMacLibraryV1?
    @State private var draft = VNCSessionPreferences.appShortcuts
    @State private var confirmReset = false

    private var customized: [DirectMacRecordV1] {
        guard let library, library.readable else { return [] }
        return library.macs.filter { VNCSessionPreferences.customShortcuts($0) != nil }
    }

    var body: some View {
        NavigationStack {
            List {
                DirectShortcutEditor(macName: "Example Mac", family: .unknown, choices: $draft, scope: .app)
                if !customized.isEmpty {
                    Section {
                        Button("Reset All Macs to App Defaults", role: .destructive) { confirmReset = true }
                            .accessibilityIdentifier("mac-shortcuts-reset-all")
                    } footer: {
                        Text("This removes custom tap and swipe shortcuts on this device only.")
                    }
                }
            }
            .navigationTitle("My Macs Shortcuts").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.accessibilityIdentifier("mac-defaults-save")
                }
            }
            .alert("Use App Defaults for All Macs?", isPresented: $confirmReset) {
                Button("Save and Reset All", role: .destructive) {
                    VNCSessionPreferences.useAppShortcuts(for: customized)
                    save()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save these defaults and replace custom shortcuts for every Mac on this device. Each Mac keeps its display settings.")
            }
        }
    }

    private func save() {
        VNCSessionPreferences.appShortcuts = draft
        dismiss()
    }
}

struct DirectMacShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let macName: String
    let family: DirectMacFamily
    @Binding var custom: DirectMacShortcuts?
    @AppStorage(VNCSessionPreferences.appShortcutsKey) private var appShortcutData: Data?
    @State private var editingDefaults = false

    private var defaults: DirectMacShortcuts { VNCSessionPreferences.appShortcuts(from: appShortcutData) }
    private var followsDefaults: Binding<Bool> {
        Binding(get: { custom == nil }, set: { custom = $0 ? nil : defaults })
    }
    // SwiftUI can read a disappearing menu's binding during the toggle animation.
    // Keep that read valid and ignore late writes after inheritance resumes.
    private var choices: Binding<DirectMacShortcuts> {
        Binding(get: { custom ?? defaults }, set: { if custom != nil { custom = $0 } })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Use App Defaults", isOn: followsDefaults)
                        .accessibilityIdentifier("mac-use-app-defaults")
                    if custom == nil {
                        Button("Edit App Defaults") { editingDefaults = true }
                            .accessibilityIdentifier("mac-edit-app-defaults")
                    }
                }
                DirectShortcutEditor(macName: macName, family: family, choices: choices,
                                     scope: custom == nil ? .inherited : .mac)
            }
            .navigationTitle("My Macs Shortcuts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("mac-shortcut-done")
            } }
            .sheet(isPresented: $editingDefaults) { DirectAppShortcutsSheet(library: nil) }
        }
    }
}

private struct DirectShortcutEditor: View {
    enum Scope { case app, mac, inherited }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let macName: String
    let family: DirectMacFamily
    @Binding var choices: DirectMacShortcuts
    let scope: Scope
    private var tap: DirectMacLaunchAction { choices.tap }
    private var swipeLeft: DirectMacSwipeShortcuts { choices.left }
    private var swipeRight: DirectMacSwipeShortcuts { choices.right }
    @State private var tried: (gesture: DirectMacShortcutGesture, action: DirectMacLaunchAction)?
    @State private var highlighted: DirectMacShortcutGesture?
    @State private var attempt = 0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 24.0
    private var name: String { macName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "This Mac" : macName }
    private func action(_ gesture: DirectMacShortcutGesture) -> DirectMacLaunchAction {
        switch gesture { case .tap: tap; case .left: swipeLeft.first; case .right: swipeRight.first }
    }
    private func second(_ gesture: DirectMacShortcutGesture) -> DirectMacLaunchAction? {
        switch gesture { case .tap: nil; case .left: swipeLeft.second; case .right: swipeRight.second }
    }
    private func choose(_ value: DirectMacLaunchAction, for gesture: DirectMacShortcutGesture, asSecond: Bool = false) {
        guard value != (asSecond ? second(gesture) : action(gesture)) else { return }
        switch gesture {
        case .tap: choices.tap = value
        case .left: choices.left = asSecond ? .init(swipeLeft.first, second: value) : swipeLeft.choosingFirst(value)
        case .right: choices.right = asSecond ? .init(swipeRight.first, second: value) : swipeRight.choosingFirst(value)
        }
        CompanionVNCPlayInterfaceFeedback("selection")
    }
    private func practice(_ gesture: DirectMacShortcutGesture, _ choice: DirectMacLaunchAction) {
        guard choice != .disabled else { return }
        tried = (gesture, choice); highlighted = gesture; attempt += 1
        CompanionVNCPlayInterfaceFeedback("open")
        UIAccessibility.post(notification: .announcement, argument: result)
    }
    private var result: String {
        guard let tried else { return "Tap or swipe this row to try your shortcuts." }
        return tried.gesture.title + " → " + tried.action.title
    }
    private var previewID: [DirectMacLaunchAction?] {
        [tap, swipeLeft.first, swipeLeft.second, swipeRight.first, swipeRight.second]
    }

    private var previewRow: some View {
        Button { practice(.tap, tap) } label: {
            HStack(spacing: 12) {
                Image(systemName: family.symbol).font(.title2).foregroundStyle(.blue).accessibilityHidden(true)
                Text(name).fontWeight(.semibold).foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
            }.padding(.vertical, 12).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(name + ", gesture preview")
            .accessibilityHint("Tap to preview " + tap.title + ". Swipe actions preview your other shortcuts without connecting.")
            .accessibilityIdentifier("mac-swipe-preview")
            .accessibilityActions {
                previews(.left, swipeLeft)
                previews(.right, swipeRight)
            }
            .macSwipeActions(swipeLeft, edge: .trailing, id: "mac-preview-left") { practice(.left, $0) }
            .macSwipeActions(swipeRight, edge: .leading, id: "mac-preview-right") { practice(.right, $0) }
            // A changed assignment closes any revealed old action.
            .id(previewID)
    }

    var body: some View {
        Section {
            previewRow
        } header: { Text("Try It Here") } footer: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: tried?.gesture.symbol ?? "hand.draw").accessibilityHidden(true)
                    Text(result).accessibilityIdentifier("mac-preview-status")
                }.foregroundStyle(tried?.action.shortcutColor ?? .secondary)
                Text("Preview only. Swipe partway to choose, or swipe fully to run the first shortcut.")
            }
        }
        .onChange(of: choices) { _, _ in tried = nil; highlighted = nil }
        .task(id: attempt) {
            guard highlighted != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { highlighted = nil }
        }
        Section {
            ForEach(DirectMacShortcutGesture.allCases) { gesture in
                if scope == .inherited {
                    LabeledContent {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(action(gesture).title)
                            if let other = second(gesture) { Text(other.title).font(.subheadline) }
                        }
                    } label: { Label(gesture.title, systemImage: gesture.symbol) }
                    .listRowBackground(background(gesture, choice: action(gesture)))
                } else {
                    shortcut(gesture)
                        .listRowBackground(background(gesture, choice: action(gesture)))
                    if gesture != .tap, action(gesture) != .disabled {
                        secondShortcut(gesture)
                            .listRowBackground(background(gesture, choice: second(gesture)))
                    }
                }
            }
        } header: {
            Text(scope == .mac ? "Open This Mac With" : "App Defaults")
        } footer: {
            switch scope {
            case .app: Text("Applies to new Macs and Macs using app defaults on this device. Screen Sharing uses each Mac’s own display setting.")
            case .mac: Text("Save in Mac Settings to keep these shortcuts. Second shortcuts and specific display modes stay on this device.")
            case .inherited: Text("Turn off Use App Defaults to customize this Mac. Save in Mac Settings to keep your choice.")
            }
        }
    }

    private func background(_ gesture: DirectMacShortcutGesture, choice: DirectMacLaunchAction?) -> Color {
        if let choice, highlighted == gesture, tried?.action == choice { return choice.shortcutColor.opacity(0.12) }
        return Color(uiColor: .secondarySystemGroupedBackground)
    }

    @ViewBuilder private func previews(_ gesture: DirectMacShortcutGesture, _ actions: DirectMacSwipeShortcuts) -> some View {
        if actions.first != .disabled {
            Button("Preview \(gesture.title), \(actions.first.title)") { practice(gesture, actions.first) }
        }
        if let second = actions.second {
            Button("Preview \(gesture.title), \(second.title)") { practice(gesture, second) }
        }
    }

    private func secondShortcut(_ gesture: DirectMacShortcutGesture) -> some View {
        let selected = second(gesture)
        return Menu {
            ForEach(DirectMacLaunchAction.allCases.filter { $0 != .disabled && $0 != action(gesture) }) { value in
                Button { choose(value, for: gesture, asSecond: true) } label: {
                    Label(value.title, systemImage: selected == value ? "checkmark" : value.symbol)
                }.accessibilityIdentifier("mac-shortcut-option-" + value.rawValue)
            }
            if selected != nil {
                Divider()
                Button("Remove Second Shortcut", systemImage: "minus.circle") {
                    choose(.disabled, for: gesture, asSecond: true)
                }.accessibilityIdentifier("mac-shortcut-remove-second")
            }
        } label: {
            HStack(spacing: 12) {
                if let selected {
                    Label(selected.title, systemImage: selected.symbol).foregroundStyle(selected.shortcutColor)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Label("Add Second Shortcut", systemImage: "plus.circle")
                }
            }.font(.subheadline).padding(.leading, iconWidth + 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(gesture.title + ", second shortcut")
        .accessibilityValue(selected?.title ?? "None")
        .accessibilityIdentifier(gesture.identifier + "-second")
    }

    private func shortcut(_ gesture: DirectMacShortcutGesture) -> some View {
        Menu {
            ForEach(DirectMacLaunchAction.allCases.filter { gesture != .tap || $0 != .disabled }) { value in
                Button { choose(value, for: gesture) } label: {
                    Label(value.title, systemImage: action(gesture) == value ? "checkmark" : value.symbol)
                }.accessibilityIdentifier("mac-shortcut-option-" + value.rawValue)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: gesture.symbol).frame(width: iconWidth).foregroundStyle(Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(gesture.title).foregroundStyle(Color.primary)
                    Label(action(gesture).title, systemImage: action(gesture).symbol)
                        .font(.subheadline).foregroundStyle(action(gesture).shortcutColor)
                }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.secondary.opacity(0.5)).accessibilityHidden(true)
            }.padding(.vertical, 4)
        }.accessibilityLabel(gesture.title).accessibilityValue(action(gesture).title).accessibilityIdentifier(gesture.identifier)
    }
}

#endif

/// Port fields reserve only the space needed for five digits, leaving labels free to wrap.
struct DirectServicePortField: View {
    let title: String
    let defaultPort: String
    @Binding var value: String
    let identifier: String
    @ScaledMetric(relativeTo: .body) private var fieldWidth = 80.0
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            TextField(defaultPort, text: $value)
                .multilineTextAlignment(.trailing).frame(width: fieldWidth)
                .accessibilityLabel(title + " Port").accessibilityIdentifier(identifier)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
        }
    }
}

/// An intrinsic-height stack avoids a Form disclosure distributing spare height between rows.
struct DirectMacDetailsContent: View {
    let name: String?
    let model: String?
    let scanning: Bool
    let unavailable: Bool
    let refresh: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconWidth = 26.0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let name {
                HStack(alignment: .firstTextBaseline) {
                    Text("Detected Name")
                    Spacer(minLength: 12)
                    Text(name).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                Divider()
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Mac Type")
                Spacer(minLength: 12)
                Image(systemName: DirectMacFamily.detect(model).symbol).frame(width: iconWidth).foregroundStyle(.tint).accessibilityHidden(true)
                Text(model == nil ? "Not detected" : DirectMacFamily.detect(model).title)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button("Refresh Details", systemImage: "arrow.clockwise", action: refresh)
                .disabled(scanning).accessibilityIdentifier("mac-refresh-details")
            if scanning { ProgressView("Looking for Mac details…") }
            if unavailable { Text("Allow Local Network access in Settings to refresh.").font(.footnote).foregroundStyle(.secondary) }
        }.padding(.vertical, 8).fixedSize(horizontal: false, vertical: true)
    }
}

enum DirectUnlockMethod: Equatable, Sendable {
    case faceID, touchID, passcode, unavailable
    static func current(context: LAContext = LAContext()) -> Self {
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) ? .passcode : .unavailable
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .passcode
        }
    }
    static func available() async -> Self {
        // Capability discovery is presentation work, not authentication
        // preflight. Keep LocalAuthentication's synchronous IPC off the UI actor.
        await Task.detached(priority: .userInitiated) { current() }.value
    }
    var symbol: String { switch self { case .faceID: "faceid"; case .touchID: "touchid"; case .passcode, .unavailable: "lock.fill" } }
    var buttonTitle: String { switch self { case .faceID: "Unlock with Face ID"; case .touchID: "Unlock with Touch ID"; case .passcode, .unavailable: "Unlock" } }
    var returningDescription: String {
        switch self {
        case .faceID: "Use Face ID or your device passcode when you return."
        case .touchID: "Use Touch ID or your device passcode when you return."
        case .passcode: "Enter your device passcode when you return."
        case .unavailable: "Set up a device passcode to use app unlock."
        }
    }
}

struct DirectAppUnlockSection: View {
    @State private var lock: DirectAppLockV1
    @State private var method = DirectUnlockMethod.passcode
    @Environment(\.scenePhase) private var scenePhase
    init(lock: DirectAppLockV1 = .shared) { _lock = State(initialValue: lock) }
    var body: some View {
        Section {
            Toggle("Require Unlock", isOn: Binding(get: { lock.enabled }, set: { lock.setEnabled($0) }))
                .accessibilityIdentifier("app-lock-toggle")
            #if os(iOS)
            if lock.enabled {
                Picker("Lock After", selection: Binding(get: { lock.graceSeconds }, set: { lock.setGraceSeconds($0) })) {
                    Text("Immediately").tag(0)
                    Text("30 seconds").tag(30)
                }.accessibilityIdentifier("app-lock-delay")
            }
            #endif
            if lock.message.contains("before enabling") { Text(lock.message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("App Unlock") } footer: {
            #if os(iOS)
            Text(lock.graceSeconds == 0 ? method.returningDescription : "Short returns can reuse your recent unlock. Content stays covered while away; protected-data loss requires a new unlock.")
            #else
            Text("Unlock again after screen sleep or locking your Mac.")
            #endif
        }.task(id: scenePhase) {
            let refreshed = await DirectUnlockMethod.available()
            guard !Task.isCancelled else { return }
            method = refreshed
        }
    }
}

/// Shared informational layout. Bullets are content, never disguised buttons.
struct DirectInformationGroup: View {
    let title: String
    let symbol: String
    let items: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(item).fixedSize(horizontal: false, vertical: true)
                }.font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }
}
#endif

#if os(iOS)
struct DirectGestureGuide: View {
    var body: some View {
        Form {
            Section("Screen Sharing") {
                DirectGuidanceRow(title: "Move the pointer", detail: "Pointer: tap where you want to click. Trackpad: slide to move.", symbol: "cursorarrow")
                DirectGuidanceRow(title: "Click and drag", detail: "Tap to click. Hold and move to drag. Two-finger tap to right-click.", symbol: "hand.tap")
                DirectGuidanceRow(title: "Scroll", detail: "In Trackpad, scroll with two fingers.", symbol: "arrow.up.arrow.down")
                DirectGuidanceRow(title: "Zoom", detail: "Pinch the desktop image. Two-finger double-tap to zoom in or fit.", symbol: "plus.magnifyingglass")
                DirectGuidanceRow(title: "Pan the zoomed view", detail: "Use two fingers in Pointer or three in Trackpad.", symbol: "hand.draw")
            }
            Section("Trackpad & Keyboard Only") {
                DirectGuidanceRow(title: "Move, click and drag", detail: "Slide to move. Tap to click. Hold and move to drag.", symbol: "cursorarrow.motionlines")
                DirectGuidanceRow(title: "Two-finger gestures", detail: "Tap to right-click. Slide to scroll.", symbol: "hand.draw")
                DirectGuidanceRow(title: "Zoom Mac apps", detail: "On supported connections, pinch at the cursor.", symbol: "plus.magnifyingglass")
            }
            Section("Session Controls") {
                DirectGuidanceRow(title: "Open controls", detail: "Tap More. Or hold, slide to an action and release. Slide away to cancel.", symbol: "ellipsis.circle")
                DirectGuidanceRow(title: "Customize", detail: "Arrange quick actions in Customize. Change input in App Settings → Controls.", symbol: "slider.horizontal.3")
            }
        }.navigationTitle("Gesture Guide").navigationBarTitleDisplayMode(.inline)
    }
}
#endif
