# Architecture

Freshly is an existing native macOS application for offline visual-media collection and browsing. This document records the current design; routine changes should extend its existing layers.

## Technology and layout

The Swift package requires a Swift 6 toolchain, uses Swift 5 language mode, and targets macOS 14+. SwiftUI composes the interface; AppKit supplies the virtualized gallery, native panels, window behavior, and zoomable previews. ImageIO and AVFoundation handle local media. SQLite comes from the operating system through `CSQLite`. There are no third-party package dependencies or backend services.

```text
Package.swift
Sources/
├── CSQLite/                   System SQLite bridge
├── VisualLibraryCore/         Models, folders, scanner, watcher, database, media pipeline
└── VisualLibraryApp/          App lifecycle, state, SwiftUI and AppKit views
Tests/VisualLibraryCoreTests/  Core behavior tests
packaging/                    Info.plist, sandbox entitlements, app icon
scripts/                      Build, smoke check, fixture and icon tools
docs/                         Public documentation and artwork
```

`VisualLibraryApp` depends on `VisualLibraryCore`, which depends on `CSQLite`. The executable is `VisualLibrary`. Core code uses macOS frameworks where needed and is not a cross-platform framework.

## Responsibilities

`LibraryState` coordinates the selected library, security-scoped access, UI state, imports, project changes, and trash operations. It runs on the main actor and delegates scans to background work. A generation token prevents old scans from applying results after switching libraries or moving files.

`FolderWatcher` coalesces FSEvents while ignoring hidden metadata and temporary downloads. Events request reconciliation; `MediaScanner` verifies file stability and reads attributes and image headers. It skips symbolic links and hidden files, indexes originals in place, and preserves metadata for unambiguous same-volume renames using file identity. Cross-volume moves and ambiguous identities may create new records.

`LibraryDatabase` serializes SQLite access, uses WAL journaling and transactions, and stores index fields and encoded metadata. Media bytes remain in ordinary files. `LibraryFolders` validates real top-level project directories and handles safe creation and renaming.

`MediaPipeline` shares preview requests, supports cancellation, and bounds pending work and cached images. Defaults are two concurrent decodes, 128 pending loads, a 128 MiB memory cache, and a 1 GiB disk cache. These limits do not bound total process memory or decoder peak allocations. The app stores thumbnails in its application cache directory; caches can be rebuilt.

## Storage and configuration

A library such as `~/Pictures/Freshly` contains ordinary project folders, `收集箱`, and hidden `.library` metadata: `library.sqlite`, SQLite sidecars when present, `trash.json`, and `Trash/` originals. Backups must include this hidden directory. UserDefaults stores preferences and the security-scoped library bookmark.

The packaged app enables App Sandbox with user-selected read/write access and app-scoped bookmarks. It does not request network client or server entitlements. Other software may still synchronize a library stored in a cloud folder.

`packaging/Info.plist` supplies the display name, executable, bundle identifier, version, and build number. Runtime display names come from configuration; neutral Swift module names keep branding out of implementation identifiers. Keep `CFBundleName` aligned with `CFBundleDisplayName`.

## Packaging and verification

`scripts/build-app.sh` builds a release executable, assembles the configured `.app`, applies sandbox entitlements, and signs it ad hoc. It does not install the app. The current manual build targets arm64 and is not Apple-notarized.

`swift test` covers core behavior. `scripts/smoke-app.sh` checks packaging, signature, sandbox and network entitlements, then repeats a self-check for scanning, image decoding, SQLite, collection persistence, and temporary-file cleanup. Gallery behavior, keyboard interaction, and real media playback also require manual UI verification.
