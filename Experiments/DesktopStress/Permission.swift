import XCTest
final class LocalPrompt: XCTestCase {
    @MainActor func testGuestNetwork() throws {
        let app = XCUIApplication(bundleIdentifier:"dev.maccompanion.physicalqa.switch255")
        guard app.state != .notRunning else { XCTFail("QA viewer inactive");return }
        let spring=XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let alert=spring.alerts.firstMatch
        if !alert.waitForExistence(timeout:3) {
            print("QAPrompt no system dialog, state",app.state.rawValue)
            return
        }
        let copy = alert.label.lowercased()
        let isOurs=copy.contains("mc switch qa") || alert.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "MC Switch QA")).firstMatch.exists || alert.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "isolated Mac Companion QA guest")).firstMatch.exists
        let isNetwork=copy.contains("local network") || alert.staticTexts.matching(NSPredicate(format:"label CONTAINS[c] %@", "local network")).firstMatch.exists
        guard isOurs && isNetwork && alert.buttons["Allow"].exists else {
            print("QAPrompt unrelated dialog preserved");return
        }
        alert.buttons["Allow"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout:7))
        print("QAPrompt local access permitted")
    }
}
