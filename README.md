# Launchpad

Launchpad is a native macOS app launcher built with SwiftUI and AppKit. It displays installed apps in a full-screen panel and supports search, sorting, and folders.

## Features

- Scans `/Applications`, `/System/Applications`, and the current user's `~/Applications` directory.
- Automatically groups apps by their containing directory; directories with multiple apps appear as folders.
- Searches app names and paths. Press Return on the root page to launch the first matching app.
- Hide individual apps from their context menu and restore them from the hidden apps page.
- Drag icons to reorder apps or drop them onto other apps and folders to create or expand groups.
- Open folders to browse their apps. Rename manual groups or remove apps from them through the app context menu.
- Saves app ordering and manual groups automatically so they are restored on the next launch.

## Usage

When Launchpad starts, the search field receives focus automatically. Click an app icon to launch it or a folder to open it. Press `Esc` or click the background to go back; on the root page, this closes the panel.

Drag icons to reorder them. Drop an app onto another app or folder to create or expand a manual group. Double-click a manual group name to edit it, or use the context menu and choose **Rename Folder**. To remove an app from a group, right-click it and choose **Remove from Group**.

Search filters the current page by app name or path. On the root page, press Return to launch the first matching app.
Click the refresh icon beside the search field to rescan installed apps.
Right-click an app and choose **Hide App** to remove it from the launcher. Open **Hidden Apps** in the top-right corner to restore it.

## Requirements

- macOS 26 or later
- Swift 5.9 or later and the Xcode Command Line Tools

## Development and Checks

Run these commands from the project root:

```sh
# Build
swift build

# Run native logic checks
swift run LaunchpadCoreChecks

# Run the app in debug configuration
swift run LaunchpadApp
```

`LaunchpadCoreChecks` is an executable assertion suite for app grouping, search, folder management, ordering, and persistence migration and failure handling.

## Build a macOS App Bundle

Run the packaging script:

```sh
./scripts/build-macos.sh
```

The script builds the app in Release configuration for both `x86_64-apple-macosx26.0` and `arm64-apple-macosx26.0`, verifies each executable architecture, and creates these distributable files in `dist/`:

- `LaunchpadApp.app` and `LaunchpadApp-mac-x64.zip`: the Intel x86_64 app bundle and archive.
- `LaunchpadApp-arm64.app` and `LaunchpadApp-mac-arm64.zip`: the native Apple Silicon arm64 app bundle and archive.

Both packages require macOS 26 or later and have app version 1.0.0 (build 1). They are not code-signed or notarized, so macOS may display a security warning when you first open them.

To open the app bundle built on your machine:

```sh
open dist/LaunchpadApp.app
```

For Apple Silicon, open `dist/LaunchpadApp-arm64.app`.

## Project Structure

```text
Sources/
  LaunchpadApp/        SwiftUI interface and AppKit app entry point
  LaunchpadCore/       App scanning, grouping, ordering, and persistence
  LaunchpadCoreChecks/ Core logic check executable
app-resources/         Info.plist for the macOS app bundle
scripts/               macOS app bundle build script
Launchpad.icns         App icon
Package.swift          Swift Package definition
```

## Local Data

Launchpad stores data in:

```text
~/Library/Application Support/launchpadapp/
```

- `settings.json`: Versioned app ordering, manual groups, and hidden app paths, written atomically.
- `apps-cache.json`: Cached list of installed apps for faster startup.

Existing `app-order.json`, `app-groups.json`, and `hidden-apps.json` files are migrated to `settings.json` on first launch.

Launchpad scans installed apps but does not move or modify them.
