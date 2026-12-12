import XCTest
@testable import WindowSwitcher

final class HealthPresentationTests: XCTestCase {
    func testOnlyTheMissingPermissionStatusOpensSettings() {
        XCTAssertTrue(HealthPresentation(.waitingForPermission).opensSettings)
        for health in [MonitorHealth.running, .restarted, .failed] {
            XCTAssertFalse(HealthPresentation(health).opensSettings)
        }
    }

    func testARestartIsShownAsRunning() {
        XCTAssertEqual(HealthPresentation(.restarted), HealthPresentation(.running))
    }

    @MainActor
    func testStatusLineIsClickableOnlyWhilePermissionIsMissing() {
        let delegate = AppDelegate()
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        delegate.updateStatusItem(item, for: HealthPresentation(.waitingForPermission))
        XCTAssertEqual(item.action, #selector(AppDelegate.openPermissionSettings))
        XCTAssertTrue(item.target === delegate)
        XCTAssertTrue(item.isEnabled)

        delegate.updateStatusItem(item, for: HealthPresentation(.running))
        XCTAssertNil(item.action)
        XCTAssertFalse(item.isEnabled)
    }

    func testPermissionNameMatchesTheMacOSVersion() {
        XCTAssertEqual(PermissionName.accessibility(macOSMajorVersion: 13), "Accessibility")
        XCTAssertEqual(PermissionName.accessibility(macOSMajorVersion: 26), "Accessibility")
        XCTAssertEqual(PermissionName.accessibility(macOSMajorVersion: 27), "Device Control and Data Access")
    }
}
