import XCTest
import Cocoa
@testable import WindowSwitcher

final class WindowMatchingTests: XCTestCase {
    private let bounds = CGRect(x: 20, y: 40, width: 800, height: 600)

    func testStackedWindowsAreDisambiguatedByTitle() {
        let candidates = [candidate("Other"), candidate("Target")]
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window("Target"), in: candidates), 1)
    }

    func testIndistinguishableStackedWindowsAreRejected() {
        XCTAssertNil(WindowMatcher.matchingIndex(for: window("Target"), in: [candidate("Target"), candidate("Target")]))
        XCTAssertNil(WindowMatcher.matchingIndex(for: window(""), in: [candidate(""), candidate("")]))
    }

    func testDuplicateTitlesCanBeDisambiguatedByBounds() {
        let other = WindowMatcher.Candidate(bounds: CGRect(x: 900, y: 40, width: 800, height: 600), title: "Target")
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window("Target"), in: [other, candidate("Target")]), 1)
    }

    func testMovedWindowUsesUniqueTitleInsteadOfAnotherWindowsOldBounds() {
        let moved = WindowMatcher.Candidate(bounds: CGRect(x: 900, y: 40, width: 800, height: 600), title: "Target")
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window("Target"), in: [candidate("Other"), moved]), 1)
    }

    func testConflictingTitleDoesNotCloseAReplacementWindow() {
        XCTAssertNil(WindowMatcher.matchingIndex(for: window("Target"), in: [candidate("Other")]))
    }

    func testUntitledWindowStillMatchesUniqueBounds() {
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window(""), in: [candidate("Target")]), 0)
    }

    func testDuplicateTitlesWithoutMatchingBoundsAreRejected() {
        let moved = WindowMatcher.Candidate(bounds: .zero, title: "Target")
        XCTAssertNil(WindowMatcher.matchingIndex(for: window("Target"), in: [moved, moved]))
    }

    func testAccessibilitySubtitleStillMatchesUniqueBounds() {
        // Mail: CG reports "All Inboxes", AX reports the title plus its subtitle.
        let mail = candidate("All Inboxes – 12 messages")
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window("All Inboxes"), in: [mail]), 0)
    }

    func testSubtitledWindowIsPickedFromStackedWindowsByTitle() {
        let candidates = [candidate("New Message"), candidate("All Inboxes – 12 messages")]
        XCTAssertEqual(WindowMatcher.matchingIndex(for: window("All Inboxes"), in: candidates), 1)
    }

    func testTwoSubtitledVariantsAtTheSameBoundsAreRejected() {
        let candidates = [candidate("Inbox – Work"), candidate("Inbox – Home")]
        XCTAssertNil(WindowMatcher.matchingIndex(for: window("Inbox"), in: candidates))
    }

    func testSubtitleWithoutMatchingBoundsIsNotEnough() {
        let moved = WindowMatcher.Candidate(bounds: .zero, title: "All Inboxes – 12 messages")
        XCTAssertNil(WindowMatcher.matchingIndex(for: window("All Inboxes"), in: [moved]))
    }

    func testTitleCompatibility() {
        XCTAssertTrue(WindowMatcher.titlesAreCompatible("Inbox", "Inbox — 3 messages"))
        XCTAssertTrue(WindowMatcher.titlesAreCompatible("Inbox - 3 messages", "Inbox"))
        XCTAssertTrue(WindowMatcher.titlesAreCompatible("", "Anything"))
        XCTAssertFalse(WindowMatcher.titlesAreCompatible("Notes", "Notes 2"))
        XCTAssertFalse(WindowMatcher.titlesAreCompatible("Target", "Other"))
    }

    private func candidate(_ title: String) -> WindowMatcher.Candidate {
        WindowMatcher.Candidate(bounds: bounds, title: title)
    }

    private func window(_ title: String) -> WindowInfo {
        reviewWindow(1, title: title, bounds: bounds)
    }
}

func reviewWindow(_ id: CGWindowID, title: String = "Test", bounds: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600)) -> WindowInfo {
    WindowInfo(id: id, ownerPID: pid_t(id), title: title, appName: "App \(id)", bounds: bounds,
               layer: 0, isOnScreen: true, thumbnail: nil)
}
