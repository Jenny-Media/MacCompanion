#if os(iOS)
import XCTest
@testable import Mac_Companion

@MainActor final class MacListShortcutsTests: XCTestCase {
    func testLegacyFactoryActionsInheritButEveryKindOfCustomizationIsKept() {
        var mac = DirectMacRecordV1(id: UUID(), name: "Example", addresses: ["example.invalid"])
        let legacy = DirectMacDisplayShortcuts()
        XCTAssertNil(legacy.customization(for: mac))
        XCTAssertEqual(DirectMacDisplayShortcuts(tap: .mirror).customization(for: mac)?.tap, .mirror)
        XCTAssertEqual(DirectMacDisplayShortcuts(secondRight: .virtual).customization(for: mac)?.right.second, .virtual)
        mac.swipeRight = .disabled
        XCTAssertEqual(legacy.customization(for: mac)?.right.first, .disabled)
        mac.swipeRight = .trackpad; mac.swipeLeft = .desktop
        XCTAssertEqual(DirectMacDisplayShortcuts(left: .virtual).customization(for: mac)?.left.first, .virtual)
        mac.swipeLeft = .terminal; mac.preferredConnection = .terminal
        XCTAssertEqual(legacy.customization(for: mac)?.tap, .terminal)
        XCTAssertNil(DirectMacDisplayShortcuts(usesAppDefaults: true).customization(for: mac))
        mac.preferredConnection = .desktop
        XCTAssertEqual(DirectMacShortcuts().localOverrides.customization(for: mac), DirectMacShortcuts())
    }

