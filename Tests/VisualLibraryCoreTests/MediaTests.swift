// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import VisualLibraryCore

final class MediaTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryMediaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func writeImage(to url: URL, width: Int = 640, height: Int = 480) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testScannerHeadersMetadataAndSymlinkBoundaries() throws {
        let root = try directory()
        let other = try directory()
        let file = root.appendingPathComponent("welcome.png")
        try writeImage(to: file)
        let hidden = root.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try writeImage(to: hidden.appendingPathComponent("cache.png"))
        try writeImage(to: other.appendingPathComponent("external.png"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outside"), withDestinationURL: other)
        try Data("not an image yet".utf8).write(to: root.appendingPathComponent("incoming.png.partial"))

        let scanner = MediaScanner(stabilityInterval: 0)
        let items = try scanner.scan(root: root, existing: [])
        XCTAssertEqual(items.count, 1)
        var record = try XCTUnwrap(items.first)
        XCTAssertEqual(record.width, 640)
        XCTAssertEqual(record.height, 480)
        XCTAssertEqual(record.relativePath, "welcome.png")
        record.tags = ["首页", "绿色"]
        record.note = "保留提示词"
        record.favorite = true
        record.collectionIDs = ["project-one"]
        record.inInbox = false
        try writeImage(to: file, width: 800, height: 400)
        let refreshed = try XCTUnwrap(scanner.scan(root: root, existing: [record]).first)
        XCTAssertEqual(refreshed.id, record.id)
        XCTAssertEqual(refreshed.width, 800)
        XCTAssertEqual(refreshed.tags, record.tags)
        XCTAssertEqual(refreshed.note, record.note)
        XCTAssertEqual(refreshed.collectionIDs, record.collectionIDs)
        XCTAssertTrue(refreshed.favorite)
        XCTAssertFalse(refreshed.inInbox)
    }

    func testIncompleteRewritePreservesKnownMetadata() throws {
        let root = try directory()
        let file = root.appendingPathComponent("render.png")
        try writeImage(to: file)
        let scanner = MediaScanner(stabilityInterval: 0)
        var record = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        record.tags = ["important"]
        try Data().write(to: file)
        let duringWrite = try scanner.scan(root: root, existing: [record])
        XCTAssertEqual(duringWrite.first?.id, record.id)
        XCTAssertEqual(duringWrite.first?.tags, ["important"])
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(try scanner.scan(root: root, existing: [record]).isEmpty)
    }

    func testPersistedInboxFlagsDoNotOverridePhysicalDirectoryMembership() throws {
        let root = try directory()
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let cases: [(String, Bool)] = [
            ("收集箱/image.png", true),
            ("收集箱/参考/clip.mp4", true),
            ("收集箱备份/image.png", false),
            ("灵感/收集箱/image.png", false),
            ("image.png", false)
        ]
        let records = cases.map { path, expected in
            AssetRecord(relativePath: path, filename: URL(fileURLWithPath: path).lastPathComponent,
                        collectionIDs: ["legacy-reference"], inInbox: !expected)
        }
        try db.upsert(records)
        let reopened = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let loaded = try reopened.fetchAssets()
        for (path, expected) in cases {
            let record = try XCTUnwrap(loaded.first { $0.relativePath == path })
            XCTAssertEqual(record.isInInboxFolder, expected, path)
            XCTAssertEqual(record.inInbox, !expected, "Legacy data remains decodable")
            XCTAssertEqual(record.collectionIDs, ["legacy-reference"])
        }
        XCTAssertEqual(loaded.filter(\.isInInboxFolder).count, 2)
    }

    func testScannerReconcilesInboxMembershipAcrossMovesAndIncompleteWrites() throws {
        let root = try directory()
        let source = root.appendingPathComponent("generated.png")
        try writeImage(to: source)
        let scanner = MediaScanner(stabilityInterval: 0)
        var original = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        XCTAssertFalse(original.inInbox)
        original.favorite = true
        original.tags = ["冬日"]
        original.note = "保留原始提示词"
        original.collectionIDs = ["old-reference"]
        let inbox = root.appendingPathComponent("收集箱/待整理", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let incoming = inbox.appendingPathComponent("generated.png")
        try FileManager.default.moveItem(at: source, to: incoming)

        var collected = try XCTUnwrap(scanner.scan(root: root, existing: [original]).first)
        XCTAssertEqual(collected.id, original.id)
        XCTAssertTrue(collected.isInInboxFolder)
        XCTAssertTrue(collected.inInbox)
        collected.inInbox = false // An older version could mark an inbox original as organized.
        try Data().write(to: incoming)
        let unfinished = try XCTUnwrap(scanner.scan(root: root, existing: [collected]).first)
        XCTAssertTrue(unfinished.inInbox)
        XCTAssertEqual(unfinished.note, original.note)
        try writeImage(to: incoming)
        let settled = try XCTUnwrap(scanner.scan(root: root, existing: [unfinished]).first)

        let folder = try LibraryFolders.createProject(named: "界面参考", in: root)
        try FileManager.default.moveItem(at: incoming, to: folder.appendingPathComponent("generated.png"))
        let organized = try XCTUnwrap(scanner.scan(root: root, existing: [settled]).first)
        XCTAssertEqual(organized.id, original.id)
        XCTAssertFalse(organized.isInInboxFolder)
        XCTAssertFalse(organized.inInbox)
        XCTAssertTrue(organized.favorite)
        XCTAssertEqual(organized.tags, original.tags)
        XCTAssertEqual(organized.note, original.note)
        XCTAssertEqual(organized.collectionIDs, original.collectionIDs)
    }

    func testThumbnailUsesRequestedSizeAndInvalidatesModifiedOriginal() async throws {
        let root = try directory()
        let cache = try directory()
        let file = root.appendingPathComponent("image.png")
        try writeImage(to: file, width: 1024, height: 512)
        let scanner = MediaScanner(stabilityInterval: 0)
        let original = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        let pipeline = MediaPipeline(cacheDirectory: cache, memoryLimitBytes: 1024 * 1024)
        let thumbnailResult = await pipeline.thumbnail(for: original, root: root, pixelSize: 128)
        let thumbnail = try XCTUnwrap(thumbnailResult)
        var rect = CGRect.zero
        let pixels = try XCTUnwrap(thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        XCTAssertEqual(pixels.width, 128)
        XCTAssertEqual(pixels.height, 64)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        try writeImage(to: file, width: 256, height: 1024)
        let modified = try XCTUnwrap(scanner.scan(root: root, existing: [original]).first)
        let portraitResult = await pipeline.thumbnail(for: modified, root: root, pixelSize: 128)
        let portrait = try XCTUnwrap(portraitResult)
        let changedPixels = try XCTUnwrap(portrait.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        XCTAssertEqual(changedPixels.width, 32)
        XCTAssertEqual(changedPixels.height, 128)
        let diskFiles = try FileManager.default.contentsOfDirectory(at: pipeline.cacheDirectory(for: root), includingPropertiesForKeys: nil)
        XCTAssertEqual(diskFiles.filter { $0.pathExtension == "png" }.count, 2)
    }

    func testPipelineDoesNotReadEscapingRelativePath() async throws {
        let root = try directory()
        let external = try directory()
        try writeImage(to: external.appendingPathComponent("secret.png"))
        let asset = AssetRecord(relativePath: "../\(external.lastPathComponent)/secret.png", filename: "secret.png")
        let image = await MediaPipeline().thumbnail(for: asset, root: root)
        XCTAssertNil(image)
    }

    func testTransparentSVGAndGIFCanBeCollectedAndThumbnailed() async throws {
        let root = try directory()
        let svg = root.appendingPathComponent("icon.svg")
        let markup = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"96\" height=\"96\"><rect x=\"16\" y=\"16\" width=\"64\" height=\"64\" rx=\"12\" fill=\"#427453\"/></svg>"
        try Data(markup.utf8).write(to: svg)
        let source = root.appendingPathComponent("source.png")
        try writeImage(to: source, width: 100, height: 80)
        let pngSource = try XCTUnwrap(CGImageSourceCreateWithURL(source as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(pngSource, 0, nil))
        let gif = root.appendingPathComponent("animation.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil))
        let frameProperties: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]]
        CGImageDestinationAddImage(destination, pixels, frameProperties as CFDictionary)
        CGImageDestinationAddImage(destination, pixels, frameProperties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let records = try MediaScanner(stabilityInterval: 0).scan(root: root, existing: [])
        XCTAssertEqual(records.count, 3)
        let gifRecord = try XCTUnwrap(records.first { $0.filename == "animation.gif" })
        XCTAssertEqual(gifRecord.kind, .animated)
        let svgRecord = try XCTUnwrap(records.first { $0.filename == "icon.svg" })
        let pipeline = MediaPipeline()
        let svgThumbnail = await pipeline.thumbnail(for: svgRecord, root: root, pixelSize: 128)
        let gifThumbnail = await pipeline.thumbnail(for: gifRecord, root: root, pixelSize: 128)
        XCTAssertNotNil(svgThumbnail)
        XCTAssertNotNil(gifThumbnail)
    }

    private func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Condition did not become true within one second", file: file, line: line)
    }

    func testCancellingQueuedCallerResumesWithoutDecoding() async throws {
        let root = try directory()
        try writeImage(to: root.appendingPathComponent("cancel.png"))
        let asset = try XCTUnwrap(MediaScanner(stabilityInterval: 0).scan(root: root, existing: []).first)
        let pipeline = MediaPipeline()
        pipeline.setWorkQueueSuspendedForTesting(true)
        defer { pipeline.setWorkQueueSuspendedForTesting(false) }
        let task = Task { await pipeline.thumbnail(for: asset, root: root) }
        await eventually { pipeline.diagnostics().waitingCallers == 1 }
        task.cancel()
        await eventually { pipeline.diagnostics().waitingCallers == 0 }
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(pipeline.diagnostics().pendingLoads, 0)
        XCTAssertEqual(pipeline.diagnostics().completedDecodes, 0)
        XCTAssertEqual(pipeline.diagnostics().cancelledCallers, 1)
    }

    func testCancellingOneSharedWaiterKeepsOtherCallerAlive() async throws {
        let root = try directory()
        try writeImage(to: root.appendingPathComponent("shared.png"))
        let asset = try XCTUnwrap(MediaScanner(stabilityInterval: 0).scan(root: root, existing: []).first)
        let pipeline = MediaPipeline()
        pipeline.setWorkQueueSuspendedForTesting(true)
        defer { pipeline.setWorkQueueSuspendedForTesting(false) }
        let first = Task { await pipeline.thumbnail(for: asset, root: root) }
        let second = Task { await pipeline.thumbnail(for: asset, root: root) }
        await eventually { pipeline.diagnostics().waitingCallers == 2 }
        XCTAssertEqual(pipeline.diagnostics().pendingLoads, 1)
        first.cancel()
        await eventually { pipeline.diagnostics().waitingCallers == 1 }
        let firstResult = await first.value
        XCTAssertNil(firstResult)
        pipeline.setWorkQueueSuspendedForTesting(false)
        let secondResult = await second.value
        XCTAssertNotNil(secondResult)
        await eventually { pipeline.diagnostics().activeDecodes == 0 }
        XCTAssertEqual(pipeline.diagnostics().completedDecodes, 1)
    }

    func testPendingQueueIsBoundedAndEveryCallerCompletes() async throws {
        let root = try directory()
        try writeImage(to: root.appendingPathComponent("bounded.png"))
        let asset = try XCTUnwrap(MediaScanner(stabilityInterval: 0).scan(root: root, existing: []).first)
        let pipeline = MediaPipeline(maximumPendingLoads: 8)
        pipeline.setWorkQueueSuspendedForTesting(true)
        defer { pipeline.setWorkQueueSuspendedForTesting(false) }
        let tasks = (0..<24).map { index in
            Task { await pipeline.thumbnail(for: asset, root: root, pixelSize: 100 + index) }
        }
        await eventually { pipeline.diagnostics().evictedLoads == 16 }
        let queued = pipeline.diagnostics()
        XCTAssertEqual(queued.pendingLoads, 8)
        XCTAssertEqual(queued.waitingCallers, 8)
        XCTAssertEqual(queued.activeDecodes, 0)
        pipeline.setWorkQueueSuspendedForTesting(false)
        var imageCount = 0
        for task in tasks { if await task.value != nil { imageCount += 1 } }
        XCTAssertEqual(imageCount, 8)
        await eventually { pipeline.diagnostics().activeDecodes == 0 }
        XCTAssertEqual(pipeline.diagnostics().pendingLoads, 0)
        XCTAssertLessThanOrEqual(pipeline.diagnostics().memoryCacheBytes, pipeline.memoryLimitBytes)
    }

    func testCancellationBeforeRegistrationAndSafePixelEstimate() async throws {
        let root = try directory()
        try writeImage(to: root.appendingPathComponent("early.png"))
        let asset = try XCTUnwrap(MediaScanner(stabilityInterval: 0).scan(root: root, existing: []).first)
        let pipeline = MediaPipeline()
        pipeline.setWorkQueueSuspendedForTesting(true)
        defer { pipeline.setWorkQueueSuspendedForTesting(false) }
        for _ in 0..<40 {
            let task = Task { await pipeline.thumbnail(for: asset, root: root) }
            task.cancel()
            let image = await task.value
            XCTAssertNil(image)
        }
        XCTAssertEqual(pipeline.diagnostics().waitingCallers, 0)
        XCTAssertEqual(pipeline.diagnostics().pendingLoads, 0)
        XCTAssertEqual(MediaPipeline.decodedPixelBytes(width: 8192, height: 8192), 268_435_456)
        XCTAssertNil(MediaPipeline.decodedPixelBytes(width: Int.max, height: 2))
        XCTAssertNil(MediaPipeline.decodedPixelBytes(width: 0, height: 2))
    }

    func testSameVolumeRenamePreservesIDAndUserMetadata() throws {
        let root = try directory()
        let original = root.appendingPathComponent("original.png")
        try writeImage(to: original)
        let scanner = MediaScanner(stabilityInterval: 0)
        var old = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        XCTAssertNotNil(old.fileIdentity)
        old.favorite = true
        old.tags = ["欢迎页"]
        old.note = "智能体生成的原始提示词"
        old.collectionIDs = ["app-design"]
        old.inInbox = false
        let folder = root.appendingPathComponent("欢迎页", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: original, to: folder.appendingPathComponent("renamed.png"))
        let renamed = try XCTUnwrap(scanner.scan(root: root, existing: [old]).first)
        XCTAssertEqual(renamed.id, old.id)
        XCTAssertEqual(renamed.relativePath, "欢迎页/renamed.png")
        XCTAssertEqual(renamed.fileIdentity, old.fileIdentity)
        XCTAssertEqual(renamed.tags, old.tags)
        XCTAssertEqual(renamed.note, old.note)
        XCTAssertEqual(renamed.collectionIDs, old.collectionIDs)
        XCTAssertTrue(renamed.favorite)
        XCTAssertFalse(renamed.inInbox)
    }

    func testNewFileAndAmbiguousHardLinksDoNotReuseOldID() throws {
        let root = try directory()
        let original = root.appendingPathComponent("old.png")
        let different = root.appendingPathComponent("new.png")
        try writeImage(to: original)
        let scanner = MediaScanner(stabilityInterval: 0)
        let old = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        // Create while old exists, so this test cannot accidentally depend on inode reuse.
        try writeImage(to: different)
        try FileManager.default.removeItem(at: original)
        let new = try XCTUnwrap(scanner.scan(root: root, existing: [old]).first)
        XCTAssertNotEqual(new.id, old.id)
        XCTAssertNotEqual(new.fileIdentity, old.fileIdentity)

        try FileManager.default.linkItem(at: different, to: root.appendingPathComponent("link-a.png"))
        try FileManager.default.linkItem(at: different, to: root.appendingPathComponent("link-b.png"))
        try FileManager.default.removeItem(at: different)
        let links = try scanner.scan(root: root, existing: [new])
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(Set(links.map(\.id)).count, 2)
        XCTAssertFalse(links.contains { $0.id == new.id })
    }

    func testLegacyRecordBackfillsIdentityBeforeTrackingRenames() throws {
        let root = try directory()
        let original = root.appendingPathComponent("legacy.png")
        try writeImage(to: original)
        let scanner = MediaScanner(stabilityInterval: 0)
        var legacy = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        legacy.fileIdentity = nil
        legacy.tags = ["保留"]
        // Synthesized Codable must also load records written before fileIdentity existed.
        let data = try JSONEncoder().encode(legacy)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "fileIdentity")
        let decoded = try JSONDecoder().decode(AssetRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.fileIdentity)
        let upgraded = try XCTUnwrap(scanner.scan(root: root, existing: [decoded]).first)
        XCTAssertEqual(upgraded.id, legacy.id)
        XCTAssertNotNil(upgraded.fileIdentity)

        try FileManager.default.moveItem(at: original, to: root.appendingPathComponent("later.png"))
        let withoutIdentity = try XCTUnwrap(scanner.scan(root: root, existing: [legacy]).first)
        XCTAssertNotEqual(withoutIdentity.id, legacy.id)
        let withIdentity = try XCTUnwrap(scanner.scan(root: root, existing: [upgraded]).first)
        XCTAssertEqual(withIdentity.id, legacy.id)
        XCTAssertEqual(withIdentity.tags, ["保留"])
    }

    func testAtomicSamePathReplacementKeepsIDAndRefreshesIdentity() throws {
        let root = try directory()
        let file = root.appendingPathComponent("replace.png")
        try writeImage(to: file)
        let scanner = MediaScanner(stabilityInterval: 0)
        var old = try XCTUnwrap(scanner.scan(root: root, existing: []).first)
        old.note = "原路径的备注"
        let replacement = root.appendingPathComponent("replacement.partial")
        try writeImage(to: replacement, width: 800, height: 200)
        let newData = try Data(contentsOf: replacement)
        try newData.write(to: file, options: .atomic)
        let current = try XCTUnwrap(scanner.scan(root: root, existing: [old]).first)
        XCTAssertEqual(current.id, old.id)
        XCTAssertEqual(current.note, old.note)
        XCTAssertEqual(current.width, 800)
        XCTAssertNotEqual(current.fileIdentity, old.fileIdentity)
    }

    func testGeneratedLocalVideoPoster() async throws {
        let qaRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/QA素材库/收集箱")
        let videoURL = qaRoot.appendingPathComponent("08-两秒界面转场.mp4")
        guard FileManager.default.fileExists(atPath: videoURL.path) else { throw XCTSkip("Optional generated local QA video is absent") }
        let records = try MediaScanner(stabilityInterval: 0).scan(root: qaRoot, existing: [])
        let video = try XCTUnwrap(records.first { $0.filename == videoURL.lastPathComponent })
        XCTAssertEqual(video.kind, .video)
        let cache = try directory()
        let pipeline = MediaPipeline(cacheDirectory: cache)
        let poster = await pipeline.thumbnail(for: video, root: qaRoot, pixelSize: 320)
        let preview = await pipeline.preview(for: video, root: qaRoot, maxPixelSize: 640)
        XCTAssertNotNil(poster)
        XCTAssertNotNil(preview)
    }
}
