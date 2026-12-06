// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

@preconcurrency import AppKit
@preconcurrency import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Darwin

/// A bounded local-only image pipeline. No network APIs or web renderers are used.
public final class MediaPipeline: @unchecked Sendable {
    private struct Entry {
        let image: NSImage
        let cost: Int
        var access: UInt64
    }

    /// All mutable request state below is protected by the pipeline lock. A ticket exists before
    /// registration, so cancellation that wins the race with continuation setup is still observed.
    private final class Ticket: @unchecked Sendable {
        let id = UUID()
        var cancelled = false
        var completed = false
        var continuation: CheckedContinuation<NSImage?, Never>?
    }

    private final class Pending {
        let token = UUID()
        let sequence: UInt64
        let thumbnail: Bool
        var started = false
        var operation: BlockOperation?
        var tickets: [UUID: Ticket] = [:]

        init(sequence: UInt64, thumbnail: Bool) {
            self.sequence = sequence
            self.thumbnail = thumbnail
        }
    }

    public struct Diagnostics: Codable, Sendable {
        public let memoryCacheBytes: Int
        public let memoryCacheEntries: Int
        public let memoryLimitBytes: Int
        public let diskLimitBytes: Int64
        public let pendingLoads: Int
        public let waitingCallers: Int
        public let queuedLoads: Int
        public let activeDecodes: Int
        public let maximumConcurrentDecodes: Int
        public let maximumPendingLoads: Int
        public let completedDecodes: UInt64
        public let cancelledCallers: UInt64
        public let evictedLoads: UInt64
    }

    public let memoryLimitBytes: Int
    public let diskLimitBytes: Int64
    public let maximumPendingLoads: Int
    private let cacheDirectoryOverride: URL?
    private let lock = NSLock()
    private var memory: [String: Entry] = [:]
    private var memoryBytes = 0
    private var accessCounter: UInt64 = 0
    private var generation: UInt64 = 0
    private var pending: [String: Pending] = [:]
    private var requestSequence: UInt64 = 0
    private var activeDecodeCount = 0
    private var completedDecodeCount: UInt64 = 0
    private var cancelledCallerCount: UInt64 = 0
    private var evictedLoadCount: UInt64 = 0
    private var directories: Set<URL> = []
    private var lastPrune: [URL: Date] = [:]
    private var writesSincePrune: [URL: Int] = [:]
    private let workQueue: OperationQueue
    private let housekeepingQueue = DispatchQueue(label: "local.visual-library.media-cache", qos: .utility)
    private var pressureSource: DispatchSourceMemoryPressure?

