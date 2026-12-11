import XCTest
import Cocoa
@testable import WindowSwitcher

final class FocusHistoryTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ActivationReliabilityTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: Recording the focused window

    func testFocusHistoryRecordsTheAccessibilityFocusedWindowNotTheFirstListed() {
        let manager = ReliabilityWindowManager(userDefaults: defaults)
        let front = reviewWindow(10, title: "Stale front", bounds: CGRect(x: 0, y: 0, width: 800, height: 600), pid: 50)
        let focused = reviewWindow(11, title: "Focused", bounds: CGRect(x: 900, y: 0, width: 800, height: 600), pid: 50)
        manager.cgWindows = [front, focused]
        manager.layout = FocusedWindowLayout(candidates: [candidate(front), candidate(focused)], focusedIndex: 1)

        manager.recordFocusedWindow(in: 50)

        XCTAssertEqual(manager.lastFocusedWindow?.id, 11)
    }

    func testFocusHistoryPrefersTheExactWindowID() {
        let manager = ReliabilityWindowManager(userDefaults: defaults)
        let first = reviewWindow(10, title: "Same", pid: 50)
        let second = reviewWindow(11, title: "Same", pid: 50)
        manager.cgWindows = [first, second]
        // Indistinguishable by title and bounds, so only the ID can say which is focused.
        manager.layout = FocusedWindowLayout(candidates: [candidate(first), candidate(second)],
                                             focusedIndex: 1, focusedWindowID: 11)

        manager.recordFocusedWindow(in: 50)

        XCTAssertEqual(manager.lastFocusedWindow?.id, 11)
    }

    func testFocusHistoryFallsBackToFrontmostWhenAccessibilityCannotAnswer() {
        let manager = ReliabilityWindowManager(userDefaults: defaults)
        manager.cgWindows = [reviewWindow(10, pid: 50), reviewWindow(11, pid: 50)]
        manager.layout = nil

        manager.recordFocusedWindow(in: 50)

        XCTAssertEqual(manager.lastFocusedWindow?.id, 10)
    }

    func testFocusedWindowIsNotGuessedAmongIndistinguishableWindows() {
        let twin = reviewWindow(10, title: "Same", pid: 50)
        let other = reviewWindow(11, title: "Same", pid: 50)
        let candidates = [candidate(twin), candidate(other)]
        XCTAssertNil(WindowMatcher.focusedWindow(in: [twin, other], candidates: candidates, focusedIndex: 1))
    }

    func testFocusedWindowMatchesAnAccessibilitySubtitle() {
        let mail = reviewWindow(10, title: "All Inboxes", pid: 50)
        let compose = reviewWindow(11, title: "New Message", bounds: CGRect(x: 900, y: 0, width: 600, height: 500), pid: 50)
        let candidates = [
            WindowMatcher.Candidate(bounds: compose.bounds, title: "New Message"),
            WindowMatcher.Candidate(bounds: mail.bounds, title: "All Inboxes – 12 messages")
        ]
        XCTAssertEqual(WindowMatcher.focusedWindow(in: [compose, mail], candidates: candidates, focusedIndex: 1)?.id, 10)
    }

    private func candidate(_ window: WindowInfo) -> WindowMatcher.Candidate {
        WindowMatcher.Candidate(bounds: window.bounds, title: window.title)
    }

    private func reviewWindow(_ id: CGWindowID, title: String = "Test",
                              bounds: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600),
                              pid: pid_t) -> WindowInfo {
        WindowInfo(id: id, ownerPID: pid, title: title, appName: "App", bounds: bounds,
                   layer: 0, isOnScreen: true, thumbnail: nil)
    }
}

private final class ReliabilityWindowManager: WindowManager {
    var cgWindows: [WindowInfo] = []
    var layout: FocusedWindowLayout?

    override func getWindowsViaCoreGraphics() -> [WindowInfo] { cgWindows }
    override func foregroundApplicationPID() -> pid_t? { 50 }
    override func focusedWindowLayout(for pid: pid_t) -> FocusedWindowLayout? { layout }
    override func captureInBackground(_ window: WindowInfo) {}
}
