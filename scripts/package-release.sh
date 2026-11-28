#!/bin/bash
# Builds, notarizes and zips a release: build/release/Vaulto-Island-<version>.zip
#
#   scripts/package-release.sh
#
# Needs a Developer ID certificate and a notarytool Keychain profile
# (NOTARY_PROFILE, default "vaulto-notary"; create once with
# `xcrun notarytool store-credentials`).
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
echo "OK: $ZIP"
