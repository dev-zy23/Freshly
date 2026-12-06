// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import AVFoundation
import Combine
import ImageIO
import SwiftUI
import VisualLibraryCore

/// A single local-file playback session. Discarding the preview always releases
/// its item, observers and decoder; there is no background playback service.
@MainActor
final class MusicPlaybackController: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var duration: Double = 0
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var isLoading = false
    @Published private(set) var isReady = false
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackRequested = false
    @Published private(set) var error: String?
    @Published var volume: Double = 0.8 {
        didSet {
            let value = volume.isFinite ? min(1, max(0, volume)) : 0.8
            if volume != value { volume = value }
            resources?.player.volume = Float(value)
        }
    }

    var player: AVPlayer? { resources?.player }
    private var resources: MusicPlaybackResources?
    private var generation = UUID()
    private var loadingTask: Task<LoadedMusic, Error>?
    private var replayTask: Task<Void, Never>?
    private var scrubbing = false

    func load(_ url: URL, autoplay: Bool) async {
        stop()
        let token = generation
        self.url = url
        playbackRequested = autoplay
        isLoading = true
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
              values.isRegularFile == true else {
            fail("音乐文件不存在或无法读取。")
            return
        }

        let asset = AVURLAsset(url: url)
        let job = Task {
            let (time, playable) = try await asset.load(.duration, .isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard playable, !tracks.isEmpty else { throw MusicPlaybackError.unsupported }
            let seconds = time.seconds
            guard seconds.isFinite, seconds > 0 else { throw MusicPlaybackError.unsupported }
            return LoadedMusic(asset: asset, duration: seconds)
        }
        loadingTask = job
        do {
            let loaded = try await job.value
            guard token == generation, !Task.isCancelled else { return }
            loadingTask = nil
            duration = loaded.duration
            let item = AVPlayerItem(asset: loaded.asset)
            let player = AVPlayer(playerItem: item)
            player.isMuted = false
            player.volume = Float(volume)
            let session = MusicPlaybackResources(player: player)
            resources = session
            session.observations.append(item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
                Task { @MainActor [weak self, weak item] in
                    guard let self, let item, self.generation == token,
                          self.player?.currentItem === item else { return }
                    self.updateStatus(item)
                }
            })
            session.observations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self, weak player] _, _ in
                Task { @MainActor [weak self, weak player] in
                    guard let self, let player, self.generation == token, self.player === player else { return }
                    self.isPlaying = player.timeControlStatus == .playing
                }
            })
            session.timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak player] _ in
                Task { @MainActor [weak self, weak player] in
                    guard let self, let player, self.generation == token, self.player === player else { return }
                    self.updateProgress(player)
                }
            }
            session.notifications.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.elapsed = self.duration
                    self.playbackRequested = false
                    self.isPlaying = false
                }
            })
            session.notifications.append(NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.fail("这份音乐未能继续播放，请重试或用默认应用打开。")
                }
            })
            updateStatus(item)
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            loadingTask = nil
            fail("这个音频格式暂时无法播放，或文件内容不完整。")
        }
    }

    func setPlaying(_ value: Bool) {
        guard error == nil, url != nil else { playbackRequested = false; return }
        playbackRequested = value
        applyPlaybackRequest()
    }

    func beginScrubbing() {
        scrubbing = true
        player?.pause()
    }

    func endScrubbing(at seconds: Double) async {
        let token = generation
        await seek(to: seconds)
        guard token == generation else { return }
        scrubbing = false
        applyPlaybackRequest()
    }

    func seek(to seconds: Double) async {
        guard seconds.isFinite, isReady, duration > 0, let player else { return }
        let token = generation
        let target = min(duration, max(0, seconds))
        let finished: Bool = await withCheckedContinuation { continuation in
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) {
                continuation.resume(returning: $0)
            }
        }
        guard token == generation, self.player === player, finished else { return }
        elapsed = target
        if target >= duration - 0.01 { playbackRequested = false; player.pause() }
    }

    func stop() {
        generation = UUID()
        loadingTask?.cancel(); loadingTask = nil
        replayTask?.cancel(); replayTask = nil
        resources?.invalidate(); resources = nil
        url = nil
        duration = 0; elapsed = 0
        isLoading = false; isReady = false; isPlaying = false
        playbackRequested = false; scrubbing = false; error = nil
    }

    private func updateStatus(_ item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay:
            isLoading = false; isReady = true
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0, abs(seconds - duration) > 0.02 { duration = seconds }
            applyPlaybackRequest()
        case .failed:
            fail("这个音频格式暂时无法播放，或文件内容不完整。")
        default:
            isLoading = true; isReady = false
        }
    }

    private func updateProgress(_ player: AVPlayer) {
        guard !scrubbing else { return }
        let value = player.currentTime().seconds
        if value.isFinite {
            let current = min(duration, max(0, value))
            if abs(current - elapsed) >= 0.02 { elapsed = current }
        }
    }

    private func applyPlaybackRequest() {
        guard let player else { return }
        guard playbackRequested, isReady, !scrubbing else { player.pause(); return }
        if duration > 0, elapsed >= duration - 0.05 {
            guard replayTask == nil else { return }
            let token = generation
            replayTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.seek(to: 0)
                guard !Task.isCancelled, self.generation == token else { return }
                self.replayTask = nil
                if self.playbackRequested { self.player?.play() }
            }
        } else { player.play() }
    }

    private func fail(_ message: String) {
        generation = UUID()
        loadingTask?.cancel(); loadingTask = nil
        replayTask?.cancel(); replayTask = nil
        resources?.invalidate(); resources = nil
        isLoading = false; isReady = false; isPlaying = false; playbackRequested = false
        error = message
    }

    deinit { loadingTask?.cancel(); replayTask?.cancel(); resources?.invalidate() }
}

