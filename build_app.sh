#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="dist/Video Boss.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
# Speech engine: whisper.cpp's whisper-cli, built by the sibling Duly Noted project (static, Metal).
WHISPER_CLI="${WHISPER_CLI:-../Duly-Noted/build/whisper-mac/bin/whisper-cli}"
if [ -x "$WHISPER_CLI" ]; then cp "$WHISPER_CLI" "$APP/Contents/Helpers/whisper-cli"; codesign --force --sign - "$APP/Contents/Helpers/whisper-cli"
else echo "WARNING: whisper-cli not found at $WHISPER_CLI; transcription will be unavailable."; fi
# Bundled helpers (ffmpeg, deno, yt-dlp), pinned by checksum; Video Boss needs nothing from Homebrew.
Scripts/fetch_tools.sh >/dev/null
for t in ffmpeg deno yt-dlp; do
  cp "build/vendor/bin/$t" "$APP/Contents/Helpers/$t"
  codesign --force --sign - "$APP/Contents/Helpers/$t"
done
mkdir -p "$APP/Contents/Resources/Licenses"; cp Licenses/* "$APP/Contents/Resources/Licenses/"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$(uname -m)-apple-macos14.2" src/*.swift \
  -framework SwiftUI -framework AppKit -framework AVFoundation -framework AVKit -framework AudioToolbox \
  -o "$APP/Contents/MacOS/VideoBoss"
cp Info.plist "$APP/Contents/Info.plist"
ICONSET="dist/VideoBoss.iconset"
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
