import SwiftUI
import AppKit

struct SwitcherSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if reduceTransparency || contrast == .increased {
            Color(nsColor: .windowBackgroundColor)
        } else {
            VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
        }
    }
}

class SwitcherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 400),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        // The coordinator owns this window. AppKit must not release it again on close.
        self.isReleasedWhenClosed = false
        self.backgroundColor = .clear
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .stationary]
        self.isMovableByWindowBackground = false
        self.ignoresMouseEvents = false
        self.hasShadow = true
        self.setAccessibilityLabel("Window Switcher")
        self.titlebarAppearsTransparent = true

        // Ensure the content view is transparent and uses rounded corners
        if let contentView = self.contentView {
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = NSColor.clear.cgColor
            contentView.layer?.cornerRadius = 20
            contentView.layer?.cornerCurve = .continuous
            contentView.layer?.masksToBounds = true
        }
    }

    /// Uses the display chosen before the panel is ordered front, so its own focus cannot move it.
    func centerOnScreen(_ target: NSScreen? = nil) {
        guard let screen = target ?? NSScreen.main else {
            center() // Fallback to default centering
            return
        }

        let screenFrame = screen.visibleFrame
        let windowFrame = frame

        let x = screenFrame.origin.x + (screenFrame.width - windowFrame.width) / 2
        let y = screenFrame.origin.y + (screenFrame.height - windowFrame.height) / 2

        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

/// Native macOS visual effect blur view wrapper
struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.wantsLayer = true

        // Configure layer for proper corner radius clipping
        if let layer = view.layer {
            layer.cornerRadius = cornerRadius
            layer.masksToBounds = true
            layer.cornerCurve = .continuous // Smoother, more natural corners
            layer.allowsEdgeAntialiasing = true // Enable anti-aliasing for smooth edges
        }

        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode

        // Update corner radius if changed
        if let layer = nsView.layer {
            layer.cornerRadius = cornerRadius
            layer.masksToBounds = true
            layer.cornerCurve = .continuous
            layer.allowsEdgeAntialiasing = true
        }
    }
}
