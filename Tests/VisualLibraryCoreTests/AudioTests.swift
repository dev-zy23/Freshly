// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

@preconcurrency import AVFoundation
import CoreGraphics
import CSQLite
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import VisualLibraryCore

final class AudioTests: XCTestCase {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryAudioTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.resolvingSymlinksInPath()
    }

    @discardableResult
    private func wave(_ name: String, seconds: Double = 0.25, in root: URL) throws -> URL {
        let rate = 22_050
        let samples = Int(Double(rate) * seconds)
        var data = Data("RIFF".utf8)
        func uint16(_ value: UInt16) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func uint32(_ value: UInt32) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        uint32(UInt32(36 + samples * 2)); data.append(Data("WAVEfmt ".utf8))
        uint32(16); uint16(1); uint16(1); uint32(UInt32(rate)); uint32(UInt32(rate * 2)); uint16(2); uint16(16)
        data.append(Data("data".utf8)); uint32(UInt32(samples * 2))
        data.append(Data(repeating: 0, count: samples * 2))
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func artwork() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
            bytesPerRow: 32 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func taggedM4A(in root: URL, artwork: Data? = nil) async throws -> URL {
        let input = try wave("source.wav", in: root)
        let asset = AVURLAsset(url: input)
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A))
        let output = root.appendingPathComponent("tagged.m4a")
        exporter.outputURL = output; exporter.outputFileType = .m4a
        func text(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier; item.value = value as NSString
            return item
        }
        exporter.metadata = [text(.commonIdentifierTitle, "本地测试曲"), text(.commonIdentifierArtist, "测试艺人"), text(.commonIdentifierAlbumName, "合成专辑")]
        if let artwork {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierArtwork; item.value = artwork as NSData
            item.dataType = kCMMetadataBaseDataType_JPEG as String
            exporter.metadata?.append(item)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exporter.exportAsynchronously { continuation.resume() }
        }
        if let error = exporter.error { throw error }
        XCTAssertEqual(exporter.status, .completed)
        return output
    }

    func testScannerClassifiesAudioWithoutProbingAndKeepsLegacyRecords() throws {
        let root = try directory()
        for ext in MediaScanner.audioExtensions { try Data("not decoded during scanning".utf8).write(to: root.appendingPathComponent("track.\(ext.uppercased())")) }
        try Data("unsupported".utf8).write(to: root.appendingPathComponent("not-supported.ogg"))
        let scanner = MediaScanner(stabilityInterval: 0)
        let assets = try scanner.scan(root: root, existing: [])
        XCTAssertEqual(assets.count, MediaScanner.audioExtensions.count)
        XCTAssertTrue(assets.allSatisfy { $0.kind == .audio && $0.width == nil && $0.height == nil && $0.duration == nil })
        var previous = try XCTUnwrap(assets.first)
        previous.kind = .image; previous.width = 1; previous.height = 1
        previous.favorite = true; previous.tags = ["音乐"]; previous.note = "保留整理信息"
        let renewed = try XCTUnwrap(scanner.scan(root: root, existing: [previous]).first { $0.id == previous.id })
        XCTAssertEqual(renewed.kind, .audio)
        XCTAssertNil(renewed.width); XCTAssertNil(renewed.height)
        XCTAssertTrue(renewed.favorite); XCTAssertEqual(renewed.tags, previous.tags); XCTAssertEqual(renewed.note, previous.note)
        XCTAssertEqual(try JSONDecoder().decode(AssetRecord.self, from: JSONEncoder().encode(renewed)), renewed)
        XCTAssertEqual(MediaKind.audio.displayName, "音乐")
    }

    func testLocalWaveDurationIsReadWithoutChangingOriginalAndRemoteOrBrokenInputsAreRejected() async throws {
        let root = try directory()
        let file = try wave("quiet.wav", seconds: 0.5, in: root)
        let original = try Data(contentsOf: file)
        let result = await AudioMetadata.read(from: file)
        XCTAssertEqual(try XCTUnwrap(result?.duration), 0.5, accuracy: 0.001)
        XCTAssertNil(result?.title); XCTAssertNil(result?.artworkData)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let remote = await AudioMetadata.read(from: try XCTUnwrap(URL(string: "https://example.invalid/song.mp3")))
        XCTAssertNil(remote)
        let broken = root.appendingPathComponent("broken.wav")
        try Data("broken audio".utf8).write(to: broken)
        let invalid = await AudioMetadata.read(from: broken)
        XCTAssertNil(invalid)
    }

    func testEmbeddedMusicTagsAreReadOnDemand() async throws {
        let root = try directory()
        let cover = try artwork()
        let file = try await taggedM4A(in: root, artwork: cover)
        let original = try Data(contentsOf: file)
        let result = await AudioMetadata.read(from: file)
        XCTAssertEqual(result?.title, "本地测试曲")
        XCTAssertEqual(result?.artist, "测试艺人")
        XCTAssertEqual(result?.album, "合成专辑")
        XCTAssertEqual(result?.artworkData, cover)
        XCTAssertGreaterThan(try XCTUnwrap(result?.duration), 0)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let withoutArtworkCache = AudioMetadataStore(maximumArtworkBytes: 0)
        let bounded = await withoutArtworkCache.metadata(for: file)
        XCTAssertEqual(bounded?.title, result?.title)
        XCTAssertNil(bounded?.artworkData)
        let diagnostics = await withoutArtworkCache.diagnostics()
        XCTAssertEqual(diagnostics.entries, 1); XCTAssertEqual(diagnostics.artworkBytes, 0)
    }

    func testLegacyImageJSONAndDatabaseRemainReadableAlongsideAudio() throws {
        // The payload deliberately uses the pre-audio fields and omits optional fileIdentity.
        let legacyJSON = Data("""
            {"id":"legacy-image","relativePath":"收集箱/old.png","filename":"old.png","kind":"image",
             "byteSize":123,"modifiedAt":1234,"width":640,"height":480,"favorite":true,
             "tags":["旧标签"],"note":"保留旧备注","collectionIDs":["legacy-project"],"inInbox":true}
            """.utf8)
        let old = try JSONDecoder().decode(AssetRecord.self, from: legacyJSON)
        XCTAssertEqual(old.id, "legacy-image"); XCTAssertTrue(old.favorite)
        XCTAssertEqual(old.tags, ["旧标签"]); XCTAssertEqual(old.note, "保留旧备注")
        XCTAssertNil(old.fileIdentity)
        let root = try directory(), databaseURL = root.appendingPathComponent("legacy.sqlite")
        // Build the version-1 SQLite layout and insert the original JSON unchanged.
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &connection), SQLITE_OK)
        let raw = try XCTUnwrap(connection)
        defer { sqlite3_close(raw) }
        let schema = """
            CREATE TABLE assets (id TEXT PRIMARY KEY NOT NULL, relative_path TEXT NOT NULL UNIQUE,
                filename TEXT NOT NULL, kind TEXT NOT NULL, modified_at REAL NOT NULL, payload BLOB NOT NULL);
            CREATE TABLE collections (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL COLLATE NOCASE UNIQUE,
                created_at REAL NOT NULL, payload BLOB NOT NULL);
            PRAGMA user_version=1;
            """
        XCTAssertEqual(sqlite3_exec(raw, schema, nil, nil, nil), SQLITE_OK)
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(raw, "INSERT INTO assets VALUES ('legacy-image','收集箱/old.png','old.png','image',1234,?);", -1, &statement, nil), SQLITE_OK)
        let insertion = try XCTUnwrap(statement)
        defer { sqlite3_finalize(insertion) }
        _ = legacyJSON.withUnsafeBytes { sqlite3_bind_blob(insertion, 1, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        XCTAssertEqual(sqlite3_step(insertion), SQLITE_DONE)
        do {
            let database = try LibraryDatabase(url: databaseURL)
            XCTAssertEqual(try database.fetchAssets(), [old])
            let audio = AssetRecord(id: "audio-item", relativePath: "收集箱/music.wav", filename: "music.wav", kind: .audio,
                modifiedAt: old.modifiedAt.addingTimeInterval(1), duration: 0.5, favorite: true, tags: ["配乐"], note: "音乐备注")
            XCTAssertEqual(try JSONDecoder().decode(AssetRecord.self, from: JSONEncoder().encode(audio)), audio)
            try database.upsert([audio])
            XCTAssertEqual(try database.fetchAssets(), [audio, old])
        }
        let reopened = try LibraryDatabase(url: databaseURL)
        let items = try reopened.fetchAssets()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.kind, .audio); XCTAssertEqual(items.last, old)
    }

    func testMetadataCacheInvalidatesReplacementsAndKeepsEntriesBounded() async throws {
        let root = try directory()
        let store = AudioMetadataStore(maximumEntries: 2)
        let first = try wave("first.wav", seconds: 0.25, in: root)
        let before = await store.metadata(for: first)
        XCTAssertEqual(try XCTUnwrap(before?.duration), 0.25, accuracy: 0.001)
        try wave("first.wav", seconds: 0.5, in: root)
        let updated = await store.metadata(for: first)
        XCTAssertEqual(try XCTUnwrap(updated?.duration), 0.5, accuracy: 0.001)
        for i in 0..<4 { _ = await store.metadata(for: try wave("other-\(i).wav", in: root)) }
        let bounded = await store.diagnostics()
        XCTAssertLessThanOrEqual(bounded.entries, 2)
        XCTAssertEqual(bounded.pendingLoads, 0)
        await store.clearCache()
        let cleared = await store.diagnostics()
        XCTAssertEqual(cleared.entries, 0); XCTAssertEqual(cleared.artworkBytes, 0)
    }

    func testAtomicAudioReplacementClearsDurationDespiteMatchingSizeAndModificationDate() async throws {
        let root = try directory()
        let file = try wave("replacement.wav", in: root)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let scanner = MediaScanner(stabilityInterval: 0)
        var previous = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        let store = AudioMetadataStore()
        let oldMetadata = await store.metadata(for: file)
        previous.duration = try XCTUnwrap(oldMetadata?.duration)
        previous.favorite = true; previous.tags = ["保留标签"]; previous.note = "替换文件保留整理信息"
        XCTAssertNotNil(previous.fileIdentity)

        // Double the WAV sample rate without changing the sample count or byte length.
        // An atomic write replaces the inode while the supplied modification date is retained.
        var replacement = try Data(contentsOf: file)
        func replaceUInt32(at offset: Int, with value: UInt32) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { replacement.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        replaceUInt32(at: 24, with: 44_100); replaceUInt32(at: 28, with: 88_200)
        try replacement.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)

        let updated = try XCTUnwrap(scanner.scan(root: root, existing: [previous]).first)
        XCTAssertEqual(updated.id, previous.id); XCTAssertEqual(updated.kind, .audio)
        XCTAssertEqual(updated.byteSize, previous.byteSize); XCTAssertEqual(updated.modifiedAt, previous.modifiedAt)
        XCTAssertNotEqual(updated.fileIdentity, previous.fileIdentity)
        XCTAssertNil(updated.duration)
        XCTAssertTrue(updated.favorite); XCTAssertEqual(updated.tags, previous.tags); XCTAssertEqual(updated.note, previous.note)
        let newMetadata = await store.metadata(for: file)
        XCTAssertEqual(try XCTUnwrap(newMetadata?.duration), try XCTUnwrap(previous.duration) / 2, accuracy: 0.001)
    }

    func testAudioThumbnailAndFolderMovesRetainOneOriginalAndItsOrganization() async throws {
        let root = try directory(), outside = try directory()
        let source = try wave("original.wav", in: outside)
        let inbox = root.appendingPathComponent(LibraryLayout.inboxDirectoryName)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copied = try XCTUnwrap(LibraryImport.copy(source, to: inbox, in: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        let scanner = MediaScanner(stabilityInterval: 0)
        var record = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        record.favorite = true; record.tags = ["配乐"]; record.note = "保持音乐原件"; record.duration = 0.25
        let pipeline = MediaPipeline(cacheDirectory: outside.appendingPathComponent("cache"))
        let thumbnail = await pipeline.thumbnail(for: record, root: root, pixelSize: 160)
        XCTAssertNotNil(thumbnail)
        let project = try LibraryFolders.createProject(named: "作品集", in: root)
        let destination = try LibraryMove.move(copied, to: project, in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
        let moved = try XCTUnwrap(scanner.scan(root: root, existing: [record]).first)
        XCTAssertEqual(moved.kind, .audio); XCTAssertEqual(moved.id, record.id)
        XCTAssertTrue(moved.favorite); XCTAssertEqual(moved.tags, record.tags)
        XCTAssertEqual(moved.note, record.note); XCTAssertEqual(moved.duration, record.duration)
    }
}