    func testAppDefaultsAndResetStayOffCloudAndKeepPerMacDisplaySettings() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let url = directory.appending(path: "macs.json")
        let old = UserDefaults.standard.data(forKey: VNCSessionPreferences.appShortcutsKey)
        let library = DirectMacLibraryV1(url: url)
        defer {
            UserDefaults.standard.set(old, forKey: VNCSessionPreferences.appShortcutsKey)
            for mac in library.macs { VNCSessionPreferences.clear(mac.id) }
            try? FileManager.default.removeItem(at: directory)
        }
        let inherited = UUID(), custom = UUID()
        XCTAssertTrue(library.save(id: inherited, name: "One", address: "one.invalid"))
        XCTAssertTrue(library.save(id: custom, name: "Two", addresses: ["two.invalid"], preferredConnection: .terminal))
        VNCSessionPreferences.setDesktopSize(0, mac: custom)
        VNCSessionPreferences.setDisplayShortcuts(.init(secondLeft: .virtual), mac: custom)
        let originalBytes = try Data(contentsOf: url)
        let originalCloud = DirectCloudPreferences(mac: custom)
        let defaults = DirectMacShortcuts(tap: .virtual, left: .init(.trackpad, second: .terminal), right: .init(.disabled))
        VNCSessionPreferences.appShortcuts = defaults
        XCTAssertEqual(VNCSessionPreferences.appShortcuts, defaults)
        XCTAssertNil(VNCSessionPreferences.customShortcuts(library.macs[0]))
        XCTAssertEqual(VNCSessionPreferences.customShortcuts(library.macs[1])?.tap, .terminal)
        VNCSessionPreferences.useAppShortcuts(for: library.macs)
        XCTAssertEqual(VNCSessionPreferences.displayShortcuts(inherited), .init())
        XCTAssertEqual(VNCSessionPreferences.displayShortcuts(custom), .init(usesAppDefaults: true))
        XCTAssertEqual(VNCSessionPreferences.desktopSize(custom), 0)
        XCTAssertEqual(try Data(contentsOf: url), originalBytes)
        XCTAssertEqual(DirectCloudPreferences(mac: custom), originalCloud)
        var synced = library.macs[1]
        synced.swipeRight = .terminal
        XCTAssertNil(VNCSessionPreferences.customShortcuts(synced))
        XCTAssertEqual(VNCSessionPreferences.appShortcuts(from: nil), DirectMacShortcuts())
        XCTAssertEqual(VNCSessionPreferences.appShortcuts(from: Data("bad".utf8)), DirectMacShortcuts())
    }

    func testOnlyOneEnabledActionAllowsFullSwipe() throws {
        let legacy = try JSONDecoder().decode(DirectMacDisplayShortcuts.self, from: Data(#"{"left":"mirror"}"#.utf8))
        XCTAssertEqual(legacy.leftActions(.desktop), .init(.mirror))
        XCTAssertEqual(legacy.rightActions(.trackpad), .init(.trackpad))
        let pair = DirectMacSwipeShortcuts(.mirror, second: .virtual)
        XCTAssertFalse(DirectMacSwipeShortcuts(.disabled).allowsFullSwipe)
        XCTAssertTrue(DirectMacSwipeShortcuts(.terminal).allowsFullSwipe)
        XCTAssertFalse(pair.allowsFullSwipe)
        XCTAssertFalse(pair.choosingFirst(.virtual).allowsFullSwipe)
        XCTAssertEqual(pair.choosingFirst(.virtual), .init(.virtual, second: .mirror))
        XCTAssertEqual(pair.choosingFirst(.terminal), .init(.terminal, second: .virtual))
        XCTAssertEqual(pair.choosingFirst(.disabled), .init(.disabled))
        XCTAssertNil(DirectMacSwipeShortcuts(.terminal, second: .terminal).second)
        XCTAssertNil(DirectMacSwipeShortcuts(.terminal, second: .disabled).second)
    }

    func testSavedDisplayPreviewFollowsMacWithoutRewritingOrCollapsingPairs() {
        let shortcuts = DirectMacShortcuts(left: .init(.desktop, second: .virtual),
                                           right: .init(.terminal, second: .desktop))
        let mirror = shortcuts.preview(for: .mirror)
        XCTAssertEqual(mirror.tap, .mirror)
        XCTAssertEqual(mirror.left, .init(.mirror, second: .virtual))
        XCTAssertEqual(mirror.right, .init(.terminal, second: .mirror))
        let virtual = shortcuts.preview(for: .virtual)
        XCTAssertEqual(virtual.tap, .virtual)
        XCTAssertEqual(virtual.left, shortcuts.left)
        XCTAssertFalse(virtual.left.allowsFullSwipe)
        XCTAssertEqual(virtual.right, .init(.terminal, second: .virtual))
        XCTAssertEqual(shortcuts.tap, .desktop)
        XCTAssertEqual(shortcuts.right.second, .desktop)
    }

    func testResetAcrossFullLibraryLeavesEachMacDisplayAndSharedActionsAlone() throws {
        let macs = try (0..<64).map { index -> DirectMacRecordV1 in
            var mac = try DirectMacRecordV1.normalized(name: "Example \(index)", address: "mac-\(index).invalid")
            if index.isMultiple(of: 2) { mac.swipeLeft = .disabled }
            return mac
        }
        defer { for mac in macs { VNCSessionPreferences.clear(mac.id) } }
        for (index, mac) in macs.enumerated() {
            VNCSessionPreferences.setDesktopSize(index % 4, mac: mac.id)
            if !index.isMultiple(of: 2) {
                VNCSessionPreferences.setDisplayShortcuts(.init(secondRight: .mirror), mac: mac.id)
            }
            XCTAssertNotNil(VNCSessionPreferences.customShortcuts(mac))
        }
        VNCSessionPreferences.useAppShortcuts(for: macs)
        for (index, mac) in macs.enumerated() {
            XCTAssertNil(VNCSessionPreferences.customShortcuts(mac))
            XCTAssertEqual(VNCSessionPreferences.desktopSize(mac.id), index % 4)
            XCTAssertEqual(mac.swipeLeft, index.isMultiple(of: 2) ? .disabled : .terminal)
        }
    }

    func testSecondShortcutsStayLocalAndRespectAChangedPrimaryFromSync() throws {
        var mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Mac", addresses: ["synthetic.invalid"])
        defer { VNCSessionPreferences.clear(mac.id) }
        let actions = DirectMacDisplayShortcuts(secondLeft: .trackpad, secondRight: .virtual)
        VNCSessionPreferences.setDisplayShortcuts(actions, mac: mac.id)
        let stored = VNCSessionPreferences.displayShortcuts(mac.id)
        XCTAssertEqual(stored.leftActions(mac.swipeLeft), .init(.terminal, second: .trackpad))
        XCTAssertEqual(stored.rightActions(mac.swipeRight), .init(.trackpad, second: .virtual))
        XCTAssertEqual(stored.matching(mac), actions)
        let shared = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(mac)) as? [String: Any])
        XCTAssertNil(shared["secondLeft"])
        XCTAssertNil(shared["secondRight"])
        mac.swipeLeft = .trackpad
        mac.swipeRight = .disabled
        XCTAssertEqual(stored.matching(mac), .init())
        VNCSessionPreferences.clear(mac.id)
        XCTAssertEqual(VNCSessionPreferences.displayShortcuts(mac.id), .init())
    }

    func testLegacyRecordsKeepTapAndGainSwipeDefaultsWithoutRewritingOnRead() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for version in 1...5 {
            let url = folder.appending(path: "legacy-\(version).json")
            let record: [String: Any] = ["id": UUID().uuidString, "name": "Synthetic Legacy", "address": "legacy.invalid", "preferredConnection": "terminal"]
            let bytes = try JSONSerialization.data(withJSONObject: ["version": version, "macs": [record]])
            try bytes.write(to: url)
            let library = DirectMacLibraryV1(url: url)
            let mac = try XCTUnwrap(library.macs.first)
            XCTAssertTrue(library.readable)
            XCTAssertEqual(mac.preferredConnection, .terminal)
            XCTAssertEqual(mac.swipeLeft.connection, .terminal)
            XCTAssertEqual(mac.swipeRight.connection, .trackpad)
            XCTAssertEqual(try Data(contentsOf: url), bytes, "Loading must not rewrite the library or touch a login")
        }
    }

    func testIndependentShortcutsPersistThroughRenameAddressEditAndReorder() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "macs.json")
        var loginRemovals = 0
        let library = DirectMacLibraryV1(url: url, removeLogin: { _ in loginRemovals += 1 })
        let first = UUID(), second = UUID()
        XCTAssertTrue(library.save(id: first, name: "First", addresses: ["first.invalid"], preferredConnection: .trackpad,
                                   swipeLeft: .disabled, swipeRight: .terminal))
        XCTAssertTrue(library.save(id: second, name: "Second", addresses: ["second.invalid"], preferredConnection: .terminal,
                                   swipeLeft: .desktop, swipeRight: .disabled))
        XCTAssertTrue(library.save(id: first, name: "Renamed", addresses: ["new.invalid"], port: 5901, sshPort: 2222))
        XCTAssertTrue(library.move(fromOffsets: IndexSet(integer: 0), toOffset: 2))
        let reloaded = DirectMacLibraryV1(url: url)
        XCTAssertEqual(reloaded.macs.map(\.id), [second, first])
        XCTAssertEqual(reloaded.macs[0].preferredConnection, .terminal)
        XCTAssertEqual(reloaded.macs[0].swipeLeft, .desktop)
        XCTAssertEqual(reloaded.macs[0].swipeRight, .disabled)
        XCTAssertEqual(reloaded.macs[1].preferredConnection, .trackpad)
        XCTAssertEqual(reloaded.macs[1].swipeLeft, .disabled)
        XCTAssertEqual(reloaded.macs[1].swipeRight, .terminal)
        XCTAssertEqual(reloaded.macs[1].addresses, ["new.invalid"])
        XCTAssertEqual(loginRemovals, 0)
    }

    func testEverySwipeActionRoundTripsIncludingExplicitNone() throws {
        for action in DirectMacSwipeAction.allCases {
            var mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Choice", addresses: ["choice.invalid"])
            mac.swipeLeft = action; mac.swipeRight = action
            let restored = try JSONDecoder().decode(DirectMacRecordV1.self, from: JSONEncoder().encode(mac))
            XCTAssertEqual(restored, mac)
            XCTAssertEqual(restored.swipeLeft.connection, action.connection)
        }
        XCTAssertNil(DirectMacSwipeAction.disabled.connection)
    }

    func testUnknownSwipeActionProtectsTheExistingFileFromOverwrite() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let mac: [String: Any] = ["id": UUID().uuidString, "name": "Synthetic Future", "addresses": ["future.invalid"], "swipeLeft": "unsupported"]
        let bytes = try JSONSerialization.data(withJSONObject: ["version": 5, "macs": [mac]])
        try bytes.write(to: url)
        let library = DirectMacLibraryV1(url: url)
        XCTAssertFalse(library.readable)
        XCTAssertFalse(library.save(id: nil, name: "Overwrite", addresses: ["overwrite.invalid"]))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testOptionalMetadataSyncKeepsBothSwipeChoices() throws {
        var mac = DirectMacRecordV1(id: UUID(), name: "Synthetic Sync", addresses: ["sync.invalid"])
        mac.preferredConnection = .terminal; mac.swipeLeft = .trackpad; mac.swipeRight = .disabled
        let version = DirectCloudVersion(id: mac.id, writer: UUID(), revision: 1, mac: mac, preferences: .init(mac: mac.id))
        let restored = try JSONDecoder().decode(DirectCloudVersion.self, from: JSONEncoder().encode(version))
        XCTAssertNoThrow(try restored.validate())
        XCTAssertEqual(DirectCloudVersion.winners(try DirectCloudVersion.merge([], [restored]))[mac.id]?.mac, mac)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DirectMacLibraryV1(url: folder.appending(path: "macs.json"))
        try library.applyCloud([mac])
        XCTAssertEqual(DirectMacLibraryV1(url: library.storageURL).macs, [mac])
    }

    func testDisplayLaunchChoicesUseLegacyScreenSharingInTheSharedRecord() throws {
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        var mac = DirectMacRecordV1(id: id, name: "Synthetic Mac", addresses: ["screen.invalid"])
        let tap = DirectMacLaunchAction.mirror, right = DirectMacLaunchAction.virtual
        mac.preferredConnection = try XCTUnwrap(tap.fallback.connection)
        mac.swipeRight = right.fallback
        VNCSessionPreferences.setDisplayShortcuts(.init(tap: tap.displayMode, right: right.displayMode), mac: id)

        let bytes = try JSONEncoder().encode(mac)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(fields["preferredConnection"] as? String, "desktop")
        XCTAssertEqual(fields["swipeRight"] as? String, "desktop")
        XCTAssertNil(fields["displayShortcuts"])
        let restored = try JSONDecoder().decode(DirectMacRecordV1.self, from: bytes)
        let shortcuts = VNCSessionPreferences.displayShortcuts(id)
        XCTAssertEqual(DirectMacLaunchAction(.init(connection: restored.preferredConnection), displayMode: shortcuts.tap), .mirror)
        XCTAssertEqual(DirectMacLaunchAction(restored.swipeRight, displayMode: shortcuts.right), .virtual)
        XCTAssertEqual(DirectMacLaunchAction(restored.swipeRight), .desktop)
        XCTAssertEqual(DirectMacLaunchAction(.terminal, displayMode: shortcuts.right), .terminal)
        XCTAssertEqual(DirectMacLaunchAction(.disabled, displayMode: shortcuts.right), .disabled)
    }
}

