#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Security
import SwiftUI

enum DirectControlMode: String, CaseIterable, Identifiable, Sendable {
    case desktop, terminal, trackpad
    var id: String { rawValue }
    var title: String { switch self { case .desktop: "Screen Sharing"; case .terminal: "Terminal"; case .trackpad: "Trackpad & Keyboard" } }
    // Stable local Keychain accounts; these are control profiles, never Mac IDs.
    var profileID: UUID { UUID(uuidString: "C063A810-0710-4000-8000-00000000000" + (self == .desktop ? "1" : self == .terminal ? "2" : "3"))! }
    var legacyDefaults: [VNCQuickAction] {
        switch self {
        case .desktop: VNCQuickAction.legacyDefaults
        case .trackpad: [.init(title: "Right Click", kind: .rightClick), .init(title: "Return", kind: .returnKey)]
        case .terminal: [.init(title: "Paste", kind: .paste), .init(title: "Interrupt · Ctrl-C", kind: .interrupt)]
        }
    }
    var defaults: [VNCQuickAction] {
        #if os(iOS)
        if self == .desktop {
            [VNCQuickAction.composeText, .init(title: "Copy Text", kind: .copyText), .init(title: "Right Click", kind: .rightClick)]
        } else { [VNCQuickAction.composeText] + legacyDefaults }
        #else
        legacyDefaults
        #endif
    }
    func upgradingUntouchedDefaults(_ saved: [VNCQuickAction]) -> [VNCQuickAction] {
        #if os(iOS)
        // Ignore generated UUIDs, but retain any user choice including title,
        // disabled state, order, shortcut and snippet data. Do not write on read.
        let legacy = legacyDefaults
        func matches(_ expected: [VNCQuickAction]) -> Bool {
            saved.count == expected.count && zip(saved, expected).allSatisfy { a, b in
                a.title == b.title && a.kind == b.kind && a.enabled == b.enabled &&
                a.key == b.key && a.modifiers == b.modifiers && a.text == b.text
            }
        }
        if self == .desktop && (matches(legacy) || matches([VNCQuickAction.composeText] + legacy)) {
            let retained = saved.filter { [.composeText, .copyText, .rightClick].contains($0.kind) }
            return retained.first?.kind == .composeText ? retained : [VNCQuickAction.composeText] + retained
        }
        if matches(legacy) { return [VNCQuickAction.composeText] + saved }
        #endif
        return saved
    }
    var builtIns: [VNCQuickAction] {
        defaults + (self == .desktop ? legacyDefaults.filter { action in !defaults.contains { $0.kind == action.kind } } : [])
            + [.init(title: "Escape", kind: .escape), .init(title: "Tab", kind: .tab)]
            + (self == .trackpad ? [] : [.init(title: "Return", kind: .returnKey)])
    }
}

