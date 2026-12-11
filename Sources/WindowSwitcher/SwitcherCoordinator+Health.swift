import Foundation

extension SwitcherCoordinator {
    // MARK: - Keyboard Monitor Health

    /// Verifies the keyboard tap still works and recreates it if not. Called periodically, so a
    /// revoked-then-restored permission or a system-disabled tap recovers without a relaunch.
    @discardableResult
    func checkMonitorHealth(isTrusted: Bool) -> MonitorHealth {
        let health = keyboardMonitor.checkHealth(isTrusted: isTrusted)
        switch health {
        case .running:
            windowManager.startTrackingFocus()
        case .restarted:
            windowManager.startTrackingFocus()
            // The gesture that opened the panel went to the dead tap; its Cmd release never will.
            if isShowingSwitcher { hideSwitcher() }
        case .waitingForPermission, .failed:
            break
        }
        return health
    }

    /// Discards the current tap and creates a new one. For the menu's manual recovery item.
    @discardableResult
    func restartMonitoring(isTrusted: Bool) -> MonitorHealth {
        if isShowingSwitcher { hideSwitcher() }
        keyboardMonitor.stopMonitoring()
        return checkMonitorHealth(isTrusted: isTrusted)
    }
}
