#!/bin/bash
# Checks the window off screen with made-up videos: key = the editing keys, share = passing videos between tabs,
# progress = the render progress bar at the smallest window size, preset = what Small, Good, Sharp and Save clip really render,
# scene = Find scenes and splitting at the cuts it finds,
# size = dragging the video bigger and smaller, marker = marker colors and notes,
# project = saving and opening projects,
# chapter = markers as chapters in every kind of saved video.
# drawing = arrows, circles, boxes and text: drawing them, and every kind of saved file showing them.
# extras = freezes, voiceovers, captions, GIF, MP3 and contact sheets. It never uses the microphone.
# zoom = the timeline's − and + buttons, and editing while zoomed in.
# panel = the floating panel: colors, sliders, number boxes, rotation, lists, docking, and saved files showing it all.
# animation = drawings coming in and going away, in the preview and in every saved file, and typing words on the video.
# timeline = dragging freezes and bands, flags, and the white line, compared with the saved video.
# razor = cutting, taking pieces out with and without a gap, playing over them, and every saved file frame by frame.
# shuttle = J, K and L over freezes, at every speed and both ways.
# export = every preset in the Export box: size, format, web optimization, size limits with one and two passes, and the box itself.
# close = the real app asking to save when its window closes or it quits.
# Needs a built app for its ffmpeg.   Scripts/ui_checks.sh key|share|progress|preset|scene|size|marker|project|chapter|drawing|extras|zoom|timeline|panel|animation|razor|close|shuttle|export ["dist/Video Boss.app"]
set -euo pipefail
cd "$(dirname "$0")/.."
SUITE="$1"; APP="${2:-dist/Video Boss.app}"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
[ -n "${DEVELOPER_DIR:-}" ] || [ ! -d /Applications/Xcode.app ] || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p "$T/Checks.app/Contents/MacOS"; ln -s "$(cd "$APP" && pwd)/Contents/Helpers" "$T/Checks.app/Contents/Helpers"
cp src/*.swift MCP/Transport.swift "$T/"; cp "Scripts/${SUITE}_checks.swift" "$T/main.swift"
sed -i '' 's/^@main$//' "$T/VideoBoss.swift"
"$APP/Contents/Helpers/ffmpeg" -y -v error -f lavfi -i testsrc=size=640x360:rate=30000/1001:duration=12 -f lavfi -i sine=duration=12 -pix_fmt yuv420p "$T/t.mp4"
# The program's name decides where its settings are kept, so suites that run side by side don't change each other's.
xcrun swiftc -module-name Checks -swift-version 5 -Onone -target "$(uname -m)-apple-macos14.2" "$T"/*.swift -o "$T/Checks.app/Contents/MacOS/Checks-$SUITE"
SHOW=NO; case "$SUITE" in panel|marker|zoom) SHOW=YES;; esac   # the panel covers part of the video in these small windows
for k in drawMotion palette panelDocked panelRight panelTop panelList exportPreset; do defaults delete "Checks-$SUITE" $k >/dev/null 2>&1 || true; done
defaults write "Checks-$SUITE" panelShown -bool $SHOW
mkdir "$T/tmp"   # its own, so suites side by side don't see each other's working files
TMPDIR="$T/tmp/" VB_MCP_DIR="$T/mcp" perl -e 'alarm 60; exec @ARGV' "$T/Checks.app/Contents/MacOS/Checks-$SUITE" "$T/t.mp4" "${PICTURE:-$T/window.png}"
