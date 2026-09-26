import XCTest
import Cocoa
@testable import WindowSwitcher

@MainActor
final class LiveThumbnailTests: XCTestCase {
    func testViewportIntersectionIncludesPartialCardsAndExcludesOffscreenCards() {
        let visibility = WindowVisibility(frames: [
            1: CGRect(x: -100, y: 0, width: 80, height: 100),
            2: CGRect(x: -20, y: 0, width: 100, height: 100),
            3: CGRect(x: 280, y: 0, width: 100, height: 100),
            4: CGRect(x: 300, y: 0, width: 100, height: 100)
        ], viewport: CGRect(x: 0, y: 0, width: 300, height: 100))
        XCTAssertEqual(visibility.visibleIDs, [2, 3])
    }

    func testScrollingCancelsOldTargetsAndCapturesOnlyTheNewViewport() async {
        let entered = expectation(description: "First viewport capture entered")
        let nextFrame = expectation(description: "New viewport received a frame")
        let gate = CaptureGate()
        let image = NSImage(size: NSSize(width: 10, height: 10))
        var capturedIDs: [CGWindowID] = []
        // Serial, so the capture order below is exact.
        let cache = ThumbnailCache(refreshInterval: 60, maxConcurrentCaptures: 1) { window in
            capturedIDs.append(window.id)
            if window.id == 1 { entered.fulfill(); await gate.wait() }
            return image
        }
        var published: [CGWindowID] = []
        cache.startPeriodicRefresh(windows: [reviewWindow(1), reviewWindow(2)]) { images in
            published += images.keys
            nextFrame.fulfill()
        }
        await fulfillment(of: [entered], timeout: 2)
        cache.updateWindows([reviewWindow(3)])
        await gate.open()
        await fulfillment(of: [nextFrame], timeout: 2)
        cache.stopPeriodicRefresh()
        XCTAssertEqual(capturedIDs, [1, 3])
        XCTAssertEqual(published, [3])
    }

    func testMinimizedPreviewUsesIconWithoutScreenCapture() async {
        let icon = NSImage(size: NSSize(width: 20, height: 20))
        var window = reviewWindow(1)
        window.isMinimized = true
        window.appIcon = icon
        let result = await ThumbnailCache().capture(window)
        XCTAssertIdentical(result, icon)
        let screenshot = await ScreenCaptureService().capture(window)
        XCTAssertNil(screenshot)
    }
    func testInitialAndPeriodicCapturesArePublishedAndCached() async {
        let updates = expectation(description: "Two successive preview frames")
        updates.expectedFulfillmentCount = 2
        let first = NSImage(size: NSSize(width: 10, height: 10))
        let second = NSImage(size: NSSize(width: 20, height: 20))
        var captureCount = 0 // Accessed only on the serial capture queue.
        let cache = ThumbnailCache(refreshInterval: 0.05) { _ in
            captureCount += 1
            return captureCount == 1 ? first : second
        }
        var frames: [NSImage] = []
        cache.startPeriodicRefresh(windows: [reviewWindow(1)]) { images in
            XCTAssertTrue(Thread.isMainThread)
            if let frame = images[1] { frames.append(frame) }
            if frames.count == 2 { cache.stopPeriodicRefresh() }
            updates.fulfill()
        }
        await fulfillment(of: [updates], timeout: 2)
        cache.stopPeriodicRefresh()
        XCTAssertEqual(frames.count, 2)
        XCTAssertIdentical(frames.first, first)
        XCTAssertIdentical(frames.last, second)
        XCTAssertIdentical(cache.image(for: 1), second)
    }

    func testReopeningDiscardsAnOldCaptureAndStartsTheNewPass() async {
        let entered = expectation(description: "Old capture started")
        let newFrame = expectation(description: "New session published")
        let gate = CaptureGate()
        let image = NSImage(size: NSSize(width: 10, height: 10))
        let cache = ThumbnailCache(refreshInterval: 60) { window in
            if window.id == 1 {
                entered.fulfill()
                await gate.wait()
            }
            return image
        }
        var staleUpdates = 0
        cache.startPeriodicRefresh(windows: [reviewWindow(1)]) { _ in staleUpdates += 1 }
        await fulfillment(of: [entered], timeout: 2)
        cache.stopPeriodicRefresh()
        cache.startPeriodicRefresh(windows: [reviewWindow(2)]) { images in
            XCTAssertEqual(Set(images.keys), [2])
            newFrame.fulfill()
        }
        await gate.open()
        await fulfillment(of: [newFrame], timeout: 2)
        cache.stopPeriodicRefresh()
        XCTAssertEqual(staleUpdates, 0)
        XCTAssertNil(cache.image(for: 1))
        XCTAssertIdentical(cache.image(for: 2), image)
    }

