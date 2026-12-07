# Architecture

Freshly is an existing native macOS application for offline image, animation, video, and music collection and browsing. This document records the current design; routine changes should extend its existing layers.

## Technology and layout

The Swift package requires a Swift 6 toolchain, uses Swift 5 language mode, and targets macOS 14+. SwiftUI composes the interface; AppKit supplies the virtualized gallery, hierarchical navigation outline, drag sources and destination, native panels, window behavior, and zoomable previews. ImageIO and AVFoundation handle local media. SQLite comes from the operating system through `CSQLite`. There are no third-party package dependencies or backend services.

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

`LibraryState` coordinates the selected library, security-scoped access, UI state, imports, portfolio-folder changes, clipboard transfers, drag moves, and trash operations. `selectedIDs` represents the selected group while `selectedID` identifies the current preview. The main preview, bottom filmstrip, and reference window use this same state, including navigation in the reference window. It runs on the main actor and delegates scans to background work. A generation token prevents old scans from applying results after switching libraries or moving files. The native File, Edit, View, and Help menus expose library actions; the main window keeps frequent browsing controls.

`FolderWatcher` coalesces FSEvents while ignoring hidden metadata and temporary downloads. Events request reconciliation; `MediaScanner` verifies file stability and reads attributes and image headers. It skips symbolic links and hidden files, indexes originals in place, and preserves metadata for unambiguous same-volume renames using file identity. Cross-volume moves and ambiguous identities may create new records.

`MediaKind.audio` adds music to the existing record model without changing original-file storage or requiring a media migration. Audio is classified by supported file extensions during scanning; scans do not open and decode every track. Music uses the same filtering, folder, favorite, clipboard, multiple-selection, move, and trash paths as other media.

`LibraryDatabase` serializes SQLite access, uses WAL journaling and transactions, and stores index fields and encoded metadata. Media bytes remain in ordinary files. `LibraryFolders` enumerates real nested portfolio directories and validates each visible path component for creation, lookup, and renaming. Relative paths identify folders throughout the sidebar and state. Renaming a folder preserves its descendants and updates indexed and trash-restoration paths. Symbolic links, hidden metadata, and paths outside the library are rejected. `LibraryMove` validates local media moves into real portfolio or inbox directories and handles filename collisions without replacing existing files; successful moves remove the previous physical path rather than copy the file. Legacy reference collections remain in the data model for compatibility but have no user-facing controls.

`MediaPipeline` shares preview requests, supports cancellation, and bounds pending work and cached images. Defaults are two concurrent decodes, 128 pending loads, a 128 MiB memory cache, and a 1 GiB disk cache. These limits do not bound total process memory or decoder peak allocations. The app stores thumbnails in its application cache directory; caches can be rebuilt.

`ImageMetadataStore` reads ImageIO header properties for the selected image on a utility task when the information panel needs them. It extracts EXIF/TIFF capture settings, IPTC place fields, and GPS coordinates without decoding full image pixels or querying a network service. A cache of at most 64 results is keyed by URL, file size, and modification time. Place names are displayed only when embedded in the file; GPS-only files show coordinates, and missing locations are not inferred.

`AudioMetadataStore` loads local AVFoundation metadata only when a selected track needs it: title, artist, album, duration, and embedded artwork. Music gallery thumbnails use a lightweight symbol instead of probing every file for cover art. Embedded artwork larger than 8 MiB is not retained, with at most 32 cached records and 16 MiB of cached artwork. These retention limits do not bound AVFoundation decoding peak memory. No streaming, network metadata, or cover downloads are used. The music preview owns one local player and its observation tokens, stops the old player when changing media or closing, and exposes play/pause, timeline seeking, and volume without a second audio player in the reference window.

`GalleryView` uses native `NSCollectionView` multiple selection. A single click selects; a double-click or Space opens the preview. Command-click toggles membership, Shift-click selects a range, and the shared state drives group copy and deletion. Filmstrip tiles use an AppKit interaction view for selection and drag tracking. Per-media context menus expose media actions; paste stays in empty gallery space and native menus.

AirDrop is one app action shared by the gallery and large-preview toolbar buttons, media context menus, and the File menu. It submits one or several original local-file URLs directly to the macOS AirDrop service rather than opening a general sharing picker. The native AirDrop window owns recipient selection and transfer; originals and library metadata remain unchanged. Device discovery, receiving settings, availability, and wireless communication belong to macOS system services, with no app-managed transport or additional network entitlements.

