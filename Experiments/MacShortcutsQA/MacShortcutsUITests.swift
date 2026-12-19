import XCTest
import UIKit

@MainActor final class MacShortcutsUITests: XCTestCase {
    private let first = "00000000-0000-0000-0000-000000000011"
    private let second = "00000000-0000-0000-0000-000000000022"
    private func launch(large: Bool = false, dark: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "dev.maccompanion.shortcutsqa.ios")
        app.launchArguments = ["--reset-library"] + (large ? ["--large-text"] : []) + (dark ? ["--dark"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["mac-connect-" + first].waitForExistence(timeout: 10))
        return app
    }
    private func edit(_ app: XCUIApplication, _ id: String) {
        app.buttons["mac-manage-" + id].tap(); app.buttons["Mac Settings"].tap()
        XCTAssertTrue(app.navigationBars["Edit Mac"].waitForExistence(timeout: 5))
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, editor: Bool = false) {
        let list = editor ? app.descendants(matching: .any)["mac-editor-form"].firstMatch : app.collectionViews.element(boundBy: app.collectionViews.count - 1)
        // In landscape a tile behind the translucent navigation bar can still
        // report isHittable. Keep the tap point below the active sheet's bar.
        let bars = app.navigationBars
        let barBottom = bars.count == 0 ? 0 : bars.element(boundBy: bars.count - 1).frame.maxY
        for _ in 0..<12 {
            // A sliver of a large-text row can be hittable while its center is outside the sheet.
            let bounds = list.frame
            let inset = bounds.insetBy(dx: 0, dy: 12)
            let visible = inset.inset(by: UIEdgeInsets(top: max(0, barBottom + 8 - inset.minY), left: 0, bottom: 0, right: 0))
            let frame = element.exists ? element.frame : .zero
            if !frame.isEmpty, visible.contains(CGPoint(x: frame.midX, y: frame.midY)), element.isHittable { return }
            // Short landscape lists can coast past a tile at the default speed.
            let distance = frame.isEmpty ? 0.5 : (frame.midY - visible.midY) / bounds.height
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: distance < 0 ? 0.3 : 0.85))
            let end = start.withOffset(CGVector(dx: 0, dy: -min(0.5, max(-0.5, distance)) * bounds.height))
            start.press(forDuration: 0.05, thenDragTo: end,
                        withVelocity: bounds.width > bounds.height ? 180 : .default, thenHoldForDuration: 0.3)
        }
        XCTFail("Could not scroll to the shortcut control. " + app.debugDescription)
    }
    private func openSheet(_ app: XCUIApplication, customize: Bool = true) {
        let shortcuts = app.buttons["mac-shortcuts-open"]; reveal(shortcuts, in: app, editor: true); shortcuts.tap()
        XCTAssertTrue(app.navigationBars["My Macs Shortcuts"].waitForExistence(timeout: 5))
        let follow = app.switches["mac-use-app-defaults"]
        XCTAssertTrue(follow.waitForExistence(timeout: 4), app.debugDescription)
        if customize, follow.value as? String == "1" { setInheritance(false, app: app) }
    }
    private func setInheritance(_ enabled: Bool, app: XCUIApplication) {
        let follow = app.switches["mac-use-app-defaults"]
        reveal(follow, in: app)
        follow.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let toggled = app.switches.matching(identifier: "mac-use-app-defaults")
            .matching(NSPredicate(format: "value == %@", enabled ? "1" : "0")).firstMatch
        XCTAssertTrue(toggled.waitForExistence(timeout: 4), app.debugDescription)
    }
    private func openAppDefaults(_ app: XCUIApplication) {
        app.buttons["qa-app-settings"].tap()
        let settings = app.buttons["settings-mac-shortcuts"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), app.debugDescription)
        settings.tap()
        XCTAssertTrue(app.buttons["mac-defaults-save"].waitForExistence(timeout: 5))
    }
    private func closeAppSettings(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["App Settings"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["mac-connect-" + first].waitForExistence(timeout: 5))
    }
    private func choose(_ gesture: String, _ action: String, app: XCUIApplication) {
        let adding = gesture.hasSuffix("-second") && !app.buttons[gesture].exists
        let row = app.buttons[adding ? String(gesture.dropLast("-second".count)) : gesture]
        reveal(row, in: app); row.tap()
        if adding {
            let add = app.buttons["mac-shortcut-add-second"]
            reveal(add, in: app); add.tap()
        }
        let option = app.buttons["mac-shortcut-option-" + action]
        reveal(option, in: app)
        XCTAssertFalse(app.buttons["mac-shortcut-option-desktop"].exists)
        if gesture == "mac-open-on-tap" || adding { XCTAssertFalse(app.buttons["mac-shortcut-option-none"].exists) }
        option.tap()
        XCTAssertTrue(app.navigationBars["My Macs Shortcuts"].waitForExistence(timeout: 4), app.debugDescription)
    }
    private func capture(_ name: String, app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func previewRow(_ app: XCUIApplication) -> XCUIElement { app.buttons["mac-swipe-preview"] }
    private func fullSwipe(_ row: XCUIElement, left: Bool, app: XCUIApplication) {
        reveal(row, in: app)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.94 : 0.06, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.002 : 0.998, dy: row.frame.midY / app.frame.height))
        start.press(forDuration: 0.1, thenDragTo: end)
    }
    private func status(_ app: XCUIApplication, contains text: String) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        XCTAssertTrue(app.staticTexts.matching(identifier: "mac-preview-status").matching(predicate).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
    }
    private func done(_ app: XCUIApplication) { app.buttons["mac-shortcut-done"].tap(); XCTAssertTrue(app.navigationBars["Edit Mac"].waitForExistence(timeout: 5)) }
    func testAppDefaultsDriveBothRowsAndSurviveRelaunch() {
        let app = launch(); defer { app.terminate() }
        openAppDefaults(app)
        checkBothSides(app)
        capture("default-map", app: app)
        choose("mac-open-on-tap", "terminal", app: app)
        choose("mac-swipe-left", "mirror", app: app)
        choose("mac-swipe-left-second", "virtual", app: app)
        choose("mac-swipe-right", "none", app: app)
        capture("app-defaults", app: app)
        app.buttons["mac-defaults-save"].tap(); closeAppSettings(app)
        let opened = app.staticTexts["qa-shortcut-route"]
        for (id, name) in [(first, "First Mac"), (second, "Second Mac")] {
            let row = app.buttons["mac-connect-" + id]
            XCTAssertTrue(row.label.contains("Terminal"))
            row.tap()
            XCTAssertEqual(opened.label, name + " · Terminal")
            fullSwipe(row, left: true, app: app)
            let extra = app.buttons["mac-swipe-left-" + id + "-second"]
            XCTAssertTrue(extra.waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["mac-swipe-left-" + id].isHittable)
            XCTAssertEqual(opened.label, name + " · Terminal")
            extra.tap()
            XCTAssertEqual(opened.label, name + " · Virtual Display")
            fullSwipe(row, left: false, app: app)
            XCTAssertFalse(app.buttons["mac-swipe-right-" + id].exists)
            XCTAssertEqual(opened.label, name + " · Virtual Display")
        }
        app.terminate(); app.launchArguments = []; app.launch()
        edit(app, first); openSheet(app, customize: false)
        XCTAssertTrue(app.buttons["mac-edit-app-defaults"].exists)
        XCTAssertFalse(app.buttons["mac-open-on-tap"].exists)
        XCTAssertFalse(app.buttons["mac-swipe-left-second"].exists)
        capture("using-defaults", app: app)
        setInheritance(false, app: app)
        XCTAssertEqual(app.buttons["mac-open-on-tap"].value as? String, "Terminal")
        XCTAssertEqual(app.buttons["mac-swipe-left-second"].value as? String, "Virtual Display")
    }
    func testCustomMacIgnoresNewDefaultsUntilReenabled() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "mirror", app: app)
        done(app); app.buttons["Save"].tap()
        edit(app, second); openSheet(app, customize: false)
        app.buttons["mac-edit-app-defaults"].tap()
        choose("mac-open-on-tap", "terminal", app: app)
        app.buttons["mac-defaults-save"].tap()
        XCTAssertTrue(app.buttons["mac-edit-app-defaults"].waitForExistence(timeout: 4))
        previewRow(app).tap(); status(app, contains: "Open on Tap → Terminal")
        done(app); app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["mac-connect-" + first].label.contains("Mirror Mac Screen"))
        XCTAssertTrue(app.buttons["mac-connect-" + second].label.contains("Terminal"))
        edit(app, first); openSheet(app, customize: false)
        setInheritance(true, app: app)
        done(app); app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["mac-connect-" + first].label.contains("Mirror Mac Screen"))
        edit(app, first); openSheet(app, customize: false)
        setInheritance(true, app: app)
        done(app); app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["mac-connect-" + first].label.contains("Terminal"))
    }
    func testResetAllRequiresConfirmationAndRespectsCancel() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "terminal", app: app)
        done(app); app.buttons["Save"].tap()
        openAppDefaults(app)
        choose("mac-open-on-tap", "trackpad", app: app)
        let reset = app.buttons["mac-shortcuts-reset-all"]
        reveal(reset, in: app); reset.tap()
        app.alerts.buttons["Cancel"].tap()
        app.buttons["Cancel"].tap(); closeAppSettings(app)
        XCTAssertTrue(app.buttons["mac-connect-" + first].label.contains("Terminal"))
        XCTAssertTrue(app.buttons["mac-connect-" + second].label.contains("Screen Sharing"))
        openAppDefaults(app)
        choose("mac-open-on-tap", "trackpad", app: app)
        reveal(reset, in: app); reset.tap()
        app.alerts.buttons["Save and Reset All"].tap(); closeAppSettings(app)
        for id in [first, second] {
            XCTAssertTrue(app.buttons["mac-connect-" + id].label.contains("Trackpad & Keyboard"))
        }
    }
    func testDisplayChoicesCancelSaveAndPerMacIsolation() {
        let app = launch(); defer { app.terminate() }
        edit(app, first)
        let virtual = app.buttons["mac-display-virtual"], mirror = app.buttons["mac-display-mirror"]
        reveal(mirror, in: app, editor: true)
        XCTAssertTrue(virtual.isSelected); mirror.tap(); XCTAssertTrue(mirror.isSelected)
        app.buttons["Cancel"].tap(); edit(app, first); reveal(mirror, in: app, editor: true)
        XCTAssertTrue(virtual.isSelected, "Cancel must discard the draft")
        mirror.tap(); app.buttons["Save"].tap(); edit(app, first); reveal(mirror, in: app, editor: true)
        XCTAssertTrue(mirror.isSelected); capture("mirror-display-choice", app: app)
        app.buttons["Cancel"].tap(); edit(app, second); reveal(mirror, in: app, editor: true)
        XCTAssertTrue(virtual.isSelected, "Display choices must be isolated per Mac")
    }
    func testDesktopSizeAppearsWithVirtualDisplayAndKeepsItsChoice() {
        let app = launch(large: true, dark: true); defer { app.terminate() }
        edit(app, first)
        let virtual = app.buttons["mac-display-virtual"], mirror = app.buttons["mac-display-mirror"]
        reveal(virtual, in: app, editor: true); XCTAssertTrue(virtual.isSelected)
        let size = app.buttons["mac-desktop-size"]
        reveal(size, in: app, editor: true)
        XCTAssertFalse(app.buttons["Advanced"].exists)
        capture("virtual-display-choice-large-text", app: app)
        size.tap()
        let more = app.buttons["More Space"]
        XCTAssertTrue(more.waitForExistence(timeout: 3))
        for title in ["Larger Text", "Balanced", "Device Landscape"] {
            XCTAssertTrue(app.buttons[title].exists, title)
        }
        XCTAssertEqual(app.buttons["Device Portrait"].exists, UIDevice.current.userInterfaceIdiom == .phone)
        capture("virtual-display-size-options", app: app)
        more.tap()
        reveal(mirror, in: app, editor: true); mirror.tap(); XCTAssertTrue(mirror.isSelected)
        XCTAssertFalse(size.exists)
        capture("mirror-display-hides-desktop-size", app: app)
        reveal(virtual, in: app, editor: true); virtual.tap()
        reveal(size, in: app, editor: true)
        XCTAssertTrue(size.label.contains("More Space") || (size.value as? String)?.contains("More Space") == true, size.debugDescription)
        app.buttons["Save"].tap(); edit(app, first); reveal(size, in: app, editor: true)
        XCTAssertTrue(size.label.contains("More Space") || (size.value as? String)?.contains("More Space") == true, size.debugDescription)
    }
    private func checkBothSides(_ app: XCUIApplication) {
        let tiles = ["mac-swipe-right", "mac-open-on-tap", "mac-swipe-left"].map { app.buttons[$0] }
        for tile in tiles {
            XCTAssertTrue(tile.isHittable, app.debugDescription)
            XCTAssertGreaterThanOrEqual(tile.frame.width, 44)
            XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
            XCTAssertEqual(tile.frame.midY, tiles[1].frame.midY, accuracy: 1)
        }
        XCTAssertLessThanOrEqual(tiles[0].frame.maxX, tiles[1].frame.minX + 1)
        XCTAssertLessThanOrEqual(tiles[1].frame.maxX, tiles[2].frame.minX + 1)
        XCTAssertFalse(app.buttons["mac-shortcut-add-second"].exists)
    }
    func testMacMapMatchesRevealedEdgesAndPickerBackPreservesChoices() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        checkBothSides(app)
        capture("shared-shortcuts-sheet", app: app)
        app.buttons["mac-swipe-left"].tap()
        XCTAssertTrue(app.buttons["mac-shortcut-option-terminal"].isSelected)
        capture("swipe-picker", app: app)
        app.buttons["mac-shortcut-add-second"].tap()
        XCTAssertFalse(app.buttons["mac-shortcut-option-terminal"].exists)
        // Duo may put Back in the side toolbar instead of the title bar.
        let back = app.buttons["BackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 4), app.debugDescription)
        back.tap()
        XCTAssertTrue(app.buttons["mac-shortcut-add-second"].waitForExistence(timeout: 4), app.debugDescription)
        back.tap()
        XCTAssertTrue(app.buttons["mac-swipe-left"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["mac-swipe-left-second"].exists)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
    }
    func testOnePreviewSupportsRepeatedTapAndBothNativeFullSwipesWithoutConnecting() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        previewRow(app).tap(); status(app, contains: "Open on Tap → Virtual Display")
        fullSwipe(previewRow(app), left: true, app: app); status(app, contains: "Swipe Left → Terminal")
        fullSwipe(previewRow(app), left: false, app: app); status(app, contains: "Swipe Right → Trackpad & Keyboard")
        previewRow(app).tap(); previewRow(app).tap(); status(app, contains: "Open on Tap → Virtual Display")
        capture("shared-preview-tap", app: app)
        done(app); app.buttons["Save"].tap()
        XCTAssertEqual(app.staticTexts["qa-shortcut-route"].label, "No connection opened")
    }
    func testChangingMappingsUpdatesBothDirectionsAndTapInTheSamePreview() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "terminal", app: app)
        choose("mac-swipe-left", "mirror", app: app)
        choose("mac-swipe-right", "terminal", app: app)
        let row = previewRow(app); reveal(row, in: app); row.tap(); status(app, contains: "Open on Tap → Terminal")
        row.swipeLeft(); let left = app.buttons["mac-preview-left"]
        XCTAssertTrue(left.waitForExistence(timeout: 3)); XCTAssertEqual(left.label, "Mirror Mac Screen"); left.tap()
        status(app, contains: "Swipe Left → Mirror Mac Screen")
        row.swipeRight(); let right = app.buttons["mac-preview-right"]
        XCTAssertTrue(right.waitForExistence(timeout: 3)); XCTAssertEqual(right.label, "Terminal"); right.tap()
        status(app, contains: "Swipe Right → Terminal")
        capture("shared-preview-right-terminal", app: app)
        done(app); app.buttons["Save"].tap()
        XCTAssertEqual(app.staticTexts["qa-shortcut-route"].label, "No connection opened")
    }
    func testNoneDisablesOnlyItsDirectionAndCancelDiscardsAllDraftChanges() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-swipe-left", "none", app: app)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "None")
        let row = previewRow(app); reveal(row, in: app); row.swipeLeft()
        XCTAssertFalse(app.buttons["mac-preview-left"].exists)
        fullSwipe(row, left: false, app: app); status(app, contains: "Swipe Right → Trackpad & Keyboard")
        choose("mac-open-on-tap", "terminal", app: app)
        done(app); app.buttons["Cancel"].tap()
        edit(app, first); openSheet(app)
        XCTAssertEqual(app.buttons["mac-open-on-tap"].value as? String, "Virtual Display")
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
    }
    func testSaveRelaunchAndPerMacIndependence() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "terminal", app: app); choose("mac-swipe-left", "trackpad", app: app); choose("mac-swipe-right", "none", app: app)
        done(app); app.buttons["Save"].tap()
        app.buttons["mac-connect-" + first].tap()
        XCTAssertEqual(app.staticTexts["qa-shortcut-route"].label, "First Mac · Terminal")
        app.terminate(); app.launchArguments = []; app.launch()
        edit(app, first); openSheet(app)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Trackpad & Keyboard")
        XCTAssertEqual(app.buttons["mac-swipe-right"].value as? String, "None")
        done(app); app.buttons["Cancel"].tap()
        edit(app, second); openSheet(app)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
        XCTAssertEqual(app.buttons["mac-swipe-right"].value as? String, "Trackpad & Keyboard")
    }
    func testRealListSwipesStillUseChoicesAndReorderSuppressesThem() {
        let app = launch(); defer { app.terminate() }
        let row = app.buttons["mac-connect-" + first]
        row.swipeLeft(); let left = app.buttons["mac-swipe-left-" + first]
        XCTAssertTrue(left.waitForExistence(timeout: 3)); left.tap()
        XCTAssertEqual(app.staticTexts["qa-shortcut-route"].label, "First Mac · Terminal")
        fullSwipe(row, left: false, app: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "First Mac · Trackpad & Keyboard")).firstMatch.waitForExistence(timeout: 3))
        app.buttons["macs-edit-order"].tap(); row.swipeLeft()
        XCTAssertFalse(app.buttons["mac-swipe-left-" + first].exists)
        XCTAssertFalse(app.buttons["mac-manage-" + first].exists)
    }
    func testFullSwipeOnPairsOnlyRevealsBothInPreviewAndRealRows() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-swipe-left-second", "mirror", app: app)
        capture("both-sides", app: app)
        let preview = previewRow(app)
        fullSwipe(preview, left: false, app: app)
        status(app, contains: "Swipe Right → Trackpad & Keyboard")
        choose("mac-swipe-right-second", "virtual", app: app)
        capture("paired-shortcuts", app: app)
        for edge in ["mac-swipe-left", "mac-swipe-right"] {
            let outer = app.buttons[edge].frame, inner = app.buttons[edge + "-second"].frame
            for frame in [outer, inner] {
                XCTAssertGreaterThanOrEqual(frame.height, 44)
                XCTAssertGreaterThanOrEqual(frame.width, 44)
            }
            XCTAssertEqual(outer.midY, inner.midY, accuracy: 1)
            if edge == "mac-swipe-left" { XCTAssertLessThanOrEqual(inner.maxX, outer.minX + 1) }
            else { XCTAssertLessThanOrEqual(outer.maxX, inner.minX + 1) }
        }
        fullSwipe(preview, left: true, app: app)
        let primary = app.buttons["mac-preview-left"]
        XCTAssertTrue(primary.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["mac-preview-left-second"].isHittable)
        status(app, contains: "Tap or swipe to preview")
        primary.tap(); status(app, contains: "Swipe Left → Terminal")
        fullSwipe(preview, left: false, app: app)
        let secondary = app.buttons["mac-preview-right-second"]
        XCTAssertTrue(secondary.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["mac-preview-right"].isHittable)
        status(app, contains: "Swipe Left → Terminal")
        secondary.tap(); status(app, contains: "Swipe Right → Virtual Display")
        done(app); app.buttons["Save"].tap()
        let opened = app.staticTexts["qa-shortcut-route"]
        XCTAssertEqual(opened.label, "No connection opened")
        app.terminate(); app.launchArguments = []; app.launch()
        let row = app.buttons["mac-connect-" + first]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        for (left, direction, primary, extra) in [
            (true, "left", "Terminal", "Mirror Mac Screen"),
            (false, "right", "Trackpad & Keyboard", "Virtual Display")
        ] {
            if left { row.swipeLeft() } else { row.swipeRight() }
            let prefix = "mac-swipe-" + direction + "-" + first
            let other = app.buttons[prefix + "-second"]
            XCTAssertTrue(other.waitForExistence(timeout: 4), app.debugDescription)
            XCTAssertEqual(app.buttons[prefix].label, primary)
            XCTAssertEqual(other.label, extra)
            XCTAssertEqual(app.buttons[prefix].frame.midX > other.frame.midX, left)
            capture("paired-list-" + direction, app: app)
            other.tap()
            XCTAssertEqual(opened.label, "First Mac · " + extra)
            fullSwipe(row, left: left, app: app)
            XCTAssertTrue(other.waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons[prefix].isHittable)
            XCTAssertEqual(opened.label, "First Mac · " + extra)
            app.buttons[prefix].tap()
            XCTAssertTrue(opened.wait(for: \.label, toEqual: "First Mac · " + primary, timeout: 4))
        }
    }

    func testSecondShortcutSwapsRemovesAndCancelsPerDirection() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        let left = app.buttons["mac-swipe-left-second"]
        let right = app.buttons["mac-swipe-right-second"]
        XCTAssertFalse(left.exists)
        choose("mac-swipe-left-second", "virtual", app: app)
        app.buttons["mac-swipe-left"].tap()
        XCTAssertFalse(app.buttons["mac-shortcut-option-virtual"].exists)
        XCTAssertFalse(app.buttons["mac-shortcut-option-none"].exists)
        app.buttons["mac-shortcut-swap"].tap()
        XCTAssertEqual(left.value as? String, "Terminal")
        XCTAssertFalse(right.exists)
        reveal(left, in: app); left.tap()
        XCTAssertFalse(app.buttons["mac-shortcut-option-virtual"].exists)
        capture("second-picker", app: app)
        app.buttons["mac-shortcut-swap"].tap()
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
        XCTAssertEqual(left.value as? String, "Virtual Display")
        left.tap()
        app.buttons["mac-shortcut-remove"].tap()
        XCTAssertFalse(left.exists)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
        choose("mac-swipe-left-second", "mirror", app: app)
        app.buttons["mac-swipe-left"].tap()
        app.buttons["mac-shortcut-remove"].tap()
        XCTAssertFalse(left.exists)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Mirror Mac Screen")
        fullSwipe(previewRow(app), left: true, app: app)
        status(app, contains: "Swipe Left → Mirror Mac Screen")
        choose("mac-swipe-right-second", "terminal", app: app)
        done(app); app.buttons["Cancel"].tap()
        edit(app, first); openSheet(app)
        XCTAssertFalse(right.exists)
        XCTAssertEqual(app.buttons["mac-swipe-left"].value as? String, "Terminal")
    }
    func testMirrorAndVirtualLaunchIndependentlyFromTheSameMac() {
        let app = launch(); defer { app.terminate() }
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "mirror", app: app)
        choose("mac-swipe-right", "virtual", app: app)
        done(app); app.buttons["Save"].tap()

        let row = app.buttons["mac-connect-" + first]
        let opened = app.staticTexts["qa-shortcut-route"]
        row.tap()
        XCTAssertEqual(opened.label, "First Mac · Mirror Mac Screen")
        row.swipeRight()
        let swipe = app.buttons["mac-swipe-right-" + first]
        XCTAssertTrue(swipe.waitForExistence(timeout: 3))
        swipe.tap()
        XCTAssertEqual(opened.label, "First Mac · Virtual Display")

        app.buttons["mac-manage-" + first].tap()
        app.buttons["Mirror Mac Screen"].tap()
        XCTAssertEqual(opened.label, "First Mac · Mirror Mac Screen")
        app.buttons["mac-manage-" + first].tap()
        app.buttons["Virtual Display"].tap()
        XCTAssertEqual(opened.label, "First Mac · Virtual Display")
    }
    func testLargeTextDarkSheetKeepsPreviewAndAllChoicesReachable() {
        let app = launch(large: true, dark: true); defer { app.terminate() }
        edit(app, first); openSheet(app)
        let row = previewRow(app); reveal(row, in: app); row.swipeRight()
        let right = app.buttons["mac-preview-right"]; XCTAssertTrue(right.waitForExistence(timeout: 3)); right.tap()
        status(app, contains: "Swipe Right → Trackpad & Keyboard")
        capture("shared-shortcuts-large-dark", app: app)
        let tap = app.buttons["mac-open-on-tap"]
        reveal(tap, in: app)
        XCTAssertGreaterThan(tap.frame.height, 70)
        for gesture in ["mac-open-on-tap", "mac-swipe-left", "mac-swipe-right"] { choose(gesture, "trackpad", app: app) }
        choose("mac-swipe-right", "none", app: app)
        choose("mac-swipe-left-second", "mirror", app: app)
        let inner = app.buttons["mac-swipe-left-second"]
        reveal(inner, in: app)
        let outer = app.buttons["mac-swipe-left"]
        XCTAssertLessThanOrEqual(inner.frame.maxX, outer.frame.minX + 1)
        XCTAssertTrue(inner.isHittable && outer.isHittable)
        XCTAssertEqual(inner.frame.height, outer.frame.height, accuracy: 1)
        if inner.frame.width < 200 {
            // At accessibility3 both labels need two lines below the icon.
            // The previous 124-point row clipped the second line.
            XCTAssertGreaterThan(inner.frame.height, 135)
        }
        capture("large-text-pair", app: app)
        done(app); app.buttons["Cancel"].tap()
    }
    func testLandscapeSheetKeepsChoicesAndDoneReachable() {
        let app = launch(large: true); defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        app.terminate(); XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["--large-text"]; app.launch()
        XCTAssertTrue(app.buttons["mac-connect-" + first].waitForExistence(timeout: 10))
        edit(app, first); openSheet(app)
        choose("mac-open-on-tap", "trackpad", app: app); choose("mac-swipe-left", "none", app: app); choose("mac-swipe-right", "terminal", app: app)
        done(app); app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["mac-connect-" + first].waitForExistence(timeout: 5))
    }
}
