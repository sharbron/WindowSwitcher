import Cocoa
import ApplicationServices
import os.log

struct WindowInfo: Identifiable, Equatable {
    let id: CGWindowID
    let ownerPID: pid_t
    let title: String
    let appName: String
    let bounds: CGRect
    let layer: Int
    let isOnScreen: Bool
    var thumbnail: NSImage?
    /// Resolved once during enumeration so SwiftUI bodies never hit NSRunningApplication.
    var appIcon: NSImage?
    var isMinimized = false
    /// Verified when enumerated; remains the action target even if the title or bounds change.
    var accessibilityElement: AXUIElement?

    static func == (lhs: WindowInfo, rhs: WindowInfo) -> Bool {
        lhs.id == rhs.id
    }
}

class WindowManager: ObservableObject {
    @Published var windows: [WindowInfo] = []
    private let logger = Logger(subsystem: "com.windowswitcher", category: "WindowManager")

    /// Captures and caches window previews. See ThumbnailCache.swift.
    private let thumbnails: ThumbnailCache

    // Track window activation order for recency sorting
    private var windowActivationOrder: [CGWindowID] = []
    private let activationLock = NSLock()
    private let maxActivationHistorySize = 50
    private let activationPersistenceQueue = DispatchQueue(label: "com.windowswitcher.recency")
    private var focusMonitor: FocusMonitor?
    private let minimizedCatalog = MinimizedWindowCatalog()

    /// Apps whose AX window query recently timed out, with when to try them again. Enumeration
    /// skips them so one hung app cannot stall every Cmd+Tab; actions still query directly.
    private var unresponsiveApps: [pid_t: Date] = [:]
    private let unresponsiveLock = NSLock()
    private static let unresponsiveRetryInterval: TimeInterval = 5

    private static let activationOrderKey = "windowActivationOrder"

