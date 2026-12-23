import XCTest
import UIKit
import StoreKitTest
@testable import Mac_Companion

@MainActor private final class ComposerAdmissionProbe: NSObject {
    @objc var interruptionHandler: (() -> Void)?
    @objc var sending: Bool { false }
    var available: (() -> Bool)?
    var send: ((String, @escaping DirectTextDeliveryCompletion) -> Void)?
    @objc func invalidate() { available = nil; send = nil }
    @objc weak var shortcutBar: UIView?
    @objc func present(from controller: UIViewController, available: @escaping () -> Bool,
                       send: @escaping (String, @escaping DirectTextDeliveryCompletion) -> Void) {
        self.available = available; self.send = send
    }
    @objc func present(from controller: UIViewController, initialText: String?, savedTitle: String?,
                       available: @escaping () -> Bool, send: @escaping (String, @escaping DirectTextDeliveryCompletion) -> Void) {
        self.available = available; self.send = send
    }
}

@MainActor private final class ComposerPanProbe: UIPanGestureRecognizer {
    var simulatedState: UIGestureRecognizer.State = .possible
    override var state: UIGestureRecognizer.State {
        get { simulatedState }
        set { simulatedState = newValue }
    }
}

@MainActor final class TextComposerTests: XCTestCase {
    func testInlineWaitKeepsDraftButNeverReplaysSendOrConfirmation() throws {
        let composer = DirectTextComposer(macName: "Test", mode: "desktop")
        let draft = composer.draft
        var sent = [String]()
        draft.configure(available: { [weak draft] in draft?.waitingForPicture == false }) { text, done in
            sent.append(text)
            done(.written, nil)
        }
        draft.edit("Unsent")
        composer.waitForPicture(true)
        XCTAssertFalse(draft.canSend)
        draft.requestSend()
        XCTAssertEqual(draft.text, "Unsent")
        composer.waitForPicture(false)
        XCTAssertTrue(draft.canSend)
        draft.edit("line\nbreak")
        draft.requestSend()
        let old = try XCTUnwrap(draft.review)
        composer.waitForPicture(true)
        draft.confirmSend(old)
        XCTAssertNil(draft.review)
        composer.waitForPicture(false)
        XCTAssertEqual(draft.text, "line\nbreak")
        XCTAssertTrue(sent.isEmpty)
        draft.requestSend()
        draft.confirmSend(try XCTUnwrap(draft.review))
        XCTAssertEqual(sent, ["line\nbreak"])
        draft.edit("Private")
        composer.waitForPicture(true)
        composer.invalidate()
        composer.waitForPicture(false)
        XCTAssertFalse(draft.active)
        XCTAssertTrue(draft.text.isEmpty)
    }

    private func presentedPanel(for composer: DirectTextComposer, from root: UIViewController) async throws -> DirectTextComposerPanel {
        try await waitForComposerUI("the owned composer's completed presentation") {
            guard let panel = root.presentedViewController as? DirectTextComposerPanel else { return false }
            return panel.draft === composer.draft && !panel.isBeingPresented && !panel.isBeingDismissed && panel.view.window != nil
        }
        return try XCTUnwrap(root.presentedViewController as? DirectTextComposerPanel)
    }

    func testDuoComposerRegionPolicyKeepsInputPageAndOnlyYieldsInactiveStrip() {
        let book = CGRect(x: 465, y: 0, width: 20, height: 669)
        let tabletop = CGRect(x: 0, y: 465, width: 669, height: 20)
        let cases: [(CGRect, CGRect, CGRect, CGRect)] = [
            (.init(x: 0, y: 0, width: 951, height: 669), book, .zero, .init(x: 485, y: 617, width: 466, height: 52)),
            (.init(x: 0, y: 0, width: 951, height: 669), book, .init(x: 0, y: 401, width: 951, height: 268), .init(x: 485, y: 349, width: 466, height: 52)),
            (.init(x: 0, y: 0, width: 669, height: 951), tabletop, .init(x: 0, y: 601, width: 669, height: 350), .init(x: 0, y: 549, width: 669, height: 52)),
            (.init(x: 0, y: 0, width: 669, height: 951), tabletop, .init(x: 0, y: 450, width: 669, height: 501), .init(x: 0, y: 398, width: 669, height: 52)),
            // Reverse configurations use their actual local division coordinates.
            (.init(x: 0, y: 0, width: 951, height: 669), .init(x: 450, y: 0, width: 20, height: 669), .init(x: 0, y: 365, width: 951, height: 304), .init(x: 470, y: 293, width: 481, height: 72)),
            (.init(x: 0, y: 0, width: 669, height: 951), .init(x: 0, y: 450, width: 669, height: 20), .init(x: 0, y: 610, width: 669, height: 341), .init(x: 0, y: 538, width: 669, height: 72))
        ]
        for (safe, division, keyboard, bar) in cases {
            for active in [false, true] {
                let decision = DirectComposerPlacement.region(safe: safe, division: division, keyboard: keyboard,
                    shortcutBar: bar, mayYieldShortcutBar: !active)
                XCTAssertTrue(decision.fitsEditor); XCTAssertGreaterThanOrEqual(decision.area.height, 112)
                XCTAssertTrue(safe.contains(decision.area)); XCTAssertFalse(decision.area.intersects(division))
                XCTAssertFalse(decision.area.intersects(keyboard))
                if active { XCTAssertFalse(decision.yieldsShortcutBar) }
                if !decision.yieldsShortcutBar { XCTAssertFalse(decision.area.intersects(bar)) }
            }
        }
        let safe = CGRect(x: 0, y: 0, width: 669, height: 951)
        let keyboard = CGRect(x: 0, y: 625, width: 669, height: 326), bar = CGRect(x: 0, y: 573, width: 669, height: 52)
        let inactive = DirectComposerPlacement.region(safe: safe, division: tabletop, keyboard: keyboard, shortcutBar: bar, mayYieldShortcutBar: true)
        XCTAssertTrue(inactive.yieldsShortcutBar); XCTAssertGreaterThanOrEqual(inactive.area.minY, tabletop.maxY)
        let active = DirectComposerPlacement.region(safe: safe, division: tabletop, keyboard: keyboard, shortcutBar: bar, mayYieldShortcutBar: false)
        XCTAssertFalse(active.yieldsShortcutBar); XCTAssertLessThanOrEqual(active.area.maxY, tabletop.minY)
        let covered = DirectComposerPlacement.region(safe: safe, division: tabletop, keyboard: safe, shortcutBar: bar, mayYieldShortcutBar: true)
        XCTAssertFalse(covered.fitsEditor, "A fully covered window must not claim a reachable editor")
        for keyboard in [CGRect.zero, keyboard, CGRect(x: 120, y: 250, width: 400, height: 240)] {
            XCTAssertEqual(DirectComposerPlacement.region(safe: safe, division: .null, keyboard: keyboard, shortcutBar: bar,
                mayYieldShortcutBar: true).area, DirectComposerPlacement.area(safe: safe, keyboard: keyboard, shortcutBar: bar))
        }
    }

