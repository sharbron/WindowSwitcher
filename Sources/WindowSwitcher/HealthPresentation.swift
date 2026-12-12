import Foundation

/// System Settings' names for the permissions this app asks for.
enum PermissionName {
    /// macOS 27 renamed the Privacy & Security page that older versions call Accessibility.
    static func accessibility(
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> String {
        macOSMajorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"
    }
}

/// How the menu bar shows the state of keyboard monitoring.
struct HealthPresentation: Equatable {
    let symbolName: String
    let menuTitle: String
    let toolTip: String
    /// Whether choosing the status line opens the permission's page in System Settings.
    let opensSettings: Bool

    init(_ health: MonitorHealth) {
        switch health {
        case .running, .restarted:
            symbolName = "square.3.layers.3d"
            menuTitle = "Cmd+Tab: Active"
            toolTip = "Window Switcher"
            opensSettings = false
        case .waitingForPermission:
            symbolName = "exclamationmark.triangle"
            menuTitle = "Cmd+Tab: Needs Permission — Open Settings…"
            toolTip = "Window Switcher — Cmd+Tab needs permission"
            opensSettings = true
        case .failed:
            symbolName = "exclamationmark.triangle"
            menuTitle = "Cmd+Tab: Not Running"
            toolTip = "Window Switcher — Cmd+Tab is not running"
            opensSettings = false
        }
    }
}
