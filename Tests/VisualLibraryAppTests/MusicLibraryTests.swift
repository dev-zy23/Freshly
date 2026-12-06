// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import XCTest
import VisualLibraryCore
@testable import VisualLibraryApp

@MainActor
final class MusicLibraryTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MusicLibraryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("收集箱"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard
        let preferences = ["lastScope", "lastSelectedID", "sortOrder"].map { ($0, defaults.object(forKey: $0)) }
        addTeardownBlock {
            for (key, value) in preferences {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        return root.resolvingSymlinksInPath()
    }

    private func music(_ name: String, in root: URL) throws -> URL {
        var bytes = Data()
        func text(_ value: String) { bytes.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { bytes.append(contentsOf: $0) }
        }
        let count = 2205 * 2
        text("RIFF"); number(UInt32(36 + count)); text("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(UInt32(22050))
        number(UInt32(44100)); number(UInt16(2)); number(UInt16(16))
        text("data"); number(UInt32(count)); bytes.append(Data(repeating: 0, count: count))
        let url = root.appendingPathComponent("收集箱/\(name).wav")
        try bytes.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: url.path)
        return url
    }

    private func settle(_ state: LibraryState, count: Int) async throws {
        for _ in 0..<500 {
            if state.error != nil { XCTFail(state.error!); return }
            if !state.isScanning && state.assets.count == count { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Music scan did not settle")
    }

    func testMusicFilterDurationAndNestedMoveKeepOneOriginalAndOrganization() async throws {
        let root = try fixture()
        let first = try music("01", in: root)
        _ = try music("02", in: root)
        _ = try LibraryFolders.createProject(named: "曲库", in: root)
        _ = try LibraryFolders.createProject(named: "旅行", in: root, parentRelativePath: "曲库")
        let state = LibraryState(restoreSavedLibrary: false)
        state.openLibrary(root, remember: false)
        try await settle(state, count: 2)
        state.setScope("all"); state.typeFilter = "audio"; state.sortOrder = "name"
        XCTAssertEqual(state.visibleAssets.count, 2)
        let asset = try XCTUnwrap(state.visibleAssets.first)
        XCTAssertEqual(asset.kind, .audio)
        state.updateAsset(asset.id) { $0.favorite = true; $0.tags = ["旅行"]; $0.note = "配乐" }
        state.updateMediaDuration(asset.id, duration: 0.1)
        state.updateMediaDuration(asset.id, duration: .infinity)
        state.updateMediaDuration(asset.id, duration: -1)
        XCTAssertEqual(state.assets.first { $0.id == asset.id }?.duration, 0.1)
        state.selectAsset(asset.id)
        state.acceptAssetDrop(assetIDs: [asset.id], libraryPath: root.path, targetScope: "folder:曲库/旅行")
        try await settle(state, count: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        let moved = try XCTUnwrap(state.assets.first { $0.id == asset.id })
        XCTAssertEqual(moved.relativePath, "曲库/旅行/01.wav")
        XCTAssertEqual(moved.kind, .audio)
        XCTAssertTrue(moved.favorite)
        XCTAssertEqual(moved.tags, ["旅行"])
        XCTAssertEqual(moved.note, "配乐")
        XCTAssertEqual(moved.duration, 0.1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.fileURL(in: root).path))
    }

    func testRefreshingCorrectsLegacyAudioClassificationWithoutLosingOrganization() async throws {
        let root = try fixture()
        _ = try music("legacy", in: root)
        let state = LibraryState(restoreSavedLibrary: false)
        state.openLibrary(root, remember: false)
        try await settle(state, count: 1)
        let id = try XCTUnwrap(state.assets.first?.id)
        state.updateAsset(id) { $0.kind = .image; $0.favorite = true; $0.note = "保留旧备注" }
        state.typeFilter = "audio"
        XCTAssertTrue(state.visibleAssets.isEmpty)
        state.refresh()
        try await settle(state, count: 1)
        XCTAssertEqual(state.visibleAssets.first?.id, id)
        XCTAssertEqual(state.assets.first?.kind, .audio)
        XCTAssertEqual(state.assets.first?.note, "保留旧备注")
        XCTAssertTrue(try XCTUnwrap(state.assets.first?.favorite))
    }

    func testMusicDeleteRestoreAndDurationFormatting() async throws {
        let root = try fixture()
        let original = try music("one", in: root)
        let state = LibraryState(restoreSavedLibrary: false)
        state.openLibrary(root, remember: false)
        try await settle(state, count: 1)
        state.setScope("inbox"); state.typeFilter = "audio"
        let asset = try XCTUnwrap(state.visibleAssets.first)
        state.selectAsset(asset.id); state.isPreviewing = true
        state.deleteSelectedFiles(respectingTextFocus: false)
        XCTAssertFalse(state.isPreviewing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(state.trash.first?.asset.kind, .audio)
        state.restoreTrash(asset.id)
        try await settle(state, count: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertEqual(state.assets.first?.id, asset.id)
        XCTAssertEqual(state.assets.first?.kind, .audio)
        XCTAssertEqual(mediaDurationText(3661), "1:01:01")
        XCTAssertNil(mediaDurationText(.nan))
        XCTAssertNil(mediaDurationText(.greatestFiniteMagnitude))
    }
}
