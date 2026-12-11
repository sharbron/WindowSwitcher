# WindowSwitcher - Development Notes

## Project Overview

WindowSwitcher is a native macOS utility that brings Windows-style window switching to Mac. It allows users to switch between individual windows (not just applications) using Cmd+Tab, with live window previews or app icons.

**Platform**: macOS 13.0+ (Ventura and later)
**Language**: Swift 5.9
**Framework**: SwiftUI
**Build System**: Swift Package Manager

## Architecture

### Core Components

1. **WindowSwitcherApp** - Main app entry point and menu bar integration
2. **AppState** - Global state management for preferences and about windows
3. **WindowManager** - Window enumeration, thumbnail caching, and activation
4. **KeyboardMonitor** - CGEvent tap for intercepting Cmd+Tab shortcuts
5. **SwitcherCoordinator** - Orchestrates switching logic and state
6. **WindowSwitcherView** - SwiftUI interface with auto-scrolling support

### File Structure

```
Sources/WindowSwitcher/
├── WindowSwitcherApp.swift      # App entry, menu bar, delegate
├── AppState.swift               # State management
├── WindowInfo.swift             # Window data model & WindowManager
├── SkyLight.swift               # Private Space/window-focus APIs, resolved at runtime
├── ThumbnailCache.swift         # Window preview capture scheduling & caching
├── CapturePriority.swift        # Which cards get live captures, and in what order
├── KeyboardMonitor.swift        # Keyboard event handling
├── SwitcherCoordinator.swift    # Switching orchestration
├── WindowSwitcherView.swift     # Main UI view
├── Info.plist                   # Bundle configuration
├── WindowSwitcher.entitlements  # Required capabilities
└── Views/
    ├── AboutView.swift          # About window
    ├── PreferencesView.swift    # Settings window
    └── SharedComponents.swift   # Reusable UI components
```

## Key Features

### Window Management
- **Layer 0 Filtering**: Only shows normal windows (excludes menu bars, dock, etc.)
- **Size Filtering**: Filters out tiny windows (<100x100 pixels) to remove helper windows
- **Smart Sorting**: Prioritizes windows with titles, then sorts alphabetically by app name
- **Thumbnail Caching**: While open, a live pass every 1 second (skipped while one is running),
  up to 3 captures at once, starting at the selected card and working outward. Capture begins
  from an estimated viewport at open, before SwiftUI reports the real one.
- **Fresh on open**: The window being left at each focus change is captured in the background,
  so the likeliest Cmd+Tab targets are current. The cache is trimmed on enumeration, never
  wiped on open. Command-down prewarms ScreenCaptureKit's window list (rate limited to 2s).
- **Bounded Previews**: ScreenCaptureKit captures at most 640×480px, sized from the CG bounds
  taken at open. The native Retina bitmap would cost ~20MB per window.

### User Experience
- **Auto-Scroll**: Selected window stays centered when navigating many windows
- **Smooth Animations**: 0.2s ease-in-out transitions
- **Compact Layout**: 20px spacing between windows, 32px padding
- **Configurable**: Thumbnail size (150-300px), max windows (5-50)

### Permissions
- **Accessibility**: Required for keyboard monitoring and window activation
- **Screen Recording**: Optional for window previews (falls back to app icons)
- Uses native macOS permission prompts only (no custom alerts)

## Reliability (2026-12-04)

- The keyboard event tap is serviced on `EventTapThread`, not the main run loop. Its callback
  only reads locked state and dispatches to main, so main-thread AX work no longer delays
  system-wide typing or gets the tap disabled for overrunning its budget.
- `WindowActivation.configureGlobalAccessibilityTimeout()` caps every AX request at 0.3s at
  launch. Per-element timeouts did not cover window or button elements, which otherwise wait
  the system default of about 6s on a hung app.
- `AppDelegate` checks `KeyboardMonitor.checkHealth(isTrusted:)` every second for the app's
  lifetime. A disabled tap, or one that outlived a revoked permission, is recreated. The menu
  bar shows the status, with a warning icon and a "Restart Keyboard Monitoring" item.