struct VNCQuickAction: Codable, Identifiable, Equatable, Sendable {
    static var composeText: Self { .init(id: UUID(uuidString: "C063A810-0710-4000-9000-000000000004")!, title: "Compose Text", kind: .composeText) }
    static let maximumCount = 15
    static let maximumCustomCount = 12
    enum Kind: String, Codable, CaseIterable, Sendable { case mode, fit, copyText, composeText, rightClick, shortcut, text, paste, interrupt, escape, tab, returnKey }
    var id: UUID = UUID()
    var title: String
    var kind: Kind
    var enabled = true
    var key: UInt32 = 0
    var modifiers: [UInt32] = []
    var text = ""
    var isCustom: Bool { kind == .shortcut || kind == .text }
    var displayTitle: String {
        // Preserve the original stored title for legacy default matching.
        if kind == .mode && title == "Mouse Mode" { return "Pointer Mode" }
        return kind == .fit ? "Fit to Window" : title
    }
    static func canAddCustom(to actions: [Self]) -> Bool {
        actions.count < maximumCount && actions.filter(\.isCustom).count < maximumCustomCount
    }
    static var defaults: [Self] {
        DirectControlMode.desktop.defaults
    }
    static var legacyDefaults: [Self] {
        var actions = [Self(title: "Mouse Mode", kind: .mode)]
        #if os(iOS)
        actions.append(.init(title: "Copy Text", kind: .copyText))
        #endif
        return actions + [.init(title: "Fit to Window", kind: .fit), .init(title: "Right Click", kind: .rightClick)]
    }
    var valid: Bool {
        let allowed: Set<UInt32> = [0xffe1, 0xffe3, 0xffe9, 0xffeb]
        let keyValid = (0x20...0x7e).contains(key) || [UInt32(0xff1b), 0xff09, 0xff0d, 0xff08, 0xffff, 0xff51, 0xff52, 0xff53, 0xff54].contains(key)
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 40
            && modifiers.count <= 4 && Set(modifiers).count == modifiers.count && Set(modifiers).isSubset(of: allowed)
            && text.unicodeScalars.count <= 256 && !text.unicodeScalars.contains(where: { $0.value == 0 })
            && (kind != .shortcut || keyValid) && (kind != .text || !text.isEmpty)
    }
    func compatible(with mode: DirectControlMode) -> Bool {
        #if !os(iOS)
        if kind == .composeText { return false }
        #endif
        #if os(macOS)
        if kind == .copyText { return false }
        #endif
        #if !os(iOS)
        if mode == .terminal && modifiers.contains(0xffeb) { return false }
        #endif
        if mode == .terminal { return ![.mode, .fit, .copyText, .rightClick].contains(kind) && (kind != .text || !text.contains("\u{1b}")) }
        return ![.paste, .interrupt].contains(kind) && (mode != .trackpad || ![.mode, .fit, .copyText].contains(kind))
    }
    var symbol: String {
        switch kind {
        case .mode: "cursorarrow.motionlines"; case .fit: "arrow.down.right.and.arrow.up.left"
        case .copyText: "text.viewfinder"
        case .composeText: "square.and.pencil"
        case .rightClick: "cursorarrow.click"; case .shortcut: "keyboard"; case .text: "text.quote"
        case .paste: "document.on.clipboard"; case .interrupt: "stop.circle"
        case .escape: "escape"; case .tab: "arrow.right.to.line"; case .returnKey: "return"
        }
    }
    var native: [String: Any] { ["id": id.uuidString, "title": displayTitle, "kind": kind.rawValue, "symbol": symbol, "key": key, "modifiers": modifiers, "text": text, "enabled": enabled] }
}

