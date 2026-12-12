#!/bin/bash
# Builds Video Boss and publishes GitHub release v<version> with the zipped app and version.json,
# which the in-app updater reads. Bump CFBundleShortVersionString / CFBundleVersion in Info.plist
# and VERSION first. The repo must be public for the updater to see releases without signing in.
set -euo pipefail
cd "$(dirname "$0")"
NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
CODE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist)
[ "$(cat VERSION)" = "$NAME" ] || { echo "VERSION ($(cat VERSION)) doesn't match Info.plist ($NAME)"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "Commit your changes first."; exit 1; }
gh release view "v$NAME" >/dev/null 2>&1 && { echo "Release v$NAME already exists."; exit 1; }

./build_app.sh
ZIP="VideoBoss-$NAME.zip"
rm -f "dist/$ZIP"
ditto -c -k --keepParent "dist/Video Boss.app" "dist/$ZIP"
SHA=$(shasum -a 256 "dist/$ZIP" | cut -d' ' -f1)
printf '{"versionCode": %s, "versionName": "%s", "zip": "%s", "sha256": "%s"}\n' "$CODE" "$NAME" "$ZIP" "$SHA" > dist/version.json
NOTES=$(awk -v v="## $NAME " 'index($0, v) == 1 {on=1; next} /^## / {on=0} on' CHANGELOG.md)
gh release create "v$NAME" "dist/$ZIP" dist/version.json --title "Video Boss $NAME" --notes "${NOTES:-Video Boss $NAME}"
echo "Released v$NAME (versionCode $CODE, sha256 $SHA)"
