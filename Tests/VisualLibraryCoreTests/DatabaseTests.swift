// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import XCTest
@testable import VisualLibraryCore

final class DatabaseTests: XCTestCase {
    private func temporaryLibrary() throws -> URL {
        // macOS excludes some system temporary directories from FSEvents.
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = package.appendingPathComponent(".build/DatabaseTests/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testPersistsOriginalPathAndUserMetadataAcrossReopen() throws {
        let root = try temporaryLibrary()
        let file = root.appendingPathComponent("收集箱/欢迎图.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let originalBytes = Data([0, 1, 2, 3, 4, 5])
        try originalBytes.write(to: file)
        let dbURL = root.appendingPathComponent(LibraryLayout.metadataDirectoryName).appendingPathComponent("library.sqlite")
        let record = AssetRecord(
            relativePath: "收集箱/欢迎图.png", filename: "欢迎图.png", byteSize: 6,
            modifiedAt: Date(timeIntervalSince1970: 1_800_000_000), width: 4096, height: 4096,
            favorite: true, tags: ["欢迎页", "透明背景"], note: "生成提示词保存在原件旁边。", collectionIDs: ["project-a"], inInbox: false
        )
        do {
            let db = try LibraryDatabase(url: dbURL)
            try db.upsert([record])
        }
        let reopened = try LibraryDatabase(url: dbURL)
        XCTAssertEqual(try reopened.fetchAssets(), [record])
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        XCTAssertEqual(record.fileURL(in: root), file)
    }

    func testDeletingCollectionOnlyRemovesMembership() throws {
        let root = try temporaryLibrary()
        let db = try LibraryDatabase(url: root.appendingPathComponent(LibraryLayout.metadataDirectoryName).appendingPathComponent("library.sqlite"))
        let collection = try db.createCollection(name: " 阅读 App ")
        let other = try db.createCollection(name: "习惯 App")
        XCTAssertEqual(collection.name, "阅读 App")
        var asset = AssetRecord(relativePath: "image.png", filename: "image.png", favorite: true, tags: ["卡片"], note: "保留备注", collectionIDs: [collection.id, other.id])
        try db.upsert([asset])
        try db.deleteCollection(id: collection.id)
        asset.collectionIDs = [other.id]
        XCTAssertEqual(try db.fetchAssets(), [asset])
        XCTAssertEqual(try db.fetchCollections(), [other])
    }

    func testBatchUpsertRollsBackWhenAnOriginalPathWouldCollide() throws {
        let root = try temporaryLibrary()
        let db = try LibraryDatabase(url: root.appendingPathComponent(LibraryLayout.metadataDirectoryName).appendingPathComponent("library.sqlite"))
        let existing = AssetRecord(relativePath: "same.png", filename: "same.png", note: "原有元数据")
        try db.upsert([existing])
        let fresh = AssetRecord(relativePath: "new.png", filename: "new.png")
        let collision = AssetRecord(relativePath: "same.png", filename: "same.png")
        XCTAssertThrowsError(try db.upsert([fresh, collision]))
        XCTAssertEqual(try db.fetchAssets(), [existing])
    }

    func testRejectsEscapingPathsAndDuplicateCollectionNames() throws {
        let root = try temporaryLibrary()
        let db = try LibraryDatabase(url: root.appendingPathComponent(LibraryLayout.metadataDirectoryName).appendingPathComponent("library.sqlite"))
        XCTAssertThrowsError(try db.upsert([AssetRecord(relativePath: "../outside.png", filename: "outside.png")]))
        XCTAssertThrowsError(try db.upsert([AssetRecord(relativePath: "/outside.png", filename: "outside.png")]))
        XCTAssertTrue(try db.fetchAssets().isEmpty)
        _ = try db.createCollection(name: "App")
        XCTAssertThrowsError(try db.createCollection(name: "app"))
        XCTAssertThrowsError(try db.createCollection(name: "  "))
        XCTAssertEqual(try db.fetchCollections().count, 1)
    }

    func testConcurrentAccessKeepsAllRecords() throws {
        let root = try temporaryLibrary()
        let db = try LibraryDatabase(url: root.appendingPathComponent(LibraryLayout.metadataDirectoryName).appendingPathComponent("library.sqlite"))
        let group = DispatchGroup()
        let failures = DatabaseTestFailureRecorder()
        for index in 0..<24 {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { group.leave() }
                do {
                    let record = AssetRecord(relativePath: "\(index).png", filename: "\(index).png")
                    try db.upsert([record])
                    _ = try db.fetchAssets()
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(failures.items.isEmpty, failures.items.joined(separator: "; "))
        XCTAssertEqual(try db.fetchAssets().count, 24)
    }

    func testFolderWatcherIgnoresMetadataAndFindsCompletedOriginals() throws {
        let root = try temporaryLibrary()
        let metadata = root.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let noMetadataEvent = expectation(description: "Metadata writes do not trigger original-file scans")
        noMetadataEvent.isInverted = true
        let eventState = DatabaseTestEventState()
        var watcher: FolderWatcher? = FolderWatcher(url: root) {
            if eventState.isArmed { noMetadataEvent.fulfill() }
        }
        watcher?.start()
        // A newly created root may emit one initial directory event; let it settle.
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        eventState.arm()
        try Data([1, 2, 3]).write(to: metadata.appendingPathComponent("index.sqlite"))
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("pending.png.partial"))
        wait(for: [noMetadataEvent], timeout: 1.8)
        watcher?.stop()
        watcher = nil

        let originalChanged = expectation(description: "A finished original triggers a scan")
        originalChanged.assertForOverFulfill = false
        let originalWatcher = FolderWatcher(url: root) { originalChanged.fulfill() }
        originalWatcher.start()
        defer { originalWatcher.stop() }
        try FileManager.default.moveItem(at: root.appendingPathComponent("pending.png.partial"), to: root.appendingPathComponent("finished.png"))
        wait(for: [originalChanged], timeout: 5)
    }
}

private final class DatabaseTestFailureRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.lock(); defer { lock.unlock() }; values.append(value) }
    var items: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

private final class DatabaseTestEventState: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false
    func arm() { lock.lock(); defer { lock.unlock() }; armed = true }
    var isArmed: Bool { lock.lock(); defer { lock.unlock() }; return armed }
}