@MainActor enum VNCSessionPreferences {
    static let actionsChanged = Notification.Name("DirectControlActionsChanged")
    static let scrollSpeedChanged = Notification.Name("DirectScrollSpeedChanged")
    static let scrollSpeedKey = "direct-controls-scroll-speed"
    static let trackpadFeedbackChanged = Notification.Name("DirectTrackpadFeedbackChanged")
    static let touchPointsKey = "direct-controls-trackpad-touch-points"
    static let trackpadHapticsKey = "direct-controls-trackpad-haptics"
    static var showsTouchPoints: Bool { UserDefaults.standard.object(forKey: touchPointsKey) as? Bool ?? true }
    static var trackpadHaptics: Bool { UserDefaults.standard.object(forKey: trackpadHapticsKey) as? Bool ?? true }
    static func setTrackpadFeedback(showsTouchPoints: Bool, haptics: Bool) {
        UserDefaults.standard.set(showsTouchPoints, forKey: touchPointsKey)
        UserDefaults.standard.set(haptics, forKey: trackpadHapticsKey)
        NotificationCenter.default.post(name: trackpadFeedbackChanged, object: nil)
    }
    static let scrollSpeedRange = 0.25...4.0
    static var scrollSpeed: Double {
        let value = UserDefaults.standard.object(forKey: scrollSpeedKey) as? Double ?? 1
        return value.isFinite ? min(scrollSpeedRange.upperBound, max(scrollSpeedRange.lowerBound, value)) : 1
    }
    static func setScrollSpeed(_ value: Double) {
        guard value.isFinite else { return }
        UserDefaults.standard.set(min(scrollSpeedRange.upperBound, max(scrollSpeedRange.lowerBound, value)), forKey: scrollSpeedKey)
        NotificationCenter.default.post(name: scrollSpeedChanged, object: nil)
    }
    private static func changed(_ id: UUID) { NotificationCenter.default.post(name: DirectCloudSyncV1.preferenceChanged, object: id) }
    private static func prefix(_ id: UUID) -> String { "direct-session-\(id.uuidString.lowercased())-" }
    static func speed(_ id: UUID) -> Double {
        let value = UserDefaults.standard.object(forKey: prefix(id) + "speed") as? Double ?? 1.5
        return value.isFinite ? min(3, max(0.5, value)) : 1.5
    }
    static func setSpeed(_ value: Double, mac id: UUID) {
        guard value.isFinite else { return }
        let speed = min(3, max(0.5, value))
        guard speed != self.speed(id) else { return }
        UserDefaults.standard.set(speed, forKey: prefix(id) + "speed"); changed(id)
    }
    static func precisionAndReach(_ id: UUID) -> Bool { UserDefaults.standard.bool(forKey: prefix(id) + "precision-and-reach") }
    static func setPrecisionAndReach(_ value: Bool, mac id: UUID) {
        UserDefaults.standard.set(value, forKey: prefix(id) + "precision-and-reach")
    }
    static func display(_ id: UUID) -> NSNumber? { UserDefaults.standard.object(forKey: prefix(id) + "display") as? NSNumber }
    static func setDisplay(_ value: NSNumber?, mac id: UUID) {
        guard value?.uint32Value != display(id)?.uint32Value else { return }
        UserDefaults.standard.set(value, forKey: prefix(id) + "display"); changed(id)
    }
    // Device-local mode: zero mirrors the Mac, positive values select a virtual size.
    static func desktopSizeKey(_ id: UUID) -> String { prefix(id) + "desktop-size" }
    private static let virtualDesktopSizes: ClosedRange<Int> = {
        #if os(iOS)
        1...5
        #else
        1...3
        #endif
    }()
    static func desktopSize(_ id: UUID) -> Int {
        guard let value = UserDefaults.standard.object(forKey: desktopSizeKey(id)) as? Int,
              value == 0 || virtualDesktopSizes.contains(value) else { return 2 }
        return value
    }
    static func setDesktopSize(_ value: Int, mac id: UUID) {
        guard value == 0 || virtualDesktopSizes.contains(value) else { return }
        #if os(iOS)
        let rememberedSize = value == 0 ? virtualDesktopSize(id) : value
        setVirtualDesktopSize(rememberedSize, mac: id)
        #endif
        UserDefaults.standard.set(value, forKey: desktopSizeKey(id))
    }
    #if os(iOS)
    private static func setRequestedDeviceDesktopSize(_ value: Int?, mac id: UUID) {
        UserDefaults.standard.set(value, forKey: prefix(id) + "requested-device-desktop-size")
    }
    static func virtualDesktopSize(_ id: UUID) -> Int {
        if let saved = UserDefaults.standard.object(forKey: prefix(id) + "virtual-desktop-size") as? Int,
           virtualDesktopSizes.contains(saved) { return saved }
        let legacy = desktopSize(id)
        return legacy == 0 ? 2 : legacy
    }
    static func setVirtualDesktopSize(_ value: Int?, mac id: UUID) {
        if let value, !virtualDesktopSizes.contains(value) { return }
        UserDefaults.standard.set(value, forKey: prefix(id) + "virtual-desktop-size")
    }
    static func requestedDeviceDesktopSize(_ id: UUID) -> Int? {
        let value = UserDefaults.standard.integer(forKey: prefix(id) + "requested-device-desktop-size")
        return (4...5).contains(value) ? value : nil
    }
    static func saveEditedDesktopSize(_ selection: Int, virtualSize: Int, mac id: UUID) {
        let workingVirtualSize = virtualDesktopSize(id)
        let previous = desktopSize(id)
        let changesVirtualDefault = previous != 0 && selection == virtualSize && selection != previous
        let needsVerification = virtualSize != workingVirtualSize || changesVirtualDefault
            || requestedDeviceDesktopSize(id) == virtualSize
        let requested = (4...5).contains(virtualSize) && needsVerification ? virtualSize : nil
        var defaultSize = selection
        if requested != nil && selection != 0 {
            defaultSize = previous == 0 ? workingVirtualSize : previous
        }
        setDesktopSize(defaultSize, mac: id)
        setVirtualDesktopSize(requested == nil ? virtualSize : workingVirtualSize, mac: id)
        setRequestedDeviceDesktopSize(requested, mac: id)
    }
    static func saveVerifiedDesktopSize(_ value: Int, launchMode: DirectDesktopLaunchMode?, mac id: UUID) {
        let promotesEditedSize = value > 0 && requestedDeviceDesktopSize(id) == value && desktopSize(id) != 0
        if launchMode == nil || promotesEditedSize { setDesktopSize(value, mac: id) }
        else if value > 0 { setVirtualDesktopSize(value, mac: id) }
        if value > 0 { finishRequestedDesktopSize(value, mac: id) }
    }
    static func finishRequestedDesktopSize(_ value: Int, mac id: UUID) {
        guard requestedDeviceDesktopSize(id) == value else { return }
        setRequestedDeviceDesktopSize(nil, mac: id)
    }
    static func verifiedVirtualDesktopSize(_ id: UUID) -> Int {
        let key = prefix(id) + "verified-virtual-desktop-size"
        let value = (UserDefaults.standard.array(forKey: key) as? [Int])?.first
            ?? UserDefaults.standard.integer(forKey: key)
        return virtualDesktopSizes.contains(value) ? value : 0
    }
    private static func verifiedDesktopPixels(_ id: UUID) -> VerifiedDesktopPixels? {
        let key = prefix(id) + "verified-virtual-desktop-size"
        guard let fields = UserDefaults.standard.array(forKey: key) as? [Int], fields.count == 3 else { return nil }
        let pixels = VerifiedDesktopPixels(width: fields[1], height: fields[2])
        return pixels.matchesPreset(fields[0]) ? pixels : nil
    }
    static func verifiedVirtualDesktopPixels(_ id: UUID) -> CGSize {
        verifiedDesktopPixels(id)?.size ?? .zero
    }
    static func setVerifiedVirtualDesktopSize(_ value: Int?, pixels: CGSize = .zero, mac id: UUID) {
        if let value, !virtualDesktopSizes.contains(value) { return }
        let key = prefix(id) + "verified-virtual-desktop-size"
        if let value, let width = Int(exactly: pixels.width), let height = Int(exactly: pixels.height),
           VerifiedDesktopPixels(width: width, height: height).matchesPreset(value) {
            let fields = [value, width, height]
            guard (UserDefaults.standard.array(forKey: key) as? [Int]) != fields else { return }
            UserDefaults.standard.set(fields, forKey: key)
        } else {
            guard UserDefaults.standard.object(forKey: key) as? Int != value || UserDefaults.standard.array(forKey: key) != nil else { return }
            UserDefaults.standard.set(value, forKey: key)
        }
    }
    struct VerifiedDesktopPixels: Codable {
        let width: Int
        let height: Int
        var size: CGSize { CGSize(width: width, height: height) }

