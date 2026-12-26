#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP || MACCOMPANION_TRIAL_RULE_TESTS
import Foundation

/// Scoped to this attempt. An observation is not necessarily a replacement.
struct DesktopTrialPath<Path: Equatable> {
    private var latest: Path?
    private var selectingReturn: Bool
    private(set) var generation: UUID?
    private(set) var changed = false

    init(automaticReturn: Bool = false) {
        selectingReturn = automaticReturn
        generation = automaticReturn ? nil : UUID()
    }

    mutating func observe(_ path: Path) {
        guard latest != path else { return }
        if selectingReturn {
            // No media route has been chosen for the fresh SSH connection.
            generation = UUID()
        } else if latest != nil {
            changed = true
            generation = nil
        }
        latest = path
    }

    mutating func freezeForSelection() {
        selectingReturn = false
    }
}

/// One connection action. Neither the label typed by the user nor a
/// previously observed IP is an input to the decision.
struct DesktopTrialAdmission {
    enum Decision: String { case standard, stop, attempt }
    enum Device: String, Decodable { case phone, pad, other }
    let selectedMac: UUID
    private var verifiedMac: UUID?

    init(selectedMac: UUID) { self.selectedMac = selectedMac }

    static func eligible(device: Device, preset: Int, hevc: Bool, ssh: Int, screen: Int, mirror: Bool = false) -> Bool {
        // Request separately checks the actual viewport and exact codec geometry.
        guard device != .other, hevc, ssh == 22, screen == 5900,
              let code = Int32(exactly: preset) else { return false }
        if mirror { return preset == 0 }
        return CompanionVNCDesktopPresetValid(code) && (device == .phone || code != CompanionVNCDesktopPortrait)
    }

    mutating func didVerifyHost(for mac: UUID) { verifiedMac = mac }

    func select(owner: UUID?, active: Bool, wifi: Bool, local: Bool, changed: Bool) -> Decision {
        guard active, verifiedMac == selectedMac, owner == selectedMac else { return .stop }
        return wifi && local && !changed ? .attempt : .standard
    }

    /// All byte arrays are in network order. Never recreate a peer from a display string.
    static func onLink(peer: [UInt8], source: [UInt8], address: [UInt8], mask: [UInt8],
                       zone: UInt32, interface: UInt32) -> Bool {
        guard interface != 0, source == address, source != peer, source.count == peer.count,
              mask.count == peer.count, mask.contains(where: { $0 != 0 }) else { return false }
        switch peer.count {
        case 4:
            guard zone == 0 else { return false }
        case 16:
            let linkLocal = peer[0] == 0xfe && peer[1] & 0xc0 == 0x80
            guard linkLocal || peer[0] & 0xfe == 0xfc,
                  zone == interface || (!linkLocal && zone == 0) else { return false }
        default: return false
        }
        return mask.indices.allSatisfy { (peer[$0] & mask[$0]) == (source[$0] & mask[$0]) }
    }
}
#endif

#if MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_APP_STORE_HP
#if !os(iOS) || targetEnvironment(simulator) || targetEnvironment(macCatalyst) || !MACCOMPANION_PROTECTED_TRANSPORT_QA || !MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT || !MACCOMPANION_VNC_DEVELOPMENT || !MACCOMPANION_HEVC_DECODER_QA
#error("Automatic selection requires the protected iOS device transport and decoder.")
#endif
#if MACCOMPANION_APP_STORE_HP && (DEBUG || MACCOMPANION_DEVICE_TRIAL || MACCOMPANION_INTERNAL_HP_BETA || MACCOMPANION_TRIAL_RULE_TESTS || HP_ROUTE_ENGINE_QA)
#error("The App Store client cannot include beta, trial, probe or Debug behavior.")
#elseif MACCOMPANION_INTERNAL_HP_BETA && (DEBUG || MACCOMPANION_DEVICE_TRIAL)
#error("Internal TestFlight must exclude Debug and device trial diagnostics.")
#elseif MACCOMPANION_DEVICE_TRIAL && !DEBUG
#error("Device trial diagnostics require Debug.")
#endif
import UIKit
import VideoToolbox
import Network
@preconcurrency import NIO

/// Per user action. No saved route decisions, lookup, login store or replacement dialer.
@MainActor final class DesktopDeviceTrial {
    private var rule: DesktopTrialAdmission
    private let desktop: HighPerformanceRoute.Desktop
    // Preserve the continuous observation across a confirmed mode change.
    // A second monitor would have no baseline while the child opens.
    @MainActor final class PathObservation {
        private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        private(set) var wifi: Bool?
        private(set) var observedPath: DesktopTrialPath<NWPath>

        init(viewer: CompanionVNCViewer) {
            observedPath = .init(automaticReturn: viewer.reopeningPausedDesktop)
            monitor.pathUpdateHandler = { [weak self, weak viewer] path in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.observedPath.observe(path)
                    self.wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
                    // Stop a fallback even if its worker is waiting on the Mac.
                    // The viewer clears this check on presentation. An old path
                    // monitor cannot revoke the next attempt's owner.
                    if self.observedPath.changed { _ = viewer?.validateVideoStartup() }
                }
            }
            monitor.start(queue: .main)
        }