    func testDuoComposerRestoresStripAndKeepsActiveExecutionControlsVisible() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        root.view.frame.size = .init(width: 669, height: 951)
        let bar = TerminalKeyboardBar(terminal: nil, preferences: .init()); root.view.addSubview(bar)
        bar.frame = .init(x: 0, y: 573, width: 669, height: 52); bar.alpha = 0.8
        let originalAlpha = bar.alpha
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root); panel.view.frame = root.view.bounds
        panel.simulatedKeyboardFrame = .init(x: 0, y: 625, width: 669, height: 326)
        panel.setDivisionForComposerTesting(NSValue(cgRect: .init(x: 0, y: 465, width: 669, height: 20)))
        _ = panel.placementArea; XCTAssertEqual(bar.alpha, 0)
        bar.executionActive = true; _ = panel.placementArea
        XCTAssertEqual(bar.alpha, originalAlpha); XCTAssertLessThanOrEqual(panel.placementArea.maxY, 465)
        bar.executionActive = false; _ = panel.placementArea; XCTAssertEqual(bar.alpha, 0)
        panel.viewDidDisappear(false); XCTAssertEqual(bar.alpha, originalAlpha)
    }

    func testDuoComposerRenderedRegionsRetainDraftEditorAndReachableActions() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); root.view.backgroundColor = .systemIndigo
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = UIView(); bar.backgroundColor = .systemGray; root.view.addSubview(bar)
        let band = UIView(); band.backgroundColor = .systemPink; root.view.addSubview(band)
        let draft = DirectTextComposerDraft(macName: "Synthetic Duo", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("A geometry check must never send") })
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        for _ in 0..<150 {
            if descendants(panel.view).contains(where: { ($0 as? UITextView)?.isFirstResponder == true }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        // This fixture supplies keyboard rectangles explicitly. Suppress the
        // ordinary phone's separate keyboard window while retaining the same
        // first responder, so its unrelated inset cannot alter these fixtures.
        editor.inputView = UIView(frame: .zero); editor.reloadInputViews()
        try await Task.sleep(for: .milliseconds(250))
        draft.edit("Local Duo draft")
        try await Task.sleep(for: .milliseconds(80)); editor.selectedRange = NSRange(location: 3, length: 4)
        let selection = editor.selectedRange, epoch = draft.presentationEpoch
        let cases: [(String, CGSize, CGRect, CGRect, CGRect)] = [
            ("book", .init(width: 951, height: 669), .init(x: 465, y: 0, width: 20, height: 669), .zero, .init(x: 485, y: 617, width: 466, height: 52)),
            ("book-keyboard", .init(width: 951, height: 669), .init(x: 465, y: 0, width: 20, height: 669), .init(x: 0, y: 401, width: 951, height: 268), .init(x: 485, y: 349, width: 466, height: 52)),
            ("tabletop-keyboard", .init(width: 669, height: 951), .init(x: 0, y: 465, width: 669, height: 20), .init(x: 0, y: 601, width: 669, height: 350), .init(x: 0, y: 549, width: 669, height: 52)),
            ("tabletop-yield-strip", .init(width: 669, height: 951), .init(x: 0, y: 465, width: 669, height: 20), .init(x: 0, y: 625, width: 669, height: 326), .init(x: 0, y: 573, width: 669, height: 52)),
            ("tabletop-covered-input", .init(width: 669, height: 951), .init(x: 0, y: 465, width: 669, height: 20), .init(x: 0, y: 450, width: 669, height: 501), .init(x: 0, y: 398, width: 669, height: 52)),
            ("flat-return", .init(width: 669, height: 951), .null, .init(x: 0, y: 650, width: 669, height: 301), .init(x: 0, y: 598, width: 669, height: 52)),
            ("book-return", .init(width: 951, height: 669), .init(x: 465, y: 0, width: 20, height: 669), .init(x: 0, y: 401, width: 951, height: 268), .init(x: 485, y: 349, width: 466, height: 52))
        ]
        for (name, size, division, keyboard, shortcut) in cases {
            root.view.frame.size = size; panel.view.frame = root.view.bounds
            band.frame = division.isNull ? .zero : division; bar.frame = shortcut
            panel.simulatedKeyboardFrame = keyboard
            // The same capture harness also compiles against the preserved before
            // implementation, which does not yet expose the region fixture hook.
            let setter = NSSelectorFromString("setDivisionForComposerTesting:")
            if panel.responds(to: setter) { panel.perform(setter, with: NSValue(cgRect: division)) }
            for mode in ["floating", "expanded", "docked"] {
                draft.docked = mode == "docked"; draft.expanded = mode == "expanded"
                panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100)); panel.view.setNeedsLayout(); panel.view.layoutIfNeeded(); panel.view.layoutIfNeeded()
                let card = panel.panelFrame, send = panel.deliveryActionFrame, close = panel.closeActionFrame
                let image = UIGraphicsImageRenderer(bounds: panel.view.bounds).image { _ in
                    root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
                }
                let proof = XCTAttachment(image: image); proof.name = "duo-composer-" + name + "-" + mode; proof.lifetime = .keepAlways; add(proof)
                let geometry: [String: Any] = ["case": name, "mode": mode, "card": NSCoder.string(for: card),
                    "division": NSCoder.string(for: division), "keyboard": NSCoder.string(for: keyboard), "bar": NSCoder.string(for: shortcut),
                    "send": NSCoder.string(for: send), "close": NSCoder.string(for: close), "editorFirstResponder": editor.isFirstResponder,
                    "regionHook": panel.responds(to: setter), "barAlpha": bar.alpha]
                let data = try JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys])
                let metrics = XCTAttachment(data: data, uniformTypeIdentifier: "public.json"); metrics.name = (proof.name ?? name) + "-geometry"; metrics.lifetime = .keepAlways; add(metrics)
                XCTAssertFalse(card.intersects(division), "The mounted editor must stay on one side of the division")
                XCTAssertFalse(card.intersects(keyboard), "The editor must avoid the keyboard")
                if bar.alpha > 0 { XCTAssertFalse(card.intersects(shortcut), "A visible shortcut strip must remain clear") }
                XCTAssertTrue(card.contains(send)); XCTAssertTrue(card.contains(close))
                XCTAssertGreaterThanOrEqual(send.width, 44); XCTAssertGreaterThanOrEqual(send.height, 44)
                XCTAssertGreaterThanOrEqual(close.width, 44); XCTAssertGreaterThanOrEqual(close.height, 44)
                XCTAssertGreaterThanOrEqual(editor.bounds.height, 36)
                XCTAssertTrue(panel.view.bounds.contains(card)); XCTAssertTrue(panel.draft === draft)
                XCTAssertTrue(descendants(panel.view).contains { $0 === editor }); XCTAssertTrue(editor.isFirstResponder)
                XCTAssertEqual(editor.selectedRange, selection); XCTAssertEqual(draft.text, "Local Duo draft")
                XCTAssertEqual(draft.presentationEpoch, epoch)
            }
        }
        XCTAssertEqual(bar.alpha, 1, "Returning to a roomy layout restores the temporarily yielded strip")
    }

    func testDeliveryWarningKeepsTightEditorAboveShortcutBar() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = TerminalKeyboardBar(terminal: nil, preferences: .init())
        root.view.addSubview(bar)
        let draft = DirectTextComposerDraft(macName: "Synthetic Mac", mode: .desktop)
        draft.configure(available: { true }, send: { _, complete in
            complete(.uncertain, "Text may have been partially sent. Check your Mac before sending it again.")
        })
        draft.edit("test draft")
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.traitOverrides.preferredContentSizeCategory = .large
        panel.view.frame = .init(x: 0, y: 0, width: 390, height: 400)
        panel.view.layoutIfNeeded()
        panel.setDivisionForComposerTesting(NSValue(cgRect: .null))
        let safe = panel.view.safeAreaLayoutGuide.layoutFrame, stripTop = safe.minY + 144
        let strip = CGRect(x: safe.minX, y: stripTop, width: safe.width, height: 52)
        bar.frame = panel.view.convert(strip, to: root.view)
        panel.simulatedKeyboardFrame = CGRect(x: safe.minX, y: strip.maxY, width: safe.width,
            height: safe.maxY - strip.maxY)
        let originalArea = panel.placementArea
        XCTAssertEqual(bar.alpha, 1)

        draft.requestSend()
        panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
        XCTAssertEqual(panel.placementArea, originalArea)
        XCTAssertEqual(bar.alpha, 1)
        XCTAssertTrue(draft.deliveryIssueInDetails)
    }

    func testNearLimitCounterKeepsFlatEditorAndActionsInsideTheirPane() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = TerminalKeyboardBar(terminal: nil, preferences: .init())
        bar.translatesAutoresizingMaskIntoConstraints = true // This fixture owns the explicit strip rectangle.
        root.view.addSubview(bar)
        let draft = DirectTextComposerDraft(macName: "Synthetic Flat Mac", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Layout must never send") })
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        let originalCategory = panel.traitCollection.preferredContentSizeCategory
        defer { panel.traitOverrides.preferredContentSizeCategory = originalCategory; panel.viewDidDisappear(false) }
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        try await waitForComposerUI("the flat editor") { descendants(panel.view).contains { $0 is UITextView } }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        editor.inputView = UIView(frame: .zero); editor.reloadInputViews()
        defer { editor.resignFirstResponder(); editor.inputView = nil }
        try await Task.sleep(for: .milliseconds(250))
        let epoch = draft.presentationEpoch
        for category in [UIContentSizeCategory.large, .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge] {
            panel.traitOverrides.preferredContentSizeCategory = category
            for stripOffset: CGFloat in [132, 160] {
                for active in [false, true] {
                    bar.executionActive = active
                    for count in [3276, 3277, 4097] {
                        let text = String(repeating: "x", count: count); draft.edit(text)
                        for expanded in [false, true] {
                            root.view.frame.size = .init(width: 844, height: 400); panel.view.frame = root.view.bounds
                            panel.setDivisionForComposerTesting(NSValue(cgRect: CGRect.null))
                            let safe = panel.view.safeAreaLayoutGuide.layoutFrame, stripTop = safe.minY + stripOffset
                            let keyboard = CGRect(x: safe.minX, y: stripTop + 52, width: safe.width,
                                height: max(0, safe.maxY - stripTop - 52))
                            bar.frame = CGRect(x: safe.minX, y: stripTop, width: safe.width, height: 52)
                            panel.simulatedKeyboardFrame = keyboard; draft.expanded = expanded
                            for _ in 0..<3 {
                                panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                                try await Task.sleep(for: .milliseconds(100))
                            }
                            let card = panel.panelFrame, send = panel.deliveryActionFrame
                            let editorFrame = editor.convert(editor.bounds, to: panel.view)
                            let context = "\(category.rawValue), offset=\(stripOffset), active=\(active), scalars=\(count), expanded=\(expanded), safe=\(safe), card=\(card), editor=\(editorFrame), send=\(send), bar=\(bar.frame), keyboard=\(keyboard)"
                            XCTAssertTrue(card.contains(send), "Send clipped: \(context)")
                            XCTAssertTrue(card.contains(panel.closeActionFrame), "Close clipped: \(context)")
                            XCTAssertTrue(card.contains(panel.expansionActionFrame), "Expand clipped: \(context)")
                            XCTAssertTrue(card.contains(editorFrame), "Editor clipped: \(context)")
                            XCTAssertGreaterThanOrEqual(editorFrame.height, 36)
                            XCTAssertLessThanOrEqual(editorFrame.maxY, send.minY)
                            XCTAssertFalse(card.intersects(keyboard))
                            if bar.alpha > 0 { XCTAssertFalse(card.intersects(bar.frame)) }
                            if active { XCTAssertEqual(bar.alpha, 1, "Active execution controls must remain visible") }
                            if !active && category == .accessibilityExtraExtraExtraLarge && count == 3277 && stripOffset == 132 {
                                XCTAssertGreaterThanOrEqual(editorFrame.height,
                                    UIFont.preferredFont(forTextStyle: .body, compatibleWith: panel.traitCollection).lineHeight)
                            }
                            XCTAssertEqual(send.width, 44, accuracy: 0.5); XCTAssertEqual(send.height, 44, accuracy: 0.5)
                            XCTAssertEqual(draft.text, text); XCTAssertEqual(draft.presentationEpoch, epoch)
                            XCTAssertTrue(descendants(panel.view).contains { $0 === editor })
                            if category == .accessibilityExtraExtraExtraLarge && count == 3277 && expanded && !active {
                                let proof = XCTAttachment(image: UIGraphicsImageRenderer(bounds: panel.view.bounds).image { _ in
                                    panel.view.drawHierarchy(in: panel.view.bounds, afterScreenUpdates: true)
                                })
                                proof.name = stripOffset == 132 ? "flat-limit-details" : "flat-inline-counter"
                                proof.lifetime = .keepAlways; add(proof)
                            }
                        }
                    }
                }
            }
        }
    }

    func testNearLimitCounterKeepsTabletopEditorAndActionsInsideTheirPane() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = UIView(); root.view.addSubview(bar)
        let draft = DirectTextComposerDraft(macName: "Synthetic Duo", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Layout must never send") })
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        let originalCategory = panel.traitCollection.preferredContentSizeCategory
        defer {
            panel.traitOverrides.preferredContentSizeCategory = originalCategory
            panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
        }
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        try await waitForComposerUI("the rendered editor") { descendants(panel.view).contains { $0 is UITextView } }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        defer { editor.resignFirstResponder(); editor.inputView = nil }
        // The fixture supplies its own keyboard; keep the ordinary Simulator's
        // keyboard window from adding unrelated insets to the synthetic panes.
        editor.inputView = UIView(frame: .zero); editor.reloadInputViews()
        try await Task.sleep(for: .milliseconds(250))
        let keyboard = CGRect(x: 0, y: 625, width: 669, height: 326)
        let division = CGRect(x: 0, y: 465, width: 669, height: 20)
        let epoch = draft.presentationEpoch
        for category in [UIContentSizeCategory.large, .accessibilityMedium, .accessibilityLarge,
                         .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge] {
            panel.traitOverrides.preferredContentSizeCategory = category
            for count in [3276, 3277, 4097] {
                root.view.frame.size = .init(width: 669, height: 951); panel.view.frame = root.view.bounds
                panel.simulatedKeyboardFrame = keyboard; panel.setDivisionForComposerTesting(NSValue(cgRect: division))
                bar.frame = .init(x: 0, y: 573, width: 669, height: 52)
                let text = String(repeating: "x", count: count)
                draft.edit(text)
                for expanded in [false, true] {
                    draft.expanded = expanded
                    for _ in 0..<3 {
                        panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    let card = panel.panelFrame, send = panel.deliveryActionFrame, close = panel.closeActionFrame
                    let editorFrame = editor.convert(editor.bounds, to: panel.view)
                    let context = "\(category.rawValue), scalars=\(count), expanded=\(expanded)"
                    XCTAssertTrue(card.contains(send), "Send must remain inside the card: \(context)")
                    XCTAssertTrue(card.contains(close), "Close must remain inside the card: \(context)")
                    XCTAssertTrue(card.contains(panel.expansionActionFrame), "Expand must remain inside the card: \(context)")
                    XCTAssertTrue(card.contains(editorFrame), "Editor must remain inside the card: \(context)")
                    XCTAssertGreaterThanOrEqual(editorFrame.height, 36)
                    XCTAssertLessThanOrEqual(editorFrame.maxY, send.minY)
                    XCTAssertFalse(card.intersects(keyboard)); XCTAssertFalse(card.intersects(division))
                    if bar.alpha > 0 { XCTAssertFalse(card.intersects(bar.frame)) }
                    XCTAssertEqual(send.width, 44, accuracy: 0.5); XCTAssertEqual(send.height, 44, accuracy: 0.5)
                    XCTAssertEqual(draft.text, text); XCTAssertEqual(draft.presentationEpoch, epoch)
                    XCTAssertEqual(draft.sizeSummary != nil, count >= 3277)
                    if category == .accessibilityExtraLarge && count == 3277 && expanded {
                        let proof = XCTAttachment(image: UIGraphicsImageRenderer(bounds: panel.view.bounds).image { _ in
                            panel.view.drawHierarchy(in: panel.view.bounds, afterScreenUpdates: true)
                        })
                        proof.name = "tabletop-near-limit-accessibility"; proof.lifetime = .keepAlways; add(proof)
                    }
                }
            }
        }
    }

    func testOpenDuoComposerKeepsActionsAndFocusAcrossActualKeyboardRotations() async throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad,
            "Windowed iPad rotation uses XCUIDevice in ComposerSheetUITests/testFloatingRotationKeepsEditorCloseAndSendAboveKeyboard; scene requests cannot force its window aspect ratio.")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); root.view.backgroundColor = .systemBlue
        window.rootViewController = root; window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible(); scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        try await waitForComposerUI("portrait test window") { scene.interfaceOrientation == .portrait && window.bounds.height > window.bounds.width }
        let bar = UIView(); bar.translatesAutoresizingMaskIntoConstraints = false; root.view.addSubview(bar)
        NSLayoutConstraint.activate([bar.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.view.trailingAnchor), bar.heightAnchor.constraint(equalToConstant: 52),
            bar.bottomAnchor.constraint(equalTo: root.view.keyboardLayoutGuide.topAnchor)])
        let composer = DirectTextComposer(macName: "Synthetic Mac", mode: "desktop"); composer.shortcutBar = bar
        composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Rotation must never send") })
        let panel = try await presentedPanel(for: composer, from: root)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        try await waitForComposerUI("actual keyboard and initial editor focus") { editor.isFirstResponder && panel.view.keyboardLayoutGuide.layoutFrame.height > 120 }
        editor.insertText("Native rotation draft"); editor.selectedRange = NSRange(location: 3, length: 4)
        let selection = editor.selectedRange, epoch = composer.draft.presentationEpoch
        for orientation: UIInterfaceOrientationMask in [.portrait, .landscapeRight, .landscapeLeft, .portrait] {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))
            let expected: UIInterfaceOrientation = orientation == .portrait ? .portrait : orientation == .landscapeRight ? .landscapeRight : .landscapeLeft
            try await waitForComposerUI("the rotated native window") {
                scene.interfaceOrientation == expected && (expected.isPortrait ? window.bounds.height > window.bounds.width : window.bounds.width > window.bounds.height)
            }
            let bounds = panel.view.bounds
            let division = bounds.width > bounds.height
                ? CGRect(x: bounds.midX - 10, y: 0, width: 20, height: bounds.height)
                : CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
            // A closed Duo's landscape safe area can be too narrow for two
            // readable pages. Such a synthetic division uses full-window layout;
            // the rendered-region tests separately cover unfolded Book/Tabletop.
            var content = CGRect.null, input = CGRect.null
            let safe = panel.view.safeAreaLayoutGuide.layoutFrame
            let divided = CompanionVNCTabletopRegions(safe, division, &content, &input)
                || CompanionVNCBookRegions(safe, division, &content, &input)
            panel.setDivisionForComposerTesting(NSValue(cgRect: division))
            composer.draft.expanded = true
            do {
                try await waitForComposerUI("reachable composer after native keyboard rotation") {
                    let card = panel.panelFrame, keyboard = panel.view.keyboardLayoutGuide.layoutFrame
                    return card.height >= 112 && keyboard.height > 120 && panel.view.bounds.contains(card)
                        && (!divided || !card.intersects(division)) && !card.intersects(keyboard)
                        && card.contains(panel.deliveryActionFrame) && card.contains(panel.closeActionFrame)
                }
            } catch {
                print("Composer rotation geometry: orientation=\(expected.rawValue), bounds=\(panel.view.bounds), card=\(panel.panelFrame), keyboard=\(panel.view.keyboardLayoutGuide.layoutFrame), division=\(division), send=\(panel.deliveryActionFrame), close=\(panel.closeActionFrame)")
                throw error
            }
            try await Task.sleep(for: .milliseconds(350))
            let card = panel.panelFrame
            XCTAssertGreaterThanOrEqual(card.height, 112)
            XCTAssertFalse(card.intersects(panel.view.keyboardLayoutGuide.layoutFrame))
            if divided { XCTAssertFalse(card.intersects(division)) }
            XCTAssertTrue(card.contains(panel.deliveryActionFrame)); XCTAssertTrue(card.contains(panel.closeActionFrame))
            XCTAssertGreaterThanOrEqual(panel.deliveryActionFrame.height, 44); XCTAssertGreaterThanOrEqual(panel.closeActionFrame.height, 44)
            XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, selection)
            XCTAssertTrue(descendants(panel.view).contains { $0 === editor }); XCTAssertTrue(root.presentedViewController === panel)
            XCTAssertEqual(composer.draft.presentationEpoch, epoch); XCTAssertEqual(composer.draft.text, "Native rotation draft")
        }
    }

    func testSyntheticBackgroundRestoresForegroundAdmissionAfterThrowing() async throws {
        enum SyntheticFailure: Error { case expected }
        let lock = DirectAppLockV1.shared
        let original = UserDefaults.standard.object(forKey: DirectAppLockV1.preferenceKey) as? NSNumber
        do {
            try await withSyntheticApplicationBackground {
                XCTAssertFalse(lock.canResumeRemoteSession)
                XCTAssertEqual(UIApplication.shared.applicationState, .active, "The notification must not change real UIKit state")
                throw SyntheticFailure.expected
            }
            XCTFail("The synthetic failure must propagate")
        } catch SyntheticFailure.expected { }
        XCTAssertTrue(lock.foregroundActive)
        XCTAssertTrue(lock.canResumeRemoteSession)
        XCTAssertEqual(UserDefaults.standard.object(forKey: DirectAppLockV1.preferenceKey) as? NSNumber, original)
    }

    func testComposerMatchesSessionAppearanceWithoutChangingTheAppPreference() async throws {
        let original = DirectAppearanceV1.shared.app
        DirectAppearanceV1.shared.app = .light
        defer { DirectAppearanceV1.shared.app = original }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        for (mode, style, expected) in [("desktop", UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark),
                                        ("trackpad", .light, .dark), ("terminal", .dark, .dark), ("terminal", .light, .light)] {
            root.overrideUserInterfaceStyle = style
            let composer = DirectTextComposer(macName: "Synthetic Mac", mode: mode)
            composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Appearance must not send") })
            let panel = try XCTUnwrap(root.presentedViewController as? DirectTextComposerPanel)
            for _ in 0..<150 {
                if !panel.isBeingPresented, descendants(panel.view).contains(where: { ($0 as? UITextView)?.isFirstResponder == true }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
            XCTAssertEqual(panel.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(editor.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(DirectAppearanceV1.shared.app, .light, "Session chrome must not rewrite the app setting")
            composer.draft.edit("selection stays local")
            try await Task.sleep(for: .milliseconds(80)); editor.selectedRange = NSRange(location: 3, length: 4)
            let anchor = CGPoint(x: 0, y: 0.3); composer.draft.floatingAnchor = anchor
            panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
            for _ in 0..<2 {
                panel.toggleExpansion(); try await Task.sleep(for: .milliseconds(300))
                XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, NSRange(location: 3, length: 4))
                XCTAssertEqual(editor.traitCollection.userInterfaceStyle, expected)
                XCTAssertEqual(composer.draft.floatingAnchor, anchor)
                XCTAssertTrue(panel.panelFrame.contains(panel.expansionActionFrame))
            }
            XCTAssertFalse(composer.draft.expanded)
            XCTAssertEqual(composer.draft.text, "selection stays local")
            composer.invalidate()
            for _ in 0..<150 {
                if root.presentedViewController == nil { break }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    func testTerminalComposerFollowsLiveAppearanceChangesWithoutReplacingItsEditor() async throws {
        let appearance = DirectAppearanceV1.shared, originalApp = DirectAppearanceV1.shared.app
        let originalTerminal = appearance.terminal
        appearance.app = .system; appearance.terminal = .app
        defer { appearance.app = originalApp; appearance.terminal = originalTerminal }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic", address: "synthetic.invalid")
        let session = DirectTerminalSession(mac: mac), controller = TerminalController(session: session, customize: {})
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller; window.makeKeyAndVisible(); controller.applyAppearance(.unspecified)
        let composer = controller.textComposer
        defer {
            composer.invalidate(); session.stop(); window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        composer.present(from: controller, available: { true }, send: { _, _ in XCTFail("Appearance changes must not send input") })
        let panel = try XCTUnwrap(controller.presentedViewController as? DirectTextComposerPanel)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        for _ in 0..<150 {
            if !panel.isBeingPresented, descendants(panel.view).contains(where: { ($0 as? UITextView)?.isFirstResponder == true }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        XCTAssertEqual(editor.traitCollection.userInterfaceStyle, .light)
        composer.draft.edit("selection follows the theme")
        try await Task.sleep(for: .milliseconds(80)); editor.selectedRange = NSRange(location: 3, length: 4)
        let selection = editor.selectedRange
        // Window changes model an automatic system transition while the app stays
        // in the foreground. Explicit Terminal palettes must still take precedence.
        for (windowStyle, terminalStyle, expected) in [
            (UIUserInterfaceStyle.dark, UIUserInterfaceStyle.unspecified, UIUserInterfaceStyle.dark),
            (.light, .unspecified, .light), (.light, .dark, .dark),
            (.dark, .light, .light), (.dark, .unspecified, .dark)
        ] {
            window.overrideUserInterfaceStyle = windowStyle; controller.applyAppearance(terminalStyle)
            for _ in 0..<100 {
                if editor.traitCollection.userInterfaceStyle == expected,
                   controller.terminal.traitCollection.userInterfaceStyle == expected { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(controller.terminal.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(panel.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(editor.traitCollection.userInterfaceStyle, expected, "The open composer must follow Terminal's live appearance")
            XCTAssertTrue(descendants(panel.view).contains(where: { $0 === editor }))
            XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, selection)
            XCTAssertEqual(composer.draft.text, "selection follows the theme")
        }
    }

    func testTerminalComposerUsesItsNumberAndModifierBar() throws {
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic", address: "synthetic.invalid")
        let session = DirectTerminalSession(mac: mac); defer { session.stop() }
        let controller = TerminalController(session: session, customize: {})
        controller.loadViewIfNeeded()
        XCTAssertTrue(controller.textComposer.shortcutBar === controller.keyboardBar)
    }

    func testTerminalComposerCompactsExtraRowsAndRestoresThemAfterCloseAndInvalidation() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LifetimePro", withExtension: "storekit"))
        let store = try SKTestSession(contentsOf: url); store.disableDialogs = true; store.clearTransactions()
        DirectProAccess.shared.start(); _ = try await store.buyProduct(identifier: DirectProAccess.productID)
        for _ in 0..<250 {
            await DirectProAccess.shared.refresh()
            if DirectProAccess.shared.hasPro { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(DirectProAccess.shared.hasPro)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic", address: "synthetic.invalid")
        let session = DirectTerminalSession(mac: mac), controller = TerminalController(session: session, customize: {})
        session.connected = true // Synthetic connected chrome; no transport or input is used.
        window.rootViewController = controller; window.makeKeyAndVisible(); controller.updateControls()
        defer {
            controller.textComposer.invalidate(); session.stop(); window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible(); scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)); store.clearTransactions()
        }
        let bar = controller.keyboardBar
        let preferences = TerminalKeyboardPreferences(keys: [.f1, .f2])
        bar.configure(preferences); bar.setKeyboardFocused(true)
        XCTAssertEqual(bar.height, 99, accuracy: 1, "Numbers have an independent row while optional Navigation starts collapsed")
        // A windowed iPad retains its own shape when the display rotates.
        // Physical rotation is exercised by the near-limit UI journey instead.
        let windowed = UIDevice.current.userInterfaceIdiom == .pad
        for landscape in windowed ? [window.bounds.width > window.bounds.height] : [false, true] {
            if !windowed {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait))
                for _ in 0..<300 {
                    if (window.bounds.width > window.bounds.height) == landscape && controller.transitionCoordinator == nil { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                XCTAssertEqual(window.bounds.width > window.bounds.height, landscape)
            }
            for invalidate in [false, true] {
                controller.textComposer.present(from: controller, available: { true }, send: { _, _ in XCTFail("Layout must not send input") })
                let panel = try XCTUnwrap(controller.presentedViewController as? DirectTextComposerPanel)
                var lastFrames: [CGRect] = []
                for _ in 0..<300 {
                    let frames = [panel.view.keyboardLayoutGuide.layoutFrame, bar.frame, panel.panelFrame]
                    if !panel.isBeingPresented && panel.transitionCoordinator == nil && frames[0].height > 100 && frames == lastFrames { break }
                    lastFrames = frames; try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertFalse(panel.isBeingPresented)
                XCTAssertGreaterThan(panel.view.keyboardLayoutGuide.layoutFrame.height, 100)
                controller.textComposer.draft.edit("retained landscape draft")
                panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                XCTAssertEqual(bar.height, 99, accuracy: 1)
                XCTAssertEqual(controller.controls.isHidden, bar.isHidden, "Do not leave an orphan menu button when the row yields space")
                XCTAssertGreaterThanOrEqual(panel.panelFrame.height, 112)
                if bar.isHidden {
                    XCTAssertTrue(landscape, "Portrait must retain its visible shortcut row")
                    XCTAssertEqual(panel.panelFrame.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY - 8, accuracy: 1)
                } else {
                    XCTAssertEqual(bar.bounds.height, 99, accuracy: 1)
                    let shortcut = panel.view.convert(bar.bounds, from: bar)
                    XCTAssertEqual(panel.panelFrame.maxY, shortcut.minY - 8, accuracy: 1)
                    XCTAssertFalse(panel.panelFrame.intersects(shortcut))
                }
                XCTAssertTrue(panel.panelFrame.contains(panel.closeActionFrame)); XCTAssertTrue(panel.panelFrame.contains(panel.deliveryActionFrame))
                if invalidate { controller.textComposer.invalidate() }
                else { controller.textComposer.draft.close?() }
                for _ in 0..<300 {
                    if controller.presentedViewController == nil { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                XCTAssertNil(controller.presentedViewController)
                bar.setKeyboardFocused(true)
                XCTAssertFalse(bar.isHidden, "Restore the shortcut row after either close path")
                XCTAssertFalse(controller.controls.isHidden, "Restore the anchored menu with the row")
                XCTAssertEqual(bar.height, 99, accuracy: 1, "Restore both rows with number and custom keys intact")
                XCTAssertTrue(bar.subviews.flatMap { $0.subviews }.contains { !$0.isHidden && $0.accessibilityIdentifier == "terminal-extra-row-" + TerminalKeyboardRow.numbersID.uuidString })
            }
        }
    }

    func testComposerReservesTheShortcutBarAcrossKeyboardLayouts() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = UIView(); root.view.addSubview(bar)
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Layout must not send") })
        let panel = DirectTextComposerPanel(draft: draft); panel.shortcutBar = bar
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        try await Task.sleep(for: .milliseconds(300)); panel.view.endEditing(true)
        // Docked phone, rotated phone, tablet hardware keyboard and moved tablet keyboard.
        let layouts: [(CGSize, CGRect, CGRect)] = [
            (.init(width: 440, height: 956), .init(x: 0, y: 640, width: 440, height: 316), .init(x: 8, y: 588, width: 364, height: 48)),
            (.init(width: 440, height: 956), .init(x: 0, y: 640, width: 440, height: 316), .init(x: 0, y: 532, width: 440, height: 108)),
            (.init(width: 956, height: 440), .init(x: 0, y: 246, width: 956, height: 194), .init(x: 0, y: 194, width: 956, height: 52)),
            (.init(width: 1024, height: 1280), .zero, .init(x: 0, y: 1190, width: 1024, height: 52)),
            (.init(width: 1024, height: 1280), .init(x: 352, y: 100, width: 320, height: 260), .init(x: 0, y: 48, width: 1024, height: 52)),
            (.init(width: 1024, height: 1280), .init(x: 352, y: 60, width: 320, height: 260), .init(x: 0, y: 1190, width: 1024, height: 52)),
            (.init(width: 1024, height: 1280), .init(x: 352, y: 100, width: 320, height: 260), .init(x: 0, y: 1124, width: 1024, height: 156))
        ]
        draft.edit("retained layout draft")
        for (size, keyboard, shortcut) in layouts {
            root.view.frame.size = size; panel.view.frame = root.view.bounds
            bar.frame = shortcut; panel.simulatedKeyboardFrame = keyboard
            panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
            // Placement constraints update in viewDidLayoutSubviews. Let UIKit
            // apply the new constants before measuring the rendered card.
            try await Task.sleep(for: .milliseconds(30))
            panel.view.setNeedsLayout(); panel.view.layoutIfNeeded(); panel.view.layoutIfNeeded()
            let frame = panel.panelFrame
            XCTAssertFalse(frame.intersects(shortcut), "Bubble must leave the shortcut row visible")
            XCTAssertFalse(frame.intersects(keyboard), "Bubble must also avoid a moved keyboard")
            XCTAssertTrue(panel.view.bounds.contains(frame))
            // A moved keyboard can leave only 88 points of safe space. The
            // existing compact card clamps to that space instead of overlapping.
            XCTAssertGreaterThanOrEqual(frame.height, min(112, panel.placementArea.height))
            XCTAssertTrue(frame.contains(panel.closeActionFrame)); XCTAssertTrue(frame.contains(panel.deliveryActionFrame))
            if keyboard.isEmpty || keyboard.maxY >= size.height {
                XCTAssertEqual(frame.maxY, shortcut.minY - 8, accuracy: 1, "Bottom snap follows the bar, not the keyboard")
            }
            XCTAssertEqual(draft.text, "retained layout draft")
        }
        bar.isHidden = true; panel.simulatedKeyboardFrame = .zero
        panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
        XCTAssertEqual(panel.placementArea.maxY, panel.view.safeAreaLayoutGuide.layoutFrame.maxY - 8, accuracy: 1)
    }


    func testInlineFooterNativeEditorGrowsAndReservesExpansionSpaceWithSafeActions() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let root = UIViewController(); window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Layout must not send") })
        let panel = DirectTextComposerPanel(draft: draft)
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.view.frame = root.view.bounds; panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        panel.simulatedKeyboardFrame = .zero
        try await Task.sleep(for: .milliseconds(300)); panel.view.endEditing(true)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        let grabber = try XCTUnwrap(descendants(panel.view).first { $0.accessibilityIdentifier == "compose-grabber" })
        draft.edit("alpha"); try await Task.sleep(for: .milliseconds(80)); panel.view.layoutIfNeeded()
        let shortHeight = panel.panelFrame.height
        draft.edit("one\ntwo\nthree\nfour\nfive\nsix\nseven\neight")
        try await Task.sleep(for: .milliseconds(100)); panel.view.layoutIfNeeded()
        XCTAssertGreaterThan(panel.panelFrame.height, shortHeight)
        XCTAssertLessThan(panel.panelFrame.height, 200)
        editor.selectedRange = NSRange(location: 2, length: 3)
        for hasIssue in [false, true, false] {
            draft.issue = hasIssue ? "Synthetic delivery error" : nil
            try await Task.sleep(for: .milliseconds(80)); panel.view.layoutIfNeeded()
            let card = panel.panelFrame, close = panel.closeActionFrame, send = panel.deliveryActionFrame
            let text = editor.convert(editor.bounds, to: panel.view), grip = grabber.convert(grabber.bounds, to: panel.view)
            XCTAssertGreaterThanOrEqual(text.width, card.width - 68)
            XCTAssertFalse(text.intersects(panel.expansionActionFrame))
            XCTAssertTrue(card.contains(panel.expansionActionFrame))
            XCTAssertGreaterThanOrEqual(panel.expansionActionFrame.width, 44)
            XCTAssertEqual(close.midY, send.midY, accuracy: 1); XCTAssertEqual(grip.midY, send.midY, accuracy: 1)
            XCTAssertLessThan(close.minX, grip.minX); XCTAssertLessThan(grip.maxX, send.minX + 1)
            XCTAssertFalse(text.intersects(close)); XCTAssertFalse(text.intersects(send)); XCTAssertFalse(text.intersects(grip))
            XCTAssertFalse(close.intersects(grip)); XCTAssertFalse(grip.intersects(send))
            XCTAssertGreaterThanOrEqual(grip.height, 44); XCTAssertGreaterThanOrEqual(grip.width, 44)
            XCTAssertEqual(editor.selectedRange, NSRange(location: 2, length: 3))
            XCTAssertTrue(descendants(panel.view).contains { $0 === editor })
        }
    }

    func testSimulatedTabletKeyboardLayoutsRenderReadableEditorAndActions() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in })
        let panel = DirectTextComposerPanel(draft: draft)
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        let width = panel.view.widthAnchor.constraint(equalToConstant: 1024)
        let height = panel.view.heightAnchor.constraint(equalToConstant: 1280)
        NSLayoutConstraint.activate([width, height, panel.view.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor),
            panel.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor)])
        try await Task.sleep(for: .milliseconds(400)); panel.view.endEditing(true)
        func descendants(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        draft.edit("synthetic tablet draft"); try await Task.sleep(for: .milliseconds(100))
        editor.selectedRange = NSRange(location: 3, length: 4); let selection = editor.selectedRange
        for size in [CGSize(width: 1024, height: 1280), CGSize(width: 1366, height: 988)] {
            width.constant = size.width; height.constant = size.height; root.view.layoutIfNeeded()
            for keyboard in [CGRect(x: 0, y: size.height - 314, width: size.width, height: 314),
                             CGRect(x: size.width / 2 - 160, y: 60, width: 320, height: 260),
                             CGRect(x: 0, y: 60, width: size.width, height: 280),
                             CGRect(x: size.width / 2 - 160, y: 400, width: 320, height: 260)] {
                panel.simulatedKeyboardFrame = keyboard
                for action in 0..<4 {
                    if action == 1 || action == 3 { panel.toggleDock() }
                    if action == 2 { panel.toggleExpansion() }
                    try await Task.sleep(for: .milliseconds(300)); panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                    let card = panel.panelFrame, send = panel.deliveryActionFrame
                    XCTAssertFalse(card.intersects(keyboard), "Rendered native card must avoid the controlled keyboard viewport")
                    XCTAssertGreaterThan(editor.bounds.height, 35)
                    XCTAssertTrue(card.contains(send)); XCTAssertGreaterThan(send.width, 35)
                    XCTAssertTrue(panel.view.bounds.contains(card))
                    XCTAssertTrue(descendants(panel.view).contains(where: { $0 === editor }))
                    XCTAssertEqual(editor.selectedRange, selection); XCTAssertEqual(draft.text, "synthetic tablet draft")
                }
                draft.expanded = false
            }
        }
    }
    func testNativeGlassBubblePreservesReadableEditorAndActionsAcrossAppearance() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        root.view.backgroundColor = .systemOrange
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Appearance must not send") })
        let panel = DirectTextComposerPanel(draft: draft)
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.view.frame = root.view.bounds; panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !descendants(panel.view).contains(where: { ($0 as? UITextView)?.isFirstResponder == true }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        XCTAssertTrue(editor.isFirstResponder)
        draft.edit("synthetic glass draft"); try await Task.sleep(for: .milliseconds(80))
        editor.selectedRange = NSRange(location: 3, length: 4); let selection = editor.selectedRange
        let material = try XCTUnwrap(descendants(panel.view).first(where: { $0.accessibilityIdentifier == "compose-bubble" }) as? UIVisualEffectView)
        if #available(iOS 26.0, *) {
            let glass = try XCTUnwrap(material.effect as? UIGlassEffect)
            XCTAssertFalse(glass.isInteractive, "Typing must not energize a second interactive glass layer")
        } else { XCTAssertTrue(material.effect is UIBlurEffect) }
        for style in [UIUserInterfaceStyle.light, .dark] {
            panel.overrideUserInterfaceStyle = style
            for contrast in [UIAccessibilityContrast.normal, .high] {
                panel.traitOverrides.accessibilityContrast = contrast
                root.view.backgroundColor = contrast == .high ? .systemTeal : .systemOrange
                try await Task.sleep(for: .milliseconds(100)); panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                XCTAssertEqual(editor.traitCollection.userInterfaceStyle, style)
                XCTAssertTrue(descendants(panel.view).contains(where: { $0 === editor }))
                XCTAssertEqual(draft.text, "synthetic glass draft"); XCTAssertEqual(editor.selectedRange, selection)
                XCTAssertTrue(editor.isFirstResponder); XCTAssertGreaterThan(editor.bounds.height, 35)
                XCTAssertTrue(panel.panelFrame.contains(panel.closeActionFrame)); XCTAssertTrue(panel.panelFrame.contains(panel.deliveryActionFrame))
                XCTAssertGreaterThanOrEqual(panel.closeActionFrame.width, 44); XCTAssertGreaterThanOrEqual(panel.deliveryActionFrame.width, 44)
                XCTAssertFalse(panel.closeActionFrame.intersects(panel.deliveryActionFrame))
                let capture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) })
                capture.name = "synthetic-native-glass-" + (style == .dark ? "dark" : "light") + (contrast == .high ? "-high-contrast" : "")
                capture.lifetime = .keepAlways; add(capture)
            }
        }
    }
    func testTextBubbleKeepsCloseSendAndExpansionInsideSafeAccessibleBounds() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in XCTFail("Layout must not send") })
        let panel = DirectTextComposerPanel(draft: draft)
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        let width = panel.view.widthAnchor.constraint(equalToConstant: 390), height = panel.view.heightAnchor.constraint(equalToConstant: 800)
        NSLayoutConstraint.activate([width, height, panel.view.topAnchor.constraint(equalTo: root.view.topAnchor), panel.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor)])
        // The test supplies its own flat rectangles and keyboard frame.
        // A host scene's division need not match these synthetic sizes.
        panel.setDivisionForComposerTesting(NSValue(cgRect: .null))
        panel.simulatedKeyboardFrame = .zero
        func descendants(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(descendants) }
        try await waitForComposerUI("the compact editor") {
            descendants(panel.view).contains { $0 is UITextView && $0.isFirstResponder }
        }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        panel.view.endEditing(true)
        try await waitForComposerUI("the compact editor to resign focus") { !editor.isFirstResponder }
        draft.edit("synthetic bubble draft")
        try await waitForComposerUI("the short draft to reach the editor") { editor.text == draft.text }
        editor.selectedRange = NSRange(location: 2, length: 3); let selection = editor.selectedRange
        for large in [false, true] {
            panel.traitOverrides.preferredContentSizeCategory = large ? .accessibilityExtraExtraExtraLarge : .large
            for size in [CGSize(width: 390, height: 800), CGSize(width: 320, height: 180), CGSize(width: 844, height: 200)] {
                width.constant = size.width; height.constant = size.height; root.view.layoutIfNeeded()
                for issue in [false, true] {
                    draft.issue = issue ? "Synthetic delivery error" : nil
                    try await Task.sleep(for: .milliseconds(120)); panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
                    let card = panel.panelFrame, close = panel.closeActionFrame, send = panel.deliveryActionFrame
                    XCTAssertTrue(card.contains(close)); XCTAssertTrue(card.contains(send)); XCTAssertTrue(card.contains(panel.expansionActionFrame))
                    XCTAssertGreaterThanOrEqual(panel.expansionActionFrame.width, 44)
                    XCTAssertGreaterThanOrEqual(panel.expansionActionFrame.height, 44)
                    XCTAssertFalse(editor.convert(editor.bounds, to: panel.view).intersects(panel.expansionActionFrame))
                    XCTAssertGreaterThanOrEqual(close.width, 44); XCTAssertGreaterThanOrEqual(close.height, 44)
                    XCTAssertGreaterThanOrEqual(send.width, 44); XCTAssertGreaterThanOrEqual(send.height, 44)
                    XCTAssertFalse(close.intersects(send)); XCTAssertFalse(editor.convert(editor.bounds, to: panel.view).intersects(send))
                    XCTAssertGreaterThan(editor.bounds.width, 80); XCTAssertGreaterThan(editor.bounds.height, 35)
                    XCTAssertTrue(descendants(panel.view).contains(where: { $0 === editor })); XCTAssertEqual(editor.selectedRange, selection)
                    XCTAssertFalse(descendants(panel.view).contains { ["compose-dock", "compose-more", "compose-discard", "compose-destination"].contains($0.accessibilityIdentifier ?? "") })
                    if !large {
                        XCTAssertLessThanOrEqual(card.width, 284)
                        let measurementFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith: panel.traitCollection)
                        XCTAssertLessThanOrEqual(card.height, 156, "size=\(size), category=\(panel.traitCollection.preferredContentSizeCategory.rawValue), font=\(editor.font?.pointSize ?? 0), measurementFont=\(measurementFont.pointSize)/\(measurementFont.lineHeight), issue=\(issue)")
                    }
                }
            }
        }
    }
    func testUndockedGuideUsesReadableFreeAreasAndTracksAllKeyboardModes() {
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in })
        let panel = DirectTextComposerPanel(draft: draft); panel.loadViewIfNeeded()
        let guide = panel.view.keyboardLayoutGuide
        XCTAssertTrue(guide.followsUndockedKeyboard)
        let safe = CGRect(x: 0, y: 24, width: 1024, height: 1250)
        for keyboard in [CGRect(x: 0, y: 960, width: 1024, height: 314),
                         CGRect(x: 350, y: 60, width: 320, height: 260),
                         CGRect(x: 0, y: 100, width: 1024, height: 280),
                         CGRect(x: 350, y: 440, width: 320, height: 260)] {
            let area = DirectComposerPlacement.area(safe: safe, keyboard: keyboard)
            let card = DirectComposerPlacement.frame(area: area, size: CGSize(width: 420, height: 324), anchor: CGPoint(x: 0.5, y: 1))
            XCTAssertFalse(card.intersects(keyboard))
            XCTAssertGreaterThanOrEqual(card.height, 180)
            XCTAssertGreaterThanOrEqual(card.minY, safe.minY); XCTAssertLessThanOrEqual(card.maxY, safe.maxY)
            let docked = DirectComposerPlacement.frame(area: area, size: card.size, anchor: DirectComposerPlacement.dockedAnchor(area: area, keyboard: keyboard))
            XCTAssertFalse(docked.intersects(keyboard))
        }
    }
    func testNarrowCompactComposerKeepsInvalidAndErrorActionsInsideCard() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in })
        let panel = DirectTextComposerPanel(draft: draft)
        root.addChild(panel); root.view.addSubview(panel.view); panel.didMove(toParent: root)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([panel.view.widthAnchor.constraint(equalToConstant: 320),
            panel.view.heightAnchor.constraint(equalToConstant: 220),
            panel.view.topAnchor.constraint(equalTo: root.view.safeAreaLayoutGuide.topAnchor, constant: 8),
            panel.view.centerXAnchor.constraint(equalTo: root.view.centerXAnchor)])
        try await Task.sleep(for: .milliseconds(400))
        for invalid in [true, false] {
            draft.edit(invalid ? String(repeating: "x", count: 4097) : "synthetic draft")
            if !invalid { draft.issue = "Synthetic delivery failure" }
            try await Task.sleep(for: .milliseconds(200)); panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
            XCTAssertTrue(draft.compactLayout)
            let bounds = panel.panelFrame, send = panel.deliveryActionFrame
            XCTAssertGreaterThan(send.width, 35)
            XCTAssertGreaterThanOrEqual(send.minX, bounds.minX)
            XCTAssertLessThanOrEqual(send.maxX, bounds.maxX, "Send must remain in the actual narrow card, including invalid/error states")
            XCTAssertLessThanOrEqual(send.maxY, bounds.maxY)
        }
    }
    func testFloatingPlacementSnapsAndReclampsForKeyboardAndTablet() {
        let phone = DirectComposerPlacement.area(safe: CGRect(x: 0, y: 59, width: 440, height: 860), keyboardTop: 600)
        let size = CGSize(width: 350, height: 324)
        let anchor = DirectComposerPlacement.anchor(origin: CGPoint(x: -50, y: 400), area: phone, size: size, snap: true)
        XCTAssertEqual(anchor, CGPoint(x: 0, y: 1))
        let frame = DirectComposerPlacement.frame(area: phone, size: size, anchor: anchor)
        XCTAssertEqual(frame.minX, phone.minX); XCTAssertEqual(frame.maxY, 592)
        let near = DirectComposerPlacement.anchor(origin: CGPoint(x: phone.minX + 15, y: phone.minY + 19), area: phone, size: size, snap: true)
        XCTAssertEqual(near, .zero)
        let interior = DirectComposerPlacement.anchor(origin: CGPoint(x: phone.minX + 34, y: phone.minY + 40), area: phone, size: size, snap: true)
        XCTAssertGreaterThan(interior.x, 0); XCTAssertLessThan(interior.x, 1)
        let tight = DirectComposerPlacement.anchor(origin: CGPoint(x: phone.midX - 390 / 2, y: phone.minY + 40), area: phone, size: CGSize(width: 390, height: 324), snap: true)
        XCTAssertEqual(tight.x, 0.5, accuracy: 0.01, "Vertical dragging must not force a horizontal edge snap in narrow layouts")
        for safe in [CGRect(x: 59, y: 0, width: 780, height: 400), CGRect(x: 0, y: 24, width: 1024, height: 1300)] {
            let area = DirectComposerPlacement.area(safe: safe, keyboardTop: safe.height * 0.6)
            let resized = DirectComposerPlacement.frame(area: area, size: size, anchor: anchor)
            XCTAssertGreaterThanOrEqual(resized.minX, area.minX); XCTAssertLessThanOrEqual(resized.maxX, area.maxX)
            XCTAssertGreaterThanOrEqual(resized.minY, area.minY); XCTAssertEqual(resized.maxY, area.maxY)
        }
    }
    func testDockAndFloatRetainSelectionAndKeyboardWithCanceledDrag() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .terminal)
        draft.configure(available: { true }, send: { _, _ in })
        let panel = DirectTextComposerPanel(draft: draft); panel.modalPresentationStyle = .overFullScreen
        root.present(panel, animated: false); try await Task.sleep(for: .milliseconds(600))
        func descendants(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first); editor.becomeFirstResponder()
        draft.edit("synthetic selection"); try await Task.sleep(for: .milliseconds(200)); editor.selectedRange = NSRange(location: 3, length: 4)
        let selected = editor.selectedRange
        let anchor = CGPoint(x: 0, y: 0); draft.floatingAnchor = anchor
        panel.toggleDock(); try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(draft.docked); XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, selected)
        panel.toggleExpansion(); try await Task.sleep(for: .milliseconds(300))
        panel.toggleDock(); try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(draft.docked); XCTAssertFalse(draft.expanded); XCTAssertEqual(draft.floatingAnchor, anchor)
        XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, selected); XCTAssertEqual(draft.text, "synthetic selection")
        let pan = ComposerPanProbe(); pan.simulatedState = .began; panel.perform(NSSelectorFromString("resize:"), with: pan)
        pan.setTranslation(CGPoint(x: 100, y: 50), in: panel.view); pan.simulatedState = .changed
        panel.perform(NSSelectorFromString("resize:"), with: pan)
        pan.simulatedState = .cancelled; panel.perform(NSSelectorFromString("resize:"), with: pan)
        XCTAssertEqual(draft.floatingAnchor, anchor); XCTAssertEqual(draft.text, "synthetic selection")
        draft.requestSend(); XCTAssertTrue(draft.sending)
        panel.toggleDock(); panel.toggleExpansion()
        XCTAssertFalse(draft.docked); XCTAssertFalse(draft.expanded)
    }
    func testRetiredFloatingGestureCannotRestorePlacement() {
        let draft = DirectTextComposerDraft(macName: "Synthetic", mode: .desktop)
        draft.configure(available: { true }, send: { _, _ in })
        let panel = DirectTextComposerPanel(draft: draft); panel.loadViewIfNeeded()
        draft.floatingAnchor = .zero
        let pan = ComposerPanProbe(); pan.simulatedState = .began; panel.perform(NSSelectorFromString("resize:"), with: pan)
        draft.invalidate(); draft.configure(available: { true }, send: { _, _ in }); pan.simulatedState = .cancelled; panel.perform(NSSelectorFromString("resize:"), with: pan)
        XCTAssertEqual(draft.floatingAnchor, CGPoint(x: 0.5, y: 1)); XCTAssertFalse(draft.docked); XCTAssertTrue(draft.active)
        panel.toggleDock(); panel.toggleExpansion(); XCTAssertFalse(draft.docked); XCTAssertFalse(draft.expanded)
    }
    private func installSharedControlDefaults(_ viewer: CompanionVNCViewer) {
        var data: Data?
        let host = RemoteMacControls(viewer: viewer, store: .init(read: { data }, write: { data = $0 },
            legacyIDs: { [] }, legacyActions: { [] }, family: .remoteMac))
        viewer.setValue(host, forKey: "remoteControls"); viewer.refreshControlsMenu()
    }
    func testTrackpadNativeControlsExposeComposeBeforeAndAfterModeChanges() throws {
        let viewer = CompanionVNCViewer(); viewer.loadViewIfNeeded()
        let controls = try XCTUnwrap(viewer.value(forKey: "controls") as? CompanionVNCControls)
        installSharedControlDefaults(viewer)
        let owner = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        // An established input-only owner admits video only for bounded geometry.
        // Seed a normal desktop so each requested transition can actually occur.
        owner.setValue(800, forKey: "framebufferWidth"); owner.setValue(600, forKey: "framebufferHeight")
        XCTAssertTrue(owner.desktopFramebufferAvailable)
        XCTAssertNil(viewer.quickActionsProvider, "Exercise standalone native defaults without a SwiftUI profile provider")
        defer { owner.setValue(false, forKey: "running") }
        for ready in [false, true] { for onlyInput in [false, true, false, true] {
            controls.close(); viewer.inputOnly = onlyInput
            XCTAssertEqual(viewer.inputOnly, onlyInput, "Assert that the requested mode was admitted before checking its controls")
            if ready { XCTAssertEqual(owner.inputOnly, onlyInput) }
            for key in ["running", "inputReady", "established", "baselinePresented"] { owner.setValue(ready, forKey: key) }
            owner.setValue(false, forKey: "awaitingResumeFrame") // Simulate completion of the mode's fresh baseline.
            XCTAssertEqual(owner.composedTextReady, ready)
            controls.perform(NSSelectorFromString("open"))
            let choices = try XCTUnwrap(controls.value(forKey: "choices") as? [UIButton])
            let compose = try XCTUnwrap(choices.first { $0.configuration?.title == "Compose Text" })
            XCTAssertEqual(compose.isEnabled, ready, "Keep Compose discoverable while disabled until the session is ready")
            let expected = (onlyInput ? DirectControlMode.trackpad : .desktop).defaults.map(\.title)
            XCTAssertEqual(controls.quickActions.compactMap { $0["title"] as? String }, expected)
            XCTAssertEqual(choices.prefix(expected.count).compactMap { $0.configuration?.title }, expected)
            XCTAssertEqual(expected.contains("Copy Text"), !onlyInput)
        } }
        controls.close()
    }
    func testTrackpadComposerQuickActionPresentsWithoutDesktopPixelsAndSendsOnlyOnRequest() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        let viewer = CompanionVNCViewer(); viewer.inputOnly = true; viewer.macName = "Synthetic Mac"
        window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
        let owner = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        owner.inputOnly = true
        for key in ["running", "inputReady", "established"] { owner.setValue(true, forKey: key) }
        defer {
            (viewer.value(forKey: "textComposer") as? DirectTextComposer)?.invalidate()
            owner.setValue(false, forKey: "running")
            window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible()
        }
        XCTAssertNil(viewer.value(forKey: "lastFramebuffer")); XCTAssertTrue(owner.composedTextReady)
        installSharedControlDefaults(viewer)
        let controls = try XCTUnwrap(viewer.value(forKey: "controls") as? CompanionVNCControls)
        controls.perform(NSSelectorFromString("open"))
        let choices = try XCTUnwrap(controls.value(forKey: "choices") as? [UIButton])
        let compose = try XCTUnwrap(choices.first { $0.configuration?.title == "Compose Text" })
        compose.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(350))
        let composer = try XCTUnwrap(viewer.value(forKey: "textComposer") as? DirectTextComposer)
        XCTAssertTrue(composer.draft.active); XCTAssertEqual(composer.draft.mode, .trackpad)
        XCTAssertNotNil(viewer.presentedViewController)
        XCTAssertEqual((owner.value(forKey: "events") as? [NSDictionary])?.count, 0)
        composer.draft.edit("a"); composer.draft.requestSend()
        let queued = try XCTUnwrap(owner.value(forKey: "events") as? [[String: Any]])
        let keys = queued.filter { $0["composedTextID"] != nil }
        XCTAssertEqual(keys.compactMap { $0["key"] as? UInt32 }, [0x61, 0x61])
        XCTAssertEqual(keys.compactMap { $0["down"] as? Bool }, [true, false])
    }
    func testCustomizedTrackpadProfileCanAddFreeComposeWithoutReplacingOtherChoices() throws {
        let right = VNCQuickAction(title: "My Right Click", kind: .rightClick)
        var profile = [right]
        XCTAssertEqual(DirectControlMode.trackpad.upgradingUntouchedDefaults(profile), [right])
        let compose = try XCTUnwrap(DirectQuickActionEditing.standards(.trackpad).first { $0.kind == .composeText })
        XCTAssertNotNil(DirectQuickActionEditing.add(compose, to: &profile, mode: .trackpad))
        XCTAssertEqual(profile.first, right); XCTAssertEqual(profile.last?.kind, .composeText)
        XCTAssertTrue(DirectQuickActionEditing.canSave(profile, mode: .trackpad, hasPro: false))
    }
    func testComposeQuickActionUpgradesOnlyUntouchedDefaultsInEveryIOSMode() {
        for mode in DirectControlMode.allCases {
            XCTAssertEqual(mode.defaults.first?.kind, .composeText)
            XCTAssertEqual(mode.defaults.first?.native["kind"] as? String, "composeText")
            XCTAssertEqual(mode.defaults.first?.isCustom, false)
            XCTAssertTrue(mode.defaults.allSatisfy { $0.compatible(with: mode) })
            let old = mode.legacyDefaults
            let upgraded = mode.upgradingUntouchedDefaults(old)
            XCTAssertEqual(upgraded.first?.kind, .composeText)
            let retained = mode == .desktop ? old.filter { [.copyText, .rightClick].contains($0.kind) } : old
            XCTAssertEqual(Array(upgraded.dropFirst()), retained, "Retained actions preserve their IDs and payloads")
            var customized = old; customized[0].enabled = false
            XCTAssertEqual(mode.upgradingUntouchedDefaults(customized), customized)
            customized = old; customized[0].title = "My Action"
            XCTAssertEqual(mode.upgradingUntouchedDefaults(customized), customized)
            XCTAssertEqual(mode.upgradingUntouchedDefaults([]), [])
            XCTAssertEqual(mode.upgradingUntouchedDefaults(Array(old.reversed())), Array(old.reversed()))
        }
    }
    func testCompactComposerUsesActualKeyboardGuideAndLeavesDesktopVisible() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        root.view.backgroundColor = .systemBlue; window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let composer = DirectTextComposer(macName: "Synthetic Mac", mode: "desktop")
        composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Presentation must never send text") })
        let panel = try await presentedPanel(for: composer, from: root)
        func descendants(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        XCTAssertTrue(editor.becomeFirstResponder())
        for _ in 0..<100 {
            if panel.view.keyboardLayoutGuide.layoutFrame.height > 150 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        panel.view.layoutIfNeeded()
        XCTAssertGreaterThan(panel.view.keyboardLayoutGuide.layoutFrame.height, 150, "Coverage requires the actual software keyboard")
        let content = try XCTUnwrap(descendants(panel.view).first { $0.accessibilityIdentifier == "compose-panel" })
        let contentRect = content.convert(content.bounds, to: panel.view)
        XCTAssertGreaterThanOrEqual(content.convert(content.bounds, to: window).minY, window.safeAreaInsets.top + 40, "Compact panel leaves remote desktop visible")
        XCTAssertLessThanOrEqual(contentRect.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY)
        let sendRect = panel.deliveryActionFrame
        XCTAssertGreaterThan(sendRect.width, 20); XCTAssertGreaterThan(sendRect.height, 20)
        XCTAssertGreaterThanOrEqual(sendRect.minY, contentRect.minY)
        XCTAssertLessThanOrEqual(sendRect.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY)
        let editorRect = editor.convert(editor.bounds, to: panel.view)
        XCTAssertGreaterThan(editorRect.height, 35)
        XCTAssertLessThanOrEqual(editorRect.maxY, sendRect.minY, "The inline footer reserves Send below editable text")
        editor.insertText("synthetic draft")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(composer.draft.text, "synthetic draft")
        editor.selectedRange = NSRange(location: 3, length: 0)
        let selection = editor.selectedRange
        panel.toggleExpansion(); try await Task.sleep(for: .milliseconds(450)); panel.view.layoutIfNeeded()
        XCTAssertTrue(editor.isFirstResponder); XCTAssertEqual(editor.selectedRange, selection)
        XCTAssertGreaterThanOrEqual(content.bounds.height, contentRect.height)
        XCTAssertEqual(composer.draft.text, "synthetic draft")
        panel.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let largeRect = panel.deliveryActionFrame
        XCTAssertGreaterThan(largeRect.width, 20)
        XCTAssertLessThanOrEqual(largeRect.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY)
        XCTAssertLessThanOrEqual(largeRect.maxX, panel.view.bounds.maxX)
        composer.draft.expanded = true
        let latePan = ComposerPanProbe(); latePan.simulatedState = .began
        panel.perform(NSSelectorFromString("resize:"), with: latePan)
        try await withSyntheticApplicationBackground {
            latePan.simulatedState = .cancelled
            panel.perform(NSSelectorFromString("resize:"), with: latePan)
            XCTAssertFalse(composer.draft.expanded, "Late canceled drag cannot restore retired presentation state")
            XCTAssertFalse(composer.draft.active); XCTAssertEqual(composer.draft.text, "")
            try await waitForComposerUI("compact composer dismissal") { root.presentedViewController == nil }
        }
    }
    func testLandscapeComposerKeepsActualSendAndEditorAboveKeyboard() async throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad,
            "Windowed iPad physical rotation and near-limit layout are covered by ComposerSheetUITests/testFloatingRotationKeepsEditorCloseAndSendAboveKeyboard.")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        root.view.backgroundColor = .systemBlue; window.rootViewController = root; window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil
            previous?.makeKeyAndVisible(); if !scene.interfaceOrientation.isPortrait { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        for _ in 0..<200 {
            if scene.interfaceOrientation.isLandscape && window.bounds.width > window.bounds.height { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(scene.interfaceOrientation.isLandscape, "Coverage requires actual landscape geometry")
        let composer = DirectTextComposer(macName: "Synthetic Mac", mode: "desktop")
        composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Layout must not send") })
        let panel = try await presentedPanel(for: composer, from: root)
        func descendants(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(descendants) }
        let editor = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? UITextView }.first)
        XCTAssertTrue(editor.becomeFirstResponder())
        for _ in 0..<100 {
            if panel.view.keyboardLayoutGuide.layoutFrame.height > 120 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        panel.view.layoutIfNeeded()
        let content = try XCTUnwrap(descendants(panel.view).first { $0.accessibilityIdentifier == "compose-panel" })
        let contentRect = content.convert(content.bounds, to: panel.view)
        let editorRect = editor.convert(editor.bounds, to: panel.view)
        XCTAssertGreaterThanOrEqual(content.convert(content.bounds, to: window).minY, window.safeAreaInsets.top + 8)
        XCTAssertGreaterThan(panel.view.keyboardLayoutGuide.layoutFrame.height, 120)
        XCTAssertGreaterThan(panel.deliveryActionFrame.height, 20)
        XCTAssertGreaterThanOrEqual(panel.deliveryActionFrame.minY, contentRect.minY)
        XCTAssertLessThanOrEqual(panel.deliveryActionFrame.maxY, contentRect.maxY)
        XCTAssertLessThanOrEqual(panel.deliveryActionFrame.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY)
        XCTAssertGreaterThan(editorRect.height, 35)
        XCTAssertGreaterThanOrEqual(editorRect.minY, contentRect.minY)
        XCTAssertLessThanOrEqual(editorRect.maxY, panel.deliveryActionFrame.minY, "The inline footer reserves Send below the editor")
        editor.insertText(String(repeating: "x", count: 4097))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(composer.draft.canSend, "Invalid input keeps Send disabled in compact layout")
        panel.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        panel.view.setNeedsLayout(); panel.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertGreaterThan(panel.deliveryActionFrame.height, 40)
        XCTAssertLessThanOrEqual(panel.deliveryActionFrame.maxY, panel.view.keyboardLayoutGuide.layoutFrame.minY)
        let capture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) })
        capture.name = "compose-landscape-accessibility"; capture.lifetime = .keepAlways; add(capture)
        try await withSyntheticApplicationBackground {
            try await waitForComposerUI("landscape composer dismissal") { root.presentedViewController == nil }
            XCTAssertNil(root.presentedViewController)
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        for _ in 0..<200 {
            if scene.interfaceOrientation.isPortrait && window.bounds.height > window.bounds.width { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(scene.interfaceOrientation.isPortrait)
        // Keep the owned window alive until its actual rotation transition settles.
        try await waitForComposerUI("portrait rotation completion") {
            root.transitionCoordinator == nil && root.view.window === window
        }
    }
    func testBackgroundDuringPresentationRetiresPopupAndAllowsNextComposer() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let first = DirectTextComposer(macName: "Synthetic Mac", mode: "desktop")
        first.present(from: root, available: { true }, send: { _, _ in XCTFail("Retired draft cannot send") })
        try await withSyntheticApplicationBackground {
            try await waitForComposerUI("interrupted composer dismissal") { root.presentedViewController == nil }
            XCTAssertNil(root.presentedViewController); XCTAssertFalse(first.draft.active)
        }
        let next = DirectTextComposer(macName: "Synthetic Mac", mode: "terminal")
        next.present(from: root, available: { true }, send: { _, _ in XCTFail("Reopening must not send") })
        let panel = try await presentedPanel(for: next, from: root)
        XCTAssertNotNil(root.presentedViewController); XCTAssertTrue(next.draft.active)
        XCTAssertTrue(panel.draft === next.draft)
        next.invalidate()
        try await waitForComposerUI("replacement composer dismissal") { root.presentedViewController == nil }
    }
    func testCapturedComposerAvailabilityAndFinalDeliveryRejectLaterRestoration() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "direct-screen-sharing-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let vectors = try XCTUnwrap(fixture["interruptionCases"] as? [[String: Any]])
        XCTAssertNotNil(vectors.first { $0["name"] as? String == "replacement-composer-delivery-before-layout" })
        let viewer = CompanionVNCViewer(); viewer.loadViewIfNeeded()
        let owner = try XCTUnwrap(viewer.session as? CompanionVNCSession)
        for key in ["running", "inputReady", "established", "baselinePresented"] { owner.setValue(true, forKey: key) }
        let probe = ComposerAdmissionProbe(); viewer.setValue(probe, forKey: "textComposer")
        defer { viewer.perform(NSSelectorFromString("stopViewer")); owner.setValue(false, forKey: "running") }
        viewer.perform(NSSelectorFromString("showTextComposer"))
        XCTAssertTrue(probe.shortcutBar === viewer.value(forKey: "toolbar") as? UIView)
        let availability = try XCTUnwrap(probe.available), delivery = try XCTUnwrap(probe.send)
        XCTAssertTrue(availability())
        viewer.setValue(true, forKey: "restoreViewportPending")
        XCTAssertFalse(availability(), "A captured availability callback must observe later restoration")
        var rejected: String?
        // Exercise the production final-send closure independently of the draft's
        // earlier availability check, as a late delivery callback can do.
        delivery("synthetic-only") { status, message in
            XCTAssertEqual(status, .rejected)
            rejected = message
        }
        XCTAssertNotNil(rejected)
        XCTAssertEqual((owner.value(forKey: "events") as? [NSDictionary])?.count, 0)
        viewer.setValue(false, forKey: "restoreViewportPending")
        XCTAssertTrue(availability())
        delivery("a") { _, _ in }
        let queued = try XCTUnwrap(owner.value(forKey: "events") as? [[String: Any]])
        let keys = queued.filter { $0["composedTextID"] != nil }
        XCTAssertEqual(keys.compactMap { $0["key"] as? UInt32 }, [0x61, 0x61])
        XCTAssertEqual(keys.compactMap { $0["down"] as? Bool }, [true, false])
    }
    func testInterruptedSendWarningSurvivesAutomaticReplacementUntilAcknowledged() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-text-composer-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lifecycle = try XCTUnwrap(fixture["lifecycle"] as? [String: Any])
        let policy = try XCTUnwrap(lifecycle["automaticReplacement"] as? [String: Any])
        let modes = try XCTUnwrap(policy["modes"] as? [String])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for mode in modes {
            let viewer = CompanionVNCViewer()
            viewer.inputOnly = mode == "trackpad"; viewer.macName = "Synthetic Mac"
            window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
            viewer.reloadAccessUsername("synthetic", password: "synthetic-only")
            viewer.perform(NSSelectorFromString("start"))
            (viewer.value(forKey: "credentialState") as? DirectDesktopLoginState)?.authenticated()
            viewer.session.inputOnly = mode == "trackpad"
            let standard = try XCTUnwrap(viewer.session as? CompanionVNCSession)
            standard.setValue(true, forKey: "running"); standard.setValue(true, forKey: "inputReady")
            standard.setValue(true, forKey: "established"); standard.setValue(true, forKey: "baselinePresented")
            viewer.perform(NSSelectorFromString("showTextComposer"))
            try await Task.sleep(for: .milliseconds(350))
            let composer = try XCTUnwrap(viewer.value(forKey: "textComposer") as? DirectTextComposer)
            var completion: DirectTextDeliveryCompletion?
            composer.draft.configure(available: { true }, send: { _, done in completion = done })
            composer.draft.edit("hello"); composer.draft.requestSend()
            XCTAssertTrue(composer.sending)
            viewer.perform(NSSelectorFromString("background"))
            XCTAssertEqual(viewer.value(forKey: "textSendInterrupted") as? Bool, true)
            XCTAssertFalse(composer.draft.active); XCTAssertEqual(composer.draft.text, "")
            standard.setValue(false, forKey: "running")
            var replacements = 0
            viewer.connectHandler = { _, _, _ in replacements += 1 }
            viewer.foregrounded()
            XCTAssertEqual(replacements, 1)
            XCTAssertEqual(viewer.value(forKey: "textSendInterrupted") as? Bool, policy["warningBeforeAcknowledge"] as? Bool)
            // Establish the replacement's real viewer callbacks and report a
            // synthetic connected framebuffer, without opening a network socket.
            viewer.prepareConnection()
            let owner = try XCTUnwrap(viewer.session as? CompanionVNCSession)
            // Mirror verification, like normal recovery, requires the replacement's
            // complete baseline rather than a synthetic Connected label alone.
            for key in ["running", "established", "inputReady", "baselinePresented"] { owner.setValue(true, forKey: key) }
            let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
                UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
            owner.frameHandler?(image); owner.stateHandler?("Connected", [:])
            XCTAssertEqual(viewer.value(forKey: "textSendInterrupted") as? Bool, policy["warningBeforeAcknowledge"] as? Bool)
            XCTAssertNotNil(viewer.value(forKey: "recoveryController"))
            completion?(.written, nil) // A retired callback must not acknowledge the warning.
            XCTAssertEqual(viewer.value(forKey: "textSendInterrupted") as? Bool, true)
            let acknowledge = NSSelectorFromString("acknowledgeTextSendWarning")
            XCTAssertTrue(viewer.responds(to: acknowledge))
            if viewer.responds(to: acknowledge) { viewer.perform(acknowledge) }
            XCTAssertEqual(viewer.value(forKey: "textSendInterrupted") as? Bool, policy["warningAfterAcknowledge"] as? Bool)
            XCTAssertNil(viewer.value(forKey: "recoveryController"))
            viewer.perform(NSSelectorFromString("stopViewer")); try await Task.sleep(for: .milliseconds(350))
        }
    }
    func testAuthoritativeTextVectorsPreserveUnicodeWhitespaceAndFrameOnlyTerminalPaste() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ios-text-composer-v1", withExtension: "json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        for item in cases {
            let input = try XCTUnwrap(item["text"] as? String)
            for mode in DirectControlMode.allCases {
                if item["invalid"] as? Bool == true { XCTAssertThrowsError(try DirectComposedText(input, mode: mode)); continue }
                let prepared = try DirectComposedText(input, mode: mode)
                XCTAssertEqual(prepared.text, item["normalized"] as? String)
                XCTAssertEqual(prepared.needsConfirmation, item["confirmation"] as? Bool)
                let keys = prepared.desktopEvents.compactMap { $0["down"] as? Bool == true ? $0["key"] as? UInt32 : nil }
                XCTAssertEqual(keys.map(Int.init), item["desktopKeys"] as? [Int])
                XCTAssertEqual(prepared.desktopEvents.count, keys.count * 2)
                XCTAssertEqual(hex(prepared.terminalBytes(bracketedPaste: false)), item["terminalHex"] as? String)
                XCTAssertEqual(hex(prepared.terminalBytes(bracketedPaste: true)), item["bracketedHex"] as? String)
            }
        }
        XCTAssertEqual(fixture["desktopMaximumScalars"] as? Int, DirectComposedText.desktopMaximumScalars)
        XCTAssertEqual(fixture["desktopBatchMaximumScalars"] as? Int, DirectComposedText.desktopBatchMaximumScalars)
        XCTAssertEqual(fixture["desktopCharacterDelayMilliseconds"] as? Int, DirectComposedText.desktopCharacterDelayMilliseconds)
        XCTAssertEqual(fixture["desktopPacedMinimumScalars"] as? Int, 1)
        XCTAssertEqual(fixture["terminalMaximumBytes"] as? Int, DirectComposedText.terminalMaximumBytes)
        XCTAssertEqual(fixture["draftMaximumBytes"] as? Int, DirectComposedText.draftMaximumBytes)
        XCTAssertNoThrow(try DirectComposedText(String(repeating: "😀", count: 4096), mode: .desktop))
        XCTAssertThrowsError(try DirectComposedText(String(repeating: "😀", count: 4097), mode: .trackpad))
        XCTAssertNoThrow(try DirectComposedText(String(repeating: "😀", count: 4096), mode: .terminal))
        XCTAssertThrowsError(try DirectComposedText(String(repeating: "😀", count: 4097), mode: .terminal))
    }
    func testEditingAndCancelledConfirmationSendNothingAndBusyAdmissionRetainsDraft() {
        for mode in DirectControlMode.allCases {
            let draft = DirectTextComposerDraft(macName: "Synthetic Mac", mode: mode)
            var sent: [String] = []
            var completion: DirectTextDeliveryCompletion?
            draft.configure(available: { true }, send: { sent.append($0); completion = $1 })
            draft.edit("one\n  two\n")
            XCTAssertTrue(sent.isEmpty)
            draft.requestSend(); XCTAssertTrue(sent.isEmpty); XCTAssertNotNil(draft.review)
            draft.cancelReview(); XCTAssertTrue(sent.isEmpty)
            draft.requestSend(); draft.confirmSend()
            XCTAssertEqual(sent, ["one\n  two\n"]); XCTAssertTrue(draft.sending)
            draft.requestSend(); draft.confirmSend(); draft.edit("replacement")
            XCTAssertEqual(sent.count, 1); XCTAssertEqual(draft.text, "one\n  two\n")
            completion?(.rejected, "Input is busy. Nothing was queued.")
            XCTAssertEqual(draft.deliveryFailure?.status, .rejected)
            XCTAssertFalse(draft.sending); XCTAssertEqual(draft.text, "one\n  two\n")
            draft.requestSend(); draft.confirmSend(); completion?(.written, nil)
            XCTAssertEqual(sent.count, 2); XCTAssertEqual(draft.text, "")
        }
    }
    func testStaleOwnerAndLateCompletionCannotSendOrEraseAnotherDraft() {
        let draft = DirectTextComposerDraft(macName: "Synthetic Mac", mode: .terminal)
        var admitted = true, sent: [String] = [], completion: DirectTextDeliveryCompletion?
        var interruptions = 0
        draft.interrupted = { interruptions += 1 }
        draft.configure(available: { admitted }, send: { sent.append($0); completion = $1 })
        draft.edit("hello"); draft.requestSend()
        let oldCompletion = completion
        draft.invalidate(); XCTAssertEqual(draft.text, ""); XCTAssertFalse(draft.active)
        XCTAssertEqual(interruptions, 1)
        draft.configure(available: { admitted }, send: { sent.append($0); completion = $1 })
        draft.edit("new draft"); oldCompletion?(.written, nil)
        XCTAssertEqual(draft.text, "new draft"); XCTAssertEqual(sent.count, 1)
        admitted = false; draft.requestSend()
        XCTAssertEqual(sent.count, 1); XCTAssertEqual(draft.text, ""); XCTAssertFalse(draft.active)
    }
    func testExactConfirmationAndOversizePasteDoNotSilentlyChangeText() {
        let draft = DirectTextComposerDraft(macName: "Synthetic Mac", mode: .desktop)
        var sent: [String] = []
        draft.configure(available: { true }, send: { text, complete in sent.append(text); complete(.written, nil) })
        draft.edit("reviewed\n"); draft.requestSend()
        let confirmation = draft.review
        draft.edit("changed\n"); draft.confirmSend(confirmation)
        XCTAssertTrue(sent.isEmpty); XCTAssertNotNil(draft.issue)
        draft.edit(String(repeating: "x", count: 16385))
        XCTAssertEqual(draft.text, "changed\n"); XCTAssertNotNil(draft.issue)
    }
    func testDesktopQueueRejectsWholeGroupAndCancelsOnePendingWriteWithoutReplay() async throws {
        let owner = CompanionVNCSession()
        owner.setValue(true, forKey: "running"); owner.setValue(true, forKey: "inputReady")
        owner.setValue(true, forKey: "established"); owner.setValue(true, forKey: "baselinePresented")
        let events = try DirectComposedText(String(repeating: "x", count: 256), mode: .desktop).desktopEvents
        var replies: [Bool] = []
        XCTAssertTrue(owner.tryComposedTextEvents(events) { replies.append($0) })
        let queued = try XCTUnwrap(owner.value(forKey: "events") as? [NSDictionary])
        XCTAssertEqual(queued.count, 512)
        XCTAssertFalse(owner.tryComposedTextEvents(events) { replies.append($0) })
        XCTAssertEqual((owner.value(forKey: "events") as? [NSDictionary])?.count, 512)
        XCTAssertTrue(replies.isEmpty)
        owner.stop()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(replies, [false]); XCTAssertTrue((owner.value(forKey: "events") as? [NSDictionary])?.isEmpty == true)
        XCTAssertFalse(owner.tryComposedTextEvents(events) { replies.append($0) })
        owner.stop(); try await Task.sleep(for: .milliseconds(30)); XCTAssertEqual(replies, [false])
    }
    func testAppLockRetiresAHiddenDraftWithoutWaitingForItToReopen() async throws {
        let defaults = UserDefaults.standard, key = DirectAppLockV1.preferenceKey
        let original = defaults.object(forKey: key)
        guard !defaults.bool(forKey: key) else { throw XCTSkip("Leave an already enabled QA app lock unchanged") }
        defer {
            DirectAppLockV1.shared.setEnabled(false)
            if let original { defaults.set(original, forKey: key) } else { defaults.removeObject(forKey: key) }
            XCTAssertEqual(DirectAppLockV1.shared.foregroundActive, UIApplication.shared.applicationState == .active)
            XCTAssertTrue(DirectAppLockV1.shared.canAccess)
        }
        let composer = DirectTextComposer(macName: "Synthetic Mac", mode: "desktop")
        defaults.set(true, forKey: key)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(DirectAppLockV1.shared.canAccess)
        composer.draft.configure(available: { true }, send: { _, _ in XCTFail("Lock must not send input") })
        composer.draft.edit("hidden unsent draft")
        DirectAppLockV1.shared.background()
        try await waitForComposerUI("app-lock draft retirement") { !composer.draft.active && composer.draft.text.isEmpty }
        XCTAssertEqual(composer.draft.text, ""); XCTAssertFalse(composer.draft.active)
    }
    func testNativeEditorAndBackgroundPrivacyWithSyntheticCaptures() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene), root = UIViewController()
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { root.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for mode in DirectControlMode.allCases {
            try await waitForComposerUI("an available composer owner") { root.presentedViewController == nil && root.view.window === window }
            XCTAssertTrue(DirectAppLockV1.shared.canAccess)
            let composer = DirectTextComposer(macName: "Synthetic Mac", mode: mode.rawValue)
            composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Editing must not send input") })
            let host = try await presentedPanel(for: composer, from: root)
            func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
            let editor = try XCTUnwrap(descendants(host.view).compactMap { $0 as? UITextView }.first)
            XCTAssertTrue(editor.becomeFirstResponder())
            editor.insertText("中文😀\n  second line\n")
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(composer.draft.text, "中文😀\n  second line\n")
            let capture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) })
            capture.name = "compose-" + mode.rawValue; capture.lifetime = .keepAlways; add(capture)
            editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0))
            editor.unmarkText()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(composer.draft.text.contains("拼音"))
            let retained = composer.draft.text
            editor.insertText(String(repeating: "x", count: 16385))
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(composer.draft.text, retained)
            XCTAssertEqual(editor.text, retained, "The editor must not display a rejected paste as though it can be sent")
            await withCheckedContinuation { continuation in root.dismiss(animated: false) { continuation.resume() } }
            try await waitForComposerUI("composer dismissal before reopening") { root.presentedViewController == nil }
            composer.present(from: root, available: { true }, send: { _, _ in XCTFail("Returning to session must not send input") })
            XCTAssertEqual(composer.draft.text, retained)
            _ = try await presentedPanel(for: composer, from: root)
            try await withSyntheticApplicationBackground {
                XCTAssertEqual(composer.draft.text, ""); XCTAssertFalse(composer.draft.active)
                try await waitForComposerUI("privacy composer dismissal") { root.presentedViewController == nil }
            }
        }
    }
    func testDesktopAndTrackpadEntryUseOnlyTheirCurrentViewerAndClearAtEnd() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for inputOnly in [false, true] {
            let viewer = CompanionVNCViewer()
            viewer.macName = "Synthetic Mac"; viewer.inputOnly = inputOnly
            window.rootViewController = viewer; window.makeKeyAndVisible(); viewer.loadViewIfNeeded()
            let owner = ComposerBatchSession()
            viewer.session = owner
            viewer.perform(NSSelectorFromString("showTextComposer"))
            try await Task.sleep(for: .milliseconds(400))
            let composer = try XCTUnwrap(viewer.value(forKey: "textComposer") as? DirectTextComposer)
            XCTAssertEqual(composer.draft.mode, inputOnly ? .trackpad : .desktop)
            composer.draft.edit("中文😀\n")
            XCTAssertTrue(owner.groups.isEmpty)
            composer.draft.close?()
            try await Task.sleep(for: .milliseconds(350))
            viewer.perform(NSSelectorFromString("showTextComposer"))
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertEqual(composer.draft.text, "中文😀\n")
            composer.draft.requestSend(); composer.draft.confirmSend()
            for count in 1...4 {
                try await waitForComposerUI("character batch \(count)") { owner.groups.count == count }
                XCTAssertEqual(owner.groups.last?.count, 2)
                owner.complete(true)
            }
            let events = owner.groups.flatMap { $0 }
            XCTAssertEqual(events.count, 8)
            XCTAssertEqual(events.last?["key"] as? UInt32, 0xff0d)
            XCTAssertEqual(events.last?["down"] as? Bool, false)
            XCTAssertEqual(composer.draft.text, "")
            try await Task.sleep(for: .milliseconds(350))
            viewer.perform(NSSelectorFromString("showTextComposer")); composer.draft.edit("unsent")
            viewer.perform(NSSelectorFromString("stopViewer"))
            XCTAssertEqual(composer.draft.text, ""); XCTAssertFalse(composer.draft.active)
            try await Task.sleep(for: .milliseconds(350))
        }
    }
    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}
