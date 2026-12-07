#if os(iOS)
import SwiftUI
import XCTest
@testable import Mac_Companion

@MainActor final class DesktopSizePreferenceTests: XCTestCase {
    func testDefaultMigrationExplicitMirrorAndPerMacIsolation() {
        let first = UUID(), second = UUID()
        defer { VNCSessionPreferences.clear(first); VNCSessionPreferences.clear(second) }
        XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 2)
        for choice in [0, 1, 2, 3, 4, 5] {
            VNCSessionPreferences.setDesktopSize(choice, mac: first)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(first), choice)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(second), 2)
        }
        VNCSessionPreferences.setDesktopSize(3, mac: first)
        for invalid in [-1, 6, Int.max] {
            VNCSessionPreferences.setDesktopSize(invalid, mac: first)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 3)
        }
        VNCSessionPreferences.clear(first)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 2)
        let key = "direct-session-" + first.uuidString.lowercased() + "-desktop-size"
        UserDefaults.standard.set(99, forKey: key)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 2)
        UserDefaults.standard.set("invalid", forKey: key)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 2)
    }

    func testNativeDisplaySettingsRenderAtPhoneAndAccessibilitySizesWithoutSavingDraft() throws {
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        VNCSessionPreferences.setDesktopSize(0, mac: id)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        for category in [DynamicTypeSize.large, .accessibility3] {
            let host = UIHostingController(rootView: Form {
                DirectDesktopDisplaySection(selection: .constant(2), virtualSize: .constant(2))
            }.environment(\.dynamicTypeSize, category))
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = host; window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertGreaterThan(host.view.bounds.width, 0)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(id), 0, "Rendering/editing a draft must not change saved preferences")
        }
    }

    func testMirrorDoesNotForgetVirtualSizeOrChangeTheLegacyDefault() {
        let id = UUID()
        defer { VNCSessionPreferences.clear(id) }
        UserDefaults.standard.set(3, forKey: VNCSessionPreferences.desktopSizeKey(id))
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(id), 3)
        VNCSessionPreferences.setDesktopSize(0, mac: id)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(id), 3)
        VNCSessionPreferences.setVirtualDesktopSize(1, mac: id)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(id), 0)
        XCTAssertEqual(DirectDesktopLaunchMode.mirror.preset(virtualSize: 1), 0)
        XCTAssertEqual(DirectDesktopLaunchMode.virtual.preset(virtualSize: VNCSessionPreferences.virtualDesktopSize(id)), 1)
        VNCSessionPreferences.setVirtualDesktopSize(nil, mac: id)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(id), 2)
    }

    func testWorkingSizeIsIndependentOfTheRequestedDeviceSize() {
        let first = UUID(), second = UUID()
        defer { VNCSessionPreferences.clear(first); VNCSessionPreferences.clear(second) }
        VNCSessionPreferences.setDesktopSize(5, mac: first)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(first), 0)
        VNCSessionPreferences.setVerifiedVirtualDesktopSize(3, mac: first)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(first), 5)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(first), 5)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(first), 3)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(second), 0)
        VNCSessionPreferences.clear(first)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(first), 0)
    }

    func testVerifiedDeviceGeometryUpdatesWhenThePresetStaysTheSame() {
        let mac = UUID()
        defer { VNCSessionPreferences.clear(mac) }
        VNCSessionPreferences.setVerifiedVirtualDesktopSize(5, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(mac), 5)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopPixels(mac), .zero)
        for height in [2376, 2528] {
            let pixels = CGSize(width: 1320, height: height)
            VNCSessionPreferences.setVerifiedVirtualDesktopSize(5, pixels: pixels, mac: mac)
            XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(mac), 5)
            XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopPixels(mac), pixels)
        }
    }

    func testVerifiedRotatedFixedGeometrySurvivesLocalRestore() throws {
        let mac = UUID()
        defer { VNCSessionPreferences.clear(mac) }
        let rotated = CGSize(width: 1600, height: 2560)
        VNCSessionPreferences.setVerifiedVirtualDesktopSize(2, pixels: rotated, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopPixels(mac), rotated)
        let archive = try JSONEncoder().encode(VNCSessionPreferences.LocalDesktopSizes(mac: mac))
        let restored = try JSONDecoder().decode(VNCSessionPreferences.LocalDesktopSizes.self, from: archive)
        XCTAssertTrue(restored.isValid)
        VNCSessionPreferences.setVerifiedVirtualDesktopSize(nil, mac: mac)
        restored.apply(to: mac)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopSize(mac), 2)
        XCTAssertEqual(VNCSessionPreferences.verifiedVirtualDesktopPixels(mac), rotated)
    }

    func testUnrelatedMacEditPreservesIndependentDisplaySizes() {
        let mac = UUID()
        defer { VNCSessionPreferences.clear(mac) }
        VNCSessionPreferences.setDesktopSize(3, mac: mac)
        VNCSessionPreferences.setVirtualDesktopSize(1, mac: mac)

        VNCSessionPreferences.saveEditedDesktopSize(3, virtualSize: 1, mac: mac)

        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 3)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(mac), 1)
        XCTAssertNil(VNCSessionPreferences.requestedDeviceDesktopSize(mac))
    }

    func testRejectedEditedDeviceSizePreservesBothSavedSizes() {
        let mac = UUID()
        defer { VNCSessionPreferences.clear(mac) }
        VNCSessionPreferences.setDesktopSize(3, mac: mac)
        VNCSessionPreferences.setVirtualDesktopSize(1, mac: mac)
        VNCSessionPreferences.saveEditedDesktopSize(5, virtualSize: 5, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac), 5)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 3)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(mac), 1)

        VNCSessionPreferences.finishRequestedDesktopSize(4, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac), 5)
        VNCSessionPreferences.finishRequestedDesktopSize(5, mac: mac)
        XCTAssertNil(VNCSessionPreferences.requestedDeviceDesktopSize(mac))
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 3)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(mac), 1)
    }

    func testShortcutVerificationPromotesEditedDeviceSizeAndPreservesMirror() {
        for defaultSize in [0, 3] {
            let mac = UUID()
            defer { VNCSessionPreferences.clear(mac) }
            VNCSessionPreferences.setDesktopSize(defaultSize, mac: mac)
            VNCSessionPreferences.saveEditedDesktopSize(defaultSize == 0 ? 0 : 4, virtualSize: 4, mac: mac)
            XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac), 4)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), defaultSize)

            VNCSessionPreferences.saveVerifiedDesktopSize(4, launchMode: .virtual, mac: mac)

            XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), defaultSize == 0 ? 0 : 4)
            XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(mac), 4)
            XCTAssertNil(VNCSessionPreferences.requestedDeviceDesktopSize(mac))
        }
    }
    func testChoosingRememberedDeviceSizeStagesTheChangeToTheDefault() {
        let mac = UUID()
        defer { VNCSessionPreferences.clear(mac) }
        VNCSessionPreferences.setDesktopSize(3, mac: mac)
        VNCSessionPreferences.saveVerifiedDesktopSize(4, launchMode: .virtual, mac: mac)
        VNCSessionPreferences.setVerifiedVirtualDesktopSize(4, pixels: CGSize(width: 2528, height: 1248), mac: mac)
        for _ in 0..<2 {
            VNCSessionPreferences.saveEditedDesktopSize(4, virtualSize: 4, mac: mac)
            XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 3)
            XCTAssertEqual(VNCSessionPreferences.requestedDeviceDesktopSize(mac), 4)
        }
        VNCSessionPreferences.finishRequestedDesktopSize(4, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 3)
        XCTAssertEqual(VNCSessionPreferences.virtualDesktopSize(mac), 4)

        VNCSessionPreferences.saveEditedDesktopSize(4, virtualSize: 4, mac: mac)
        VNCSessionPreferences.saveVerifiedDesktopSize(4, launchMode: .virtual, mac: mac)
        XCTAssertEqual(VNCSessionPreferences.desktopSize(mac), 4)
        XCTAssertNil(VNCSessionPreferences.requestedDeviceDesktopSize(mac))
    }
}
#endif
