import AppKit

enum SwitcherDisplay: String, CaseIterable, Identifiable {
    case activeWindow, pointer, primary
    var id: String { rawValue }
    var title: String {
        switch self {
        case .activeWindow: return "Display with active window"
        case .pointer: return "Display with pointer"
        case .primary: return "Primary display"
        }
    }
}

enum SwitcherPlacement {
    static func screen(preference: String?, foregroundBounds: CGRect?) -> NSScreen? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        switch SwitcherDisplay(rawValue: preference ?? "") ?? .activeWindow {
        case .primary: return primary
        case .pointer:
            return screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
        case .activeWindow:
            guard let foregroundBounds else { return NSScreen.main ?? primary }
            let bounds = appKitBounds(foregroundBounds, primaryHeight: primary.frame.height)
            guard let index = bestScreenIndex(for: bounds, frames: screens.map(\.frame)) else { return primary }
            return screens[index]
        }
    }

    static func appKitBounds(_ bounds: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    static func bestScreenIndex(for window: CGRect, frames: [CGRect]) -> Int? {
        frames.indices.max { first, second in
            let left = window.intersection(frames[first])
            let right = window.intersection(frames[second])
            return area(left) < area(right)
        }
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
}
