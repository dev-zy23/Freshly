// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import XCTest
@testable import VisualLibraryCore

final class MoveTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryMove-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.resolvingSymlinksInPath()
    }
    private func file(_ name: String, in directory: URL, content: String = "original") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    func testMoveRelocatesOneOriginalAndPreservesItsIdentityAndOrganization() throws {
        let root = try directory()
        let sourceFolder = try LibraryFolders.createProject(named: "作品集", in: root)
        let inbox = root.appendingPathComponent(LibraryLayout.inboxDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        let source = try file("参考.png", in: sourceFolder)
        let scanner = MediaScanner(stabilityInterval: 0)
        var record = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        record.favorite = true; record.tags = ["界面"]; record.note = "保持提示词"; record.collectionIDs = ["legacy"]
        let destination = try LibraryMove.move(source, to: inbox, in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: destination), Data("original".utf8))
        let rescanned = try scanner.scan(root: root, existing: [record])
        let moved = try XCTUnwrap(rescanned.first)
        XCTAssertEqual(rescanned.count, 1)
        XCTAssertEqual(moved.id, record.id)
        XCTAssertEqual(moved.fileIdentity, record.fileIdentity)
        XCTAssertTrue(moved.favorite)
        XCTAssertEqual(moved.tags, record.tags)
        XCTAssertEqual(moved.note, record.note)
        XCTAssertEqual(moved.collectionIDs, record.collectionIDs)
        XCTAssertTrue(moved.isInInboxFolder)
    }

    func testSameFolderIsNoOpAndCollisionsNeverOverwriteOtherEntries() throws {
        let root = try directory()
        let first = try LibraryFolders.createProject(named: "来源", in: root)
        let target = try LibraryFolders.createProject(named: "目标", in: root)
        let source = try file("video.mov", in: first)
        XCTAssertEqual(try LibraryMove.move(source, to: first, in: root), source)
        let existing = try file("video.mov", in: target, content: "existing")
        let broken = target.appendingPathComponent("video 2.mov")
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: root.appendingPathComponent("missing"))
        let moved = try LibraryMove.move(source, to: target, in: root)
        XCTAssertEqual(moved.lastPathComponent, "video 3.mov")
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertNotNil(try FileManager.default.destinationOfSymbolicLink(atPath: broken.path))
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
    }

    func testInvalidPathsFailWithoutMovingTheOriginal() throws {
        let root = try directory(), outside = try directory()
        let target = try LibraryFolders.createProject(named: "目标", in: root)
        let source = try file("image.png", in: root)
        let metadata = root.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let secret = try file("private.png", in: metadata)
        let hidden = try file(".hidden.png", in: root)
        let link = root.appendingPathComponent("链接")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let outsideFile = try file("outside.png", in: outside)
        let fileLink = root.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: source)
        for invalid in [root, metadata, outside, link] { XCTAssertThrowsError(try LibraryMove.move(source, to: invalid, in: root)) }
        for invalid in [secret, hidden, outsideFile, fileLink, link.appendingPathComponent("outside.png")] {
            XCTAssertThrowsError(try LibraryMove.move(invalid, to: target, in: root))
        }
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: secret), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: outsideFile), Data("original".utf8))
    }

    func testRollbackRestoresExactPathAndLeavesBothFilesWhenPathIsOccupied() throws {
        let root = try directory()
        let target = try LibraryFolders.createProject(named: "目标", in: root)
        let source = try file("image.png", in: root)
        var moved = try LibraryMove.move(source, to: target, in: root)
        try LibraryMove.restore(moved, to: source, in: root)
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
        moved = try LibraryMove.move(source, to: target, in: root)
        _ = try file("image.png", in: root, content: "new occupant")
        XCTAssertThrowsError(try LibraryMove.restore(moved, to: source, in: root))
        XCTAssertEqual(try Data(contentsOf: source), Data("new occupant".utf8))
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
    }

    func testTrashSourceRequiresExplicitOptInAndExactManagedLayout() throws {
        let root = try directory()
        let target = try LibraryFolders.createProject(named: "目标", in: root)
        let trash = root.appendingPathComponent("\(LibraryLayout.metadataDirectoryName)/Trash/asset-id", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let source = try file("image.png", in: trash)
        XCTAssertThrowsError(try LibraryMove.move(source, to: target, in: root))
        let wrong = try file("other.png", in: trash.deletingLastPathComponent())
        XCTAssertThrowsError(try LibraryMove.move(wrong, to: target, in: root, allowTrashSource: true))
        let moved = try LibraryMove.move(source, to: target, in: root, allowTrashSource: true)
        XCTAssertEqual(try Data(contentsOf: moved), Data("original".utf8))
        try LibraryMove.restore(moved, to: source, in: root, allowTrashDestination: true)
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
    }

    func testRestorationRecreatesMissingParentsButRejectsLiveAndDanglingDirectoryLinks() throws {
        let root = try directory(), outside = try directory()
        let original = root.appendingPathComponent("作品集/子目录/恢复.png")
        let parent = try LibraryMove.restorationDirectory(for: original, in: root)
        XCTAssertEqual(parent, original.deletingLastPathComponent())
        XCTAssertTrue(try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
        let live = root.appendingPathComponent("已替换")
        let dangling = root.appendingPathComponent("失效链接")
        let missing = outside.appendingPathComponent("仍应不存在")
        try FileManager.default.createSymbolicLink(at: live, withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missing)
        for link in [live, dangling] {
            XCTAssertThrowsError(try LibraryMove.restorationDirectory(for: link.appendingPathComponent("不能新建/image.png"), in: root))
        }
        XCTAssertThrowsError(try LibraryMove.restorationDirectory(for: root.appendingPathComponent(".library/不能新建/image.png"), in: root))
        XCTAssertThrowsError(try LibraryMove.restorationDirectory(for: outside.appendingPathComponent("image.png"), in: root))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".library").path))
    }

    func testMovesMultipleOriginalsIntoNestedDateFolderWithoutCopiesOrMetadataLoss() throws {
        let root = try directory()
        let inbox = root.appendingPathComponent("收集箱", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        _ = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let target = try LibraryFolders.createProject(named: "2026年9月2日", in: root, parentRelativePath: "阿勒泰")
        let first = try file("照片.png", in: inbox)
        let second = try file("影片.mov", in: inbox, content: "video")
        let scanner = MediaScanner(stabilityInterval: 0)
        var originals = try scanner.scan(root: root, existing: [])
        for index in originals.indices {
            originals[index].favorite = true
            originals[index].tags = ["阿勒泰"]
            originals[index].note = "保留整理信息"
        }

        let destinations = try [first, second].map { try LibraryMove.move($0, to: target, in: root) }
        let rescanned = try scanner.scan(root: root, existing: originals)

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(rescanned.count, 2)
        XCTAssertEqual(Set(rescanned.map(\.id)), Set(originals.map(\.id)))
        XCTAssertEqual(Set(rescanned.compactMap(\.fileIdentity)), Set(originals.compactMap(\.fileIdentity)))
        for record in rescanned {
            XCTAssertTrue(record.relativePath.hasPrefix("阿勒泰/2026年9月2日/"))
            XCTAssertTrue(record.favorite)
            XCTAssertEqual(record.tags, ["阿勒泰"])
            XCTAssertEqual(record.note, "保留整理信息")
            XCTAssertFalse(record.isInInboxFolder)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path), [])
        XCTAssertEqual(Set(destinations.map(\.lastPathComponent)), ["照片.png", "影片.mov"])
    }

    func testNestedMoveRejectsHiddenOrLinkedAncestorsAndKeepsOriginal() throws {
        let root = try directory(), outside = try directory()
        let folder = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let source = try file("照片.png", in: root)
        let hidden = folder.appendingPathComponent(".隐藏/日期", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        let external = outside.appendingPathComponent("日期", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
        let link = folder.appendingPathComponent("链接")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let missing = folder.appendingPathComponent("失效链接")
        try FileManager.default.createSymbolicLink(at: missing, withDestinationURL: outside.appendingPathComponent("不存在"))
        for target in [hidden, link.appendingPathComponent("日期"), missing.appendingPathComponent("日期")] {
            XCTAssertThrowsError(try LibraryMove.move(source, to: target, in: root))
        }
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: external.path), [])
    }
}
