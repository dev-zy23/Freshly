# Freshly

This repository currently provides source code only, with no published installers, Git tags, or GitHub Releases. Follow the build instructions below to create the app on a compatible Mac. Xcode and the Swift toolchain are build requirements, not runtime dependencies.

[中文文档](README.md)

Freshly is a native macOS visual library for collecting, organizing, and browsing local images, animations, and videos. Originals stay as ordinary files. Collections, favorites, tags, and notes stay in a local SQLite database.

**Version 0.1.0 (build 1)** · macOS 14+ · Apple silicon (arm64) · [GNU GPL v3.0](LICENSE)

## Features and storage

- Real project folders and an inbox, with file import, drag and drop, and clipboard collection.
- Discovery of newly saved files, including files saved while the app was closed.
- Virtual reference collections, favorites, tags, notes, and search.
- A thumbnail gallery, zoomable previews, transparency backgrounds, and a floating reference window.
- An in-app trash with restoration, plus access to originals through Finder.

Media support depends on macOS system decoders. Animations appear as still images in the floating reference window. Freshly has no accounts, cloud sync, telemetry, image editing, or image generation.

Choose or create a local library folder on first launch, such as `~/Pictures/Freshly`. Select the root folder, rather than its `收集箱` inbox. Imports copy external files into the selected project, or the inbox when no project is selected. Source files are retained, filename collisions receive a new number, and existing library files are indexed in place. Virtual collections do not duplicate originals.

Other applications can save directly into project folders. For large files, write a `.partial` file first, then rename it when complete. Freshly checks file stability before indexing.

The sandboxed app uses user-selected folders and security-scoped bookmarks, with no network client or server entitlement. Cloud services may still synchronize a library placed in their folders.

Quit before backing up the entire library, including the hidden `.library` folder containing `library.sqlite`, `trash.json`, and `Trash/`. Include any SQLite `-wal` or `-shm` sidecars. Copying a project folder alone omits organization metadata. Thumbnail caches can be rebuilt.

## Build and verify

Install the Xcode command line tools and a Swift 6 toolchain on macOS 14 or later. The current manual build targets Apple silicon (arm64). The app uses SwiftUI, AppKit, system media frameworks, and system SQLite, with no third-party package downloads.

```bash
./scripts/build-app.sh
./scripts/smoke-app.sh
swift test
```

The default output is `dist/Freshly.app`. An optional build-script argument changes the output directory. The script reads the app and executable names from `packaging/Info.plist` and does not install the app.

Builds are ad hoc signed and are not notarized by Apple. macOS may require confirmation in System Settings → Privacy & Security. To install manually, copy the bundle to Applications. Once the installed copy works, zip and archive development bundles so Finder and launchers do not show duplicate app entries.

Run the standalone JSON self-check without opening a window:

```bash
APP_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' packaging/Info.plist)
APP_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' packaging/Info.plist)
"dist/$APP_NAME.app/Contents/MacOS/$APP_EXECUTABLE" --self-check
```

The smoke script verifies the bundle, signature, sandbox, network entitlements, and two repeated self-checks with cleanup. `swift test` runs the core tests. These checks do not replace manual UI testing or establish support for every media format and large-image workload.

See [architecture](docs/architecture.md), [changelog](CHANGELOG.md), and [contributor instructions](AGENTS.md). The current repository code is licensed under the [GNU General Public License, version 3 only](LICENSE) (SPDX: `GPL-3.0-only`). [NOTICE](NOTICE) records the project copyright and license application statement.

The GPL permits use, modification, commercial use, and selling copies. When distributing this program or a modified version, follow GPL v3, including retaining copyright and license notices, including the license, and providing Corresponding Source as required by the GPL. Modified versions must also be licensed under GPL v3 and identify their changes. See [LICENSE](LICENSE) for the full terms.

Previously distributed MIT copies retain their original permissions. Deleting an older repository does not revoke those permissions.

Do not commit personal media, library databases, machine logs, or build output.
