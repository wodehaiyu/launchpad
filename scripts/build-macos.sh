#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

MACOS_VERSION="26.0"

build_app() {
    local architecture="$1"
    local app_bundle_name="$2"
    local archive_name="$3"
    local build_triple="${architecture}-apple-macosx${MACOS_VERSION}"
    local build_bin_dir
    local app_bundle="$ROOT/dist/$app_bundle_name"
    local archive="$ROOT/dist/$archive_name"

    swift build --configuration release --triple "$build_triple"
    build_bin_dir="$(swift build --configuration release --triple "$build_triple" --show-bin-path)"

    mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
    cp "$build_bin_dir/LaunchpadApp" "$app_bundle/Contents/MacOS/LaunchpadApp"
    cp "$ROOT/app-resources/Info.plist" "$app_bundle/Contents/Info.plist"
    cp "$ROOT/Launchpad.icns" "$app_bundle/Contents/Resources/Launchpad.icns"
    chmod +x "$app_bundle/Contents/MacOS/LaunchpadApp"

    plutil -lint "$app_bundle/Contents/Info.plist"
    local architectures
    architectures="$(lipo -archs "$app_bundle/Contents/MacOS/LaunchpadApp")"
    if [[ "$architectures" != "$architecture" ]]; then
        printf 'Expected a %s app binary, found: %s\n' "$architecture" "$architectures" >&2
        exit 1
    fi
    touch "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources" "$app_bundle/Contents" "$app_bundle"

    ditto -c -k --sequesterRsrc --keepParent "$app_bundle" "$archive"
    unzip -tq "$archive"

    printf 'Built %s\n' "$app_bundle"
    printf 'Archived %s\n' "$archive"
}

build_app "x86_64" "LaunchpadApp.app" "LaunchpadApp-mac-x64.zip"
build_app "arm64" "LaunchpadApp-arm64.app" "LaunchpadApp-mac-arm64.zip"
