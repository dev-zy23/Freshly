// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import QuartzCore
import VisualLibraryCore
import XCTest
@testable import VisualLibraryApp

@MainActor
final class GalleryRenderingTests: XCTestCase {
    private func pipeline() throws -> MediaPipeline {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("GalleryRenderingTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return MediaPipeline(cacheDirectory: directory)
    }

    private func asset(_ name: String, width: Int = 4032, height: Int = 3024) -> AssetRecord {
        AssetRecord(relativePath: "收集箱/\(name)", filename: name, width: width, height: height)
    }

    func testAnOversizedDirtyRectangleDoesNotPaintOverNeighboringCards() throws {
        let width = 300, height = 100
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let originalPixel = Array(UnsafeBufferPointer(start: bytes, count: 4))
        let card = AssetCellView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = previous }
        context.saveGState()
        context.translateBy(x: 100, y: 0)
        // A collection redraw can supply a dirty rectangle larger than this card.
        // Its background must cover only its own bounds, not adjacent cards.
        card.draw(NSRect(x: -100, y: 0, width: 300, height: 100))
        context.restoreGState()
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let pixel = Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
                if (100..<200).contains(x) {
                    guard pixel == [255, 255, 255, 255] else {
                        XCTFail("The card did not erase its own background at (\(x), \(y))")
                        return
                    }
                } else {
                    guard pixel == originalPixel else {
                        XCTFail("The card painted outside its bounds at (\(x), \(y))")
                        return
                    }
                }
            }
        }
    }

    func testChangingAReusedCardsFilenameAndFormatRendersLikeAFreshCard() throws {
        let pipeline = try pipeline()
        let reused = Card(width: 200)
        let fresh = Card(width: 200)
        defer { reused.close(); fresh.close() }
        reused.configure(asset("IMG_5476-previous-camera-filename.HEIC"), pipeline: pipeline)
        _ = try reused.snapshot()
        reused.item.prepareForReuse()
        let current = asset("53.JPG", width: 2400, height: 3200)
        reused.configure(current, pipeline: pipeline)
        fresh.configure(current, pipeline: pipeline)
        let region = reused.captionRegion.union(fresh.captionRegion)
        let actual = try reused.snapshot(region: region)
        let expected = try fresh.snapshot(region: region)
        XCTAssertGreaterThan(expected.inkPixels, 20, "A blank layer snapshot must not pass as a rendering comparison")
        XCTAssertEqual(actual.pixels, expected.pixels, "Reusing a card must not leave the previous filename or dimensions visible")
    }

    func testReplacingARetainedOldCaptionBitmapErasesItsPreviousText() throws {
        let pipeline = try pipeline()
        let reused = Card(width: 180)
        let fresh = Card(width: 180)
        defer { reused.close(); fresh.close() }
        reused.configure(asset("IMG_5476-previous-camera-filename-with-two-lines.HEIC"), pipeline: pipeline)
        let oldRegion = reused.captionRegion
        let old = try reused.snapshot()
        XCTAssertGreaterThan(old.inkPixels, 20)
        // Fault injection models the stale parent backing bitmap observed in the
        // live collection. It is not a claim that an offscreen window reproduces
        // the OS collection-view invalidation bug without this retained bitmap.
        reused.item.view.layer?.contents = old.image
        reused.item.prepareForReuse()
        let current = asset("53.JPG", width: 2400, height: 3200)
        reused.configure(current, pipeline: pipeline)
        fresh.configure(current, pipeline: pipeline)
        let region = oldRegion.union(reused.captionRegion).union(fresh.captionRegion)
        let actual = try reused.snapshot(region: region)
        let expected = try fresh.snapshot(region: region)
        XCTAssertGreaterThan(expected.inkPixels, 20)
        XCTAssertEqual(actual.pixels, expected.pixels, "The retained old title/format bitmap must be erased rather than composed under the new caption")
    }

    func testLongAndShortCaptionsStaySeparateFromMetadataAcrossSizeChanges() throws {
        let pipeline = try pipeline()
        let reused = Card(width: 300)
        defer { reused.close() }
        for width: CGFloat in [300, 140, 240, 180] {
            for filename in ["新照片_带有一段较长中文说明及日期的素材参考图片_2026-12-11.JPG", "53.JPG"] {
                reused.resize(width: width)
                reused.item.prepareForReuse()
                let current = asset(filename)
                reused.configure(current, pipeline: pipeline)
                let fresh = Card(width: width)
                defer { fresh.close() }
                fresh.configure(current, pipeline: pipeline)
                let title = try XCTUnwrap(reused.item.textField)
                let detail = try XCTUnwrap(reused.detail)
                XCTAssertTrue(title.frame.intersection(detail.frame).isEmpty, "Filename lines and metadata must not overlap")
                XCTAssertTrue(reused.item.view.bounds.contains(title.frame))
                XCTAssertTrue(reused.item.view.bounds.contains(detail.frame))
                let region = reused.captionRegion.union(fresh.captionRegion)
                let actual = try reused.snapshot(region: region)
                let expected = try fresh.snapshot(region: region)
                XCTAssertGreaterThan(expected.inkPixels, 20)
                XCTAssertEqual(actual.pixels, expected.pixels, "A resized reused caption must match a new card at the same size")
            }
        }
    }
}

