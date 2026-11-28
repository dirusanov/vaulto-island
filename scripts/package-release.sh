#!/bin/bash
# Builds, notarizes and zips a release, then signs the Sparkle update feed:
#   build/release/Vaulto-Island-<version>.zip (+ .sha256), Vaulto-Island.zip, appcast.xml
#
#   scripts/package-release.sh
#
# Needs a Developer ID certificate, a notarytool Keychain profile (NOTARY_PROFILE,
# default "vaulto-notary"; `xcrun notarytool store-credentials`) and the Sparkle
# EdDSA key in the login Keychain (account SPARKLE_KEY_ACCOUNT, default
# com.vaulto.island.sparkle). Run it in the foreground: macOS asks once to allow
# access to that key. See docs/RELEASING.md.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
PROFILE="${NOTARY_PROFILE:-vaulto-notary}"
VERSION="$(cat VERSION)"
APP="build/Vaulto Island.app"
OUT="build/release"
ZIP="$OUT/Vaulto-Island-$VERSION.zip"

./build.sh
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
[[ "$SIGNATURE" == *"Authority=Developer ID Application"* ]] \
  || { echo "Release builds must be signed with Developer ID." >&2; exit 1; }

mkdir -p "$OUT"
UPLOAD="$(mktemp -d)/upload.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$UPLOAD"
echo "Notarizing (profile $PROFILE)…"
xcrun notarytool submit "$UPLOAD" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"

rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
# Version-less copy for the README's permanent link (releases/latest/download/Vaulto-Island.zip).
cp "$ZIP" "$OUT/Vaulto-Island.zip"

# Sparkle feed: only the newest ZIP, so any older install updates straight to it.
# The ZIP is signed after stapling; changing it later breaks the update signature.
scripts/fetch-sparkle-tools.sh >/dev/null
FEED_DIR=build/update-feed
rm -rf "$FEED_DIR"; mkdir -p "$FEED_DIR"
cp "$ZIP" "$FEED_DIR/"
NOTES=()
if [ -f "docs/releases/$VERSION.html" ]; then
  cp "docs/releases/$VERSION.html" "$FEED_DIR/Vaulto-Island-$VERSION.html"
  NOTES=(--embed-release-notes)
fi
build/sparkle-tools/bin/generate_appcast --account "${SPARKLE_KEY_ACCOUNT:-com.vaulto.island.sparkle}" \
  --download-url-prefix "https://github.com/dirusanov/vaulto-island/releases/download/v$VERSION/" \
  --link "https://github.com/dirusanov/vaulto-island" --maximum-deltas 0 ${NOTES[@]+"${NOTES[@]}"} "$FEED_DIR"
cp "$FEED_DIR/appcast.xml" "$OUT/appcast.xml"
swift scripts/verify-update.swift "$APP" "$OUT/appcast.xml" "$ZIP"
echo "OK: $ZIP + appcast.xml"
