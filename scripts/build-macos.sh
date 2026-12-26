#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_TRIPLE="x86_64-apple-macosx26.0"
swift build --configuration release --triple "$BUILD_TRIPLE"
BUILD_BIN_DIR="$(swift build --configuration release --triple "$BUILD_TRIPLE" --show-bin-path)"

APP_BUNDLE="$ROOT/dist/LaunchpadApp.app"

mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_BIN_DIR/LaunchpadApp" "$APP_BUNDLE/Contents/MacOS/LaunchpadApp"
cp "$ROOT/app-resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT/Launchpad.icns" "$APP_BUNDLE/Contents/Resources/Launchpad.icns"
chmod +x "$APP_BUNDLE/Contents/MacOS/LaunchpadApp"

plutil -lint "$APP_BUNDLE/Contents/Info.plist"
ARCHS="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/LaunchpadApp")"
if [[ "$ARCHS" != "x86_64" ]]; then
    printf 'Expected an x86_64 app binary, found: %s\n' "$ARCHS" >&2
    exit 1
fi
touch "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents" "$APP_BUNDLE"

ditto -c -k --sequesterRsrc --keepParent \
    "$APP_BUNDLE" \
    "$ROOT/dist/LaunchpadApp-mac-x64.zip"

printf 'Built %s\n' "$APP_BUNDLE"
printf 'Archived %s\n' "$ROOT/dist/LaunchpadApp-mac-x64.zip"
