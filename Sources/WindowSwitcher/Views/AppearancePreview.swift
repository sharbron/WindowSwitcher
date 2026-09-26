import SwiftUI

/// A local sample, rendered with the same card as the switcher. Never captures a user's window.
struct AppearancePreview: View {
    let thumbnailSize: Double
    let useAppIcons: Bool
    let showWindowTitles: Bool
    @Environment(\.colorScheme) private var colorScheme

    @MainActor
    private var sampleWindow: WindowInfo {
        let renderer = ImageRenderer(content: SampleDocumentWindow().environment(\.colorScheme, colorScheme))
        renderer.scale = 2
        return WindowInfo(
            id: 1,
            ownerPID: 0,
            title: "Documents",
            appName: "Finder",
            bounds: CGRect(x: 0, y: 0, width: 640, height: 480),
            layer: 0,
            isOnScreen: true,
            thumbnail: renderer.nsImage,
            appIcon: NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            WindowThumbnailView(
                window: sampleWindow,
                isSelected: true,
                isHovered: false,
                thumbnailWidth: CGFloat(thumbnailSize),
                thumbnailHeight: CGFloat(thumbnailSize * 0.75),
                displayNumber: 1,
                useAppIcon: useAppIcons,
                showWindowTitles: showWindowTitles
            )
            // Reserve enough space for the 300pt card after scaling, without making the
            // controls below it move as the size or title preference changes.
            .scaleEffect(0.65)
            .frame(width: 300, height: 198)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Text("A preview of your switcher")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

/// Simple Finder-like sample content; uses native symbols and colors in either appearance.
struct SampleDocumentWindow: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in
                    Circle().fill(color.opacity(0.85)).frame(width: 10, height: 10)
                }
                Spacer()
                Text("Documents").font(.system(size: 13, weight: .semibold))
                Spacer()
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Favorites").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    Label("Recents", systemImage: "clock")
                    Label("Documents", systemImage: "doc")
                        .foregroundStyle(Color.accentColor)
                    Label("Downloads", systemImage: "arrow.down.circle")
                    Spacer()
                }
                .font(.system(size: 11))
                .padding(14)
                .frame(width: 132, alignment: .leading)
                .background(Color(nsColor: .windowBackgroundColor))
                VStack(spacing: 22) {
                    HStack(spacing: 32) {
                        sampleItem("Projects", symbol: "folder.fill", color: .blue)
                        sampleItem("Work", symbol: "folder.fill", color: .blue)
                        sampleItem("Personal", symbol: "folder.fill", color: .blue)
                    }
                    HStack(spacing: 32) {
                        sampleItem("Notes", symbol: "doc.text", color: .secondary)
                        sampleItem("Ideas", symbol: "doc.text", color: .secondary)
                        sampleItem("Archive", symbol: "folder.fill", color: .blue)
                    }
                    Spacer(minLength: 0)
                }
                .padding(26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .frame(width: 540, height: 360)
    }

    private func sampleItem(_ title: String, symbol: String, color: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundStyle(color)
            Text(title).font(.system(size: 10))
        }
        .frame(width: 70)
    }
}
