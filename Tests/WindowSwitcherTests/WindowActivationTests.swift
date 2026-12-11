import XCTest
import Cocoa
@testable import WindowSwitcher

final class WindowActivationTests: XCTestCase {
    func testDelayedActivationIsVerifiedBeforeRecordingHistory() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        XCTAssertEqual(context.manager.attempts, [1])
        XCTAssertEqual(context.history, [])

        // The app has not yet come forward at the first check.
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [1, 1])
        XCTAssertEqual(context.history, [])

        context.manager.focused = true
        context.runNext()
        XCTAssertEqual(context.history, [1])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testAlreadyFocusedWindowNeedsNoRetry() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        context.manager.focused = true
        XCTAssertTrue(context.manager.activateWindow(context.window(2)))
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [2])
        XCTAssertEqual(context.history, [2])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testFailedFocusHasBoundedRetriesAndNeverEntersHistory() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        context.runNext()
        context.runNext()
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [1, 1, 1])
        XCTAssertTrue(context.callbacks.isEmpty)
        XCTAssertEqual(context.history, [])
    }

    func testNewSelectionInvalidatesOldRetry() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        XCTAssertTrue(context.manager.activateWindow(context.window(2)))
        context.runNext() // Stale verification of window 1.
        XCTAssertEqual(context.manager.attempts, [1, 2])
        context.manager.focused = true
        context.runNext()
        XCTAssertEqual(context.history, [2])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testCancellationPreventsRetryAndHistoryWrite() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        context.manager.cancelPendingActivation()
        context.manager.focused = true
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [1])
        XCTAssertEqual(context.history, [])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testAnotherAppTakingFocusStopsRetries() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        context.manager.foreground = 98765
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [1])
        XCTAssertEqual(context.history, [])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testUnmatchedSelectionAlsoCancelsPreviousActivation() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        context.manager.canResolveWindow = false
        XCTAssertTrue(context.manager.activateWindow(context.window(2)))
        context.runNext()
        XCTAssertEqual(context.manager.attempts, [1])
        XCTAssertEqual(context.history, [])
        XCTAssertTrue(context.callbacks.isEmpty)
    }

    func testUnmatchedWindowStillBringsItsAppForward() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        context.manager.canResolveWindow = false
        XCTAssertTrue(context.manager.activateWindow(context.window(1)), "Activation should count as started")
        XCTAssertEqual(context.manager.activatedApps, [ProcessInfo.processInfo.processIdentifier])
        XCTAssertTrue(context.manager.attempts.isEmpty, "No exact window to focus")
        XCTAssertTrue(context.callbacks.isEmpty, "Nothing to verify or record in history")
    }

    func testUnmatchedWindowIsFocusedByIDBeforeFallingBackToItsApp() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        context.manager.canResolveWindow = false
        context.manager.canFocusByID = true
        XCTAssertTrue(context.manager.activateWindow(context.window(4)))
        XCTAssertEqual(context.manager.focusedByID, [4])
        XCTAssertTrue(context.manager.activatedApps.isEmpty, "The exact window was raised; no app fallback")
    }

    func testWindowOnAnotherSpaceSkipsAccessibilityAndIsFocusedByID() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        context.manager.canFocusByID = true
        var window = context.window(5)
        window.isOnOtherSpace = true
        XCTAssertTrue(context.manager.activateWindow(window))
        XCTAssertEqual(context.manager.preparations, 0, "AX can't see other Spaces; a match there is a different window")
        XCTAssertEqual(context.manager.focusedByID, [5])
        XCTAssertTrue(context.manager.attempts.isEmpty)
    }

    func testWindowOnAnotherSpaceFallsBackToItsAppWhenFocusByIDFails() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        var window = context.window(6)
        window.isOnOtherSpace = true
        XCTAssertTrue(context.manager.activateWindow(window))
        XCTAssertEqual(context.manager.activatedApps, [ProcessInfo.processInfo.processIdentifier])
    }

    func testMatchedWindowIsFocusedRatherThanOnlyItsApp() {
        let context = ActivationContext()
        defer { context.cleanUp() }
        XCTAssertTrue(context.manager.activateWindow(context.window(1)))
        XCTAssertTrue(context.manager.activatedApps.isEmpty)
        XCTAssertEqual(context.manager.attempts, [1])
    }
}

private final class ActivationContext {
    let suite = "WindowActivationTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    var callbacks: [() -> Void] = []
    lazy var manager = ActivationWindowManager(
        userDefaults: defaults,
        activationRetrier: WindowActivationRetrier { [weak self] _, callback in self?.callbacks.append(callback) }
    )

    init() { defaults = UserDefaults(suiteName: suite)! }

    var history: [UInt32]? {
        manager.flushActivationHistory()
        return defaults.array(forKey: "windowActivationOrder") as? [UInt32]
    }

    func runNext() {
        guard !callbacks.isEmpty else { return XCTFail("Expected an activation verification") }
        callbacks.removeFirst()()
    }

    func window(_ id: CGWindowID) -> WindowInfo {
        WindowInfo(id: id, ownerPID: ProcessInfo.processInfo.processIdentifier, title: "Window \(id)",
                   appName: "Test", bounds: .zero, layer: 0, isOnScreen: true)
    }

    func cleanUp() {
        manager.cancelPendingActivation()
        manager.flushActivationHistory()
        defaults.removePersistentDomain(forName: suite)
    }
}

private final class ActivationWindowManager: WindowManager {
    var focused = false
    var foreground: pid_t? = 12345
    var attempts: [CGWindowID] = []
    var canResolveWindow = true
    var activatedApps: [pid_t] = []
    var focusedByID: [CGWindowID] = []
    var canFocusByID = false
    var preparations = 0

    override func focusWindowByID(_ window: WindowInfo) -> Bool {
        focusedByID.append(window.id)
        return canFocusByID
    }

    override func activateApplication(_ app: NSRunningApplication) { activatedApps.append(app.processIdentifier) }

    override func foregroundApplicationPID() -> pid_t? { foreground }
    override func prepareWindowForActivation(_ window: WindowInfo, in app: NSRunningApplication) -> AXUIElement? {
        preparations += 1
        return canResolveWindow ? AXUIElementCreateApplication(app.processIdentifier) : nil
    }
    override func focusWindow(_ axWindow: AXUIElement, for app: NSRunningApplication, window: WindowInfo) {
        attempts.append(window.id)
    }
    override func isWindowFocused(_ window: AXUIElement, in app: NSRunningApplication) -> Bool { focused }
}
