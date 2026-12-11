import XCTest
import Cocoa
@testable import WindowSwitcher

@MainActor
final class SwitcherFlowTests: XCTestCase {
    func testOpeningSwitcherCancelsPendingActivation() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.manager.activationCancellations, 1)
    }

    func testRepeatedQuickSwitchesAlternateBetweenWindows() async {
        let context = makeContext()
        defer { context.cleanUp() }
        for expectedID: CGWindowID in [2, 1, 2] {
            _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
            await drainKeyboardCallbacks()
            XCTAssertTrue(context.coordinator.isShowingSwitcher)
            XCTAssertEqual(context.coordinator.displayedWindows[context.coordinator.selectedIndex].id, expectedID)
            _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
            await drainKeyboardCallbacks()
            XCTAssertEqual(context.manager.activated.last, expectedID)
            XCTAssertFalse(context.coordinator.isShowingSwitcher)
        }
    }

    func testReverseOpeningShowsLastWindowAndSubsequentTabAdvances() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48, flags: [.maskCommand, .maskShift]))
        await drainKeyboardCallbacks()
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        XCTAssertEqual(context.coordinator.displayedWindows[context.coordinator.selectedIndex].id, 3)
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.coordinator.displayedWindows[context.coordinator.selectedIndex].id, 1)
    }

    func testASecondSessionQueuedBeforeTheFirstClosesStillCommits() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.manager.activated, [2, 1])
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
    }

    func testSearchRoutesThroughToTheActivatedWindow() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(0, text: "Th"))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.coordinator.searchQuery, "Th")
        XCTAssertEqual(context.coordinator.displayedWindows.map(\.id), [3])
        _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.manager.activated, [3])
    }

    func testPeriodicUpdatesReachDisplayedThumbnails() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        let first = NSImage(size: NSSize(width: 20, height: 20))
        let second = NSImage(size: NSSize(width: 30, height: 30))
        context.manager.publishImages?([2: first])
        XCTAssertIdentical(context.coordinator.displayedWindows.first { $0.id == 2 }?.thumbnail, first)
        context.manager.publishImages?([2: second])
        XCTAssertIdentical(context.coordinator.displayedWindows.first { $0.id == 2 }?.thumbnail, second)
        XCTAssertEqual(context.coordinator.selectedIndex, 1)
    }

    func testFailedCloseAndUnsavedPromptKeepTheWindowUntilItDisappears() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.coordinator.windows = context.manager.snapshot
        context.coordinator.isShowingSwitcher = true
        context.coordinator.selectedIndex = 2
        let window = context.manager.snapshot[0]
        context.coordinator.closeWindow(window)
        XCTAssertEqual(context.coordinator.windows.count, 3)
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertEqual(context.coordinator.windows.count, 3, "A save prompt leaves the window on screen")

        context.manager.visibleIDs = [2, 3]
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertEqual(context.coordinator.windows.map(\.id), [2, 3])
        XCTAssertEqual(context.coordinator.displayedWindows[context.coordinator.selectedIndex].id, 3)
    }

    func testMinimizeWaitsForConfirmationAndQueryFailureDoesNotRemoveAnything() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.coordinator.windows = [context.manager.snapshot[0]]
        context.coordinator.isShowingSwitcher = true
        context.manager.visibleIDs = nil
        context.coordinator.minimizeWindow(context.manager.snapshot[0])
        XCTAssertEqual(context.coordinator.windows.count, 1)
        context.manager.visibleIDs = [1]
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        context.manager.visibleIDs = []
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertTrue(context.coordinator.windows.isEmpty)
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
    }

    func testInitialSelectionHandlesMissingForegroundAndSingleWindow() {
        let windows = [reviewWindow(1), reviewWindow(2)]
        XCTAssertEqual(SwitcherCoordinator.initialSelection(in: windows, foregroundWindowID: nil, backwards: false), 0)
        XCTAssertEqual(SwitcherCoordinator.initialSelection(in: windows, foregroundWindowID: nil, backwards: true), 1)
        XCTAssertEqual(SwitcherCoordinator.initialSelection(in: [windows[0]], foregroundWindowID: 1, backwards: false), 0)
        XCTAssertEqual(SwitcherCoordinator.initialSelection(in: [], foregroundWindowID: 1, backwards: true), 0)
    }

    func testPersistentSearchAcceptsNumbersAfterCommandRelease() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(3, text: "f"))
        _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(19, flags: [], text: "2"))
        await drainKeyboardCallbacks()
        XCTAssertTrue(context.coordinator.isPersistentSearch)
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        XCTAssertEqual(context.coordinator.searchQuery, "2")
        XCTAssertEqual(context.coordinator.displayedWindows.map(\.id), [2])
        XCTAssertTrue(context.manager.activated.isEmpty)
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(36, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.manager.activated, [2])
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
    }

    func testPersistentSearchSupportsArrowNavigationAndEscape() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(3))
        _ = context.monitor.handleEvent(type: .flagsChanged, event: keyEvent(55, flags: []))
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(124, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertEqual(context.coordinator.selectedIndex, 2)
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(53, flags: []))
        await drainKeyboardCallbacks()
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
        XCTAssertTrue(context.manager.activated.isEmpty)
    }

    func testMinimizedWindowsAreOptionalAndKeepTheirState() {
        let context = makeContext()
        defer { context.cleanUp() }
        var minimized = reviewWindow(4)
        minimized.isMinimized = true
        context.manager.minimizedSnapshot = [minimized]
        context.manager.refreshWindows()
        XCTAssertFalse(context.manager.windows.contains { $0.id == 4 })
        context.defaults.set(true, forKey: PreferenceKeys.includeMinimizedWindows)
        context.manager.refreshWindows()
        XCTAssertTrue(context.manager.windows.first { $0.id == 4 }?.isMinimized == true)
    }

    func testMinimizeKeepsACardWhenMinimizedWindowsAreIncluded() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.defaults.set(true, forKey: PreferenceKeys.includeMinimizedWindows)
        context.coordinator.windows = context.manager.snapshot
        context.coordinator.isShowingSwitcher = true
        var minimized = context.manager.snapshot[0]
        minimized.isMinimized = true
        context.manager.minimizedSnapshot = [minimized]
        context.manager.visibleIDs = [2, 3]
        context.coordinator.minimizeWindow(context.manager.snapshot[0])
        XCTAssertEqual(context.coordinator.windows.count, 3)
        XCTAssertTrue(context.coordinator.windows[0].isMinimized)
    }

    func testFailedCloseOfMinimizedWindowRetainsCardUntilConfirmedClosed() {
        let context = makeContext()
        defer { context.cleanUp() }
        var minimized = reviewWindow(4)
        minimized.isMinimized = true
        context.coordinator.windows = [minimized]
        context.coordinator.isShowingSwitcher = true
        context.manager.windowExists = true
        context.coordinator.closeWindow(minimized)
        XCTAssertEqual(context.coordinator.windows.count, 1)
        context.manager.windowExists = nil
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertEqual(context.coordinator.windows.count, 1)
        context.manager.windowExists = false
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
        XCTAssertTrue(context.coordinator.windows.isEmpty)
    }

    func testMinimizeWaitsForDelayedAXStateAndKeepsTheLastCard() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.defaults.set(true, forKey: PreferenceKeys.includeMinimizedWindows)
        let window = context.manager.snapshot[0]
        context.coordinator.windows = [window]
        context.coordinator.isShowingSwitcher = true
        context.manager.visibleIDs = []
        context.manager.windowExists = nil
        context.coordinator.minimizeWindow(window)
        XCTAssertEqual(context.coordinator.windows.map(\.id), [window.id])
        XCTAssertTrue(context.coordinator.isShowingSwitcher)

        context.manager.windowExists = true
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertEqual(context.coordinator.windows.count, 1)
        var minimized = window
        minimized.isMinimized = true
        context.manager.minimizedSnapshot = [minimized]
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertTrue(context.coordinator.windows.first?.isMinimized == true)
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
    }

    func testWindowClosedWhileMinimizationIsPendingIsEventuallyRemoved() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.defaults.set(true, forKey: PreferenceKeys.includeMinimizedWindows)
        context.coordinator.windows = [context.manager.snapshot[0]]
        context.coordinator.isShowingSwitcher = true
        context.manager.visibleIDs = []
        context.manager.windowExists = nil
        context.coordinator.minimizeWindow(context.manager.snapshot[0])
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        context.manager.windowExists = false
        context.coordinator.reconcilePendingWindowActions()
        XCTAssertTrue(context.coordinator.windows.isEmpty)
        XCTAssertFalse(context.coordinator.isShowingSwitcher)
    }

    func testExternalFocusChangesAffectTheNextSwitch() {
        let context = makeContext()
        defer { context.cleanUp() }
        for pid: pid_t in [3, 2, 1] {
            context.manager.foreground = pid
            context.manager.recordFocusedWindow(in: pid)
        }
        context.manager.refreshWindows()
        XCTAssertEqual(context.manager.windows.map(\.id), [1, 2, 3])
        context.manager.recordFocusedWindow(in: 3) // A background notification must not reorder recency.
        context.manager.refreshWindows()
        XCTAssertEqual(context.manager.windows.map(\.id), [1, 2, 3])
    }

    func testOnlyVisibleUnminimizedCardsAreSentToCapture() {
        let context = makeContext()
        defer { context.cleanUp() }
        context.coordinator.windows = context.manager.snapshot
        context.coordinator.windows[2].isMinimized = true
        context.coordinator.isShowingSwitcher = true
        context.coordinator.updateVisibleWindows([2, 3])
        XCTAssertEqual(context.manager.captureIDs, [2])
        context.coordinator.updateVisibleWindows([1])
        XCTAssertEqual(context.manager.captureIDs, [1])
    }

    func testViewportReportsCardsWhenReopened() async {
        let context = makeContext()
        defer { context.cleanUp() }
        for _ in 0..<2 {
            let reported = expectation(description: "Visible cards reported for this opening")
            var fulfilled = false
            context.manager.onCaptureTargets = { ids in
                if !ids.isEmpty && !fulfilled { fulfilled = true; reported.fulfill() }
            }
            _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
            await fulfillment(of: [reported], timeout: 2)
            context.monitor.onEscapePressed?()
        }
    }

    func testOpeningCapturesImmediatelyWithTheSelectionFirst() async {
        let context = makeContext()
        defer { context.cleanUp() }
        var firstTargets: [CGWindowID]?
        context.manager.onCaptureTargets = { ids in
            if firstTargets == nil, !ids.isEmpty { firstTargets = ids }
        }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        // Before SwiftUI has reported a viewport, the selected window (2) leads the targets.
        XCTAssertEqual(firstTargets?.first, 2)
        XCTAssertEqual(Set(firstTargets ?? []), [1, 2, 3])
    }

    func testCaptureTargetsRadiateFromTheSelection() {
        let shown = (1...5).map { reviewWindow(CGWindowID($0)) }
        let targets = CapturePriority.targets(in: shown, visible: [1, 2, 3, 4], selectedIndex: 2)
        XCTAssertEqual(targets.map(\.id), [3, 2, 4, 1])
        // Three 228pt cards fill a 600pt panel; one more covers a partly visible edge.
        let estimate = CapturePriority.likelyVisible(shown, around: 0, cardsAcross: 600 / 228)
        XCTAssertEqual(estimate, [1, 2, 3, 4])
    }

    func testReplacingAndClearingSearchPreservesThePanelAndResetsSelection() async {
        let context = makeContext()
        defer { context.cleanUp() }
        _ = context.monitor.handleEvent(type: .keyDown, event: keyEvent(48))
        await drainKeyboardCallbacks()
        let panel = NSApp.windows.first { $0 is SwitcherWindow && $0.isVisible }
        let originalSize = panel?.frame.size
        context.coordinator.replaceSearchQuery("Budget-2026.xlsx")
        XCTAssertTrue(context.coordinator.displayedWindows.isEmpty)
        XCTAssertTrue(context.coordinator.isShowingSwitcher)
        XCTAssertEqual(panel?.frame.size, originalSize)
        context.coordinator.replaceSearchQuery("Third")
        XCTAssertEqual(context.coordinator.displayedWindows.map(\.id), [3])
        context.coordinator.replaceSearchQuery("")
        XCTAssertEqual(context.coordinator.displayedWindows.count, 3)
        XCTAssertEqual(context.coordinator.selectedIndex, 0)
        XCTAssertEqual(panel?.frame.size, originalSize)
    }

    private func makeContext() -> FlowContext {
        _ = NSApplication.shared
        return FlowContext()
    }
}

