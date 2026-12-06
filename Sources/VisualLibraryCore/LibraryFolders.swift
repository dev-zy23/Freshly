// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import Darwin

public enum LibraryFolderError: LocalizedError {
    case invalidRoot
    case invalidName(String)
    case reservedName(String)
    case alreadyExists(String)
    case outsideLibrary
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRoot:
            return "素材库文件夹不存在或无法访问，请重新选择素材库。"
        case .invalidName(let reason):
            return "作品集名称无效：\(reason)"
        case .reservedName(let name):
            return "“\(name)”是应用保留的文件夹名称，请使用其他名称。"
        case .alreadyExists(let name):
            return "素材库中已存在“\(name)”，请换一个名称；已有文件不会被覆盖。"
        case .outsideLibrary:
            return "作品集必须位于当前素材库的真实可见文件夹中。"
        case .operationFailed(let reason):
            return "作品集操作失败：\(reason)"
        }
    }
}

/// One real folder in the sidebar's naturally sorted, depth-first hierarchy.
public struct LibraryFolderEntry: Identifiable, Hashable, Sendable {
    public let relativePath: String
    public var id: String { relativePath }
    public var name: String { String(relativePath.split(separator: "/").last ?? "") }
    public var parentPath: String? {
        let parts = relativePath.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : nil
    }
    public var depth: Int { max(0, relativePath.split(separator: "/").count - 1) }

    public init(relativePath: String) { self.relativePath = relativePath }
}

/// Project folders are ordinary directories; subfolders retain their real relative paths.
public enum LibraryFolders {
    /// Top-level names, retained for callers that only need the root's children.
    public static func list(in root: URL) throws -> [String] {
        let root = try canonicalRoot(root)
        return try children(in: root).map(\.lastPathComponent)
    }

    /// Includes empty subfolders without following symlinks, hidden folders or packages.
    public static func tree(in root: URL) throws -> [LibraryFolderEntry] {
        let root = try canonicalRoot(root)
        var result: [LibraryFolderEntry] = []
        func appendChildren(of directory: URL, prefix: String) throws {
            for child in try children(in: directory, excludingInbox: prefix.isEmpty) {
                let path = prefix.isEmpty ? child.lastPathComponent : prefix + "/" + child.lastPathComponent
                result.append(LibraryFolderEntry(relativePath: path))
                try appendChildren(of: child, prefix: path)
            }
        }
        try appendChildren(of: root, prefix: "")
        return result
    }

