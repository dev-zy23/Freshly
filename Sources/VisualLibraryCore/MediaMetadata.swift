// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import ImageIO

/// Descriptive fields embedded in the original image. Reading them never changes
/// the file or sends coordinates to a geocoding service.
public struct ImageMetadata: Equatable, Sendable {
    public var capturedAt: String?
    public var camera: String?
    public var lens: String?
    public var exposure: String?
    public var aperture: String?
    public var iso: String?
    public var focalLength: String?
    public var location: String?
    public var latitude: Double?
    public var longitude: Double?
    public var altitude: String?
    public var colorProfile: String?
    public var bitDepth: String?
    public var software: String?
    public var creator: String?
    public var copyright: String?
    public var imageDescription: String?

    public var coordinates: String? {
        guard let latitude, let longitude else { return nil }
        return String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }

    public static func read(from url: URL) -> ImageMetadata? {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        return ImageMetadata(properties: properties)
    }

    init(properties: [String: Any]) {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        let iptc = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]

        let date = Self.string(exif, "DateTimeOriginal") ?? Self.string(exif, "DateTimeDigitized") ?? Self.string(tiff, "DateTime")
        if let date {
            let parts = date.split(separator: " ", maxSplits: 1).map(String.init)
            let day = parts[0].replacingOccurrences(of: ":", with: "-")
            let time = parts.count == 2 ? " " + parts[1] : ""
            let offset = Self.string(exif, "OffsetTimeOriginal").map { " " + $0 } ?? ""
            capturedAt = day + time + offset
        }
        let make = Self.string(tiff, "Make")
        let model = Self.string(tiff, "Model")
        if let make, let model {
            camera = model.localizedCaseInsensitiveContains(make) ? model : make + " " + model
        } else { camera = model ?? make }
        lens = Self.string(exif, "LensModel") ?? Self.string(aux, "LensModel")
        if let seconds = Self.number(exif, "ExposureTime"), seconds > 0 {
            let reciprocal = (1 / seconds).rounded()
            if seconds < 0.5, reciprocal.isFinite, reciprocal < Double(Int.max) {
                exposure = "1/\(Int(reciprocal)) 秒"
            } else { exposure = Self.decimal(seconds) + " 秒" }
        }
        if let value = Self.number(exif, "FNumber"), value > 0 { aperture = "ƒ/" + Self.decimal(value) }
        let isoValues = exif["ISOSpeedRatings"] as? [NSNumber]
        if let value = isoValues?.first?.doubleValue ?? Self.number(exif, "ISOSpeedRatings"), value > 0, value.isFinite { iso = Self.decimal(value) }
        let focal = Self.number(exif, "FocalLength")
        let equivalent = Self.number(exif, "FocalLenIn35mmFilm")
        if let focal, focal > 0 {
            focalLength = Self.decimal(focal) + " mm"
            if let equivalent, equivalent > 0 { focalLength! += "（等效 " + Self.decimal(equivalent) + " mm）" }
        } else if let equivalent, equivalent > 0 { focalLength = "等效 " + Self.decimal(equivalent) + " mm" }

        latitude = Self.coordinate(gps, value: "Latitude", reference: "LatitudeRef", negative: "S", limit: 90)
        longitude = Self.coordinate(gps, value: "Longitude", reference: "LongitudeRef", negative: "W", limit: 180)
        if latitude == nil || longitude == nil { latitude = nil; longitude = nil }
        if let value = Self.number(gps, "Altitude") {
            let signed = Self.number(gps, "AltitudeRef") == 1 ? -abs(value) : value
            altitude = Self.decimal(signed) + " m"
        }
        var places: [String] = []
        for key in [kCGImagePropertyIPTCCountryPrimaryLocationName as String, kCGImagePropertyIPTCProvinceState as String, kCGImagePropertyIPTCCity as String, kCGImagePropertyIPTCSubLocation as String] {
            if let value = Self.string(iptc, key), !places.contains(value) { places.append(value) }
        }
        location = places.isEmpty ? nil : places.joined(separator: " · ")
        colorProfile = Self.string(properties, "ProfileName") ?? Self.string(properties, "ColorModel")
        if let depth = Self.number(properties, "Depth"), depth > 0 { bitDepth = Self.decimal(depth) + " 位" }
        software = Self.string(tiff, "Software")
        creator = Self.string(tiff, "Artist") ?? (iptc["Byline"] as? [String])?.first
        copyright = Self.string(tiff, "Copyright") ?? Self.string(iptc, "CopyrightNotice")
        imageDescription = Self.string(tiff, "ImageDescription") ?? Self.string(iptc, "CaptionAbstract")
    }

    private static func string(_ values: [String: Any], _ key: String) -> String? {
        guard let value = values[key] as? String else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
    private static func number(_ values: [String: Any], _ key: String) -> Double? {
        let value = (values[key] as? NSNumber)?.doubleValue ?? (values[key] as? String).flatMap(Double.init)
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
    private static func coordinate(_ values: [String: Any], value: String, reference: String, negative: String, limit: Double) -> Double? {
        guard let coordinate = number(values, value), abs(coordinate) <= limit else { return nil }
        return string(values, reference)?.uppercased() == negative ? -abs(coordinate) : coordinate
    }
    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}

/// Only headers are read, on a utility task. Bound the cache and invalidate it
/// whenever the original file's modification time or byte size changes.
public actor ImageMetadataStore {
    public static let shared = ImageMetadataStore()
    private struct Key: Hashable {
        let path: String
        let modifiedAt: Date?
        let byteSize: Int?
    }
    private struct Cached { let value: ImageMetadata? }
    private var cache: [Key: Cached] = [:]
    private var order: [Key] = []

    public func metadata(for url: URL) async -> ImageMetadata? {
        guard url.isFileURL else { return nil }
        let values = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = Key(path: url.standardizedFileURL.path, modifiedAt: values?[.modificationDate] as? Date, byteSize: (values?[.size] as? NSNumber)?.intValue)
        if let cached = cache[key] { return cached.value }
        let result = await Task.detached(priority: .utility) { ImageMetadata.read(from: url) }.value
        if cache[key] == nil { order.append(key) }
        cache[key] = Cached(value: result)
        while order.count > 64 { cache.removeValue(forKey: order.removeFirst()) }
        return result
    }
}
