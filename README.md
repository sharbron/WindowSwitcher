# Window Switcher

A native macOS utility that brings Windows-style window switching to Mac - switch between individual windows instead of just applications.

![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Platform](https://img.shields.io/badge/platform-macOS%2013.0%2B-lightgrey.svg)
![Swift](https://img.shields.io/badge/swift-5.9-orange.svg)

## Features

- 🪟 **Window-Level Switching** - See and switch between all open windows, not just applications
- 🖼️ **Live Previews** - Visual thumbnails of each window for easy identification
- ⌨️ **Native Cmd+Tab Override** - Seamlessly replaces the default macOS app switcher
- 🔍 **Real-Time Search** - Press Cmd+F in the switcher to keep it open, release Command, and type
- **Recent Windows** - Focus changes made by clicking or using other shortcuts update the switching order
- **Minimized Windows** - Optionally include minimized windows and restore them when selected
- 🎯 **Direct Window Access** - Press Cmd+1-9 to jump directly to windows with visual badges
- 🎬 **Window Actions** - Close or minimize windows with hover buttons (no need to switch first)
- 📊 **Smart Window Management** - Auto-scroll navigation, window count display, scroll indicators
- 🎨 **Smart Window Filtering** - Removes tiny/irrelevant windows, intelligent sorting
- ⚙️ **Customizable Settings** - Adjust thumbnail size, max windows, and display options
- 🚀 **Launch at Login** - Optionally start automatically when you log in
- ⚡ **Lightweight** - Native performance with minimal resource usage (~20MB RAM)

## Installation

### Download (Easiest)

1. Download the latest [WindowSwitcher DMG](https://github.com/sharbron/WindowSwitcher/releases/latest) (`WindowSwitcher-<version>.dmg`)
2. Open the DMG file
3. Drag WindowSwitcher to Applications
4. **IMPORTANT:** Run this command in Terminal:
   ```bash
   xattr -cr /Applications/WindowSwitcher.app
   ```
5. Launch from Applications
6. Grant Accessibility and Screen Recording permissions when prompted

⚠️ **This app is not notarized by Apple yet.** macOS will block it without the command above. See [INSTALL.md](INSTALL.md) for detailed instructions and alternatives.

**Why the extra step?** macOS only opens downloaded apps without a warning once Apple has notarized them, which needs a Developer ID certificate. Until then, the command above removes the download quarantine flag — it tells macOS "I trust this app."

### Build from Source

#### Prerequisites
- Xcode 15.0+
- macOS 13.0 (Ventura) or later
- SwiftLint (optional, for code quality):
  ```bash
  brew install swiftlint
  ```

#### Building

```bash
cd WindowSwitcher
swift build -c release
./create_app.sh
```

This creates `WindowSwitcher.app` ready to install.

## Usage

### Basic Navigation
1. Press `Cmd+Tab` to open the window switcher
2. Keep holding `Cmd` and press `Tab` to cycle through windows
3. Press `Shift+Tab` while holding `Cmd` to cycle backwards
4. Release `Cmd` to activate the selected window
5. Press `Esc` to cancel without switching

### Advanced Features
- **Search**: Press `Cmd+F` while the switcher is open, then release `Cmd` and type. Ordinary digits become search text. Press `Enter` to select, or `Esc` (or click outside) to cancel.
- **Quick Search**: Keep holding `Cmd` and type; releasing `Cmd` activates the result. `Cmd+F` is reserved for keeping search open.
- **Search Navigation**: Use `Tab`, `Shift+Tab`, or the up/down arrow keys in persistent search. Left/right arrows move the text caret; during quick switching they navigate windows.
- **Minimized Windows**: Enable “Include minimized windows” in General settings. These cards show a Minimized badge and use app icons. Selecting one restores it.
- **Direct Access**: Press `Cmd+1` through `Cmd+9` to jump to specific windows
- **Window Actions**: Hover over a card for the close (×) and minimize (−) controls, or right-click for a native window menu.
- **Edit Search**: Persistent search uses a native field with text selection, punctuation, a clear button, and standard `Cmd+A/C/V/X/Z` editing shortcuts. Quick search supports Backspace while Command remains held.
- **Appearance**: Settings includes a live sample card and Compact, Comfortable, and Large preview presets. The switcher follows light/dark appearance, accent color, Reduce Motion, and Reduce Transparency.
- **Multiple Displays**: General settings lets the panel follow the active window, follow the pointer, or stay on the primary display.
- **Settings**: Click the menu bar icon to configure preferences

## Permissions

WindowSwitcher requires two macOS permissions:

### Accessibility (Required)
- Monitor Cmd+Tab keyboard shortcuts
- Activate and focus windows
- Navigate window information

### Screen Recording (Optional)
- Capture window previews/thumbnails
- Falls back to app icons if denied

macOS will prompt you for these permissions on first launch. Enable them in **System Settings → Privacy & Security**.

## Performance

| Metric | Value |
|--------|-------|
| Memory Usage | ~20 MB |
| Startup Time | <0.1s |
| App Size | 519 KB |
| CPU Impact | Minimal |

## How It Works

### Architecture

WindowSwitcher uses native macOS APIs for efficient window management:

- **WindowManager** - Enumerates all windows using macOS Accessibility API and CGWindowList
- **KeyboardMonitor** - Intercepts Cmd+Tab using CGEvent taps to override system behavior
- **SwitcherCoordinator** - Orchestrates the window switching logic and state management
- **WindowSwitcherView** - SwiftUI interface that displays window thumbnails with smooth animations
- **AppState** - Manages application state and window preferences

### Technical Details

- `AXUIElement` API to enumerate and activate windows across all applications
- `CGEvent` taps to intercept Cmd+Tab before the system app switcher activates
- `CGWindowListCopyWindowInfo` for window metadata, with Accessibility enumeration for minimized windows
- `AXObserver` and workspace activation notifications for continuous recency tracking
- ScreenCaptureKit for previews: `SCScreenshotManager` on macOS 14+, a bounded single-frame `SCStream` on macOS 13
- Captures target only cards intersecting the switcher viewport; scrolling, filtering, and closing cancel obsolete work
- SwiftUI for modern, native UI with smooth animations
- Runs as menu bar app (LSUIElement = true) with no Dock icon
- Async thumbnail capture for responsive UI

## Development

### Project Structure

```
WindowSwitcher/
├── Package.swift                    # Swift Package Manager manifest
├── Sources/
│   └── WindowSwitcher/
│       ├── WindowSwitcherApp.swift  # Main app entry point
│       ├── AppState.swift           # State management
│       ├── SwitcherCoordinator.swift # Switching logic coordinator
│       ├── WindowInfo.swift         # Window data structures
│       ├── KeyboardMonitor.swift    # Keyboard event monitoring
│       ├── WindowSwitcherView.swift # Main switcher UI
│       ├── Info.plist               # App bundle configuration
│       └── Views/
│           ├── AboutView.swift      # About window
│           └── PreferencesView.swift # Preferences window
├── .swiftlint.yml                   # SwiftLint configuration
├── .gitignore                       # Git ignore rules
├── create_app.sh                    # Build script
├── create_dmg.sh                    # DMG creation script
├── LICENSE                          # MIT License
└── README.md
```

### Code Quality

This project uses [SwiftLint](https://github.com/realm/SwiftLint) to ensure code quality and consistency.

**Install SwiftLint:**
```bash
brew install swiftlint
```

SwiftLint runs automatically during builds via `create_app.sh`. You can also run it manually:
```bash
swiftlint
```

## Troubleshooting

**Switcher doesn't appear when pressing Cmd+Tab?**
- Ensure Accessibility permission is granted
- Check that the app is running (menu bar icon visible)
- Try restarting the app

**No window previews shown?**
- Grant Screen Recording permission in System Settings
- Or enable "Use app icons instead of previews" in Preferences
- Restart the app after granting permission

**Some windows are missing?**
- Windows smaller than 100x100 pixels are filtered out by design
- System windows and background processes are excluded
- Increase "Max windows to show" in Preferences

## Distribution

### Building for Distribution

```bash
# Build without installing (APP_VERSION=1.2.3 can override the bundle version before signing)
./create_app.sh --no-install

# Create DMG installer
./create_dmg.sh
```

This creates `WindowSwitcher-<app version>.dmg`, reading the version from the signed app bundle, with:
- The app bundle
- A symbolic link to the Applications folder
- Installation instructions

### Code Signing (Optional)

For distribution outside the Mac App Store, sign your app:

```bash
codesign --deep --force --sign "Developer ID Application: Your Name" \
  WindowSwitcher.app
```

For full notarization (required for Gatekeeper approval):
1. Sign with Developer ID certificate
2. Notarize with Apple: `xcrun notarytool submit`
3. Staple the notarization ticket
4. See Apple's [notarization documentation](https://developer.apple.com/documentation/security/notarizing_macos_software_before_distribution)

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## Support

Found a bug or have a feature request? Please open an issue on GitHub.

## Author

**Steven Harbron**
- Email: steve.harbron@icloud.com
- GitHub: [@sharbron](https://github.com/sharbron)

## License

MIT License

Copyright (c) 2025 Steven Harbron

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Acknowledgments

Built with:
- [Swift](https://swift.org/) - Programming language
- SwiftUI - Modern declarative UI framework
- macOS Accessibility API - Window management
- Core Graphics - Window thumbnails

---

*Last Updated: 2026-09-11*
