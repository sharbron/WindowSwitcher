import SwiftUI
import AppKit

struct WindowSwitcherView: View {
    /// Selection and filtering belong to the coordinator; render its list in exactly that order.
    let windows: [WindowInfo]
    let selectedIndex: Int
    let matchingWindowCount: Int
    let onSelect: (WindowInfo) -> Void
    let searchQuery: String
    var isPersistentSearch = false
    var presentationID = 0
    let onCloseWindow: ((WindowInfo) -> Void)?
    let onMinimizeWindow: ((WindowInfo) -> Void)?
    var onVisibleWindowsChanged: ((Set<CGWindowID>) -> Void)?
    var panelWidth: CGFloat = 900
    var onSearchChanged: (String) -> Void = { _ in }
    var onSearchRequested: () -> Void = {}
    var onSearchFieldReady: (NSSearchField) -> Void = { _ in }
    var onNavigate: (Bool) -> Void = { _ in }
    var onActivate: () -> Void = {}
    var onCancel: () -> Void = {}

    @AppStorage("thumbnailSize") private var thumbnailSize: Double = 200
    @AppStorage("useAppIcons") private var useAppIcons = false
    @AppStorage("showWindowTitles") private var showWindowTitles = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredWindowID: CGWindowID?
    @State private var visibility = WindowVisibility()