@MainActor
private final class FlowContext {
    let suite = "SwitcherFlowTests.\(UUID().uuidString)"
    let monitor = KeyboardMonitor()
    let manager: FlowWindowManager
    let coordinator: SwitcherCoordinator
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suite)!
        manager = FlowWindowManager(userDefaults: defaults)
        coordinator = SwitcherCoordinator(userDefaults: defaults, windowManager: manager, keyboardMonitor: monitor)
    }

    func cleanUp() {
        monitor.onEscapePressed?()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}

private final class FlowWindowManager: WindowManager {
    var activationCancellations = 0
    override func cancelPendingActivation() { activationCancellations += 1 }
    var snapshot = [reviewWindow(1, title: "First"), reviewWindow(2, title: "Second"), reviewWindow(3, title: "Third")]
    var foreground: pid_t? = 1
    var visibleIDs: Set<CGWindowID>? = [1, 2, 3]
    var activated: [CGWindowID] = []
    var publishImages: (([CGWindowID: NSImage]) -> Void)?
    var minimizedSnapshot: [WindowInfo] = []
    var windowExists: Bool? = true
    var captureIDs: [CGWindowID] = []
    var onCaptureTargets: (([CGWindowID]) -> Void)?

    override func getWindowsViaCoreGraphics() -> [WindowInfo] { snapshot }
    override func foregroundApplicationPID() -> pid_t? { foreground }
    override func focusedWindowLayout(for pid: pid_t) -> FocusedWindowLayout? { nil }
    override func onScreenWindowIDs() -> Set<CGWindowID>? { visibleIDs }
    override func minimizedWindows(excluding onScreen: [WindowInfo]) -> [WindowInfo] { minimizedSnapshot }
    override func minimizedVersion(of window: WindowInfo) -> WindowInfo? { minimizedSnapshot.first { $0.id == window.id } }
    override func accessibilityWindowExists(_ window: WindowInfo) -> Bool? { windowExists }
    override func updateCaptureWindows(_ windows: [WindowInfo]) {
        captureIDs = windows.map(\.id)
        onCaptureTargets?(captureIDs)
    }
    override func closeWindow(_ window: WindowInfo) {}
    override func minimizeWindow(_ window: WindowInfo) {}
    override func getAppIconForWindow(_ window: WindowInfo) -> NSImage? { nil }
    override func activateWindow(_ window: WindowInfo) -> Bool {
        activated.append(window.id)
        foreground = window.ownerPID
        recordWindowActivation(window.id)
        return true
    }
    override func startCacheRefresh(onUpdate: @escaping ([CGWindowID: NSImage]) -> Void) { publishImages = onUpdate }
    override func stopCacheRefresh() { publishImages = nil }
}
