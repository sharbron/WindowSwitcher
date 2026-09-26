import SwiftUI

struct AboutView: View {
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 80, height: 80)
            VStack(spacing: 5) {
                Text("Window Switcher")
                    .font(.system(size: 20, weight: .semibold))
                Text("Version \(appVersion)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text("Your windows, one shortcut away.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            Divider().padding(.vertical, 4)
            ShortcutList(shortcuts: SwitcherShortcuts.essentials)
            Divider().padding(.vertical, 4)
            Text("Created by Steven Harbron")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                if let url = URL(string: "https://github.com/sharbron/WindowSwitcher") {
                    Link("GitHub", destination: url)
                }
                if let url = URL(string: "mailto:steve.harbron@icloud.com") {
                    Link("Contact", destination: url)
                }
            }
            .font(.system(size: 11))
        }
        .padding(28)
        .frame(width: 380)
    }
}