Image previews and the reference window handle horizontal navigation locally in their image area. Core `PageSwipeTracker` accepts normalized `PageSwipeSample` values and returns a `PageSwipeDecision` identifying handled input and an optional page offset. App `LocalPageSwipeNavigation` adapts local `NSEvent` input; each preview window retains its helper across image loads, preserving single-gesture and momentum suppression when the displayed image changes. Trackpad two-finger input and Magic Mouse one-finger input advance at most one image per gesture. A horizontal threshold and axis check reject small or vertical movements; cancellation and momentum do not start another page change. Images with horizontal overflow retain native panning, and filmstrip scrolling remains independent. The adapter does not install a global event monitor or change hit-testing. Page changes call the same selection navigation as buttons and arrow keys, keeping both windows synchronized.

The navigation sidebar is one native `NSOutlineView`. Its data source validates and retargets internal drops to the real row under the pointer, accepting only moves that `LibraryState` can perform. Gallery and filmstrip sources write identity bytes immediately using `NSPasteboardItem`; they do not expose file URLs to the external import path, use deferred SwiftUI data providers, or cache payloads globally. A weak `NSDraggingSession` reference follows actual native tracking without overriding hit-testing. Escape is passed to AppKit during an active drag instead of removing the preview source. Gallery snapshots remain stable while dragging, and accepted moves are dispatched after native tracking so refreshed views do not invalidate a live source.


## Storage and configuration

A library such as `~/Pictures/Freshly` contains ordinary portfolio folders and their nested subfolders, `收集箱`, and hidden `.library` metadata: `library.sqlite`, SQLite sidecars when present, `trash.json`, and `Trash/` originals. The Inbox view corresponds to files within `收集箱/`, while Favorites filters heart-marked records across directories without moving files. Imports target the selected portfolio folder or default to `收集箱/`. Clipboard copies create new files and retain the originals. All Media and Favorites are views, so their paste destination is the inbox. Gallery selections and bottom-filmstrip selections carry an internal drag payload identifying their library and assets. Large-image bodies and preview titles are not drag sources. Sidebar portfolio, subfolder, and Inbox targets move originals while retaining their asset identities and organization metadata; the previous physical paths no longer contain them after success. Trash provides a recoverable move, and dragging from Trash to a folder restores into that destination. All Media and Favorites are virtual views that can supply drag sources but do not accept drops. They may continue displaying the same asset after its physical move because they span directories; this is not a retained file copy. Finder moves remain supported through rescanning. Renaming the interface sections does not migrate original files. Backups must include the hidden metadata directory. UserDefaults stores preferences and the security-scoped library bookmark.

The packaged app enables App Sandbox with user-selected read/write access and app-scoped bookmarks. It does not request network client or server entitlements; AirDrop hands selected files to the system service for wireless transfer. Other software may still synchronize a library stored in a cloud folder.

`packaging/Info.plist` supplies the display name, executable, bundle identifier, version, and build number. Runtime display names come from configuration; neutral Swift module names keep branding out of implementation identifiers. Keep `CFBundleName` aligned with `CFBundleDisplayName`.

## Packaging and verification

`scripts/build-app.sh` builds a release executable, assembles the configured `.app`, applies sandbox entitlements, and signs it ad hoc. It does not install the app. The current manual build targets arm64 and is not Apple-notarized.

`swift test` covers core behavior and app state integration. `scripts/smoke-app.sh` checks packaging, signature, sandbox and network entitlements, then repeats a self-check for scanning, image decoding, SQLite, legacy collection persistence, and temporary-file cleanup. Gallery behavior, keyboard interaction, real-device touch gestures, and real media playback also require manual UI verification; gesture-state tests do not establish physical-device acceptance.

`scripts/build-ui-check.sh` assembles a distinct `Library UI Check` bundle with a separate identifier, sandbox container, and packaged synthetic fixture library. The generator includes a one-second mono PCM WAV with a quiet tone and short fades, alongside the generated images; it does not use personal audio. It never installs over the everyday app. Use it for mouse selection, multiple-item gallery and filmstrip drops, cancellation, hierarchy creation, synchronized reference navigation, local music playback, and startup/quit acceptance. Build and core-test success do not establish native UI acceptance. Do not create QA files or folders in a user's real library, and do not replace the everyday app with an unaccepted build. Keep QA bundles, containers, machine logs, and personal libraries out of version control.

AirDrop verification covers single and multiple original files, all action entry points, and cancellation. Automated action checks and presenting the native system window do not establish successful receipt; a real transfer requires separate acceptance with two devices and their system settings.