        func freezeForSelection() { observedPath.freezeForSelection() }

        deinit { monitor.cancel() }
    }
    let path: PathObservation

    init?(viewer: CompanionVNCViewer?, macID: UUID, sshPort: Int, screenPort: Int,
          continuing path: PathObservation? = nil) {
        guard let viewer, !viewer.inputOnly else {
#if MACCOMPANION_DEVICE_TRIAL
            print("DesktopGate viewer")
#endif
            return nil
        }
        let preset = viewer.freshVideoPreset
        let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        let device: DesktopTrialAdmission.Device = switch UIDevice.current.userInterfaceIdiom {
        case .phone: .phone
        case .pad: .pad
        default: .other
        }
        guard DesktopTrialAdmission.eligible(device: device,
                  preset: preset, hevc: hevc, ssh: sshPort, screen: screenPort, mirror: viewer.freshVideoMirror) else {
#if MACCOMPANION_DEVICE_TRIAL
            if preset == 0 { print("DesktopGate noFreshDesktop") }
            else { print(hevc ? "DesktopGate profile" : "DesktopGate decoder") }
#endif
            return nil
        }
        desktop = viewer.freshVideoMirror ? .mirror : .virtual
        rule = DesktopTrialAdmission(selectedMac: macID)
        self.path = path ?? PathObservation(viewer: viewer)
    }

    // Called after verifying a fresh host or rechecking the retained pin.
    func didVerifyHost(for mac: UUID) { rule.didVerifyHost(for: mac) }

    func admit(_ parent: DesktopSSHSession) throws -> Bool {
        path.freezeForSelection()
        let wifi = path.wifi, observedPath = path.observedPath
        let source = parent.trialLocalAddress
        let ports = parent.screenSharingPort == 5900 && parent.peer.port == 22
        let local = source.map { Self.onSubnet(peer: parent.peer, source: $0) } ?? false
        switch rule.select(owner: parent.macID, active: parent.isActive, wifi: wifi == true && observedPath.generation != nil,
                           local: ports && local, changed: observedPath.changed) {
        case .stop: throw CancellationError()
        case .standard:
#if MACCOMPANION_DEVICE_TRIAL
            if observedPath.changed { print("DesktopGate pathChanged") }
            else if source == nil || !ports { print("DesktopGate endpoint") }
            else if wifi == nil { print("DesktopGate noPath") }
            else if wifi != true { print("DesktopGate wifi") }
            else { print("DesktopGate subnet") }
#endif
            return false
        case .attempt:
#if MACCOMPANION_DEVICE_TRIAL
            if case .v6 = parent.peer { print("DesktopGate lan6") }
            else { print("DesktopGate lan4") }
#endif
            return true
        }
    }

    private static func onSubnet(peer: SocketAddress, source: SocketAddress) -> Bool {
        func bytes<T>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value) { Array($0) } }
        let index = if_nametoindex("en0")
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return false }
        defer { freeifaddrs(first) }
        var next: UnsafeMutablePointer<ifaddrs>? = first
        while let item = next?.pointee {
            next = item.ifa_next
            guard let name = item.ifa_name, String(cString: name) == "en0",
                  item.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = item.ifa_addr, let mask = item.ifa_netmask else { continue }
            switch (peer, source) {
            case let (.v4(remote), .v4(local)) where address.pointee.sa_family == AF_INET:
                let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                let bits = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                if DesktopTrialAdmission.onLink(peer: bytes(remote.address.sin_addr), source: bytes(local.address.sin_addr),
                        address: bytes(ip), mask: bytes(bits), zone: 0, interface: index) { return true }
            case let (.v6(remote), .v6(local)) where address.pointee.sa_family == AF_INET6:
                let ip = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                let bits = mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                if DesktopTrialAdmission.onLink(peer: bytes(remote.address.sin6_addr), source: bytes(local.address.sin6_addr),
                        address: bytes(ip), mask: bytes(bits), zone: remote.address.sin6_scope_id,
                        interface: index) { return true }
            default: continue
            }
        }
        return false
    }

    var policy: DesktopProtectedLaunch.Policy {
        .phoneTrial { [self] in
            // nil revokes access even on a presented connection. A changed
            // route excludes new work but leaves a healthy bound stream intact.
            let generation = path.observedPath.generation
            return .init(enabled: true, desktop: desktop, network: generation == nil ? .untested : .validatedLAN,
                         testedDevice: true, decoderAvailable: true, pathGeneration: generation)
        }
    }

    static func observe(_ sample: DesktopLaunchMetrics.Sample) {
#if MACCOMPANION_DEVICE_TRIAL
        let times = DesktopLaunchMetrics.Stage.allCases.compactMap { stage in
            sample.offsetsMS[stage].map { "\(stage.rawValue)=\($0)" }
        }
        print("DesktopTrial \(sample.route) \(sample.outcome) \(sample.fallback?.rawValue ?? "none") " +
              times.joined(separator: " "))
#endif
    }
}
#endif
