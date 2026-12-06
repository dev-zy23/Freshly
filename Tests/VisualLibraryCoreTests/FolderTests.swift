// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import XCTest
@testable import VisualLibraryCore

final class FolderTests: XCTestCase {
    private func fixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryFolderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testCreatesTrimmedChineseProjectAsRealEmptyDirectory() throws {
        let root = try fixtureRoot()
        let project = try LibraryFolders.createProject(named: "  阅读 App  ", in: root)
        XCTAssertEqual(project.lastPathComponent, "阅读 App")
        XCTAssertEqual(project.deletingLastPathComponent().path, root.resolvingSymlinksInPath().path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path), [])
        XCTAssertEqual(try LibraryFolders.list(in: root), ["阅读 App"])
        XCTAssertEqual(try project.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, true)
    }

    func testListIncludesEmptyDirectoriesAndUsesNaturalOrdering() throws {
        let root = try fixtureRoot()
        XCTAssertTrue(try LibraryFolders.list(in: root).isEmpty)
        for name in ["项目10", "项目2", "空项目", "收集箱", LibraryLayout.metadataDirectoryName, ".隐藏项目"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
        }
        try Data("不是文件夹".utf8).write(to: root.appendingPathComponent("素材.png"))
        let expected = ["项目10", "项目2", "空项目"].sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        XCTAssertEqual(try LibraryFolders.list(in: root), expected)
    }

    func testRejectsTraversalHiddenReservedAndControlNamesWithoutCreatingAnything() throws {
        let root = try fixtureRoot()
        let invalidNames = ["", "   ", ".", "..", "/外部", "项目/页面", "项目\\页面", "项目:页面", "\n项目", "项目\n", "项\t目", "项目\u{0000}", "项目\u{2028}页面", ".隐藏", "收集箱", LibraryLayout.metadataDirectoryName, LibraryLayout.metadataDirectoryName.uppercased()]
        for name in invalidNames {
            XCTAssertThrowsError(try LibraryFolders.createProject(named: name, in: root), "Should reject \(name.debugDescription)") { error in
                XCTAssertTrue(error is LibraryFolderError)
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testExistingFilesAndDirectoriesAreNeverOverwritten() throws {
        let root = try fixtureRoot()
        let file = root.appendingPathComponent("文件同名")
        let bytes = Data("必须原样保留".utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try LibraryFolders.createProject(named: "文件同名", in: root))
        XCTAssertEqual(try Data(contentsOf: file), bytes)

        let project = try LibraryFolders.createProject(named: "已有项目", in: root)
        let original = project.appendingPathComponent("原件.png")
        try bytes.write(to: original)
        XCTAssertThrowsError(try LibraryFolders.createProject(named: "已有项目", in: root))
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path), ["原件.png"])
    }

    func testSymbolicLinksAreNotListedOrOverwritten() throws {
        let base = try fixtureRoot()
        let root = base.appendingPathComponent("素材库", isDirectory: true)
        let outside = base.appendingPathComponent("外部目录", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        _ = try LibraryFolders.createProject(named: "真实项目", in: root)
        let alias = root.appendingPathComponent("目录快捷方式")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
        let broken = root.appendingPathComponent("失效快捷方式")
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: base.appendingPathComponent("不存在"))

        XCTAssertEqual(try LibraryFolders.list(in: root), ["真实项目"])
        XCTAssertThrowsError(try LibraryFolders.createProject(named: "目录快捷方式", in: root))
        XCTAssertThrowsError(try LibraryFolders.createProject(named: "失效快捷方式", in: root))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: alias.path), outside.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    func testCanonicalRootKeepsCreationInsideSymlinkTarget() throws {
        let base = try fixtureRoot()
        let realRoot = base.appendingPathComponent("真实素材库", isDirectory: true)
        let rootAlias = base.appendingPathComponent("素材库别名")
        try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: rootAlias, withDestinationURL: realRoot)
        let project = try LibraryFolders.createProject(named: "设计项目", in: rootAlias)
        XCTAssertEqual(project.deletingLastPathComponent().path, realRoot.resolvingSymlinksInPath().path)
        XCTAssertEqual(try LibraryFolders.list(in: rootAlias), ["设计项目"])
        XCTAssertEqual(try LibraryFolders.list(in: realRoot), ["设计项目"])
    }

    func testRejectsMissingNonDirectoryAndNonFileRoots() throws {
        let base = try fixtureRoot()
        let file = base.appendingPathComponent("普通文件")
        try Data([1]).write(to: file)
        for root in [base.appendingPathComponent("不存在"), file, URL(string: "https://example.invalid/library")!] {
            XCTAssertThrowsError(try LibraryFolders.list(in: root))
            XCTAssertThrowsError(try LibraryFolders.createProject(named: "项目", in: root))
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: "旧项目", to: "新项目", in: root))
        }
    }

    func testCaseCollisionRespectsUnderlyingFilesystem() throws {
        let root = try fixtureRoot()
        let original = try LibraryFolders.createProject(named: "Reading App", in: root)
        let alternate = root.appendingPathComponent("reading app")
        if FileManager.default.fileExists(atPath: alternate.path) {
            XCTAssertThrowsError(try LibraryFolders.createProject(named: "reading app", in: root))
            XCTAssertEqual(try LibraryFolders.list(in: root), [original.lastPathComponent])
        } else {
            // Case-sensitive volumes legitimately allow both distinct directory names.
            _ = try LibraryFolders.createProject(named: "reading app", in: root)
            XCTAssertEqual(try LibraryFolders.list(in: root).count, 2)
        }
    }

    func testRenamesProjectAndPreservesNestedFilesThroughCanonicalRoot() throws {
        let base = try fixtureRoot()
        let root = base.appendingPathComponent("素材库", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let alias = base.appendingPathComponent("库别名")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let source = try LibraryFolders.createProject(named: "旧项目", in: root)
        let nested = source.appendingPathComponent("子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let bytes = Data("原始素材".utf8)
        try bytes.write(to: nested.appendingPathComponent("原件.png"))

        let renamed = try LibraryFolders.renameProject(named: "旧项目", to: "  新项目  ", in: alias)

        XCTAssertEqual(renamed.lastPathComponent, "新项目")
        XCTAssertEqual(renamed.deletingLastPathComponent().path, root.resolvingSymlinksInPath().path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: renamed.appendingPathComponent("子目录/原件.png")), bytes)
        XCTAssertEqual(try LibraryFolders.list(in: root), ["新项目"])
    }

    func testRenamesEmptyProjectAndSameNameIsNoOp() throws {
        let root = try fixtureRoot()
        let original = try LibraryFolders.createProject(named: "空项目", in: root)
        let identity = try FileManager.default.attributesOfItem(atPath: original.path)[.systemFileNumber] as? NSNumber
        let unchanged = try LibraryFolders.renameProject(named: "空项目", to: " 空项目 ", in: root)
        XCTAssertEqual(unchanged, original)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: original.path)[.systemFileNumber] as? NSNumber, identity)

        let renamed = try LibraryFolders.renameProject(named: "空项目", to: "改名后", in: root)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: renamed.path), [])
        XCTAssertEqual(try LibraryFolders.list(in: root), ["改名后"])
    }

    func testRenameNeverOverwritesFilesDirectoriesOrSymbolicLinks() throws {
        let root = try fixtureRoot()
        let source = try LibraryFolders.createProject(named: "原项目", in: root)
        let bytes = Data("不能覆盖".utf8)
        try bytes.write(to: source.appendingPathComponent("原件"))
        let file = root.appendingPathComponent("文件")
        try bytes.write(to: file)
        let directory = try LibraryFolders.createProject(named: "已有项目", in: root)
        try bytes.write(to: directory.appendingPathComponent("已有原件"))
        let link = root.appendingPathComponent("链接")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        let broken = root.appendingPathComponent("失效链接")
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: root.appendingPathComponent("不存在"))

        for name in ["文件", "已有项目", "链接", "失效链接"] {
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: "原项目", to: name, in: root)) { error in
                guard case LibraryFolderError.alreadyExists = error else { return XCTFail("Unexpected error: \(error)") }
            }
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("原件")), bytes)
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("已有原件")), bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), directory.path)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: broken.path), root.appendingPathComponent("不存在").path)
    }

    func testRenameRejectsInvalidNamesAndNonProjectSources() throws {
        let base = try fixtureRoot()
        let root = base.appendingPathComponent("库", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        _ = try LibraryFolders.createProject(named: "原项目", in: root)
        for name in ["", "  ", ".", "..", "../外部", "项目/页面", "项目\\页面", "项目:页面", "项目\n", "项\t目", "项目\u{0000}", ".隐藏", "收集箱", LibraryLayout.metadataDirectoryName.uppercased()] {
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: "原项目", to: name, in: root), name.debugDescription)
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: name, to: "新项目", in: root), name.debugDescription)
        }
        let outside = base.appendingPathComponent("外部", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("快捷方式"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("内部链接"), withDestinationURL: root.appendingPathComponent("原项目"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("失效链接"), withDestinationURL: base.appendingPathComponent("不存在"))
        try Data([1]).write(to: root.appendingPathComponent("文件"))
        for name in ["不存在", "文件", "快捷方式", "内部链接", "失效链接"] {
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: name, to: "新项目", in: root))
            XCTAssertThrowsError(try LibraryFolders.renameProject(named: name, to: name, in: root))
        }
        XCTAssertEqual(try LibraryFolders.list(in: root), ["原项目"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("新项目").path))
    }

    func testCaseOnlyRenamePreservesDirectoryAndLeavesNoTemporaryEntry() throws {
        let root = try fixtureRoot()
        let source = try LibraryFolders.createProject(named: "Reading App", in: root)
        let bytes = Data("原始素材".utf8)
        try bytes.write(to: source.appendingPathComponent("原件"))
        let identity = try FileManager.default.attributesOfItem(atPath: source.path)[.systemFileNumber] as? NSNumber

        let renamed = try LibraryFolders.renameProject(named: "Reading App", to: "reading app", in: root)

        XCTAssertEqual(renamed.lastPathComponent, "reading app")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["reading app"])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: renamed.path)[.systemFileNumber] as? NSNumber, identity)
        XCTAssertEqual(try Data(contentsOf: renamed.appendingPathComponent("原件")), bytes)
    }

    func testCaseOnlyRenameDoesNotReplaceDistinctDirectoryOnCaseSensitiveVolume() throws {
        let root = try fixtureRoot()
        let source = try LibraryFolders.createProject(named: "Project", in: root)
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("project").path) else { return }
        let destination = try LibraryFolders.createProject(named: "project", in: root)
        try Data([1]).write(to: source.appendingPathComponent("原件"))
        try Data([2]).write(to: destination.appendingPathComponent("原件"))

        XCTAssertThrowsError(try LibraryFolders.renameProject(named: "Project", to: "project", in: root))
        XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("原件")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("原件")), Data([2]))
    }

    func testCreatesDateSubfoldersAndEnumeratesHierarchyWithoutInboxOrLinks() throws {
        let root = try fixtureRoot()
        let album = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        _ = try LibraryFolders.createProject(named: "2026年9月10日", in: root, parentRelativePath: "阿勒泰")
        let day = try LibraryFolders.createProject(named: " 2026年9月2日 ", in: root, parentRelativePath: "阿勒泰")
        _ = try LibraryFolders.createProject(named: "上午", in: root, parentRelativePath: "阿勒泰/2026年9月2日")
        let inbox = root.appendingPathComponent("收集箱/不显示的子目录")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: album.appendingPathComponent(".隐藏"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: album.appendingPathComponent("日期链接"), withDestinationURL: day)
        try FileManager.default.createSymbolicLink(at: album.appendingPathComponent("失效链接"), withDestinationURL: root.appendingPathComponent("不存在"))

        let tree = try LibraryFolders.tree(in: root)

        XCTAssertEqual(try LibraryFolders.list(in: root), ["阿勒泰"])
        XCTAssertEqual(tree.map(\.relativePath), ["阿勒泰", "阿勒泰/2026年9月2日", "阿勒泰/2026年9月2日/上午", "阿勒泰/2026年9月10日"])
        XCTAssertEqual(tree.map(\.depth), [0, 1, 2, 1])
        XCTAssertEqual(tree[1].name, "2026年9月2日")
        XCTAssertEqual(tree[1].parentPath, "阿勒泰")
        XCTAssertNil(tree[0].parentPath)
        XCTAssertEqual(try LibraryFolders.directory(at: tree[2].relativePath, in: root), day.appendingPathComponent("上午", isDirectory: true))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path), [])
    }

    func testNestedCreationRejectsTraversalMissingAndLinkedParents() throws {
        let root = try fixtureRoot(), outside = try fixtureRoot()
        let album = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        try FileManager.default.createDirectory(at: album.appendingPathComponent(".隐藏"), withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("收集箱"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: album.appendingPathComponent("外链"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: album.appendingPathComponent("内链"), withDestinationURL: album)
        try FileManager.default.createSymbolicLink(at: album.appendingPathComponent("失效链接"), withDestinationURL: outside.appendingPathComponent("缺失"))
        try Data([1]).write(to: album.appendingPathComponent("文件"))
        for parent in ["", "/", ".", "..", "../外部", "阿勒泰/../外部", "阿勒泰//", "收集箱", "阿勒泰/.隐藏", "阿勒泰/外链", "阿勒泰/内链", "阿勒泰/失效链接", "阿勒泰/文件", "阿勒泰/缺失"] {
            XCTAssertThrowsError(try LibraryFolders.createProject(named: "不应新建", in: root, parentRelativePath: parent), parent)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: album.appendingPathComponent("不应新建").path))
        XCTAssertThrowsError(try LibraryFolders.directory(at: "收集箱", in: root))
        XCTAssertEqual(try LibraryFolders.directory(at: "收集箱", in: root, allowInbox: true), root.resolvingSymlinksInPath().appendingPathComponent("收集箱", isDirectory: true))
    }

    func testNestedRenamePreservesEntireSubtreeAndNeverReplacesSibling() throws {
        let root = try fixtureRoot()
        _ = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let old = try LibraryFolders.createProject(named: "九月二日", in: root, parentRelativePath: "阿勒泰")
        let nested = try LibraryFolders.createProject(named: "上午", in: root, parentRelativePath: "阿勒泰/九月二日")
        let asset = nested.appendingPathComponent("照片.png")
        try Data("原始素材".utf8).write(to: asset)
        let scanner = MediaScanner(stabilityInterval: 0)
        var record = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        record.favorite = true; record.tags = ["旅行"]; record.note = "拍摄备注"
        let sibling = try LibraryFolders.createProject(named: "九月三日", in: root, parentRelativePath: "阿勒泰")
        try Data([2]).write(to: sibling.appendingPathComponent("保留.png"))
        XCTAssertThrowsError(try LibraryFolders.renameProject(at: "阿勒泰/九月二日", to: "九月三日", in: root))

        let renamed = try LibraryFolders.renameProject(at: "阿勒泰/九月二日", to: " 2026年9月2日 ", in: root)
        let rescanned = try scanner.scan(root: root, existing: [record])
        let moved = try XCTUnwrap(rescanned.first { $0.id == record.id })

        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(moved.relativePath, "阿勒泰/2026年9月2日/上午/照片.png")
        XCTAssertEqual(moved.fileIdentity, record.fileIdentity)
        XCTAssertEqual(moved.favorite, record.favorite)
        XCTAssertEqual(moved.tags, record.tags)
        XCTAssertEqual(moved.note, record.note)
        XCTAssertEqual(try Data(contentsOf: renamed.appendingPathComponent("上午/照片.png")), Data("原始素材".utf8))
        XCTAssertEqual(try Data(contentsOf: sibling.appendingPathComponent("保留.png")), Data([2]))
        let upper = try LibraryFolders.renameProject(at: "阿勒泰", to: "阿勒泰旅行", in: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: upper.appendingPathComponent("2026年9月2日/上午/照片.png").path))
    }

    func testInboxNameIsReservedOnlyAtTheLibraryRootAndExternalVisibleNamesResolveSafely() throws {
        let root = try fixtureRoot()
        let album = try LibraryFolders.createProject(named: "阿勒泰", in: root)
        let nestedInbox = try LibraryFolders.createProject(named: "收集箱", in: root, parentRelativePath: "阿勒泰")
        let externalName = album.appendingPathComponent("Finder:原有名称", isDirectory: true)
        try FileManager.default.createDirectory(at: externalName, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("收集箱/不应列出"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try LibraryFolders.createProject(named: "收集箱", in: root))
        XCTAssertEqual(try LibraryFolders.directory(at: "阿勒泰/收集箱", in: root), nestedInbox)
        XCTAssertEqual(try LibraryFolders.directory(at: "阿勒泰/Finder:原有名称", in: root), externalName)
        XCTAssertEqual(Set(try LibraryFolders.tree(in: root).map(\.relativePath)), ["阿勒泰", "阿勒泰/收集箱", "阿勒泰/Finder:原有名称"])
        let renamed = try LibraryFolders.renameProject(at: "阿勒泰/Finder:原有名称", to: "日期", in: root)
        XCTAssertEqual(renamed.deletingLastPathComponent(), album)
        XCTAssertEqual(try LibraryFolders.renameProject(at: "阿勒泰/日期", to: "日期二", in: root).lastPathComponent, "日期二")
    }
}
