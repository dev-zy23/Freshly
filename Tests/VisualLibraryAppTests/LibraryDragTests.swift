// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import Foundation
import XCTest
import VisualLibraryCore
@testable import VisualLibraryApp

@MainActor
final class LibraryDragTests: XCTestCase {
    private func pasteboard() -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        addTeardownBlock { await MainActor.run { board.releaseGlobally() } }
        return board
    }

    private func libraryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("VisualLibraryDragTests-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
    }

    func testNativePasteboardMergesAllSelectedItemsWithoutExportingFileURLs() async throws {
        let root = libraryRoot()
        let board = pasteboard()
        let first = LibraryDragPayload(assetIDs: ["second", "first", "second"], root: root).pasteboardWriter()
        let second = LibraryDragPayload(assetIDs: ["third", "second"], root: root).pasteboardWriter()
        XCTAssertTrue(board.writeObjects([first, second]))

        let read = try XCTUnwrap(LibraryDragPayload.read(from: board))

        XCTAssertEqual(read.assetIDs, ["first", "second", "third"])
        XCTAssertEqual(read.libraryPath, root.path)
        XCTAssertEqual(board.pasteboardItems?.count, 2)
        for item in board.pasteboardItems ?? [] {
            XCTAssertNotNil(item.data(forType: LibraryDragPayload.pasteboardType))
            XCTAssertFalse(item.types.contains(.fileURL))
            XCTAssertNil(item.data(forType: .fileURL))
        }
        XCTAssertNil(board.availableType(from: [.fileURL]))
    }

    func testNativePasteboardRejectsMixedLibrariesAndEmptyPayloads() async throws {
        let board = pasteboard()
        let first = LibraryDragPayload(assetIDs: ["one"], root: libraryRoot()).pasteboardWriter()
        let otherLibrary = LibraryDragPayload(assetIDs: ["two"], root: libraryRoot()).pasteboardWriter()
        XCTAssertTrue(board.writeObjects([first, otherLibrary]))
        XCTAssertNil(LibraryDragPayload.read(from: board))

        let sameRoot = libraryRoot()
        board.clearContents()
        XCTAssertTrue(board.writeObjects([
            LibraryDragPayload(assetIDs: ["one"], root: sameRoot).pasteboardWriter(),
            LibraryDragPayload(assetIDs: [], root: sameRoot).pasteboardWriter()
        ]))
        XCTAssertNil(LibraryDragPayload.read(from: board))
    }

    func testFavoritesIsNotAMoveOrAddFavoriteDropTarget() async throws {
        let root = libraryRoot()
        let state = LibraryState(restoreSavedLibrary: false)
        XCTAssertNil(state.root)
        state.root = root
        let original = AssetRecord(id: "one", relativePath: "收集箱/one.png", filename: "one.png", favorite: false)
        state.assets = [original]

        XCTAssertFalse(state.canAcceptAssetDrop(assetIDs: [original.id], libraryPath: root.path, targetScope: "favorite"))
        state.acceptAssetDrop(assetIDs: [original.id], libraryPath: root.path, targetScope: "favorite")

        XCTAssertEqual(state.assets, [original])
        XCTAssertFalse(try XCTUnwrap(state.assets.first).favorite)
        XCTAssertEqual(state.assets.first?.relativePath, "收集箱/one.png")
        XCTAssertNil(state.error)
    }
}
