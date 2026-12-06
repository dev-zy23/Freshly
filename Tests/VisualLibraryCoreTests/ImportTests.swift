// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import XCTest
@testable import VisualLibraryCore

final class ImportTests: XCTestCase {
    private func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryImport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.resolvingSymlinksInPath()
    }

    private func file(_ name: String, in directory: URL, content: String = "original") throws -> URL {
        let file = directory.appendingPathComponent(name)
        try Data(content.utf8).write(to: file)
        return file
    }

    func testSameFolderPasteDuplicatesButOrdinaryImportKeepsExistingOriginal() throws {
        let root = try directory()
        let folder = try LibraryFolders.createProject(named: "作品集", in: root)
        let original = try file("参考.png", in: folder)
        XCTAssertNil(try LibraryImport.copy(original, to: folder, in: root))
        let duplicate = try XCTUnwrap(LibraryImport.copy(original, to: folder, in: root, allowLibraryCopies: true))
        XCTAssertEqual(duplicate.lastPathComponent, "参考 2.png")
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: duplicate), try Data(contentsOf: original))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testCrossFolderPasteCopiesLibraryMediaWhileExternalFoldersStillImport() throws {
        let root = try directory()
        let first = try LibraryFolders.createProject(named: "作品集一", in: root)
        let inbox = root.appendingPathComponent(LibraryLayout.inboxDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        let original = try file("video.mov", in: first)
        let copied = try XCTUnwrap(LibraryImport.copy(original, to: inbox, in: root, allowLibraryCopies: true))
        XCTAssertEqual(copied.deletingLastPathComponent(), inbox)
        XCTAssertEqual(try Data(contentsOf: copied), try Data(contentsOf: original))
        let external = try directory()
        let externalImage = try file("incoming.heic", in: external)
        let copiedFolder = try XCTUnwrap(LibraryImport.copy(external, to: inbox, in: root))
        XCTAssertEqual(try Data(contentsOf: copiedFolder.appendingPathComponent(externalImage.lastPathComponent)), try Data(contentsOf: externalImage))
        XCTAssertThrowsError(try LibraryImport.copy(first, to: inbox, in: root, allowLibraryCopies: true))
    }

    func testCollisionsIncludingDanglingLinksNeverReplaceExistingEntries() throws {
        let root = try directory()
        let folder = try LibraryFolders.createProject(named: "目标", in: root)
        let external = try directory()
        let source = try file("image.png", in: external, content: "incoming")
        let existing = try file("image.png", in: folder, content: "keep me")
        let broken = folder.appendingPathComponent("image 2.png")
        let missing = external.appendingPathComponent("missing")
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: missing)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("image 3.png"), withIntermediateDirectories: false)
        let copied = try XCTUnwrap(LibraryImport.copy(source, to: folder, in: root))
        XCTAssertEqual(copied.lastPathComponent, "image 4.png")
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep me".utf8))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: broken.path), missing.path)
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: copied))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".import-") })
    }

    func testHiddenMetadataSymlinksAndRecursiveFoldersAreRejectedWithoutChangingSources() throws {
        let root = try directory()
        let folder = try LibraryFolders.createProject(named: "目标", in: root)
        let external = try directory()
        let source = try file("image.png", in: external)
        let metadata = root.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false)
        let privateFile = try file("private.png", in: metadata)
        let hidden = try file(".hidden.png", in: folder)
        let link = folder.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let linkedFolder = root.appendingPathComponent("链接")
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: external)
        for invalid in [privateFile, hidden, link, linkedFolder.appendingPathComponent("image.png")] {
            XCTAssertThrowsError(try LibraryImport.copy(invalid, to: folder, in: root, allowLibraryCopies: true))
        }
        for target in [root, metadata, linkedFolder, external] {
            XCTAssertThrowsError(try LibraryImport.copy(source, to: target, in: root))
        }
        XCTAssertThrowsError(try LibraryImport.copy(root, to: folder, in: root))
        XCTAssertThrowsError(try LibraryImport.copy(root.deletingLastPathComponent(), to: folder, in: root))
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: privateFile), Data("original".utf8))
    }

    func testExternalImageImportsIntoNestedDateFolderThroughLibraryRootAlias() throws {
        let root = try directory(), external = try directory()
        _ = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let date = try LibraryFolders.createProject(named: "2026年9月2日", in: root, parentRelativePath: "阿勒泰")
        let source = try file("照片.png", in: external)
        let aliasParent = try directory()
        let alias = aliasParent.appendingPathComponent("素材库别名")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let suppliedTarget = alias.appendingPathComponent("阿勒泰/2026年9月2日", isDirectory: true)

        let imported = try XCTUnwrap(LibraryImport.copy(source, to: suppliedTarget, in: alias))
        let second = try XCTUnwrap(LibraryImport.copy(source, to: date, in: alias))

        XCTAssertEqual(imported.deletingLastPathComponent(), date)
        XCTAssertEqual(second.lastPathComponent, "照片 2.png")
        XCTAssertEqual(try Data(contentsOf: imported), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: date.path).contains { $0.hasPrefix(".import-") })
    }

    func testNestedLibraryImportsSkipDuplicatesUnlessClipboardExplicitlyCopies() throws {
        let root = try directory()
        _ = try LibraryFolders.createProject(named: "来源", in: root)
        let sourceFolder = try LibraryFolders.createProject(named: "日期", in: root, parentRelativePath: "来源")
        _ = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let target = try LibraryFolders.createProject(named: "2026年9月2日", in: root, parentRelativePath: "阿勒泰")
        let source = try file("照片.png", in: sourceFolder)

        XCTAssertNil(try LibraryImport.copy(source, to: target, in: root))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
        let copy = try XCTUnwrap(LibraryImport.copy(source, to: target, in: root, allowLibraryCopies: true))
        XCTAssertNil(try LibraryImport.copy(copy, to: target, in: root))
        let duplicate = try XCTUnwrap(LibraryImport.copy(copy, to: target, in: root, allowLibraryCopies: true))

        XCTAssertEqual(duplicate.lastPathComponent, "照片 2.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: copy))
        XCTAssertEqual(try Data(contentsOf: duplicate), try Data(contentsOf: copy))
        let sourceInode = try FileManager.default.attributesOfItem(atPath: source.path)[.systemFileNumber] as? NSNumber
        let copyInode = try FileManager.default.attributesOfItem(atPath: copy.path)[.systemFileNumber] as? NSNumber
        XCTAssertNotEqual(sourceInode, copyInode)
    }

    func testNestedDestinationsRejectLinkedAncestorsHiddenPathsAndRootItself() throws {
        let root = try directory(), external = try directory()
        let folder = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let date = try LibraryFolders.createProject(named: "日期", in: root, parentRelativePath: "阿勒泰")
        let source = try file("照片.png", in: external)
        let outsideDate = external.appendingPathComponent("日期", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDate, withIntermediateDirectories: false)
        let hidden = folder.appendingPathComponent(".隐藏/日期", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        let externalLink = folder.appendingPathComponent("外部链接")
        try FileManager.default.createSymbolicLink(at: externalLink, withDestinationURL: external)
        let internalLink = folder.appendingPathComponent("内部链接")
        try FileManager.default.createSymbolicLink(at: internalLink, withDestinationURL: folder)
        let missingLink = folder.appendingPathComponent("失效链接")
        try FileManager.default.createSymbolicLink(at: missingLink, withDestinationURL: external.appendingPathComponent("不存在"))
        for target in [root, external, hidden, externalLink.appendingPathComponent("日期"), internalLink.appendingPathComponent("日期"), missingLink.appendingPathComponent("日期")] {
            XCTAssertThrowsError(try LibraryImport.copy(source, to: target, in: root)) { error in
                guard case LibraryImportError.invalidDestination = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: date.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outsideDate.path), [])
    }
}
