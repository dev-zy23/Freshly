// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
import VisualLibraryCore
@testable import VisualLibraryApp

@MainActor
final class LibraryStateTests: XCTestCase {
    private enum FixtureError: Error { case scanDidNotFinish, scanFailed(String) }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VisualLibraryStateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.resolvingSymlinksInPath()
    }

    private func preservePreferences() {
        let defaults = UserDefaults.standard
        let keys = ["lastScope", "lastSelectedID", "sortOrder"]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        addTeardownBlock {
            for (key, value) in previous {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
    }

    private func writeImage(_ relativePath: String, in root: URL, width: Int = 16, height: Int = 12) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        // A complete old file bypasses the scanner's incoming-file stability wait.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path)
        return url
    }

    private func openState(in root: URL, expecting assetCount: Int) async throws -> LibraryState {
        preservePreferences()
        let state = LibraryState(restoreSavedLibrary: false)
        XCTAssertNil(state.root, "Tests must never restore a saved library bookmark")
        state.openLibrary(root, remember: false)
        try await awaitScan(state, expecting: assetCount)
        state.setScope("all")
        state.sortOrder = "name"
        return state
    }

    private func awaitScan(_ state: LibraryState, expecting assetCount: Int,
                           file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let issue = state.error {
                XCTFail(issue, file: file, line: line)
                throw FixtureError.scanFailed(issue)
            }
            if !state.isScanning && state.assets.count == assetCount { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Scan did not settle: \(state.assets.count) assets, expected \(assetCount), scanning=\(state.isScanning)", file: file, line: line)
        throw FixtureError.scanDidNotFinish
    }

    private func persistedAssets(in root: URL) throws -> [String: AssetRecord] {
        let database = try LibraryDatabase(url: root.appendingPathComponent("\(LibraryLayout.metadataDirectoryName)/library.sqlite"))
        return Dictionary(uniqueKeysWithValues: try database.fetchAssets().map { ($0.id, $0) })
    }

    private func assertOrganization(_ actual: AssetRecord, equals expected: AssetRecord,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.id, expected.id, file: file, line: line)
        XCTAssertEqual(actual.fileIdentity, expected.fileIdentity, file: file, line: line)
        XCTAssertEqual(actual.favorite, expected.favorite, file: file, line: line)
        XCTAssertEqual(actual.tags, expected.tags, file: file, line: line)
        XCTAssertEqual(actual.note, expected.note, file: file, line: line)
    }

    func testBatchDropMovesTwoOriginalsIntoNestedPortfolioAndPersistsOrganization() async throws {
        let root = try directory()
        let first = try writeImage("收集箱/01.png", in: root)
        let second = try writeImage("收集箱/02.png", in: root)
        let untouched = try writeImage("收集箱/03.png", in: root)
        _ = try LibraryFolders.createProject(named: "项目", in: root)
        let destination = try LibraryFolders.createProject(named: "日期", in: root, parentRelativePath: "项目")
        let state = try await openState(in: root, expecting: 3)
        state.setScope("inbox")
        let chosen = Array(state.visibleAssets.prefix(2))
        for (index, asset) in chosen.enumerated() {
            state.updateAsset(asset.id) {
                $0.favorite = true; $0.tags = ["旅行", "\(index)"]; $0.note = "整理备注 \(index)"
            }
        }
        let originals = Dictionary(uniqueKeysWithValues: state.assets.map { ($0.id, $0) })
        state.selectAsset(chosen[0].id)
        state.selectAsset(chosen[1].id, modifiers: [.command])
        XCTAssertEqual(state.selectedIDs, Set(chosen.map(\.id)))
        XCTAssertTrue(state.canAcceptAssetDrop(assetIDs: chosen.map(\.id), libraryPath: root.path, targetScope: "folder:项目/日期"))

        state.acceptAssetDrop(assetIDs: chosen.map(\.id), libraryPath: root.path, targetScope: "folder:项目/日期")
        try await awaitScan(state, expecting: 3)

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: untouched.path))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: destination.path)), ["01.png", "02.png"])
        XCTAssertEqual(state.visibleAssets.map(\.filename), ["03.png"])
        XCTAssertEqual(Set(state.assets.map(\.id)), Set(originals.keys))
        let persisted = try persistedAssets(in: root)
        for asset in chosen {
            let moved = try XCTUnwrap(state.assets.first { $0.id == asset.id })
            let expected = try XCTUnwrap(originals[asset.id])
            XCTAssertEqual(moved.relativePath, "项目/日期/\(asset.filename)")
            assertOrganization(moved, equals: expected)
            assertOrganization(try XCTUnwrap(persisted[asset.id]), equals: expected)
            XCTAssertEqual(persisted[asset.id]?.relativePath, moved.relativePath)
        }
    }

    func testCommandToggleAndShiftRangeUseVisibleOrderAndKeepTheRangeAnchor() async throws {
        let root = try directory()
        for index in 1...5 { _ = try writeImage("收集箱/0\(index).png", in: root) }
        let state = try await openState(in: root, expecting: 5)
        let ids = state.visibleAssets.map(\.id)

        state.selectAsset(ids[0])
        state.selectAsset(ids[2], modifiers: [.command])
        XCTAssertEqual(state.selectedIDs, [ids[0], ids[2]])
        state.selectAsset(ids[0], modifiers: [.command])
        XCTAssertEqual(state.selectedIDs, [ids[2]])

        state.selectAsset(ids[1])
        state.selectAsset(ids[3], modifiers: [.shift])
        XCTAssertEqual(state.selectedIDs, Set(ids[1...3]))
        XCTAssertEqual(state.selectedID, ids[3])
        state.selectAsset(ids[4], modifiers: [.shift])
        XCTAssertEqual(state.selectedIDs, Set(ids[1...4]))
        state.selectAsset(ids[0], modifiers: [.command, .shift])
        XCTAssertEqual(state.selectedIDs, Set(ids))
        XCTAssertEqual(state.selectedID, ids[0])
    }

    func testDeletingSelectedOriginalsUsesRecoverableTrashAndRestoresTheirMetadata() async throws {
        let root = try directory()
        for index in 1...3 { _ = try writeImage("收集箱/0\(index).png", in: root) }
        let state = try await openState(in: root, expecting: 3)
        state.setScope("inbox")
        let ids = Array(state.visibleAssets.prefix(2)).map(\.id)
        for id in ids {
            state.updateAsset(id) { $0.favorite = true; $0.tags = ["保留"]; $0.note = "恢复后仍保留" }
        }
        let originals = Dictionary(uniqueKeysWithValues: state.assets.map { ($0.id, $0) })
        state.setSelectedAssets(Set(ids), focusedID: ids[1])

        state.deleteSelectedFiles(respectingTextFocus: false)
        try await awaitScan(state, expecting: 1)

        XCTAssertEqual(Set(state.trash.map(\.id)), Set(ids))
        XCTAssertEqual(state.assets.count, 1)
        for entry in state.trash {
            let original = try XCTUnwrap(originals[entry.id])
            XCTAssertFalse(FileManager.default.fileExists(atPath: original.fileURL(in: root).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(entry.storedPath).path))
            assertOrganization(entry.asset, equals: original)
        }
        for id in ids { state.restoreTrash(id) }
        try await awaitScan(state, expecting: 3)

        XCTAssertTrue(state.trash.isEmpty)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("收集箱").path)), ["01.png", "02.png", "03.png"])
        let persisted = try persistedAssets(in: root)
        for id in ids {
            let restored = try XCTUnwrap(state.assets.first { $0.id == id })
            let original = try XCTUnwrap(originals[id])
            XCTAssertEqual(restored.relativePath, original.relativePath)
            assertOrganization(restored, equals: original)
            assertOrganization(try XCTUnwrap(persisted[id]), equals: original)
        }
    }

    func testRenamingParentPortfolioUpdatesNestedAssetsAndCurrentScopeWithoutChangingIDs() async throws {
        let root = try directory()
        _ = try writeImage("项目/日期/01.png", in: root)
        _ = try writeImage("项目/日期/上午/02.png", in: root)
        let untouched = try writeImage("收集箱/03.png", in: root)
        let state = try await openState(in: root, expecting: 3)
        state.setScope("folder:项目/日期")
        let ids = state.visibleAssets.map(\.id)
        for id in ids {
            state.updateAsset(id) { $0.favorite = true; $0.tags = ["行程"]; $0.note = "按日期整理" }
        }
        let originals = Dictionary(uniqueKeysWithValues: state.assets.map { ($0.id, $0) })
        state.setSelectedAssets(Set(ids), focusedID: ids[0])

        try state.renameProject("项目", to: "阿勒泰")
        try await awaitScan(state, expecting: 3)

        XCTAssertEqual(state.scope, "folder:阿勒泰/日期")
        XCTAssertEqual(state.selectedIDs, Set(ids))
        XCTAssertEqual(state.selectedID, ids[0])
        XCTAssertEqual(Set(state.visibleAssets.map(\.id)), Set(ids))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("项目").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("阿勒泰/日期/上午/02.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: untouched.path))
        XCTAssertTrue(state.projectFolders.contains("阿勒泰/日期/上午"))
        XCTAssertFalse(state.projectFolders.contains { $0 == "项目" || $0.hasPrefix("项目/") })
        let persisted = try persistedAssets(in: root)
        for id in ids {
            let renamed = try XCTUnwrap(state.assets.first { $0.id == id })
            let original = try XCTUnwrap(originals[id])
            XCTAssertEqual(renamed.relativePath, "阿勒泰/" + original.relativePath.dropFirst("项目/".count))
            assertOrganization(renamed, equals: original)
            assertOrganization(try XCTUnwrap(persisted[id]), equals: original)
            XCTAssertEqual(persisted[id]?.relativePath, renamed.relativePath)
        }
    }

    func testRemovingPreviewedFavoriteKeepsSelectionVisibleAndResetsPortraitZoom() async throws {
        let root = try directory()
        _ = try writeImage("收集箱/01-portrait.png", in: root, width: 16, height: 80)
        _ = try writeImage("收集箱/02-landscape.png", in: root, width: 32, height: 12)
        let state = try await openState(in: root, expecting: 2)
        let portrait = try XCTUnwrap(state.assets.first { $0.filename == "01-portrait.png" })
        let landscape = try XCTUnwrap(state.assets.first { $0.filename == "02-landscape.png" })
        XCTAssertEqual(portrait.height, 80)
        XCTAssertEqual(landscape.width, 32)
        state.toggleFavorite(landscape.id)
        state.setScope("favorite")

        // Cover both automatic advance and the surviving-multiselection focus path.
        for alsoSelectLandscape in [false, true] {
            state.toggleFavorite(portrait.id)
            let selected: Set<String> = alsoSelectLandscape ? [portrait.id, landscape.id] : [portrait.id]
            state.setSelectedAssets(selected, focusedID: portrait.id)
            // Model an already-open long-image preview without creating a window.
            state.isPreviewing = true
            state.zoomMode = "width"; state.zoomScale = 2.5; state.moviePlaying = false

            state.toggleFavorite(portrait.id)

            XCTAssertEqual(state.visibleAssets.map(\.id), [landscape.id])
            XCTAssertEqual(state.selectedID, landscape.id)
            XCTAssertEqual(state.selectedIDs, [landscape.id])
            XCTAssertEqual(state.selectedAsset?.id, landscape.id, "Main and reference previews must keep a visible asset")
            XCTAssertTrue(state.isPreviewing)
            XCTAssertEqual(state.zoomMode, "fit")
            XCTAssertEqual(state.zoomScale, 1)
            XCTAssertTrue(state.moviePlaying)
            XCTAssertEqual(state.assets.count, 2)
        }
    }

    func testBatchRestoreDropReconcilesTrashSelectionAndClearsItWhenTrashBecomesEmpty() async throws {
        let root = try directory()
        for index in 1...3 { _ = try writeImage("收集箱/0\(index).png", in: root) }
        _ = try LibraryFolders.createProject(named: "项目", in: root)
        let destination = try LibraryFolders.createProject(named: "日期", in: root, parentRelativePath: "项目")
        let state = try await openState(in: root, expecting: 3)
        let originalIDs = Set(state.assets.map(\.id))
        state.selectAllAssets()
        state.deleteSelectedFiles(respectingTextFocus: false)
        try await awaitScan(state, expecting: 0)
        state.setScope("trash")
        let removed = state.visibleAssets
        XCTAssertEqual(removed.count, 3)
        let restoredIDs = Array(removed.prefix(2)).map(\.id)
        let remainingID = try XCTUnwrap(removed.last?.id)
        state.setSelectedAssets(Set(restoredIDs), focusedID: restoredIDs.first)
        state.isPreviewing = true

        state.acceptAssetDrop(assetIDs: restoredIDs, libraryPath: root.path, targetScope: "folder:项目/日期")
        try await awaitScan(state, expecting: 2)

        XCTAssertEqual(state.visibleAssets.map(\.id), [remainingID])
        XCTAssertEqual(state.selectedID, remainingID)
        XCTAssertEqual(state.selectedIDs, [remainingID])
        XCTAssertTrue(state.selectedIDs.isDisjoint(with: restoredIDs))
        XCTAssertEqual(state.selectedAsset?.id, remainingID)
        XCTAssertTrue(state.isPreviewing)
        for asset in removed.prefix(2) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: asset.fileURL(in: root).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(asset.filename).path))
        }

        state.acceptAssetDrop(assetIDs: [remainingID], libraryPath: root.path, targetScope: "folder:项目/日期")
        try await awaitScan(state, expecting: 3)

        XCTAssertTrue(state.trash.isEmpty)
        XCTAssertTrue(state.visibleAssets.isEmpty)
        XCTAssertTrue(state.selectedIDs.isEmpty)
        XCTAssertNil(state.selectedID)
        XCTAssertNil(state.selectedAsset)
        XCTAssertFalse(state.isPreviewing)
        XCTAssertEqual(Set(state.assets.map(\.id)), originalIDs)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: destination.path)), ["01.png", "02.png", "03.png"])
    }
}