private struct LoadedMusic { let asset: AVURLAsset; let duration: Double }
private enum MusicPlaybackError: Error { case unsupported }

/// Only the main-actor controller owns and mutates this holder. Its synchronous,
/// idempotent cleanup also runs if the enclosing preview is deallocated.
private final class MusicPlaybackResources: @unchecked Sendable {
    let player: AVPlayer
    var observations: [NSKeyValueObservation] = []
    var notifications: [NSObjectProtocol] = []
    var timeObserver: Any?
    init(player: AVPlayer) { self.player = player }
    func invalidate() {
        observations.forEach { $0.invalidate() }; observations.removeAll()
        notifications.forEach { NotificationCenter.default.removeObserver($0) }; notifications.removeAll()
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
    }
    deinit { invalidate() }
}

struct MusicPreview: View {
    let url: URL
    let filename: String
    @Binding var playing: Bool
    var onDuration: (Double) -> Void
    var pageNavigation: LocalPageSwipeNavigation?
    var onPage: ((Int) -> Void)?
    @StateObject private var playback = MusicPlaybackController()
    @State private var metadata: AudioMetadata?
    @State private var cover: NSImage?
    @State private var scrubTime = 0.0
    @State private var isScrubbing = false
    @State private var retry = 0

    init(url: URL, filename: String, playing: Binding<Bool>, onDuration: @escaping (Double) -> Void = { _ in },
         pageNavigation: LocalPageSwipeNavigation? = nil, onPage: ((Int) -> Void)? = nil) {
        self.url = url; self.filename = filename; _playing = playing
        self.onDuration = onDuration; self.pageNavigation = pageNavigation; self.onPage = onPage
    }

