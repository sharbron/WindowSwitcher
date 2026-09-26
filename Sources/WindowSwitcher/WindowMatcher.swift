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
        guard titleMatches.isEmpty, boundsMatches.count == 1, let index = boundsMatches.first else {
            return nil
        }
        // Bounds alone suffice only when there is no contradictory title information.
        let candidateTitle = candidates[index].title ?? ""
        return window.title.isEmpty || candidateTitle.isEmpty ? index : nil
    }
}
