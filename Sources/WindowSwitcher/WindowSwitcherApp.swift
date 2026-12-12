import AppKit
import ApplicationServices

@main
@MainActor
enum WindowSwitcherApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)

        // All windows are opened explicitly by AppState or SwitcherCoordinator. A SwiftUI
        // Settings scene with EmptyView still creates a blank window when the app opens.
        // NSApplication holds its delegate weakly, so retain it for the whole run loop.
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var coordinator: SwitcherCoordinator?
    private var appState: AppState?
    private var healthTimer: Timer?
    private var statusMenuItem: NSMenuItem?
    private var lastHealth: MonitorHealth?

    /// How often the keyboard tap and Accessibility permission are checked. Both checks are
    /// cheap local calls, and a short interval means a re-granted permission works within a second.
    private static let healthCheckInterval: TimeInterval = 1.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything talks to another app: no AX request may block for the system default.
        WindowActivation.configureGlobalAccessibilityTimeout()
        PreferenceKeys.registerDefaults()

        // Create AppState on main actor
        appState = AppState()

        // Create menu bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let menu = NSMenu()
        let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusMenuItem = status
        menu.addItem(status)
        menu.addItem(NSMenuItem(
            title: "Restart Keyboard Monitoring",
            action: #selector(restartMonitoring),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(
            title: "About",
            action: #selector(showAbout),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(
            title: "Preferences...",
            action: #selector(showPreferences),
            keyEquivalent: ","
        ))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(
            title: "Quit",
            action: #selector(quit),
            keyEquivalent: "q"
        ))

        statusItem?.menu = menu

        // Initialize the coordinator
        coordinator = SwitcherCoordinator()

        startHealthMonitoring()
    }

    /// Starts the event tap and keeps it working for the life of the app.
    ///
    /// The tap cannot be created until the user approves the app, and approval happens *after*
    /// launch. It can also stop working later: the permission can be revoked and restored, a
    /// rebuilt binary can lose it, and the system can disable the tap. The periodic check covers
    /// every one of those, so Cmd+Tab recovers without a relaunch.
    private func startHealthMonitoring() {
        let isTrusted = AXIsProcessTrusted()
        if !isTrusted {
            // Show the system prompt once; the timer picks up the grant when it arrives.
            checkAccessibilityPermissions()
        }
        applyHealth(coordinator?.checkMonitorHealth(isTrusted: isTrusted) ?? .failed)

        let timer = Timer(timeInterval: Self.healthCheckInterval, repeats: true) { [weak self] _ in
            guard let self, let coordinator = self.coordinator else { return }
            self.applyHealth(coordinator.checkMonitorHealth(isTrusted: AXIsProcessTrusted()))
        }
        // Common modes, so the check still runs while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func applyHealth(_ health: MonitorHealth) {
        // `.restarted` is a one-off transition; it is displayed as running.
        let displayed: MonitorHealth = health == .restarted ? .running : health
        guard displayed != lastHealth else { return }
        lastHealth = displayed

        let presentation = HealthPresentation(displayed)
        if let statusMenuItem { updateStatusItem(statusMenuItem, for: presentation) }
        if let button = statusItem?.button {
            button.image = NSImage(
                systemSymbolName: presentation.symbolName,
                accessibilityDescription: "Window Switcher"
            )
            button.toolTip = presentation.toolTip
        }
    }

    /// Gives the status line an action only while it has somewhere to lead.
    func updateStatusItem(_ item: NSMenuItem, for presentation: HealthPresentation) {
        item.title = presentation.menuTitle
        item.action = presentation.opensSettings ? #selector(openPermissionSettings) : nil
        item.target = presentation.opensSettings ? self : nil
        item.isEnabled = presentation.opensSettings
    }

    @objc func openPermissionSettings() {
        SettingsLinks.openAccessibility()
    }

    @objc func restartMonitoring() {
        let isTrusted = AXIsProcessTrusted()
        if !isTrusted { checkAccessibilityPermissions() }
        applyHealth(coordinator?.restartMonitoring(isTrusted: isTrusted) ?? .failed)
    }

    @objc func showAbout() {
        Task { @MainActor in
            appState?.openAboutWindow()
        }
    }

    @objc func showPreferences() {
        Task { @MainActor in
            appState?.openPreferencesWindow()
        }
    }

    @objc func quit() {
        NSApplication.shared.terminate(nil)
    }

    func checkAccessibilityPermissions() {
        // Request permissions - macOS will show its own prompt
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options)
    }
}
