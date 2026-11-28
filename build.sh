#!/bin/bash
# Builds "Vaulto Islet.app" from the SwiftPM package, bundles the MediaRemote adapter
# and signs it with the first Developer ID in the Keychain (falls back to ad-hoc).
#
#   ./build.sh                    → build/Vaulto Islet.app
#   SIGN_IDENTITY="" ./build.sh   → force ad-hoc signing (CI, forks)
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"

VERSION="$(cat VERSION)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Vaulto Islet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Islet" "$APP/Contents/MacOS/Islet"

# MediaRemoteAdapter (BSD 3-Clause, https://github.com/ungive/mediaremote-adapter):
# a perl script plus a framework that expose Now Playing on macOS 15.4+.
cp -R vendor/runtime/MediaRemoteAdapter.framework "$APP/Contents/Frameworks/"
cp vendor/runtime/mediaremote-adapter.pl "$APP/Contents/Resources/"
cp Resources/Islet.icns "$APP/Contents/Resources/Islet.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Vaulto Islet</string>
  <key>CFBundleDisplayName</key><string>Vaulto Islet</string>
  <key>CFBundleExecutable</key><string>Islet</string>
  <key>CFBundleIdentifier</key><string>com.vaulto.islet</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key><string>Islet</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License · github.com/dirusanov/vaulto-islet</string>
  <key>NSCameraUsageDescription</key><string>Vaulto Islet shows a mirror so you can check your camera before a call. Video never leaves your Mac.</string>
  <key>NSCalendarsUsageDescription</key><string>Vaulto Islet shows your upcoming events from the calendars connected to macOS (Google, iCloud, Exchange).</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Vaulto Islet shows your upcoming events and meeting links from the calendars connected to macOS (Google, iCloud, Exchange).</string>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY-$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Developer ID Application' | sed -E 's/.*"(.*)"/\1/' || true)}"
FRAMEWORK="$APP/Contents/Frameworks/MediaRemoteAdapter.framework"

if [ -n "${IDENTITY}" ]; then
  codesign --force --options runtime --timestamp --sign "${IDENTITY}" "$FRAMEWORK"
  codesign --force --options runtime --timestamp \
    --entitlements Islet.entitlements --sign "${IDENTITY}" "$APP"
  echo "signed: ${IDENTITY}"
else
  codesign --force --sign - --timestamp=none "$FRAMEWORK"
  codesign --force --sign - --timestamp=none --entitlements Islet.entitlements "$APP"
  echo "signed: ad-hoc"
fi

codesign --verify --deep --strict "$APP" && echo "verify: ok"
echo "OK: $APP ($VERSION, build $BUILD_NUMBER)"
