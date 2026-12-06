// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import Darwin

public enum LibraryMoveError: LocalizedError {
    case invalidSource, invalidDestination
    public var errorDescription: String? {
        switch self {
        case .invalidSource: return "素材已移动或无法访问，请刷新后重试；不能移动隐藏文件或符号链接。"
        case .invalidDestination: return "请拖到当前素材库的收集箱或真实作品集文件夹。"
        }
    }
}

/// Moves originals on their current volume without copying or replacing existing files.
public enum LibraryMove {
    @discardableResult
    public static func move(_ source: URL, to target: URL, in root: URL, allowTrashSource: Bool = false) throws -> URL {
        let source = try checkedPath(source, in: root, allowTrash: allowTrashSource)
        let target = try checkedPath(target, in: root, allowTrash: false)
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              MediaScanner.isSupported(source) else { throw LibraryMoveError.invalidSource }
        guard try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw LibraryMoveError.invalidDestination
        }
        if source.deletingLastPathComponent().path == target.path { return source }
        while true {
            let destination = LibraryImport.uniqueDestination(in: target, filename: source.lastPathComponent)
            do {
                try renameExclusively(source, to: destination)
                return destination
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
                continue
            }
        }
    }

    /// Restores the exact old path after an index-save failure; never overwrites a new occupant.
    public static func restore(_ moved: URL, to original: URL, in root: URL, allowTrashDestination: Bool = false) throws {
        let moved = try checkedPath(moved, in: root, allowTrash: false)
        let original = try checkedPath(original, in: root, allowTrash: allowTrashDestination, lastMayBeMissing: true)
        guard try moved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              MediaScanner.isSupported(moved), MediaScanner.isSupported(original) else { throw LibraryMoveError.invalidSource }
        try renameExclusively(moved, to: original)
    }

    /// Recreates a normal original's missing parent directories without following links.
    public static func restorationDirectory(for original: URL, in root: URL) throws -> URL {
        guard original.isFileURL, root.isFileURL, MediaScanner.isSupported(original) else { throw LibraryMoveError.invalidDestination }
        let suppliedRoot = root.standardizedFileURL
        let library = suppliedRoot.resolvingSymlinksInPath()
        guard try library.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw LibraryMoveError.invalidDestination }
        let supplied = original.standardizedFileURL
        let prefix: String
        if supplied.path.hasPrefix(suppliedRoot.path + "/") { prefix = suppliedRoot.path + "/" }
        else if supplied.path.hasPrefix(library.path + "/") { prefix = library.path + "/" }
        else { throw LibraryMoveError.invalidDestination }
        let parts = String(supplied.path.dropFirst(prefix.count)).split(separator: "/").map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.hasPrefix(".") }) else { throw LibraryMoveError.invalidDestination }
        var parent = library
        for part in parts.dropLast() {
            parent.appendPathComponent(part, isDirectory: true)
            if (try? FileManager.default.attributesOfItem(atPath: parent.path)) == nil {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
            }
            let values = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey])
            guard values.isDirectory == true, values.isSymbolicLink != true, values.isHidden != true else { throw LibraryMoveError.invalidDestination }
        }
        return parent
    }

    private static func checkedPath(_ url: URL, in root: URL, allowTrash: Bool, lastMayBeMissing: Bool = false) throws -> URL {
        guard url.isFileURL, root.isFileURL else { throw LibraryMoveError.invalidSource }
        let suppliedRoot = root.standardizedFileURL
        let library = suppliedRoot.resolvingSymlinksInPath()
        guard try library.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw LibraryMoveError.invalidSource }
        let supplied = url.standardizedFileURL
        let prefix: String
        if supplied.path.hasPrefix(suppliedRoot.path + "/") { prefix = suppliedRoot.path + "/" }
        else if supplied.path.hasPrefix(library.path + "/") { prefix = library.path + "/" }
        else { throw LibraryMoveError.invalidSource }
        let parts = String(supplied.path.dropFirst(prefix.count)).split(separator: "/").map(String.init)
        let trashPath = allowTrash && parts.count == 4 && parts[0] == LibraryLayout.metadataDirectoryName && parts[1] == "Trash"
        guard !parts.isEmpty, parts.enumerated().allSatisfy({ index, part in
            !part.hasPrefix(".") || (trashPath && index == 0)
        }) else { throw LibraryMoveError.invalidSource }
        var result = library
        for (index, part) in parts.enumerated() {
            result.appendPathComponent(part)
            if lastMayBeMissing && index == parts.count - 1 { continue }
            let values = try result.resourceValues(forKeys: [.isSymbolicLinkKey, .isHiddenKey, .isDirectoryKey])
            guard values.isSymbolicLink != true,
                  values.isHidden != true || (trashPath && index == 0),
                  index == parts.count - 1 || values.isDirectory == true else { throw LibraryMoveError.invalidSource }
        }
        return result
    }

    private static func renameExclusively(_ source: URL, to destination: URL) throws {
        let (result, code) = source.path.withCString { from in
            destination.path.withCString { to in
                let result = renamex_np(from, to, UInt32(RENAME_EXCL))
                return (result, errno)
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: destination.path])
        }
    }
}
