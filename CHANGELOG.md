# Changelog

Versions 0.1.1–0.1.3 were local development iterations. Their accumulated source changes are first committed with 0.2.0; the entries below document those iterations, rather than separate historical source snapshots.

## 0.2.2 — 2026-12-11

Gallery filename redraw fix (build 9).

- Erase previous filename and metadata glyphs when gallery cards refresh or are reused.
- Paint an opaque card background and invalidate only the affected card and labels.
- Clear cached label contents during reuse while preserving originals, selection, and file actions.

## 0.2.1 — 2026-12-08

Direct system AirDrop for local media (build 8).

- Add a square-with-up-arrow AirDrop action to the gallery and large-preview toolbars, media context menus, and the File menu.
- Send one or several original media files through the same action, retaining library originals and organization metadata.
- Open the system AirDrop window directly so the user chooses a receiving device there.
- Clean up canceled system windows so the action can reopen, and leave keyboard handling to the system during sharing.
- Delegate wireless transfer and device availability to macOS system services without adding app network entitlements.
- Keep actual two-device transfer acceptance separate from automated checks and system-window presentation.

## 0.2.0 — 2026-12-07

Local music collection and playback (build 7).

- Add a Music media kind and filter for MP3, M4A/M4B, AAC, WAV, AIFF, FLAC, and CAF, subject to system decoding support.
- Discover audio in existing library folders without relocating originals or decoding every track during scans.
- Reuse portfolio folders, favorites, clipboard import, multiple selection, drag moves, and recoverable deletion for audio.
- Add local playback with pause, seeking, volume, and cleanup when switching media or leaving the preview.
- Use Space or `P` to play or pause within the music preview; keep Space opening previews from the gallery and Escape returning to the gallery.
- Read embedded track information and artwork on demand with bounded caching; do not fetch covers or other data from a network.
- Add a short, quiet synthetic WAV to the isolated UI-check fixtures for playback acceptance.

## 0.1.3 — 2026-12-06

Local swipe navigation (build 6). Gesture-state tests do not establish real-device acceptance.

- Navigate the main image preview and reference window with a two-finger trackpad swipe or one-finger Magic Mouse swipe: left for next, right for previous.
- Limit a gesture to one image and ignore small movements, vertical input, cancellation, and momentum for paging.
- Preserve horizontal panning when a zoomed image overflows, and retain independent horizontal scrolling in the bottom filmstrip.
- Handle navigation in the preview area without a global event monitor or network access.

## 0.1.2 — 2026-12-06

Browsing, multiple selection, and nested organization (build 5). Native UI acceptance is required before installation.

- Select gallery items with a single click and open previews with a double-click or Space.
- Add Command-click, Shift-click, select all, and group copy, recoverable deletion, and drag moves.
- Move gallery selections or bottom-filmstrip selections into sidebar portfolios, subfolders, or Inbox without leaving originals in their previous folders; retain asset identities, favorites, tags, and notes.
- Use native AppKit drag sources and an outline destination, with immediate identity payloads and normal drag cancellation; remove the previous cached-payload and hit-test interception paths.
- Keep All Media and Favorites as source views rather than drop targets; favorite marking remains a heart-button action.
- Move media into recoverable Trash and restore trashed selections to a chosen folder by dragging.
- Support real nested portfolio folders, sidebar expansion, New Subfolder context actions, and `⌘⇧N` at the current location.
- Put previous/next controls beside the large image and retain left/right arrow navigation; synchronize the main preview, filmstrip, and floating reference window.
- Read embedded photo metadata on demand, including capture settings, file-supplied place names, and GPS coordinates, using a bounded offline cache.
- Remove paste commands from individual media menus; retain paste in gallery space and the Edit menu.
- Add a separately identified, sandboxed UI-check app and synthetic library; keep unfinished builds and test assets out of the everyday app and real library.

## 0.1.1 — 2026-12-06

Portfolios, native menus, and file actions (build 3).

- Rename project folders to portfolios in the interface; each remains a real top-level directory without relocating originals.
- Remove reference collection controls while retaining legacy database records for compatibility.
- Make the Inbox view correspond to `收集箱/`; keep Favorites as a view across directories.
- Move library actions, font selection, and help into the native menu bar; remove import and ellipsis buttons from the browsing interface.
- Keep import through `⌘O`, drag and drop, and paste, targeting the selected portfolio or the inbox.
- Add copy, paste into empty gallery space, and recoverable deletion through context menus and keyboard shortcuts.
- Keep future updates on patch increments according to the user's versioning preference.

## 0.1.0 — 2026-11-29

Initial public source version (build 1).

- Native macOS library for offline collection and browsing of images, animations, and videos.
- Real project folders, an inbox, automatic scanning, and import through files, drag and drop, or the clipboard.
- Reference collections, favorites, tags, notes, search, and a recoverable in-app trash.
- Thumbnail gallery, zoomable previews, transparency backgrounds, and a floating reference window.
- Local SQLite metadata, sandboxed folder access, bounded preview caching, and packaging self-checks.
- Chinese and English documentation; initially distributed under the MIT License.
- Changed the current repository source license to GNU GPL version 3 only (`GPL-3.0-only`), with project notices in `NOTICE`. Version and build remain 0.1.0 (build 1). Previously distributed MIT copies retain their original permissions.
