#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Darwin
import Foundation

struct DirectConnectionEndpoint: Equatable, Sendable {
    let address: String
    let port: Int
    /// Captured from the connected socket. A numeric address already identifies itself.
    let peerIP: String?

    init(address: String, port: Int, peerIP: String? = nil) {
        self.address = address
        self.port = port
        self.peerIP = peerIP == address ? nil : peerIP
    }

    var inUseLabel: String { String(localized: "In use · \(address)") }
    static func tryingLabel(_ address: String) -> String { String(localized: "Trying \(address)") }
}

enum DirectMacConnection: String, Codable, CaseIterable, Identifiable, Sendable {
    case desktop, terminal, trackpad
    var id: String { rawValue }
    var title: String {
        switch self { case .desktop: "Screen Sharing"; case .terminal: "Terminal"; case .trackpad: "Trackpad & Keyboard" }
    }
    var symbol: String {
        switch self { case .desktop: "macwindow"; case .terminal: "terminal"; case .trackpad: "rectangle.and.hand.point.up.left" }
    }
    var actionTitle: String { "Open " + title }
    var inputOnly: Bool { self == .trackpad }
    var terminalMode: Bool { self == .terminal }
}

/// A disabled swipe is explicit data, distinct from a missing legacy preference.
enum DirectMacSwipeAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case desktop, terminal, trackpad
    case disabled = "none"
    init(connection: DirectMacConnection) {
        switch connection { case .desktop: self = .desktop; case .terminal: self = .terminal; case .trackpad: self = .trackpad }
    }
    var id: String { rawValue }
    var connection: DirectMacConnection? { DirectMacConnection(rawValue: rawValue) }
    var title: String { connection?.title ?? "None" }
    var symbol: String { connection?.symbol ?? "minus" }
}

#if os(iOS)
enum DirectDesktopLaunchMode: String, Codable, Equatable {
    case mirror, virtual

    func preset(virtualSize: Int) -> Int { self == .mirror ? 0 : virtualSize }
}

/// A local launch choice. The shared library continues to encode only the
/// existing action, with an optional display override stored on this device.
enum DirectMacLaunchAction: String, Codable, CaseIterable, Identifiable {
    case desktop, mirror, virtual, terminal, trackpad
    case disabled = "none"

    init(_ fallback: DirectMacSwipeAction, displayMode: DirectDesktopLaunchMode? = nil) {
        switch fallback {
        case .desktop:
            switch displayMode {
            case .mirror: self = .mirror
            case .virtual: self = .virtual
            case nil: self = .desktop
            }
        case .terminal: self = .terminal
        case .trackpad: self = .trackpad
        case .disabled: self = .disabled
        }
    }

    var id: String { rawValue }
    var fallback: DirectMacSwipeAction {
        switch self {
        case .desktop, .mirror, .virtual: .desktop
        case .terminal: .terminal
        case .trackpad: .trackpad
        case .disabled: .disabled
        }
    }
    var displayMode: DirectDesktopLaunchMode? {
        switch self { case .mirror: .mirror; case .virtual: .virtual; default: nil }
    }
    func preview(for mode: DirectDesktopLaunchMode) -> Self {
        self == .desktop ? .init(.desktop, displayMode: mode) : self
    }
    var title: String {
        switch self {
        case .desktop: "Saved Display"
        case .mirror: "Mirror Mac Screen"
        case .virtual: "Virtual Display"
        default: fallback.title
        }
    }
    var symbol: String {
        switch self {
        case .mirror: "display.2"
        case .virtual: "display"
        default: fallback.symbol
        }
    }
}

/// The first action sits at the outside edge. Only a single shortcut can
/// launch on full swipe. A pair always requires an explicit selection.
struct DirectMacSwipeShortcuts: Codable, Equatable {
    let first: DirectMacLaunchAction
    let second: DirectMacLaunchAction?
    var allowsFullSwipe: Bool { first != .disabled && second == nil }

    init(_ first: DirectMacLaunchAction, second: DirectMacLaunchAction? = nil) {
        self.first = first
        self.second = first == .disabled || second == .disabled || second == first ? nil : second
    }

    func choosingFirst(_ action: DirectMacLaunchAction) -> Self {
        // Choosing the existing second action swaps the pair.
        Self(action, second: action == second ? first : second)
    }

