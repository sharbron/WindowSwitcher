import CoreGraphics

/// Decides which cards get live captures, and in what order, while the switcher is open.
enum CapturePriority {
    /// Visible, capturable windows, the selected card first and then outward from it — the
    /// selection is the likeliest target, so its preview should be the first to turn fresh.
    static func targets(in shown: [WindowInfo], visible ids: Set<CGWindowID>, selectedIndex: Int) -> [WindowInfo] {
        // Minimized windows and windows on other Spaces aren't on screen to capture.
        let indices = shown.indices.filter {
            ids.contains(shown[$0].id) && !shown[$0].isMinimized && !shown[$0].isOnOtherSpace
        }
        return nearest(indices, to: selectedIndex).map { shown[$0] }
    }

    /// The cards a centred selection will put in view, before layout can say for certain.
    /// `cardsAcross` is the panel width in cards; one extra covers a partly visible edge.
    static func likelyVisible(_ shown: [WindowInfo], around selected: Int, cardsAcross: CGFloat) -> Set<CGWindowID> {
        guard cardsAcross.isFinite, cardsAcross > 0 else { return Set(shown.map(\.id)) }
        let count = min(shown.count, Int(cardsAcross.rounded(.up)) + 1)
        return Set(nearest(shown.indices, to: selected).prefix(count).map { shown[$0].id })
    }

    private static func nearest(_ indices: some Sequence<Int>, to selected: Int) -> [Int] {
        indices.sorted { (abs($0 - selected), $0) < (abs($1 - selected), $1) }
    }
}
