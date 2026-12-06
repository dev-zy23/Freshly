// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

@preconcurrency import AVFoundation
import Foundation

/// Tags embedded in a local audio file. No online artwork or music service is queried.
public struct AudioMetadata: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var duration: Double?
    public var artworkData: Data?

    public init(title: String? = nil, artist: String? = nil, album: String? = nil,
                duration: Double? = nil, artworkData: Data? = nil) {
        self.title = title; self.artist = artist; self.album = album
        self.duration = duration; self.artworkData = artworkData
    }

    public static let maximumArtworkBytes = 8 * 1024 * 1024

    public static func read(from url: URL) async -> AudioMetadata? {
        guard url.isFileURL, MediaScanner.audioExtensions.contains(url.pathExtension.lowercased()),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              ((attributes[.size] as? NSNumber)?.int64Value ?? 0) > 0 else { return nil }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        return await withTaskCancellationHandler(operation: {
            do {
                try Task.checkCancellation()
                let duration = try await asset.load(.duration).seconds
                let items = (try? await asset.load(.commonMetadata)) ?? []
                var result = AudioMetadata(duration: duration.isFinite && duration >= 0 ? duration : nil)
                for item in items {
                    try Task.checkCancellation()
                    guard let key = item.commonKey else { continue }
                    switch key {
                    case .commonKeyTitle:
                        if result.title == nil { result.title = clean(try? await item.load(.stringValue)) }
                    case .commonKeyArtist:
                        if result.artist == nil { result.artist = clean(try? await item.load(.stringValue)) }
                    case .commonKeyAlbumName:
                        if result.album == nil { result.album = clean(try? await item.load(.stringValue)) }
                    case .commonKeyArtwork:
                        if result.artworkData == nil, let data = try? await item.load(.dataValue),
                           !data.isEmpty, data.count <= maximumArtworkBytes { result.artworkData = data }
                    default: break
                    }
                }
                try Task.checkCancellation()
                return result
            } catch { return nil }
        }, onCancel: { asset.cancelLoading() })
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// Read tags only for requested tracks, keeping artwork and outstanding reads bounded.
public actor AudioMetadataStore {
    public static let shared = AudioMetadataStore()
    private struct Key: Hashable {
        let path: String
        let modifiedAt: Date?
        let byteSize: Int64?
        let inode: UInt64?
        let device: UInt64?
    }
    private struct Cached { let value: AudioMetadata? }
    private struct Pending { let id: UUID; let task: Task<AudioMetadata?, Never> }
    private var cache: [Key: Cached] = [:]
    private var order: [Key] = []
    private var artworkBytes = 0
    private var pending: [Key: Pending] = [:]
    private var pendingOrder: [Key] = []
    private let maximumEntries: Int
    private let maximumArtworkBytes: Int
    private let maximumPendingLoads: Int

    public init(maximumEntries: Int = 32, maximumArtworkBytes: Int = 16 * 1024 * 1024,
                maximumPendingLoads: Int = 4) {
        self.maximumEntries = max(1, maximumEntries)
        self.maximumArtworkBytes = max(0, maximumArtworkBytes)
        self.maximumPendingLoads = max(1, maximumPendingLoads)
    }

    public struct Diagnostics: Equatable, Sendable {
        public let entries: Int
        public let artworkBytes: Int
        public let pendingLoads: Int
    }

    public func diagnostics() -> Diagnostics {
        Diagnostics(entries: cache.count, artworkBytes: artworkBytes, pendingLoads: pending.count)
    }

    public func metadata(for url: URL) async -> AudioMetadata? {
        guard !Task.isCancelled, url.isFileURL, MediaScanner.audioExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = Key(path: url.standardizedFileURL.path,
                      modifiedAt: attributes?[.modificationDate] as? Date,
                      byteSize: (attributes?[.size] as? NSNumber)?.int64Value,
                      inode: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
                      device: (attributes?[.systemNumber] as? NSNumber)?.uint64Value)
        if let cached = cache[key] { return cached.value }
        if let shared = pending[key] { return limitedArtwork(in: await shared.task.value) }
        while pending.count >= maximumPendingLoads, let first = pendingOrder.first {
            pendingOrder.removeFirst()
            pending.removeValue(forKey: first)?.task.cancel()
        }
        let id = UUID()
        let task = Task.detached(priority: .utility) { await AudioMetadata.read(from: url) }
        pending[key] = Pending(id: id, task: task); pendingOrder.append(key)
        let result = limitedArtwork(in: await task.value)
        guard pending[key]?.id == id else { return result }
        pending.removeValue(forKey: key); pendingOrder.removeAll { $0 == key }
        cache[key] = Cached(value: result)
        order.append(key)
        artworkBytes += result?.artworkData?.count ?? 0
        while order.count > maximumEntries || artworkBytes > maximumArtworkBytes {
            let oldest = order.removeFirst()
            artworkBytes -= cache.removeValue(forKey: oldest)?.value?.artworkData?.count ?? 0
        }
        return result
    }

    private func limitedArtwork(in metadata: AudioMetadata?) -> AudioMetadata? {
        var value = metadata
        if (value?.artworkData?.count ?? 0) > maximumArtworkBytes { value?.artworkData = nil }
        return value
    }

    public func clearCache() {
        for value in pending.values { value.task.cancel() }
        pending = [:]; pendingOrder = []
        cache = [:]; order = []; artworkBytes = 0
    }
}