    private var previewHeight: CGFloat { CGFloat(thumbnailSize * 0.75) }
    private var stripHeight: CGFloat { previewHeight + (showWindowTitles ? 104 : 82) }
    private var countLabel: String {
        if windows.count < matchingWindowCount { return "\(windows.count) of \(matchingWindowCount) windows" }
        return "\(matchingWindowCount) window\(matchingWindowCount == 1 ? "" : "s")"
    }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 52)
            Divider().opacity(0.5)
            ZStack {
                if windows.isEmpty {
                    emptyState
                } else {
                    windowStrip.id(presentationID)
                }
            }
            .frame(height: stripHeight)
            Divider().opacity(0.5)
            footer.frame(height: 42)
        }
        .frame(width: panelWidth)
        .background(SwitcherSurface())
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Window Switcher")
    }

    private var header: some View {
        HStack(spacing: 12) {
            if isPersistentSearch {
                SwitcherSearchField(
                    query: searchQuery,
                    onChange: onSearchChanged,
                    onReady: onSearchFieldReady,
                    onNavigate: onNavigate,
                    onActivate: onActivate,
                    onCancel: onCancel
                )
                .frame(height: 28)
            } else {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(searchQuery.isEmpty ? "Windows" : searchQuery)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if !searchQuery.isEmpty {
                    Button { onSearchChanged("") } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Clear search")
                        .accessibilityLabel("Clear search")
                }
                Spacer(minLength: 12)
                Button(action: onSearchRequested) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                        Text("Search")
                        KeyCap(keys: "⌘F")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Keep the switcher open to search (⌘F)")
            }
        }
        .padding(.horizontal, 22)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(searchQuery.isEmpty ? "No Windows" : "No Matching Windows")
                .font(.system(size: 15, weight: .semibold))
            Text(searchQuery.isEmpty ? "Your open windows will appear here." : "Try another window title or app name.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if !searchQuery.isEmpty {
                Button("Clear Search") { onSearchChanged("") }
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var windowStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        windowCard(window, index: index)
                            .id(window.id)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(
                                    key: WindowVisibilityPreference.self,
                                    value: WindowVisibility(
                                        frames: [window.id: geometry.frame(in: .named("windowViewport"))]
                                    )
                                )
                            })
                    }
                }
                .padding(16)
                // Centers cards that don't fill the panel; a longer row still scrolls.
                .frame(minWidth: panelWidth)
            }
            .coordinateSpace(name: "windowViewport")
            .background(GeometryReader { geometry in
                Color.clear.preference(key: WindowVisibilityPreference.self,
                                       value: WindowVisibility(viewport: CGRect(origin: .zero, size: geometry.size)))
            })
            .onPreferenceChange(WindowVisibilityPreference.self) { value in
                visibility = value
                onVisibleWindowsChanged?(value.visibleIDs)
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [visibility.hasPrevious ? .clear : .black, .black],
                                   startPoint: .leading,
                                   endPoint: .trailing).frame(width: 16)
                    Color.black
                    LinearGradient(colors: [.black, visibility.hasNext ? .clear : .black],
                                   startPoint: .leading,
                                   endPoint: .trailing).frame(width: 16)
                }
            }
            .onChange(of: selectedIndex) { _ in scrollToSelection(proxy, animated: true) }
            .onChange(of: windows.map(\.id)) { _ in scrollToSelection(proxy, animated: false) }
            .onAppear { scrollToSelection(proxy, animated: false) }
        }
    }

    private func windowCard(_ window: WindowInfo, index: Int) -> some View {
        WindowThumbnailView(
            window: window,
            isSelected: index == selectedIndex,
            isHovered: hoveredWindowID == window.id,
            thumbnailWidth: CGFloat(thumbnailSize),
            thumbnailHeight: previewHeight,
            displayNumber: index < 9 ? index + 1 : nil,
            useAppIcon: useAppIcons,
            showWindowTitles: showWindowTitles,
            onSelect: { onSelect(window) },
            // Accessibility can't reach a window on another Space, so it can't be closed or minimized.
            onClose: window.isOnOtherSpace ? nil : onCloseWindow.map { action in { action(window) } },
            onMinimize: window.isMinimized || window.isOnOtherSpace
                ? nil : onMinimizeWindow.map { action in { action(window) } }
        )
        .onHover { hoveredWindowID = $0 ? window.id : nil }
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy, animated: Bool) {
        guard windows.indices.contains(selectedIndex) else { return }
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.16) : nil) {
            proxy.scrollTo(windows[selectedIndex].id, anchor: .center)
        }
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            footerContents(compact: false)
            footerContents(compact: true)
        }
        .padding(.horizontal, 22)
    }

    private func footerContents(compact: Bool) -> some View {
        HStack(spacing: 16) {
            Text(countLabel).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            if !windows.isEmpty && (visibility.hasPrevious || visibility.hasNext) {
                HStack(spacing: 2) {
                    navigationButton(backwards: true)
                    navigationButton(backwards: false)
                }
            }
            Spacer(minLength: 8)
            if !windows.isEmpty {
                if !compact { KeyHintView(keys: "⇥", description: "Next") }
                if isPersistentSearch {
                    KeyHintView(keys: "↩", description: "Open")
                } else {
                    KeyHintView(keys: "⌘", description: "Release to open")
                }
            }
            KeyHintView(keys: "esc", description: "Cancel")
        }
    }

    private func navigationButton(backwards: Bool) -> some View {
        Button { onNavigate(backwards) } label: {
            Image(systemName: backwards ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(backwards ? "Previous window" : "Next window")
        .accessibilityLabel(backwards ? "Previous window" : "Next window")
    }
}

struct WindowVisibility: Equatable {
    var frames: [CGWindowID: CGRect] = [:]
    var viewport: CGRect = .zero

    var hasPrevious: Bool { frames.values.contains { $0.minX < viewport.minX - 1 } }
    var hasNext: Bool { frames.values.contains { $0.maxX > viewport.maxX + 1 } }
    var visibleIDs: Set<CGWindowID> {
        Set(frames.filter { _, frame in
            let overlap = frame.intersection(viewport)
            return !overlap.isNull && overlap.width > 0 && overlap.height > 0
        }.keys)
    }
}

struct WindowVisibilityPreference: PreferenceKey {
    static var defaultValue = WindowVisibility()
    static func reduce(value: inout WindowVisibility, nextValue: () -> WindowVisibility) {
        let next = nextValue()
        value.frames.merge(next.frames) { _, new in new }
        if !next.viewport.isEmpty { value.viewport = next.viewport }
    }
}

struct KeyHintView: View {
    let keys: String
    let description: String

    var body: some View {
        HStack(spacing: 5) {
            KeyCap(keys: keys)
            Text(description).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
