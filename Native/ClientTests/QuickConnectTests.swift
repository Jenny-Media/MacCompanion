#if os(iOS)
import XCTest
import UIKit
import SwiftUI
import LocalAuthentication
@testable import Mac_Companion

@MainActor final class QuickConnectTests: XCTestCase {
    func testUnlockLabelsFollowAvailableAuthenticationAndPasscodeFallback() {
        let context = AvailableAuthenticationContext()
        context.kind = .faceID
        XCTAssertEqual(DirectUnlockMethod.current(context: context).buttonTitle, "Unlock with Face ID")
        context.kind = .touchID
        XCTAssertEqual(DirectUnlockMethod.current(context: context).buttonTitle, "Unlock with Touch ID")
        context.biometrics = false
        XCTAssertEqual(DirectUnlockMethod.current(context: context), .passcode)
        context.deviceAuthentication = false
        XCTAssertEqual(DirectUnlockMethod.current(context: context), .unavailable)
        context.biometrics = true; context.deviceAuthentication = true; context.kind = .faceID
        XCTAssertEqual(DirectUnlockMethod.current(context: context), .faceID, "Availability can recover after Settings or biometric lockout")
    }
    func testDisplayDraftOnlyOverridesAnExplicitScreenSharingLaunchForThatMac() throws {
        let mac = DirectMacRecordV1(id: UUID(), name: "Office", addresses: ["office.invalid"])
        defer { VNCSessionPreferences.clear(mac.id) }
        VNCSessionPreferences.setDesktopSize(0, mac: mac.id)
        VNCSessionPreferences.saveEditedDesktopSize(0, virtualSize: 4, mac: mac.id)
        var draft = DirectQuickConnectDraft()
        draft.host = mac.address
        let menu = DirectDesktopDisplayDraft(macID: mac.id)
        XCTAssertEqual(menu.selection, 0)
        XCTAssertEqual(menu.virtualSize, 4)
        XCTAssertNil(try XCTUnwrap(draft.request(in: [mac])).desktopPreset)
        draft.display = menu
        draft.display?.selection = 3
        XCTAssertEqual(try XCTUnwrap(draft.request(in: [mac])).desktopPreset, 3)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac.id), 0)
        XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac.id), 4)
        draft.choseConnection = true
        for destination in [DirectMacConnection.terminal, .trackpad] {
            draft.connection = destination
            XCTAssertNil(try XCTUnwrap(draft.request(in: [mac])).desktopPreset)
        }
        draft.connection = .desktop
        draft.port = "5901"
        XCTAssertNil(try XCTUnwrap(draft.request(in: [mac])).desktopPreset)
        draft.host = "new.invalid"
        draft.display = DirectDesktopDisplayDraft(macID: nil)
        XCTAssertEqual(draft.display?.selection, 2)
        draft.display?.selection = 0
        XCTAssertEqual(try XCTUnwrap(draft.request(in: [mac])).desktopPreset, 0)
        draft.host = "another.invalid"
        XCTAssertNil(try XCTUnwrap(draft.request(in: [mac])).desktopPreset)
    }
    func testDraftValidatesWithoutSavingAndKeepsAStableIdentity() throws {
        var draft = DirectQuickConnectDraft(); draft.host = " EXAMPLE.local "
        let id = draft.id
        XCTAssertEqual(draft.record?.address, "example.local")
        XCTAssertEqual(draft.record?.id, id)
        draft.port = "0"; XCTAssertNil(draft.record)
        draft.port = "5900"; draft.sshPort = "65536"; XCTAssertNil(draft.record)
        draft.sshPort = "22"; draft.host = "https://example.local"; XCTAssertNil(draft.record)
        draft.host = "example.local"; draft.additionalAddresses = "backup.local\n192.0.2.1"
        XCTAssertEqual(draft.record?.addresses, ["example.local", "backup.local", "192.0.2.1"])
    }
    func testLongTypedHostProducesAValidAutomaticLabelForTemporaryAndSavedConnections() throws {
        let host = longQuickConnectHost
        XCTAssertEqual(host.count, 87)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for saveMac in [false, true] {
            var draft = DirectQuickConnectDraft(); draft.host = " \(host.uppercased()) "; draft.saveMac = saveMac
            let request = try XCTUnwrap(draft.request(in: []))
            XCTAssertEqual(request.saveMac, saveMac)
            XCTAssertEqual(request.mac.addresses, [host], "Generating a display label must preserve the entire normalized endpoint")
            XCTAssertFalse(request.mac.name.isEmpty); XCTAssertLessThanOrEqual(request.mac.name.count, 80)
            XCTAssertTrue(request.mac.usesAutomaticName)
            XCTAssertEqual(try request.mac.validated(), request.mac)
            if saveMac {
                let url = directory.appending(path: "macs.json")
                let library = DirectMacLibraryV1(url: url, removeLogin: { _ in })
                XCTAssertTrue(library.save(id: request.mac.id, name: request.mac.name, addresses: request.mac.addresses,
                    port: request.mac.port, sshPort: request.mac.sshPort, usesAutomaticName: request.mac.usesAutomaticName))
                let saved = try XCTUnwrap(DirectMacLibraryV1(url: url, removeLogin: { _ in }).macs.first)
                XCTAssertEqual(saved, request.mac)
            }
        }
    }
    func testLongTypedHostPreservesExplicitNameAndItsValidation() throws {
        var draft = DirectQuickConnectDraft(); draft.host = longQuickConnectHost; draft.name = "My Long Host"
        let request = try XCTUnwrap(draft.request(in: []))
        XCTAssertEqual(request.mac.name, "My Long Host"); XCTAssertFalse(request.mac.usesAutomaticName)
        XCTAssertEqual(request.mac.address, longQuickConnectHost)
        draft.name = String(repeating: "n", count: 80)
        XCTAssertEqual(draft.record?.name, draft.name)
        draft.name += "n"
        XCTAssertNil(draft.record, "An explicit name must be validated, never silently shortened")
        XCTAssertNil(draft.request(in: []))
        draft.name = ""
        XCTAssertNotNil(draft.record, "Clearing the custom label restores the bounded automatic fallback")
        draft.host = String(repeating: "a", count: 256)
        XCTAssertNil(draft.record, "Bounding the label must not relax endpoint validation")
    }
    func testLongDiscoveredHostKeepsItsAutomaticDiscoveredName() throws {
        let detected = DirectMacDetectedIdentity(name: "Nearby Long Host", host: longQuickConnectHost, addresses: [], port: 5900, connection: .desktop)
        let draft = DirectQuickConnectDraft(item: try XCTUnwrap(DirectMacDiscoveryItem.group([detected]).first))
        let record = try XCTUnwrap(draft.record)
        XCTAssertEqual(record.name, detected.name); XCTAssertTrue(record.usesAutomaticName)
        XCTAssertEqual(record.address, longQuickConnectHost)
        let later = DirectMacDetectedIdentity(name: "Renamed Nearby Mac", host: longQuickConnectHost, addresses: [], port: 5900, connection: .desktop)
        XCTAssertEqual(record.applying(later).name, later.name)
    }
    func testLongHostReusesOnlyItsExactSavedEndpoint() throws {
        let host = longQuickConnectHost
        let otherHost = String(repeating: "a", count: 63) + "." + String(repeating: "b", count: 16) + "c.local"
        XCTAssertEqual(host.prefix(80), otherHost.prefix(80), "The hosts intentionally share their generated label prefix")
        var saved = try DirectMacRecordV1.normalized(name: "Saved Long Host", address: host)
        saved.preferredConnection = .trackpad
        let other = try DirectMacRecordV1.normalized(name: "Other Long Host", address: otherHost)
        var draft = DirectQuickConnectDraft(); draft.host = host.uppercased() + "."
        let reused = try XCTUnwrap(draft.request(in: [other, saved]))
        XCTAssertEqual(reused.mac, saved); XCTAssertEqual(reused.connection, .trackpad)
        XCTAssertNil(draft.savedMac(in: [other]), "A shortened label must never become the endpoint match key")
        let new = try XCTUnwrap(draft.request(in: [other]))
        XCTAssertEqual(new.mac.id, draft.id); XCTAssertEqual(new.mac.address, host + ".")
        draft.name = "Quick Connect Custom Name"
        XCTAssertEqual(draft.request(in: [saved])?.mac, saved)
    }
    private var longQuickConnectHost: String {
        String(repeating: "a", count: 63) + "." + String(repeating: "b", count: 17) + ".local"
    }
    func testExplicitQuickConnectNameSurvivesCompletedAndLaterDiscovery() throws {
        var draft = DirectQuickConnectDraft(); draft.host = "example.local"; draft.name = " My Work Mac "
        let request = try XCTUnwrap(draft.request(in: []))
        XCTAssertEqual(request.mac.name, "My Work Mac")
        XCTAssertFalse(request.mac.usesAutomaticName)
        let detected = DirectMacDetectedIdentity(name: "Detected Mac", host: "example.local", addresses: [], port: 5900, connection: .desktop)
        let completed = request.mac.applying(detected)
        XCTAssertEqual(completed.name, "My Work Mac", "A completed scan cannot replace an explicit Quick Connect name")
        XCTAssertEqual(completed.detectedName, "Detected Mac")

        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "macs.json")
        let library = DirectMacLibraryV1(url: url, removeLogin: { _ in })
        XCTAssertTrue(library.save(id: request.mac.id, name: request.mac.name, addresses: request.mac.addresses,
            port: request.mac.port, sshPort: request.mac.sshPort, usesAutomaticName: request.mac.usesAutomaticName))
        library.updateDetectedMetadata([detected])
        let later = DirectMacDetectedIdentity(name: "Renamed Detected Mac", host: "example.local", addresses: [], port: 5900,
            connection: .desktop, modelIdentifier: "MacBookPro18,1")
        library.updateDetectedMetadata([later])
        let saved = try XCTUnwrap(DirectMacLibraryV1(url: url, removeLogin: { _ in }).macs.first)
        XCTAssertEqual(saved.name, "My Work Mac")
        XCTAssertFalse(saved.usesAutomaticName)
        XCTAssertEqual(saved.detectedName, later.name)
        XCTAssertEqual(saved.modelIdentifier, later.modelIdentifier, "Custom names must still accept detected metadata")
    }
    func testTypedQuickConnectHostUsesAutomaticNamingUntilEdited() throws {
        var draft = DirectQuickConnectDraft(); draft.host = "example.local"
        let initial = try XCTUnwrap(draft.record)
        XCTAssertEqual(initial.name, "example.local"); XCTAssertTrue(initial.usesAutomaticName)
        let detected = DirectMacDetectedIdentity(name: "Detected Mac", host: "example.local", addresses: [], port: 5900, connection: .desktop)
        XCTAssertEqual(initial.applying(detected).name, "Detected Mac")
        draft.name = "My Work Mac"
        let edited = try XCTUnwrap(draft.record)
        XCTAssertFalse(edited.usesAutomaticName)
        XCTAssertEqual(edited.applying(detected).name, "My Work Mac")
    }
    func testScannedQuickConnectNameRemainsAutomaticUntilEdited() throws {
        let detected = DirectMacDetectedIdentity(name: "Nearby Mac", host: "example.local", addresses: [], port: 5900, connection: .desktop)
        var draft = DirectQuickConnectDraft(item: try XCTUnwrap(DirectMacDiscoveryItem.group([detected]).first))
        let initial = try XCTUnwrap(draft.record)
        XCTAssertEqual(initial.name, "Nearby Mac"); XCTAssertTrue(initial.usesAutomaticName)
        let later = DirectMacDetectedIdentity(name: "Renamed Nearby Mac", host: "example.local", addresses: [], port: 5900, connection: .desktop)
        XCTAssertEqual(initial.applying(later).name, "Renamed Nearby Mac")
        draft.name = "My Nearby Mac"
        let edited = try XCTUnwrap(draft.record)
        XCTAssertFalse(edited.usesAutomaticName)
        XCTAssertEqual(edited.applying(later).name, "My Nearby Mac")
    }
    func testClearingQuickConnectCustomNameRestoresAutomaticNaming() throws {
        let detected = DirectMacDetectedIdentity(name: "Detected Mac", host: "example.local", addresses: [], port: 5900, connection: .desktop)
        for cleared in ["", " \n "] {
            var draft = DirectQuickConnectDraft(item: try XCTUnwrap(DirectMacDiscoveryItem.group([detected]).first))
            draft.name = "Custom Name"; XCTAssertFalse(try XCTUnwrap(draft.record).usesAutomaticName)
            draft.name = cleared
            let record = try XCTUnwrap(draft.record)
            XCTAssertEqual(record.name, "example.local"); XCTAssertTrue(record.usesAutomaticName)
            XCTAssertEqual(record.applying(detected).name, "Detected Mac")
        }
    }
    func testSavedEndpointReusesUUIDAndItsPreferences() throws {
        var saved = try DirectMacRecordV1.normalized(name: "My Mac", addresses: ["example.local"], port: 5901, sshPort: 2222)
        saved.preferredConnection = .trackpad; saved.swipeLeft = .disabled
        var draft = DirectQuickConnectDraft(); draft.host = "EXAMPLE.LOCAL."; draft.port = "5901"; draft.sshPort = "2222"
        draft.name = "Quick Connect Name"
        let request = try XCTUnwrap(draft.request(in: [saved]))
        XCTAssertEqual(request.mac, saved); XCTAssertEqual(request.mac.id, saved.id)
        for automatic in [false, true] {
            var existing = saved; existing.usesAutomaticName = automatic
            let reused = try XCTUnwrap(draft.request(in: [existing]))
            XCTAssertEqual(reused.mac.name, saved.name)
            XCTAssertEqual(reused.mac.usesAutomaticName, automatic, "Reusing an endpoint preserves its saved name policy")
        }
        XCTAssertEqual(request.connection, .trackpad)
        draft.connection = .terminal; draft.choseConnection = true
        XCTAssertEqual(draft.request(in: [saved])?.connection, .terminal)
        draft.connection = .desktop
        draft.port = "5900"; XCTAssertNil(draft.savedMac(in: [saved]))
    }
    func testDuplicateEndpointNeverChoosesAnArbitrarySavedLogin() throws {
        let one = try DirectMacRecordV1.normalized(name: "One", addresses: ["example.local"])
        let two = try DirectMacRecordV1.normalized(name: "Two", addresses: ["example.local"])
        var draft = DirectQuickConnectDraft(); draft.host = "example.local"
        XCTAssertNil(draft.savedMac(in: [one, two]))
        XCTAssertEqual(draft.request(in: [one, two])?.mac.id, draft.id)
    }
    func testNearbyServicesShareOneMacAndPreserveServicePorts() throws {
        let services = [DirectMacDetectedIdentity(name: "Synthetic Mac", host: "Example.local.", addresses: [], port: 5901, connection: .desktop),
                        DirectMacDetectedIdentity(name: "Synthetic Mac", host: "example.local", addresses: [], port: 2222, connection: .terminal)]
        let items = DirectMacDiscoveryItem.group(services)
        XCTAssertEqual(items.count, 1)
        let draft = DirectQuickConnectDraft(item: try XCTUnwrap(items.first))
        XCTAssertEqual(draft.port, "5901"); XCTAssertEqual(draft.sshPort, "2222"); XCTAssertEqual(draft.connection, .desktop)
        let sshOnly = DirectQuickConnectDraft(item: try XCTUnwrap(DirectMacDiscoveryItem.group([services[1]]).first))
        XCTAssertEqual(sshOnly.connection, .terminal)
    }
    func testDiscoveryShowsNewResultsImmediatelyWithoutCommittingPartialMetadata() {
        let old = DirectMacDetectedIdentity(name: "Previous Mac", host: "previous.local", addresses: [], port: 5900, connection: .desktop)
        let new = DirectMacDetectedIdentity(name: "New Mac", host: "new.local", addresses: [], port: 22, connection: .terminal)
        var results = DirectMacDiscoveryResults()
        results.finish([old]); results.preview([new])
        XCTAssertEqual(Set(results.visible.map(\.host)), [old.host, new.host])
        XCTAssertEqual(results.completed.map(\.host), [old.host], "Only a completed scan may update saved Mac metadata")
        results.cancel()
        XCTAssertEqual(results.visible.map(\.host), [old.host])
        results.preview([new]); results.finish([new])
        XCTAssertEqual(results.visible.map(\.host), [new.host])
        XCTAssertEqual(results.completed.map(\.host), [new.host])
    }
    func testVisibleConnectionModeAlwaysMatchesTheSubmittedMode() throws {
        var saved = try DirectMacRecordV1.normalized(name: "My Mac", addresses: ["example.local"])
        saved.preferredConnection = .trackpad
        var draft = DirectQuickConnectDraft(); draft.host = "example.local"
        XCTAssertEqual(draft.effectiveConnection(in: [saved]), draft.request(in: [saved])?.connection)
        draft.connection = .terminal; draft.choseConnection = true
        XCTAssertEqual(draft.effectiveConnection(in: [saved]), draft.request(in: [saved])?.connection)
    }
    func testFieldsKeepTheirFillAcrossSheetElevationAndAvoidAppAccountAutoFill() {
        let base = UITraitCollection(userInterfaceStyle: .light)
        let elevated = UITraitCollection(traitsFrom: [base, UITraitCollection(userInterfaceLevel: .elevated)])
        XCTAssertEqual(DirectConnectionStyle.field.resolvedColor(with: base), DirectConnectionStyle.field.resolvedColor(with: elevated))
        XCTAssertEqual(DirectConnectionStyle.remoteCredentialContentType.rawValue, "")
    }
    func testNativeFormSizingIgnoresStaleMeasurementsAndKeepsItsIdentityAcrossKeyboard() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let owner = NSObject(), retired = NSObject()
        mount.host.show(UIViewController(), owner: owner, cancel: {})
        try await eventually { mount.anchor.presentedViewController != nil }
        let controller = try XCTUnwrap(mount.anchor.presentedViewController)
        let sheet = try XCTUnwrap(controller.sheetPresentationController)
        XCTAssertEqual(controller.modalPresentationStyle, .formSheet)
        XCTAssertFalse(sheet.prefersPageSizing)
        XCTAssertEqual(controller.preferredContentSize.width, 560)
        if #available(iOS 27.0, *) { XCTAssertEqual(sheet.preferredPlacement, .center) }
        mount.host.setContentHeight(300, owner: owner)
        XCTAssertEqual(controller.preferredContentSize.height, 300)
        mount.host.setContentHeight(800, owner: retired)
        XCTAssertEqual(controller.preferredContentSize.height, 300)
        let nativeDetents = sheet.detents.map(\.identifier)
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        XCTAssertEqual(sheet.detents.map(\.identifier), nativeDetents)
        XCTAssertTrue(mount.anchor.presentedViewController === controller)
        XCTAssertEqual(controller.preferredContentSize.height, 300)
    }
    func testOptionsExpansionKeepsABoundedFormThroughKeyboardDismissal() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let owner = NSObject()
        mount.host.show(UIViewController(), owner: owner, cancel: {})
        try await eventually { mount.anchor.presentedViewController != nil }
        let sheet = try XCTUnwrap(mount.anchor.presentedViewController?.sheetPresentationController)
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        mount.host.expand()
        mount.host.setContentHeight(300, owner: owner)
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        XCTAssertEqual(mount.anchor.presentedViewController?.preferredContentSize.height, 620)
        XCTAssertEqual(sheet.detents.count, 1)
        mount.host.compact()
        XCTAssertEqual(mount.anchor.presentedViewController?.preferredContentSize.height, 300)
    }
    func testTrustSizingReturnsToTheUnderlyingFormWithoutReplacingIt() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let owner = NSObject(), content = UIViewController(), trust = UIViewController()
        mount.host.show(content, owner: owner, cancel: {})
        try await eventually { mount.anchor.presentedViewController != nil }
        let panel = try XCTUnwrap(mount.anchor.presentedViewController)
        mount.host.setContentHeight(360, owner: owner)
        mount.host.showTrust(trust)
        XCTAssertEqual(panel.preferredContentSize.height, 620)
        mount.host.setContentHeight(400, owner: owner)
        XCTAssertEqual(panel.preferredContentSize.height, 620)
        mount.host.finishTrust(trust)
        XCTAssertEqual(panel.preferredContentSize.height, 400)
        XCTAssertTrue(panel.children.first === content)
    }
    func testDesktopQuickConnectPassesTemporarySavePolicyToTheNativeOwner() throws {
        let mac = try DirectMacRecordV1.normalized(name: "Synthetic Save Policy", address: "save-policy.invalid")
        let files = DirectFilesSession(mac: mac); defer { files.close() }
        for requested in [false, true] {
            let view = VNCRemoteDesktopView(mac: mac, files: files, showMacs: {}, loginRetentionAllowed: requested,
                connectionEstablished: { false })
            XCTAssertEqual(view.makeCoordinator().saveMacRequested, requested)
        }
    }
    func testSavingMacAndLoginAreIndependentChoices() throws {
        var draft = DirectQuickConnectDraft(); draft.host = "example.local"; draft.saveMac = false
        let request = try XCTUnwrap(draft.request(in: []))
        XCTAssertFalse(request.saveMac)
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        XCTAssertTrue(library.macs.isEmpty, "Constructing and cancelling a request must not save a Mac")
        draft.saveMac = true
        let connected = try XCTUnwrap(draft.request(in: []))
        XCTAssertTrue(library.save(id: connected.mac.id, name: connected.mac.name, addresses: connected.mac.addresses))
        XCTAssertNil(DesktopCredentialStoreV1.read(connected.mac.id), "Saving a Mac must not manufacture a login")
        XCTAssertEqual(library.macs.map(\.id), [draft.id])
    }
    func testSaveWithoutConnectingPersistsUnreachableMacWithoutLoginOrTrust() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "macs.json")
        let library = DirectMacLibraryV1(url: url, removeLogin: { _ in XCTFail("Unexpected login removal") })
        let pro = DirectProAccess()
        var draft = DirectQuickConnectDraft()
        defer { VNCSessionPreferences.clear(draft.id) }
        draft.host = " OFFLINE.invalid "; draft.name = "Office Mini"
        draft.additionalAddresses = "backup.invalid\n192.0.2.12"
        draft.port = "5902"; draft.sshPort = "2222"; draft.saveMac = false
        draft.display = DirectDesktopDisplayDraft(macID: nil)
        draft.display?.selection = 0; draft.display?.virtualSize = 4
        XCTAssertFalse(try XCTUnwrap(draft.request(in: [])).saveMac)
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: pro), .saved)
        let reopened = DirectMacLibraryV1(url: url, removeLogin: { _ in })
        XCTAssertEqual(reopened.macs, [try XCTUnwrap(draft.record)])
        let mac = try XCTUnwrap(reopened.macs.first)
        XCTAssertEqual(mac.addresses, ["offline.invalid", "backup.invalid", "192.0.2.12"])
        XCTAssertFalse(mac.usesAutomaticName)
        XCTAssertEqual(draft.savedMac(in: reopened.macs)?.id, mac.id)
        XCTAssertNil(VNCSessionPreferences.customShortcuts(mac))
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac.id), 0)
        XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac.id), 4)
        XCTAssertNotEqual(VNCSessionPreferences.virtualDesktopSize(mac.id), 4, "A device size still requires a successful session")
        XCTAssertFalse(DirectMacConnections.shared.isActive(mac.id))
        XCTAssertNil(try TerminalSecretStore.read(mac.id, kind: DirectMacAccessStore.kind))
        XCTAssertNil(try TerminalSecretStore.hostKey(mac.id))
    }
    func testSaveWithoutConnectingKeepsAutomaticNameAndConnectionChoice() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for connection in DirectMacConnection.allCases {
            var draft = DirectQuickConnectDraft()
            defer { VNCSessionPreferences.clear(draft.id) }
            draft.host = "sleeping.invalid"; draft.connection = connection; draft.choseConnection = true
            draft.display = DirectDesktopDisplayDraft(macID: nil)
            draft.display?.selection = 3; draft.display?.virtualSize = 3
            let url = directory.appending(path: draft.id.uuidString)
            let library = DirectMacLibraryV1(url: url, removeLogin: { _ in })
            XCTAssertEqual(library.saveWithoutConnecting(draft, pro: DirectProAccess()), .saved)
            let saved = try XCTUnwrap(DirectMacLibraryV1(url: url, removeLogin: { _ in }).macs.first)
            XCTAssertTrue(saved.usesAutomaticName)
            XCTAssertEqual(saved.name, draft.host)
            XCTAssertEqual(saved.preferredConnection, connection)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(saved.id), connection == .desktop ? 3 : 2)
        }
    }
    func testSaveWithoutConnectingRechecksValidationAndNewlySyncedMacs() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        let pro = DirectProAccess()
        var draft = DirectQuickConnectDraft()
        defer { VNCSessionPreferences.clear(draft.id) }
        draft.host = "offline.invalid"; draft.sshPort = "65536"
        draft.display = DirectDesktopDisplayDraft(macID: nil); draft.display?.selection = 0
        guard case .failed = library.saveWithoutConnecting(draft, pro: pro) else { return XCTFail("Invalid port accepted") }
        XCTAssertTrue(library.macs.isEmpty)
        draft.sshPort = "22"
        let first = try DirectMacRecordV1.normalized(name: "First", addresses: ["other.invalid"])
        try library.applyCloud([first])
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: pro), .requiresPro)
        draft.additionalAddresses = "OTHER.invalid."
        let second = try DirectMacRecordV1.normalized(name: "Second", addresses: ["offline.invalid"])
        for synced in [[first], [first, second]] {
            try library.applyCloud(synced)
            guard case .failed = library.saveWithoutConnecting(draft, pro: pro) else { return XCTFail("Duplicated a saved Mac") }
            XCTAssertEqual(library.macs, synced)
        }
        XCTAssertEqual(VNCSessionPreferences.desktopSize(draft.id), 2)
    }
    func testQuickConnectRejectsEmbeddedPortsInPrimaryAndAdditionalAddresses() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "macs.json")
        let library = DirectMacLibraryV1(url: url, removeLogin: { _ in })
        let pro = DirectProAccess()
        var draft = DirectQuickConnectDraft()
        defer { VNCSessionPreferences.clear(draft.id) }
        for invalid in ["192.168.1.42:5901", "office.local:22", "[fd00::1]:5901", "fe80::1%en0:22", "fe80::1%"] {
            for primary in [true, false] {
                draft.host = primary ? invalid : "office.invalid"
                draft.additionalAddresses = primary ? "" : "backup.invalid\n\(invalid)"
                let issue = try XCTUnwrap(draft.addressIssue, invalid)
                XCTAssertTrue(issue.contains("Service Ports"))
                XCTAssertNil(draft.record)
                XCTAssertNil(draft.request(in: []))
                XCTAssertEqual(library.saveWithoutConnecting(draft, pro: pro), .failed(issue))
                XCTAssertTrue(library.macs.isEmpty)
            }
        }
        // A final numeric IPv6 component is part of the address, never an inferred port.
        draft.host = " fd00::1:5901 "
        draft.additionalAddresses = "fe80::a%en0\nfe80::b%3\n::ffff:192.0.2.1\n192.168.1.42\noffice.local"
        draft.port = "5902"; draft.sshPort = "2222"
        XCTAssertNil(draft.addressIssue)
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: pro), .saved)
        let saved = try XCTUnwrap(DirectMacLibraryV1.readFile(at: url)?.macs.first)
        XCTAssertEqual(saved.addresses, ["fd00::1:5901", "fe80::a%en0", "fe80::b%3", "::ffff:192.0.2.1", "192.168.1.42", "office.local"])
        XCTAssertEqual(saved.port, 5902)
        XCTAssertEqual(saved.sshPort, 2222)
    }
    func testQuickConnectInputRulesDoNotPreventReadingAnExistingLibrary() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let legacy = DirectMacRecordV1(id: UUID(), name: "Office", addresses: ["office.local:5901"])
        let snapshot = DirectMacLibraryV1.Snapshot(macs: [legacy])
        try JSONEncoder().encode(snapshot).write(to: url)
        XCTAssertEqual(try DirectMacLibraryV1.readFile(at: url)?.macs, [legacy])
    }
    func testFieldErrorsAndLibraryLimitRemainDistinctFromWriteFailures() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        XCTAssertFalse(library.save(id: nil, name: "Office", addresses: ["office.invalid"], port: 65536))
        XCTAssertTrue(try XCTUnwrap(library.failure).contains("1 to 65535"))
        let full = try (0..<64).map { try DirectMacRecordV1.normalized(name: "Mac \($0)", address: "mac-\($0).invalid") }
        try library.applyCloud(full)
        XCTAssertFalse(library.save(id: nil, name: "Office", address: "office.invalid"))
        XCTAssertEqual(library.failure, "You can save up to 64 Macs.")
        XCTAssertEqual(library.macs, full)
    }
    func testSaveWithoutConnectingAllowsRetryAfterWriteFailure() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        var draft = DirectQuickConnectDraft(); draft.host = "offline.invalid"
        defer { VNCSessionPreferences.clear(draft.id) }
        draft.display = DirectDesktopDisplayDraft(macID: nil); draft.display?.selection = 0
        try Data().write(to: directory)
        let expected = DirectRecoveryNotice.make(.saveFailed).message
        XCTAssertTrue(expected.contains("storage"))
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: DirectProAccess()), .failed(expected))
        XCTAssertNil(library.recovery, "Only the open Quick Connect draft can retry this save")
        XCTAssertTrue(library.macs.isEmpty)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(draft.id), 2)
        try FileManager.default.removeItem(at: directory)
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: DirectProAccess()), .saved)
        XCTAssertNil(library.failure)
        XCTAssertEqual(library.macs.map(\.id), [draft.id])
        XCTAssertEqual(VNCSessionPreferences.desktopSize(draft.id), 0)
    }
    func testFailedQuickSavesPreserveUnrelatedLibraryRecovery() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        let previous = DirectRecoveryNotice.make(.removeFailed)
        library.recovery = previous
        var draft = DirectQuickConnectDraft(); draft.host = "offline.invalid"
        let mac = try XCTUnwrap(draft.record)
        let pro = DirectProAccess()
        try Data().write(to: directory)
        XCTAssertEqual(library.saveWithoutConnecting(draft, pro: pro), .failed(DirectRecoveryNotice.make(.saveFailed).message))
        XCTAssertEqual(library.recovery, previous)
        XCTAssertFalse(library.saveQuickConnection(mac, connection: .terminal, pro: pro))
        XCTAssertEqual(library.recovery, previous)
        XCTAssertTrue(library.macs.isEmpty)
    }
    func testFailedSaveAfterConnectingDoesNotAdvertiseAClosedDraft() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        let mac = try DirectMacRecordV1.normalized(name: "Office", address: "office.invalid")
        defer { VNCSessionPreferences.clear(mac.id) }
        try Data().write(to: directory)
        XCTAssertFalse(library.saveQuickConnection(mac, connection: .desktop, pro: DirectProAccess()))
        XCTAssertNil(library.recovery, "The session owns the failure notice")
        XCTAssertTrue(library.macs.isEmpty)

        // The regular editor still needs storage guidance, even if it is later dismissed.
        XCTAssertFalse(library.save(id: nil, name: mac.name, address: mac.address))
        let message = try XCTUnwrap(library.failure)
        XCTAssertTrue(message.contains("storage"))
        XCTAssertFalse(message.contains("draft"))
    }
    func testQuickConnectionSaveRechecksCurrentLibraryAndExpiredTrial() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "QuickConnectAdmissionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now
        let trial = DirectProTrial(entitlement: .init(verified: true, matchingProduct: true, nonConsumable: true, revoked: false), originalPurchaseDate: start)
        var snapshot = DirectProSnapshot()
        let pro = DirectProAccess(defaults: defaults, now: { now }, readEntitlements: { snapshot })
        await pro.refresh()
        let library = DirectMacLibraryV1(url: directory.appending(path: "macs.json"), removeLogin: { _ in })
        let proposed = try DirectMacRecordV1.normalized(name: "Synthetic Quick Mac", addresses: ["quick.invalid"])
        defer { VNCSessionPreferences.clear(proposed.id) }
        let other = try DirectMacRecordV1.normalized(name: "Synthetic Synced Mac", addresses: ["synced.invalid"])
        XCTAssertTrue(pro.canAddMac(count: library.macs.count))
        try library.applyCloud([other]) // Arrived while the initial login/trust prompt was open.
        XCTAssertFalse(library.saveQuickConnection(proposed, connection: .terminal, pro: pro))
        XCTAssertEqual(library.macs.map(\.id), [other.id])
        snapshot.trial = trial; await pro.refresh()
        XCTAssertTrue(pro.canAddMac(count: library.macs.count))
        now = start.addingTimeInterval(DirectProTrial.duration)
        XCTAssertFalse(library.saveQuickConnection(proposed, connection: .terminal, pro: pro))
        XCTAssertEqual(library.macs.map(\.id), [other.id])
        snapshot.lifetime = true; await pro.refresh()
        XCTAssertTrue(library.saveQuickConnection(proposed, connection: .terminal, pro: pro))
        XCTAssertEqual(library.macs.last?.preferredConnection, .terminal)
        XCTAssertNil(VNCSessionPreferences.customShortcuts(try XCTUnwrap(library.macs.last)))
        XCTAssertNil(DesktopCredentialStoreV1.read(proposed.id))
    }
    func testNativeSheetReplacesContentWithoutAnotherPresentationAndRejectsOldHide() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let first = UIViewController(), second = UIViewController(), firstOwner = NSObject(), secondOwner = NSObject()
        mount.host.show(first, owner: firstOwner, cancel: {})
        try await eventually { mount.anchor.presentedViewController != nil }
        let sheet = try XCTUnwrap(mount.anchor.presentedViewController)
        mount.host.hide(firstOwner)
        mount.host.show(second, owner: secondOwner, cancel: {})
        await Task.yield(); await Task.yield()
        XCTAssertTrue(mount.anchor.presentedViewController === sheet)
        XCTAssertTrue(second.parent === sheet); XCTAssertNil(first.parent)
        mount.host.close(); try await eventually { mount.anchor.presentedViewController == nil }
    }
    func testInteractiveDismissalRejectsCancelledOwnerUpdatesAndStaleCallbacks() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let owner = NSObject(), content = UIViewController()
        var cancellations = 0
        mount.host.show(content, owner: owner, cancel: {
            cancellations += 1
            // Cancelling native/SwiftUI content can synchronously redraw it.
            mount.host.show(content, owner: owner, cancel: {})
        })
        try await eventually { content.parent != nil }
        let sheet = try XCTUnwrap(content.parent)
        let presentation = try XCTUnwrap(sheet.presentationController)
        let count = mount.anchor.presentations
        sheet.dismiss(animated: false)
        try await eventually { mount.anchor.presentedViewController == nil }
        mount.host.presentationControllerDidDismiss(presentation)
        await Task.yield(); await Task.yield()
        XCTAssertEqual(cancellations, 1)
        XCTAssertEqual(mount.anchor.presentations, count, "Cancel must not flash another sheet")
        XCTAssertFalse(mount.host.isVisible)
        mount.host.show(content, owner: owner, cancel: {})
        XCTAssertEqual(mount.anchor.presentations, count, "A late update from the dismissed login remains retired")
        let nextOwner = NSObject(), next = UIViewController()
        mount.host.show(next, owner: nextOwner, cancel: { cancellations += 1 })
        try await eventually { next.parent != nil }
        mount.host.presentationControllerDidDismiss(presentation)
        XCTAssertTrue(mount.host.isVisible, "The old sheet cannot dismiss a new login")
        XCTAssertEqual(cancellations, 1)
    }

    func testSheetDismissalLockFollowsTheCurrentOwnerAndPreservesTrustProtection() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let content = UIViewController(), owner = NSObject(), retired = NSObject(), trust = UIViewController()
        mount.host.show(content, owner: owner, cancel: {})
        try await eventually { content.parent != nil }
        let sheet = try XCTUnwrap(content.parent)
        XCTAssertFalse(sheet.isModalInPresentation)
        mount.host.setDismissalLocked(true, owner: owner)
        XCTAssertTrue(sheet.isModalInPresentation)
        mount.host.show(content, owner: owner, cancel: {})
        XCTAssertTrue(sheet.isModalInPresentation)
        mount.host.setDismissalLocked(false, owner: retired)
        XCTAssertTrue(sheet.isModalInPresentation)
        mount.host.showTrust(trust)
        mount.host.setDismissalLocked(false, owner: owner)
        XCTAssertTrue(sheet.isModalInPresentation)
        mount.host.finishTrust(trust)
        XCTAssertFalse(sheet.isModalInPresentation, "Returning to an idle form restores dismissal")
        mount.host.setDismissalLocked(true, owner: owner)
        mount.host.show(UIViewController(), owner: retired, cancel: {})
        XCTAssertFalse(sheet.isModalInPresentation, "An old connection cannot lock its replacement")
        mount.host.setDismissalLocked(true, owner: owner)
        XCTAssertFalse(sheet.isModalInPresentation)
        mount.host.close()
        try await eventually { mount.anchor.presentedViewController == nil }
    }
    func testTrustTemporarilyReplacesContentAndProgrammaticCloseDoesNotCancel() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let content = UIViewController(), owner = NSObject(), trust = UIViewController()
        var cancelled = false
        mount.host.show(content, owner: owner, cancel: { cancelled = true })
        try await eventually { content.parent != nil }
        let sheet = try XCTUnwrap(content.parent)
        mount.host.showTrust(trust)
        XCTAssertTrue(trust.parent === sheet); XCTAssertTrue(sheet.isModalInPresentation)
        // Progress updates cannot override the active fingerprint prompt.
        mount.host.show(content, owner: owner, cancel: { cancelled = true })
        XCTAssertTrue(trust.parent === sheet)
        mount.host.finishTrust(trust)
        XCTAssertTrue(content.parent === sheet); XCTAssertFalse(sheet.isModalInPresentation)
        mount.host.close(); try await eventually { mount.anchor.presentedViewController == nil }
        XCTAssertFalse(cancelled)
    }
    func testNativeDesktopSheetKeepsItsFieldsAndResignsKeyboardBeforeConnecting() throws {
        let mount = try PanelMount(); defer { mount.close() }
        let viewer = CompanionVNCViewer(); viewer.connectionPanelHost = mount.host; viewer.preventsLoginRetention = true
        viewer.loadViewIfNeeded(); viewer.view.frame = mount.window.bounds
        mount.anchor.addChild(viewer); mount.anchor.view.addSubview(viewer.view); viewer.didMove(toParent: mount.anchor)
        defer { viewer.stop(); viewer.willMove(toParent: nil); viewer.view.removeFromSuperview(); viewer.removeFromParent() }
        viewer.foregrounded()
        let username = try XCTUnwrap(viewer.value(forKey: "username") as? UITextField)
        let password = try XCTUnwrap(viewer.value(forKey: "password") as? UITextField)
        XCTAssertEqual(username.textContentType?.rawValue, "")
        XCTAssertEqual(password.textContentType?.rawValue, "")
        XCTAssertEqual(username.placeholder, "Username"); XCTAssertEqual(password.placeholder, "Password")
        let connect = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
        let fields = try XCTUnwrap(viewer.value(forKey: "loginFields") as? UIView)
        let footer = try XCTUnwrap(viewer.value(forKey: "loginActions") as? UIView)
        let scroll = try XCTUnwrap(viewer.value(forKey: "loginScroll") as? UIView)
        let attached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in password.window != nil }, object: nil)
        wait(for: [attached], timeout: 3)
        XCTAssertFalse(footer.isDescendant(of: scroll), "Login actions stay outside the scrolling fields")
        XCTAssertTrue((viewer.value(forKey: "saveLoginRow") as? UIView)?.isHidden == true)
        username.text = "synthetic"; password.text = "synthetic-only"
        XCTAssertTrue(password.becomeFirstResponder()); XCTAssertTrue(password.isFirstResponder)
        var attempts = 0
        viewer.connectHandler = { _, _, remember in
            attempts += 1; XCTAssertFalse(password.isFirstResponder); XCTAssertFalse(remember)
        }
        connect.sendActions(for: .touchUpInside)
        XCTAssertEqual(attempts, 1); XCTAssertTrue(fields.isHidden)
        viewer.showInvalidLogin()
        XCTAssertTrue(viewer.value(forKey: "password") as? UITextField === password)
        XCTAssertEqual(password.text, "synthetic-only"); XCTAssertFalse(fields.isHidden)
    }
    func testCredentialCaptionsKeepTheirHeightAndEditorAcrossFocusValueAndReveal() throws {
        let mount = try PanelMount(); defer { mount.close() }
        for title in ["Username", "Password"] {
            let field = UITextField(); field.isSecureTextEntry = title == "Password"
            let input = DirectCredentialInput(field: field, title: title)
            mount.anchor.view.addSubview(input); defer { input.removeFromSuperview() }
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                input.traitOverrides.preferredContentSizeCategory = category
                input.setNeedsLayout(); input.layoutIfNeeded()
                let size = input.intrinsicContentSize
                input.frame = CGRect(x: 10, y: 80, width: 210, height: size.height)
                field.text = ""; field.resignFirstResponder(); input.refresh(); input.layoutIfNeeded()
                XCTAssertTrue(input.caption.isHidden); XCTAssertEqual(field.placeholder, title)
                XCTAssertEqual(field.accessibilityLabel, title)
                XCTAssertFalse(input.caption.isAccessibilityElement)
                XCTAssertTrue(field.becomeFirstResponder()); input.layoutIfNeeded()
                XCTAssertFalse(input.caption.isHidden); XCTAssertNil(field.placeholder)
                XCTAssertEqual(input.intrinsicContentSize.height, size.height)
                let editorFrame = field.frame
                field.text = "synthetic-value"; field.sendActions(for: .editingChanged); input.layoutIfNeeded()
                field.isSecureTextEntry.toggle(); input.refresh(); input.layoutIfNeeded()
                XCTAssertTrue(field.isFirstResponder); XCTAssertEqual(field.text, "synthetic-value")
                XCTAssertEqual(field.frame, editorFrame); XCTAssertEqual(input.intrinsicContentSize.height, size.height)
                field.resignFirstResponder(); input.layoutIfNeeded()
                XCTAssertFalse(input.caption.isHidden, "A filled row keeps its label after focus leaves")
                XCTAssertEqual(field.frame, editorFrame)
                field.text = ""; input.refresh(); input.layoutIfNeeded()
                XCTAssertTrue(input.caption.isHidden); XCTAssertEqual(field.placeholder, title)
                XCTAssertEqual(input.intrinsicContentSize.height, size.height)
                XCTAssertGreaterThanOrEqual(field.frame.maxY, input.caption.frame.maxY)
                XCTAssertLessThanOrEqual(field.frame.maxY, input.bounds.maxY)
            }
        }
    }
    func testChangedDesktopIdentityOpensVerificationWithoutConnecting() throws {
        let mount = try PanelMount(); defer { mount.close() }
        let viewer = CompanionVNCViewer()
        viewer.connectionPanelHost = mount.host
        viewer.preventsAutomaticConnection = true
        viewer.loadViewIfNeeded(); viewer.view.frame = mount.window.bounds
        mount.anchor.addChild(viewer); mount.anchor.view.addSubview(viewer.view); viewer.didMove(toParent: mount.anchor)
        defer { viewer.stop(); viewer.willMove(toParent: nil); viewer.view.removeFromSuperview(); viewer.removeFromParent() }
        viewer.connectHandler = { _, _, _ in XCTFail("Identity recovery must open the guide") }
        viewer.showConnectionFailureStage(112)
        let verify = try XCTUnwrap(viewer.value(forKey: "connect") as? UIButton)
        let fields = try XCTUnwrap(viewer.value(forKey: "loginFields") as? UIView)
        XCTAssertEqual(verify.currentTitle, "How to Verify")
        XCTAssertTrue(verify.isEnabled)
        XCTAssertTrue(fields.isHidden)
        let attached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in verify.window != nil }, object: nil)
        wait(for: [attached], timeout: 3)
        verify.sendActions(for: .touchUpInside)
        let guide = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            mount.anchor.presentedViewController?.presentedViewController != nil
        }, object: nil)
        wait(for: [guide], timeout: 3)
    }
    func testGroupedRowKeepsItsEditorAndDraftAcrossNarrowWidthsAndLargeText() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let content = UIHostingController(rootView: DirectCredentialRow {
            DirectConnectionCredentialField(text: .constant("synthetic-password"), secure: false, identifier: "grouped-test-password") {}
        })
        mount.anchor.addChild(content); mount.anchor.view.addSubview(content.view); content.didMove(toParent: mount.anchor)
        func fields(_ view: UIView) -> [UITextField] {
            (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        content.view.frame = CGRect(x: 0, y: 80, width: 520, height: 130)
        try await eventually { fields(content.view).count == 1 }
        let editor = try XCTUnwrap(fields(content.view).first)
        XCTAssertTrue(editor.becomeFirstResponder())
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            content.traitOverrides.preferredContentSizeCategory = category
            for width in [CGFloat(520), 280, 210, 520] {
                content.view.frame.size.width = width
                content.view.setNeedsLayout(); content.view.layoutIfNeeded()
                await Task.yield()
                XCTAssertTrue(fields(content.view).first === editor)
                XCTAssertEqual(editor.text, "synthetic-password")
                XCTAssertTrue(editor.isFirstResponder)
                let frame = editor.convert(editor.bounds, to: content.view)
                XCTAssertGreaterThan(frame.width, 100)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, width + 1)
            }
        }
    }
    func testBookFormUsesInputPageAndKeepsContentOwnerAcrossRegionChanges() async throws {
        let mount = try PanelMount(); defer { mount.close() }
        let bounds = mount.window.bounds
        guard bounds.width >= 600 else { throw XCTSkip("Book form fixture needs two usable pages") }
        let division = CGRect(x: bounds.midX-10, y: 0, width: 20, height: bounds.height)
        mount.host.divisionForTesting = division
        let owner = NSObject(), form = UIViewController(), field = UITextField()
        form.view.addSubview(field)
        mount.host.show(form, owner: owner, cancel: {})
        try await eventually { mount.anchor.presentedViewController != nil }
        let panel = try XCTUnwrap(mount.anchor.presentedViewController)
        XCTAssertEqual(panel.preferredContentSize.width, min(560, bounds.maxX-division.maxX-32), accuracy: 1)
        if #available(iOS 27.0, *) {
            XCTAssertEqual(panel.sheetPresentationController?.preferredPlacement, .trailing)
            try await eventually { !panel.isBeingPresented }
            let frame = panel.view.convert(panel.view.bounds, to: mount.window)
            XCTAssertGreaterThanOrEqual(frame.minX, division.maxX-1, "The actual native form stays on its Book input page")
            XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX+1)
        }
        mount.host.divisionForTesting = .null; mount.host.geometryChanged()
        XCTAssertEqual(panel.preferredContentSize.width, 560)
        if #available(iOS 27.0, *) { XCTAssertEqual(panel.sheetPresentationController?.preferredPlacement, .center) }
        XCTAssertTrue(mount.anchor.presentedViewController === panel)
        XCTAssertTrue(form.parent === panel); XCTAssertTrue(field.superview === form.view)
        XCTAssertEqual(mount.anchor.presentations, 1)
    }
    private func eventually(_ predicate: () -> Bool) async throws {
        for _ in 0..<150 { if predicate() { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail("Native panel did not settle")
    }
}

private final class AvailableAuthenticationContext: LAContext, @unchecked Sendable {
    var kind: LABiometryType = .none
    var biometrics = true
    var deviceAuthentication = true
    override var biometryType: LABiometryType { kind }
    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
        policy == .deviceOwnerAuthenticationWithBiometrics ? biometrics : deviceAuthentication
    }
}

@MainActor private final class PanelPresentationAnchor: UIViewController {
    var presentations = 0
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        presentations += 1
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }
}

@MainActor private final class PanelMount {
    let window: UIWindow
    let anchor = PanelPresentationAnchor()
    let host = DirectConnectionPanelHost()
    private weak var previous: UIWindow?
    init() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        previous = scene.windows.first(where: \.isKeyWindow)
        window = UIWindow(windowScene: scene); window.rootViewController = anchor
        window.makeKeyAndVisible(); anchor.loadViewIfNeeded(); host.attach(anchor)
    }
    func close() { host.close(); window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
}
#endif