    /// Resolves an existing relative folder path without accepting links or hidden ancestors.
    public static func directory(at relativePath: String, in root: URL, allowInbox: Bool = false) throws -> URL {
        let root = try canonicalRoot(root)
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !components.isEmpty else { throw LibraryFolderError.outsideLibrary }
        var directory = root
        for (index, component) in components.enumerated() {
            // Existing Finder folders can have names that the creation form avoids
            // (for example a colon). Validate path boundaries, rather than rewriting names.
            guard !component.isEmpty, component != ".", component != "..",
                  !component.hasPrefix("."), !component.contains("\u{0000}"),
                  index > 0 || !isReserved(component) || (allowInbox && component == LibraryLayout.inboxDirectoryName) else {
                throw LibraryFolderError.outsideLibrary
            }
            directory.appendPathComponent(component, isDirectory: true)
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  try directory.resourceValues(forKeys: [.isHiddenKey]).isHidden != true else {
                throw LibraryFolderError.outsideLibrary
            }
        }
        guard directory.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
            throw LibraryFolderError.outsideLibrary
        }
        return directory
    }

    private static func children(in directory: URL, excludingInbox: Bool = true) throws -> [URL] {
        let properties: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .isPackageKey]
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(properties),
                options: [.skipsHiddenFiles]
            )
            var folders: [URL] = []
            for entry in entries {
                let name = entry.lastPathComponent
                guard !name.hasPrefix("."), !excludingInbox || !isReserved(name) else { continue }
                let values: URLResourceValues
                do {
                    values = try entry.resourceValues(forKeys: properties)
                } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                    // A concurrent rename/removal must not break the whole sidebar.
                    continue
                }
                guard values.isDirectory == true, values.isSymbolicLink != true,
                      values.isHidden != true, values.isPackage != true else { continue }
                folders.append(entry)
            }
            return folders.sorted {
                let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                return order == .orderedSame ? $0.lastPathComponent < $1.lastPathComponent : order == .orderedAscending
            }
        } catch let error as LibraryFolderError {
            throw error
        } catch {
            throw LibraryFolderError.operationFailed(error.localizedDescription)
        }
    }

    @discardableResult
    public static func createProject(named name: String, in root: URL, parentRelativePath: String? = nil) throws -> URL {
        let root = try canonicalRoot(root)
        let cleanName = try validatedProjectName(name, allowInboxName: parentRelativePath != nil)
        let parent = try parentRelativePath.map { try directory(at: $0, in: root) } ?? root
        let destination = parent.appendingPathComponent(cleanName, isDirectory: true).standardizedFileURL
        guard destination.deletingLastPathComponent().path == parent.path else { throw LibraryFolderError.outsideLibrary }
        let manager = FileManager.default
        // attributesOfItem also notices dangling symbolic links, unlike fileExists.
        guard !manager.fileExists(atPath: destination.path),
              (try? manager.attributesOfItem(atPath: destination.path)) == nil else {
            throw LibraryFolderError.alreadyExists(cleanName)
        }
        guard destination.resolvingSymlinksInPath().deletingLastPathComponent().path == parent.path else {
            throw LibraryFolderError.outsideLibrary
        }
        do {
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            return destination
        } catch {
            if manager.fileExists(atPath: destination.path) || (try? manager.attributesOfItem(atPath: destination.path)) != nil {
                throw LibraryFolderError.alreadyExists(cleanName)
            }
            throw LibraryFolderError.operationFailed(error.localizedDescription)
        }
    }

    /// Renames a real project directory without replacing any existing entry.
    @discardableResult
    public static func renameProject(named oldName: String, to newName: String, in root: URL) throws -> URL {
        _ = try validatedProjectName(oldName)
        return try renameProject(at: oldName, to: newName, in: root)
    }

    /// Renames one folder and its complete subtree, preserving file identities and contents.
    @discardableResult
    public static func renameProject(at relativePath: String, to newName: String, in root: URL) throws -> URL {
        let root = try canonicalRoot(root)
        // Keep the source spelling intact: externally created folders can contain surrounding spaces.
        let source = try directory(at: relativePath, in: root)
        let parent = source.deletingLastPathComponent()
        let cleanName = try validatedProjectName(newName, allowInboxName: parent.path != root.path)
        let destination = parent.appendingPathComponent(cleanName, isDirectory: true).standardizedFileURL
        guard destination.deletingLastPathComponent().path == parent.path else { throw LibraryFolderError.outsideLibrary }
        let manager = FileManager.default
        do {
            let sourceAttributes = try manager.attributesOfItem(atPath: source.path)
            guard sourceAttributes[.type] as? FileAttributeType == .typeDirectory,
                  try source.resourceValues(forKeys: [.isHiddenKey]).isHidden != true else {
                throw LibraryFolderError.operationFailed("原作品集必须是素材库中的真实可见文件夹。")
            }
            guard source.resolvingSymlinksInPath().deletingLastPathComponent().path == parent.path else {
                throw LibraryFolderError.outsideLibrary
            }
            if source.lastPathComponent == cleanName { return source }

            let changesOnlyCase = source.lastPathComponent.caseInsensitiveCompare(cleanName) == .orderedSame
            if let existing = try? manager.attributesOfItem(atPath: destination.path) {
                // On a case-insensitive volume the new spelling resolves to the source itself.
                guard changesOnlyCase, existing[.type] as? FileAttributeType == .typeDirectory,
                      sameItem(sourceAttributes, existing) else { throw LibraryFolderError.alreadyExists(cleanName) }
            }

            if changesOnlyCase {
                let temporary = parent.appendingPathComponent("\(LibraryLayout.metadataDirectoryName)-rename-\(UUID().uuidString)", isDirectory: true)
                try moveExclusively(from: source, to: temporary)
                do {
                    try moveExclusively(from: temporary, to: destination)
                } catch {
                    do {
                        try moveExclusively(from: temporary, to: source)
                    } catch {
                        // A concurrent entry can block rollback. Keep the original data for recovery.
                        throw LibraryFolderError.operationFailed("重命名未完成，原文件已保留在 \(temporary.path)，请恢复该文件夹。")
                    }
                    throw error
                }
            } else {
                try moveExclusively(from: source, to: destination)
            }
            return destination
        } catch let error as LibraryFolderError {
            throw error
        } catch {
            if (error as NSError).domain == NSPOSIXErrorDomain, (error as NSError).code == Int(EEXIST) {
                throw LibraryFolderError.alreadyExists(cleanName)
            }
            throw LibraryFolderError.operationFailed(error.localizedDescription)
        }
    }

    private static func validatedProjectName(_ name: String, allowInboxName: Bool = false) throws -> String {
        let controlCharacters = CharacterSet.controlCharacters.union(.newlines)
        guard name.rangeOfCharacter(from: controlCharacters) == nil else {
            throw LibraryFolderError.invalidName("名称不能包含换行、制表符或其他控制字符。")
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw LibraryFolderError.invalidName("请填写作品集名称。") }
        guard cleanName.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil else {
            throw LibraryFolderError.invalidName("名称不能包含 /、\\ 或 :，也不能填写多层路径。")
        }
        guard !isReserved(cleanName) || (allowInboxName && cleanName.caseInsensitiveCompare(LibraryLayout.inboxDirectoryName) == .orderedSame) else {
            throw LibraryFolderError.reservedName(cleanName)
        }
        guard cleanName != ".", cleanName != "..", !cleanName.hasPrefix(".") else {
            throw LibraryFolderError.invalidName("名称不能是 .、..，也不能以句点开头。")
        }
        return cleanName
    }

    private static func sameItem(_ lhs: [FileAttributeKey: Any], _ rhs: [FileAttributeKey: Any]) -> Bool {
        guard let leftDevice = lhs[.systemNumber] as? NSNumber, let rightDevice = rhs[.systemNumber] as? NSNumber,
              let leftID = lhs[.systemFileNumber] as? NSNumber, let rightID = rhs[.systemFileNumber] as? NSNumber else { return false }
        return leftDevice == rightDevice && leftID == rightID
    }

    private static func moveExclusively(from source: URL, to destination: URL) throws {
        let (result, errorCode) = source.path.withCString { sourcePath in
            destination.path.withCString { destinationPath in
                let result = renamex_np(sourcePath, destinationPath, UInt32(RENAME_EXCL))
                return (result, errno)
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errorCode), userInfo: [NSFilePathErrorKey: destination.path])
        }
    }

    private static func canonicalRoot(_ root: URL) throws -> URL {
        guard root.isFileURL else { throw LibraryFolderError.invalidRoot }
        let canonical = root.resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LibraryFolderError.invalidRoot
        }
        return canonical
    }

    private static func isReserved(_ name: String) -> Bool {
        name.caseInsensitiveCompare(LibraryLayout.inboxDirectoryName) == .orderedSame || name.caseInsensitiveCompare(LibraryLayout.metadataDirectoryName) == .orderedSame
    }
}
