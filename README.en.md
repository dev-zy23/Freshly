# Freshly

This repository currently provides source code only, with no published installers, Git tags, or GitHub Releases. Follow the build instructions below to create the app on a compatible Mac. Xcode and the Swift toolchain are build requirements, not runtime dependencies.

[中文文档](README.md)

Freshly is a native macOS media library for collecting, organizing, and browsing local images, animations, videos, and music. Originals stay as ordinary files. Favorites, tags, and notes stay in a local SQLite database.

**Version 0.2.2 (build 9)** · macOS 14+ · Apple silicon (arm64) · [GNU GPL v3.0](LICENSE)

## Features and storage

- Portfolios stored in real folders with nested subfolders, plus an inbox for unfiled media.
- Discovery of newly saved files, including files saved while the app was closed.
- Favorites across portfolios, tags, notes, and search; heart marks do not duplicate originals.
- Single-click gallery selection, double-click previews, and native Command-click / Shift-click multiple selection.
- Image-side navigation buttons, horizontal swipe navigation, a thumbnail filmstrip, zoom and backgrounds, and a floating reference window that follows the same current asset.
- Move one or several gallery or filmstrip items to sidebar folders or Inbox while retaining organization metadata.
- On-demand image information, including camera settings, capture time, embedded place names, and GPS coordinates.
- A Music filter and local audio player with play/pause, seeking, and volume controls; audio uses the same favorites, copy, move, and recoverable deletion actions.
- Direct system AirDrop for sending one or several original media files while retaining library originals.
- An in-app trash with restoration, plus access to originals through Finder.

Media support depends on macOS system decoders and each file's encoding. Music formats include MP3, M4A/M4B, AAC, WAV, AIFF (`.aif`/`.aiff`), FLAC, and CAF. Animations appear as still images in the floating reference window. Freshly has no accounts, cloud sync, telemetry, image editing, or image generation.

Choose or create a local library folder on first launch, such as `~/Pictures/Freshly`. Select the root folder, rather than its `收集箱` inbox. Portfolios and their subfolders are real directories. The sidebar `+` creates a top-level portfolio; a portfolio's context menu offers New Subfolder. `⌘⇧N` creates a subfolder in the selected portfolio, or a top-level portfolio when none is selected. Expand the sidebar hierarchy to organize folders by dates or other categories. Folder menus also provide rename, reveal in Finder, and copy path.

Imports through `⌘O`, external drag and drop, or paste copy files into the selected portfolio or subfolder. Pasting in All Media, Inbox, or Favorites targets the inbox. Source files are retained, filename collisions receive a new number, and ordinary imports or drops onto the gallery index existing library files in place.

Single-click a gallery item to select it, then double-click or press Space to preview. Use Command-click to toggle noncontiguous selections, Shift-click for a contiguous range, and `⌘A` to select all visible media. Control-click retains its macOS context-menu behavior. Filmstrip clicks switch the current image and also support multiple selection. Copy, delete, and drag operations act on the selected group.

Select one or several media items, then click the square-with-up-arrow AirDrop button in the gallery or large-preview toolbar. Media context menus and the File menu invoke the same action. The app opens the system AirDrop window directly, where you choose a receiving device. Images, animations, videos, and music are sent as original files; library originals and organization metadata remain in place. Discovery, receiving settings, and transfer availability are controlled by macOS and the devices.

Choose Music to filter audio files. Double-click a track or press Space in the gallery to open its preview. Within the music preview, Space or `P` toggles playback and Escape returns to the gallery. The player also supports timeline seeking and volume adjustment. Switching media or leaving the preview stops the previous audio. Embedded title, artist, album, duration, and artwork are read on demand; a music symbol is used when no artwork exists, and covers are never downloaded. Audio originals remain in their portfolio or Inbox folders. Scanning discovers existing audio files without relocating the library.

Drag items from any gallery view or from the preview's bottom filmstrip onto a sidebar portfolio, subfolder, or Inbox to move originals. After a successful move, each original is no longer in its previous folder. Favorites, tags, and notes are retained, and filename collisions receive a new number. Dropping onto Trash sends originals to the recoverable in-app trash; dragging trashed items onto a portfolio or Inbox restores them to that destination. All Media and Favorites are virtual views and do not accept drops. The same asset may remain visible in these views after a move because they span folders; this does not create a duplicate.

Media context menus provide copy, favorite, and delete actions. Paste is available in empty gallery space and the Edit menu rather than repeating a destination on every item. Copy and paste create duplicates and retain originals. Deleting from Favorites sends originals to the in-app trash; use the heart to remove only the favorite mark. Text fields retain normal editing shortcuts.

