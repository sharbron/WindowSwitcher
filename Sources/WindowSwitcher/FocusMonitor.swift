import Cocoa
import ApplicationServices

/// Watches application activation and focus changes within the foreground application.
/// Only one AX observer is needed at a time; background apps cannot change recency.
final class FocusMonitor {
    private var workspaceToken: NSObjectProtocol?
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private let onFocusChanged: (pid_t) -> Void

    init(onFocusChanged: @escaping (pid_t) -> Void) {
        self.onFocusChanged = onFocusChanged
    }

    func start() {
        guard workspaceToken == nil else { return }
        workspaceToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.observeForegroundApplication() }
        observeForegroundApplication()
    }

    func stop() {
        if let workspaceToken { NSWorkspace.shared.notificationCenter.removeObserver(workspaceToken) }
        workspaceToken = nil
        detachObserver()
    }

    private func detachObserver() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedPID = nil
    }

    private func observeForegroundApplication() {
        detachObserver()
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = app.processIdentifier
        var newObserver: AXObserver?
        let result = AXObserverCreate(
            pid,
            { _, _, _, context in
                guard let context else { return }
                let monitor = Unmanaged<FocusMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.focusChanged()
            },
            &newObserver
        )
        if result == .success, let newObserver {
            observer = newObserver
            observedPID = pid
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.2)
            for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
                AXObserverAddNotification(
                    newObserver, appElement, name as CFString, Unmanaged.passUnretained(self).toOpaque()
                )
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .commonModes)
        }
        onFocusChanged(pid)
    }

    private func focusChanged() {
        guard let pid = observedPID,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        // Allow the window server's ordering to settle after the AX notification.
        DispatchQueue.main.async { [weak self] in
            guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            self.onFocusChanged(pid)
        }
    }

    deinit { stop() }
}
