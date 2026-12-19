#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
@preconcurrency import NIO

/// Reevaluate once per fresh connection. There is deliberately no default
/// admitted hardware / route combination and no source of persisted outcomes.
struct HighPerformanceRoute {
    enum Desktop { case virtual, mirror, trackpad }
    enum Network { case untested, validatedLAN, validatedVPN }
    struct Eligibility: Equatable {
        var enabled = false
        var desktop: Desktop = .virtual
        var network: Network = .untested
        var testedDevice = false
        var decoderAvailable = false
        // Supplied by the owner only while it can establish continuity.
        // A path change must be visible even within the same network class.
        var pathGeneration: UUID?

        var admitsVideo: Bool {
            enabled && desktop != .trackpad && network != .untested &&
                pathGeneration != nil && testedDevice && decoderAvailable
        }
    }
    enum Selection {
        case stop, standard, attempt(HighPerformanceRoute)
    }

    let peer: SocketAddress
    let screenPort: Int
    let initialLayout: HighPerformanceLayout

    static func select(verifiedPeer: SocketAddress?, screenPort: Int, conditions: Eligibility,
                       layout: HighPerformanceLayout?) -> Selection {
        guard let peer = verifiedPeer, let port = peer.port, (1...65535).contains(port),
              (1...65535).contains(screenPort), peer.withSockAddr({ CompanionVNCLocalEndpoint($0, $1) })
        else { return .stop }
        guard conditions.admitsVideo, let layout,
              conditions.desktop == .mirror ? layout.isPendingMirror : layout.fitsFixedProfile,
              supportsMedia(peer, network: conditions.network) else { return .standard }
        return .attempt(Self(peer: peer, screenPort: screenPort, layout: layout))
    }

    private init(peer: SocketAddress, screenPort: Int, layout: HighPerformanceLayout) {
        self.peer = peer
        self.screenPort = screenPort
        self.initialLayout = layout
    }

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    /// Never change select() for the hosted loopback integration tests.
    static func testLoopback(peer: SocketAddress, screenPort: Int, layout: HighPerformanceLayout) -> Self? {
        guard case .v4 = peer, peer.ipAddress == "127.0.0.1", (1...65535).contains(screenPort),
              layout.fitsFixedProfile || layout.isPendingMirror else { return nil }
        return Self(peer: peer, screenPort: screenPort, layout: layout)
    }
#endif

    private static func supportsMedia(_ address: SocketAddress, network: Network) -> Bool {
        let ipv4: UInt32
        switch address {
        case let .v4(v4):
            ipv4 = UInt32(bigEndian: v4.address.sin_addr.s_addr)
        case let .v6(v6):
            let bytes = withUnsafeBytes(of: v6.address.sin6_addr) { Array($0) }
            if bytes == Array(repeating: 0, count: 15) + [1] { return false }
            guard bytes.starts(with: Array(repeating: 0, count: 10) + [255, 255]) else { return true }
            ipv4 = bytes.suffix(4).reduce(0) { ($0 << 8) | UInt32($1) }
        default: return false
        }
        return ipv4 >> 24 != 127 && (ipv4 >> 22 != 0x191 || network == .validatedVPN)
    }

    // NIO's sockaddr comparison includes address family, bytes, port and
    // IPv6 scope. Keep the actual SSH peer intact, including mapped IPv4.
    func matchesControl(_ actual: SocketAddress) -> Bool {
        var expected = peer
        expected.port = screenPort
        return expected == actual
    }

    static let mediaPorts = 5900...5902

    func allowsMedia(localPort: Int, remote: SocketAddress) -> Bool {
        guard Self.mediaPorts.contains(localPort) else { return false }
        var expected = peer
        expected.port = localPort
        return expected == remote
    }
}
#endif
