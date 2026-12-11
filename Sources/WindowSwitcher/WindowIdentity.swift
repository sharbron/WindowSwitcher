import Cocoa
import ApplicationServices

extension WindowManager {
    /// Bind the snapshot to exact AX elements before titles or positions can change. Read each
    /// application's AX list once, and never attach one element to two different CG windows.
    func retainingWindowIdentities(in snapshot: [WindowInfo]) -> [WindowInfo] {
        var result = snapshot
        let groups = Dictionary(grouping: snapshot.indices, by: { snapshot[$0].ownerPID })
        for (pid, indices) in groups {
            guard indices.contains(where: { snapshot[$0].accessibilityElement == nil && !snapshot[$0].isOnOtherSpace }),
                  let app = NSRunningApplication(processIdentifier: pid),
                  let elements = accessibilityWindowsForEnumeration(for: app) else { continue }
            let candidates = elements.map { element in
                AXUIElementSetMessagingTimeout(element, 0.2)
                return WindowMatcher.Candidate(bounds: axWindowFrame(element), title: axWindowTitle(element))
            }
            let windowIDs = elements.map(axWindowID)
            var matches: [Int: AXUIElement] = [:]
            for index in indices {
                if let element = snapshot[index].accessibilityElement {
                    matches[index] = element
                } else if snapshot[index].isOnOtherSpace {
                    // AX can't see other Spaces; a bounds/title match here would be another window.
                    continue
                } else if let exact = windowIDs.firstIndex(of: snapshot[index].id) {
                    matches[index] = elements[exact]
                } else if let match = WindowMatcher.matchingIndex(for: snapshot[index], in: candidates) {
                    matches[index] = elements[match]
                }
            }
            let counts = Dictionary(grouping: Array(matches.values), by: { $0 }).mapValues(\.count)
            for (index, element) in matches where counts[element] == 1 {
                result[index].accessibilityElement = element
            }
        }
        return result
    }
}