private final class RecordingInterfaceFeedback: CompanionVNCInterfaceFeedback {
    var active = true
    var events: [String] = []
    override var foreground: Bool { active }
    override func emitFeedback(_ kind: String) { events.append(kind) }
}

@MainActor final class InterfaceFeedbackTests: XCTestCase {
    private func withFeedback(_ test: (UserDefaults, RecordingInterfaceFeedback) -> Void) {
        let suite = "synthetic-interface-feedback-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults, RecordingInterfaceFeedback(defaults: defaults))
    }
    func testExistingPreferenceDefaultsOnAndDisablingItSuppressesEveryInterfaceEvent() {
        withFeedback { defaults, feedback in
            feedback.feedback("open")
            XCTAssertEqual(feedback.events, ["open"])
            defaults.set(false, forKey: CompanionVNCControlsHapticsPreference)
            for kind in ["selection", "key", "open", "commit", "end", "success", "error"] { feedback.feedback(kind) }
            XCTAssertEqual(feedback.events, ["open"])
            defaults.set(true, forKey: CompanionVNCControlsHapticsPreference)
            feedback.feedback("selection")
            XCTAssertEqual(feedback.events, ["open", "selection"])
        }
    }
    func testRepeatedAcceptedActionsEmitOnceEachAndIgnoreDismissOrAutomaticActivity() {
        withFeedback { _, feedback in
            for kind in ["open", "open", "selection", "end", "success", "error"] { feedback.feedback(kind) }
            XCTAssertEqual(feedback.events, ["open", "open", "selection", "end", "success", "error"])
            for kind in ["back", "dismiss", "reconnect", "pointer", "typing"] { feedback.feedback(kind) }
            XCTAssertEqual(feedback.events.count, 6)
        }
    }
    func testInactiveAppEmitsNothingAndTrackpadPreferenceRemainsIndependent() {
        withFeedback { defaults, feedback in
            defaults.set(false, forKey: "direct-controls-trackpad-haptics")
            feedback.feedback("open")
            XCTAssertEqual(feedback.events, ["open"])
            feedback.active = false
            feedback.feedback("success"); feedback.feedback("end")
            XCTAssertEqual(feedback.events, ["open"])
            feedback.active = true
            feedback.feedback("end")
            XCTAssertEqual(feedback.events, ["open", "end"])
            XCTAssertFalse(defaults.bool(forKey: "direct-controls-trackpad-haptics"))
        }
    }
}

#endif
