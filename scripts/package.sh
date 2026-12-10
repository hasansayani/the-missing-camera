#!/bin/zsh
# Builds a distributable Lens.app (Release, stripped, ad-hoc signed) and packages it as
# dist/Lens-<version>.zip and dist/Lens-<version>.dmg.
#
# Usage:  scripts/package.sh
# Signing with a Developer ID (to skip the Gatekeeper warning) is optional:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/package.sh
# Add NOTARY_PROFILE=<profile> as well to notarize and staple the DMG.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Lens.xcodeproj/project.pbxproj | head -1)
DERIVED=build/package
APP="$DERIVED/Build/Products/Release/Lens.app"
OUT=dist

echo "→ Building Lens $VERSION (Release)…"
rm -rf "$DERIVED"
xcodebuild -project Lens.xcodeproj -scheme Lens -configuration Release -derivedDataPath "$DERIVED" build \
    | grep -E "error:|BUILD (SUCCEEDED|FAILED)" || true
[[ -d "$APP" ]] || { echo "Build failed"; exit 1; }

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "→ Signing with $SIGN_IDENTITY"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
        "$APP/Contents/Library/SystemExtensions/"*.systemextension
    codesign --force --options runtime --timestamp --entitlements Lens.entitlements --sign "$SIGN_IDENTITY" "$APP"
fi

echo "→ Checking the bundle for build-machine paths…"
if LC_ALL=C grep -r -a -l -E "/Users/[^/]+/" "$APP" >/dev/null; then
    echo "✗ The app contains absolute /Users/ paths:"; LC_ALL=C grep -r -a -l -E "/Users/[^/]+/" "$APP"; exit 1
fi
echo "✓ No build-machine paths"

mkdir -p "$OUT"
ZIP="$OUT/Lens-$VERSION.zip"
DMG="$OUT/Lens-$VERSION.dmg"
rm -f "$ZIP" "$DMG"

echo "→ $ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "→ $DMG"
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Lens $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
rm -rf "$STAGE"

# Optional notarization (from HeadEQ's release.sh). Needs a Developer ID and a notary profile,
# created once with: xcrun notarytool store-credentials <profile>
if [[ -n "${SIGN_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    echo "→ Notarizing $DMG (profile $NOTARY_PROFILE)…"
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

# Bare file names, so `shasum -a 256 -c SHA256SUMS.txt` works in the folder people download into.
(cd "$OUT" && shasum -a 256 "$(basename "$ZIP")" "$(basename "$DMG")" | tee SHA256SUMS.txt)
echo "✓ Done"
