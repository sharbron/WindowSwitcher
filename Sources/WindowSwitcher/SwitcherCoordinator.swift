import SwiftUI
import Cocoa
import os.log

class SwitcherCoordinator: ObservableObject {
    /// Every window currently open, in recency order. This is the source list; the switcher
    /// displays `displayedWindows`, which applies the search filter and the display limit.
    @Published var windows: [WindowInfo] = []
    /// Index into `displayedWindows` — NOT into `windows`. Selection must be expressed in the
    /// same terms the user sees, or Tab highlights one window and activates another.
    @Published var selectedIndex = 0
    @Published var isShowingSwitcher = false
    @Published var searchQuery = ""
    @Published private(set) var isPersistentSearch = false

    let windowManager: WindowManager
    let keyboardMonitor: KeyboardMonitor
    private var switcherWindow: NSWindow?
    private var hostingController: NSHostingController<WindowSwitcherView>?
    private let logger = Logger(subsystem: "com.windowswitcher", category: "SwitcherCoordinator")

    private static let defaultMaxWindowsToShow = 20

    private var actionRefreshTimer: Timer?
    private enum WindowAction { case close, minimize }
    private var pendingWindowActions: [CGWindowID: WindowAction] = [:]
    private var visibleWindowIDs: Set<CGWindowID> = []
    private var viewUpdateScheduled = false
    private var presentationID = 0
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private let userDefaults: UserDefaults
    private var panelWidth: CGFloat = 900
    private var presentationScreen: NSScreen?
    private weak var searchField: NSSearchField?
    private var previousFrontmostApp: NSRunningApplication?
    private var menuObservers: [NSObjectProtocol] = []
    private var isTrackingMenu = false

    init(
        userDefaults: UserDefaults = .standard,
        windowManager: WindowManager? = nil,
        keyboardMonitor: KeyboardMonitor = KeyboardMonitor()
    ) {
        self.userDefaults = userDefaults
        self.windowManager = windowManager ?? WindowManager(userDefaults: userDefaults)
        self.keyboardMonitor = keyboardMonitor
        setupKeyboardMonitor()
        observeContextMenus()
    }

    // MARK: - Displayed Window List

    /// Windows matching the current search query.
    private var filteredWindows: [WindowInfo] {
        guard !searchQuery.isEmpty else { return windows }
        return windows.filter { window in
            window.title.localizedCaseInsensitiveContains(searchQuery) ||
            window.appName.localizedCaseInsensitiveContains(searchQuery)
        }
    }

    /// Number of windows matching the search, before the display limit is applied.
    var matchingWindowCount: Int {
        filteredWindows.count
    }

    private var maxWindowsToShow: Int {
        let stored = userDefaults.double(forKey: "maxWindowsToShow")
        return stored > 0 ? Int(stored) : Self.defaultMaxWindowsToShow
    }

    /// Exactly what the switcher renders. `selectedIndex` indexes into this.
    var displayedWindows: [WindowInfo] {
        Array(filteredWindows.prefix(maxWindowsToShow))
    }

    private func setupKeyboardMonitor() {
        keyboardMonitor.onCmdTabPressed = { [weak self] in
            self?.showSwitcher()
        }

        keyboardMonitor.onCmdShiftTabPressed = { [weak self] in
            self?.showSwitcher(backwards: true)
        }

        keyboardMonitor.onTabPressed = { [weak self] in
            self?.selectNext()
        }

        keyboardMonitor.onShiftTabPressed = { [weak self] in
            self?.selectPrevious()
        }

        keyboardMonitor.hasSwitchableWindows = { [windowManager] in windowManager.hasSwitchableWindows() }
        keyboardMonitor.onCmdReleased = { [weak self] in
            self?.activateSelectedWindow()
        }

        keyboardMonitor.onEscapePressed = { [weak self] in self?.hideSwitcher() }

        keyboardMonitor.onCharacterTyped = { [weak self] character in
            self?.handleCharacterInput(character)
        }

        keyboardMonitor.onBackspacePressed = { [weak self] in
            self?.handleBackspace()
        }

        keyboardMonitor.onNumberPressed = { [weak self] number in
            self?.handleNumberKey(number)
        }
        keyboardMonitor.onPersistentSearchRequested = { [weak self] in
            self?.beginPersistentSearch()
        }
        keyboardMonitor.onEnterPressed = { [weak self] in self?.activateSelectedWindow() }
        keyboardMonitor.onCommandPressed = { [weak self] in self?.windowManager.prewarmCapture() }
        keyboardMonitor.onSearchKeyEvent = { [weak self] event in
            guard let self, self.isShowingSwitcher, self.isPersistentSearch,
                  let field = self.searchField, let keyEvent = NSEvent(cgEvent: event) else { return }
            SearchFieldInput.route(keyEvent, to: field)
        }
    }

