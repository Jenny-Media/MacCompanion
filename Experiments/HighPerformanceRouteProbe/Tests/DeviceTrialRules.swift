import Darwin
import Foundation

/// Exercise the signed app's selection code without any endpoint configuration.
@main struct DeviceTrialRules {
    private typealias Rule = DesktopTrialAdmission

    private struct Case: Decodable {
        let name, expected: String
        let device: Rule.Device?
        let decoder, verified, active, wifi, pathChanged, mirror: Bool?
        let pathUpdates: [Int]?
        let automaticReturn: Bool?
        let preset, ssh, screen, prefix: Int?
        let scope, interface: UInt32?
        let source, peer, interfaceAddress, owner: String?
    }

    private static func bytes(_ address: String) -> [UInt8] {
        let family = address.contains(":") ? AF_INET6 : AF_INET
        var result = [UInt8](repeating: 0, count: family == AF_INET ? 4 : 16)
        let parsed = result.withUnsafeMutableBytes { inet_pton(family, address, $0.baseAddress) }
        precondition(parsed == 1)
        return result
    }

    private static func check(_ item: Case) -> Rule.Decision {
        guard Rule.eligible(device: item.device ?? .phone, preset: item.preset ?? 2,
                            hevc: item.decoder ?? true, ssh: item.ssh ?? 22, screen: item.screen ?? 5900,
                            mirror: item.mirror ?? false)
        else { return .standard }
        let selected = UUID()
        var rule = Rule(selectedMac: selected)
        if item.verified ?? true { rule.didVerifyHost(for: selected) }
        let owner: UUID?
        switch item.owner {
        case nil: owner = selected
        case "other": owner = UUID()
        case "missing": owner = nil
        default: preconditionFailure(item.name)
        }
        let peer = bytes(item.peer ?? "10.0.0.8")
        let source = bytes(item.source ?? "10.0.0.7")
        let address = item.interfaceAddress.map(bytes) ?? source
        let prefix = item.prefix ?? 24
        precondition((0...peer.count * 8).contains(prefix))
        var mask = [UInt8](repeating: 0, count: peer.count)
        for bit in 0..<prefix { mask[bit / 8] |= 0x80 >> (bit % 8) }
        let local = Rule.onLink(peer: peer, source: source, address: address, mask: mask,
                                zone: item.scope ?? 0, interface: item.interface ?? 5)
        var path = DesktopTrialPath<Int>(automaticReturn: item.automaticReturn == true)
        for update in item.pathUpdates ?? [] { path.observe(update) }
        path.freezeForSelection()
        return rule.select(owner: owner, active: item.active ?? true, wifi: (item.wifi ?? true) && path.generation != nil,
                           local: local, changed: path.changed || item.pathChanged == true)
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        struct Manifest: Decodable {
            struct Entry: Decodable { let path, kind: String }
            let fixtures: [Entry]
        }
        struct Profile: Decodable { let defaultAdmission: [String], deviceTrial: [Case] }
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let entries = manifest.fixtures.filter { $0.kind == "directScreenSharing.iosHighPerformance.v1" }
        precondition(entries.count == 1)
        let profile = try decoder.decode(Profile.self, from: Data(contentsOf: folder.appendingPathComponent(entries[0].path)))
        let cases = profile.deviceTrial
        precondition(profile.defaultAdmission.isEmpty && cases.count == 59 && Set(cases.map(\.name)).count == cases.count)
        for item in cases { precondition(check(item).rawValue == item.expected, item.name) }
        var path = DesktopTrialPath<Int>(automaticReturn: true)
        precondition(path.generation == nil)
        path.observe(1)
        let first = path.generation
        path.observe(1)
        precondition(first != nil && path.generation == first)
        path.observe(2)
        precondition(path.generation != nil && path.generation != first && !path.changed)
        path.freezeForSelection()
        path.observe(1)
        precondition(path.changed && path.generation == nil)
        // A proof cannot move between two launches of the very same saved Mac.
        let id = UUID()
        var verified = Rule(selectedMac: id)
        verified.didVerifyHost(for: id)
        precondition(verified.select(owner: id, active: true, wifi: true, local: true, changed: false) == .attempt)
        precondition(Rule(selectedMac: id).select(owner: id, active: true, wifi: true, local: true, changed: false) == .stop)
        verified.didVerifyHost(for: UUID())
        precondition(verified.select(owner: id, active: true, wifi: true, local: true, changed: false) == .stop)
        print("Passed \(cases.count) device trial decisions and per-connection identity checks")
    }
}
