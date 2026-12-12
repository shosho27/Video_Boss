#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="dist/Video Boss.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -swift-version 5 -O -parse-as-library -target "$(uname -m)-apple-macos14.2" src/*.swift \
  -framework SwiftUI -framework AppKit -framework AVFoundation \
  -o "$APP/Contents/MacOS/VideoBoss"
cp Info.plist "$APP/Contents/Info.plist"
[ -f VideoBoss.icns ] && cp VideoBoss.icns "$APP/Contents/Resources/VideoBoss.icns" || true
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
touch "$APP"
echo "Built $APP"