    /// Begins listening for Cmd+Tab. Returns false if Accessibility permission is missing.
    @discardableResult
    func startMonitoring() -> Bool {
        guard keyboardMonitor.startMonitoring() else { return false }
        windowManager.startTrackingFocus()
        return true
    }

    // MARK: - Showing and Hiding
    private func showSwitcher(backwards: Bool = false) {
        // If switcher is already showing, don't show it again (user is holding Cmd)
        if isShowingSwitcher {
            logger.info("Switcher already showing, ignoring duplicate show request")
            return
        }

        logger.info("Showing switcher")
        windowManager.cancelPendingActivation()
        previousFrontmostApp = NSWorkspace.shared.frontmostApplication

        // Reset search query
        searchQuery = ""

        // Refresh window list
        windowManager.refreshWindows()
        let updatedWindows = windowManager.windows

        guard !updatedWindows.isEmpty else {
            logger.warning("No windows available to display")
            windowManager.stopCacheRefresh()
            // The monitor optimistically marked the switcher as showing when it consumed the
            // Cmd+Tab; undo that or every later keystroke gets swallowed.
            keyboardMonitor.isShowingSwitcher = false
            return
        }

        // For windows without cached thumbnails, use app icons as placeholders
        let windowsWithPlaceholders = updatedWindows.map { window -> WindowInfo in
            if window.thumbnail == nil, let icon = windowManager.getAppIconForWindow(window) {
                var windowWithIcon = window
                windowWithIcon.thumbnail = icon
                return windowWithIcon
            }
            return window
        }

        // Show switcher immediately (with cached thumbnails or app icon placeholders)
        windows = windowsWithPlaceholders
        selectedIndex = Self.initialSelection(
            in: displayedWindows, foregroundWindowID: windowManager.foregroundWindowID, backwards: backwards
        )
        isShowingSwitcher = true
        keyboardMonitor.isShowingSwitcher = true

        // Resolve placement before our own panel can become the main screen's key window.
        presentationScreen = SwitcherPlacement.screen(
            preference: userDefaults.string(forKey: PreferenceKeys.switcherDisplay),
            foregroundBounds: updatedWindows.first { $0.id == windowManager.foregroundWindowID }?.bounds
        )
        let availableWidth = (presentationScreen?.visibleFrame.width ?? 1440) * 0.9
        let storedSize = userDefaults.double(forKey: PreferenceKeys.thumbnailSize)
        let cardWidth = (storedSize > 0 ? storedSize : 200) + 28
        panelWidth = min(availableWidth, max(560, CGFloat(displayedWindows.count) * cardWidth + 20))

        // Create and show switcher window
        presentationID += 1
        displaySwitcherWindow()

        windowManager.startCacheRefresh { [weak self] images in
            guard let self, self.isShowingSwitcher else { return }
            for index in self.windows.indices {
                if let image = images[self.windows[index].id] {
                    self.windows[index].thumbnail = image
                }
            }
            self.scheduleSwitcherViewUpdate()
        }
        // Capture now, not after layout; SwiftUI's viewport report replaces this estimate.
        let fit = panelWidth / cardWidth
        updateVisibleWindows(CapturePriority.likelyVisible(displayedWindows, around: selectedIndex, cardsAcross: fit))
    }

    func updateVisibleWindows(_ ids: Set<CGWindowID>) {
        visibleWindowIDs = ids
        guard isShowingSwitcher else { return }
        windowManager.updateCaptureWindows(
            CapturePriority.targets(in: displayedWindows, visible: ids, selectedIndex: selectedIndex)
        )
    }

