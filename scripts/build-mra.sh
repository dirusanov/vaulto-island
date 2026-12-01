#!/bin/bash
# Rebuilds vendor/runtime (MediaRemoteAdapter.framework + perl script) from the
# upstream clone in vendor/mra with our patches applied. No CMake needed.
#
#   git clone https://github.com/ungive/mediaremote-adapter vendor/mra
#   git -C vendor/mra checkout 2ef957c   # the revision the patches were made against
#   scripts/build-mra.sh
#
# Patches (vendor/patches):
#   mra-list-all-players.patch — `get --bundle-id=*` lists every Now Playing app.
#     macOS keeps the last paused app "elected", so without it the island cannot
#     see that Music/QuickTime/another browser is still playing.
set -euo pipefail
cd "$(dirname "$0")/.."
MRA=vendor/mra
OUT=vendor/runtime

[ -d "$MRA/src" ] || { echo "clone mediaremote-adapter into $MRA first" >&2; exit 1; }
for patch in vendor/patches/mra-*.patch; do
  if git -C "$MRA" apply --check "$PWD/$patch" 2>/dev/null; then
    git -C "$MRA" apply "$PWD/$patch"
  elif git -C "$MRA" apply --reverse --check "$PWD/$patch" 2>/dev/null; then
    : # already applied
  else
    echo "patch does not apply: $patch" >&2; exit 1
  fi
done

SOURCES=$(sed -n '/set(ADAPTER_SOURCES/,/)/p' "$MRA/CMakeLists.txt" | tr -d '\r' | grep -o 'src/[^ )]*')
FW="$OUT/MediaRemoteAdapter.framework"
rm -rf "$FW"
mkdir -p "$FW/Versions/A/Resources"
(
  cd "$MRA"
  # shellcheck disable=SC2086
  xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -dynamiclib -fobjc-arc \
    -fvisibility=default -O2 -Iinclude -Isrc $SOURCES \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -o "$OLDPWD/$FW/Versions/A/MediaRemoteAdapter"
)
cat > "$FW/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
  <key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
  <key>CFBundleName</key><string>MediaRemoteAdapter</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
</dict>
</plist>
PLIST
ln -s A "$FW/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$FW/Resources"
codesign --force --sign - "$FW"
cp "$MRA/bin/mediaremote-adapter.pl" "$OUT/mediaremote-adapter.pl"
cp "$MRA/LICENSE" "$OUT/LICENSE-mediaremote-adapter"
echo "built $FW ($(lipo -archs "$FW/MediaRemoteAdapter"))"
