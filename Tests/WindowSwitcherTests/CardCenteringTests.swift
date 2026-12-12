import XCTest
import SwiftUI
@testable import WindowSwitcher

/// Lays out the real view and reads back the card frames it reports.
@MainActor
final class CardCenteringTests: XCTestCase {
    func testCardsThatDoNotFillThePanelAreCentered() throws {
        for count in 1...2 {
            let layout = try layout(count: count, selected: count - 1)
            let left = try XCTUnwrap(layout.frames.values.map(\.minX).min())
            let right = try XCTUnwrap(layout.frames.values.map(\.maxX).max())
            XCTAssertEqual(layout.frames.count, count)
            XCTAssertGreaterThan(left, 16)
            XCTAssertEqual(left, layout.viewport.width - right, accuracy: 1, "\(count) card(s)")
            XCTAssertFalse(layout.hasPrevious || layout.hasNext)
        }
    }

    func testOverflowingCardsStillStartAtTheLeadingEdgeAndScroll() throws {
        let first = try layout(count: 8, selected: 0)
        XCTAssertEqual(try XCTUnwrap(first.frames[1]).minX, 16, accuracy: 1)
        XCTAssertTrue(first.hasNext)

        let last = try layout(count: 8, selected: 7)
        XCTAssertEqual(try XCTUnwrap(last.frames[8]).maxX, last.viewport.width - 16, accuracy: 1)
        XCTAssertTrue(last.hasPrevious)
    }

    private func layout(count: Int, selected: Int) throws -> WindowVisibility {
        let windows = (1...count).map { id in
            WindowInfo(id: CGWindowID(id), ownerPID: 1, title: "Window \(id)", appName: "App",
                       bounds: CGRect(x: 0, y: 0, width: 800, height: 600), layer: 0, isOnScreen: true)
        }
        var result = WindowVisibility()
        let view = WindowSwitcherView(
            windows: windows, selectedIndex: selected, matchingWindowCount: count, onSelect: { _ in },
            searchQuery: "", onCloseWindow: nil, onMinimizeWindow: nil, panelWidth: 560
        )
        let host = NSHostingView(rootView: view.onPreferenceChange(WindowVisibilityPreference.self) { result = $0 })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        window.close()
        return result
    }
}