    func testClosingDiscardsAnInFlightCapture() async {
        let entered = expectation(description: "Capture started")
        let published = expectation(description: "Closed session must not publish")
        published.isInverted = true
        let gate = CaptureGate()
        let image = NSImage(size: NSSize(width: 10, height: 10))
        let cache = ThumbnailCache(refreshInterval: 60) { _ in
            entered.fulfill()
            await gate.wait()
            return image
        }
        cache.startPeriodicRefresh(windows: [reviewWindow(1)]) { _ in published.fulfill() }
        await fulfillment(of: [entered], timeout: 2)
        cache.stopPeriodicRefresh()
        await gate.open()
        await fulfillment(of: [published], timeout: 0.2)
        XCTAssertNil(cache.image(for: 1))
    }

    func testCapturesRunConcurrentlyInTheGivenOrder() async {
        let bothEntered = expectation(description: "Two captures in flight at once")
        bothEntered.expectedFulfillmentCount = 2
        let allPublished = expectation(description: "Every window published")
        allPublished.expectedFulfillmentCount = 3
        let gate = CaptureGate()
        let image = NSImage(size: NSSize(width: 10, height: 10))
        var started: [CGWindowID] = []
        let cache = ThumbnailCache(refreshInterval: 60, maxConcurrentCaptures: 2) { @MainActor window in
            started.append(window.id)
            if window.id != 1 { bothEntered.fulfill(); await gate.wait() }
            return image
        }
        // Window 1 is last in priority, so it must not start until a slot frees up.
        cache.startPeriodicRefresh(windows: [reviewWindow(3), reviewWindow(2), reviewWindow(1)]) { _ in
            allPublished.fulfill()
        }
        await fulfillment(of: [bothEntered], timeout: 2)
        XCTAssertEqual(started, [3, 2])
        await gate.open()
        await fulfillment(of: [allPublished], timeout: 2)
        cache.stopPeriodicRefresh()
        XCTAssertEqual(started, [3, 2, 1])
    }

    func testReorderingTheSameTargetsDoesNotRestartThePass() async {
        let entered = expectation(description: "Capture started")
        let published = expectation(description: "Original capture published")
        let gate = CaptureGate()
        let image = NSImage(size: NSSize(width: 10, height: 10))
        var captures = 0
        let cache = ThumbnailCache(refreshInterval: 60, maxConcurrentCaptures: 2) { @MainActor _ in
            captures += 1
            if captures == 2 { entered.fulfill() }
            await gate.wait()
            return image
        }
        var publishedIDs: Set<CGWindowID> = []
        cache.startPeriodicRefresh(windows: [reviewWindow(1), reviewWindow(2)]) { images in
            publishedIDs.formUnion(images.keys)
            if publishedIDs.count == 2 { published.fulfill() }
        }
        await fulfillment(of: [entered], timeout: 2)
        cache.updateWindows([reviewWindow(2), reviewWindow(1)])
        await gate.open()
        await fulfillment(of: [published], timeout: 2)
        cache.stopPeriodicRefresh()
        XCTAssertEqual(captures, 2, "A selection move must not discard captures already in flight")
    }

    func testBackgroundCaptureSurvivesUntilTheNextOpening() async {
        let stored = expectation(description: "Background capture stored")
        let image = NSImage(size: NSSize(width: 10, height: 10))
        let cache = ThumbnailCache(refreshInterval: 60) { @MainActor _ in
            defer { DispatchQueue.main.async { stored.fulfill() } }
            return image
        }
        cache.captureInBackground(reviewWindow(1))
        await fulfillment(of: [stored], timeout: 2)
        XCTAssertIdentical(cache.image(for: 1), image)
        // Opening the switcher must not discard it before the cards read it.
        cache.startPeriodicRefresh(windows: []) { _ in }
        cache.stopPeriodicRefresh()
        XCTAssertIdentical(cache.image(for: 1), image)
        // A fresh enumeration without the window does.
        cache.retainImages(for: [2])
        XCTAssertNil(cache.image(for: 1))
    }

    func testBackgroundCaptureSkipsMinimizedWindows() async {
        let noCapture = expectation(description: "Minimized windows are never captured")
        noCapture.isInverted = true
        let cache = ThumbnailCache(refreshInterval: 60) { _ in
            noCapture.fulfill()
            return NSImage(size: NSSize(width: 10, height: 10))
        }
        var window = reviewWindow(1)
        window.isMinimized = true
        cache.captureInBackground(window)
        await fulfillment(of: [noCapture], timeout: 0.2)
        XCTAssertNil(cache.image(for: 1))
    }
}

/// Suspends a capture without blocking the main actor or a cooperative executor thread.
actor CaptureGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
