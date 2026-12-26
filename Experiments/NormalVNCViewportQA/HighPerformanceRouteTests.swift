#if os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT
import XCTest
import Darwin
import Foundation
import Security
import UIKit
@preconcurrency import NIO
@testable import Mac_Companion

@MainActor private extension HighPerformanceStartup {
    // Synchronous fake for decision tests only. The SSH tests exercise
    // opening and retiring an actual child while a Files read is pending.
    func completeRetirement(_ ticket: UUID, joined: Set<Resource>, startStandard: () -> Void) {
        if reserveStandard(ticket, joined: joined) {
            _ = deliverStandard(ticket, start: startStandard)
        }
    }
}

@MainActor final class HighPerformanceRouteTests: XCTestCase {
    private typealias Start = HighPerformanceStartup
    private typealias Route = HighPerformanceRoute
    private typealias Window = DesktopReplayWindow

    private struct Cases: Decodable {
        struct Size: Decodable {
            let preset: Int
            let viewport, pixels: [Int]
            let standardPixels: [Int]?
            let exact: Bool
        }
        let desktopSizes: [Size]
        struct Capabilities: Decodable { let list: [UInt8]; let decision: String }
        struct Datagram: Decodable { let peer: String; let local, remote: Int; let allow: Bool }
        struct Capacity: Decodable {
            let ports: [Int]
            let available, occupied, unknownError: String
        }
        let localMediaCapacity: Capacity
        let defaultAdmission: [String]
        let viewerBinding: [String: String]
        let selection, login, media, presentation, startupOnlyFallback, handoff, datagramTransfer: [String: String]
        let capability: [Capabilities]
        let udp: [Datagram]
    }