    // UserDefaults instance for testing/dependency injection
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.thumbnails = ThumbnailCache(userDefaults: userDefaults)
        loadActivationHistory()
    }

    // MARK: - Thumbnails

    func startCacheRefresh(onUpdate: @escaping ([CGWindowID: NSImage]) -> Void = { _ in }) {
        thumbnails.startPeriodicRefresh(windows: [], onUpdate: onUpdate)
    }

    func stopCacheRefresh() {
        thumbnails.stopPeriodicRefresh()
    }

    func updateCaptureWindows(_ windows: [WindowInfo]) {
        thumbnails.updateWindows(windows)
    }

    /// Called when Command goes down, the earliest sign of a Cmd+Tab.
    func prewarmCapture() {
        thumbnails.prewarm()
    }

    func getAppIconForWindow(_ window: WindowInfo) -> NSImage? {
        ThumbnailCache.appIcon(for: window)
    }

    func minimizedWindows(excluding onScreen: [WindowInfo]) -> [WindowInfo] {
        minimizedCatalog.windows(manager: self, excluding: onScreen)
    }

    func restoreWindow(_ element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
    }

    func closeWindow(_ window: WindowInfo) { performCloseWindow(window) }
    func minimizeWindow(_ window: WindowInfo) { performMinimizeWindow(window) }
    func minimizedVersion(of window: WindowInfo) -> WindowInfo? { readMinimizedVersion(of: window) }
    func accessibilityWindowExists(_ window: WindowInfo) -> Bool? { readWindowExists(window) }

    // MARK: - Activation History

    private func loadActivationHistory() {
        if let saved = userDefaults.array(forKey: Self.activationOrderKey) as? [UInt32] {
            activationLock.lock()
            windowActivationOrder = saved.map { CGWindowID($0) }
            activationLock.unlock()
        }
    }

    private func currentActivationOrderForStorage() -> [UInt32] {
        activationLock.lock()
        defer { activationLock.unlock() }
        return windowActivationOrder.map { UInt32($0) }
    }

    /// Synchronously save activation history (for testing)
    func flushActivationHistory() {
        activationPersistenceQueue.sync {
            userDefaults.set(currentActivationOrderForStorage(), forKey: Self.activationOrderKey)
        }
    }

    func recordWindowActivation(_ windowID: CGWindowID) {
        activationLock.lock()
        windowActivationOrder.removeAll { $0 == windowID }
        windowActivationOrder.insert(windowID, at: 0)
        if windowActivationOrder.count > maxActivationHistorySize {
            windowActivationOrder = Array(windowActivationOrder.prefix(maxActivationHistorySize))
        }
        let orderToSave = windowActivationOrder.map { UInt32($0) }
        // Save off the hot path. Capture userDefaults directly so the write always lands.
        activationPersistenceQueue.async { [userDefaults = self.userDefaults] in
            userDefaults.set(orderToSave, forKey: Self.activationOrderKey)
        }
        activationLock.unlock()
    }

    func startTrackingFocus() {
        guard focusMonitor == nil else { return }
        let monitor = FocusMonitor { [weak self] pid in self?.recordFocusedWindow(in: pid) }
        focusMonitor = monitor
        monitor.start()
    }

    /// The window focused at the last focus change. Main-thread confined, like FocusMonitor.
    private var lastFocusedWindow: WindowInfo?

    func recordFocusedWindow(in pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier, foregroundApplicationPID() == pid,
              let window = getWindowsViaCoreGraphics().first(where: { $0.ownerPID == pid }) else { return }
        recordWindowActivation(window.id)
        // The window just left is the likeliest Cmd+Tab target; capture it so its card is current.
        if let previous = lastFocusedWindow, previous.id != window.id {
            thumbnails.captureInBackground(previous)
        }
        lastFocusedWindow = window
    }

    // MARK: - Window Enumeration

    private(set) var foregroundWindowID: CGWindowID?

    func refreshWindows() {
        var windowList = getWindowsViaCoreGraphics()
        // CG lists windows front to back. Capture this before presenting our overlay.
        let foregroundPID = foregroundApplicationPID()
        foregroundWindowID = windowList.first { $0.ownerPID == foregroundPID }?.id
        if let foregroundWindowID { recordWindowActivation(foregroundWindowID) }
        if userDefaults.bool(forKey: PreferenceKeys.includeMinimizedWindows) {
            windowList += minimizedWindows(excluding: windowList)
        }
        thumbnails.retainImages(for: Set(windowList.map(\.id)))

        activationLock.lock()
        let activationOrderSnapshot = windowActivationOrder
        activationLock.unlock()

        // Index the activation order once — firstIndex(of:) inside a sort comparator is O(n) per
        // comparison, which makes the whole sort O(n^2 log n).
        var recencyRank: [CGWindowID: Int] = [:]
        for (rank, windowID) in activationOrderSnapshot.enumerated() {
            recencyRank[windowID] = rank
        }

        // Sort windows by recency (most recently activated first)
        windowList.sort { lhs, rhs in
            let lhsIndex = recencyRank[lhs.id] ?? Int.max
            let rhsIndex = recencyRank[rhs.id] ?? Int.max

            // Lower index = more recent (comes first)
            if lhsIndex != rhsIndex {
                return lhsIndex < rhsIndex
            }

            // If neither has activation history, prioritize windows with titles
            let lhsHasTitle = !lhs.title.isEmpty
            let rhsHasTitle = !rhs.title.isEmpty

            if lhsHasTitle != rhsHasTitle {
                return lhsHasTitle
            }

            // Finally sort by app name
            return lhs.appName.localizedCaseInsensitiveCompare(rhs.appName) == .orderedAscending
        }

        self.windows = retainingWindowIdentities(in: windowList)
        logger.info("Total windows: \(windowList.count)")
    }

    func foregroundApplicationPID() -> pid_t? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    func getWindowsViaCoreGraphics() -> [WindowInfo] {
        var windowList: [WindowInfo] = []

        let options: CGWindowListOption = [.excludeDesktopElements, .optionOnScreenOnly]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            logger.error("Failed to get window list from CGWindowListCopyWindowInfo")
            return []
        }

        logger.info("Found \(windowInfoList.count) visible windows via CoreGraphics")

        for windowInfo in windowInfoList {
            guard let windowID = windowInfo[kCGWindowNumber as String] as? CGWindowID,
                  let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = windowInfo[kCGWindowBounds as String] as? [String: CGFloat],
                  let layer = windowInfo[kCGWindowLayer as String] as? Int,
                  let isOnScreen = windowInfo[kCGWindowIsOnscreen as String] as? Bool else {
                continue
            }

            // Skip windows with layer != 0 (menu bars, dock, etc.)
            guard layer == 0 else { continue }

            // Resolve the app once here — doing it in a SwiftUI body re-queries on every render.
            let runningApp = NSRunningApplication(processIdentifier: ownerPID)
            let appName = runningApp?.localizedName ?? "Unknown"

            // Get window title from CGWindowListCopyWindowInfo
            let windowTitle = windowInfo[kCGWindowName as String] as? String ?? ""

            let rect = CGRect(
                x: bounds["X"] ?? 0,
                y: bounds["Y"] ?? 0,
                width: bounds["Width"] ?? 0,
                height: bounds["Height"] ?? 0
            )

            // Skip very small windows (likely helper windows or popups)
            // Minimum size: 100x100 pixels
            guard rect.width >= 100 && rect.height >= 100 else {
                logger.debug("Skipping small window: \(windowTitle) (\(rect.width)x\(rect.height))")
                continue
            }

            let window = WindowInfo(
                id: windowID,
                ownerPID: ownerPID,
                title: windowTitle,
                appName: appName,
                bounds: rect,
                layer: layer,
                isOnScreen: isOnScreen,
                thumbnail: thumbnails.image(for: windowID),
                appIcon: runningApp?.icon
            )

            windowList.append(window)
        }

        return windowList
    }

    /// A failed query is distinct from an empty desktop: never remove cards on query failure.
    func onScreenWindowIDs() -> Set<CGWindowID>? {
        let options: CGWindowListOption = [.excludeDesktopElements, .optionOnScreenOnly]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return Set(list.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
    }

    // MARK: - Window Activation

    /// Returns false if nothing was activated, so the caller can hand focus back.
    @discardableResult
    func activateWindow(_ window: WindowInfo) -> Bool {
        logger.info("Attempting to activate window: \(window.title) from app: \(window.appName)")

        // Get the running application
        guard let app = getRunningApp(for: window) else {
            return false
        }

        // Resolve first: activating the app alone can raise a different document.
        guard let axWindow = prepareWindowForActivation(window, in: app) else {
            logger.warning("Could not unambiguously match window: \(window.title)")
            return false
        }
        app.activate(options: [.activateIgnoringOtherApps])
        focusWindow(axWindow, for: app, window: window)
        // Synthetic IDs are reissued from the same range after a relaunch, so persisting one
        // would promote an unrelated window. The restored window's real ID arrives through
        // FocusMonitor once it is on screen.
        if !minimizedCatalog.isSyntheticID(window.id) {
            recordWindowActivation(window.id)
        }
        return true
    }

    func prepareWindowForActivation(_ window: WindowInfo, in app: NSRunningApplication) -> AXUIElement? {
        guard let element = findAccessibilityWindow(for: window, in: app) else { return nil }
        if window.isMinimized && !restoreWindow(element) { return nil }
        return element
    }

    // MARK: - Window Activation Helper Methods

    /// Gets the NSRunningApplication for the given window
    private func getRunningApp(for window: WindowInfo) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: window.ownerPID) else {
            logger.error("Failed to get NSRunningApplication for PID: \(window.ownerPID)")
            return nil
        }
        return app
    }

    /// Gets the array of accessibility windows for the given application.
    ///
    /// Internal rather than private so the Finder fallback below can be regression-tested.
    func getAccessibilityWindows(for app: NSRunningApplication) -> [AXUIElement]? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)

        var windowsValue: AnyObject?
        let windowsResult = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue)
        if windowsResult == .cannotComplete {
            // The app did not answer within the timeout; asking for its children would wait again.
            markUnresponsive(app.processIdentifier)
            return nil
        }
        if windowsResult == .success, let axWindows = windowsValue as? [AXUIElement], !axWindows.isEmpty {
            return axWindows
        }

        // Finder reports an EMPTY kAXWindows array even with windows open — the call succeeds,
        // it just returns nothing. Its windows are reachable only as AXWindow-role children.
        // Without this fallback no Finder window can ever be matched, so activating one
        // degrades to raising the app and letting Finder front whichever window it likes, and
        // close/minimize silently do nothing. The app element's other children are the menu bar
        // and the desktop's scroll area, which the role filter drops.
        guard let children = axElements(of: appElement, attribute: kAXChildrenAttribute) else {
            return nil
        }

        let windowChildren = children.filter { role(of: $0) == kAXWindowRole }
        return windowChildren.isEmpty ? nil : windowChildren
    }

    /// `getAccessibilityWindows`, except apps that recently timed out are skipped until retry.
    func accessibilityWindowsForEnumeration(for app: NSRunningApplication) -> [AXUIElement]? {
        unresponsiveLock.lock()
        let retryAt = unresponsiveApps[app.processIdentifier]
        unresponsiveLock.unlock()
        if let retryAt, retryAt > Date() { return nil }
        return getAccessibilityWindows(for: app)
    }

    private func markUnresponsive(_ pid: pid_t) {
        unresponsiveLock.lock()
        unresponsiveApps = unresponsiveApps.filter { $0.value > Date() }
        unresponsiveApps[pid] = Date().addingTimeInterval(Self.unresponsiveRetryInterval)
        unresponsiveLock.unlock()
    }

    private func axElements(of element: AXUIElement, attribute: String) -> [AXUIElement]? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? [AXUIElement]
    }

    private func role(of element: AXUIElement) -> String? {
        var value: AnyObject?
        let roleAttr = kAXRoleAttribute as CFString
        guard AXUIElementCopyAttributeValue(element, roleAttr, &value) == .success else {
            return nil
        }
        return value as? String
    }

    /// Finds the accessibility window element matching the given window info
    private func findAccessibilityWindow(for window: WindowInfo, in app: NSRunningApplication) -> AXUIElement? {
        if let element = window.accessibilityElement { return element }
        guard let axWindows = getAccessibilityWindows(for: app) else {
            return nil
        }

        let candidates = axWindows.map { element in
            WindowMatcher.Candidate(bounds: axWindowFrame(element), title: axWindowTitle(element))
        }
        guard let index = WindowMatcher.matchingIndex(for: window, in: candidates) else { return nil }
        return axWindows[index]
    }

    /// Converts an accessibility attribute to an `AXValue`, or nil if it is some other type.
    ///
    /// The accessibility API returns position and size as an opaque `AXValue`, never as a
    /// bridged `CGPoint`/`CGSize` — casting the `AnyObject` straight to `CGPoint` always
    /// yields nil, which silently disables any matching built on it.
    private func asAXValue(_ value: AnyObject?) -> AXValue? {
        guard let value = value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        // Cast is safe: the CFTypeID was verified to be AXValue immediately above.
        // A conditional `as?` cast is rejected by the compiler for CoreFoundation types.
        // swiftlint:disable:next force_cast
        return (value as! AXValue)
    }

    private func cgPoint(from value: AnyObject?) -> CGPoint? {
        guard let axValue = asAXValue(value) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func cgSize(from value: AnyObject?) -> CGSize? {
        guard let axValue = asAXValue(value) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    /// Reads an accessibility window's frame in global (top-left origin) coordinates,
    /// the same space `kCGWindowBounds` reports.
    func axWindowFrame(_ axWindow: AXUIElement) -> CGRect? {
        var positionValue: AnyObject?
        var sizeValue: AnyObject?

        let posAttr = kAXPositionAttribute as CFString
        let sizeAttr = kAXSizeAttribute as CFString

        guard AXUIElementCopyAttributeValue(axWindow, posAttr, &positionValue) == .success,
              AXUIElementCopyAttributeValue(axWindow, sizeAttr, &sizeValue) == .success else {
            return nil
        }

        guard let position = cgPoint(from: positionValue),
              let size = cgSize(from: sizeValue) else {
            return nil
        }

        return CGRect(origin: position, size: size)
    }

    func axWindowTitle(_ window: AXUIElement) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}

extension WindowManager {
    private func readMinimizedVersion(of window: WindowInfo) -> WindowInfo? {
        guard let app = getRunningApp(for: window), let element = findAccessibilityWindow(for: window, in: app),
              MinimizedWindowCatalog.isMinimized(element) else { return nil }
        var minimized = window
        minimized.isMinimized = true
        minimized.accessibilityElement = element
        minimized.thumbnail = minimized.appIcon
        return minimized
    }

    private func readWindowExists(_ window: WindowInfo) -> Bool? {
        guard NSRunningApplication(processIdentifier: window.ownerPID) != nil else { return false }
        guard let element = window.accessibilityElement else { return nil }
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        if result == .invalidUIElement { return false }
        return result == .success ? (value as? String) == kAXWindowRole : nil
    }

    /// Focuses the given accessibility window
    private func focusWindow(_ axWindow: AXUIElement, for app: NSRunningApplication, window: WindowInfo) {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)

        // Perform window activation actions
        let raiseResult = AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        let frontmostAttr = kAXFrontmostAttribute as CFString
        let frontmostResult = AXUIElementSetAttributeValue(appElement, frontmostAttr, kCFBooleanTrue)
        let focusAttr = kAXFocusedWindowAttribute as CFString
        let focusResult = AXUIElementSetAttributeValue(appElement, focusAttr, axWindow as CFTypeRef)

        // Log results
        if raiseResult == .success && frontmostResult == .success && focusResult == .success {
            logger.info("Successfully activated window: \(window.title)")
        } else {
            logger.warning(
                """
                Window activation partially failed. \
                Raise: \(raiseResult.rawValue), \
                Frontmost: \(frontmostResult.rawValue), \
                Focus: \(focusResult.rawValue)
                """
            )
        }
    }

    // MARK: - Window Actions

    /// Closes the specified window
    private func performCloseWindow(_ window: WindowInfo) {
        logger.info("Closing window: \(window.title) (ID: \(window.id))")

        guard let app = NSRunningApplication(processIdentifier: window.ownerPID) else {
            logger.error("Failed to get NSRunningApplication for PID: \(window.ownerPID)")
            return
        }

        // Find the window using Accessibility API
        if let axWindow = findAccessibilityWindow(for: window, in: app) {
            // Get the close button
            var closeButtonValue: AnyObject?
            let closeButtonAttr = kAXCloseButtonAttribute as CFString

            if AXUIElementCopyAttributeValue(axWindow, closeButtonAttr, &closeButtonValue) == .success {
                // Cast is safe: AXUIElementCopyAttributeValue guarantees AXUIElement on success
                // swiftlint:disable:next force_cast
                let closeButton = closeButtonValue as! AXUIElement
                let result = AXUIElementPerformAction(closeButton, kAXPressAction as CFString)

                if result == .success {
                    logger.info("Successfully closed window: \(window.title)")
                } else {
                    logger.warning("Failed to close window: \(window.title), error code: \(result.rawValue)")
                }
            } else {
                logger.warning("Could not find close button for window: \(window.title)")
            }
        } else {
            logger.warning("Could not find accessibility window for: \(window.title)")
        }
    }

    /// Minimizes the specified window
    private func performMinimizeWindow(_ window: WindowInfo) {
        logger.info("Minimizing window: \(window.title) (ID: \(window.id))")

        guard let app = NSRunningApplication(processIdentifier: window.ownerPID) else {
            logger.error("Failed to get NSRunningApplication for PID: \(window.ownerPID)")
            return
        }

        // Find the window using Accessibility API
        if let axWindow = findAccessibilityWindow(for: window, in: app) {
            // Set the minimized attribute
            var minimizedValue: AnyObject?
            let minimizedAttr = kAXMinimizedAttribute as CFString

            // First check if window can be minimized
            if AXUIElementCopyAttributeValue(axWindow, minimizedAttr, &minimizedValue) == .success {
                // Set minimized to true
                let result = AXUIElementSetAttributeValue(axWindow, minimizedAttr, kCFBooleanTrue)

                if result == .success {
                    logger.info("Successfully minimized window: \(window.title)")
                } else {
                    logger.warning("Failed to minimize window: \(window.title), error code: \(result.rawValue)")

                    // Try alternative method using minimize button
                    minimizeWindowViaButton(axWindow, window: window)
                }
            } else {
                // Try minimize button as fallback
                minimizeWindowViaButton(axWindow, window: window)
            }
        } else {
            logger.warning("Could not find accessibility window for: \(window.title)")
        }
    }

    /// Alternative method to minimize window using the minimize button
    private func minimizeWindowViaButton(_ axWindow: AXUIElement, window: WindowInfo) {
        var minimizeButtonValue: AnyObject?
        let minimizeButtonAttr = kAXMinimizeButtonAttribute as CFString

        if AXUIElementCopyAttributeValue(axWindow, minimizeButtonAttr, &minimizeButtonValue) == .success {
            // Cast is safe: AXUIElementCopyAttributeValue guarantees AXUIElement on success
            // swiftlint:disable:next force_cast
            let minimizeButton = minimizeButtonValue as! AXUIElement
            let result = AXUIElementPerformAction(minimizeButton, kAXPressAction as CFString)

            if result == .success {
                logger.info("Successfully minimized window via button: \(window.title)")
            } else {
                logger.warning("Failed to minimize window via button: \(window.title)")
            }
        } else {
            logger.warning("Could not find minimize button for window: \(window.title)")
        }
    }
}
