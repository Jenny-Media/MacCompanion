import XCTest
import UIKit
import SwiftUI
import Citadel
@testable import Mac_Companion

@MainActor final class RecoveryTests: XCTestCase {
    func testTechnicalDetailsDefaultToExpandedOnlyAfterFailure() {
        for service in [DirectConnectionSummary.Service.desktop, .trackpad, .terminal, .files] {
            var summary = DirectConnectionSummary(service: service)
            XCTAssertFalse(summary.technicalDetailsExpanded())
            XCTAssertTrue(summary.technicalDetailsExpanded(notice: .make(.loginRejected)))
            summary.status = .connecting
            summary.reports["preferred.local"] = .init(outcome: .timedOut, elapsedMS: 4000)
            summary.trying = "fallback.local"
            XCTAssertFalse(summary.technicalDetailsExpanded())
            summary.status = .connected
            XCTAssertFalse(summary.technicalDetailsExpanded())
            summary.status = .stopped
            summary.failure = .connectionCancelled
            XCTAssertFalse(summary.technicalDetailsExpanded())
            summary.failure = .macUnreachable
            XCTAssertTrue(summary.technicalDetailsExpanded())
            summary.technicalDetails.userChoice = false
            summary.stage = "Different diagnostic"
            XCTAssertFalse(summary.technicalDetailsExpanded())
        }
    }

    func testDesktopTechnicalDetailsResetOnRetryEvenAtTheSameStage() throws {
        let viewer = CompanionVNCViewer()
        viewer.connectionAddresses = ["synthetic.local"]
        viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let progress = try XCTUnwrap(viewer.value(forKey: "connectionProgress") as? DirectConnectionProgressState)
        let details = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        progress.begin(waitingForDisplays: false)
        viewer.showRecoveryStage(110)
        let original = try XCTUnwrap(details.snapshot)
        XCTAssertNil(original.technicalDetails.userChoice)
        original.technicalDetails.userChoice = false
        viewer.showRecoveryStage(110)
        XCTAssertEqual(details.snapshot?.technicalDetails.userChoice, false)
        progress.begin(waitingForDisplays: false)
        XCTAssertFalse(progress.summary(service: .desktop).technicalDetailsExpanded())
        viewer.showRecoveryStage(110)
        let retry = try XCTUnwrap(details.snapshot)
        XCTAssertEqual(retry.stage, original.stage)
        XCTAssertNil(retry.technicalDetails.userChoice)
        XCTAssertEqual(original.technicalDetails.userChoice, false)
    }