    private func cases() throws -> Cases {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-high-performance-v1", withExtension: "json"))
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    private static func address(_ port: Int, host: String = "192.168.1.20") throws -> SocketAddress {
        try SocketAddress(ipAddress: host, port: port)
    }

    private static func scoped(_ scope: UInt32, port: Int) throws -> SocketAddress {
        guard case let .v6(value) = try address(port, host: "fe80::3") else { throw DesktopKeyFailure.transport }
        var address = value.address
        address.sin6_scope_id = scope
        return SocketAddress(address)
    }

    private static var eligible: Route.Eligibility {
        .init(enabled: true, desktop: .virtual, network: .validatedLAN, testedDevice: true,
              decoderAvailable: true, pathGeneration: UUID())
    }

    private static func route(_ address: SocketAddress) throws -> Route {
        let layout = Start.Layout.resolve(preset: 2, viewportPixels: .zero)
        guard case let .attempt(route) = Route.select(verifiedPeer: address, screenPort: 5999, conditions: eligible, layout: layout)
        else { throw DesktopKeyFailure.transport }
        return route
    }

    private func decision(_ peer: SocketAddress?, _ conditions: Route.Eligibility,
                          layout: Start.Layout? = Start.Layout.resolve(preset: 2, viewportPixels: .zero)) -> String {
        switch Route.select(verifiedPeer: peer, screenPort: 5999, conditions: conditions, layout: layout) {
        case .attempt: return "attempt"
        case .standard: return "standard"
        case .stop: return "stop"
        }
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    func testAutomaticReturnPreservesIntentAndCannotRestartTwice() throws {
        for preset in [0, 4, 5] {
            let owner = Start.Owner(parent: UUID(), mac: UUID(), attempt: UUID(), account: "synthetic")
            let session = DesktopProtectedSession(startup: Start(owner: owner, route: try Self.route(Self.address(22)),
                                                               currentOwner: { owner }))
            let viewer = HostedVideoViewer()
            viewer.preventsAutomaticConnection = true
            viewer.savedUsername = owner.account
            viewer.savedPassword = "synthetic"
            viewer.loadViewIfNeeded()
            defer { viewer.stop() }
            let state = try XCTUnwrap(viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)
            _ = state.beginLogin()
            state.authenticated()
            viewer.session = session
            viewer.restoredDesktopSizePreset = preset
            viewer.preferredVirtualDesktopSizePreset = 2
            let pending = preset == 5 ? 4 : 5
            viewer.requestedVirtualDesktopSizePreset = pending
            session.deviceLandscapeViewportPixels = CGSize(width: 1900, height: 960)
            session.devicePortraitViewportPixels = CGSize(width: 960, height: 1900)
            viewer.testLandscapeViewport = CGSize(width: 1600, height: 800)
            viewer.testPortraitViewport = CGSize(width: 800, height: 1600)
            session.stop()
            viewer.setValue(CompanionVNCRecoveryPhase.replacing.rawValue, forKey: "recoveryPhase")
            var dials = 0
            viewer.connectHandler = { [weak viewer] _, _, _ in
                MainActor.assumeIsolated {
                    dials += 1
                    viewer?.restoredDisplayID = 42
                    viewer?.prepareConnection(with: CompanionVNCSession())
                }
            }
            XCTAssertTrue(viewer.restartPausedDesktop(session, retire: {}))
            XCTAssertTrue(viewer.reopeningPausedDesktop)
            let status = try XCTUnwrap(viewer.value(forKey: "status") as? UILabel)
            viewer.showConnectionProgress("Opening encrypted connection…")
            XCTAssertEqual(status.text, "Resuming desktop…")
            XCTAssertTrue(status.isHidden, "A fresh SSH dial must not bypass the resume indicator delay")
            XCTAssertEqual(viewer.requestedVirtualDesktopSizePreset, pending)
            // Device Portrait is iPhone-only. A restored portrait request on
            // iPad falls back to Balanced when no verified size is available.
            let portraitFallback = preset == Int(CompanionVNCDesktopPortrait) && UIDevice.current.userInterfaceIdiom != .phone
            XCTAssertEqual(viewer.value(forKeyPath: "displayHandoff.targetPreset") as? Int,
                           portraitFallback ? Int(CompanionVNCDesktopBalanced) : preset)
            XCTAssertEqual(viewer.value(forKeyPath: "displayHandoff.fallbackFromPreset") as? Int, portraitFallback ? preset : 0)
            if preset == 0 {
                XCTAssertNil(viewer.restoredDisplayID)
                let target = viewer.value(forKeyPath: "displayHandoff.monitorTarget") as? [String: Bool]
                XCTAssertEqual(target, ["main": true])
            } else if preset == 4 {
                XCTAssertEqual(viewer.session.deviceLandscapeViewportPixels, session.deviceLandscapeViewportPixels)
            } else {
                XCTAssertEqual(viewer.session.devicePortraitViewportPixels, session.devicePortraitViewportPixels)
            }
            viewer.becameInactive()
            viewer.background()
            viewer.foregrounded()
            XCTAssertFalse(viewer.reopeningPausedDesktop)
            XCTAssertEqual(dials, 1)
        }
    }

    func testForegroundOnlyReturnWarnsOnceUnlessWaitingForAPicture() throws {
        for (inputOnly, waiting) in [(false, false), (false, true), (true, false)] {
            let viewer = HostedVideoViewer()
            let panel = DirectConnectionPanelHost()
            viewer.connectionPanelHost = panel
            viewer.inputOnly = inputOnly
            viewer.preventsAutomaticConnection = true
            viewer.loadViewIfNeeded()
            defer { viewer.stop(); panel.close() }
            let session = SurfaceSession()
            viewer.session = session
            session.inputOnly = inputOnly
            if !inputOnly { viewer.setValue(UIImage(), forKey: "lastFramebuffer") }
            panel.close()
            let login = try XCTUnwrap(viewer.value(forKey: "login") as? UIView)
            login.isHidden = true
            viewer.setValue(true, forKey: "foreground")
            viewer.becameInactive()
            viewer.setValue(true, forKey: "textSendInterrupted")
            if waiting { viewer.setInlineReturnPending(true, for: session) }
            viewer.foregrounded()
            if waiting {
                XCTAssertNil(viewer.value(forKey: "recoveryController"))
                viewer.setInlineReturnPending(false, for: session)
            }
            let warning = try XCTUnwrap(viewer.value(forKey: "recoveryController") as? UIViewController)
            XCTAssertTrue(warning.parent === viewer)
            XCTAssertTrue(warning.view.isDescendant(of: viewer.view))
            XCTAssertTrue(login.isHidden)
            XCTAssertFalse(panel.isVisible)
            viewer.becameInactive()
            viewer.foregrounded()
            XCTAssertTrue(viewer.value(forKey: "recoveryController") as? UIViewController === warning)
            viewer.perform(NSSelectorFromString("acknowledgeTextSendWarning"))
            viewer.becameInactive()
            viewer.foregrounded()
            XCTAssertNil(viewer.value(forKey: "recoveryController"))
            XCTAssertTrue(login.isHidden)
            XCTAssertFalse(try XCTUnwrap(viewer.value(forKey: "controls") as? UIView).isHidden)
        }
    }

    func testInlineReturnWarnsOnInterruptedTextOnlyForCurrentOwner() throws {
        let viewer = CompanionVNCViewer()
        viewer.preventsAutomaticConnection = true
        viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let owner = Start.Owner(parent: UUID(), mac: UUID(), attempt: UUID(), account: "synthetic")
        let startup = Start(owner: owner, route: try Self.route(Self.address(22)), currentOwner: { owner })
        let session = DesktopProtectedSession(startup: startup)
        viewer.session = session
        viewer.setValue(true, forKey: "textSendInterrupted")
        viewer.setInlineReturnPending(true, for: session)
        XCTAssertNil(viewer.value(forKey: "recoveryController"))
        viewer.setInlineReturnPending(false, for: session)
        let warning = try XCTUnwrap(viewer.value(forKey: "recoveryController") as? UIViewController)
        viewer.setInlineReturnPending(false, for: session)
        XCTAssertTrue(viewer.value(forKey: "recoveryController") as? UIViewController === warning)
    }
#endif

    func testOnlyFreshMirrorCanRequestNativePixels() throws {
        var eligible = Self.eligible
        let peer = try Self.address(22)
        let mirror = Start.Layout.pendingMirror()
        let native = Start.Layout(id: UUID(), width: 2560, height: 1600, scale: 2, landscape: true, mirror: true)
        XCTAssertFalse(mirror.fitsMirror)
        XCTAssertFalse(native.fitsFixedProfile)
        XCTAssertTrue(native.fitsMirror)
        for (width, height, permitted) in [(5120, 2880, true), (2880, 5120, true),
                                            (5120, 2882, false), (5122, 1440, false), (5119, 2880, false)] {
            let display = Start.Layout(id: UUID(), width: width, height: height, scale: 2,
                                       landscape: width >= height, mirror: true)
            XCTAssertEqual(display.fitsMirror, permitted)
            XCTAssertFalse(Start.Layout(id: UUID(), width: width, height: height, scale: 2,
                                        landscape: width >= height).fitsFixedProfile)
        }
        XCTAssertFalse(native.matchesTarget(.init(id: UUID(), width: 2560, height: 1600, scale: 2, landscape: true)))
        XCTAssertEqual(decision(peer, eligible, layout: mirror), "standard")
        eligible.desktop = .mirror
        XCTAssertEqual(decision(peer, eligible, layout: mirror), "attempt")
        XCTAssertEqual(decision(peer, eligible, layout: native), "standard")
        XCTAssertEqual(decision(peer, eligible, layout: nil), "standard")
        eligible.desktop = .trackpad
        XCTAssertEqual(decision(peer, eligible, layout: mirror), "standard")
    }

    func testAdmissionOnEachLaunch() throws {
        let fixture = try cases()
        XCTAssertTrue(fixture.defaultAdmission.isEmpty)
        XCTAssertEqual(try decision(Self.address(22), .init()), "standard")
        for (scenario, expected) in fixture.selection {
            var conditions = Self.eligible
            var layout = Start.Layout.resolve(preset: 2, viewportPixels: .zero)
            var peer: SocketAddress? = try Self.address(22)
            switch scenario {
            case "verifiedExactVirtual": break
            case "closedGate": conditions.enabled = false
            case "mirror": conditions.desktop = .mirror
            case "trackpad": conditions.desktop = .trackpad
            case "unsupportedDecoder": conditions.decoderAvailable = false
            case "unsupportedSize": layout = Start.Layout.resolve(preset: 4, viewportPixels: .zero)
            case "adaptiveDeviceSize": layout = Start.Layout.resolve(preset: 4, viewportPixels: CGSize(width: 2360, height: 1640))
            case "untestedRoute": conditions.network = .untested
            case "missingPathGeneration": conditions.pathGeneration = nil
            case "untestedDevice": conditions.testedDevice = false
            case "loopback": peer = try Self.address(22, host: "127.0.0.1")
            case "unverifiedSSH": peer = nil
            default: return XCTFail(scenario)
            }
            XCTAssertEqual(decision(peer, conditions, layout: layout), expected, scenario)
        }
        for host in ["::1", "::ffff:127.0.0.7", "127.1.2.3", "100.64.0.42", "::ffff:100.64.0.42"] {
            XCTAssertEqual(try decision(Self.address(22, host: host), Self.eligible), "standard")
        }
        var vpn = Self.eligible
        vpn.network = .validatedVPN
        XCTAssertEqual(try decision(Self.address(22, host: "100.64.0.42"), vpn), "attempt")
        XCTAssertEqual(try decision(Self.address(22, host: "203.0.113.1"), vpn), "stop")
        XCTAssertEqual(try decision(Self.scoped(0, port: 22), vpn), "stop")
    }

    func testExactDimensionsAndOrientationBeforeKeyQuery() throws {
        let peer = try Self.address(22)
        let sizes = try cases().desktopSizes
        XCTAssertEqual(sizes.count, 23)
        for row in sizes {
            let viewport = CGSize(width: row.viewport[0], height: row.viewport[1])
            var standard = CompanionVNCDesktopSize()
            let resolved = CompanionVNCDesktopSizeForDeviceViewport(Int32(row.preset), viewport.width, viewport.height, &standard)
            XCTAssertEqual(resolved ? [Int(standard.width) * 2, Int(standard.height) * 2] : [],
                           row.standardPixels ?? row.pixels)
            let layout = Start.Layout.resolve(preset: row.preset, viewportPixels: viewport)
            XCTAssertEqual(layout.map { [$0.width, $0.height] } ?? [], row.pixels)
            if let layout {
                XCTAssertEqual(layout.scale, 2)
                XCTAssertEqual(layout.landscape, row.preset != 5)
                let fresh = try XCTUnwrap(Start.Layout.resolve(preset: row.preset, viewportPixels: viewport))
                XCTAssertNotEqual(layout, fresh)
                XCTAssertTrue(layout.matchesTarget(fresh))
                XCTAssertFalse(layout.matchesTarget(.init(id: layout.id, width: layout.width, height: layout.height,
                                                         scale: layout.scale, landscape: !layout.landscape)))
                XCTAssertFalse(layout.matchesTarget(.init(id: layout.id, width: layout.width + 16, height: layout.height,
                                                         scale: layout.scale, landscape: layout.landscape)))
                XCTAssertFalse(layout.matchesTarget(.init(id: layout.id, width: layout.width, height: layout.height,
                                                         scale: 1, landscape: layout.landscape)))
            }
            XCTAssertEqual(decision(peer, Self.eligible, layout: layout), row.exact ? "attempt" : "standard")
        }
        XCTAssertNil(Start.Layout.resolve(preset: Int.max, viewportPixels: .zero))
        XCTAssertNil(Start.Layout.resolve(preset: 5, viewportPixels: CGSize(width: CGFloat.nan, height: 2000)))
        for invalid in [
            Start.Layout(id: UUID(), width: Int.max, height: Int.max, scale: 2, landscape: true),
            Start.Layout(id: UUID(), width: 2560, height: 1600, scale: 1, landscape: true),
            Start.Layout(id: UUID(), width: 2560, height: 1600, scale: 2, landscape: false),
            Start.Layout(id: UUID(), width: 3008, height: 2000, scale: 2, landscape: true)
        ] {
            XCTAssertEqual(decision(peer, Self.eligible, layout: invalid), "standard")
        }
    }

    func testUnsupportedResizeKeepsInputAndLastVerifiedLayout() throws {
        let trial = try Trial(Self.publicKey())
        try trial.configure()
        try trial.ready()
        trial.video()
        trial.present()
        let start = trial.start
        let old = start.layout
        // An incoming unaligned size cannot be silently adapted after negotiation.
        let unsupported = Start.Layout(id: UUID(), width: 2728, height: 2048, scale: 2, landscape: true)
        XCTAssertFalse(start.changeLayout(unsupported, now: trial.time))
        XCTAssertEqual(start.layout, old)
        XCTAssertTrue(start.policyAllowsInput)
        let portrait = try XCTUnwrap(Start.Layout.resolve(preset: 5, viewportPixels: CGSize(width: 2732, height: 2048)))
        XCTAssertTrue(start.changeLayout(portrait, now: trial.time))
        XCTAssertFalse(start.policyAllowsInput)
        trial.video()
        trial.present("wrongOrientation")
        XCTAssertFalse(start.policyAllowsInput)
        trial.present()
        XCTAssertTrue(start.policyAllowsInput)
        XCTAssertEqual(trial.saves, 1)
        XCTAssertEqual(trial.standards, 0)
    }

#if MACCOMPANION_PROTECTED_TRANSPORT_QA
    func testLiveSizesRequireFreshPresentationEvenWhenReturningToOriginalPixels() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-hp-route-probe-v1", withExtension: "json"))
        let vectors = try JSONDecoder().decode(PictureVectors.self, from: Data(contentsOf: url))
        let rule = vectors.iosTransportQA.liveVirtualResize
        let trial = try Trial(Self.publicKey())
        try trial.configure()
        try trial.ready()
        trial.video()
        trial.present()
        let start = trial.start
        let initial = start.layout
        var prior = initial
        var media = rule.firstVirtualGeneration
        let control = start.generation
        for change in rule.switches {
            XCTAssertEqual(change.previous, media)
            XCTAssertEqual(change.next, media + 1)
            media = change.next
            guard change.pixels.count == 2 else { return XCTFail("Expected a width and height") }
            let target = Start.Layout(id: UUID(), width: change.pixels[0], height: change.pixels[1], scale: 2,
                                      landscape: change.pixels[0] >= change.pixels[1])
            XCTAssertTrue(start.changeLayout(target, now: trial.time))
            XCTAssertFalse(start.changeLayout(prior, now: trial.time))
            start.authenticatedVideo(generation: control, layoutID: prior.id, now: trial.time)
            trial.present()
            XCTAssertFalse(start.policyAllowsInput)
            trial.video()
            for stale in [prior, initial] {
                let frame = Start.Presentation(attempt: start.owner.attempt, generation: control, layout: stale,
                                               attached: true, complete: true, displayed: true)
                start.simulatePresentation(frame, now: trial.time) { XCTFail("Repeated save") }
                XCTAssertFalse(start.policyAllowsInput)
            }
            trial.present()
            XCTAssertTrue(start.policyAllowsInput)
            XCTAssertEqual(start.generation, control)
            XCTAssertEqual(start.layout, target)
            prior = target
        }
        XCTAssertTrue(prior.matchesTarget(initial))
        XCTAssertNotEqual(prior.id, initial.id)
        XCTAssertEqual(trial.submits, 1)
        XCTAssertEqual(trial.saves, 1)
        XCTAssertEqual(trial.standards, 0)
    }
#endif

    func testCapabilityRequiresExactPositiveEvidence() throws {
        for row in try cases().capability {
            let result: String
            do {
                let types = try DesktopSecurityTypes(row.list)
                result = types.macAuthentication ? (types.standard ? "keyAndStandard" : "keyOnly") : "standardOnly"
            } catch DesktopKeyFailure.capability { result = "stop" }
            XCTAssertEqual(result, row.decision)
        }
    }

    func testConnectedEndpointsIncludingIPv6ScopeAndCustomControlPort() throws {
        for row in try cases().udp {
            let route = try Self.route(Self.scoped(3, port: 22))
            let peer: SocketAddress
            switch row.peer {
            case "same": peer = try Self.scoped(3, port: row.remote)
            case "other": peer = try Self.address(row.remote, host: "fd00::3")
            case "loopback": peer = try Self.address(row.remote, host: "::1")
            case "changedScope": peer = try Self.scoped(4, port: row.remote)
            default: return XCTFail(row.peer)
            }
            XCTAssertEqual(route.allowsMedia(localPort: row.local, remote: peer), row.allow)
        }
        let route = try Self.route(Self.address(2222))
        XCTAssertTrue(try route.matchesControl(Self.address(5999)))
        XCTAssertFalse(try route.allowsMedia(localPort: 5999, remote: Self.address(5999)))
        XCTAssertFalse(try route.matchesControl(Self.address(5999, host: "::ffff:192.168.1.20")))
    }

    // Generate transient keys. The indexed cases describe decisions, not
    // fixed private material or an additional corpus of cryptographic vectors.
    private static func publicKey(bits: Int = 2048) throws -> DesktopPublicKey {
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                                      kSecAttrKeySizeInBits: bits] as CFDictionary, nil))
        let exported = try XCTUnwrap(SecKeyCopyExternalRepresentation(try XCTUnwrap(SecKeyCopyPublicKey(key)), nil))
        return try decode(exported as Data)
    }

    private static func decode(_ data: Data, mutation: String = "") throws -> DesktopPublicKey {
        func length(_ count: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(count).bigEndian) { Array($0) } }
        var body = [1, 0] + length(data.count) + Array(data) + [0]
        var prefix = length(body.count)
        switch mutation {
        case "": break
        case "wrongVersion": body[0] = 2
        case "wrongTrailer": body[body.count - 1] = 1
        case "extraBodyBytes": body.append(0); prefix = length(body.count)
        case "wrongInnerLength": body[5] ^= 1
        case "invalidKey": body[6] = 0
        case "truncatedKey": body.removeLast()
        case "oversizeKey": prefix = length(8193)
        default: XCTFail(mutation)
        }
        return try .init(prefix: prefix, body: body)
    }

    @MainActor private final class Trial {
        let start: Start
        let stream = NSObject()
        let key: DesktopPublicKey
        var time = ContinuousClock.now
        private final class Lease { var current: Start.Owner? }
        private let lease = Lease()
        var submits = 0
        var saves = 0
        var standards = 0

        init(_ key: DesktopPublicKey, scoped: Bool = false) throws {
            self.key = key
            let owner = Start.Owner(parent: UUID(), mac: UUID(), attempt: UUID(), account: "synthetic")
            lease.current = owner
            let peer = try scoped ? HighPerformanceRouteTests.scoped(3, port: 22) : HighPerformanceRouteTests.address(22)
            start = try Start(owner: owner, route: HighPerformanceRouteTests.route(peer),
                              currentOwner: { [lease] in lease.current })
        }

        func revoke() { lease.current = nil }
        func replace(_ field: String = "parent") {
            let owner = start.owner
            lease.current = .init(parent: field == "parent" ? UUID() : owner.parent,
                                  mac: field == "changedMac" ? UUID() : owner.mac,
                                  attempt: field == "changedAttempt" ? UUID() : owner.attempt,
                                  account: field == "changedAccount" ? "different" : owner.account)
        }

        func reference(standard: Bool = true) throws {
            let query = try XCTUnwrap(start.beginQuery())
            start.finishQuery(query, reply: .key(key, standard: standard))
        }

        func connect() throws { try start.connected(stream, actual: HighPerformanceRouteTests.address(5999)) }

        func login(_ direct: DesktopPublicKey? = nil, on connection: NSObject? = nil) {
            start.submitLogin(on: connection ?? stream, reply: .key(direct ?? key, standard: true)) { submits += 1 }
        }

        func configure() throws {
            try reference()
            try connect()
            login()
            start.loginResult(.existingDesktop, on: stream)
            start.confirmControl(.verifiedCurrent, on: stream, generation: start.generation)
            XCTAssertEqual(start.phase, .configuring)
        }

        func ready() throws {
            let peer = try HighPerformanceRouteTests.address(5901)
            start.openDatagram(generation: start.generation, local: 5901, remote: peer, make: { target, port in
                let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
                guard fd >= 0 else { throw DesktopMediaSocket.Failure.transport }
                return .init(owning: fd, localPort: port, peer: target)
            }, adopt: { fd in
                Darwin.close(fd)
                return true
            })
            start.mediaReady(generation: start.generation, local: 5901, remote: peer,
                             now: time, budget: .seconds(1), presentationBudget: .seconds(3))
        }

        func expire() { start.noMediaTimer(generation: start.generation, now: time + .seconds(2)) }
        func video() { start.authenticatedVideo(generation: start.generation, layoutID: start.layout.id, now: time) }

        func present(_ scenario: String = "activeCurrentCompletePresentation") {
            let expected = start.layout
            let layout = Start.Layout(id: scenario == "oldLayout" ? UUID() : expected.id,
                                      width: scenario == "wrongSize" ? 1920 : expected.width, height: expected.height,
                                      scale: scenario == "wrongScale" ? 1 : expected.scale,
                                      landscape: scenario == "wrongOrientation" ? !expected.landscape : expected.landscape)
            let frame = Start.Presentation(attempt: scenario == "staleAttempt" ? UUID() : start.owner.attempt,
                                           generation: scenario == "staleGeneration" ? UUID() : start.generation,
                                           layout: layout, attached: scenario != "detachedLayer",
                                           complete: scenario != "band", displayed: scenario != "readyLayerOnly")
            start.simulatePresentation(frame, now: time) { saves += 1 }
        }

        func join(missing: Start.Resource? = nil) {
            guard case let .retiring(ticket) = start.phase else { return }
            var resources = Set(Start.Resource.allCases)
            if let missing { resources.remove(missing) }
            for _ in 0..<2 {
                start.completeRetirement(ticket, joined: resources) { standards += 1 }
            }
        }

        var outcome: String {
            if standards == 1 && start.phase == .standard { return "standardOnce" }
            if standards == 0 && start.phase == .stopped { return "stop" }
            if standards == 0 && start.phase == .recovering { return "recoverSameEngine" }
            return "unresolved"
        }
    }

    func testLoginOnlyOnceOnOriginalCheckedStream() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().login {
            let trial = try Trial(key, scoped: scenario == "differentScope")
            let start = trial.start
            switch scenario {
            case "unapprovedSSH": trial.revoke(); XCTAssertNil(start.beginQuery())
            case "changedSSH": trial.replace(); XCTAssertNil(start.beginQuery())
            case "deniedForward": _ = start.beginQuery(); start.fail(.forwarding)
            case "missingReference": _ = start.beginQuery()
            case "staleReference":
                _ = start.beginQuery()
                start.finishQuery(UUID(), reply: .key(key, standard: true))
            default:
                try trial.reference()
            }
            let actual: SocketAddress
            switch scenario {
            case "differentPeer": actual = try Self.address(5999, host: "192.168.1.21")
            case "differentFamily": actual = try Self.address(5999, host: "::ffff:192.168.1.20")
            case "differentScope": actual = try Self.scoped(4, port: 5999)
            case "differentPort": actual = try Self.address(5900)
            default: actual = try Self.address(5999)
            }
            start.connected(trial.stream, actual: actual)
            switch scenario {
            case "staleOwner": trial.replace()
            case "changedAccount", "changedMac", "changedAttempt": trial.replace(scenario)
            case "cancelBeforeLogin": start.fail(.cancelled)
            case "parentLost": trial.revoke()
            case "invalidKey", "wrongVersion", "wrongTrailer", "extraBodyBytes", "wrongInnerLength",
                 "oversizeKey", "truncatedKey", "weakKey":
                do {
                    _ = try scenario == "weakKey" ? Self.publicKey(bits: 1024) : Self.decode(key.der, mutation: scenario)
                    XCTFail("Accepted \(scenario)")
                } catch is DesktopKeyFailure { start.fail(.malformed) }
            case "missingReference", "staleReference", "unapprovedSSH", "changedSSH", "deniedForward",
                 "differentPeer", "differentFamily", "differentScope", "differentPort", "changedKey", "newStream",
                 "sameOwnerLiveStreamExactKey", "reusedComparison", "loginDenied", "sessionChoice", "unprovenControl": break
            default: return XCTFail(scenario)
            }
            trial.login(try scenario == "changedKey" ? Self.publicKey() : key, on: scenario == "newStream" ? NSObject() : nil)
            var permitted = trial.submits
            switch scenario {
            case "reusedComparison":
                trial.login()
                permitted = trial.submits - 1
            case "loginDenied", "sessionChoice", "unprovenControl":
                XCTAssertEqual(trial.submits, 1)
                let result: Start.Authentication = scenario == "loginDenied" ? .denied :
                    (scenario == "sessionChoice" ? .requiresChoice : .existingDesktop)
                start.loginResult(result, on: trial.stream)
                start.confirmControl(.unconfirmed, on: trial.stream, generation: start.generation)
                XCTAssertEqual(start.phase, .stopped)
                permitted = start.phase == .stopped ? 0 : 1
            default: break
            }
            trial.join()
            XCTAssertEqual(permitted == 0 ? "stop" : "continue", expected, scenario)
            XCTAssertLessThanOrEqual(trial.submits, 1)
            XCTAssertEqual(trial.standards, 0, scenario)
            XCTAssertFalse(start.policyAllowsInput)
        }
    }

    func testLocalCapacityBeforeSelectionIsFreshAndUsesOnlyTheVerifiedFamily() throws {
        let fixture = try cases().localMediaCapacity
        for host in ["10.0.0.10", "fd00::7"] {
            let peer = try Self.address(22, host: host)
            for conflict in fixture.ports {
                var checked = [Int]()
                let available = try DesktopMediaSocket.hasLocalCapacity(for: peer) { target, port in
                    XCTAssertEqual(target, peer)
                    checked.append(port)
                    if port == conflict { throw DesktopMediaSocket.Failure.occupied }
                }
                XCTAssertEqual(available ? "attempt" : "originalStandard", fixture.occupied)
                XCTAssertEqual(checked, fixture.ports.filter { $0 <= conflict })
                checked.removeAll()
                let next = try DesktopMediaSocket.hasLocalCapacity(for: peer) { _, port in checked.append(port) }
                XCTAssertEqual(next ? "attempt" : "originalStandard", fixture.available)
                XCTAssertEqual(checked, fixture.ports)
            }
            XCTAssertThrowsError(try DesktopMediaSocket.hasLocalCapacity(for: peer) { _, _ in
                throw DesktopMediaSocket.Failure.transport
            }) { error in
                guard case DesktopMediaSocket.Failure.transport = error else { return XCTFail("Wrong failure") }
                XCTAssertEqual(fixture.unknownError, "stop")
            }
        }
    }

    // Exercise only the descriptor primitive with an OS-assigned local
    // port. Route admission rejects loopback. No payload is transmitted.
    func testKernelDatagramEndpointsBusyPortAndClosureOnBothFamilies() throws {
        for host in ["127.0.0.1", "::1"] {
            let loopback = try Self.address(0, host: host)
            let fd = Darwin.socket(host == "::1" ? AF_INET6 : AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { throw DesktopMediaSocket.Failure.transport }
            var held = true
            defer { if held { Darwin.close(fd) } }
            guard loopback.withSockAddr({ Darwin.bind(fd, $0, socklen_t($1)) }) == 0 else {
                throw DesktopMediaSocket.Failure.transport
            }
            var address = sockaddr_storage()
            var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let assigned = try withUnsafeMutablePointer(to: &address) { ptr in
                let result = ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
                guard result == 0 else { throw DesktopMediaSocket.Failure.transport }
                if host == "::1" {
                    return ptr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { SocketAddress($0.pointee) }
                }
                return ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { SocketAddress($0.pointee) }
            }
            let port = try XCTUnwrap(assigned.port)
            XCTAssertGreaterThan(port, 0)
            XCTAssertThrowsError(try DesktopMediaSocket.checkLocalPort(for: assigned, port: port)) { error in
                guard case DesktopMediaSocket.Failure.occupied = error else { return XCTFail("Expected occupied") }
            }
            XCTAssertThrowsError(try DesktopMediaSocket.connect(to: assigned, port: port)) { error in
                guard case DesktopMediaSocket.Failure.occupied = error else { return XCTFail("Incorrect port error") }
            }
            held = false
            XCTAssertEqual(Darwin.close(fd), 0)
            try DesktopMediaSocket.checkLocalPort(for: assigned, port: port)
            let lease = try DesktopMediaSocket.connect(to: assigned, port: port)
            XCTAssertEqual(lease.localPort, port)
            XCTAssertEqual(lease.peer, assigned)
            XCTAssertFalse(lease.transfer { _ in false })
            let fresh = try DesktopMediaSocket.connect(to: assigned, port: port)
            XCTAssertTrue(fresh.transfer { fd in
                XCTAssertEqual(fcntl(fd, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
                XCTAssertEqual(Darwin.close(fd), 0)
                return true
            })
        }
    }

    func testDatagramTransferHasOneOwnerOnEveryExit() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().datagramTransfer {
            let trial = try Trial(key)
            let start = trial.start
            if scenario == "beforeControl" {
                try trial.reference()
                try trial.connect()
                trial.login()
                start.loginResult(.existingDesktop, on: trial.stream)
            } else {
                try trial.configure()
            }
            let remote = try Self.address(5901)
            let generation = start.generation
            var opened: Int32 = -1
            var calls = 0
            var adoptions = 0
            let make: (SocketAddress, Int) throws -> DesktopMediaSocket = { peer, port in
                calls += 1
                XCTAssertEqual(peer, remote)
                XCTAssertEqual(port, 5901)
                if scenario == "busyPort" { throw DesktopMediaSocket.Failure.occupied }
                if scenario == "unclassifiedError" { throw DesktopMediaSocket.Failure.transport }
                opened = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
                guard opened >= 0 else { throw DesktopMediaSocket.Failure.transport }
                if scenario == "cancelBeforeTransfer" { start.fail(.cancelled) }
                if scenario == "staleBeforeTransfer" { start.rotateKeys() }
                return DesktopMediaSocket(owning: opened, localPort: scenario == "wrongLocalPort" ? 5902 : port,
                                          peer: try scenario == "redirect" ? Self.address(port, host: "192.168.1.21") : peer)
            }
            let adopt: (Int32) -> Bool = { fd in
                adoptions += 1
                XCTAssertEqual(fd, opened)
                return scenario != "rejected"
            }
            let outcome: String
            if scenario == "secondTransfer" {
                let socket = try make(remote, 5901)
                XCTAssertTrue(socket.transfer(to: adopt))
                XCTAssertFalse(socket.transfer(to: adopt))
                XCTAssertEqual(adoptions, 1)
                XCTAssertEqual(Darwin.close(opened), 0)
                outcome = "ignore"
            } else {
                if scenario == "oldGeneration" { start.rotateKeys() }
                start.openDatagram(generation: generation, local: 5901, remote: remote, make: make, adopt: adopt)
                if scenario == "duplicatePort" {
                    start.openDatagram(generation: generation, local: 5901, remote: remote, make: make, adopt: adopt)
                }
                XCTAssertEqual(calls, ["beforeControl", "oldGeneration"].contains(scenario) ? 0 : 1)
                switch scenario {
                case "accepted", "duplicatePort":
                    XCTAssertEqual(adoptions, 1)
                    XCTAssertEqual(Darwin.close(opened), 0)
                    outcome = start.phase == .configuring ? "transfer" : trial.outcome
                case "staleBeforeTransfer", "cancelBeforeTransfer", "rejected", "wrongLocalPort", "redirect":
                    XCTAssertEqual(adoptions, scenario == "rejected" ? 1 : 0)
                    XCTAssertGreaterThanOrEqual(opened, 0)
                    XCTAssertEqual(fcntl(opened, F_GETFD), -1)
                    XCTAssertEqual(errno, EBADF)
                    if scenario != "staleBeforeTransfer" { XCTAssertEqual(start.phase, .stopped) }
                    outcome = ["wrongLocalPort", "redirect"].contains(scenario) ? trial.outcome : "close"
                case "oldGeneration": outcome = start.phase == .verifying ? "ignore" : "unexpected transition"
                case "busyPort", "unclassifiedError", "beforeControl":
                    trial.join()
                    outcome = trial.outcome
                default: return XCTFail(scenario)
                }
            }
            XCTAssertEqual(outcome, expected, scenario)
        }
    }

    func testMediaWindowAndProtection() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().media {
            let generation = UUID()
            let context = Window.Context(generation: generation, source: 4, direction: .incoming, kind: .video)
            var window = Window(context: context)
            XCTAssertTrue(window.accept(100, from: context, protection: .authenticated))
            var origin = context
            var protection = Window.Protection.authenticated
            var index: UInt64 = 101
            switch scenario {
            case "authenticatedFresh": break
            case "wrongContext": origin = .init(generation: generation, source: 4, direction: .incoming, kind: .feedback)
            case "oldGeneration": origin = .init(generation: UUID(), source: 4, direction: .incoming, kind: .video)
            case "wrongDirection": origin = .init(generation: generation, source: 4, direction: .outgoing, kind: .video)
            case "wrongSource": origin = .init(generation: generation, source: 5, direction: .incoming, kind: .video)
            case "duplicate": index = 100
            case "replay":
                XCTAssertTrue(window.accept(99, from: context, protection: .authenticated))
                index = 99
            case "windowEdge": index = 37
            case "beyondWindow": index = 36
            case "indexOverflow": index = 1 << 48
            case "plaintext": protection = .plaintext
            case "badTag": protection = .invalidTag
            case "unprotectedFeedback", "integrityFailure", "staleControlAfterRotation":
                let trial = try Trial(key)
                try trial.configure()
                if scenario == "staleControlAfterRotation" {
                    let old = trial.start.generation
                    trial.start.rotateKeys()
                    trial.start.confirmControl(.verifiedCurrent, on: trial.stream, generation: old)
                    try trial.ready()
                } else {
                    trial.start.fail(.integrity)
                }
                trial.expire()
                trial.join()
                XCTAssertEqual(trial.outcome, expected, scenario)
                continue
            default: return XCTFail(scenario)
            }
            let accepted = window.accept(index, from: origin, protection: protection)
            XCTAssertEqual(accepted ? "accept" : "discard", expected, scenario)
            XCTAssertEqual(window.accept(101, from: context, protection: .authenticated), index != 101 || !accepted)
            XCTAssertFalse(window.accept(100, from: context, protection: .authenticated))
        }
        let context = Window.Context(generation: UUID(), source: 0, direction: .outgoing, kind: .feedback)
        var window = Window(context: context)
        XCTAssertFalse(window.accept(1 << 31, from: context, protection: .authenticated))
        XCTAssertTrue(window.accept(0, from: context, protection: .authenticated))
        XCTAssertTrue(window.accept((1 << 31) - 1, from: context, protection: .authenticated))
        XCTAssertFalse(window.accept(0, from: context, protection: .authenticated))
    }

    func testOnlyActualCurrentPresentationCommits() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().presentation {
            let trial = try Trial(key)
            if scenario == "socket" {
                try trial.reference()
                try trial.connect()
            } else {
                try trial.configure()
                if scenario != "offer" { try trial.ready() }
                switch scenario {
                case "keepalive", "offer", "darkSampleAlone": break
                case "staleOwner": trial.video(); trial.revoke()
                case "band", "oldLayout", "detachedLayer", "wrongScale", "readyLayerOnly",
                     "wrongOrientation", "wrongSize", "staleGeneration", "staleAttempt",
                     "activeCurrentCompletePresentation": trial.video()
                default: return XCTFail(scenario)
                }
            }
            XCTAssertFalse(trial.start.policyAllowsInput)
            trial.present(scenario)
            trial.present(scenario)
            XCTAssertEqual(trial.start.policyAllowsInput ? "commitOnce" : "covered", expected, scenario)
            XCTAssertFalse(trial.start.admitsInput, "A policy decision alone cannot permit live input")
            XCTAssertEqual(trial.saves, expected == "commitOnce" ? 1 : 0, scenario)
        }
    }

    func testEveryStartupFailure() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().startupOnlyFallback {
            let trial = try Trial(key)
            let start = trial.start
            switch scenario {
            case "validNoType33":
                let ticket = try XCTUnwrap(start.beginQuery())
                start.finishQuery(ticket, reply: .standardOnly)
            case "directTCPRefused": try trial.reference(); start.fail(.refused)
            case "udpUnavailable": try trial.configure(); start.fail(.udpUnavailable)
            case "protectedSetupNoVideo": try trial.configure(); try trial.ready(); trial.expire()
            case "exactGeometryUnavailable": try trial.configure(); start.fail(.exactGeometryUnavailable)
            case "decoderCannotStart": try trial.configure(); try trial.ready(); start.fail(.decoderUnavailable)
            case "timeoutUnknownStage": try trial.reference(); start.fail(.unknown)
            case "darkPixels": try trial.configure(); try trial.ready(); trial.video(); start.fail(.unknown)
            case "malformedCapability": _ = start.beginQuery(); start.fail(.malformed)
            case "mediaIntegrity": try trial.configure(); try trial.ready(); start.fail(.integrity)
            case "sshTrustFailure": start.fail(.trust)
            case "peerMismatch": try trial.reference(); try start.connected(trial.stream, actual: Self.address(5900))
            case "keyMismatch": try trial.reference(); try trial.connect(); try trial.login(Self.publicKey())
            case "loginRejected", "sessionDecision":
                try trial.reference()
                try trial.connect()
                trial.login()
                start.loginResult(scenario == "loginRejected" ? .denied : .requiresChoice, on: trial.stream)
            case "forwardDenied": _ = start.beginQuery(); start.fail(.forwarding)
            case "background", "removed", "accessLost":
                try trial.configure()
                try trial.ready()
                trial.revoke()
                trial.expire()
            case "cancelled": try trial.configure(); start.fail(.cancelled)
            case "unknown": try trial.configure(); start.fail(.unknown)
            default: return XCTFail(scenario)
            }
            trial.expire()
            trial.join()
            trial.present()
            XCTAssertEqual(trial.outcome, expected, scenario)
            XCTAssertEqual(trial.saves, 0)
            XCTAssertFalse(start.policyAllowsInput)
            XCTAssertLessThanOrEqual(trial.submits, 1)
        }
    }

    func testCleanupAndLateCallbacks() throws {
        let key = try Self.publicKey()
        for (scenario, expected) in try cases().handoff {
            let trial = try Trial(key)
            let start = trial.start
            var result: String
            switch scenario {
            case "presentationTimeout", "afterResizeTimeout":
                try trial.configure()
                try trial.ready()
                trial.video()
                let old = start.layout
                if scenario == "afterResizeTimeout" {
                    trial.present()
                    let new = try XCTUnwrap(Start.Layout.resolve(preset: 1, viewportPixels: .zero))
                    XCTAssertTrue(start.changeLayout(new, now: trial.time))
                    XCTAssertFalse(start.policyAllowsInput)
                    start.authenticatedVideo(generation: start.generation, layoutID: old.id, now: trial.time)
                    trial.present()
                    XCTAssertFalse(start.policyAllowsInput)
                }
                start.authenticatedVideo(generation: start.generation, layoutID: start.layout.id,
                                         now: trial.time + .seconds(2))
                start.presentationTimer(generation: start.generation, layoutID: start.layout.id,
                                        now: trial.time + .seconds(3))
                trial.join()
                result = trial.outcome
            case "afterPresentation":
                try trial.configure()
                try trial.ready()
                trial.video()
                trial.present()
                start.fail(.decoderUnavailable)
                trial.expire()
                trial.join()
                result = trial.outcome
                XCTAssertEqual(trial.saves, 1)
            case "missingStandardSupport":
                try trial.reference(standard: false)
                start.fail(.refused)
                trial.join()
                result = trial.outcome
            case "refusalDuringLogin":
                try trial.reference()
                try trial.connect()
                trial.login()
                start.fail(.refused)
                trial.join()
                result = trial.outcome
            case "earlyTimer", "timerAfterVideo", "lateTimer":
                try trial.configure()
                try trial.ready()
                let generation = start.generation
                if scenario == "timerAfterVideo" { trial.video() }
                if scenario == "lateTimer" { start.rotateKeys() }
                let phase = start.phase
                start.noMediaTimer(generation: generation, now: trial.time + .milliseconds(scenario == "earlyTimer" ? 10 : 2000))
                trial.join()
                result = phase == start.phase && trial.standards == 0 ? "ignore" : "unexpected transition"
            default:
                try trial.configure()
                try trial.ready()
                let retiring = start.generation
                trial.expire()
                guard case let .retiring(ticket) = start.phase else { return XCTFail(scenario) }
                start.completeRetirement(UUID(), joined: Set(Start.Resource.allCases)) { XCTFail("Stale cleanup") }
                var joined = Set(Start.Resource.allCases)
                var launches = 0
                switch scenario {
                case "allResourcesJoinedSameHealthyParent": break
                case "parentLost": trial.revoke()
                case "parentReplaced": trial.replace()
                case "childWatchdogFired": joined.remove(.channel)
                case "mediaStillOpen": joined.remove(.udp)
                case "displayCleanupUncertain": joined.remove(.display)
                case "integrityDuringRetirement": start.mediaFailure(.integrity, generation: retiring)
                case "integrityDuringStandardOpening", "cancelDuringStandardOpening",
                     "revokedDuringStandardOpening", "duplicateDuringStandardOpening":
                    XCTAssertTrue(start.reserveStandard(ticket, joined: joined))
                    XCTAssertFalse(start.reserveStandard(ticket, joined: joined))
                    XCTAssertFalse(start.deliverStandard(UUID()) { XCTFail("Wrong ticket") })
                    switch scenario {
                    case "integrityDuringStandardOpening": start.mediaFailure(.integrity, generation: retiring)
                    case "cancelDuringStandardOpening": start.fail(.cancelled)
                    case "revokedDuringStandardOpening": trial.revoke()
                    default: break
                    }
                    _ = start.deliverStandard(ticket) { launches += 1 }
                    XCTAssertFalse(start.deliverStandard(ticket) { launches += 1 })
                case "afterCancellation": start.fail(.cancelled)
                case "alreadyFellBack": trial.join(); XCTAssertEqual(trial.standards, 1)
                default: return XCTFail(scenario)
                }
                start.completeRetirement(ticket, joined: joined) { launches += 1 }
                start.completeRetirement(ticket, joined: Set(Start.Resource.allCases)) { launches += 1 }
                XCTAssertLessThanOrEqual(launches + trial.standards, 1)
                result = launches == 1 ? "standardOnce" : "stop"
                if scenario != "alreadyFellBack" && launches == 0 { XCTAssertEqual(start.phase, .stopped) }
            }
            XCTAssertEqual(result, expected, scenario)
            XCTAssertFalse(start.policyAllowsInput)
        }
    }

    func testCancellationRevokesEveryStageAndAllDelayedWork() throws {
        let key = try Self.publicKey()
        for stage in 0...9 {
            let trial = try Trial(key)
            let start = trial.start
            let generation = start.generation
            func cancel(_ step: Int) { if step == stage { start.fail(.cancelled) } }
            cancel(0)
            let id = start.beginQuery()
            cancel(1)
            if let id { start.finishQuery(id, reply: .key(key, standard: true)) }
            cancel(2)
            try trial.connect()
            cancel(3)
            trial.login()
            cancel(4)
            start.loginResult(.existingDesktop, on: trial.stream)
            cancel(5)
            start.confirmControl(.verifiedCurrent, on: trial.stream, generation: generation)
            cancel(6)
            try trial.ready()
            cancel(7)
            if stage == 9 { trial.expire() } else { trial.video() }
            cancel(8)
            cancel(9)
            trial.join()
            trial.present()
            start.noMediaTimer(generation: generation, now: trial.time + .seconds(5))
            XCTAssertEqual(trial.outcome, "stop")
            XCTAssertEqual(trial.saves, 0)
            XCTAssertFalse(start.policyAllowsInput)
            XCTAssertEqual(trial.submits, stage <= 3 ? 0 : 1)
        }
    }

    func testControlRotationCoversUntilNewFrameAndDoesNotSaveAgain() throws {
        let trial = try Trial(Self.publicKey())
        let start = trial.start
        try trial.configure()
        try trial.ready()
        trial.video()
        trial.present()
        XCTAssertTrue(start.policyAllowsInput)
        let old = start.generation
        start.rotateKeys()
        XCTAssertFalse(start.policyAllowsInput)
        start.authenticatedVideo(generation: old, layoutID: start.layout.id, now: trial.time)
        trial.present()
        XCTAssertFalse(start.policyAllowsInput)
        start.confirmControl(.verifiedCurrent, on: trial.stream, generation: start.generation)
        try trial.ready()
        start.authenticatedVideo(generation: old, layoutID: start.layout.id, now: trial.time)
        start.mediaFailure(.udpUnavailable, generation: old)
        start.mediaFailure(.integrity, generation: old)
        trial.present()
        XCTAssertFalse(start.policyAllowsInput)
        trial.video()
        trial.present()
        XCTAssertTrue(start.policyAllowsInput)
        XCTAssertEqual(trial.saves, 1)
        trial.revoke()
        XCTAssertFalse(start.policyAllowsInput)
    }
}

