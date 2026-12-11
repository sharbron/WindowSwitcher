import XCTest
import Cocoa
@testable import WindowSwitcher

/// Cmd+Tab with nothing to show, and recency history that outlives a restart.
@MainActor
final class SwitchAvailabilityTests: XCTestCase {
    // MARK: Cmd+Tab with no windows

    func testCmdTabPassesThroughToTheSystemWhenThereIsNothingToShow() async {
        let monitor = KeyboardMonitor()
        var opened = false
        monitor.onCmdTabPressed = { opened = true }
        monitor.hasSwitchableWindows = { false }

        let cmdTab = keyEvent(48)
        let passed = monitor.handleEvent(type: .keyDown, event: cmdTab)?.takeUnretainedValue()
        await drainKeyboardCallbacks()

        XCTAssertTrue(passed === cmdTab, "The system app switcher should receive it")
        XCTAssertFalse(opened)
        XCTAssertFalse(monitor.isShowingSwitcher, "Later keys must not be swallowed")
    }

    func testCmdTabIsConsumedWhenThereAreWindows() async {
        let monitor = KeyboardMonitor()
        var opened = false
        monitor.onCmdTabPressed = { opened = true }
        monitor.hasSwitchableWindows = { true }

        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(48)))
        await drainKeyboardCallbacks()

        XCTAssertTrue(opened)
        XCTAssertTrue(monitor.isShowingSwitcher)
    }

    func testAvailabilityIsOnlyAskedWhenOpening() async {
        let monitor = KeyboardMonitor()
        var asked = 0
        var advanced = false
        monitor.hasSwitchableWindows = { asked += 1; return true }
        monitor.onTabPressed = { advanced = true }

        _ = monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        monitor.hasSwitchableWindows = { asked += 1; return false }
        XCTAssertNil(monitor.handleEvent(type: .keyDown, event: keyEvent(48)), "An open switcher keeps its Tabs")
        await drainKeyboardCallbacks()

        XCTAssertEqual(asked, 1)
        XCTAssertTrue(advanced)
    }

    func testSwitchableWindowFilter() {
        let normal: [String: CGFloat] = ["Width": 800, "Height": 600]
        XCTAssertTrue(WindowManager.isSwitchable(layer: 0, bounds: normal))
        XCTAssertFalse(WindowManager.isSwitchable(layer: 25, bounds: normal), "Menu bar and overlays")
        XCTAssertFalse(WindowManager.isSwitchable(layer: 0, bounds: ["Width": 99, "Height": 600]))
        XCTAssertFalse(WindowManager.isSwitchable(layer: 0, bounds: [:]))
    }

    // MARK: History across restarts

    func testHistoryIsKeptWithinTheSameBoot() {
        withDefaults { defaults in
            record(7, defaults: defaults, bootTime: 1000)
            XCTAssertEqual(reload(defaults: defaults, bootTime: 1000.4), [7])
        }
    }

    func testHistoryFromAnEarlierBootIsDiscarded() {
        withDefaults { defaults in
            record(7, defaults: defaults, bootTime: 1000)
            XCTAssertEqual(reload(defaults: defaults, bootTime: 9000), [])
        }
    }

    func testUnstampedHistoryIsDiscarded() {
        withDefaults { defaults in
            defaults.set([UInt32(7)], forKey: "windowActivationOrder")
            XCTAssertEqual(reload(defaults: defaults, bootTime: 1000), [])
        }
    }

    func testBootEpochComparison() {
        XCTAssertTrue(HistoryEpoch.isCurrent(saved: 1000, current: 1000.5))
        XCTAssertFalse(HistoryEpoch.isCurrent(saved: 1000, current: 1002))
        XCTAssertFalse(HistoryEpoch.isCurrent(saved: nil, current: 1000))
        XCTAssertFalse(HistoryEpoch.isCurrent(saved: 1000, current: nil))
        XCTAssertNotNil(HistoryEpoch.currentBootTime())
    }

    private func record(_ id: CGWindowID, defaults: UserDefaults, bootTime: TimeInterval) {
        let manager = WindowManager(userDefaults: defaults, bootTime: bootTime)
        manager.recordWindowActivation(id)
        manager.flushActivationHistory()
    }

    /// Loads history as a fresh launch would, then reports what that launch kept.
    private func reload(defaults: UserDefaults, bootTime: TimeInterval) -> [UInt32]? {
        WindowManager(userDefaults: defaults, bootTime: bootTime).flushActivationHistory()
        return defaults.array(forKey: "windowActivationOrder") as? [UInt32]
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "SwitchAvailabilityTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("No defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }
}
