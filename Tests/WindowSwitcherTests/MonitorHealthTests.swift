import XCTest
@testable import WindowSwitcher

/// A monitor whose tap is simulated, so health decisions can be tested without Accessibility.
private final class FakeTapMonitor: KeyboardMonitor {
    var tapExists = false
    var tapEnabled = false
    var startSucceeds = true
    private(set) var startCount = 0
    private(set) var stopCount = 0

    override var isMonitoring: Bool { tapExists }
    override var isTapEnabled: Bool { tapExists && tapEnabled }

    override func startMonitoring() -> Bool {
        if tapExists { return true }
        startCount += 1
        guard startSucceeds else { return false }
        tapExists = true
        tapEnabled = true
        return true
    }

    override func stopMonitoring() {
        stopCount += 1
        tapExists = false
        tapEnabled = false
    }
}

final class MonitorHealthTests: XCTestCase {
    private var monitor: FakeTapMonitor!

    override func setUp() {
        super.setUp()
        monitor = FakeTapMonitor()
    }

    func testWithoutPermissionNoTapIsAttempted() {
        XCTAssertEqual(monitor.checkHealth(isTrusted: false), .waitingForPermission)
        XCTAssertEqual(monitor.startCount, 0)
    }

    func testGrantedPermissionStartsTheTap() {
        XCTAssertEqual(monitor.checkHealth(isTrusted: false), .waitingForPermission)
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .running)
        XCTAssertEqual(monitor.startCount, 1)
        XCTAssertEqual(monitor.stopCount, 0, "A first start is not a restart")
    }

    func testHealthyTapIsLeftAlone() {
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .running)
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .running)
        XCTAssertEqual(monitor.startCount, 1)
        XCTAssertEqual(monitor.stopCount, 0)
    }

    func testDisabledTapIsRecreated() {
        _ = monitor.checkHealth(isTrusted: true)
        monitor.tapEnabled = false

        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .restarted)
        XCTAssertEqual(monitor.stopCount, 1)
        XCTAssertEqual(monitor.startCount, 2)
        XCTAssertTrue(monitor.isTapEnabled)
    }

    /// A tap that outlived a revocation reports itself enabled but never receives events.
    func testTapIsRecreatedWhenPermissionReturns() {
        _ = monitor.checkHealth(isTrusted: true)

        XCTAssertEqual(monitor.checkHealth(isTrusted: false), .waitingForPermission)
        XCTAssertEqual(monitor.stopCount, 0, "Nothing can be recreated until trust returns")
        XCTAssertTrue(monitor.isTapEnabled, "The stale tap still claims to be enabled")

        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .restarted)
        XCTAssertEqual(monitor.stopCount, 1)
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .running, "Recreated only once")
    }

    func testRecreatingAbandonsAnOpenSession() {
        _ = monitor.checkHealth(isTrusted: true)
        monitor.isShowingSwitcher = true
        monitor.tapEnabled = false

        _ = monitor.checkHealth(isTrusted: true)

        XCTAssertFalse(monitor.isShowingSwitcher)
    }

    func testFailedStartIsReportedAndRetried() {
        monitor.startSucceeds = false
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .failed)

        monitor.startSucceeds = true
        XCTAssertEqual(monitor.checkHealth(isTrusted: true), .running)
        XCTAssertEqual(monitor.startCount, 2)
    }

    func testCoordinatorHidesSwitcherWhenTapIsRecreated() {
        let coordinator = SwitcherCoordinator(keyboardMonitor: monitor)
        XCTAssertEqual(coordinator.checkMonitorHealth(isTrusted: true), .running)
        coordinator.isShowingSwitcher = true
        monitor.tapEnabled = false

        XCTAssertEqual(coordinator.checkMonitorHealth(isTrusted: true), .restarted)
        XCTAssertFalse(coordinator.isShowingSwitcher, "Its Cmd release went to the dead tap")
    }

    func testManualRestartAlwaysRecreatesTheTap() {
        let coordinator = SwitcherCoordinator(keyboardMonitor: monitor)
        _ = coordinator.checkMonitorHealth(isTrusted: true)

        XCTAssertEqual(coordinator.restartMonitoring(isTrusted: true), .running)
        XCTAssertEqual(monitor.stopCount, 1)
        XCTAssertEqual(monitor.startCount, 2)
    }
}

final class EventTapThreadTests: XCTestCase {
    func testWorkRunsOnTheTapThreadAndIsWaitedFor() {
        var ranOn: Thread?
        EventTapThread.shared.performAndWait { ranOn = Thread.current }
        XCTAssertTrue(ranOn === EventTapThread.shared)
        XCTAssertFalse(Thread.isMainThread && ranOn === Thread.main)
    }

    func testRunLoopStaysAliveBetweenUses() {
        for _ in 0..<3 {
            let expectation = expectation(description: "block ran")
            CFRunLoopPerformBlock(EventTapThread.shared.runLoop, CFRunLoopMode.defaultMode.rawValue) {
                expectation.fulfill()
            }
            CFRunLoopWakeUp(EventTapThread.shared.runLoop)
            wait(for: [expectation], timeout: 1)
        }
    }

    func testPerformAndWaitRunsInlineOnTheTapThread() {
        var nested = false
        EventTapThread.shared.performAndWait {
            EventTapThread.shared.performAndWait { nested = true }
        }
        XCTAssertTrue(nested, "A nested call must not deadlock waiting on its own thread")
    }

    func testRealMonitorStopIsSafeToRepeat() {
        let monitor = KeyboardMonitor()
        monitor.startMonitoring() // Fails without Accessibility; either way stop must be safe.
        monitor.stopMonitoring()
        monitor.stopMonitoring()
        XCTAssertFalse(monitor.isMonitoring)
    }
}