@MainActor
private final class Card {
    let item = GalleryItem()
    private let window: NSWindow
    private let host = NSView()

    init(width: CGFloat) {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: width, height: width * 0.9 + 76)
        window = NSWindow(contentRect: bounds, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        host.autoresizesSubviews = false
        window.contentView = host
        item.view.translatesAutoresizingMaskIntoConstraints = true
        host.addSubview(item.view)
        resize(width: width)
        // Never order this window on screen, activate an app, or post input.
    }

    var detail: NSTextField? {
        item.view.subviews.compactMap { $0 as? NSTextField }.first { $0 !== item.textField }
    }

    var captionRegion: NSRect {
        let frames = [item.textField?.frame, detail?.frame].compactMap { $0 }
        return frames.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -2, dy: -2).intersection(item.view.bounds)
    }

    func configure(_ asset: AssetRecord, pipeline: MediaPipeline) {
        item.configure(asset, root: nil, pipeline: pipeline, onFavorite: {}, onOpen: {})
        settleLayout()
    }

    func resize(width: CGFloat) {
        let size = NSSize(width: width, height: width * 0.9 + 76)
        window.setContentSize(size)
        host.setFrameSize(size)
        item.view.setFrameSize(size)
        settleLayout()
    }

    private func settleLayout() {
        for _ in 0..<6 { item.view.layoutSubtreeIfNeeded() }
    }

    func snapshot(region: NSRect? = nil) throws -> Snapshot {
        settleLayout()
        // displayIfNeeded honours normal dirty flags. cacheDisplay/display() are
        // deliberately avoided: forcing a fresh raster could hide stale pixels.
        item.view.displayIfNeeded()
        item.view.layer?.displayIfNeeded()
        CATransaction.flush()
        let bounds = item.view.bounds
        let scale: CGFloat = 2
        let width = Int((bounds.width * scale).rounded(.up))
        let height = Int((bounds.height * scale).rounded(.up))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        if let region { context.clip(to: item.view.convertToLayer(region)) }
        try XCTUnwrap(item.view.layer).render(in: context)
        let image = try XCTUnwrap(context.makeImage())
        let pixels = Data(bytes: try XCTUnwrap(context.data), count: width * height * 4)
        let ink = pixels.withUnsafeBytes { data in
            let bytes = data.bindMemory(to: UInt8.self)
            return (0..<(width * height)).reduce(0) { count, index in
                let offset = index * 4
                return count + (Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2]) < 650 ? 1 : 0)
            }
        }
        XCTAssertFalse(window.isVisible)
        return Snapshot(image: image, pixels: pixels, inkPixels: ink)
    }

    func close() { window.close() }
}

private struct Snapshot {
    let image: CGImage
    let pixels: Data
    let inkPixels: Int
}