## Activation Reliability (2026-12-10)

- If the selected card can't be matched to exactly one AX window, `activateWindow` brings its
  app forward (unhiding it) instead of returning you to the previous app. The exact-window
  path is unchanged, and the fallback is not recorded in the order history.
- The Command release that commits a switch is passed through, not consumed. Swallowing it
  left the target app believing Command was held, so its next click acted as Cmd-click.
- Focus history records the app's AX focused window (`WindowManager+FocusHistory.swift`),
  matched back to its CG window. CG's front-to-back order can lag a switch between two
  windows of the same app, so it is only the fallback.
- Order history is stamped with the kernel boot time (`HistoryEpoch`) and discarded on load if
  it came from another boot, because window IDs are reissued after a restart. History saved
  before this change has no stamp, so it is discarded once.
- Cmd+Tab passes through to the system app switcher when no window qualifies. The tap asks
  `WindowManager.hasSwitchableWindows()` (a window server read, safe on the tap thread) only
  when opening. With minimized windows enabled it always opens, because finding minimized
  windows needs accessibility calls that are too slow for the tap.

## Other Spaces via private APIs (2026-12-10)

`SkyLight.swift` wraps private window-server (SkyLight) and HIServices calls, the same ones
AltTab uses. Every symbol is resolved with `dlsym`, never linked. If an update removes one, the
feature it backs turns off instead of the app failing to launch. No new permission or
entitlement is needed. `OtherSpacesTests.testPrivateSpaceQueriesWorkOnThisSystem` fails if the
symbols disappear.

- **Listing** (`WindowManager+Availability.swift`): `CGSCopyManagedDisplaySpaces` gives the
  desktop and full-screen Spaces no display is showing. `CGSCopyWindowsWithOptionsAndTags` with
  option 2 then lists only the windows *ordered in* on them. Ordered-out windows (hidden but
  kept, which apps leave around in large numbers) and minimized windows are excluded, and
  `CGSCopySpacesForWindows` alone cannot do that: a freshly ordered-out window still reports
  its Space. These cards set `isOnOtherSpace`. They are never captured live and show the
  preview taken when they lost focus, or the app icon. They have no close or minimize actions,
  because AX can't reach them. The setting is `includeOtherSpaces`, on by default via
  `PreferenceKeys.registerDefaults()`, with a toggle in General settings.
- **Activation**: an other-Space window, or any window AX can't match, is raised by window ID
  with `_SLPSSetFrontProcessWithOptions` plus two `SLPSPostEventRecordTo` key-window records.
  This switches Space. Bringing the app forward is the last resort. Verified live on the
  current Space (Mail raised its exact window). It could not be verified on a second Space,
  because this Mac had only one.
- **Exact identity**: `_AXUIElementGetWindow` maps an AX element to its CG window ID. Matching
  (`findAccessibilityWindow`, `retainingWindowIdentities`, focus history) tries the exact ID
  first, and bounds/title matching is the fallback.
- Minimized windows on other Spaces are not listed.

## Current Behavior (2026-09-11)

- `FocusMonitor` observes app activation and AX focused/main-window changes within the active app.
  `WindowManager` records those changes continuously and serializes history writes.
- General settings has `includeMinimizedWindows` (default false). `MinimizedWindowCatalog`
  retains exact AX identities, supplies stable card IDs when CG omits a window, and restoration
  must succeed before activation. Ambiguous CG/AX matches are not guessed.
- Cmd+F while the switcher is open keeps search open after Command is released. Enter selects,
  Escape or an outside click cancels, ordinary digits search, and Cmd+1–9 still jumps.
- `ScreenCaptureService` replaces CGWindowListCreateImage. It uses SCScreenshotManager on
  macOS 14+ and a single-frame SCStream with a two-second timeout on macOS 13. Capture size is
  bounded to 640×480 pixels. Viewport geometry controls which cards get live captures.
- Both packaging scripts resolve their project directory. `create_dmg.sh` derives its version
  from the signed bundle and preserves the previous DMG if generation fails. Release automation
  passes APP_VERSION to `create_app.sh` before signing and uses that version for all assets.

