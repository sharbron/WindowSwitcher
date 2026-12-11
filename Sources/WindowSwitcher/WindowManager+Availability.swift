import Cocoa

extension WindowManager {
    /// Normal windows only: layer 0 excludes the menu bar, Dock and overlays, and anything under
    /// 100×100pt is a helper window or popup rather than something to switch to.
    static func isSwitchable(layer: Int, bounds: [String: CGFloat]) -> Bool {
        layer == 0 && (bounds["Width"] ?? 0) >= 100 && (bounds["Height"] ?? 0) >= 100
    }

    /// Whether Cmd+Tab would have anything to show. Called on the event tap thread, so it reads
    /// only the window server and UserDefaults (both thread safe), never this object's state.
    /// Minimized windows need AX enumeration, which is too slow here, so with them included
    /// the switcher always opens and its own empty-list path handles the rare miss.
    func hasSwitchableWindows() -> Bool {
        if switchableWindowsIncludeMinimized { return true }
        let options: CGWindowListOption = [.excludeDesktopElements, .optionOnScreenOnly]
        // A failed query is not evidence of an empty desktop; let the switcher decide.
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return true
        }
        if list.contains(where: Self.isSwitchableDescription) { return true }
        guard switchableWindowsIncludeOtherSpaces else { return false }
        return !Self.otherSpaceWindowDescriptions().isEmpty
    }

    /// Cards for windows on Spaces that no display is showing: other desktops and full-screen
    /// apps. Never captured live, so they show the preview taken when they lost focus, or the
    /// app icon. Empty if the private Space queries are unavailable.
    func readOtherSpaceWindows() -> [WindowInfo] {
        Self.otherSpaceWindowDescriptions().compactMap { description in
            guard var window = makeWindowInfo(from: description) else { return nil }
            window.isOnOtherSpace = true
            return window
        }
    }

    /// CG descriptions of switchable windows ordered in on a Space no display is showing.
    ///
    /// The public window list alone can't be used: an app's ordered-out (hidden but kept)
    /// windows are just as off screen as windows on another Space. SkyLight's per-Space query
    /// returns only windows ordered in on those Spaces, which excludes them and minimized ones.
    static func otherSpaceWindowDescriptions() -> [[String: Any]] {
        guard let spaces = SkyLight.hiddenSpaceIDs(), !spaces.isEmpty,
              let ids = SkyLight.orderedInWindowIDs(onSpaces: spaces), !ids.isEmpty,
              let all = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return all.filter { description in
            guard let id = description[kCGWindowNumber as String] as? CGWindowID, ids.contains(id) else {
                return false
            }
            return isSwitchableDescription(description)
        }
    }

    private static func isSwitchableDescription(_ description: [String: Any]) -> Bool {
        guard let layer = description[kCGWindowLayer as String] as? Int,
              let bounds = description[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
        return isSwitchable(layer: layer, bounds: bounds)
    }
}
