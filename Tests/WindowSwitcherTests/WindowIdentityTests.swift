import XCTest
import Cocoa
@testable import WindowSwitcher

final class WindowIdentityTests: XCTestCase {
    func testEnumerationRetainsIdentityAcrossTitleAndBoundsChanges() throws {
        let manager = IdentityWindowManager()
        manager.refreshWindows()
        let snapshot = try XCTUnwrap(manager.windows.first)
        XCTAssertEqual(snapshot.accessibilityElement, manager.first)

        manager.title = "Finished loading"
        manager.frame = CGRect(x: 900, y: 300, width: 600, height: 500)
        XCTAssertEqual(manager.prepareWindowForActivation(snapshot, in: .current), manager.first)
        XCTAssertEqual(manager.enumerations, 1, "A retained window must not be rematched by its old title")
    }

    func testRetainedIdentityDoesNotSwitchToAReplacementWithTheSameMetadata() throws {
        let manager = IdentityWindowManager()
        manager.refreshWindows()
        let snapshot = try XCTUnwrap(manager.windows.first)
        manager.elements = [manager.second]
        XCTAssertEqual(manager.prepareWindowForActivation(snapshot, in: .current), manager.first)
        XCTAssertEqual(manager.enumerations, 1, "Actions must target the original AX element, even if it is now invalid")
    }

    func testAmbiguousWindowsAreNotAssignedAnIdentity() {
        let manager = IdentityWindowManager()
        manager.elements = [manager.first, manager.second]
        manager.refreshWindows()
        XCTAssertNil(manager.windows.first?.accessibilityElement)
        XCTAssertNil(manager.prepareWindowForActivation(manager.windows[0], in: .current))
    }

    func testOneAXElementCannotBeAssignedToMultipleCGWindows() {
        let manager = IdentityWindowManager()
        manager.snapshot.append(manager.window(id: 2))
        manager.refreshWindows()
        XCTAssertEqual(manager.windows.count, 2)
        XCTAssertTrue(manager.windows.allSatisfy { $0.accessibilityElement == nil })
        XCTAssertEqual(manager.enumerations, 1, "Read the application's AX window list once per snapshot")
    }

    func testExactWindowIDResolvesWindowsThatMetadataCannot() {
        let manager = IdentityWindowManager()
        manager.elements = [manager.first, manager.second]
        manager.windowIDs = [manager.first: 9, manager.second: 1]
        manager.refreshWindows()
        XCTAssertEqual(manager.windows.first?.accessibilityElement, manager.second,
                       "Identical title and bounds are told apart by window ID")
    }

    func testWindowOnAnotherSpaceIsNeverGivenACurrentSpaceElement() {
        let manager = IdentityWindowManager()
        var other = manager.window(id: 1)
        other.isOnOtherSpace = true
        manager.snapshot = [other]
        manager.refreshWindows()
        XCTAssertNil(manager.windows.first?.accessibilityElement)
        XCTAssertEqual(manager.enumerations, 0)
    }

    func testUnavailableAccessibilityKeepsTheWindowsInTheList() {
        let manager = IdentityWindowManager()
        manager.elements = nil
        manager.refreshWindows()
        XCTAssertEqual(manager.windows.count, 1)
        XCTAssertNil(manager.windows.first?.accessibilityElement)
    }
}

private final class IdentityWindowManager: WindowManager {
    let first = AXUIElementCreateApplication(100_001)
    let second = AXUIElementCreateApplication(100_002)
    var elements: [AXUIElement]?
    var title = "Loading…"
    var frame = CGRect(x: 20, y: 40, width: 800, height: 600)
    var enumerations = 0
    var snapshot: [WindowInfo] = []

    init() {
        super.init(userDefaults: UserDefaults(suiteName: "WindowIdentityTests.\(UUID().uuidString)")!)
        elements = [first]
        snapshot = [window(id: 1)]
    }

    func window(id: CGWindowID) -> WindowInfo {
        WindowInfo(id: id, ownerPID: ProcessInfo.processInfo.processIdentifier, title: title, appName: "Browser",
                   bounds: frame, layer: 0, isOnScreen: true)
    }

    override func getWindowsViaCoreGraphics() -> [WindowInfo] { snapshot }
    override func foregroundApplicationPID() -> pid_t? { nil }
    override func getAccessibilityWindows(for app: NSRunningApplication) -> [AXUIElement]? {
        enumerations += 1
        return elements
    }
    var windowIDs: [AXUIElement: CGWindowID] = [:]
    override func axWindowID(_ element: AXUIElement) -> CGWindowID? { windowIDs[element] }
    override func axWindowTitle(_ window: AXUIElement) -> String? { title }
    override func axWindowFrame(_ window: AXUIElement) -> CGRect? { frame }
}