    // For display only. A legacy shortcut follows the Mac's display setting.
    // Keep both buttons if a legacy pair currently opens the same mode.
    func preview(for mode: DirectDesktopLaunchMode) -> Self {
        let outer = first.preview(for: mode)
        let inner = second?.preview(for: mode)
        return outer == inner ? self : Self(outer, second: inner)
    }
}

/// A complete set of choices for My Macs. Only an explicit Mac customization
/// writes primary actions to a shared record. App defaults are device preferences.
struct DirectMacShortcuts: Codable, Equatable {
    var tap: DirectMacLaunchAction = .desktop
    var left = DirectMacSwipeShortcuts(.terminal)
    var right = DirectMacSwipeShortcuts(.trackpad)

    func preview(for mode: DirectDesktopLaunchMode) -> Self {
        Self(tap: tap.preview(for: mode),
             left: left.preview(for: mode), right: right.preview(for: mode))
    }

    var isValid: Bool {
        tap != .disabled && left == .init(left.first, second: left.second)
            && right == .init(right.first, second: right.second)
    }

    var localOverrides: DirectMacDisplayShortcuts {
        .init(tap: tap.displayMode, left: left.first.displayMode, right: right.first.displayMode,
              secondLeft: left.second, secondRight: right.second, usesAppDefaults: false)
    }
}

struct DirectMacDisplayShortcuts: Codable, Equatable {
    var tap: DirectDesktopLaunchMode?
    var left: DirectDesktopLaunchMode?
    var right: DirectDesktopLaunchMode?
    var secondLeft: DirectMacLaunchAction?
    var secondRight: DirectMacLaunchAction?
    // Absence means a pre-defaults record. Resolve it without rewriting the library.
    var usesAppDefaults: Bool?

    func customization(for mac: DirectMacRecordV1) -> DirectMacShortcuts? {
        if usesAppDefaults == true { return nil }
        let actions = DirectMacShortcuts(
            tap: .init(.init(connection: mac.preferredConnection), displayMode: tap),
            left: leftActions(mac.swipeLeft), right: rightActions(mac.swipeRight))
        return usesAppDefaults == nil && actions == .init() ? nil : actions
    }

    func leftActions(_ action: DirectMacSwipeAction) -> DirectMacSwipeShortcuts {
        .init(.init(action, displayMode: left), second: secondLeft)
    }

    func rightActions(_ action: DirectMacSwipeAction) -> DirectMacSwipeShortcuts {
        .init(.init(action, displayMode: right), second: secondRight)
    }

    func matching(_ mac: DirectMacRecordV1) -> Self {
        if usesAppDefaults == true { return .init(usesAppDefaults: true) }
        let left = leftActions(mac.swipeLeft), right = rightActions(mac.swipeRight)
        return .init(tap: mac.preferredConnection == .desktop ? tap : nil,
                     left: left.first.displayMode, right: right.first.displayMode,
                     secondLeft: left.second, secondRight: right.second, usesAppDefaults: usesAppDefaults)
    }
}
#endif

