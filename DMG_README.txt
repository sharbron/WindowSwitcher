========================================
   WindowSwitcher Installation
========================================

IMPORTANT: macOS Security Notice
---------------------------------
This app is not notarized by Apple yet. macOS will block it by default.

INSTALLATION STEPS:
---------------------------------

1. Drag WindowSwitcher.app to the Applications folder

2. Open Terminal and run this command:

   xattr -cr /Applications/WindowSwitcher.app

3. Launch WindowSwitcher from Applications folder

4. Grant permissions when macOS asks:
   • Accessibility (required) - for Cmd+Tab monitoring
   • Screen Recording (optional) - for window previews

5. If you still see a warning, go to System Settings → Privacy & Security
   and click Open Anyway


ALTERNATIVE METHOD:
---------------------------------
• Try to open the app once, then System Settings → Privacy & Security
  → Open Anyway (right-click → Open no longer offers this on macOS 15+)


WHY THIS HAPPENS:
---------------------------------
This app is not notarized yet (that needs a Developer ID certificate).
macOS blocks non-notarized apps downloaded from the internet as a
security measure. The command above removes the download quarantine
flag - it simply tells macOS "I trust this app."


PERMISSIONS EXPLAINED:
---------------------------------
• Accessibility: Required to intercept Cmd+Tab and activate windows
• Screen Recording: Optional for window previews (uses app icons if denied)


NEED HELP?
---------------------------------
Full documentation: https://github.com/sharbron/WindowSwitcher
Installation guide: See INSTALL.md in the repository
Email: steve.harbron@icloud.com


Thank you for trying WindowSwitcher! 🎉