    /// Captures land a few at a time; rebuild the view once per run-loop pass, not per image.
    private func scheduleSwitcherViewUpdate() {
        guard !viewUpdateScheduled else { return }
        viewUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.viewUpdateScheduled = false
            if self?.isShowingSwitcher == true { self?.updateSwitcherView() }
        }
    }

    /// The opening shortcut moves away from the foreground window, just like later Tabs.
    static func initialSelection(in windows: [WindowInfo], foregroundWindowID: CGWindowID?, backwards: Bool) -> Int {
        guard !windows.isEmpty else { return 0 }
        guard let index = windows.firstIndex(where: { $0.id == foregroundWindowID }) else {
            return backwards ? windows.count - 1 : 0
        }
        return (index + (backwards ? -1 : 1) + windows.count) % windows.count
    }

    private func makeRootView() -> WindowSwitcherView {
        WindowSwitcherView(
            windows: displayedWindows,
            selectedIndex: selectedIndex,
            matchingWindowCount: matchingWindowCount,
            onSelect: { [weak self] selectedWindow in
                self?.activateWindow(selectedWindow)
            },
            searchQuery: searchQuery,
            isPersistentSearch: isPersistentSearch,
            presentationID: presentationID,
            onCloseWindow: { [weak self] window in
                self?.closeWindow(window)
            },
            onMinimizeWindow: { [weak self] window in
                self?.minimizeWindow(window)
            },
            onVisibleWindowsChanged: { [weak self] ids in
                self?.updateVisibleWindows(ids)
            },
            panelWidth: panelWidth,
            onSearchChanged: { [weak self] in self?.replaceSearchQuery($0) },
            onSearchRequested: { [weak self] in self?.beginPersistentSearch() },
            onSearchFieldReady: { [weak self] in self?.focusSearchField($0) },
            onNavigate: { [weak self] backwards in
                if backwards { self?.selectPrevious() } else { self?.selectNext() }
            },
            onActivate: { [weak self] in self?.activateSelectedWindow() },
            onCancel: { [weak self] in self?.hideSwitcher() }
        )
    }

    private func displaySwitcherWindow() {
        if switcherWindow == nil {
            switcherWindow = SwitcherWindow()
        }

        guard let window = switcherWindow else { return }

        // Reuse the hosting controller across activations. Recreating it rebuilds the whole
        // SwiftUI hierarchy on every Cmd+Tab, and the old one stays alive anyway for as long
        // as the window holds it as its contentViewController.
        if hostingController == nil {
            hostingController = NSHostingController(rootView: makeRootView())
            window.contentViewController = hostingController
        } else {
            hostingController?.rootView = makeRootView()
        }

        let contentSize = hostingController?.view.fittingSize ?? NSSize(width: 800, height: 400)
        window.setContentSize(NSSize(width: panelWidth, height: contentSize.height))

        // Center the window on screen (both horizontally and vertically)
        if let switcherWindow = window as? SwitcherWindow {
            switcherWindow.centerOnScreen(presentationScreen)
        } else {
            window.center()
        }

        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Selection

    private func selectNext() {
        let count = displayedWindows.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + 1) % count
        logger.info("Advanced to window index: \(self.selectedIndex)")
        updateSwitcherView()
    }

    private func selectPrevious() {
        let count = displayedWindows.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex - 1 + count) % count
        logger.info("Went back to window index: \(self.selectedIndex)")
        updateSwitcherView()
    }

    private func updateSwitcherView() {
        guard hostingController != nil else { return }

        // Reuse existing hosting controller - just update the root view
        hostingController?.rootView = makeRootView()

        // Don't resize window when just changing selection - keep the same size
        // This prevents shaking/jittering when cycling through windows
        // The scroll view will handle showing the selected window
    }

    private func activateSelectedWindow() {
        let visible = displayedWindows
        guard isShowingSwitcher, selectedIndex >= 0, selectedIndex < visible.count else {
            hideSwitcher()
            return
        }

        activateWindow(visible[selectedIndex])
    }

    private func activateWindow(_ window: WindowInfo) {
        let previousApp = previousFrontmostApp
        // Restoring the previous app first would race the target's activation.
        hideSwitcher(restoringFocus: .none)
        if !windowManager.activateWindow(window) {
            restoreFocus(to: previousApp)
        }
    }

    func hideSwitcher(restoringFocus restoration: FocusRestoration = .immediate) {
        logger.info("Hiding switcher")
        actionRefreshTimer?.invalidate()
        actionRefreshTimer = nil
        pendingWindowActions.removeAll()
        visibleWindowIDs.removeAll()
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        globalClickMonitor = nil
        localClickMonitor = nil
        isShowingSwitcher = false
        isPersistentSearch = false
        isTrackingMenu = false
        searchField = nil
        keyboardMonitor.isShowingSwitcher = false
        searchQuery = "" // Reset search on hide
        selectedIndex = 0
        switcherWindow?.orderOut(nil)
        // Stop thumbnail caching when switcher is hidden
        windowManager.stopCacheRefresh()
        let previousApp = previousFrontmostApp
        previousFrontmostApp = nil
        switch restoration {
        case .immediate:
            restoreFocus(to: previousApp)
        case .afterPendingActivation:
            // The global monitor sees the click before its activation reaches us, so we still
            // look frontmost. Decide once it has landed, or we would steal focus from that app.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, !self.isShowingSwitcher else { return }
                self.restoreFocus(to: previousApp)
            }
        case .none:
            break
        }
    }

    // MARK: - Direct Window Access

    private func handleNumberKey(_ number: Int) {
        guard isShowingSwitcher else { return }

        // Index the visible list — the number badges are drawn over the filtered windows.
        let visible = displayedWindows
        guard number >= 0 && number < visible.count else {
            logger.warning("Number key \(number + 1) pressed but only \(visible.count) windows shown")
            return
        }

        logger.info("Activating window \(number + 1) via number key")
        activateWindow(visible[number])
    }

    // MARK: - Window Actions

    func closeWindow(_ window: WindowInfo) {
        logger.info("Closing window: \(window.title)")
        windowManager.closeWindow(window)
        awaitWindowAction(window, action: .close)
    }

    func minimizeWindow(_ window: WindowInfo) {
        logger.info("Minimizing window: \(window.title)")
        windowManager.minimizeWindow(window)
        awaitWindowAction(window, action: .minimize)
    }

    private func awaitWindowAction(_ window: WindowInfo, action: WindowAction) {
        pendingWindowActions[window.id] = action
        // AX success means the request was accepted; an app may still show a save prompt.
        if actionRefreshTimer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.reconcilePendingWindowActions()
            }
            actionRefreshTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        reconcilePendingWindowActions()
    }

    func reconcilePendingWindowActions() {
        guard isShowingSwitcher, !pendingWindowActions.isEmpty,
              let visibleIDs = windowManager.onScreenWindowIDs() else { return }
        var removedIDs: Set<CGWindowID> = []
        var confirmedMinimizations: Set<CGWindowID> = []
        for index in windows.indices {
            let window = windows[index]
            guard let action = pendingWindowActions[window.id] else { continue }
            if window.isMinimized {
                if windowManager.accessibilityWindowExists(window) == false { removedIDs.insert(window.id) }
            } else if !visibleIDs.contains(window.id) {
                if action == .minimize, userDefaults.bool(forKey: PreferenceKeys.includeMinimizedWindows) {
                    if let minimized = windowManager.minimizedVersion(of: window) {
                        windows[index] = minimized
                        confirmedMinimizations.insert(window.id)
                    } else if windowManager.accessibilityWindowExists(window) == false {
                        removedIDs.insert(window.id)
                    }
                    // CG can stop reporting a window before AX confirms minimization. A nil
                    // AX result is inconclusive: retain both the card and the pending action.
                } else {
                    removedIDs.insert(window.id)
                }
            }
        }
        finishPendingWindowActions(confirmedMinimizations)
        if !confirmedMinimizations.isEmpty {
            updateVisibleWindows(visibleWindowIDs)
            updateSwitcherView()
        }
        guard !removedIDs.isEmpty else { return }
        let selectedID = displayedWindows.indices.contains(selectedIndex) ? displayedWindows[selectedIndex].id : nil
        windows.removeAll { removedIDs.contains($0.id) }
        finishPendingWindowActions(removedIDs)
        let remaining = displayedWindows
        guard !remaining.isEmpty else {
            hideSwitcher()
            return
        }
        selectedIndex = remaining.firstIndex { $0.id == selectedID } ?? min(selectedIndex, remaining.count - 1)
        updateSwitcherView()
    }

    private func finishPendingWindowActions(_ ids: Set<CGWindowID>) {
        for id in ids { pendingWindowActions[id] = nil }
        if pendingWindowActions.isEmpty {
            actionRefreshTimer?.invalidate()
            actionRefreshTimer = nil
        }
    }

    deinit {
        logger.info("SwitcherCoordinator deallocating")
        keyboardMonitor.stopMonitoring()
        for observer in menuObservers { NotificationCenter.default.removeObserver(observer) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let timer = actionRefreshTimer {
            DispatchQueue.main.async { timer.invalidate() }
        }
        switcherWindow?.close()
    }
}