Use buttons beside the image or the left/right arrow keys to navigate. The main preview, filmstrip, and reference window share the current asset, so navigation in any of them updates the others. The information panel reads embedded EXIF, TIFF, IPTC, and GPS headers on demand. Place names come from fields already in the file; GPS-only images show coordinates. No network geocoding or inferred locations are used.

Over the image area in the main preview or reference window, swipe with two fingers on a trackpad or one finger on a Magic Mouse: left for the next image, right for the previous image. A gesture advances at most one image; small movements, vertical scrolling, and momentum do not cause extra page changes. When a zoomed image can pan horizontally, horizontal scrolling pans the image instead. The bottom filmstrip retains its own horizontal scrolling without changing the preview. See [Apple's Multi-Touch gesture guide](https://support.apple.com/en-gb/102482) for device gestures and settings.

The Inbox view corresponds to the physical `收集箱/` directory for unfiled media. Favorites is a view of heart-marked media across directories and does not move originals. Move existing files by dragging onto the sidebar, or organize them in Finder and let the app rescan the library. Folder renames preserve organization metadata and update restoration paths. Legacy reference collection controls have been removed while their database records remain compatible.

Other applications or agents can save directly into the intended portfolio folder or inbox. For large files, write a `.partial` file first, then rename it when complete. Freshly checks file stability before indexing.

Library and file actions are available in the native menu bar. The main window keeps browsing controls such as search, type filters, sorting, and thumbnail size. Choose the interface font under View → 中文字体, and find keyboard instructions in Help.

The sandboxed app uses user-selected folders and security-scoped bookmarks, with no network client or server entitlement. macOS system services handle AirDrop's wireless transfer without adding app network permissions. Cloud services may still synchronize a library placed in their folders.

Quit before backing up the entire library, including the hidden `.library` folder containing `library.sqlite`, `trash.json`, and `Trash/`. Include any SQLite `-wal` or `-shm` sidecars. Copying a portfolio folder alone omits organization metadata. Thumbnail caches can be rebuilt.

## Keyboard actions

| Action | Shortcut |
| --- | --- |
| Open preview from the gallery | Double-click or Space |
| Leave preview | Escape |
| Play / pause | `P` (also Space within the music preview) |
| Previous / next image | Left / right arrow |
| Swipe over the image to navigate | Two fingers on a trackpad / one finger on a Magic Mouse |
| Toggle selection / select a range | Command-click / Shift-click |
| Select all visible media | `⌘A` |
| Create a portfolio or subfolder at the current location | `⌘⇧N` |
| Search / import | `⌘F` / `⌘O` |
| Copy selected media | `⌘C` |
| Paste | `⌘V` or `⌘⇧V` |
| Move selected media to recoverable Trash | Delete or `⌘⌫` |

The native menus expose the same file actions. Copy and deletion support multiple selection.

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

Build a separate app for native UI validation:

```bash
./scripts/build-ui-check.sh
```

The output is `.build/ui-check.noindex/Library UI Check.app`, with its own bundle identifier, sandbox container, and synthetic media library. Fixtures include generated images and a one-second, quiet PCM WAV rather than personal media. The script does not install the app or replace the everyday copy. Use this app to verify double-clicking, multiple selection, filmstrip drops, drag cancellation, synchronized navigation, touch gestures, music playback, and normal quit behavior. Gesture-state tests do not replace acceptance with a real trackpad or Magic Mouse. Never create QA images, audio, or portfolios in a user's real library, and do not install an unaccepted UI build over the everyday app. Quit and archive or remove the validation bundle afterward.

Check AirDrop with single and multiple files, toolbar/context-menu/File-menu entry points, and cancellation. Automated checks or successfully opening the system window do not establish that a receiving device obtained the files; actual transfers require separate acceptance with two devices.


See [architecture](docs/architecture.md), [changelog](CHANGELOG.md), and [contributor instructions](AGENTS.md). The current repository code is licensed under the [GNU General Public License, version 3 only](LICENSE) (SPDX: `GPL-3.0-only`). [NOTICE](NOTICE) records the project copyright and license application statement.

The GPL permits use, modification, commercial use, and selling copies. When distributing this program or a modified version, follow GPL v3, including retaining copyright and license notices, including the license, and providing Corresponding Source as required by the GPL. Modified versions must also be licensed under GPL v3 and identify their changes. See [LICENSE](LICENSE) for the full terms.

Previously distributed MIT copies retain their original permissions. Deleting an older repository does not revoke those permissions.

Do not commit personal media, library databases, machine logs, or build output.
