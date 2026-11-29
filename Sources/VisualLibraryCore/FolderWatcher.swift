// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import CoreServices

/// Watches one library root, ignoring application metadata and temporary files.
/// Events only signal change; the scanner must verify that a file has finished writing.
public final class FolderWatcher: @unchecked Sendable {
    private let url: URL
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "local.visual-library.folder-watcher", qos: .utility)
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url.resolvingSymlinksInPath().standardizedFileURL
        self.onChange = onChange
    }

    public func start() {
        queue.sync {
            guard stream == nil else { return }
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
                let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
                if paths.isEmpty || paths.contains(where: watcher.isRelevantPath) {
                    watcher.scheduleChange()
                }
            }
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes)
            guard let created = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                [url.path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.3,
                flags
            ) else { return }
            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                return
            }
            stream = created
        }
    }

    public func stop() {
        queue.sync {
            pending?.cancel()
            pending = nil
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func scheduleChange() {
        // FSEvents calls this on `queue`; coalesce bursts before notifying the model.
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.onChange()
        }
        pending = item
        queue.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    private func isRelevantPath(_ path: String) -> Bool {
        let root = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        guard path == root || path.hasPrefix(root + "/") else { return false }
        let relative = path == root ? "" : String(path.dropFirst(root.count + 1))
        let components = relative.split(separator: "/")
        if components.contains(where: { $0.hasPrefix(".") }) { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return !["partial", "part", "tmp", "temp", "download", "crdownload", "swp"].contains(ext)
    }

    deinit {
        pending?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
