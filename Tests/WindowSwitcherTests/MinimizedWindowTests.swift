import XCTest
import Cocoa
@testable import WindowSwitcher

final class MinimizedWindowTests: XCTestCase {
    func testSyntheticIdentitiesSurviveReorderingAndAreNotReused() {
        let catalog = MinimizedWindowCatalog()
        let first = minimized(pid: 101)
        let second = minimized(pid: 102)
        let initial = catalog.identifiedWindows([first, second], cgWindows: [], onScreenIDs: [])
        let reordered = catalog.identifiedWindows([second, first], cgWindows: [], onScreenIDs: [])
        XCTAssertEqual(reordered.map(\.id), initial.reversed().map(\.id))
        let replacement = catalog.identifiedWindows([minimized(pid: 103)], cgWindows: [], onScreenIDs: [])
        XCTAssertFalse(initial.map(\.id).contains(replacement[0].id))
    }

    func testSyntheticIdentityCannotCollideWithARealWindow() {
        let catalog = MinimizedWindowCatalog()
        let result = catalog.identifiedWindows([minimized(pid: 101)], cgWindows: [], onScreenIDs: [CGWindowID.max])
        XCTAssertNotEqual(result[0].id, CGWindowID.max)
    }

    func testOnlyInventedIdentitiesAreReportedAsSynthetic() {
        let catalog = MinimizedWindowCatalog()
        let listed = WindowInfo(id: 5000, ownerPID: 101, title: "Test", appName: "App 101",
                                bounds: CGRect(x: 0, y: 0, width: 800, height: 600), layer: 0, isOnScreen: false)
        let result = catalog.identifiedWindows(
            [minimized(pid: 101), minimized(pid: 102)], cgWindows: [listed], onScreenIDs: []
        )
        XCTAssertEqual(result[0].id, listed.id)
        XCTAssertFalse(catalog.isSyntheticID(result[0].id))
        XCTAssertTrue(catalog.isSyntheticID(result[1].id))
    }

    func testOnScreenWindowWithIdenticalTitleAndBoundsDoesNotHideMinimizedWindow() {
        let catalog = MinimizedWindowCatalog()
        var visible = minimized(pid: 101)
        visible.isMinimized = false
        let result = catalog.identifiedWindows([minimized(pid: 101)], cgWindows: [visible], onScreenIDs: [visible.id])
        XCTAssertEqual(result.count, 1)
        XCTAssertNotEqual(result[0].id, visible.id)
    }

    func testRestorationPrecedesActivationAndFailureAborts() {
        let manager = RestoringWindowManager()
        let window = minimized(pid: ProcessInfo.processInfo.processIdentifier)
        manager.restoreSucceeds = false
        XCTAssertNil(manager.prepareWindowForActivation(window, in: .current))
        XCTAssertEqual(manager.restorations, 1)
        manager.restoreSucceeds = true
        XCTAssertNotNil(manager.prepareWindowForActivation(window, in: .current))
        XCTAssertEqual(manager.restorations, 2)
        var normal = window
        normal.isMinimized = false
        XCTAssertNotNil(manager.prepareWindowForActivation(normal, in: .current))
        XCTAssertEqual(manager.restorations, 2)
    }

    private func minimized(pid: pid_t) -> WindowInfo {
        var window = reviewWindow(CGWindowID(pid))
        window.isMinimized = true
        window.accessibilityElement = AXUIElementCreateApplication(pid)
        return window
    }
}

private final class RestoringWindowManager: WindowManager {
    var restoreSucceeds = false
    var restorations = 0
    override func restoreWindow(_ element: AXUIElement) -> Bool {
        restorations += 1
        return restoreSucceeds
    }
}
