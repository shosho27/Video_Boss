#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="dist/Video Boss.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$(uname -m)-apple-macos14.2" src/*.swift \
  -framework SwiftUI -framework AppKit -framework AVFoundation \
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