    var body: some View {
        GeometryReader { geometry in
            let side = max(84, min(180, min(geometry.size.height - 48, geometry.size.width * 0.27)))
            HStack(spacing: 26) {
                ZoomableImageView(image: cover ?? Self.placeholder, originalSize: cover?.size ?? CGSize(width: 600, height: 600),
                    mode: "fit", multiplier: 1, background: "light", pageNavigation: pageNavigation, onPage: onPage)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(AppTheme.border))
                    .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
                    .accessibilityLabel("音乐封面")
                VStack(alignment: .leading, spacing: 12) {
                    trackInformation
                    if let error = playback.error {
                        Text(error).font(Typography.font(13)).foregroundStyle(AppTheme.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 14) {
                            Button("重试") { retry += 1 }
                            Button("用默认应用打开") { NSWorkspace.shared.open(url) }
                        }.font(Typography.font(13)).buttonStyle(.borderless)
                    } else {
                        progress
                        HStack(spacing: 14) {
                            Button { playing.toggle() } label: {
                                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 46, height: 46)
                                    .background(AppTheme.accent, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!playback.isReady)
                            .help("播放 / 暂停（空格 / P）")
                            .accessibilityLabel(playback.playbackRequested ? "暂停音乐" : "播放音乐")
                            if playback.isLoading { ProgressView().controlSize(.small); Text("正在读取音乐…").foregroundStyle(AppTheme.secondary) }
                            else if playback.playbackRequested && !playback.isPlaying { Text("正在缓冲…").foregroundStyle(AppTheme.secondary) }
                            else { Text(playback.isPlaying ? "正在播放" : "已暂停").foregroundStyle(AppTheme.secondary) }
                            Spacer(minLength: 0)
                        }.font(Typography.font(12))
                        HStack(spacing: 9) {
                            Image(systemName: playback.volume == 0 ? "speaker.slash" : "speaker.wave.2")
                                .foregroundStyle(AppTheme.secondary).frame(width: 17)
                            Slider(value: $playback.volume, in: 0...1).frame(maxWidth: 140).help("音乐音量")
                                .accessibilityLabel("音乐音量")
                        }
                    }
                }.frame(maxWidth: 440, alignment: .leading)
            }
            .padding(.horizontal, 38).padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppTheme.canvas)
        .task(id: "\(url.path)|\(retry)") {
            metadata = nil; cover = nil; isScrubbing = false
            async let information = AudioMetadataStore.shared.metadata(for: url)
            await playback.load(url, autoplay: playing)
            if !Task.isCancelled, playback.url == url, playback.error != nil { playing = false }
            let loaded = await information
            guard !Task.isCancelled, playback.url == url else { return }
            metadata = loaded
            if let data = loaded?.artworkData {
                let artwork = await Task.detached(priority: .utility) { Self.artwork(data) }.value
                if !Task.isCancelled { cover = artwork }
            }
        }
        .onChange(of: playing) { _, value in if playback.url == url { playback.setPlaying(value) } }
        .onChange(of: playback.playbackRequested) { _, value in
            if playback.url == url, playing != value { playing = value }
        }
        .onChange(of: playback.error) { _, value in if value != nil, playback.url == url { playing = false } }
        .onChange(of: playback.duration) { _, value in if value.isFinite, value > 0 { onDuration(value) } }
        .onDisappear { playback.stop() }
    }

    private var trackInformation: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(metadata?.title ?? (filename as NSString).deletingPathExtension)
                .font(Typography.font(22, weight: .medium)).foregroundStyle(AppTheme.text).lineLimit(2).help(filename)
            Text(metadata?.artist ?? "本地音乐").font(Typography.font(13)).foregroundStyle(AppTheme.secondary).lineLimit(1)
            if let album = metadata?.album { Text(album).font(Typography.font(12)).foregroundStyle(AppTheme.secondary).lineLimit(1) }
        }
    }

    private var progress: some View {
        VStack(spacing: 3) {
            Slider(value: Binding(get: { isScrubbing ? scrubTime : playback.elapsed }, set: { scrubTime = $0 }),
                   in: 0...max(0.001, playback.duration), onEditingChanged: { editing in
                if editing { scrubTime = playback.elapsed; isScrubbing = true; playback.beginScrubbing() }
                else {
                    let target = scrubTime
                    isScrubbing = false
                    Task { await playback.endScrubbing(at: target) }
                }
            }).disabled(!playback.isReady || playback.duration <= 0).accessibilityLabel("播放进度")
            HStack {
                Text(Self.time(isScrubbing ? scrubTime : playback.elapsed))
                Spacer()
                Text(Self.time(playback.duration))
            }.font(Typography.font(11)).monospacedDigit().foregroundStyle(AppTheme.secondary)
        }
    }

    private static let placeholder: NSImage = {
        NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [AppTheme.nsAccent]))
            ?? NSImage(size: NSSize(width: 256, height: 256))
    }()

    nonisolated private static func artwork(_ data: Data) -> NSImage? {
        guard data.count <= AudioMetadata.maximumArtworkBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 800,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private static func time(_ value: Double) -> String {
        mediaDurationText(value) ?? "0:00"
    }
}
