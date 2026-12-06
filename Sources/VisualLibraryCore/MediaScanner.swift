// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import ImageIO
import Darwin

/// Reads only file attributes and image headers. Audio is classified without opening a player
/// or decoding the track. Original files are never moved or modified.
public struct MediaScanner: Sendable {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tif", "tiff", "svg",
        "gif", "apng", "bmp", "avif", "ico", "icns"
    ]
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm"]
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "flac", "caf"]

    public let stabilityInterval: TimeInterval

    public init(stabilityInterval: TimeInterval = 0.8) {
        self.stabilityInterval = max(0, min(5, stabilityInterval))
    }

    public static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return imageExtensions.contains(ext) || videoExtensions.contains(ext) || audioExtensions.contains(ext)
    }

    public func scan(root: URL, existing: [AssetRecord]) throws -> [AssetRecord] {
        let manager = FileManager.default
        let canonicalRoot = URL(fileURLWithPath: Self.canonicalPath(root), isDirectory: true)
        let rootValues = try canonicalRoot.resourceValues(forKeys: [.isDirectoryKey])
        guard rootValues.isDirectory == true else {
            throw CocoaError(.fileReadInvalidFileName)
        }

        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
            .fileSizeKey, .contentModificationDateKey
        ]
        var enumerationFailure: Error?
        guard let enumerator = manager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in enumerationFailure = error; return true }
        ) else { throw CocoaError(.fileReadUnknown) }

        var byPath: [String: AssetRecord] = [:]
        existing.forEach { byPath[$0.relativePath] = $0 }
        var result: [AssetRecord] = []
        var unsettled: [(URL, String)] = []
        let prefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"

        for case let file as URL in enumerator {
            guard file.path.hasPrefix(prefix) else { continue }
            let relativePath = String(file.path.dropFirst(prefix.count))
            if relativePath.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
                enumerator.skipDescendants()
                continue
            }
            let values: URLResourceValues
            do { values = try file.resourceValues(forKeys: keys) }
            catch {
                if let previous = byPath[relativePath] { result.append(previous) }
                continue
            }
            // Do not follow symlinks, even if their target happens to be inside the library.
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard values.isRegularFile == true, Self.isSupported(file) else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) < stabilityInterval || (values.fileSize ?? 0) == 0 {
                unsettled.append((file, relativePath))
                continue
            }
            result.append(record(file: file, relativePath: relativePath, values: values, previous: byPath[relativePath]))
        }

        if !unsettled.isEmpty && stabilityInterval > 0 {
            // A single batch wait, rather than one wait for every incoming file.
            Thread.sleep(forTimeInterval: min(stabilityInterval + 0.05, 1.0))
        }
        for (file, path) in unsettled {
            var refreshedFile = file
            refreshedFile.removeAllCachedResourceValues()
            guard let values = try? refreshedFile.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                // It may be in the middle of a safe-save replacement. The next event/reconciliation
                // removes genuinely missing entries; don't erase the metadata during a write.
                if let previous = byPath[path] { result.append(previous) }
                continue
            }
            let modified = values.contentModificationDate ?? .distantPast
            guard (values.fileSize ?? 0) > 0, Date().timeIntervalSince(modified) >= stabilityInterval else {
                if let previous = byPath[path] { result.append(previous) }
                continue
            }
            result.append(record(file: file, relativePath: path, values: values, previous: byPath[path]))
        }

        // Paths are the first choice (including atomic same-name replacements). Only when there
        // is no old row at the new path do we track an unambiguous same-volume/inode rename.
        let previousByIdentity = Dictionary(grouping: existing.filter { $0.fileIdentity != nil }, by: { $0.fileIdentity! })
        let currentByIdentity = Dictionary(grouping: result.filter { $0.fileIdentity != nil }, by: { $0.fileIdentity! })
        for index in result.indices {
            let current = result[index]
            guard byPath[current.relativePath] == nil, let identity = current.fileIdentity,
                  currentByIdentity[identity]?.count == 1,
                  let matches = previousByIdentity[identity], matches.count == 1,
                  let old = matches.first,
                  !manager.fileExists(atPath: canonicalRoot.appendingPathComponent(old.relativePath).path) else { continue }
            var renamed = old
            renamed.relativePath = current.relativePath
            renamed.filename = current.filename
            renamed.kind = current.kind
            renamed.byteSize = current.byteSize
            renamed.modifiedAt = current.modifiedAt
            renamed.width = current.width
            renamed.height = current.height
            renamed.fileIdentity = current.fileIdentity
            if old.byteSize != current.byteSize || old.modifiedAt != current.modifiedAt { renamed.duration = current.duration }
            result[index] = renamed
        }

        // An inaccessible subtree must not result in deleting all its saved tags and collections.
        if enumerationFailure != nil {
            let present = Set(result.map(\.relativePath))
            let presentIDs = Set(result.map(\.id))
            result.append(contentsOf: existing.filter { !present.contains($0.relativePath) && !presentIDs.contains($0.id) })
        }
        // The inbox is a real directory, including after a tracked rename or an incomplete write.
        // Old collection membership and manually cleared inbox flags must not hide its originals.
        for index in result.indices { result[index].inInbox = result[index].isInInboxFolder }
        return result.sorted {
            if $0.modifiedAt == $1.modifiedAt { return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            return $0.modifiedAt > $1.modifiedAt
        }
    }

    private static func canonicalPath(_ url: URL) -> String {
        guard let path = url.withUnsafeFileSystemRepresentation({ pointer in pointer.flatMap { realpath($0, nil) } }) else {
            return url.standardizedFileURL.resolvingSymlinksInPath().path
        }
        defer { free(path) }
        return String(cString: path)
    }

    private func record(file: URL, relativePath: String, values: URLResourceValues, previous: AssetRecord?) -> AssetRecord {
        let byteSize = Int64(values.fileSize ?? 0)
        let modifiedAt = values.contentModificationDate ?? .distantPast
        let identity = Self.fileIdentity(file)
        if var existing = previous, existing.byteSize == byteSize, existing.modifiedAt == modifiedAt,
           existing.fileIdentity == nil || existing.fileIdentity == identity {
            existing.filename = file.lastPathComponent
            existing.fileIdentity = identity
            if Self.audioExtensions.contains(file.pathExtension.lowercased()) {
                existing.kind = .audio
                existing.width = nil; existing.height = nil
            }
            return existing
        }

        let ext = file.pathExtension.lowercased()
        var kind: MediaKind = Self.audioExtensions.contains(ext) ? .audio : Self.videoExtensions.contains(ext) ? .video : .image
        var width: Int?
        var height: Int?
        if kind == .image,
           let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
                height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
                if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
                   [5, 6, 7, 8].contains(orientation) { swap(&width, &height) }
            }
            if ext == "gif" || ext == "apng" || (["png", "webp"].contains(ext) && CGImageSourceGetCount(source) > 1) {
                kind = .animated
            }
        } else if ext == "gif" || ext == "apng" {
            kind = .animated
        }

        var item = previous ?? AssetRecord(relativePath: relativePath, filename: file.lastPathComponent)
        item.relativePath = relativePath
        item.filename = file.lastPathComponent
        item.kind = kind
        item.byteSize = byteSize
        item.modifiedAt = modifiedAt
        item.width = width
        item.height = height
        item.fileIdentity = identity
        // Preserve a previously probed duration, except when the file itself was replaced.
        let identityChanged = previous?.fileIdentity != nil && previous?.fileIdentity != identity
        if previous?.modifiedAt != modifiedAt || previous?.byteSize != byteSize || identityChanged { item.duration = nil }
        return item
    }

    private static func fileIdentity(_ file: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return "\(device.uint64Value):\(inode.uint64Value)"
    }
}
