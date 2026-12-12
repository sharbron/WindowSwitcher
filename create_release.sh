#!/bin/bash
# Build a universal, Developer ID-signed and notarized DMG that opens on any Mac without
# a Gatekeeper workaround. Does not install or publish anything.
#
# One-time setup: a Developer ID Application certificate in the keychain, and
#   xcrun notarytool store-credentials notarytool

set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

APP="WindowSwitcher.app"
PROFILE="${NOTARY_PROFILE:-notarytool}"

SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
    sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)}"
if [[ "$SIGN_IDENTITY" != "Developer ID Application"* ]]; then
    echo "Error: no Developer ID Application certificate found in the keychain." >&2
    exit 1
fi
export SIGN_IDENTITY

# Check the login before spending time on a build.
if ! xcrun notarytool history --keychain-profile "$PROFILE" > /dev/null; then
    echo "Error: notarization login '$PROFILE' is missing or rejected. Create it with:" >&2
    echo "  xcrun notarytool store-credentials $PROFILE" >&2
    exit 1
fi

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

# notarytool can exit 0 for a rejected submission, so check the reported status.
notarize() {
    local result="$WORK_DIR/result.plist" status id
    echo "Notarizing $(basename "$1") (usually a few minutes)..."
    xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format plist > "$result" || true
    status=$(/usr/libexec/PlistBuddy -c "Print :status" "$result" 2>/dev/null || echo "no response")
    if [ "$status" != "Accepted" ]; then
        echo "Error: notarization failed: $status" >&2
        id=$(/usr/libexec/PlistBuddy -c "Print :id" "$result" 2>/dev/null || true)
        [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
        exit 1
    fi
}

UNIVERSAL=1 ./create_app.sh --no-install

# Staple the app as well as the DMG, so a copied app still opens with no network.
ditto -c -k --keepParent "$APP" "$WORK_DIR/WindowSwitcher.zip"
notarize "$WORK_DIR/WindowSwitcher.zip"
xcrun stapler staple "$APP"

./create_dmg.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="WindowSwitcher-${VERSION}.dmg"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "Verifying..."
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"
spctl --assess --type execute --verbose=2 "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

echo ""
echo "✅ Ready to share: $DMG ($(lipo -archs "$APP/Contents/MacOS/WindowSwitcher"))"