    func testIndexedRecoveryFixtureUsesTypedErrorsAndHonestSetupOutcomes() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let recovery = try XCTUnwrap(fixture["errorRecovery"] as? [String: Any])
        for field in ["classifyVendorText", "replayInput", "replaySetupCommand"] { XCTAssertEqual(recovery[field] as? Bool, false) }
        for row in try XCTUnwrap(recovery["cases"] as? [[String: Any]]) {
            let error: Error
            switch row["input"] as? String {
            case "authRejected": error = SSHClientError.allAuthenticationOptionsFailed
            case "unsupportedAuth": error = SSHClientError.unsupportedPrivateKeyAuthentication
            case "dns": error = TerminalConnectionFailure.lookup
            case "tcp": error = TerminalConnectionFailure.socket
            case "changedKey": error = TerminalSecretStore.Failure.changedKey
            case "rejectedTrust": error = TerminalSecretStore.Failure.rejectedKey
            default: error = NSError(domain: "Authentication failed; missing authorized_keys", code: 8)
            }
            XCTAssertEqual(DirectTerminalSession.reason(for: error, keyLogin: row["keyLogin"] as? Bool == true).rawValue, row["reason"] as? String)
        }
        for row in try XCTUnwrap(recovery["setupCases"] as? [[String: Any]]) {
            let phase = try XCTUnwrap(TerminalSetupPhase(rawValue: try XCTUnwrap(row["phase"] as? String)))
            XCTAssertEqual(phase.failure.rawValue, row["reason"] as? String)
            XCTAssertEqual(phase.mayBeInstalled, row["mayBeInstalled"] as? Bool)
        }
        for row in try XCTUnwrap(recovery["desktopCases"] as? [[String: Any]]) {
            XCTAssertEqual(DirectRecoveryBridgeV1.desktopReason(stage: try XCTUnwrap(row["stage"] as? Int), hadFrame: row["hadFrame"] as? Bool == true).rawValue, row["reason"] as? String)
        }

    }
    func testMacSaveFailureNoticeDescribesTheMacAndOnlyRequestedLoginRetention() {
        for remember in [false, true] {
            let notice = DirectRecoveryNotice.macSaveFailed(loginRequested: remember)
            XCTAssertEqual(notice.reason, .saveFailed); XCTAssertEqual(notice.title, "Mac wasn’t saved")
            XCTAssertTrue(notice.message.contains("couldn’t be added to My Macs"))
            XCTAssertTrue(notice.message.contains("You can keep using this session."))
            XCTAssertEqual(notice.message.contains("Your login wasn’t saved."), remember)
        }
        let viewer = CompanionVNCViewer(); viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let owner = viewer.session
        viewer.showMacSaveFailure(false)
        XCTAssertTrue((viewer.value(forKey: "recoveryController") as? UIViewController)?.parent === viewer)
        XCTAssertNotNil(viewer.value(forKey: "recoveryPanel"), "Mac-save feedback uses the existing live-session overlay")
        XCTAssertTrue(viewer.session === owner, "Showing save feedback must not replace the native owner")
    }
    func testSavedLoginWriteFailureLeavesEditableFieldsAndStopsProgress() {
        let viewer = CompanionVNCViewer(); viewer.loadViewIfNeeded()
        viewer.setValue(true, forKey: "starting")
        viewer.showLoginRetentionFailure()
        XCTAssertEqual(viewer.value(forKey: "starting") as? Bool, false)
        XCTAssertFalse((viewer.value(forKey: "loginFields") as? UIView)?.isHidden ?? true)
        viewer.stop()
    }
    func testInlineDesktopErrorRetainsDiagnosticDetailsUntilLoginIsEdited() throws {
        let viewer = CompanionVNCViewer(); viewer.servicePort = 5901; viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        viewer.showRecoveryStage(7)
        let details = try XCTUnwrap(viewer.value(forKey: "loginIssueDetails") as? String)
        XCTAssertTrue(details.contains("allowed to use the sharing service"))
        XCTAssertTrue(details.contains("Port: 5901")); XCTAssertTrue(details.contains("Stage: 7"))
        _ = viewer.perform(NSSelectorFromString("loginEdited"))
        XCTAssertNil(viewer.value(forKey: "loginIssueDetails"))
    }
    func testConnectionDetailsExpandInlineWithConfiguredPortsAndRetainIssueContext() throws {
        let viewer = CompanionVNCViewer()
        viewer.connectionAddresses = ["synthetic.local", "100.64.0.12"]
        viewer.servicePort = 5901; viewer.sshPort = 2222; viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let card = try XCTUnwrap(viewer.value(forKey: "loginDetails") as? UIView)
        let details = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        XCTAssertTrue(card.isHidden)
        viewer.showRecoveryStage(7)
        XCTAssertFalse(card.isHidden)
        XCTAssertFalse(details.expanded)
        details.expanded = true
        XCTAssertNil(viewer.presentedViewController)
        let snapshot = try XCTUnwrap(details.snapshot)
        XCTAssertEqual(snapshot.stage, 7)
        XCTAssertEqual(snapshot.addresses, ["synthetic.local", "100.64.0.12"])
        XCTAssertNil(snapshot.activeAddress)
        XCTAssertNil(snapshot.engine)
        XCTAssertTrue(snapshot.summary.contains("Stage 7"))
        XCTAssertTrue(snapshot.summary.contains("SSH 2222 · Screen Sharing 5901"))
        XCTAssertTrue(snapshot.summary.contains("Preferred address: synthetic.local"))
        XCTAssertTrue(snapshot.summary.contains("Fallback 1: 100.64.0.12"))
        viewer.showRecoveryStage(7)
        XCTAssertFalse(details.expanded)
        XCTAssertFalse(details.snapshot === snapshot)
        XCTAssertEqual(details.snapshot?.stage, 7)
        details.expanded = true
        _ = viewer.perform(NSSelectorFromString("loginEdited"))
        XCTAssertTrue(card.isHidden)
        XCTAssertNil(details.snapshot)
        XCTAssertFalse(details.expanded)
        let edited = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
        XCTAssertNil(edited.stage)
        XCTAssertEqual(edited.addresses, snapshot.addresses)
    }
    func testLoginDetailsExpandAboveThePinnedActions() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController(), panel = DirectConnectionPanelHost()
        let viewer = CompanionVNCViewer()
        viewer.connectionPanelHost = panel
        viewer.macName = "Studio Mac"
        viewer.connectionAddresses = ["studio.local", "192.0.2.12"]
        viewer.preventsAutomaticConnection = true
        let navigation = CompanionVNCTextNavigation(rootViewController: viewer)
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.addChild(navigation)
        navigation.view.frame = root.view.bounds
        root.view.addSubview(navigation.view)
        navigation.didMove(toParent: root)
        panel.attach(root)
        defer {
            viewer.stop(); panel.close(); window.isHidden = true
            window.rootViewController = nil; prior?.makeKeyAndVisible()
        }
        try await Task.sleep(for: .milliseconds(750))
        let sheet = try XCTUnwrap(root.presentedViewController)
        viewer.showRecoveryStage(7)
        try await Task.sleep(for: .milliseconds(400))
        let card = try XCTUnwrap(viewer.value(forKey: "loginDetails") as? UIView)
        let details = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        XCTAssertEqual(details.snapshot?.stage, 7)
        XCTAssertFalse(card.isHidden)
        let footer = try XCTUnwrap(viewer.value(forKey: "loginActions") as? UIView)
        let notice = try XCTUnwrap((viewer.value(forKey: "recoveryController") as? UIViewController)?.view)
        let intro = try XCTUnwrap(viewer.value(forKey: "loginIntro") as? UIView)
        let fields = try XCTUnwrap(viewer.value(forKey: "loginFields") as? UIView)
        func checkLayout() {
            let noticeRect = notice.convert(notice.bounds, to: intro.superview)
            XCTAssertGreaterThanOrEqual(noticeRect.minY, intro.frame.maxY)
            XCTAssertGreaterThanOrEqual(fields.frame.minY, noticeRect.maxY)
            XCTAssertGreaterThanOrEqual(card.frame.minY, fields.frame.maxY)
            XCTAssertGreaterThan(notice.bounds.height, 40)
        }
        checkLayout()
        let collapsed = card.bounds.height
        XCTAssertGreaterThanOrEqual(collapsed, 44)
        XCTAssertTrue(card.window === window)
        details.expanded = true
        try await Task.sleep(for: .milliseconds(650))
        checkLayout()
        XCTAssertGreaterThan(card.bounds.height, collapsed + 120)
        XCTAssertNil(sheet.presentedViewController)
        XCTAssertTrue(footer.window === window)
        XCTAssertTrue(sheet.view.bounds.insetBy(dx: -1, dy: -1).contains(footer.convert(footer.bounds, to: sheet.view)))
        let scroll = try XCTUnwrap(viewer.value(forKey: "loginScroll") as? UIScrollView)
        XCTAssertLessThanOrEqual(scroll.convert(scroll.bounds, to: sheet.view).maxY, footer.frame.minY + 1)
        func checkVisibleDetails() {
            let rect = card.convert(card.bounds, to: scroll)
            XCTAssertGreaterThanOrEqual(rect.minY, scroll.bounds.minY - 1)
            if rect.height <= scroll.bounds.height {
                XCTAssertLessThanOrEqual(rect.maxY, scroll.bounds.maxY + 1)
            }
        }
        checkVisibleDetails()
        captureDetails(window, name: "Synthetic login details")
        details.expanded = false
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(card.bounds.height, collapsed, accuracy: 1)
        XCTAssertTrue(root.presentedViewController === sheet)

        // A longer failure and a wrapping hostname push the card below the fold.
        viewer.connectionAddresses = ["studio-with-a-very-long-hostname.example.local", "192.0.2.12"]
        viewer.showRecoveryStage(110)
        XCTAssertFalse(details.expanded)
        try await Task.sleep(for: .milliseconds(300))
        details.expanded = true
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(scroll.contentSize.width, scroll.bounds.width, accuracy: 1)
        checkVisibleDetails()
        XCTAssertEqual(details.snapshot?.stage, 110)
    }
    func testProgressDetailsDuringFallback() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let progress = DirectConnectionProgressState()
        progress.begin(waitingForDisplays: false)
        progress.recordRouteAddress("studio.local")
        progress.recordRoute("studio.local", outcome: .timedOut, elapsedMS: 4004)
        let view = DirectConnectionProgress(name: "Studio Mac", service: "Screen Sharing",
            symbol: "desktopcomputer", progress: progress, displayMode: "Virtual Display",
            addresses: ["studio.local", "192.0.2.12"], screenSharingPort: 5900,
            cancel: { XCTFail("Viewing details must not cancel") }, detailsExpanded: true)
        let host = UIHostingController(rootView: view)
        host.view.backgroundColor = DirectConnectionStyle.panel
        window.rootViewController = host
        window.windowLevel = .normal + 1
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(200))
        progress.recordRouteAddress("192.0.2.12")
        progress.recordTransportMessage("Signing in to Remote Login…")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(host.view.window === window)
        XCTAssertEqual(host.rootView.progress.routeAddress, "192.0.2.12")
        captureDetails(window, name: "Synthetic sign-in progress")
    }
    private func captureDetails(_ window: UIWindow, name: String) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let capture = XCTAttachment(image: image)
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }
    func testDetailsStackLongAddressesAndLargerTextOnNarrowScreens() {
        let progress = DirectConnectionProgressState()
        progress.recordRouteAddress("studio-very-long-address-for-a-narrow-screen.example.local")
        let disclosure = DirectConnectionDisclosure(isExpanded: .constant(true), identifier: "connection-progress-details") {
            DirectConnectionDetailsContent(summary: progress.summary(service: .desktop), name: "Studio",
                addresses: progress.attemptedAddresses, sshPort: 22, screenPort: 5900)
        }
        let size = CGSize(width: 280, height: 2000)
        let normal = UIHostingController(rootView: disclosure).sizeThatFits(in: size)
        let large = UIHostingController(rootView: disclosure.dynamicTypeSize(.accessibility2)).sizeThatFits(in: size)
        // UIHostingController rounds its measurement up to a device pixel.
        XCTAssertLessThanOrEqual(normal.width, size.width + 1)
        XCTAssertLessThanOrEqual(large.width, size.width + 1)
        XCTAssertGreaterThan(large.height, normal.height)
    }
    func testTerminalLoginAndFilesCopyActionsFitNarrowScreens() throws {
        let mac = DirectMacRecordV1(id: UUID(), name: "Studio Mac",
            addresses: ["studio.local", "backup.example.invalid"], sshPort: 2222)
        let context = DirectConnectionSummary(service: .terminal, status: .stopped, username: "tester",
            attempted: mac.addresses, reports: [mac.addresses[0]: .init(outcome: .timedOut, elapsedMS: 4004),
                                               mac.addresses[1]: .init(outcome: .notFound, elapsedMS: 5)],
            failure: .macUnreachable, stage: "Finding a reachable address")
        let login = DirectTerminalLoginDetails(mac: mac, context: context,
            notice: .make(.macUnreachable, details: [.init(name: "Stage", value: "Finding a reachable address")]),
            detailsExpanded: .constant(true))
        let files = DirectConnectionDetailsRows(mac: mac, desktop: false,
            activeEndpoint: .init(address: mac.addresses[0], port: 2222),
            context: .init(service: .files, status: .connected, username: "tester"), inline: false)
        let terminal = DirectConnectionDetailsRows(mac: mac, desktop: false,
            activeEndpoint: .init(address: mac.addresses[1], port: 2222),
            context: .init(service: .terminal, status: .connected, username: "tester"), inline: false)
        for (name, view) in [("Terminal login", AnyView(login)), ("Files", AnyView(files)),
                             ("connected terminal", AnyView(terminal))] {
            let size = CGSize(width: 280, height: 3000)
            let standard = UIHostingController(rootView: view).sizeThatFits(in: size)
            let large = UIHostingController(rootView: view.dynamicTypeSize(.accessibility2)).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(standard.width, size.width + 1)
            XCTAssertLessThanOrEqual(large.width, size.width + 1)
            XCTAssertGreaterThan(large.height, standard.height)
            let dark = name == "connected terminal"
            let renderer = ImageRenderer(content: view.frame(width: 300).padding()
                .background(Color(uiColor: name == "Terminal login" ? .systemBackground : .systemGroupedBackground))
                .environment(\.colorScheme, dark ? .dark : .light))
            let capture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            capture.name = "Synthetic " + name + " details"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }
    func testAddressStatesKeepConfiguredOrderAndDoNotClaimUnobservedResults() {
        let addresses = ["studio.local", "backup.example.invalid", "other.example.invalid"]
        let progress = DirectConnectionProgressState()
        progress.begin(waitingForDisplays: false)
        progress.submittedUsername = "tester"
        progress.recordRouteAddress(addresses[0])
        progress.recordRoute(addresses[0], outcome: .timedOut, elapsedMS: 4004)
        progress.recordRouteAddress(addresses[1])
        let connecting = progress.summary(service: .terminal)
        let routes = connecting.routes(addresses, activeAddress: addresses[0])
        XCTAssertEqual(routes.map(\.role), ["Preferred", "Fallback 1", "Fallback 2"])
        XCTAssertEqual(routes.map(\.result), ["TCP connection timed out · 4.0 s", "Trying…", "Not tried"])
        XCTAssertEqual(routes[1].state, .trying)
        let copying = connecting.text(name: "Studio", addresses: addresses, sshPort: 22, screenPort: nil)
        XCTAssertTrue(copying.contains("Trying: backup.example.invalid"))
        XCTAssertTrue(copying.contains("4004 ms"))
        XCTAssertFalse(copying.contains("verified"))
        progress.recordRoute(addresses[1], outcome: .connected, elapsedMS: 23)
        var ready = progress.summary(service: .terminal)
        ready.status = .connected
        let active = ready.routes(addresses, activeAddress: addresses[1])
        XCTAssertEqual(active[1].role, "Fallback 1")
        XCTAssertEqual(active[1].state, .active)
        XCTAssertEqual(active.filter { $0.state == .active }.count, 1)
        let borrowed = DirectConnectionSummary(service: .files, status: .connected)
        XCTAssertEqual(borrowed.routes(addresses, activeAddress: addresses[1])[0].state, .saved)
        progress.begin(waitingForDisplays: false)
        let next = progress.summary(service: .terminal)
        XCTAssertTrue(next.routes(addresses, activeAddress: nil).allSatisfy { $0.state == .saved })
        XCTAssertNil(next.username)
    }
    func testDesktopFallbackAndTrackpadDetailsFitAndCopyWithoutExpanding() throws {
        let addresses = ["studio.local", "backup.example.invalid"]
        let progress = DirectConnectionProgressState()
        progress.begin(waitingForDisplays: false)
        progress.recordRouteAddress(addresses[0])
        progress.recordRoute(addresses[0], outcome: .timedOut, elapsedMS: 4004)
        progress.recordRouteAddress(addresses[1])
        progress.recordRoute(addresses[1], outcome: .connected, elapsedMS: 63)
        for inputOnly in [false, true] {
            let snapshot = DesktopConnectionSnapshot(ready: true, video: !inputOnly, inputOnly: inputOnly,
                virtualDisplay: !inputOnly, size: CGSize(width: 1920, height: 1080), displayCount: 1,
                addresses: addresses, activeAddress: addresses[1], sshPort: 2222, screenPort: 5901,
                stage: nil, macName: "Studio Mac", username: "tester", peerIP: "192.0.2.50",
                hadFrame: !inputOnly, progress: progress)
            let view = DesktopDetailsContent(snapshot: snapshot, inline: false) {
                XCTFail("Opening details must not write to the clipboard")
                return false
            }
            XCTAssertTrue(snapshot.summary.contains("SSH 2222 · Screen Sharing 5901"))
            XCTAssertTrue(snapshot.summary.contains("In use: backup.example.invalid"))
            XCTAssertTrue(snapshot.summary.contains("Address priority: Fallback 1"))
            XCTAssertTrue(snapshot.summary.contains("TCP connection timed out · 4004 ms"))
            XCTAssertEqual(snapshot.summary.contains("Resolution:"), !inputOnly)
            let size = CGSize(width: 280, height: 3000)
            let large = UIHostingController(rootView: view.dynamicTypeSize(.accessibility2)).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(large.width, size.width + 1)
            let renderer = ImageRenderer(content: view.frame(width: 343).padding()
                .background(Color(uiColor: .systemGroupedBackground)).environment(\.colorScheme, .light))
            let capture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            capture.name = inputOnly ? "Synthetic trackpad details" : "Synthetic fallback details"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }
    func testAddressResultsArePerAttemptAndDoNotClaimSSHVerification() throws {
        let viewer = CompanionVNCViewer()
        viewer.preventsAutomaticConnection = true
        viewer.connectionAddresses = ["studio.local", "backup.invalid", "other.invalid"]
        viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        viewer.showAttemptingAddress("studio.local")
        viewer.recordRoute("studio.local", outcome: .lookupTimeout, elapsedMS: 5000)
        viewer.showAttemptingAddress("backup.invalid")
        viewer.recordRoute("studio.local", outcome: .connected, elapsedMS: 5)
        viewer.recordRoute("backup.invalid", outcome: .refused, elapsedMS: 13)
        viewer.showConnectionFailureStage(110)
        let details = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        let failed = try XCTUnwrap(details.snapshot)
        XCTAssertEqual(failed.routeReports.count, 2)
        XCTAssertTrue(failed.summary.contains("studio.local (tried)\n  Name lookup timed out · 5000 ms"))
        XCTAssertTrue(failed.summary.contains("backup.invalid (tried)\n  Connection refused · 13 ms"))
        XCTAssertTrue(failed.summary.contains("other.invalid (not tried)"))
        XCTAssertFalse(failed.summary.contains("SSH identity verified"))
        let progress = try XCTUnwrap(viewer.value(forKey: "connectionProgress") as? DirectConnectionProgressState)
        progress.begin(waitingForDisplays: false)
        viewer.showAttemptingAddress("studio.local")
        viewer.recordRoute("studio.local", outcome: .timedOut, elapsedMS: 4004)
        viewer.showAttemptingAddress("backup.invalid")
        viewer.recordRoute("backup.invalid", outcome: .notFound, elapsedMS: 5)
        viewer.showConnectionFailureStage(110)
        let timeout = try XCTUnwrap(details.snapshot)
        XCTAssertTrue(timeout.summary.contains("TCP connection timed out · 4004 ms"))
        XCTAssertTrue(timeout.summary.contains("Name not found · 5 ms"))
        XCTAssertTrue(timeout.summary.contains("timed out before sign-in"))
        XCTAssertFalse(timeout.summary.contains("SSH identity verified"))
        progress.begin(waitingForDisplays: false)
        viewer.showAttemptingAddress("studio.local")
        viewer.recordRoute("studio.local", outcome: .connected, elapsedMS: 7)
        viewer.showConnectionFailureStage(110)
        let handshake = try XCTUnwrap(details.snapshot)
        XCTAssertTrue(handshake.summary.contains("TCP connected · 7 ms"))
        XCTAssertTrue(handshake.summary.contains("SSH setup didn’t finish"))
        XCTAssertFalse(handshake.summary.contains("timed out"))
        XCTAssertFalse(handshake.summary.contains("SSH identity verified"))
        XCTAssertFalse(handshake.summary.contains("Connection refused"))
        XCTAssertEqual(failed.routeReports["studio.local"]?.outcome, .lookupTimeout)
    }
    func testSummaryUsesOnlySubmittedAccountAndTheCurrentService() {
        let addresses = ["studio.local", "backup.invalid", "unused.invalid"]
        let terminal = DirectConnectionSummary(service: .terminal, status: .stopped, username: "studio\nuser",
            attempted: Array(addresses.prefix(2)), reports: [
                addresses[0]: .init(outcome: .timedOut, elapsedMS: 4004),
                addresses[1]: .init(outcome: .notFound, elapsedMS: 5)
            ], failure: .macUnreachable, stage: "Finding a reachable address")
        let failed = terminal.text(name: "Studio\nMac", addresses: addresses, sshPort: 2222, screenPort: nil)
        for field in ["Service: Terminal", "Mac: Studio Mac", "Username: studio user", "SSH 2222",
                      "studio.local (tried)\n  TCP connection timed out · 4004 ms",
                      "backup.invalid (tried)\n  Name not found · 5 ms", "unused.invalid (not tried)",
                      "Stage: Finding a reachable address", "Reason: Couldn’t reach this Mac"] {
            XCTAssertTrue(failed.contains(field), field)
        }
        XCTAssertFalse(failed.contains("In use:"))
        let idle = DirectConnectionSummary(service: .terminal).text(name: "Studio", addresses: addresses,
                                                                    sshPort: 22, screenPort: nil)
        XCTAssertFalse(idle.contains("Username:"))
        XCTAssertFalse(idle.contains("tried"))
        let files = DirectConnectionSummary(service: .files, status: .connected, username: "reader")
            .text(name: "Studio", addresses: addresses, endpoint: .init(address: addresses[0], port: 2222, peerIP: "192.0.2.5"),
                  sshPort: 22, screenPort: nil)
        XCTAssertTrue(files.contains("In use: studio.local"))
        XCTAssertTrue(files.contains("IP: 192.0.2.5"))
        XCTAssertTrue(files.contains("Service: Files\nSSH 2222"))
        XCTAssertTrue(files.contains("Username: reader"))
        XCTAssertFalse(files.contains("Screen Sharing"))
    }
    func testCopySummaryUsesTheSubmittedAccountAndOnlyTheCurrentPeer() throws {
        let viewer = CompanionVNCViewer()
        viewer.macName = "Studio\nMac"
        viewer.preventsAutomaticConnection = true
        viewer.connectionAddresses = ["studio.local", "fallback.local", "untried.local"]
        viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        viewer.connectHandler = { _, _, _ in }
        let user = try XCTUnwrap(viewer.value(forKey: "username") as? UITextField)
        let password = try XCTUnwrap(viewer.value(forKey: "password") as? UITextField)
        let details = try XCTUnwrap(viewer.value(forKey: "loginDetailsModel") as? DesktopLoginDetails)
        user.text = "first-user"
        password.text = "synthetic-password-only"
        _ = viewer.perform(NSSelectorFromString("start"))
        viewer.showAttemptingAddress("studio.local")
        viewer.showAttemptingAddress("fallback.local")
        viewer.connectionPeerIP = "192.0.2.31"
        viewer.showConnectionFailureStage(7)
        user.text = "unsent-draft"
        viewer.setValue("raw error with synthetic-token", forKey: "loginIssueDetails")
        let first = try XCTUnwrap(viewer.value(forKey: "connectionSnapshot") as? DesktopConnectionSnapshot)
        XCTAssertEqual(first.summary, details.snapshot?.summary)
        XCTAssertTrue(first.summary.contains("Mac: Studio Mac"))
        XCTAssertTrue(first.summary.contains("Username: first-user"))
        XCTAssertTrue(first.summary.contains("IP: 192.0.2.31"))
        XCTAssertEqual(first.attemptedAddresses, ["studio.local", "fallback.local"])
        XCTAssertTrue(first.summary.contains("Fallback 1: fallback.local (tried)"))
        XCTAssertTrue(first.summary.contains("Fallback 2: untried.local (not tried)"))
        for secret in ["unsent-draft", "synthetic-password-only", "synthetic-token"] {
            XCTAssertFalse(first.summary.contains(secret))
        }
        user.sendActions(for: .editingChanged)
        XCTAssertNil(details.snapshot)
        XCTAssertNil(viewer.connectionPeerIP)
        user.text = "second-user"
        password.text = "second-password-only"
        _ = viewer.perform(NSSelectorFromString("start"))
        viewer.showConnectionFailureStage(110)
        let second = try XCTUnwrap(details.snapshot).summary
        XCTAssertFalse(second.contains("(tried)"))
        XCTAssertTrue(second.contains("Username: second-user"))
        XCTAssertTrue(second.contains("Stage 110"))
        for old in ["first-user", "192.0.2.31", "Stage 7", "second-password-only", "SSH identity verified"] {
            XCTAssertFalse(second.contains(old))
        }
    }
    func testConnectionSheetAndSummaryUseOnlyTheCurrentReadySession() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let example = try XCTUnwrap(fixture["desktopCopySummary"] as? [String: Any])
        let addresses = try XCTUnwrap(example["addresses"] as? [String])
        for video in [false, true] {
            for stage: NSNumber? in [nil, 7, 135] {
                let snapshot = DesktopConnectionSnapshot(ready: true, video: video, inputOnly: false,
                    virtualDisplay: video, size: CGSize(width: 1920, height: 1080), displayCount: 1,
                    addresses: addresses, activeAddress: addresses.first,
                    sshPort: 22, screenPort: 5900, stage: stage, macName: example["macName"] as? String,
                    username: example["username"] as? String, peerIP: example["peerIP"] as? String, hadFrame: false)
                let summary = snapshot.summary
                XCTAssertTrue(summary.hasPrefix("Mac Companion "))
                let lines = summary.components(separatedBy: "\n")
                let expected = try XCTUnwrap(example["commonLines"] as? [String])
                for line in expected { XCTAssertTrue(lines.contains(line), line) }
                if stage != 135 {
                    let key = stage == nil ? "connectedLines" : "failedLines"
                    for line in try XCTUnwrap(example[key] as? [String]) { XCTAssertTrue(lines.contains(line), line) }
                }
                for field in try XCTUnwrap(example["excludedFields"] as? [String]) {
                    XCTAssertFalse(lines.contains { $0.hasPrefix(field + ":") })
                }
                XCTAssertEqual(summary.contains("In use:"), stage == nil)
                XCTAssertEqual(summary.contains("Encryption: Enabled"), stage == nil)
                XCTAssertEqual(summary.contains("SSH identity verified"), stage == nil)
                XCTAssertEqual(summary.contains("1920 × 1080 px"), stage == nil)
                XCTAssertEqual(summary.contains("Stage 135"), stage == 135)
                XCTAssertEqual(summary.contains("Reason: "), stage != nil)
                XCTAssertEqual(snapshot.activeAddress, stage == nil ? addresses.first : nil)
                XCTAssertEqual(snapshot.engine, stage == nil ? (video ? "High Performance" : "Standard") : nil)
                XCTAssertEqual(snapshot.display, stage == nil ? (video ? "Virtual Display" : "Mirror Mac Screen") : nil)
                let sheet = snapshot.controller { XCTFail("Opening details must not copy"); return false }
                sheet.loadViewIfNeeded()
                XCTAssertEqual(sheet.modalPresentationStyle, .pageSheet)
                XCTAssertEqual(sheet.sheetPresentationController?.detents.count, 2)
            }
        }
    }
    func testDesktopSheetPresentsFromSessionAndDismissesOnInterruption() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let viewer = CompanionVNCViewer()
        viewer.macName = "Studio Mac"
        viewer.connectionAddresses = ["example.local", "192.0.2.12"]
        window.rootViewController = viewer
        window.windowLevel = .normal + 1
        window.isHidden = false
        defer { viewer.stop(); window.isHidden = true; window.rootViewController = nil }
        let session = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        for key in ["running", "inputReady", "baselinePresented"] { session.setValue(true, forKey: key) }
        session.setValue(false, forKey: "awaitingResumeFrame")
        XCTAssertTrue(session.desktopFrameReady)
        viewer.setValue(NSValue(cgSize: CGSize(width: 1920, height: 1080)), forKey: "framebufferSize")
        _ = viewer.perform(NSSelectorFromString("showAttemptingAddress:"), with: "example.local")
        (viewer.value(forKey: "login") as? UIView)?.isHidden = true
        _ = viewer.perform(NSSelectorFromString("updateConnectionChrome"))
        window.layoutIfNeeded()
        _ = viewer.perform(NSSelectorFromString("showConnectionDetails"))
        try await Task.sleep(for: .milliseconds(750))
        let sheet = try XCTUnwrap(viewer.presentedViewController)
        XCTAssertEqual(sheet.modalPresentationStyle, .pageSheet)
        XCTAssertTrue(sheet.view.window === window)
        captureDetails(window, name: "Synthetic connection details")
        _ = viewer.perform(NSSelectorFromString("becameInactive"))
        XCTAssertNil(viewer.value(forKey: "connectionSheet"))
        for _ in 0..<50 where viewer.presentedViewController != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(viewer.presentedViewController)
    }
    func testSavedMacRetryRereadsWithoutReplacingMalformedData() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "macs.json"), malformed = Data("unreadable existing data".utf8)
        try malformed.write(to: url)
        let library = DirectMacLibraryV1(url: url, removeLogin: { _ in })
        XCTAssertFalse(library.readable); XCTAssertEqual(library.recovery?.reason, .savedDataUnavailable)
        library.reload(); XCTAssertEqual(try Data(contentsOf: url), malformed)
        XCTAssertFalse(library.save(id: nil, name: "New", address: "127.0.0.1"))
        try Data("{\"version\":3,\"macs\":[]}".utf8).write(to: url)
        library.reload(); XCTAssertTrue(library.readable); XCTAssertNil(library.recovery)
    }
    func testLoginProgressHidesFormAndRestoresTheSameDraftAfterValidationFailure() {
        let viewer = CompanionVNCViewer(); viewer.loadViewIfNeeded()
        defer { viewer.stop() }
        let canvas = viewer.value(forKey: "canvas") as? UIView
        let fields = viewer.value(forKey: "loginFields") as? UIView
        let login = viewer.value(forKey: "loginScroll") as? UIScrollView
        let password = viewer.value(forKey: "password") as? UITextField
        password?.text = "synthetic-draft-only"
        XCTAssertTrue(canvas?.isHidden == true)
        XCTAssertFalse(login?.isHidden ?? true)
        viewer.setValue(true, forKey: "starting")
        _ = viewer.perform(NSSelectorFromString("updateConnectionChrome"))
        XCTAssertTrue(fields?.isHidden == true); XCTAssertFalse(fields?.isUserInteractionEnabled ?? true)
        viewer.showInvalidLogin()
        XCTAssertFalse(fields?.isHidden ?? true)
        XCTAssertTrue((viewer.value(forKey: "password") as? UITextField) === password)
        XCTAssertEqual(password?.text, "synthetic-draft-only")
        let visibility = viewer.value(forKey: "passwordVisibility") as? UIButton
        _ = viewer.perform(NSSelectorFromString("togglePassword"))
        XCTAssertFalse(password?.isSecureTextEntry ?? true)
        XCTAssertEqual(visibility?.accessibilityLabel, "Hide Password")
        XCTAssertNotNil(visibility?.image(for: .normal))
    }

}
