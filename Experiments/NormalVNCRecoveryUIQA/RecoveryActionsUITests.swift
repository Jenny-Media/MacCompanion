import XCTest

final class RecoveryActionsUITests: XCTestCase {
    @MainActor private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "dev.maccompanion.recoverydiagnosis.ios")
        app.launchArguments = arguments; app.launch(); return app
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor private func address(_ name: String, role: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", name, role)).firstMatch
    }
    @MainActor private func openTechnicalDetails(_ app: XCUIApplication) {
        let technical = app.buttons["connection-technical-details"]
        XCTAssertTrue(technical.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["connection-copy-summary"].exists)
        XCTAssertFalse(app.staticTexts["SSH port, 2222"].exists)
        for _ in 0..<3 where !technical.isHittable { app.scrollViews.firstMatch.swipeUp() }
        technical.tap()
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].waitForExistence(timeout: 3))
    }
    @MainActor func testTransportRecoveryShowsNewShellWithoutLoginEditing() {
        let app = launch()
        XCTAssertTrue(app.buttons["terminal-connect"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["terminal-connect"].label.contains("Open New Shell"))
        XCTAssertFalse(app.buttons["terminal-change-login"].exists)
        XCTAssertFalse(app.textFields["Mac account username"].exists)
        XCTAssertTrue(app.buttons["terminal-login-details"].exists)
        capture(app, "synthetic-compact-terminal-recovery")
    }
    @MainActor func testIssueDetailsRefreshInlineAfterSessionChanges() async throws {
        let app = launch("replace-issue")
        XCTAssertTrue(app.buttons["terminal-login-details"].waitForExistence(timeout: 10))
        app.buttons["terminal-login-details"].tap()
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stage, Original stage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stage, Replacement stage"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Stage, Original stage"].exists)
        XCTAssertTrue(address("synthetic.local", role: "Preferred", in: app).exists)
        capture(app, "synthetic-inline-issue-details")
        XCTAssertTrue(app.buttons["terminal-connect"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Connection Issue"].exists)
    }
    @MainActor func testNoIssueDiagnosticsStillOffersConfiguredConnectionDetails() {
        let app = launch("no-details")
        XCTAssertTrue(app.buttons["terminal-connect"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["terminal-login-details"].exists)
        app.buttons["terminal-login-details"].tap()
        XCTAssertTrue(app.buttons["connection-copy-summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(address("synthetic.local", role: "Preferred", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].exists)
        XCTAssertFalse(app.staticTexts["Issue Details"].exists)
        XCTAssertFalse(app.navigationBars["Connection Issue"].exists)
        XCTAssertFalse(app.buttons["terminal-change-login"].exists)
    }
    @MainActor func testTechnicalDetailsAutoExpandAndRespectCollapseWithinAnAttempt() {
        let app = launch("inline-details")
        let details = app.buttons["terminal-login-details"]
        let technical = app.buttons["connection-technical-details"]
        let copy = app.buttons["connection-copy-summary"]
        let port = app.staticTexts["SSH port, 2222"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        XCTAssertTrue(technical.waitForExistence(timeout: 5))
        XCTAssertFalse(port.exists)
        app.buttons["Simulate Authentication Failure"].tap()
        XCTAssertTrue(port.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stage, Authentication stage"].exists)
        for _ in 0..<4 where !technical.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertLessThan(copy.frame.minY, technical.frame.minY)
        capture(app, "technical-details-after-failure")
        technical.tap()
        XCTAssertTrue(port.waitForNonExistence(timeout: 3))
        app.buttons["Simulate Transport Failure"].tap()
        XCTAssertFalse(port.exists)
        for _ in 0..<4 where !details.isHittable { app.scrollViews.firstMatch.swipeDown() }
        details.tap()
        XCTAssertTrue(technical.waitForNonExistence(timeout: 3))
        details.tap()
        XCTAssertTrue(technical.waitForExistence(timeout: 5))
        XCTAssertFalse(port.exists)
        for _ in 0..<4 where !copy.isHittable { app.scrollViews.firstMatch.swipeUp() }
        copy.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Copied")).firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(port.exists)
        openTechnicalDetails(app)
        XCTAssertTrue(app.staticTexts["Stage, Replacement stage"].waitForExistence(timeout: 3))
    }
    @MainActor func testExpandedConnectionDetailsPersistThroughRecoveryAndLoginEditing() {
        let app = launch("inline-details")
        let details = app.buttons["terminal-login-details"]
        XCTAssertTrue(details.waitForExistence(timeout: 10)); details.tap()
        openTechnicalDetails(app)
        XCTAssertTrue(address("synthetic.local", role: "Preferred", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(address("100.64.0.12", role: "Fallback 1", in: app).exists)
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].exists)
        app.buttons["Simulate Authentication Failure"].tap()
        XCTAssertTrue(app.staticTexts["Stage, Authentication stage"].waitForExistence(timeout: 5))
        XCTAssertTrue(address("synthetic.local", role: "Preferred", in: app).exists)
        app.buttons["Simulate Transport Failure"].tap()
        XCTAssertTrue(app.staticTexts["Stage, Replacement stage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Stage, Authentication stage"].exists)
        XCTAssertTrue(address("100.64.0.12", role: "Fallback 1", in: app).exists)
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].exists)
        let account = app.textFields["terminal-login-username"]
        for _ in 0..<3 where !account.isHittable { app.scrollViews.firstMatch.swipeDown() }
        account.tap(); account.typeText("x")
        XCTAssertFalse(app.staticTexts["Stage, Replacement stage"].exists)
        XCTAssertTrue(address("synthetic.local", role: "Preferred", in: app).exists)
        XCTAssertTrue(app.staticTexts["SSH port, 2222"].exists)
        XCTAssertFalse(app.navigationBars["Connection Issue"].exists)
        XCTAssertFalse(app.buttons["Done"].exists)
    }
    @MainActor func testAuthenticationFailureKeepsWorkingPasswordAndKeyPicker() {
        let app = launch("auth-rejected")
        XCTAssertTrue(app.textFields["Mac account username"].waitForExistence(timeout: 10))
        app.buttons["terminal-login-method"].tap()
        XCTAssertTrue(app.buttons["SSH Key"].waitForExistence(timeout: 5))
        app.buttons["SSH Key"].tap()
        XCTAssertTrue(app.buttons["Choose SSH Key"].waitForExistence(timeout: 5))
        app.buttons["terminal-login-method"].tap()
        app.buttons["Password"].tap()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
        capture(app, "synthetic-editable-authentication-failure")
    }
    @MainActor func testCachedEditorOnlyScansOnExplicitRefresh() async throws {
        let app = launch("cached-editor")
        XCTAssertTrue(app.buttons["Mac Details"].waitForExistence(timeout: 10))
        app.buttons["Mac Details"].tap()
        XCTAssertTrue(app.buttons["mac-refresh-details"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(app.staticTexts["Looking for Mac details…"].exists)
        capture(app, "synthetic-cached-mac-editor")
        app.buttons["mac-refresh-details"].tap()
        XCTAssertTrue(app.staticTexts["Looking for Mac details…"].waitForExistence(timeout: 5))
    }
    @MainActor func testEditingEndpointsStartsDetectionAfterDebounce() {
        let app = launch("cached-editor")
        XCTAssertTrue(app.buttons["Mac Details"].waitForExistence(timeout: 10))
        app.buttons["Mac Details"].tap()
        XCTAssertTrue(app.buttons["mac-refresh-details"].waitForExistence(timeout: 10))
        let address = app.textFields["IP address or hostname"]
        app.swipeDown()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText("x")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Looking for Mac details…"].waitForExistence(timeout: 5))
    }
    @MainActor func testMacListUsesCachedDetailsAndClearOpenAction() async throws {
        let app = launch("mac-list")
        XCTAssertTrue(app.buttons["Connect to Synthetic Mac using Screen Sharing"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Open Screen Sharing"].exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["Open Screen Sharing"].waitForExistence(timeout: 10))
        capture(app, "synthetic-mac-open-desktop")
    }
    @MainActor private func checkMacListAlignment(_ size: String, captureName: String) {
        let app = launch("mac-list-alignment", size)
        let title = app.staticTexts["Laptop"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let menu = app.buttons["Manage Laptop"]
        XCTAssertTrue(menu.isHittable)
        XCTAssertGreaterThanOrEqual(menu.frame.width, 44)
        let action = app.staticTexts["Open Trackpad & Keyboard"]
        XCTAssertTrue(action.exists)
        let address = app.staticTexts["laptop.local · 2 addresses"]
        XCTAssertTrue(address.exists)
        XCTAssertEqual(action.frame.minX, title.frame.minX, accuracy: 1)
        XCTAssertEqual(address.frame.minX, title.frame.minX, accuracy: 1)
        let textColumn = title.frame.union(action.frame).union(address.frame)
        XCTAssertEqual(menu.frame.midY, textColumn.midY, accuracy: 4, "The menu must stay centered against the text column when it wraps")
        XCTAssertGreaterThan(action.frame.minY, title.frame.minY)
        XCTAssertLessThanOrEqual(action.frame.maxX, menu.frame.minX)
        capture(app, captureName)
        menu.tap()
        XCTAssertTrue(app.buttons["Mac Settings"].waitForExistence(timeout: 5))
    }
    @MainActor func testMacListIconAlignmentAtDefaultTextSize() {
        checkMacListAlignment("default-text", captureName: "synthetic-mac-list-default-text")
    }
    @MainActor func testMacListIconAlignmentWithWrappedLargeText() {
        checkMacListAlignment("large-text", captureName: "synthetic-mac-list-large-text")
    }
    @MainActor func testMacListIconAlignmentAtAccessibilityTextSize() {
        checkMacListAlignment("accessibility-text", captureName: "synthetic-mac-list-accessibility-text")
    }
}