- The panel has a fixed header/card/footer layout, two-line window titles, native app icons,
  accent selection, overflow fades, and a no-results state that preserves the panel size.
- Persistent search uses `NSSearchField`. The event tap forwards editing events only to its
  field editor; Tab/Shift+Tab and up/down navigate results, left/right edit text. Menus and
  VoiceOver commands retain their native event routing. Cancelling restores the prior app.
- `SwitcherPlacement` resolves a display before opening. Its default follows the active window;
  `switcherDisplay` may instead be `pointer` or `primary`.
- Appearance settings renders a local sample card, with size presets and no screen capture.
  Its 540×592pt layout keeps every control visible without scrolling. The preview has a fixed
  footprint, and Small / Medium / Large / Custom presets stay on one row at every supported size.
  The panel respects Reduce Motion, Reduce Transparency and Increase Contrast. Window cards
  expose accessible names, selected state, open, minimize and close actions.

## Recent Improvements (2026-08-29)

### Native macOS Settings
0. ✅ **Tabbed Settings window** — Preferences was one 1414pt scroll behind a large decorative
   header. It is now a `TabView` (General / Appearance / Shortcuts / Permissions) of
   `.formStyle(.grouped)` forms, which is the System Settings idiom: grouped rounded sections,
   toggles rendered as switches, sliders with an inline value, and shortcut rows with the
   action leading and the keycap trailing. The window resizes per tab (362–652pt) because it is
   driven by an `NSHostingController` rather than a fixed `contentRect`.

### Correctness Fixes
0. ✅ **Finder windows** — activating a Finder window raised whichever one Finder felt like.
   See "Finder's empty AXWindows" under Known Limitations.

1. ✅ **Window matching by bounds** — `kAXPositionAttribute` returns an opaque `AXValue`, so the
   old `as? CGPoint` cast always failed and bounds matching never once succeeded. Every
   activation silently fell back to exact-title matching, which cannot focus, close, or
   minimize an untitled window. Now unwrapped via `AXValueGetValue`.