        func matchesPreset(_ preset: Int) -> Bool {
            guard (1...5).contains(preset) else { return false }
            var points = CompanionVNCDesktopSize()
            return CompanionVNCDesktopSizeForVerifiedPixels(Int32(preset), Double(width), Double(height), &points)
        }
    }
    struct LocalDesktopSizes: Codable {
        let desktop: Int
        let virtual: Int
        let requested: Int?
        let verified: Int?
        let verifiedPixels: VerifiedDesktopPixels?

        @MainActor init(mac id: UUID) {
            desktop = VNCSessionPreferences.desktopSize(id)
            virtual = VNCSessionPreferences.virtualDesktopSize(id)
            requested = VNCSessionPreferences.requestedDeviceDesktopSize(id)
            let lastVerified = VNCSessionPreferences.verifiedVirtualDesktopSize(id)
            verified = lastVerified == 0 ? nil : lastVerified
            verifiedPixels = VNCSessionPreferences.verifiedDesktopPixels(id)
        }

        var isValid: Bool {
            (0...5).contains(desktop) && (1...5).contains(virtual)
                && (requested.map { (4...5).contains($0) } ?? true)
                && (verified.map { (1...5).contains($0) } ?? true)
                && (verifiedPixels?.matchesPreset(verified ?? 0) ?? true)
        }

