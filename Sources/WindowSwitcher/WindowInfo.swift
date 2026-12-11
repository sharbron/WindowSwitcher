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
    /// On a desktop or full-screen Space that no display is showing. Never live-captured.
    var isOnOtherSpace = false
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
    private let activationRetrier: WindowActivationRetrier

    /// Apps whose AX window query recently timed out, with when to try them again. Enumeration
    /// skips them so one hung app cannot stall every Cmd+Tab; actions still query directly.
    private var unresponsiveApps: [pid_t: Date] = [:]
    private let unresponsiveLock = NSLock()
    private static let unresponsiveRetryInterval: TimeInterval = 5

    private static let activationOrderKey = "windowActivationOrder"

    private let userDefaults: UserDefaults
    private let bootTime: TimeInterval?

    init(userDefaults: UserDefaults = .standard,
         activationRetrier: WindowActivationRetrier = .init(),
         bootTime: TimeInterval? = HistoryEpoch.currentBootTime()) {
        self.userDefaults = userDefaults
        self.bootTime = bootTime
        self.activationRetrier = activationRetrier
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

    var switchableWindowsIncludeMinimized: Bool { userDefaults.bool(forKey: PreferenceKeys.includeMinimizedWindows) }
    var switchableWindowsIncludeOtherSpaces: Bool { userDefaults.bool(forKey: PreferenceKeys.includeOtherSpaces) }
    func captureInBackground(_ window: WindowInfo) { thumbnails.captureInBackground(window) }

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
        let savedBoot = userDefaults.object(forKey: HistoryEpoch.defaultsKey) as? TimeInterval
        // Window IDs from before a restart name unrelated windows now; start fresh instead.
        guard HistoryEpoch.isCurrent(saved: savedBoot, current: bootTime) else { return }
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
            userDefaults.set(bootTime, forKey: HistoryEpoch.defaultsKey)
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
        activationPersistenceQueue.async { [userDefaults = self.userDefaults, bootTime = self.bootTime] in
            userDefaults.set(orderToSave, forKey: Self.activationOrderKey)
            userDefaults.set(bootTime, forKey: HistoryEpoch.defaultsKey)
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
    var lastFocusedWindow: WindowInfo?

    /// The app's AX windows and which one it reports as focused. Overridable for tests.
    func focusedWindowLayout(for pid: pid_t) -> FocusedWindowLayout? { readFocusedWindowLayout(for: pid) }

    // MARK: - Window Enumeration

    private(set) var foregroundWindowID: CGWindowID?

    func refreshWindows() {
        var windowList = getWindowsViaCoreGraphics()
        // CG lists windows front to back. Capture this before presenting our overlay.
        let foregroundPID = foregroundApplicationPID()
        foregroundWindowID = windowList.first { $0.ownerPID == foregroundPID }?.id
        if let foregroundWindowID { recordWindowActivation(foregroundWindowID) }
        if userDefaults.bool(forKey: PreferenceKeys.includeOtherSpaces) {
            let listed = Set(windowList.map(\.id))
            windowList += getOtherSpaceWindows().filter { !listed.contains($0.id) }
        }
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
        let options: CGWindowListOption = [.excludeDesktopElements, .optionOnScreenOnly]
        guard let windowInfoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            logger.error("Failed to get window list from CGWindowListCopyWindowInfo")
            return []
        }
        logger.info("Found \(windowInfoList.count) visible windows via CoreGraphics")
        return windowInfoList.compactMap(makeWindowInfo)
    }

    /// Windows on Spaces no display is showing. Overridable for tests; see +Spaces.
    func getOtherSpaceWindows() -> [WindowInfo] { readOtherSpaceWindows() }

    /// Builds a card from a CG window description, or nil if it isn't a switchable window.
    func makeWindowInfo(from windowInfo: [String: Any]) -> WindowInfo? {
        guard let windowID = windowInfo[kCGWindowNumber as String] as? CGWindowID,
              let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = windowInfo[kCGWindowBounds as String] as? [String: CGFloat],
              let layer = windowInfo[kCGWindowLayer as String] as? Int,
              Self.isSwitchable(layer: layer, bounds: bounds) else { return nil }

        // Resolve the app once here — doing it in a SwiftUI body re-queries on every render.
        let runningApp = NSRunningApplication(processIdentifier: ownerPID)
        let origin = CGPoint(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0)
        let rect = CGRect(origin: origin, size: CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0))
        return WindowInfo(
            id: windowID,
            ownerPID: ownerPID,
            title: windowInfo[kCGWindowName as String] as? String ?? "",
            appName: runningApp?.localizedName ?? "Unknown",
            bounds: rect,
            layer: layer,
            // Absent, not false, for windows that are off screen.
            isOnScreen: windowInfo[kCGWindowIsOnscreen as String] as? Bool ?? false,
            thumbnail: thumbnails.image(for: windowID),
            appIcon: runningApp?.icon
        )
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

    func cancelPendingActivation() { activationRetrier.cancel() }

    /// Returns whether an activation request could be started. Actual focus is verified
    /// asynchronously; sending an AppKit or AX request does not mean the window is frontmost.
    @discardableResult
    func activateWindow(_ window: WindowInfo) -> Bool {
        cancelPendingActivation()
        logger.info("Attempting to activate window: \(window.title) from app: \(window.appName)")

        guard let app = getRunningApp(for: window) else { return false }

        // Resolve first: activating the app alone can raise a different document. Windows on
        // other Spaces have no reachable AX element, so they always take the by-ID path.
        guard !window.isOnOtherSpace, let axWindow = prepareWindowForActivation(window, in: app) else {
            // Synthetic IDs (minimized windows CG never listed) are not window-server IDs.
            if !minimizedCatalog.isSyntheticID(window.id) && focusWindowByID(window) { return true }
            logger.warning("No unambiguous match for \(window.title); activating \(window.appName)")
            activateApplication(app)
            return true
        }
        let previousPID = foregroundApplicationPID()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        activationRetrier.start(
            attempt: { [weak self] in self?.focusWindow(axWindow, for: app, window: window) },
            isFocused: { [weak self] in self?.isWindowFocused(axWindow, in: app) == true },
            shouldContinue: { [weak self] in
                guard let self, !app.isTerminated else { return false }
                let foreground = self.foregroundApplicationPID()
                // A different app taking focus means the user has moved on.
                return foreground == previousPID || foreground == ownPID || foreground == app.processIdentifier
            },
            completion: { [weak self] succeeded in
                guard let self else { return }
                guard succeeded else {
                    self.logger.warning("Window did not gain focus after retries: \(window.title)")
                    return
                }
                self.logger.info("Verified window activation: \(window.title)")
                // Synthetic IDs are reissued after relaunch. FocusMonitor records the real
                // CG ID once a restored window is on screen.
                if !self.minimizedCatalog.isSyntheticID(window.id) { self.recordWindowActivation(window.id) }
            }
        )
        return true
    }

    func activateApplication(_ app: NSRunningApplication) { WindowActivation.activateApplication(app) }
    /// Brings the exact window forward by window-server ID, switching Space if needed.
    func focusWindowByID(_ window: WindowInfo) -> Bool { SkyLight.focusWindow(window.id, ownerPID: window.ownerPID) }
    func axWindowID(_ element: AXUIElement) -> CGWindowID? { SkyLight.windowID(of: element) }

    func focusWindow(_ axWindow: AXUIElement, for app: NSRunningApplication, window: WindowInfo) {
        WindowActivation.requestFocus(axWindow, for: app)
    }

    func isWindowFocused(_ window: AXUIElement, in app: NSRunningApplication) -> Bool {
        foregroundApplicationPID() == app.processIdentifier && WindowActivation.hasFocusedWindow(window, in: app)
    }

    func prepareWindowForActivation(_ window: WindowInfo, in app: NSRunningApplication) -> AXUIElement? {
        guard let element = findAccessibilityWindow(for: window, in: app) else { return nil }
        if window.isMinimized && !restoreWindow(element) { return nil }
        return element
    }

    // MARK: - Window Activation Helper Methods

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
        if windowsResult == .success, let axWindows = windowsValue as? [AXUIElement] {
            // Finder may include its desktop scroll area even in AXWindows.
            let windows = axWindows.filter { role(of: $0) == kAXWindowRole }
            if !windows.isEmpty { return windows }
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
        // The window server ID is exact. Bounds and title are only a fallback for when the
        // private lookup is unavailable or an element has no window ID.
        if let exact = axWindows.first(where: { axWindowID($0) == window.id }) { return exact }

        let candidates = axWindows.map { element in
            WindowMatcher.Candidate(bounds: axWindowFrame(element), title: axWindowTitle(element))
        }
        guard let index = WindowMatcher.matchingIndex(for: window, in: candidates) else { return nil }
        return axWindows[index]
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

        guard let position = AXGeometry.cgPoint(from: positionValue),
              let size = AXGeometry.cgSize(from: sizeValue) else {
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