// A real hosted viewer and Core Video buffers. Only the Metal receipt is
// injected. The Simulator SDK cannot report a displayed drawable.
@MainActor private extension HighPerformanceRouteTests {
    typealias Video = HighPerformanceVideo

#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    private func checkPictureInPicture(_ scenario: String, video: Video, binding: Video.Binding,
                                       surface: DesktopVideoSurface, buffer: CVPixelBuffer) async throws {
        let key = DesktopPictureInPicture.key
        let previous = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        defer {
            video.stopPictureInPicture()
            UserDefaults.standard.set(previous, forKey: key)
        }
        var attempts = 0
        var created = 0
        video.makePlayer = {
            let player = DesktopPictureInPicture()
            player.testRenderer = HostedPiPRenderer()
            player.testActivation = {
                attempts += 1
                if scenario == "pipAudio" && attempts == 1 { throw POSIXError(.EIO) }
            }
            created += 1
            return player
        }
        var second: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, Int(surface.pixelSize.width), Int(surface.pixelSize.height),
            kCVPixelFormatType_32BGRA, nil, &second), kCVReturnSuccess)
        let newer = try XCTUnwrap(second)
        XCTAssertTrue(surface.enqueue([binding.band(buffer: newer, origin: .zero, update: 2)]))
        surface.presented(1, time: 1)
        let first = try XCTUnwrap(video.pictureInPicture)
        let renderer = try XCTUnwrap(first.testRenderer as? HostedPiPRenderer)
        XCTAssertTrue(renderer.received(buffer))
        let staleFailure = try XCTUnwrap(first.onFailure)
        if scenario == "pipBusy" { renderer.busy = true }
        surface.presented(2, time: 2)
        XCTAssertTrue(video.isVisible)
        switch scenario {
        case "pipStartup":
            XCTAssertEqual(renderer.submissions, 2)
            XCTAssertTrue(renderer.received(newer))
            // A newer live frame reaches PiP before an older Metal receipt.
            let frame = DesktopVideoUpdates.Complete(number: 3, timestamp: 3, buffers: [(.zero, buffer)])
            _ = video.submit(frame, from: binding)
            video.preparePictureInPicture()
            XCTAssertTrue(renderer.received(buffer))
            XCTAssertEqual(renderer.submissions, 3)
        case "pipBusy":
            XCTAssertTrue(renderer.waiting)
            first.feed(buffer, update: 3)
            first.feed(newer, update: 2)
            renderer.becomeReady()
            XCTAssertFalse(renderer.waiting)
            XCTAssertTrue(renderer.received(buffer))
            XCTAssertEqual(renderer.submissions, 2)
            renderer.busy = true
            first.feed(newer, update: 4)
            video.stopPictureInPicture()
            XCTAssertFalse(renderer.waiting)
            renderer.becomeReady()
            XCTAssertEqual(renderer.submissions, 2)
        case "pipAudio", "pipRenderer":
            var closes = 0
            if scenario == "pipRenderer" {
                first.onClose = { closes += 1 }
                renderer.failPlayback() // No further decode or AVKit stop callback.
            }
            for _ in 0..<50 where video.pictureInPicture != nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNil(video.pictureInPicture)
            XCTAssertEqual(closes, scenario == "pipRenderer" ? 1 : 0)
            for _ in 0..<3 {
                video.preparePictureInPicture()
                video.pictureInPicturePreferenceChanged()
            }
            XCTAssertEqual(created, 1)
            if scenario == "pipAudio" {
                XCTAssertEqual(attempts, 1)
                video.retryPictureInPictureOnActivation()
            } else {
                UserDefaults.standard.set(false, forKey: key)
                video.pictureInPicturePreferenceChanged()
                UserDefaults.standard.set(true, forKey: key)
                video.pictureInPicturePreferenceChanged()
            }
            let next = try XCTUnwrap(video.pictureInPicture)
            XCTAssertFalse(next === first)
            XCTAssertEqual(created, 2)
            staleFailure()
            XCTAssertTrue(video.pictureInPicture === next)
            XCTAssertTrue((next.testRenderer as? HostedPiPRenderer)?.received(newer) == true)
            if scenario == "pipAudio" {
                for _ in 0..<50 where attempts < 2 { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(attempts, 2)
            }
        default: XCTFail(scenario)
        }
    }