        @MainActor func apply(to id: UUID) {
            VNCSessionPreferences.setDesktopSize(desktop, mac: id)
            VNCSessionPreferences.setVirtualDesktopSize(virtual, mac: id)
            VNCSessionPreferences.setRequestedDeviceDesktopSize(requested, mac: id)
            VNCSessionPreferences.setVerifiedVirtualDesktopSize(verified, pixels: verifiedPixels?.size ?? .zero, mac: id)
        }
    }
    // No cloud change notification. Inheriting Macs resolve this value at use time.
    static let appShortcutsKey = "my-macs-shortcut-defaults-v1"
    static func appShortcuts(from data: Data?) -> DirectMacShortcuts {
        guard let data, let value = try? JSONDecoder().decode(DirectMacShortcuts.self, from: data),
              value.isValid else { return .init() }
        return value
    }
    static var appShortcuts: DirectMacShortcuts {
        get { appShortcuts(from: UserDefaults.standard.data(forKey: appShortcutsKey)) }
        set {
            guard newValue.isValid, let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: appShortcutsKey)
        }
    }
    static func customShortcuts(_ mac: DirectMacRecordV1) -> DirectMacShortcuts? {
        displayShortcuts(mac.id).customization(for: mac)
    }
    static func useAppShortcuts(for macs: [DirectMacRecordV1]) {
        for mac in macs where customShortcuts(mac) != nil {
            setDisplayShortcuts(.init(usesAppDefaults: true), mac: mac.id)
        }
    }
    static func displayShortcutsKey(_ id: UUID) -> String { prefix(id) + "display-shortcuts" }
    static func displayShortcuts(from data: Data?) -> DirectMacDisplayShortcuts {
        guard let data, let shortcuts = try? JSONDecoder().decode(DirectMacDisplayShortcuts.self, from: data)
        else { return .init() }
        return shortcuts
    }
    static func displayShortcuts(_ id: UUID) -> DirectMacDisplayShortcuts {
        displayShortcuts(from: UserDefaults.standard.data(forKey: displayShortcutsKey(id)))
    }
    static func setDisplayShortcuts(_ value: DirectMacDisplayShortcuts, mac id: UUID) {
        let data = value == .init() ? nil : try? JSONEncoder().encode(value)
        UserDefaults.standard.set(data, forKey: displayShortcutsKey(id))
    }
    #endif
    static func fullscreen(_ id: UUID) -> Bool { UserDefaults.standard.bool(forKey: prefix(id) + "fullscreen") }
    static func setFullscreen(_ value: Bool, mac id: UUID) {
        guard value != fullscreen(id) else { return }
        UserDefaults.standard.set(value, forKey: prefix(id) + "fullscreen"); changed(id)
    }
    static func trackpad(_ id: UUID) -> Bool { UserDefaults.standard.bool(forKey: prefix(id) + "trackpad") }
    static func setTrackpad(_ value: Bool, mac id: UUID) {
        guard value != trackpad(id) else { return }
        UserDefaults.standard.set(value, forKey: prefix(id) + "trackpad"); changed(id)
    }
    static func followCursor(_ id: UUID) -> Bool { UserDefaults.standard.object(forKey: prefix(id) + "follow-cursor") as? Bool ?? true }
    static func setFollowCursor(_ value: Bool, mac id: UUID) {
        guard value != followCursor(id) else { return }
        UserDefaults.standard.set(value, forKey: prefix(id) + "follow-cursor"); changed(id)
    }
    private static func query(_ id: UUID) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "media.jenny.maccompanion.direct-actions.v1",
         kSecAttrAccount as String: id.uuidString.lowercased(), kSecAttrSynchronizable as String: false]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
    static func actions(_ id: UUID) -> [VNCQuickAction] {
        let saved = (try? readActions(id)) ?? VNCQuickAction.defaults
        return DirectProAccess.shared.hasPro ? saved : saved.filter { $0.kind != .shortcut && $0.kind != .text }
    }
    static func profileActions(_ mode: DirectControlMode, legacyMac: UUID? = nil) throws -> [VNCQuickAction] {
        guard DirectAppLockV1.shared.canAccess else { throw CocoaError(.fileReadNoPermission) }
        if let saved = try storedActions(mode.profileID) {
            guard saved.filter(\.isCustom).count <= VNCQuickAction.maximumCustomCount, saved.allSatisfy({ $0.compatible(with: mode) }) else { throw CocoaError(.fileReadCorruptFile) }
            return mode.upgradingUntouchedDefaults(saved)
        }
        // Keep pre-existing Desktop customizations until a shared profile is saved.
        if mode == .desktop, let legacyMac, let legacy = try storedActions(legacyMac) { return mode.upgradingUntouchedDefaults(legacy) }
        return mode.defaults
    }
    static func actions(_ mode: DirectControlMode, legacyMac: UUID? = nil) -> [VNCQuickAction] {
        let saved = (try? profileActions(mode, legacyMac: legacyMac)) ?? mode.defaults
        return DirectProAccess.shared.hasPro ? saved : saved.filter { $0.kind != .shortcut && $0.kind != .text }
    }
    static func saveProfile(_ actions: [VNCQuickAction], mode: DirectControlMode) throws {
        _ = try profileActions(mode)
        guard actions.filter(\.isCustom).count <= VNCQuickAction.maximumCustomCount, actions.allSatisfy({ $0.compatible(with: mode) }) else { throw CocoaError(.fileWriteUnknown) }
        try saveActions(actions, mac: mode.profileID)
        NotificationCenter.default.post(name: actionsChanged, object: mode)
    }
    static func readActions(_ id: UUID) throws -> [VNCQuickAction] { try storedActions(id) ?? VNCQuickAction.defaults }
    private static func storedActions(_ id: UUID) throws -> [VNCQuickAction]? {
        var q = query(id); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let actions = try? JSONDecoder().decode([VNCQuickAction].self, from: data),
              actions.count <= VNCQuickAction.maximumCount, Set(actions.map(\.id)).count == actions.count, actions.allSatisfy(\.valid) else { throw CocoaError(.fileReadCorruptFile) }
        return actions
    }
    static func saveActions(_ actions: [VNCQuickAction], mac id: UUID) throws {
        // Never replace an unreadable saved entry with presentation defaults.
        _ = try readActions(id)
        guard actions.count <= VNCQuickAction.maximumCount, Set(actions.map(\.id)).count == actions.count, actions.allSatisfy(\.valid) else { throw CocoaError(.fileWriteUnknown) }
        let attributes: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(actions), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(id) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query(id).merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
        } else if status != errSecSuccess { throw CocoaError(.fileWriteUnknown) }
    }
    static func clearTemporary(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CocoaError(.fileWriteUnknown) }
        clear(id)
    }
    static func clear(_ id: UUID) {
        for suffix in ["speed", "precision-and-reach", "display", "trackpad", "follow-cursor", "fullscreen", "desktop-size",
                       "virtual-desktop-size", "verified-virtual-desktop-size", "requested-device-desktop-size", "display-shortcuts"] {
            UserDefaults.standard.removeObject(forKey: prefix(id) + suffix)
        }
        SecItemDelete(query(id) as CFDictionary)
    }
}