2. ✅ **Selection vs. filtering** — `selectedIndex` indexed the unfiltered window list while the
   view rendered a filtered, length-capped one, so searching (or exceeding "max windows to
   show") highlighted one window and activated another. Filtering now lives in
   `SwitcherCoordinator`; `selectedIndex` always addresses `displayedWindows`.
3. ✅ **Event tap recovery** — the tap is now created with `tapDisabledByTimeout` /
   `tapDisabledByUserInput` in its mask and re-enabled when they fire. macOS disables a slow
   tap, which previously killed Cmd+Tab for the rest of the session with no indication.
4. ✅ **First-launch permission** — the event tap is retried once Accessibility is granted
   instead of being attempted once at launch, before the user has had a chance to approve.
   A fresh install no longer requires a manual relaunch.
5. ✅ **Rapid Cmd+Tab+Tab** — the monitor marks the switcher as showing on the tap thread when
   it consumes the shortcut, so a fast second Tab is no longer read against stale state and
   dropped.
6. ✅ **Stuck switcher** — Cmd release is detected from the Tab-pressed flag alone, so a missed
   key-down event can no longer leave the switcher open with no way to commit.
7. ✅ **Fresh thumbnails now appear** — captures taken on open updated the model but never the
   hosting controller's snapshot, so they only showed up after the next keypress.

### Performance & Lifecycle
8. ✅ **Downsampled captures** — see Thumbnail Caching above.
9. ✅ **Bounded capture concurrency** — opening the switcher ran one concurrent global-queue
   capture per window; it is now a single background pass with a generation token for
   cancellation.
10. ✅ **`deinit` trap** — `WindowManager.deinit` formed a `[weak self]` capture, which traps for
    an object already deallocating.
11. ✅ **Cache synchronization** — the thumbnail dictionary was read and written from different
    threads unguarded.
12. ✅ **Hosting controller reuse** — no longer rebuilt on every activation.
13. ✅ **O(n² log n) sort** — recency ordering did a linear `firstIndex(of:)` per comparison;
    now indexed once into a dictionary.
14. ✅ **Per-render lookups removed** — app icons are resolved once during enumeration rather
    than by an `NSRunningApplication` call inside a SwiftUI `body`.

### Test & Lint Repair
15. ✅ **Test suite compiles and passes** — it referenced `KeyboardMonitor.selectedIndex`, which
    no longer exists (7 compile errors), and once fixed, crashed with SIGTRAP in
    `testConcurrentWindowListUpdates`. That test wrote `@Published` state from 50 concurrent
    queues and asserted it "should not crash"; the coordinator is main-thread-confined, so the
    test has been replaced with ones that exercise the real contract.
16. ✅ **SwiftLint clean** — was 1 error + 4 warnings.

## Recent Improvements (2025-11-08)

### Major Features Added
1. ✅ **Search & Filter** - Type to search windows by title or app name in real-time
2. ✅ **Direct Window Access** - Cmd+1-9 to jump directly to windows 1-9 with visual badges
3. ✅ **Window Actions** - Close or minimize windows directly from switcher (hover actions)
4. ✅ **Off-Screen Fix** - Added scroll indicators and window count display for many windows

### Bug Fixes (2025-11-08)
1. ✅ **Thread Safety** - Added NSLock protection for windowActivationOrder array
2. ✅ **Force Unwrapping** - Replaced unsafe force unwraps with safe optional binding in AppState
3. ✅ **Method Refactoring** - Split 95-line activateWindow into 8 focused methods
4. ✅ **Reset to Defaults** - Now properly clears UserDefaults before resetting values
5. ✅ **Preferences Documentation** - Updated keyboard shortcuts section with all new features

### Previous Improvements (2025-10-16)
1. ✅ **Launch at Login** - Implemented using `SMAppService` (macOS 13+)
2. ✅ **Window Activation** - Added title matching fallback for better reliability
3. ✅ **Permission Handling** - Removed confusing custom alerts, use native macOS prompts
4. ✅ **Auto-Scroll Navigation** - ScrollViewReader keeps selected window centered
5. ✅ **Window Filtering** - Removes tiny/irrelevant windows, smart sorting
6. ✅ **Compact Layout** - Reduced spacing for better multi-window experience

### Code Quality & Testing
- ✅ **Test Suite**: 221 tests covering WindowInfo, AppState, WindowManager, ThumbnailCache,
  KeyboardMonitor, SwitcherCoordinator and Preferences. Verify with `swift test` — the suite
  was unbuildable between 2025-11-08 and 2026-08-29, so treat any coverage figure as stale
  unless you have just run it.
- ✅ **SwiftLint**: Integration with passing checks
- ✅ **Documentation**: Added TEST_PLAN.md and Tests/README.md
- ✅ **Git**: Clean commit history with descriptive messages

## Building the App

### Requirements
- Xcode 15.0+
- macOS 13.0+ (Ventura)
- SwiftLint (optional): `brew install swiftlint`

### Build Commands

```bash
# Build, bundle, and install to /Applications (recommended)
./create_app.sh

# Build and bundle without installing
./create_app.sh --no-install     # or: SKIP_INSTALL=1 ./create_app.sh

# Install somewhere other than /Applications
INSTALL_DIR=~/Applications ./create_app.sh

# Manual build
swift build -c release

# Create DMG for distribution
./create_dmg.sh
```

### Install Step

`create_app.sh` installs to `/Applications` as part of a normal build. It:

- quits any running copy first (a running bundle cannot be replaced safely, and the old
  process would otherwise keep running the old code), and relaunches it afterwards if it
  was running;
- stages the copy next to the target and swaps it in, so a failed copy cannot leave a
  half-written app where the working one used to be;
- uses `ditto` rather than `cp -r`, which preserves the bundle's extended attributes and
  code signature;
- refuses to replace an existing `WindowSwitcher.app` whose bundle identifier is not ours,
  rather than clobbering a name collision;
- warns and leaves the bundle in place if the install directory is not writable — the build
  itself still succeeds.

### Code Signing

`create_app.sh` picks a signing identity automatically, preferring `Developer ID Application`
(the only kind that can be notarized), then `Apple Development`, and falling back to an ad-hoc
signature if neither exists. Override with `SIGN_IDENTITY="..." ./create_app.sh`.

This matters for more than distribution. TCC binds an app's Accessibility grant to its
**designated requirement**, and an ad-hoc signature's requirement *is* the code hash:

```
ad-hoc:  designated => cdhash H"5a568b52..."        # different every build
signed:  designated => identifier "com.harbron.WindowSwitcher" and anchor apple generic
                       and certificate leaf[subject.CN] = "Apple Development: ..."
```

So an ad-hoc build looks like a brand new app to macOS every time and silently loses its
permission — Cmd+Tab just stops working. A signed build keeps it: verified by rebuilding after
a real code change and confirming the CDHash changed while the designated requirement did not.

Signed builds also enable the hardened runtime (`--options runtime`), which notarization
requires and which the app runs fine under. Developer ID builds additionally get `--timestamp`.

Switching signing certificate changes the requirement, so the permission has to be granted
once more after such a switch.

### Build Output
- **App Bundle**: `WindowSwitcher.app` (~880 KB), also installed to `/Applications`
- **DMG**: `WindowSwitcher-1.0.dmg` (for distribution)

## Configuration

### User Preferences (via UserDefaults)

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| `launchAtLogin` | Bool | false | Auto-start on login |
| `showWindowTitles` | Bool | true | Display window titles below thumbnails |
| `thumbnailSize` | Double | 200 | Thumbnail width in points (150-300) |
| `maxWindowsToShow` | Double | 20 | Maximum windows to display (5-50) |
| `useAppIcons` | Bool | false | Use app icons instead of window previews |

### Entitlements Required

None. `WindowSwitcher.entitlements` only records that the app is not sandboxed, and
`create_app.sh` signs without passing it to `codesign`. The app does not send Apple Events, so
it declares neither the automation entitlement nor `NSAppleEventsUsageDescription` (both were
removed 2026-12-10). Its only privacy permissions are Accessibility and, for previews, Screen
Recording.

## Known Limitations

1. **Screen Recording Permission**: Required for window previews. Falls back to app icons if denied.
2. **Window Matching**: Combines bounds (5pt tolerance) and title, rejecting ambiguous matches.
   Minimized windows discovered through AX retain an exact element for actions.
   Some apps add a subtitle to the AX title but not to the CG title. Mail, for example, reports
   "All Inboxes – 12 messages" against CG's "All Inboxes". A title followed by " – ", " — " or
   " - " therefore counts as compatible with the bare title when the bounds also match
   (2026-12-10). Before this change, Mail windows silently failed to activate.
3. **Finder's empty AXWindows**: Finder returns an empty `kAXWindows` array even with windows
   open — the call succeeds and simply returns nothing. Its windows are reachable only as
   `AXWindow`-role children of the app element, so `getAccessibilityWindows` falls back to
   filtering `AXChildren`. Without it, no Finder window could be activated, closed or minimized
   by the switcher. Finder is the only app observed to do this; the fallback is generic.
4. **Protected Windows**: Cannot capture thumbnails of some system windows.
5. **Performance**: May degrade with >50 windows (configurable limit).

## Troubleshooting

### Cmd+Tab Not Working
- Check Accessibility permission: System Settings > Privacy & Security > Accessibility
- The app polls for the permission and starts monitoring on its own once granted; a restart
  should not be necessary
- Check Console.app for error logs from "com.windowswitcher"

### No Window Previews
- Grant Screen Recording permission: System Settings > Privacy & Security > Screen Recording
- Or enable "Use app icons instead of previews" in Preferences
- Restart the app after granting permission

### Some Windows Missing
- Windows <100x100 pixels are filtered out (by design)
- System windows and layer != 0 windows are excluded
- Increase "Max windows to show" in Preferences if needed

## Development Workflow

### Git Workflow
```bash
# Current branch structure
main  # Production-ready code

# Recent commits
3a1695e - Remove custom permission alerts - use native macOS prompts
1fe8568 - Fix window preview and UX issues with many windows
c5667d6 - Fix SwiftLint warnings
23f2ac3 - Initial commit with bug fixes
```

### Testing
```bash
# Run the app locally
open WindowSwitcher.app

# Check for memory leaks
leaks -atExit -- .build/release/WindowSwitcher

# View logs
log stream --predicate 'subsystem == "com.windowswitcher"' --level debug
```

### Code Style
- SwiftLint enforced (clean — no errors or warnings)
- No force unwraps or force casts
- Proper error handling with os.log Logger
- Swift concurrency (@MainActor, async/await) where appropriate

## Distribution

### Unsigned Distribution (Current)
1. Build with `./create_app.sh`
2. Clear quarantine: `xattr -cr WindowSwitcher.app`
3. Ad-hoc code signature applied automatically

Users must run: `xattr -cr /Applications/WindowSwitcher.app` on first install. Notarizing
removes that requirement.

### Signed Distribution (Future)

Local builds are already signed with an **Apple Development** certificate, which is enough to
run on this machine and to keep permissions across rebuilds. Distributing to anyone else needs
a **Developer ID Application** certificate, which is a different certificate type and is not
currently installed — create it in the Apple Developer portal (Certificates > Developer ID
Application) or via Xcode > Settings > Accounts > Manage Certificates, then:

1. `SIGN_IDENTITY="Developer ID Application: ..." ./create_app.sh`
   (the script adds `--options runtime --timestamp` automatically for Developer ID)
2. Store notarization credentials once:
   `xcrun notarytool store-credentials notarytool --apple-id <id> --team-id <team> --password <app-specific-password>`
3. Notarize: `ditto -c -k --keepParent WindowSwitcher.app WindowSwitcher.zip` then
   `xcrun notarytool submit WindowSwitcher.zip --keychain-profile notarytool --wait`
4. Staple: `xcrun stapler staple WindowSwitcher.app`

Without notarization, other users still get a Gatekeeper warning; the `xattr -cr` workaround in
README/INSTALL is only needed until then.

## Future Enhancements

### Potential Features
- [ ] Customizable keyboard shortcuts (primary shortcuts)
- [ ] Window preview zoom on hover
- [x] Continuous recently used window ordering
- [x] Native light/dark appearance and system accessibility display preferences
- [ ] Per-app window filtering rules
- [ ] Export/import preference settings
- [ ] Window statistics (show filtered count)
- [ ] Cmd+0 to access window 10+ (if more than 9 windows)
- [ ] Fuzzy search algorithm (beyond simple substring matching)
- [ ] Window grouping by workspace/display

### Technical Debt
- ✅ ~~Add unit tests for WindowManager and KeyboardMonitor~~ (COMPLETED)
- ✅ ~~Consider refactoring activateWindow~~ (COMPLETED - split into 8 methods)
- [x] Migrate preview capture to ScreenCaptureKit while retaining macOS 13 support.
- [ ] Consider annotating `SwitcherCoordinator` as `@MainActor` to make its main-thread
      confinement compiler-enforced rather than conventional.
- [ ] Add integration tests for permission handling
- [ ] Document public APIs with doc comments
- [ ] Add performance benchmarks for thumbnail capture
- [ ] Consider caching strategies for very large window counts (50+)

## Resources

### Documentation
- [Swift Package Manager](https://swift.org/package-manager/)
- [macOS Accessibility API](https://developer.apple.com/documentation/applicationservices/axuielement_h)
- [CGEvent Tap Guide](https://developer.apple.com/documentation/coregraphics/quartz_event_services)
- [SMAppService Documentation](https://developer.apple.com/documentation/servicemanagement/smappservice)

### Similar Projects
- [AltTab](https://github.com/lwouis/alt-tab-macos) - Open source macOS window switcher
- [Witch](https://manytricks.com/witch/) - Commercial window switcher
- [Contexts](https://contexts.co/) - Window & app switcher for macOS

## Contact

**Author**: Steven Harbron
**Email**: steve.harbron@icloud.com
**GitHub**: [@sharbron](https://github.com/sharbron)
**License**: MIT

---

*Last Updated: 2026-08-29*
*Project Version: 1.0 (CFBundleShortVersionString)*