extension SwitcherCoordinator {
    // MARK: - Focus and Outside Clicks

    enum FocusRestoration {
        /// Cancelled: hand focus back to the app that was frontmost before the switcher opened.
        case immediate
        /// Dismissed by a click elsewhere, which may itself be activating another app.
        case afterPendingActivation
        /// Another window is being activated in its place.
        case none
    }

    /// Reactivates `app` only if the switcher itself is still holding focus.
    private func restoreFocus(to app: NSRunningApplication?) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let app, !app.isTerminated, app.processIdentifier != ownPID,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID else { return }
        app.activate(options: [.activateIgnoringOtherApps])
    }

    private func monitorOutsideClicks() {
        guard globalClickMonitor == nil else { return }
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
            guard self?.isTrackingMenu == false else { return }
            self?.hideSwitcher(restoringFocus: .afterPendingActivation)
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            // A click in another of our own windows (e.g. Settings) is meant for that window.
            if let self, !self.isTrackingMenu, event.window !== self.switcherWindow {
                self.hideSwitcher(restoringFocus: .none)
            }
            return event
        }
    }

    private func observeContextMenus() {
        let center = NotificationCenter.default
        menuObservers = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification,
                               object: nil,
                               queue: .main) { [weak self] _ in
                guard let self, self.isShowingSwitcher else { return }
                self.isTrackingMenu = true
                self.keyboardMonitor.setMenuTracking(true)
                self.keyboardMonitor.pinSearch()
                self.isPersistentSearch = true
                self.monitorOutsideClicks()
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification,
                               object: nil,
                               queue: .main) { [weak self] _ in
                guard let self, self.isTrackingMenu else { return }
                self.isTrackingMenu = false
                self.keyboardMonitor.setMenuTracking(false)
                // Let the menu finish dispatching its action before rebuilding its source view.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isShowingSwitcher else { return }
                    self.updateSwitcherView()
                    if let field = self.searchField { self.focusSearchField(field) }
                }
            }
        ]
    }
}