enum DirectMacFamily: String {
    case unknown, macBook, macBookAir, macBookPro, iMac, macMini, macStudio, macPro
    var title: String {
        switch self {
        case .unknown: "Mac"; case .macBook: "MacBook"; case .macBookAir: "MacBook Air"
        case .macBookPro: "MacBook Pro"; case .iMac: "iMac"; case .macMini: "Mac mini"
        case .macStudio: "Mac Studio"; case .macPro: "Mac Pro"
        }
    }
    var symbol: String {
        switch self {
        case .macBook, .macBookAir, .macBookPro: "laptopcomputer"
        case .macMini: "macmini"; case .macStudio: "macstudio"; case .macPro: "macpro.gen3"
        case .unknown, .iMac: "desktopcomputer"
        }
    }
    static func detect(_ identifier: String?) -> Self {
        guard let identifier else { return .unknown }
        // Apple's opaque identifiers are not ordered by chassis. Only explicit
        // reviewed IDs are classified; future IDs keep a generic icon.
        switch identifier {
        case "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13", "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4": return .macBookAir
        case "Mac14,5", "Mac14,6", "Mac14,7", "Mac14,9", "Mac14,10", "Mac15,3", "Mac15,6", "Mac15,7", "Mac15,8", "Mac15,9", "Mac15,10", "Mac15,11", "Mac16,1", "Mac16,5", "Mac16,6", "Mac16,7", "Mac16,8", "Mac17,2", "Mac17,6", "Mac17,7", "Mac17,8", "Mac17,9": return .macBookPro
        case "Mac14,3", "Mac14,12", "Mac16,10", "Mac16,11", "Mac17,16", "Mac18,5": return .macMini
        case "Mac13,1", "Mac13,2", "Mac14,13", "Mac14,14", "Mac15,14", "Mac16,9", "Mac17,14", "Mac17,15": return .macStudio
        case "Mac15,4", "Mac15,5", "Mac16,2", "Mac16,3": return .iMac
        case "Mac14,8": return .macPro
        default: break
        }
        let families: [(String, Self)] = [("MacBookPro", .macBookPro), ("MacBookAir", .macBookAir),
            ("MacBook", .macBook), ("iMacPro", .iMac), ("iMac", .iMac), ("Macmini", .macMini),
            ("MacStudio", .macStudio), ("MacPro", .macPro)]
        return families.first { identifier.range(of: "^" + $0.0 + "[0-9]+,[0-9]+$", options: .regularExpression) != nil }?.1 ?? .unknown
    }
}

struct DirectMacDetectedIdentity: Equatable {
    let name: String
    let host: String
    let addresses: [String]
    let port: Int
    let connection: DirectMacConnection
    var modelIdentifier: String?

    static func cleanName(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(name.count), !name.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format
        }) else { return nil }
        return name
    }
    static func cleanModel(_ value: String) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789,-")
        guard (1...128).contains(value.utf8.count), value.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return value
    }
    static func endpointKey(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return "" }
        let parts = value.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        let ip = String(parts[0])
        var bytes = in6_addr()
        if inet_pton(AF_INET6, ip, &bytes) == 1 {
            var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if inet_ntop(AF_INET6, &bytes, &text, socklen_t(text.count)) != nil {
                let canonical = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                return canonical + (parts.count == 2 ? "%" + parts[1] : "")
            }
        }
        return value.hasSuffix(".") ? String(value.dropLast()) : value
    }
    func matches(addresses configured: [String], port savedPort: Int) -> Bool {
        guard port == savedPort else { return false }
        let keys = Set(([host] + addresses).map(Self.endpointKey))
        return configured.contains { keys.contains(Self.endpointKey($0)) }
    }
    func matches(_ mac: DirectMacRecordV1) -> Bool {
        matches(addresses: mac.addresses, port: connection == .terminal ? mac.sshPort : mac.port)
    }
    static func match(_ mac: DirectMacRecordV1, in identities: [Self]) -> Self? {
        let matches = identities.filter { $0.matches(mac) }
        guard Set(matches.map { endpointKey($0.host) }).count == 1 else { return nil }
        guard var selected = matches.first(where: { $0.connection == .desktop }) ?? matches.first else { return nil }
        let models = Set(matches.compactMap(\.modelIdentifier))
        selected.modelIdentifier = models.count == 1 ? models.first : nil
        return selected
    }
}

/// A presentation group, not a trusted server identity. Different services on
/// the same canonical hostname share a card; names alone never join machines.
struct DirectMacDiscoveryItem: Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let services: [DirectMacDetectedIdentity]
    var family: DirectMacFamily {
        let models = Set(services.compactMap(\.modelIdentifier))
        return .detect(models.count == 1 ? models.first : nil)
    }
    static func group(_ identities: [DirectMacDetectedIdentity]) -> [Self] {
        Dictionary(grouping: identities, by: { DirectMacDetectedIdentity.endpointKey($0.host) })
            .filter { !$0.key.isEmpty }.map { host, services in
                let ordered = services.sorted {
                    if $0.connection != $1.connection { return $0.connection.rawValue < $1.connection.rawValue }
                    if $0.name != $1.name { return $0.name < $1.name }
                    return $0.port < $1.port
                }
                return Self(id: host, name: ordered[0].name, host: ordered[0].host, services: ordered)
            }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
#endif
