#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# VB_OUTPUT builds a test copy elsewhere and leaves the app in dist alone.
OUT="${VB_OUTPUT:-dist}"
APP="$OUT/Video Boss.app"
# SwiftUI's @State needs a compiler plugin that Command Line Tools do not include.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
# Speech engine: whisper.cpp's whisper-cli, built from pinned official source (override with WHISPER_CLI=).
WHISPER_CLI="${WHISPER_CLI:-$(Scripts/build_whisper.sh)}"
cp "$WHISPER_CLI" "$APP/Contents/Helpers/whisper-cli"; codesign --force --sign - "$APP/Contents/Helpers/whisper-cli"
# Bundled helpers (ffmpeg, deno, yt-dlp), pinned by checksum; Video Boss needs nothing from Homebrew.
Scripts/fetch_tools.sh >/dev/null
for t in ffmpeg deno yt-dlp; do
  cp "build/vendor/bin/$t" "$APP/Contents/Helpers/$t"
  codesign --force --sign - "$APP/Contents/Helpers/$t"
done
mkdir -p "$APP/Contents/Resources/Licenses"; cp Licenses/* "$APP/Contents/Resources/Licenses/"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$(uname -m)-apple-macos14.2" src/*.swift MCP/Transport.swift \
  -framework SwiftUI -framework AppKit -framework AVFoundation -framework AVKit -framework AudioToolbox -framework WebKit \
  -o "$APP/Contents/MacOS/VideoBoss"
xcrun swiftc -O MCP/Transport.swift MCP/main.swift -o "$APP/Contents/Helpers/VideoBossMCP"
codesign --force --sign - "$APP/Contents/Helpers/VideoBossMCP"
cp Info.plist "$APP/Contents/Info.plist"
ICONSET="$OUT/VideoBoss.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" VideoBoss.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" VideoBoss.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
python3 Scripts/make_icns.py "$ICONSET" "$APP/Contents/Resources/VideoBoss.icns"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
touch "$APP"
echo "Built $APP"