extension SwitcherCoordinator {
    // MARK: - Search Handling

    private func handleCharacterInput(_ character: String) {
        guard isShowingSwitcher else { return }

        let printable = character.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        replaceSearchQuery(searchQuery + String(String.UnicodeScalarView(printable)))
    }

    private func handleBackspace() {
        guard isShowingSwitcher, !searchQuery.isEmpty else { return }

        replaceSearchQuery(String(searchQuery.dropLast()))
    }

    func replaceSearchQuery(_ query: String) {
        guard isShowingSwitcher else { return }
        searchQuery = query
        selectedIndex = 0
        updateSwitcherView()
        updateVisibleWindows(visibleWindowIDs)
    }

    private func beginPersistentSearch() {
        guard isShowingSwitcher else { return }
        keyboardMonitor.pinSearch()
        isPersistentSearch = true
        monitorOutsideClicks()
        updateSwitcherView()
        if let searchField { focusSearchField(searchField) }
    }

    private func focusSearchField(_ field: NSSearchField) {
        guard isShowingSwitcher, isPersistentSearch, field.window === switcherWindow else { return }
        searchField = field
        NSApp.activate(ignoringOtherApps: true)
        switcherWindow?.makeKeyAndOrderFront(nil)
        switcherWindow?.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = true
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            keyboardMonitor.setNativeSearchReady(true)
        }
    }
}