#endif

    func hostedPresentation(_ scenario: String, key: DesktopPublicKey) async throws -> String {
        let trial = try Trial(key)
        let start = trial.start
        let video = start.video
        // Focused runs can reach this fixture before UIKit finishes launching the host.
        func foregroundScene() -> UIWindowScene? {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while foregroundScene() == nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        let scene = try XCTUnwrap(foregroundScene())
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let viewer = HostedVideoViewer()
        let appeared = expectation(description: "Foreground desktop viewer")
        viewer.onAppearance = { appeared.fulfill() }
        let session = SurfaceSession()
        session.getSurface = { [weak video] in video?.surface }
        session.getReady = { [weak video] in video?.frameReady == true }
        window.rootViewController = viewer
        window.makeKeyAndVisible()
        defer {
            start.fail(.cancelled)
            viewer.stop()
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        await fulfillment(of: [appeared], timeout: 3)
        viewer.view.layoutIfNeeded()
        viewer.prepareConnection(with: session)
        trial.time = .now
        if scenario == "pastDeadline" { trial.time -= .seconds(5) }
        try trial.configure()
        try trial.ready()

        func bind() -> Video.Binding? {
            let source = Video.Source(attempt: scenario == "oldAttempt" ? UUID() : start.owner.attempt,
                                      generation: scenario == "oldGeneration" ? UUID() : start.generation,
                                      layout: scenario == "unverifiedHostLayout"
                                          ? Start.Layout(id: start.layout.id, width: 2048, height: 1280, scale: 2, landscape: true)
                                          : start.layout)
            return video.bind(source, viewer: viewer, session: session) { [weak trial] in trial?.saves += 1 }
        }
        let initial = bind()
        XCTAssertFalse(start.admitsInput)
        if ["oldAttempt", "oldGeneration", "unverifiedHostLayout"].contains(scenario) {
            XCTAssertNil(initial)
            XCTAssertNil(video.surface)
            return "covered"
        }
        let binding = try XCTUnwrap(initial)
        let surface = try XCTUnwrap(video.surface)
        XCTAssertNotNil(surface.layer.superlayer)
        XCTAssertNil(bind(), "Two surfaces cannot own one viewer")
        let late = try XCTUnwrap(surface.didPresent)
        let regions: [UInt32: CGRect] = [91: CGRect(origin: .zero, size: surface.pixelSize)]
        XCTAssertNil(video.decoderOutput(for: binding, stream: 1, media: 1, regions: regions))
        if scenario != "missingAuthenticatedVideo" { trial.video() }
        let decoder = video.decoderOutput(for: binding, stream: 1, media: 1, regions: regions)
        XCTAssertEqual(decoder != nil, scenario != "missingAuthenticatedVideo")
        XCTAssertNil(video.decoderOutput(for: binding, stream: 1, media: 1, regions: regions))

        var storage: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, start.layout.width,
            start.layout.height / (scenario == "incompleteCoverage" ? 2 : 1),
            kCVPixelFormatType_32BGRA, nil, &storage), kCVReturnSuccess)
        let buffer = try XCTUnwrap(storage)
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
        if scenario.hasPrefix("preview") {
            let preview = SimulatorVideoPreview(frame: .zero)
            preview.observe(start, in: viewer)
            defer { preview.stop() }
            // No synthetic presentation callback on the preview path.
            if scenario == "previewDelayed" { try await Task.sleep(for: .milliseconds(250)) }
            if scenario == "previewHidden" { viewer.view.isHidden = true }
            if scenario == "previewReplaced" { viewer.prepareConnection() }
            for number in 1...8 {
                let frame = DesktopVideoUpdates.Complete(number: UInt64(number), timestamp: UInt32(number),
                                                         buffers: [(.zero, buffer)])
                XCTAssertFalse(video.submit(frame, from: binding))
            }
            if ["previewReplaced", "previewHidden"].contains(scenario) {
                XCTAssertNil(preview.window)
                XCTAssertEqual(preview.painted, 0)
            } else if scenario == "previewRetired" {
                start.fail(.cancelled)
                XCTAssertTrue(preview.stopped)
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(preview.painted, 0)
            } else {
                for _ in 0..<80 where preview.painted < 2 { try await Task.sleep(for: .milliseconds(25)) }
                XCTAssertEqual(preview.decoded, 8)
                XCTAssertEqual(preview.painted, 2)
                XCTAssertTrue(preview.window === window)
                XCTAssertEqual(preview.image?.size, surface.pixelSize)
                if scenario == "previewInactive" {
                    NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
                } else {
                    start.fail(.cancelled)
                }
                XCTAssertTrue(preview.stopped)
            }
            XCTAssertNil(preview.image)
            XCTAssertNil(preview.window)
            XCTAssertFalse(start.committed)
            XCTAssertFalse(start.admitsInput)
            XCTAssertFalse(video.frameReady)
            XCTAssertEqual(trial.saves, 0)
            preview.stop()
            XCTAssertNil(video.observeComplete)
            XCTAssertNil(video.observeRetirement)
            return "covered"
        }
#endif
        let band = binding.band(buffer: buffer, origin: .zero, update: 1)
        XCTAssertFalse(video.submit([band], from: binding), "Simulator cannot present")
        let queued = surface.enqueue([band])
        XCTAssertEqual(queued, scenario != "incompleteCoverage")
        XCTAssertFalse(start.admitsInput)
        XCTAssertFalse(video.frameReady)
        XCTAssertEqual(trial.saves, 0)
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
        if scenario.hasPrefix("pip") {
            try await checkPictureInPicture(scenario, video: video, binding: binding, surface: surface, buffer: buffer)
            XCTAssertEqual(trial.saves, 1)
            return "commitOnce"
        }
#endif
        let alternate = CALayer()
        switch scenario {
        case "windowHidden", "hiddenThenRedrawn": window.isHidden = true
        case "layerReparented": alternate.addSublayer(surface.layer)
        case "ownerReplaced": viewer.prepareConnection()
        case "ownerLostDuringReveal", "coverRetained":
            let forward = try XCTUnwrap(session.videoSurfaceHandler)
            session.videoSurfaceHandler = { [weak trial] layer in
                if scenario == "coverRetained", layer != nil { return }
                forward(layer)
                if layer != nil { trial?.revoke() }
            }
        case "retireBeforeHandoff":
            start.fail(.decoderUnavailable)
            XCTAssertTrue(surface.isRetired)
            XCTAssertNil(surface.layer.superlayer)
            XCTAssertFalse(video.drained)
            late(surface, 1, 1)
            await video.join()
            XCTAssertTrue(video.drained)
            XCTAssertFalse(start.admitsInput)
            XCTAssertEqual(trial.saves, 0)
            trial.join()
            XCTAssertEqual(trial.standards, 1)
            return "join"
        case "currentPresentation", "zeroPresentationTime", "skippedThenRedrawn", "incompleteCoverage",
             "missingAuthenticatedVideo", "sameSizeNewLayout", "rotateProtection", "pastDeadline": break
        default: XCTFail(scenario)
        }
        let skipped = ["zeroPresentationTime", "skippedThenRedrawn"].contains(scenario)
        surface.presented(1, time: skipped ? 0 : 1)
        if ["skippedThenRedrawn", "hiddenThenRedrawn"].contains(scenario) {
            XCTAssertFalse(start.committed)
            XCTAssertFalse(start.admitsInput)
            XCTAssertFalse(video.frameReady)
            XCTAssertEqual(trial.saves, 0)
            if scenario == "hiddenThenRedrawn" { window.makeKeyAndVisible() }
            // A static desktop need not send another update. Only a new
            // drawable receipt for the retained picture can unlock input.
            for _ in 0..<40 where surface.pendingCount == 0 {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(surface.pendingCount, 1, scenario)
            XCTAssertFalse(start.admitsInput)
            surface.presented(1, time: 2)
            XCTAssertTrue(video.isVisible, scenario)
            XCTAssertTrue(start.admitsInput, scenario)
            XCTAssertEqual(trial.saves, 1, scenario)
            XCTAssertEqual(trial.standards, 0)
            return "commitOnce"
        }
        if !["currentPresentation", "sameSizeNewLayout", "rotateProtection"].contains(scenario) {
            XCTAssertFalse(start.committed, scenario)
            XCTAssertFalse(start.admitsInput, scenario)
            XCTAssertFalse(video.frameReady, scenario)
            XCTAssertEqual(trial.saves, 0)
            XCTAssertEqual(trial.standards, 0)
            return start.phase == .stopped ? "stop" : "covered"
        }
        XCTAssertTrue(video.isVisible, scenario)
        XCTAssertTrue(start.admitsInput, scenario)
        XCTAssertEqual(trial.saves, 1, scenario)
        if scenario == "currentPresentation" {
            XCTAssertTrue(surface.enqueue([binding.band(buffer: buffer, origin: .zero, update: 2)]))
            surface.presented(2, time: 2)
            XCTAssertEqual(trial.saves, 1)
            viewer.view.isHidden = true
            XCTAssertFalse(start.admitsInput)
            viewer.view.isHidden = false
            XCTAssertTrue(start.admitsInput)
            viewer.prepareConnection()
            XCTAssertFalse(start.admitsInput)
            return "commitOnce"
        }
        if scenario == "rotateProtection" {
            start.rotateKeys()
            start.confirmControl(.verifiedCurrent, on: trial.stream, generation: start.generation)
            try trial.ready()
        } else {
            let next = try XCTUnwrap(Start.Layout.resolve(preset: 2, viewportPixels: .zero))
            XCTAssertTrue(start.changeLayout(next, now: trial.time))
        }
        XCTAssertTrue(surface.isRetired)
        XCTAssertNil(surface.layer.superlayer)
        let retired = try XCTUnwrap(decoder)
        XCTAssertFalse(retired.offer(buffer, source: 91, timestamp: 1, stream: 1, media: 1))
        XCTAssertFalse(start.admitsInput)
        await video.join()
        let fresh = try XCTUnwrap(bind())
        trial.video()
        let replacement = try XCTUnwrap(video.surface)
        XCTAssertFalse(replacement.enqueue([band]), "Old decoder output must not acquire the new identity")
        late(surface, 2, 2)
        XCTAssertFalse(start.admitsInput)
        XCTAssertTrue(replacement.enqueue([fresh.band(buffer: buffer, origin: .zero, update: 1)]))
        replacement.presented(1, time: 3)
        XCTAssertTrue(start.admitsInput)
        XCTAssertEqual(trial.saves, 1)
        return "freshReceipt"
    }
}

