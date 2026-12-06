// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import VisualLibraryCore

final class MetadataTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("VisualLibraryMetadataTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func writeJPEG(_ url: URL, model: String, includeGPS: Bool) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8,
            bytesPerRow: 32 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        var properties: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: ["Make": "Example Camera", "Model": model, "Artist": "Local photographer"],
            kCGImagePropertyExifDictionary as String: ["DateTimeOriginal": "2026:09:01 08:30:00", "ExposureTime": 0.008, "FNumber": 2.8, "ISOSpeedRatings": [200], "FocalLength": 35.0, "LensModel": "35 mm prime"],
            kCGImagePropertyIPTCDictionary as String: [kCGImagePropertyIPTCCountryPrimaryLocationName as String: "中国", kCGImagePropertyIPTCProvinceState as String: "新疆", kCGImagePropertyIPTCCity as String: "阿勒泰", kCGImagePropertyIPTCSubLocation as String: "白桦林"]
        ]
        if includeGPS {
            properties[kCGImagePropertyGPSDictionary as String] = ["Latitude": 47.86, "LatitudeRef": "N", "Longitude": 88.14, "LongitudeRef": "E", "Altitude": 900.0, "AltitudeRef": 0]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testReadsEmbeddedShootingAndLocationMetadataWithoutChangingOriginal() throws {
        let file = try directory().appendingPathComponent("camera.jpg")
        try writeJPEG(file, model: "Model One", includeGPS: true)
        let before = try Data(contentsOf: file)
        let value = try XCTUnwrap(ImageMetadata.read(from: file))
        XCTAssertEqual(value.camera, "Example Camera Model One")
        XCTAssertEqual(value.lens, "35 mm prime")
        XCTAssertEqual(value.capturedAt, "2026-09-01 08:30:00")
        XCTAssertEqual(value.exposure, "1/125 秒")
        XCTAssertEqual(value.aperture, "ƒ/2.8")
        XCTAssertEqual(value.iso, "200")
        XCTAssertEqual(value.focalLength, "35 mm")
        XCTAssertEqual(value.location, "中国 · 新疆 · 阿勒泰 · 白桦林")
        XCTAssertEqual(value.latitude ?? 0, 47.86, accuracy: 0.000001)
        XCTAssertEqual(value.longitude ?? 0, 88.14, accuracy: 0.000001)
        XCTAssertEqual(value.coordinates, "47.860000, 88.140000")
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testCoordinatesHonorHemisphereAndRejectIncompleteOrInvalidLocations() {
        let southern = ImageMetadata(properties: [kCGImagePropertyGPSDictionary as String: ["Latitude": 33.5, "LatitudeRef": "S", "Longitude": 70.2, "LongitudeRef": "W"]])
        XCTAssertEqual(southern.latitude, -33.5)
        XCTAssertEqual(southern.longitude, -70.2)
        for gps: [String: Any] in [["Latitude": 12], ["Latitude": 91, "Longitude": 80], ["Latitude": 12, "Longitude": Double.nan], [:]] {
            let value = ImageMetadata(properties: [kCGImagePropertyGPSDictionary as String: gps])
            XCTAssertNil(value.coordinates)
            XCTAssertNil(value.location)
        }
        let extreme = ImageMetadata(properties: [kCGImagePropertyExifDictionary as String: ["ExposureTime": 1e-300]])
        XCTAssertNotNil(extreme.exposure)
    }

    func testMetadataCacheInvalidatesChangedOriginalAndHandlesNonImages() async throws {
        let folder = try directory()
        let file = folder.appendingPathComponent("updated.jpg")
        try writeJPEG(file, model: "First", includeGPS: true)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: file.path)
        let store = ImageMetadataStore()
        let first = await store.metadata(for: file)
        XCTAssertTrue(first?.camera?.contains("First") == true)
        try writeJPEG(file, model: "Replacement camera", includeGPS: false)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: file.path)
        XCTAssertTrue(ImageMetadata.read(from: file)?.camera?.contains("Replacement camera") == true)
        let updated = await store.metadata(for: file)
        XCTAssertTrue(updated?.camera?.contains("Replacement camera") == true)
        XCTAssertNil(updated?.coordinates)
        let nonImage = folder.appendingPathComponent("not-an-image.jpg")
        try Data("incomplete image".utf8).write(to: nonImage)
        let invalid = await store.metadata(for: nonImage)
        XCTAssertNil(invalid)
    }
}