    public init(cacheDirectory: URL? = nil, memoryLimitBytes: Int = 128 * 1024 * 1024, diskLimitBytes: Int64 = 1_073_741_824,
                maximumPendingLoads: Int = 128) {
        self.cacheDirectoryOverride = cacheDirectory
        self.memoryLimitBytes = max(0, memoryLimitBytes)
        self.diskLimitBytes = max(0, diskLimitBytes)
        self.maximumPendingLoads = max(4, maximumPendingLoads)
        workQueue = OperationQueue()
        workQueue.name = "local.visual-library.media-decode"
        workQueue.maxConcurrentOperationCount = 2
        workQueue.qualityOfService = .utility
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: housekeepingQueue)
        source.setEventHandler { [weak self] in self?.clearMemoryCache() }
        source.resume()
        pressureSource = source
    }

    deinit { pressureSource?.cancel(); workQueue.cancelAllOperations() }

    public func thumbnail(for asset: AssetRecord, root: URL, pixelSize: Int = 512) async -> NSImage? {
        await load(asset, root: root, pixelSize: max(64, min(2048, pixelSize)), diskCache: true)
    }

    public func preview(for asset: AssetRecord, root: URL, maxPixelSize: Int = 2400) async -> NSImage? {
        await load(asset, root: root, pixelSize: max(128, min(16_384, maxPixelSize)), diskCache: false)
    }

    public func diagnostics() -> Diagnostics {
        lock.lock()
        defer { lock.unlock() }
        return Diagnostics(memoryCacheBytes: memoryBytes, memoryCacheEntries: memory.count,
            memoryLimitBytes: memoryLimitBytes, diskLimitBytes: diskLimitBytes,
            pendingLoads: pending.count, waitingCallers: pending.values.reduce(0) { $0 + $1.tickets.count },
            queuedLoads: pending.values.filter { !$0.started }.count, activeDecodes: activeDecodeCount,
            maximumConcurrentDecodes: workQueue.maxConcurrentOperationCount, maximumPendingLoads: maximumPendingLoads,
            completedDecodes: completedDecodeCount, cancelledCallers: cancelledCallerCount,
            evictedLoads: evictedLoadCount)
    }

    /// An overflow-safe lower-bound estimate, excluding decoder scratch buffers and GPU resources.
    public static func decodedPixelBytes(width: Int, height: Int, bytesPerPixel: Int = 4) -> Int? {
        guard width > 0, height > 0, bytesPerPixel > 0 else { return nil }
        let pixels = width.multipliedReportingOverflow(by: height)
        guard !pixels.overflow else { return nil }
        let bytes = pixels.partialValue.multipliedReportingOverflow(by: bytesPerPixel)
        return bytes.overflow ? nil : bytes.partialValue
    }

    #if DEBUG
    // Deterministic tests can pause scheduling without making decoding artificially slow or
    // introducing timing assumptions into the cancellation and shared-waiter tests.
    func setWorkQueueSuspendedForTesting(_ suspended: Bool) { workQueue.isSuspended = suspended }
    #endif

    public func clearMemoryCache() {
        lock.lock()
        memory.removeAll()
        memoryBytes = 0
        generation &+= 1
        lock.unlock()
    }

    public func clearCache() {
        clearMemoryCache()
        lock.lock()
        let folders = Array(directories)
        lastPrune.removeAll()
        writesSincePrune.removeAll()
        lock.unlock()
        housekeepingQueue.async {
            for folder in folders {
                guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.pathExtension == "png" || file.lastPathComponent.hasSuffix(".tmp") {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    public func cacheDirectory(for root: URL) -> URL {
        if let override = cacheDirectoryOverride {
            return override.appendingPathComponent(Self.digest(root.standardizedFileURL.path), isDirectory: true)
        }
        return root.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true).appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private func load(_ asset: AssetRecord, root: URL, pixelSize: Int, diskCache: Bool) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        // Limits also form part of the key: previews at one zoom level must not masquerade as
        // higher resolution requests, and edits to the original invalidate old pixels.
        let key = Self.digest("\(root.standardizedFileURL.path)|\(asset.relativePath)|\(asset.fileIdentity ?? "")|\(asset.byteSize)|\(asset.modifiedAt.timeIntervalSince1970)|\(pixelSize)|\(diskCache)")
        let directory = cacheDirectory(for: root)
        let ticket = Ticket()
        return await withTaskCancellationHandler(operation: {
          await withCheckedContinuation { continuation in
            lock.lock()
            if ticket.cancelled || Task.isCancelled {
                ticket.completed = true
                lock.unlock()
                continuation.resume(returning: nil)
                return
            }
            if var entry = memory[key] {
                accessCounter &+= 1
                entry.access = accessCounter
                memory[key] = entry
                ticket.completed = true
                lock.unlock()
                continuation.resume(returning: entry.image)
                return
            }
            ticket.continuation = continuation
            if let shared = pending[key] {
                shared.tickets[ticket.id] = ticket
                lock.unlock()
                return
            }

            var evictedOperation: BlockOperation?
            var evictedContinuations: [CheckedContinuation<NSImage?, Never>] = []
            if pending.count >= maximumPendingLoads {
                // A burst of reused collection-view cells should not leave thousands of obsolete
                // requests behind. Prefer evicting the oldest unstarted thumbnail, not a preview.
                let queued = pending.filter { !$0.value.started }
                let thumbnails = queued.filter { $0.value.thumbnail }
                if let victim = (thumbnails.isEmpty ? queued : thumbnails).min(by: { $0.value.sequence < $1.value.sequence }) {
                    pending.removeValue(forKey: victim.key)
                    evictedOperation = victim.value.operation
                    evictedContinuations = retireTickets(victim.value)
                    evictedLoadCount &+= 1
                } else {
                    // There are at most two active operations; this is a defensive fallback.
                    ticket.completed = true
                    ticket.continuation = nil
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return
                }
            }

            requestSequence &+= 1
            let request = Pending(sequence: requestSequence, thumbnail: diskCache)
            request.tickets[ticket.id] = ticket
            let token = request.token
            pending[key] = request
            let requestGeneration = generation
            let isNewDirectory = directories.insert(directory).inserted
            let operation = BlockOperation { [self] in
                guard beginWork(key: key, token: token) else { return }
                defer { endWork() }
                let result: (NSImage, Int)? = autoreleasepool {
                    guard hasWaiters(key: key, token: token) else { return nil }
                    let file = directory.appendingPathComponent(key).appendingPathExtension("png")
                    if diskCache, let cgImage = Self.readImage(file, pixelSize: pixelSize) {
                        guard hasWaiters(key: key, token: token) else { return nil }
                        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                        return (NSImage(cgImage: cgImage, size: .zero), cgImage.bytesPerRow * cgImage.height)
                    }
                    let originalURL = root.appendingPathComponent(asset.relativePath)
                    guard Self.isSafeFile(originalURL, root: root),
                          let cgImage = Self.render(originalURL, kind: asset.kind, pixelSize: pixelSize) else { return nil }
                    // An ImageIO call already running cannot safely be interrupted. Discard its
                    // result promptly if the last viewer left while it was decoding.
                    guard hasWaiters(key: key, token: token) else { return nil }
                    if diskCache {
                        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        Self.write(cgImage, to: file)
                        schedulePrune(directory, force: false)
                    }
                    return (NSImage(cgImage: cgImage, size: .zero), cgImage.bytesPerRow * cgImage.height)
                }
                finish(key: key, token: token, requestGeneration: requestGeneration, result: result)
            }
            // Opening a picture should not wait behind an entire folder's thumbnail queue.
            operation.queuePriority = diskCache ? .low : .veryHigh
            operation.qualityOfService = diskCache ? .utility : .userInitiated
            request.operation = operation
            lock.unlock()

            evictedOperation?.cancel()
            evictedContinuations.forEach { $0.resume(returning: nil) }
            if isNewDirectory { schedulePrune(directory, force: true) }
            workQueue.addOperation(operation)
          }
        }, onCancel: { [self] in cancel(ticket, key: key) })
    }

    private func cancel(_ ticket: Ticket, key: String) {
        lock.lock()
        guard !ticket.completed else { lock.unlock(); return }
        ticket.cancelled = true
        cancelledCallerCount &+= 1
        let continuation = ticket.continuation
        ticket.continuation = nil
        // Cancellation before registration is completed by the registration branch instead.
        if continuation != nil { ticket.completed = true }
        var operation: BlockOperation?
        if let request = pending[key], request.tickets.removeValue(forKey: ticket.id) != nil,
           request.tickets.isEmpty {
            pending.removeValue(forKey: key)
            operation = request.operation
        }
        lock.unlock()
        operation?.cancel()
        continuation?.resume(returning: nil)
    }

    private func beginWork(key: String, token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let request = pending[key], request.token == token, !request.tickets.isEmpty else { return false }
        request.started = true
        activeDecodeCount += 1
        return true
    }

    private func endWork() {
        lock.lock()
        activeDecodeCount -= 1
        completedDecodeCount &+= 1
        lock.unlock()
    }

    private func hasWaiters(key: String, token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending[key].map { $0.token == token && !$0.tickets.isEmpty } ?? false
    }

    private func finish(key: String, token: UUID, requestGeneration: UInt64, result: (NSImage, Int)?) {
        lock.lock()
        guard let request = pending[key], request.token == token else { lock.unlock(); return }
        pending.removeValue(forKey: key)
        if let (image, cost) = result, requestGeneration == generation { insert(image, cost: cost, key: key) }
        let continuations = retireTickets(request)
        lock.unlock()
        continuations.forEach { $0.resume(returning: result?.0) }
    }

    /// Must be called while the lock is held. Every continuation is taken and resumed once.
    private func retireTickets(_ request: Pending) -> [CheckedContinuation<NSImage?, Never>] {
        let result = request.tickets.values.compactMap { ticket -> CheckedContinuation<NSImage?, Never>? in
            ticket.completed = true
            let continuation = ticket.continuation
            ticket.continuation = nil
            return continuation
        }
        request.tickets.removeAll()
        return result
    }

    // Called only while lock is held. Unlike NSCache's advisory cost limit, this keeps our
    // retained decoded-pixel cache within its budget. The caller may still retain its visible image.
    private func insert(_ image: NSImage, cost: Int, key: String) {
        guard cost <= memoryLimitBytes, memoryLimitBytes > 0 else { return }
        if let previous = memory.removeValue(forKey: key) { memoryBytes -= previous.cost }
        while memoryBytes + cost > memoryLimitBytes,
              let victim = memory.min(by: { $0.value.access < $1.value.access }) {
            memory.removeValue(forKey: victim.key)
            memoryBytes -= victim.value.cost
        }
        accessCounter &+= 1
        memory[key] = Entry(image: image, cost: cost, access: accessCounter)
        memoryBytes += cost
    }

    private static func isSafeFile(_ url: URL, root: URL) -> Bool {
        let rootPath = canonicalPath(root)
        let resolved = canonicalPath(url)
        return resolved.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    private static func canonicalPath(_ url: URL) -> String {
        guard let path = url.withUnsafeFileSystemRepresentation({ pointer in pointer.flatMap { realpath($0, nil) } }) else {
            return url.standardizedFileURL.resolvingSymlinksInPath().path
        }
        defer { free(path) }
        return String(cString: path)
    }

    private static func readImage(_ url: URL, pixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    private static func render(_ url: URL, kind: MediaKind, pixelSize: Int) -> CGImage? {
        if kind == .audio { return audioPlaceholder(pixelSize: pixelSize) }
        if kind == .video {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: pixelSize, height: pixelSize)
            return try? generator.copyCGImage(at: .zero, actualTime: nil)
        }
        if let image = readImage(url, pixelSize: pixelSize) { return image }
        guard url.pathExtension.lowercased() == "svg", let image = NSImage(contentsOf: url),
              image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, CGFloat(pixelSize) / max(image.size.width, image.size.height))
        let width = max(1, Int((image.size.width * scale).rounded()))
        let height = max(1, Int((image.size.height * scale).rounded()))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                             isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height), from: .zero,
                   operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage
    }

    /// A small vector-style placeholder avoids probing every track just to draw a gallery tile.
    private static func audioPlaceholder(pixelSize: Int) -> CGImage? {
        let size = max(64, min(1024, pixelSize))
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        context.setFillColor(CGColor(red: 0.94, green: 0.97, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        context.setFillColor(CGColor(red: 0.20, green: 0.49, blue: 0.86, alpha: 1))
        context.fillEllipse(in: CGRect(x: 245, y: 240, width: 210, height: 145))
        context.fillEllipse(in: CGRect(x: 535, y: 305, width: 210, height: 145))
        context.fill(CGRect(x: 415, y: 315, width: 40, height: 425))
        context.fill(CGRect(x: 705, y: 380, width: 40, height: 425))
        context.move(to: CGPoint(x: 415, y: 740))
        context.addLine(to: CGPoint(x: 745, y: 815))
        context.addLine(to: CGPoint(x: 745, y: 700))
        context.addLine(to: CGPoint(x: 415, y: 625))
        context.closePath(); context.fillPath()
        return context.makeImage()
    }

    private static func write(_ image: CGImage, to target: URL) {
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return }
        if !FileManager.default.fileExists(atPath: target.path) { try? FileManager.default.moveItem(at: temporary, to: target) }
    }

    private func schedulePrune(_ directory: URL, force: Bool) {
        lock.lock()
        let count = (writesSincePrune[directory] ?? 0) + 1
        writesSincePrune[directory] = count
        let due = force || count >= 64 || Date().timeIntervalSince(lastPrune[directory] ?? .distantPast) > 60
        if due { lastPrune[directory] = Date(); writesSincePrune[directory] = 0 }
        lock.unlock()
        guard due else { return }
        housekeepingQueue.async { [weak self] in self?.prune(directory) }
    }

    private func prune(_ directory: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
        let entries: [(URL, Int64, Date)] = files.compactMap { file in
            guard file.pathExtension == "png", let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (file, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var bytes = entries.reduce(Int64(0)) { $0 + $1.1 }
        for (file, cost, _) in entries.sorted(by: { $0.2 < $1.2 }) where bytes > diskLimitBytes {
            if (try? FileManager.default.removeItem(at: file)) != nil { bytes -= cost }
        }
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
