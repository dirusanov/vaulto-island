#!/bin/bash
# Builds "Vaulto Island.app" from the SwiftPM package, bundles the MediaRemote adapter
# and signs it with the first Developer ID in the Keychain (falls back to ad-hoc).
#
#   ./build.sh                    → build/Vaulto Island.app
#   SIGN_IDENTITY="" ./build.sh   → force ad-hoc signing (CI, forks)
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"

VERSION="$(cat VERSION)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Vaulto Island.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/VaultoIsland" "$APP/Contents/MacOS/VaultoIsland"

# MediaRemoteAdapter (BSD 3-Clause, https://github.com/ungive/mediaremote-adapter):
# a perl script plus a framework that expose Now Playing on macOS 15.4+.
cp -R vendor/runtime/MediaRemoteAdapter.framework "$APP/Contents/Frameworks/"
# Sparkle (MIT): in-app updates. The SwiftPM artifact is a universal framework.
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework \
  "$APP/Contents/Frameworks/Sparkle.framework"
cp vendor/runtime/mediaremote-adapter.pl "$APP/Contents/Resources/"
cp Resources/VaultoIsland.icns "$APP/Contents/Resources/VaultoIsland.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Vaulto Island</string>
  <key>CFBundleDisplayName</key><string>Vaulto Island</string>
  <key>CFBundleExecutable</key><string>VaultoIsland</string>
  <key>CFBundleIdentifier</key><string>com.vaulto.island</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key><string>VaultoIsland</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License · github.com/dirusanov/vaulto-island</string>
  <key>SUFeedURL</key><string>https://github.com/dirusanov/vaulto-island/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>aAVX7n6xgyyBcGYxZE4QQFYoTekouDpuZtROygkPNLY=</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUAutomaticallyUpdate</key><false/>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>SUSendProfileInfo</key><false/>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Vaulto Island switches to the browser tab that is playing when you click the player. It only looks at tab titles.</string>
  <key>NSCameraUsageDescription</key><string>Vaulto Island shows a mirror so you can check your camera before a call. Video never leaves your Mac.</string>
  <key>NSCalendarsUsageDescription</key><string>Vaulto Island shows your upcoming events from the calendars connected to macOS (Google, iCloud, Exchange).</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Vaulto Island shows your upcoming events and meeting links from the calendars connected to macOS (Google, iCloud, Exchange).</string>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY-$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Developer ID Application' | sed -E 's/.*"(.*)"/\1/' || true)}"
FRAMEWORK="$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"

# Inside-out signing. Sparkle's Downloader keeps its own entitlements.
sign_sparkle() {
  local id="$1"; shift
  codesign --force --sign "$id" "$@" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
  codesign --force --sign "$id" "$@" --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
  codesign --force --sign "$id" "$@" "$SPARKLE/Versions/B/Autoupdate"
  codesign --force --sign "$id" "$@" "$SPARKLE/Versions/B/Updater.app"
  codesign --force --sign "$id" "$@" "$SPARKLE"
}

if [ -n "${IDENTITY}" ]; then
  sign_sparkle "${IDENTITY}" --options runtime --timestamp
  codesign --force --options runtime --timestamp --sign "${IDENTITY}" "$FRAMEWORK"
  codesign --force --options runtime --timestamp \
    --entitlements VaultoIsland.entitlements --sign "${IDENTITY}" "$APP"
  echo "signed: ${IDENTITY}"
else
  sign_sparkle - --timestamp=none
  codesign --force --sign - --timestamp=none "$FRAMEWORK"
  codesign --force --sign - --timestamp=none --entitlements VaultoIsland.entitlements "$APP"
  echo "signed: ad-hoc"
fi

codesign --verify --deep --strict "$APP" && echo "verify: ok"
echo "OK: $APP ($VERSION, build $BUILD_NUMBER)"
