#!/bin/bash
# Checks the window off screen with made-up videos: key = the editing keys, share = passing videos between tabs,
# progress = the render progress bar at the smallest window size.
# Needs a built app for its ffmpeg.   Scripts/ui_checks.sh key|share|progress ["dist/Video Boss.app"]
set -euo pipefail
cd "$(dirname "$0")/.."
SUITE="$1"; APP="${2:-dist/Video Boss.app}"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
[ -n "${DEVELOPER_DIR:-}" ] || [ ! -d /Applications/Xcode.app ] || export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cp src/*.swift MCP/Transport.swift "$T/"; cp "Scripts/${SUITE}_checks.swift" "$T/main.swift"
sed -i '' 's/^@main$//' "$T/VideoBoss.swift"
"$APP/Contents/Helpers/ffmpeg" -y -v error -f lavfi -i testsrc=size=640x360:rate=30000/1001:duration=12 -f lavfi -i sine=duration=12 -pix_fmt yuv420p "$T/t.mp4"
xcrun swiftc -swift-version 5 -Onone -target "$(uname -m)-apple-macos14.2" "$T"/*.swift -o "$T/keys"
VB_MCP_DIR="$T/mcp" perl -e 'alarm 60; exec @ARGV' "$T/keys" "$T/t.mp4" "${PICTURE:-$T/window.png}"
