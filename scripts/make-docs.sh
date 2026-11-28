#!/bin/bash
# Regenerates every image in docs/ from the app's demo mode (made-up events and music,
# never your real calendar). Draws offscreen; a second island briefly sits at the notch.
#
#   scripts/make-docs.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
./build.sh >/dev/null 2>&1   # the app bundle: the binary needs Sparkle.framework next to it
BIN="build/Vaulto Island.app/Contents/MacOS/VaultoIsland"
RAW="$(mktemp -d)"
trap 'rm -rf "$RAW"' EXIT
mkdir -p docs/screenshots

# snap <name> [VAR=value…] — expanded and compact snapshots of one scenario
snap() {
  local name=$1; shift
  env ISLAND_LANG="${ISLAND_LANG:-en}" ISLAND_HOLD_OPEN=1 \
      ISLAND_SNAPSHOT="$RAW/$name.png" ISLAND_SNAPSHOT_COMPACT="$RAW/$name-compact.png" \
      "$@" "$BIN" >/dev/null 2>&1 &
  local pid=$!
  for _ in $(seq 1 80); do [ -f "$RAW/$name.png" ] && break; sleep 0.25; done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  [ -f "$RAW/$name.png" ] || { echo "snapshot failed: $name" >&2; exit 1; }
}

snap upcoming ISLAND_DEMO=1
snap live ISLAND_DEMO=live
snap music ISLAND_DEMO=live ISLAND_DEMO_MUSIC=1
snap system ISLAND_DEMO=1 ISLAND_TAB=system
snap details ISLAND_DEMO=1 ISLAND_OPEN_EVENT=hero
snap dictation ISLAND_DEMO=1 ISLAND_DEMO_DICTATION=recording
snap quiet ISLAND_DEMO=empty
snap agenda ISLAND_DEMO=empty ISLAND_OPEN_AGENDA=1
ISLAND_LANG=ru snap russian ISLAND_DEMO=1

C="swift scripts/compose.swift"
$C banner "$RAW/music.png" "$RAW/music-compact.png" docs/banner.png
$C shot "$RAW/upcoming.png" docs/screenshots/calendar.png
$C shot "$RAW/music.png" docs/screenshots/music-and-meeting.png
$C shot "$RAW/system.png" docs/screenshots/system.png
$C shot "$RAW/details.png" docs/screenshots/event-details.png
$C shot "$RAW/russian.png" docs/screenshots/russian.png
$C shot "$RAW/upcoming-compact.png" docs/screenshots/compact-countdown.png 1300
$C shot "$RAW/live-compact.png" docs/screenshots/compact-live.png 1300
$C shot "$RAW/dictation-compact.png" docs/screenshots/dictation.png 1300
$C shot "$RAW/quiet.png" docs/screenshots/quiet-day.png
$C shot "$RAW/agenda.png" docs/screenshots/upcoming.png
echo "docs/ updated"
