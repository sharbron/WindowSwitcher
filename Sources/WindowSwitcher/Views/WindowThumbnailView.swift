import SwiftUI

struct WindowThumbnailView: View {
    let window: WindowInfo
    let isSelected: Bool
    let isHovered: Bool
    let thumbnailWidth: CGFloat
    let thumbnailHeight: CGFloat
    let displayNumber: Int?
    var useAppIcon = false
    var showWindowTitles = true
    var onSelect: () -> Void = {}
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var title: String {
        window.title.isEmpty || window.title == window.appName ? window.appName : window.title
    }
    private var usesIcon: Bool {
        useAppIcon || window.isMinimized || window.thumbnail == nil || window.thumbnail === window.appIcon
    }
    private var accessibleTitle: String {
        let name = title == window.appName ? title : "\(title), \(window.appName)"
        return window.isMinimized ? "\(name), minimized" : name
    }

    var body: some View {
        VStack(spacing: 10) {
            preview
            labels
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(isHovered ? 0.05 : 0))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : .clear,
                              lineWidth: contrast == .increased ? 2.5 : 1.5)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture(perform: onSelect)
        .help(accessibleTitle)
        .contextMenu {
            Button(window.isMinimized ? "Restore and Open" : "Open Window", action: onSelect)
            if let onMinimize { Button("Minimize", action: onMinimize) }
            if let onClose {
                Divider()
                Button("Close Window", action: onClose)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleTitle)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(.default, onSelect)
        .accessibilityActions {
            if let onMinimize { Button("Minimize", action: onMinimize) }
            if let onClose { Button("Close Window", action: onClose) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isSelected)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
    }

    private var labels: some View {
        HStack(alignment: .top, spacing: 8) {
            if let icon = window.appIcon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 28, height: 28)
                    .padding(.top, showWindowTitles ? 6 : 0)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(showWindowTitles ? title : window.appName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(showWindowTitles ? 2 : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showWindowTitles {
                    Text(window.appName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, showWindowTitles ? 0 : 6)
        }
        .frame(width: thumbnailWidth, height: showWindowTitles ? 46 : 24, alignment: .topLeading)
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            if usesIcon {
                if let icon = window.appIcon ?? window.thumbnail {
                    Image(nsImage: icon)
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: thumbnailHeight * 0.55, height: thumbnailHeight * 0.55)
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                } else {
                    Image(systemName: "macwindow")
                        .font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
                }
            } else if let thumbnail = window.thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit()
            }
        }
        .frame(width: thumbnailWidth, height: thumbnailHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.10), lineWidth: 0.5)
        }
        .overlay(alignment: .topTrailing) {
            if let number = displayNumber {
                Text("⌘\(number)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if window.isMinimized {
                Label("Minimized", systemImage: "minus.square")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .padding(6)
            }
        }
        .overlay(alignment: .topLeading) {
            if isHovered {
                HStack(spacing: 0) {
                    if let onClose {
                        WindowActionButton(symbol: "xmark", help: "Close Window", color: .red, action: onClose)
                    }
                    if let onMinimize {
                        WindowActionButton(symbol: "minus", help: "Minimize Window", color: .yellow, action: onMinimize)
                    }
                }
                .padding(2)
                .background(.regularMaterial, in: Capsule())
                .padding(4)
            }
        }
    }
}

struct WindowActionButton: View {
    let symbol: String
    let help: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.black.opacity(0.75))
                .frame(width: 14, height: 14)
                .background(color, in: Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
