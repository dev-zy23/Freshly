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
            return "项目文件夹名称无效：\(reason)"
        case .reservedName(let name):
            return "“\(name)”是应用保留的文件夹名称，请使用其他名称。"
        case .alreadyExists(let name):
            return "素材库中已存在“\(name)”，请换一个名称；已有文件不会被覆盖。"
        case .outsideLibrary:
            return "项目文件夹必须直接建立在当前素材库中。"
        case .operationFailed(let reason):
            return "项目文件夹操作失败：\(reason)"
        }
    }
}

/// Project folders are real, single-level directories alongside the collection inbox.
public enum LibraryFolders {
    public static func list(in root: URL) throws -> [String] {
        let root = try canonicalRoot(root)
        let properties: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey]
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: Array(properties),
                options: [.skipsHiddenFiles]
            )
            var names: [String] = []
            for entry in entries {
                let name = entry.lastPathComponent
                guard !name.hasPrefix("."), !isReserved(name) else { continue }
                let values: URLResourceValues
                do {
                    values = try entry.resourceValues(forKeys: properties)
                } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                    // A concurrent rename/removal must not break the whole sidebar.
                    continue
                }
                guard values.isDirectory == true, values.isSymbolicLink != true, values.isHidden != true else { continue }
                names.append(name)
            }
            return names.sorted {
                let order = $0.localizedStandardCompare($1)
                return order == .orderedSame ? $0 < $1 : order == .orderedAscending
            }
        } catch let error as LibraryFolderError {
            throw error
        } catch {
            throw LibraryFolderError.operationFailed(error.localizedDescription)
        }
    }

    @discardableResult
    public static func createProject(named name: String, in root: URL) throws -> URL {
        let root = try canonicalRoot(root)
        let cleanName = try validatedProjectName(name)

        let destination = root.appendingPathComponent(cleanName, isDirectory: true).standardizedFileURL
        guard destination.deletingLastPathComponent().path == root.path else { throw LibraryFolderError.outsideLibrary }
        let manager = FileManager.default
        // attributesOfItem also notices dangling symbolic links, unlike fileExists.
        guard !manager.fileExists(atPath: destination.path),
              (try? manager.attributesOfItem(atPath: destination.path)) == nil else {
            throw LibraryFolderError.alreadyExists(cleanName)
        }
        guard destination.resolvingSymlinksInPath().deletingLastPathComponent().path == root.path else {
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
        let root = try canonicalRoot(root)
        _ = try validatedProjectName(oldName)
        let cleanName = try validatedProjectName(newName)
        // Keep the source spelling intact: externally created folders can contain surrounding spaces.
        let source = root.appendingPathComponent(oldName, isDirectory: true).standardizedFileURL
        let destination = root.appendingPathComponent(cleanName, isDirectory: true).standardizedFileURL
        guard source.deletingLastPathComponent().path == root.path,
              destination.deletingLastPathComponent().path == root.path else { throw LibraryFolderError.outsideLibrary }
        let manager = FileManager.default
        do {
            let sourceAttributes = try manager.attributesOfItem(atPath: source.path)
            guard sourceAttributes[.type] as? FileAttributeType == .typeDirectory,
                  try source.resourceValues(forKeys: [.isHiddenKey]).isHidden != true else {
                throw LibraryFolderError.operationFailed("原项目必须是素材库中的真实可见一级文件夹。")
            }
            guard source.resolvingSymlinksInPath().deletingLastPathComponent().path == root.path else {
                throw LibraryFolderError.outsideLibrary
            }
            if oldName == cleanName { return source }

            let changesOnlyCase = oldName.caseInsensitiveCompare(cleanName) == .orderedSame
            if let existing = try? manager.attributesOfItem(atPath: destination.path) {
                // On a case-insensitive volume the new spelling resolves to the source itself.
                guard changesOnlyCase, existing[.type] as? FileAttributeType == .typeDirectory,
                      sameItem(sourceAttributes, existing) else { throw LibraryFolderError.alreadyExists(cleanName) }
            }

            if changesOnlyCase {
                let temporary = root.appendingPathComponent("\(LibraryLayout.metadataDirectoryName)-rename-\(UUID().uuidString)", isDirectory: true)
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

    private static func validatedProjectName(_ name: String) throws -> String {
        let controlCharacters = CharacterSet.controlCharacters.union(.newlines)
        guard name.rangeOfCharacter(from: controlCharacters) == nil else {
            throw LibraryFolderError.invalidName("名称不能包含换行、制表符或其他控制字符。")
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw LibraryFolderError.invalidName("请填写项目名称。") }
        guard cleanName.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil else {
            throw LibraryFolderError.invalidName("名称不能包含 /、\\ 或 :，也不能填写多层路径。")
        }
        guard !isReserved(cleanName) else { throw LibraryFolderError.reservedName(cleanName) }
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
        name.caseInsensitiveCompare("收集箱") == .orderedSame || name.caseInsensitiveCompare(LibraryLayout.metadataDirectoryName) == .orderedSame
    }
}
