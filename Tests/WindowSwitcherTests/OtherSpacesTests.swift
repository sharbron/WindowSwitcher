import XCTest
import Cocoa
@testable import WindowSwitcher

final class OtherSpacesTests: XCTestCase {
    // MARK: Space parsing

    func testHiddenSpacesExcludeEachDisplaysCurrentSpaceAndNonSwitchableTypes() {
        let displays: [[String: Any]] = [
            ["Current Space": ["ManagedSpaceID": 1],
             "Spaces": [["ManagedSpaceID": 1, "type": 0], ["ManagedSpaceID": 2, "type": 0],
                        ["ManagedSpaceID": 3, "type": 4], ["ManagedSpaceID": 4, "type": 2]]],
            ["Current Space": ["ManagedSpaceID": 7],
             "Spaces": [["ManagedSpaceID": 7, "type": 0], ["ManagedSpaceID": 8, "type": 0]]]
        ]
        XCTAssertEqual(SkyLight.hiddenSpaceIDs(inDisplays: displays), [2, 3, 8])
    }

    func testMalformedSpaceDataYieldsNothing() {
        XCTAssertEqual(SkyLight.hiddenSpaceIDs(inDisplays: [["Spaces": "garbage"]]), [])
        XCTAssertEqual(SkyLight.orderedInWindowIDs(onSpaces: []), [])
    }

    func testPrivateSpaceQueriesWorkOnThisSystem() {
        // The real symbols: if a macOS update removes them, this fails before users notice.
        XCTAssertNotNil(SkyLight.hiddenSpaceIDs())
        XCTAssertTrue(SkyLight.canFocusWindows)
    }

    // MARK: Enumeration

    func testOtherSpaceWindowsAreListedWhenEnabled() {
        withManager(includeOtherSpaces: true) { manager in
            manager.refreshWindows()
            XCTAssertEqual(Set(manager.windows.map(\.id)), [1, 2])
            XCTAssertEqual(manager.windows.first { $0.id == 2 }?.isOnOtherSpace, true)
        }
    }

    func testOtherSpaceWindowsAreHiddenWhenDisabled() {
        withManager(includeOtherSpaces: false) { manager in
            manager.refreshWindows()
            XCTAssertEqual(manager.windows.map(\.id), [1])
        }
    }

    func testAWindowListedOnScreenIsNotDuplicated() {
        withManager(includeOtherSpaces: true) { manager in
            var duplicate = manager.current[0]
            duplicate.isOnOtherSpace = true
            manager.otherSpace.append(duplicate)
            manager.refreshWindows()
            XCTAssertEqual(manager.windows.filter { $0.id == 1 }.count, 1)
            XCTAssertEqual(manager.windows.first { $0.id == 1 }?.isOnOtherSpace, false)
        }
    }

    func testOtherSpaceWindowsAreNeverLiveCaptured() {
        var other = reviewWindow(2)
        other.isOnOtherSpace = true
        let targets = CapturePriority.targets(in: [reviewWindow(1), other], visible: [1, 2], selectedIndex: 1)
        XCTAssertEqual(targets.map(\.id), [1])
    }

    func testOtherSpacesAreOnByDefault() {
        let suite = "OtherSpacesTests.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        PreferenceKeys.registerDefaults(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: PreferenceKeys.includeOtherSpaces))
    }

    private func withManager(includeOtherSpaces: Bool, _ body: (SpacesWindowManager) -> Void) {
        let suite = "OtherSpacesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(includeOtherSpaces, forKey: PreferenceKeys.includeOtherSpaces)
        body(SpacesWindowManager(userDefaults: defaults))
    }
}

private final class SpacesWindowManager: WindowManager {
    var current = [reviewWindow(1, title: "Here")]
    var otherSpace: [WindowInfo] = {
        var window = reviewWindow(2, title: "Elsewhere")
        window.isOnOtherSpace = true
        return [window]
    }()

    override func getWindowsViaCoreGraphics() -> [WindowInfo] { current }
    override func getOtherSpaceWindows() -> [WindowInfo] { otherSpace }
    override func foregroundApplicationPID() -> pid_t? { nil }
    override func getAccessibilityWindows(for app: NSRunningApplication) -> [AXUIElement]? { nil }
}
