import Cocoa
import ApplicationServices

/// An app's AX windows as matcher candidates, and the index of the one it reports as focused.
struct FocusedWindowLayout {
    let candidates: [WindowMatcher.Candidate]
    let focusedIndex: Int
    /// The focused window's window-server ID, when the private lookup can read it.
    var focusedWindowID: CGWindowID?
}

extension WindowManager {
    /// Records the window that just gained focus in `pid` as the most recent one.
    func recordFocusedWindow(in pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier, foregroundApplicationPID() == pid else { return }
        let appWindows = getWindowsViaCoreGraphics().filter { $0.ownerPID == pid }
        // CG lists windows front to back, but its order can lag a focus change between two
        // windows of the same app. The app's own AX focused window is authoritative; CG order is
        // only the fallback when AX can't answer or can't be matched unambiguously.
        let layout = focusedWindowLayout(for: pid)
        let exact = layout?.focusedWindowID.flatMap { id in appWindows.first { $0.id == id } }
        let focused = exact ?? layout.flatMap {
            WindowMatcher.focusedWindow(in: appWindows, candidates: $0.candidates, focusedIndex: $0.focusedIndex)
        }
        guard let window = focused ?? appWindows.first else { return }
        recordWindowActivation(window.id)
        // The window just left is the likeliest Cmd+Tab target; capture it so its card is current.
        if let previous = lastFocusedWindow, previous.id != window.id {
            captureInBackground(previous)
        }
        lastFocusedWindow = window
    }

    func readFocusedWindowLayout(for pid: pid_t) -> FocusedWindowLayout? {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let axWindows = accessibilityWindowsForEnumeration(for: app) else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused,
              let index = axWindows.firstIndex(where: { CFEqual($0, focused) }) else { return nil }
        let candidates = axWindows.map {
            WindowMatcher.Candidate(bounds: axWindowFrame($0), title: axWindowTitle($0))
        }
        return FocusedWindowLayout(
            candidates: candidates,
            focusedIndex: index,
            focusedWindowID: axWindowID(axWindows[index])
        )
    }
}