extension HighPerformanceRouteTests {
#if targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
    func testPiPCatchesUpAfterStartupWithoutRegressingLiveFrames() async throws {
        _ = try await hostedPresentation("pipStartup", key: Self.publicKey())
    }
    func testPiPBackpressureKeepsOnlyNewestPendingFrame() async throws {
        _ = try await hostedPresentation("pipBusy", key: Self.publicKey())
    }
    func testPiPActivationErrorWaitsForForegroundRetry() async throws {
        _ = try await hostedPresentation("pipAudio", key: Self.publicKey())
    }
    func testPiPStaticRendererFailureClosesOnlyCurrentPlayer() async throws {
        _ = try await hostedPresentation("pipRenderer", key: Self.publicKey())
    }

    func testSimulatorPreviewNeverCommitsOrOutlivesItsOwner() async throws {
        let key = try Self.publicKey()
        for name in ["previewDelayed", "previewHidden", "previewReplaced", "previewRetired", "previewInactive"] {
            let outcome = try await hostedPresentation(name, key: key)
            XCTAssertEqual(outcome, "covered", name)
        }
    }
#endif

    func testViewerBindingToProtectedStartup() async throws {
        let key = try Self.publicKey()
        let scenarios = try cases().viewerBinding
        XCTAssertEqual(scenarios.count, 18)
        for scenario in scenarios.keys.sorted() {
            let outcome = try await hostedPresentation(scenario, key: key)
            XCTAssertEqual(outcome, scenarios[scenario], scenario)
        }
    }
}
#endif
