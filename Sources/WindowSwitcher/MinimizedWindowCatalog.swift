import Cocoa
import ApplicationServices

/// AX is authoritative for minimized state, including windows absent from the CG list.
final class MinimizedWindowCatalog {
    private var identities: [AXUIElement: CGWindowID] = [:]
    private var nextSyntheticID = CGWindowID.max
    private var syntheticIDs: Set<CGWindowID> = []

    /// True for IDs this catalog invented because CG did not list the window.
    func isSyntheticID(_ id: CGWindowID) -> Bool {
        syntheticIDs.contains(id)
    }

    func windows(manager: WindowManager, excluding onScreen: [WindowInfo]) -> [WindowInfo] {
        var minimized: [WindowInfo] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let elements = manager.accessibilityWindowsForEnumeration(for: app) else { continue }
            let icon = app.icon
            for element in elements {
                AXUIElementSetMessagingTimeout(element, 0.2)
                guard Self.isMinimized(element), let bounds = manager.axWindowFrame(element),
                      bounds.width >= 100, bounds.height >= 100 else { continue }
                minimized.append(WindowInfo(
                    id: 0,
                    ownerPID: app.processIdentifier,
                    title: manager.axWindowTitle(element) ?? "",
                    appName: app.localizedName ?? "Unknown",
                    bounds: bounds,
                    layer: 0,
                    isOnScreen: false,
                    thumbnail: icon,
                    appIcon: icon,
                    isMinimized: true,
                    accessibilityElement: element
                ))
            }
        }
        return identifiedWindows(minimized, cgWindows: allCGWindows(), onScreenIDs: Set(onScreen.map(\.id)))
    }

    /// Assign stable card identities even when CG omits a minimized window entirely.
    func identifiedWindows(
        _ minimized: [WindowInfo], cgWindows: [WindowInfo], onScreenIDs: Set<CGWindowID>
    ) -> [WindowInfo] {
        let realIDs = Set(cgWindows.map(\.id)).union(onScreenIDs)
        var reservedIDs = realIDs.union(identities.values)
        var liveIdentities: [AXUIElement: CGWindowID] = [:]
        var usedIDs: Set<CGWindowID> = []
        let result = minimized.compactMap { window -> WindowInfo? in
            guard let element = window.accessibilityElement else { return nil }
            let candidates = cgWindows.filter { $0.ownerPID == window.ownerPID && !$0.isOnScreen }
            let metadata = candidates.map { WindowMatcher.Candidate(bounds: $0.bounds, title: $0.title) }
            let matchedID = WindowMatcher.matchingIndex(for: window, in: metadata).map { candidates[$0].id }
            let id: CGWindowID
            if let matchedID, !onScreenIDs.contains(matchedID), !usedIDs.contains(matchedID) {
                id = matchedID
            } else if let previous = identities[element], !realIDs.contains(previous), !usedIDs.contains(previous) {
                id = previous
            } else {
                // Never reuse a synthetic ID for a different document during this session.
                while reservedIDs.contains(nextSyntheticID) { nextSyntheticID -= 1 }
                id = nextSyntheticID
                nextSyntheticID -= 1
                syntheticIDs.insert(id)
            }
            reservedIDs.insert(id)
            usedIDs.insert(id)
            liveIdentities[element] = id
            return WindowInfo(
                id: id,
                ownerPID: window.ownerPID,
                title: window.title,
                appName: window.appName,
                bounds: window.bounds,
                layer: 0,
                isOnScreen: false,
                thumbnail: window.thumbnail,
                appIcon: window.appIcon,
                isMinimized: true,
                accessibilityElement: element
            )
        }
        identities = liveIdentities
        return result
    }

    static func isMinimized(_ element: AXUIElement) -> Bool {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &value) == .success &&
            (value as? Bool) == true
    }

    private func allCGWindows() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (info[kCGWindowLayer as String] as? Int) == 0 else { return nil }
            let frame = CGRect(
                x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0
            )
            return WindowInfo(
                id: id,
                ownerPID: pid,
                title: info[kCGWindowName as String] as? String ?? "",
                appName: "",
                bounds: frame,
                layer: 0,
                isOnScreen: (info[kCGWindowIsOnscreen as String] as? Bool) == true,
                thumbnail: nil
            )
        }
    }
}
