import Cocoa

/// Resolves a CG window against AX metadata without choosing arbitrarily among duplicates.
enum WindowMatcher {
    struct Candidate {
        let bounds: CGRect?
        let title: String?
    }

    static func matchingIndex(for window: WindowInfo, in candidates: [Candidate]) -> Int? {
        let boundsMatches = candidates.indices.filter { index in
            guard let bounds = candidates[index].bounds else { return false }
            return abs(bounds.minX - window.bounds.minX) < 5 &&
                abs(bounds.minY - window.bounds.minY) < 5 &&
                abs(bounds.width - window.bounds.width) < 5 &&
                abs(bounds.height - window.bounds.height) < 5
        }
        let titleMatches = candidates.indices.filter {
            !window.title.isEmpty && candidates[$0].title == window.title
        }
        let combined = boundsMatches.filter { titleMatches.contains($0) }
        if combined.count == 1 { return combined.first }
        if combined.count > 1 { return nil }

        // A unique title still identifies a window that moved since enumeration.
        if titleMatches.count == 1 { return titleMatches.first }
        guard titleMatches.isEmpty else { return nil }
        // Bounds alone suffice only when there is no contradictory title information.
        let compatible = boundsMatches.filter {
            titlesAreCompatible(window.title, candidates[$0].title ?? "")
        }
        return compatible.count == 1 ? compatible.first : nil
    }

    /// The CG window that resolves to the focused AX candidate, if exactly one does.
    static func focusedWindow(in windows: [WindowInfo], candidates: [Candidate], focusedIndex: Int) -> WindowInfo? {
        let matches = windows.filter { matchingIndex(for: $0, in: candidates) == focusedIndex }
        return matches.count == 1 ? matches.first : nil
    }

    /// Separators apps use between a window's title and the subtitle they append to it.
    private static let subtitleSeparators = [" – ", " — ", " - "]

    /// Whether two titles can name the same window. Mail's AX title is "All Inboxes – 12 messages"
    /// while the window server reports only "All Inboxes", so a title followed by a subtitle
    /// separator is compatible with the bare title. A plain prefix ("Notes" vs "Notes 2") is not.
    static func titlesAreCompatible(_ lhs: String, _ rhs: String) -> Bool {
        if lhs.isEmpty || rhs.isEmpty || lhs == rhs { return true }
        let (short, long) = lhs.count < rhs.count ? (lhs, rhs) : (rhs, lhs)
        return subtitleSeparators.contains { long.hasPrefix(short + $0) }
    }
}
