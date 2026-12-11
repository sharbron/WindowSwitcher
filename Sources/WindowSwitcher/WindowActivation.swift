import Cocoa
import ApplicationServices
import os.log

/// The AppKit and accessibility operations for bringing an exact window forward.
enum WindowActivation {
    private static let logger = Logger(subsystem: "com.windowswitcher", category: "WindowActivation")

    /// Upper bound, in seconds, for any accessibility request this process makes.
    static let globalAccessibilityTimeout: Float = 0.3

    /// Caps every AX request, including ones on window and button elements that never had a
    /// per-element timeout set. Without it those use the system default of about six seconds,
    /// so one hung app could freeze the switcher. Call once at launch.
    static func configureGlobalAccessibilityTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), globalAccessibilityTimeout)
    }

    /// Unhides and activates the app, which raises whichever window it considers main.
    @discardableResult
    static func activateApplication(_ app: NSRunningApplication) -> Bool {
        if app.isHidden { app.unhide() }
        if #available(macOS 14.0, *), NSApp?.isActive == true {
            NSApp.yieldActivation(to: app)
            return app.activate(from: .current, options: [])
        }
        return app.activate(options: [.activateIgnoringOtherApps])
    }

    /// Focuses the given accessibility window
    static func requestFocus(_ axWindow: AXUIElement, for app: NSRunningApplication) {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)
        AXUIElementSetMessagingTimeout(axWindow, 0.2)

        let appResult = activateApplication(app)

        // Set the selected window as main before raising it. Activating the app can restore
        // its previous main window; the verification pass reasserts this window if that races us.
        let frontmostAttr = kAXFrontmostAttribute as CFString
        let frontmostResult = AXUIElementSetAttributeValue(appElement, frontmostAttr, kCFBooleanTrue)
        AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        let focusResult = AXUIElementSetAttributeValue(axWindow, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let raiseResult = AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)

        // Attribute support varies by app. Verify the observed focus separately instead
        // of equating either supported or unsupported setters with the final outcome.
        if !appResult || raiseResult != .success || frontmostResult != .success || focusResult != .success {
            logger.warning(
                """
                Window activation partially failed. \
                App request: \(appResult), \
                Raise: \(raiseResult.rawValue), \
                Frontmost: \(frontmostResult.rawValue), \
                Focus: \(focusResult.rawValue)
                """
            )
        }
    }

    static func hasFocusedWindow(_ window: AXUIElement, in app: NSRunningApplication) -> Bool {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused else { return false }
        return CFEqual(focused, window)
    }
}
