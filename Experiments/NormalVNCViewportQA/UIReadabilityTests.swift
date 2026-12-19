import XCTest
import UIKit
import SwiftUI
@testable import Mac_Companion

@MainActor final class UIReadabilityTests: XCTestCase {
    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
    func testLoginMethodKeepsSeparateAccountsAndDoesNotResetOnKeyReload() {
        var selection = TerminalLoginSelection()
        selection.loadPasswordAccount("synthetic-password-account")
        selection.loadKeyAccount("synthetic-key-account", preferSelected: true)
        XCTAssertEqual(selection.method, .sshKey); XCTAssertEqual(selection.username, "synthetic-key-account")
        selection.select(.password)
        XCTAssertEqual(selection.username, "synthetic-password-account")
        selection.username = "edited-password-account"
        selection.loadKeyAccount("updated-key-account", preferSelected: false)
        XCTAssertEqual(selection.method, .password); XCTAssertEqual(selection.username, "edited-password-account")
        selection.select(.sshKey); XCTAssertEqual(selection.username, "updated-key-account")
        selection.select(.password); XCTAssertEqual(selection.username, "edited-password-account")
    }
    func testUsePasswordLoginRestoresThePasswordAccountAfterRemovingTheKeyAssociation() {
        var selection = TerminalLoginSelection()
        selection.loadPasswordAccount("synthetic-password-account")
        selection.loadKeyAccount("synthetic-key-account", preferSelected: true)
        selection.loadKeyAccount(nil, preferSelected: true)
        XCTAssertEqual(selection.method, .password)
        XCTAssertEqual(selection.username, "synthetic-password-account")
        selection.username = "edited-password-account"
        selection.loadKeyAccount("updated-key-account", preferSelected: false)
        XCTAssertEqual(selection.method, .password)
        XCTAssertEqual(selection.username, "edited-password-account")
    }
    func testConnectionNoticesRespectInformationalWarningCriticalAndSuccessSeverity() {
        let ended = DirectConnectionNotice(notice: .make(.terminalEnded))
        XCTAssertEqual(ended.color, .blue); XCTAssertEqual(ended.symbol, "info.circle")
        let warning = DirectConnectionNotice(notice: .make(.terminalConnection))
        XCTAssertEqual(warning.color, .orange); XCTAssertEqual(warning.symbol, "exclamationmark.circle")
        let critical = DirectConnectionNotice(notice: .make(.serverChanged))
        XCTAssertEqual(critical.color, .red); XCTAssertEqual(critical.symbol, "exclamationmark.shield")
        let success = DirectConnectionNotice(notice: .make(.setupVerified))
        XCTAssertEqual(success.color, .green); XCTAssertEqual(success.symbol, "checkmark.circle")
    }
    func testRecoveryCardWithRetainedLoginRendersWithoutTheFullSignInForm() async throws {
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Mac", address: "synthetic.local")
        try TerminalSecretStore.save(.init(username: "synthetic", password: "synthetic-only"), id: mac.id)
        let session = DirectTerminalSession(mac: mac)
        session.recovery = .make(.terminalEnded, message: "The connection was lost. Open a new shell to continue.")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: DirectTerminalView(mac: mac, session: session, autoConnect: false, exit: {}).directAppearance())
        window.makeKeyAndVisible()
        defer { session.stop(); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible(); try? TerminalSecretStore.remove(mac.id) }
        try await Task.sleep(for: .milliseconds(300)); window.layoutIfNeeded()
        XCTAssertNotNil(window.rootViewController?.view.window)
        XCTAssertEqual(session.recovery?.reason, .terminalEnded); XCTAssertFalse(session.connecting)
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "compact-synthetic-terminal-recovery"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testEditorStartsWithCompactAddressRowsAndDoesNotScanCachedMetadata() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DirectMacLibraryV1(url: folder.appending(path: "macs.json"))
        XCTAssertTrue(library.save(id: nil, name: "Synthetic Laptop", address: "synthetic.local"))
        library.updateDetectedMetadata([.init(name: "Synthetic Laptop", host: "synthetic.local", addresses: ["synthetic.local"], port: 5900, connection: .desktop, modelIdentifier: "MacBookPro18,1")])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow), window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: DirectMacEditorV1(mac: library.macs[0], library: library).directAppearance())
        window.makeKeyAndVisible()
        defer { library.discovery.stop(); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        try await Task.sleep(for: .milliseconds(700)); window.layoutIfNeeded()
        XCTAssertFalse(library.discovery.scanning, "Opening saved Mac settings must reuse cached metadata")
        let list = try XCTUnwrap(descendants(window).compactMap { $0 as? UICollectionView }.first)
        let initialCells = list.visibleCells.filter { list.indexPath(for: $0)?.section == 0 }
        XCTAssertGreaterThanOrEqual(initialCells.count, 2)
        XCTAssertTrue(initialCells.contains { descendants($0).compactMap { $0 as? UITextField }.contains { $0.text == "synthetic.local" } }, "The first section must expose the connection address")
        for cell in list.visibleCells { XCTAssertLessThan(cell.bounds.height, 180, "Collapsed editor rows must stay compact") }
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "compact-synthetic-mac-editor"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testTerminalKeysGrowAndRemainScrollableWhenTextSizeChanges() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), holder = UIViewController()
        window.rootViewController = holder
        let terminal = SessionTerminalView(frame: .zero)
        let bar = TerminalKeyboardBar(terminal: terminal, preferences: .init())
        holder.view.addSubview(bar)
        NSLayoutConstraint.activate([bar.widthAnchor.constraint(equalToConstant: 375),
            bar.topAnchor.constraint(equalTo: holder.view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: holder.view.leadingAnchor)])
        bar.setKeyboardFocused(true)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        holder.view.layoutIfNeeded()
        let ctrl = try XCTUnwrap(descendants(bar).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "Ctrl" })
        let escape = try XCTUnwrap(descendants(bar).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "Escape" })
        XCTAssertFalse(descendants(bar).compactMap { $0 as? UIButton }.contains { $0.configuration?.title == "Fn" })
        let normal = try XCTUnwrap(ctrl.imageView?.image?.size.height), normalBarHeight = bar.height
        bar.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        holder.view.layoutIfNeeded(); bar.layoutIfNeeded()
        XCTAssertGreaterThan(try XCTUnwrap(ctrl.imageView?.image?.size.height), normal)
        XCTAssertGreaterThan(try XCTUnwrap(escape.imageView?.image?.size.height), normal)
        func visible(_ view: UIView) -> Bool {
            var current: UIView? = view
            while let item = current { if item.isHidden { return false }; current = item.superview }
            return true
        }
        for button in descendants(bar).compactMap({ $0 as? UIButton }).filter({ $0.configuration?.title != nil && visible($0) }) {
            button.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(button.bounds.height + 1, button.titleLabel?.font.lineHeight ?? 0)
            XCTAssertGreaterThanOrEqual(button.bounds.width + 1, button.titleLabel?.intrinsicContentSize.width ?? 0)
        }
        XCTAssertGreaterThan(bar.keyScroll.contentSize.width, bar.keyScroll.bounds.width)
        bar.traitOverrides.preferredContentSizeCategory = .large
        holder.view.layoutIfNeeded(); bar.layoutIfNeeded()
        XCTAssertEqual(bar.height, normalBarHeight, accuracy: 1, "Returning to default text size restores the configured rows")
    }
    func testDisplayPickerChevronsStayAtSymbolWidthWithStackedValues() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for (width, category) in [(360, UIContentSizeCategory.large), (320, .extraExtraExtraLarge),
                                  (375, .accessibilityExtraExtraExtraLarge)] {
            let menu = CompanionVNCMenu()
            menu.traitOverrides.preferredContentSizeCategory = category
            let values = ["Device Landscape", "Device Portrait", "Balanced", "All Displays"]
            menu.sections = [["title": "Screen Sharing", "items": values.map { value -> [String: Any] in
                let monitor = value == "All Displays"
                return ["title": monitor ? "Monitor" : "Desktop Size",
                        "kind": monitor ? "displays" : "desktopSizeMenu",
                        "choices": [["title": value, "symbol": "display", "selected": true]]]
            }]]
            host.addChild(menu)
            menu.view.frame = CGRect(x: 0, y: 100, width: CGFloat(width), height: 550)
            menu.view.backgroundColor = .systemBackground
            host.view.addSubview(menu.view)
            menu.didMove(toParent: host)
            defer { menu.willMove(toParent: nil); menu.view.removeFromSuperview(); menu.removeFromParent() }
            menu.tableView.reloadData()
            window.layoutIfNeeded()
            for (row, value) in values.enumerated() {
                let path = IndexPath(row: row, section: 0)
                menu.tableView.scrollToRow(at: path, at: .none, animated: false)
                menu.tableView.layoutIfNeeded()
                let cell = try XCTUnwrap(menu.tableView.cellForRow(at: path))
                let button = try XCTUnwrap(cell.accessibilityElements?.first as? UIButton)
                let indicator = try XCTUnwrap(button.subviews.compactMap { $0 as? UIImageView }.first { $0.image != nil })
                XCTAssertEqual(button.accessibilityValue, value)
                XCTAssertTrue(button.showsMenuAsPrimaryAction && button.isEnabled)
                XCTAssertGreaterThanOrEqual(button.bounds.height, 44)
                let symbol = indicator.alignmentRect(forFrame: indicator.frame)
                XCTAssertGreaterThan(symbol.width, 0)
                XCTAssertEqual(symbol.width, indicator.intrinsicContentSize.width, accuracy: 1, value)
                XCTAssertEqual(symbol.height, indicator.intrinsicContentSize.height, accuracy: 1, value)
                let label = try XCTUnwrap(descendants(button).compactMap { $0 as? UILabel }.first { $0.text == value })
                XCTAssertLessThanOrEqual(label.convert(label.bounds, to: button).maxX, indicator.frame.minX)
            }
            if category == .large {
                let frame = CGRect(origin: .zero, size: CGSize(width: CGFloat(width), height: menu.tableView.contentSize.height))
                let image = UIGraphicsImageRenderer(bounds: frame).image { menu.view.layer.render(in: $0.cgContext) }
                let sample = XCTAttachment(image: image)
                sample.name = "display-picker-dark"
                sample.lifetime = .keepAlways
                add(sample)
            }
        }
    }
    func testSelectedDisplayNameWrapsOnSmallPhoneAtAccessibilitySize() throws {
        let picker = CompanionVNCMenu()
        let choices = [["title": "Display 2", "symbol": "display", "selected": true] as [String: Any]]
        picker.sections = [["title": "Screen Sharing", "items": [
            ["kind": "displays", "title": "Monitor", "choices": choices]
        ]]]
        picker.loadViewIfNeeded(); picker.view.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        picker.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        picker.tableView.reloadData(); picker.view.layoutIfNeeded()
        let cell = try XCTUnwrap(picker.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
        let label = try XCTUnwrap(descendants(cell).compactMap { $0 as? UILabel }.first { $0.text == "Display 2" })
        XCTAssertEqual(label.numberOfLines, 0)
        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThan(label.bounds.width, 0)
        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height)
        XCTAssertEqual((cell.accessibilityElements?.first as? UIButton)?.accessibilityValue, "Display 2")
    }
}
