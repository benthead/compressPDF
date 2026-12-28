#!/bin/bash
# Sign with Developer ID, notarize, staple and package Compress PDF.
#
# One-time setup:
#   1. A "Developer ID Application" certificate in your login keychain
#      (Xcode > Settings > Accounts > Manage Certificates, or developer.apple.com).
#   2. Store notarization credentials (app-specific password from appleid.apple.com):
#        xcrun notarytool store-credentials CompressPDF-notary \
#            --apple-id you@example.com --team-id TEAMID
#
# Usage:
#   DEVID="Developer ID Application: Your Name (TEAMID)" VERSION=1.0.0 \
#   BUNDLE_ID=com.yourdomain.CompressPDF scripts/release.sh [--dmg]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${DEVID:?Set DEVID to your Developer ID Application identity (security find-identity -v -p codesigning)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-CompressPDF-notary}"
VERSION="${VERSION:-1.0.0}"
export VERSION
MAKE_DMG=0; [[ "${1:-}" == "--dmg" ]] && MAKE_DMG=1

"$ROOT/scripts/build-app.sh"
APP="$ROOT/build/Compress PDF.app"
DIST="$ROOT/dist"; mkdir -p "$DIST"
ZIP="$DIST/CompressPDF-$VERSION.zip"

echo "==> Signing with: $DEVID"
for helper in "$APP/Contents/Helpers/"*; do
    codesign --force --timestamp --options runtime --sign "$DEVID" "$helper"
done
codesign --force --timestamp --options runtime --sign "$DEVID" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarizing"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vvv -t exec "$APP"

echo "==> Packaging"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ $MAKE_DMG == 1 ]]; then
    DMG="$DIST/CompressPDF-$VERSION.dmg"
    STAGE="$(mktemp -d)"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -volname "Compress PDF" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
    rm -rf "$STAGE"
    codesign --force --timestamp --sign "$DEVID" "$DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    echo "    $DMG"
fi

# AGPL: publish the exact Ghostscript source next to the binaries.
cp "$ROOT/vendor/src/ghostscript-"*.tar.gz "$DIST/" 2>/dev/null || true
echo "==> Done:"
ls -lh "$DIST"