#if os(iOS)
/// Layout editing is shared by all modes. Input behavior has a separate screen.
struct VNCInputSettings: View {
    @Environment(\.dismiss) private var dismiss
    var macID: UUID?
    var mode: DirectControlMode = .desktop
    var changed: @MainActor () -> Void = {}
    var body: some View {
        TerminalControlsSettings(store: mode == .terminal ? .init() : .remoteMac(mode: mode, legacyMac: macID), remoteMacID: macID,
            behaviorChanged: changed, close: { dismiss() })
    }
}

struct VNCPointerSettings: View {
    let macID: UUID?
    let mode: DirectControlMode
    var changed: () -> Void = {}
    @State private var speed = 1.5
    @State private var precisionAndReach = false
    @State private var scrollSpeed = VNCSessionPreferences.scrollSpeed
    @State private var showsTouchPoints = VNCSessionPreferences.showsTouchPoints
    @State private var haptics = VNCSessionPreferences.trackpadHaptics
    @State private var followCursor = true
    @State private var trackpad = true
    init(macID: UUID?, mode: DirectControlMode, changed: @escaping () -> Void = {}) {
        self.macID = macID; self.mode = mode; self.changed = changed
        _speed = State(initialValue: macID.map(VNCSessionPreferences.speed) ?? 1.5)
        _precisionAndReach = State(initialValue: macID.map(VNCSessionPreferences.precisionAndReach) ?? false)
        _followCursor = State(initialValue: macID.map(VNCSessionPreferences.followCursor) ?? true)
        _trackpad = State(initialValue: macID.map(VNCSessionPreferences.trackpad) ?? true)
    }
    var body: some View {
        Form {
            if macID != nil {
                Section {
                    if mode == .desktop {
                        Picker("Pointer Mode", selection: $trackpad) {
                            Label("Pointer", systemImage: "cursorarrow").tag(false)
                            Label("Trackpad", systemImage: "cursorarrow.motionlines").tag(true)
                        }.accessibilityValue(trackpad ? "Trackpad" : "Pointer")
                            .accessibilityIdentifier("remote-interaction-mode")
                    }
                    LabeledContent("Pointer Speed", value: speed.formatted(.number.precision(.fractionLength(1))))
                    Slider(value: $speed, in: 0.5...3, step: 0.1).accessibilityLabel("Pointer Speed")
                    Button("Reset Pointer Speed") { speed = 1.5 }
                    if mode == .trackpad {
                        Picker("Pointer Response", selection: $precisionAndReach) {
                            Text("Standard").tag(false)
                            Text("Precision & Reach").tag(true)
                        }.accessibilityIdentifier("trackpad-pointer-response")
                    }
                    if mode == .desktop {
                        Toggle("Keep Pointer Visible", isOn: $followCursor).accessibilityIdentifier("follow-cursor-toggle")
                    }
                } header: { Text("Pointer · This Mac") } footer: { Text("Pointer behavior is saved for this Mac.") }
            }
            Section {
                LabeledContent("Scroll Speed", value: scrollSpeed.formatted(.number.precision(.fractionLength(0...2))) + "×")
                Slider(value: $scrollSpeed, in: VNCSessionPreferences.scrollSpeedRange, step: 0.25)
                    .accessibilityLabel("Scroll Speed").accessibilityIdentifier("scroll-speed-slider")
                Button("Reset Scroll Speed") { scrollSpeed = 1 }
            } header: { Text("Scrolling") }
            Section {
                Toggle("Show Touch Indicators", isOn: $showsTouchPoints).accessibilityIdentifier("trackpad-touch-points-toggle")
                Toggle("Haptic Feedback", isOn: $haptics).accessibilityIdentifier("trackpad-haptics-toggle")
            } header: { Text("Touch & Haptics") } footer: { Text("Scrolling and feedback apply to every Mac on this device.") }
        }.navigationTitle("Pointer & Gestures").directInlineNavigationTitle()
            .onChange(of: speed) { _, _ in save() }
            .onChange(of: precisionAndReach) { _, value in
                guard let macID, DirectAppLockV1.shared.canAccess else { return }
                VNCSessionPreferences.setPrecisionAndReach(value, mac: macID)
                changed()
            }
            .onChange(of: scrollSpeed) { _, _ in save() }
            .onChange(of: showsTouchPoints) { _, _ in save() }
            .onChange(of: haptics) { _, _ in save() }
            .onChange(of: followCursor) { _, _ in save() }
            .onChange(of: trackpad) { _, _ in save() }
    }
    private func save() {
        guard DirectAppLockV1.shared.canAccess else { return }
        if let macID {
            VNCSessionPreferences.setSpeed(speed, mac: macID)
            VNCSessionPreferences.setFollowCursor(followCursor, mac: macID)
            if mode == .desktop { VNCSessionPreferences.setTrackpad(trackpad, mac: macID) }
        }
        VNCSessionPreferences.setScrollSpeed(scrollSpeed)
        VNCSessionPreferences.setTrackpadFeedback(showsTouchPoints: showsTouchPoints, haptics: haptics)
        changed()
    }
}
#else
struct VNCInputSettings: View {
    @Environment(\.dismiss) private var dismiss
    let macID: UUID?
    let mode: DirectControlMode
    let changed: @MainActor () -> Void
    let keyboardEditingChanged: @MainActor (Bool) -> Void
    @State private var speed: Double
    @State private var scrollSpeed: Double
    @State private var showsTouchPoints: Bool
    @State private var trackpadHaptics: Bool
    @State private var followCursor: Bool
    @State private var actions: [VNCQuickAction]
    @State private var issue: DirectRecoveryNotice?
    #if os(iOS)
    @State private var editingKeyboard = false
    #endif
    @State private var actionsReadable: Bool
    init(macID: UUID? = nil, mode: DirectControlMode = .desktop, keyboardEditingChanged: @escaping @MainActor (Bool) -> Void = { _ in }, changed: @escaping @MainActor () -> Void = {}) {
        self.macID = macID; self.mode = mode; self.changed = changed; self.keyboardEditingChanged = keyboardEditingChanged
        _scrollSpeed = State(initialValue: VNCSessionPreferences.scrollSpeed)
        _showsTouchPoints = State(initialValue: VNCSessionPreferences.showsTouchPoints)
        _trackpadHaptics = State(initialValue: VNCSessionPreferences.trackpadHaptics)
        _speed = State(initialValue: macID.map(VNCSessionPreferences.speed) ?? 1.5)
        _followCursor = State(initialValue: macID.map(VNCSessionPreferences.followCursor) ?? true)
        let loaded = try? VNCSessionPreferences.profileActions(mode, legacyMac: macID)
        _actionsReadable = State(initialValue: loaded != nil)
        _actions = State(initialValue: loaded ?? [])
    }
    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !actionsReadable { DirectRecoveryCard(notice: .make(.controlsUnavailable), primary: .init(title: "Retry", perform: reload)) }
                        if let issue { DirectRecoveryCard(notice: issue, primary: .init(title: "Retry Save", perform: save), secondary: .init(title: "Keep Editing", perform: { self.issue = nil })) }
                        #if os(iOS)
                        if mode != .terminal {
                            Button("Customize Keyboard Bar", systemImage: "keyboard") { editingKeyboard = true }
                                .buttonStyle(.bordered).frame(minHeight: 44).accessibilityIdentifier("remote-customize-keyboard")
                        }
                        #endif
                        DirectQuickActionsEditor(actions: $actions, mode: mode, readable: actionsReadable, macID: macID,
                            selectionChanged: { withAnimation { scroll.scrollTo("quick-action-inspector", anchor: .top) } })
                            .padding(12).background(.background, in: RoundedRectangle(cornerRadius: 20))
                        if macID != nil && mode != .terminal {
                            controlsCard("Pointer · This Mac", footer: "Adjust trackpad movement for this Mac.") {
                                HStack { Text("Pointer Speed"); Spacer(); Text(speed, format: .number.precision(.fractionLength(1))).foregroundStyle(.secondary) }
                                Slider(value: $speed, in: 0.5...3, step: 0.1).accessibilityLabel("Pointer Speed")
                                Button("Reset to Default") { speed = 1.5 }
                                if mode == .desktop {
                                    Divider()
                                    Toggle("Keep Pointer Visible", isOn: $followCursor).accessibilityIdentifier("follow-cursor-toggle")
                                    Text("Keep the cursor visible in zoomed Trackpad mode. Pan or zoom pauses following until the next pointer movement.").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if mode != .terminal {
                            controlsCard("Scrolling", footer: localScopeDescription) {
                                HStack { Text("Scroll Speed"); Spacer(); Text(scrollSpeed.formatted(.number.precision(.fractionLength(0...2))) + "×").foregroundStyle(.secondary) }
                                Slider(value: $scrollSpeed, in: VNCSessionPreferences.scrollSpeedRange, step: 0.25)
                                    .accessibilityLabel("Scroll Speed").accessibilityIdentifier("scroll-speed-slider")
                                Button("Reset to Default") { scrollSpeed = 1 }
                            }
                            #if os(iOS)
                            controlsCard("Touch & Haptics", footer: localScopeDescription) {
                                Toggle("Show Touch Indicators", isOn: $showsTouchPoints).accessibilityIdentifier("trackpad-touch-points-toggle")
                                Toggle("Haptic Feedback", isOn: $trackpadHaptics).accessibilityIdentifier("trackpad-haptics-toggle")
                            }
                            #endif
                        }
                    }.padding(16)
                }
                #if !os(visionOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .background(pageBackground)
            }
            .navigationTitle(mode == .trackpad ? "Trackpad Controls" : mode.title + " Controls").directInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!actionsReadable || !DirectQuickActionEditing.canSave(actions, mode: mode, hasPro: DirectProAccess.shared.hasPro)) }
            }
        }.interactiveDismissDisabled().directAppearance()
        #if os(iOS)
        .onChange(of: editingKeyboard) { _, value in keyboardEditingChanged(value) }
        .sheet(isPresented: $editingKeyboard) {
            TerminalControlsSettings(store: .remoteMac(), close: { editingKeyboard = false })
        }
        #endif
    }
    private var localScopeDescription: String {
        #if os(iOS)
        "Applies to all Mac connections on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")."
        #elseif os(visionOS)
        "Applies to all Mac connections on this Vision Pro."
        #else
        "Applies to all Mac connections on this Mac."
        #endif
    }
    private var pageBackground: Color {
        #if os(iOS) || os(visionOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
    private func controlsCard<Content: View>(_ title: String, footer: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
            Text(footer).font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 20))
    }
    private func reload() {
        do { actions = try VNCSessionPreferences.profileActions(mode, legacyMac: macID); actionsReadable = true; issue = nil }
        catch { actionsReadable = false }
    }
    private func save() {
        guard DirectAppLockV1.shared.canAccess, actionsReadable,
              DirectQuickActionEditing.canSave(actions, mode: mode, hasPro: DirectProAccess.shared.hasPro) else { return }
        do {
            if DirectProAccess.shared.hasPro { try VNCSessionPreferences.saveProfile(actions, mode: mode) }
            if let macID, mode != .terminal {
                VNCSessionPreferences.setSpeed(speed, mac: macID)
                if mode == .desktop { VNCSessionPreferences.setFollowCursor(followCursor, mac: macID) }
            }
            if mode != .terminal {
                VNCSessionPreferences.setScrollSpeed(scrollSpeed)
                VNCSessionPreferences.setTrackpadFeedback(showsTouchPoints: showsTouchPoints, haptics: trackpadHaptics)
            }
            changed(); dismiss()
        } catch { issue = .make(.saveFailed) }
    }
}

#endif
#endif
