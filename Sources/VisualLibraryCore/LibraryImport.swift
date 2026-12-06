// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation

public enum LibraryImportError: LocalizedError {
    case invalidSource, invalidDestination, recursiveImport
    public var errorDescription: String? {
        switch self {
        case .invalidSource: return "请选择真实可见的素材，不能复制隐藏文件、库内元数据或符号链接。"
        case .invalidDestination: return "保存位置必须是素材库中的收集箱或真实作品集文件夹。"
        case .recursiveImport: return "不能把文件夹导入它自身或其子目录；请另选素材。"
        }
    }
}

/// Copies imports without replacing originals. Clipboard pastes may explicitly duplicate library files.
public enum LibraryImport {
    @discardableResult
    public static func copy(_ source: URL, to target: URL, in root: URL, allowLibraryCopies: Bool = false) throws -> URL? {
        guard source.isFileURL, target.isFileURL, root.isFileURL else { throw LibraryImportError.invalidSource }
        let source = source.standardizedFileURL
        let target = target.standardizedFileURL
        let library = root.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalSource = source.resolvingSymlinksInPath()
        let suppliedRoot = root.standardizedFileURL.path
        let canonicalTarget: URL
        do {
            // Derive from the supplied spelling so a linked ancestor cannot disappear
            // during canonicalization. A selected root alias itself remains supported.
            let prefix: String
            if target.path.hasPrefix(suppliedRoot + "/") { prefix = suppliedRoot + "/" }
            else if target.path.hasPrefix(library.path + "/") { prefix = library.path + "/" }
            else { throw LibraryImportError.invalidDestination }
            let relativePath = String(target.path.dropFirst(prefix.count))
            canonicalTarget = try LibraryFolders.directory(at: relativePath, in: root, allowInbox: true)
        } catch {
            throw LibraryImportError.invalidDestination
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey]
        let values = try source.resourceValues(forKeys: keys)
        let inside = canonicalSource.path.hasPrefix(library.path + "/")
        let relative = inside ? String(canonicalSource.path.dropFirst(library.path.count + 1)) : canonicalSource.lastPathComponent
        guard !relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
              !canonicalSource.pathComponents.contains(LibraryLayout.metadataDirectoryName),
              values.isSymbolicLink != true, values.isHidden != true else { throw LibraryImportError.invalidSource }
        // A lexical path inside the library must not escape through a directory symlink.
        let sourceRoot = source.path.hasPrefix(suppliedRoot + "/") ? suppliedRoot : library.path
        if source.path.hasPrefix(sourceRoot + "/") {
            let parts = source.path.dropFirst(sourceRoot.count + 1).split(separator: "/")
            var entry = library
            for part in parts {
                entry.appendPathComponent(String(part))
                let attributes = try entry.resourceValues(forKeys: [.isSymbolicLinkKey, .isHiddenKey])
                guard !part.hasPrefix("."), attributes.isSymbolicLink != true, attributes.isHidden != true else { throw LibraryImportError.invalidSource }
            }
        }
        if values.isDirectory == true,
           canonicalTarget.path == canonicalSource.path || canonicalTarget.path.hasPrefix(canonicalSource.path + "/") {
            throw LibraryImportError.recursiveImport
        }
        if inside {
            guard allowLibraryCopies else { return nil }
            guard values.isRegularFile == true, MediaScanner.isSupported(source) else { throw LibraryImportError.invalidSource }
        } else if values.isDirectory != true && values.isRegularFile != true { throw LibraryImportError.invalidSource }

        let temporary = canonicalTarget.appendingPathComponent(".import-\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.copyItem(at: source, to: temporary)
        while true {
            let destination = uniqueDestination(in: canonicalTarget, filename: source.lastPathComponent)
            do {
                // FileManager's move does not replace existing entries, including dangling links.
                try FileManager.default.moveItem(at: temporary, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
        }
    }

    public static func uniqueDestination(in directory: URL, filename: String) -> URL {
        let original = directory.appendingPathComponent(filename)
        var result = original, number = 2
        while FileManager.default.fileExists(atPath: result.path) || (try? FileManager.default.attributesOfItem(atPath: result.path)) != nil {
            let ext = original.pathExtension
            let base = original.deletingPathExtension().lastPathComponent
            result = directory.appendingPathComponent("\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)"))
            number += 1
        }
        return result
    }
}
