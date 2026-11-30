#!/bin/zsh
# Builds a distributable Chalky release into ./dist:
#   universal app (Apple Silicon + Intel), zip, DMG, SHA-256 checksums, Homebrew cask.
#
# Signing (optional, needs a paid Apple Developer account):
#   CHALKY_SIGN_ID="Developer ID Application: Your Name (TEAMID)"   sign with Developer ID + hardened runtime
#   CHALKY_NOTARY_PROFILE="chalky-notary"                            notarize + staple (create the profile once with
#                                                                     xcrun notarytool store-credentials chalky-notary ...)
# Without these the app is ad-hoc signed: it runs, but users see Gatekeeper's "Open Anyway" step once.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
DIST="dist"
STAGE="$DIST/stage"
APP="$STAGE/Chalky.app"
ZIP="$DIST/Chalky-$VERSION.zip"
DMG="$DIST/Chalky-$VERSION.dmg"
SCRATCH=".build/universal"

echo "==> Chalky $VERSION (build $BUILD)"
rm -rf "$DIST"
mkdir -p "$STAGE"

echo "==> Building universal binary (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH"
BIN="$(find "$SCRATCH" -type f -name Chalky -perm -u+x -path '*Products/Release*' | head -1)"
[[ -n "$BIN" ]] || { echo "error: universal binary not found under $SCRATCH" >&2; exit 1; }
strip -x -o "$STAGE/Chalky.bin" "$BIN"
ARCHS="$(lipo -archs "$STAGE/Chalky.bin")"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || { echo "error: expected arm64 + x86_64, got: $ARCHS" >&2; exit 1; }
MINOS="$(vtool -show-build "$STAGE/Chalky.bin" | awk '/minos/ {print $2}' | sort -u | tr '\n' ' ')"
echo "    architectures: $ARCHS | minimum macOS: $MINOS"

echo "==> Assembling app"
scripts/make-app.sh "$STAGE/Chalky.bin" "$APP" "$BUILD"
rm "$STAGE/Chalky.bin"

if [[ -n "${CHALKY_SIGN_ID:-}" ]]; then
    echo "==> Signing with Developer ID"
    codesign --force --options runtime --timestamp --sign "$CHALKY_SIGN_ID" "$APP"
else
    echo "==> Ad-hoc signing (no Developer ID set)"
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "==> Zip"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ -n "${CHALKY_SIGN_ID:-}" && -n "${CHALKY_NOTARY_PROFILE:-}" ]]; then
    echo "==> Notarizing (this can take a few minutes)"
    xcrun notarytool submit "$ZIP" --keychain-profile "$CHALKY_NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm "$ZIP" && ditto -c -k --keepParent "$APP" "$ZIP"   # re-zip with the stapled ticket
fi

echo "==> DMG"
DMGROOT="$STAGE/dmg"
mkdir -p "$DMGROOT"
cp -R "$APP" "$DMGROOT/"
ln -s /Applications "$DMGROOT/Applications"
hdiutil create -quiet -volname "Chalky $VERSION" -srcfolder "$DMGROOT" -ov -format UDZO "$DMG"
if [[ -n "${CHALKY_SIGN_ID:-}" ]]; then
    codesign --force --sign "$CHALKY_SIGN_ID" "$DMG"
    if [[ -n "${CHALKY_NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$CHALKY_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    fi
fi

echo "==> Checksums"
(cd "$DIST" && shasum -a 256 "Chalky-$VERSION.zip" "Chalky-$VERSION.dmg" > SHA256SUMS.txt)
ZIP_SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"

echo "==> Homebrew cask"
sed -e "s/@VERSION@/$VERSION/" -e "s/@SHA256@/$ZIP_SHA/" packaging/homebrew/chalky.rb.template > "$DIST/chalky.rb"

cp -R "$APP" "$DIST/Chalky.app"
rm -rf "$STAGE"
echo
echo "Done: $DIST/"
ls -lh "$DIST" | awk 'NR>1 {printf "  %-28s %s\n", $9, $5}'
