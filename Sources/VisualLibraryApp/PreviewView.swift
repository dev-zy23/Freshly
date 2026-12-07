// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import SwiftUI
import AppKit
import AVKit
import ImageIO
import VisualLibraryCore

struct PreviewView: View {
    @ObservedObject var state: LibraryState
    @State private var loadedImage: NSImage?
    @State private var failed = false
    @StateObject private var pageNavigation = LocalPageSwipeNavigation()

    private var list: [AssetRecord] { state.visibleAssets }
    private var currentIndex: Int { list.firstIndex { $0.id == state.selectedID } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            if let asset = state.selectedAsset, let root = state.root {
                HStack(spacing: 16) {
                    Button { state.togglePreview() } label: { Label("素材墙", systemImage: "chevron.left") }
                    Rectangle().fill(AppTheme.border).frame(width: 1, height: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(asset.filename)
                            .font(Typography.font(15, weight: .medium))
                            .foregroundStyle(AppTheme.text)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(asset.filename)
                        Text(assetSummary(asset)).font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
                    }.layoutPriority(1)
                    Spacer(minLength: 16)
                    HStack(spacing: 10) {
                        Text("\(currentIndex + 1) / \(list.count)").monospacedDigit().foregroundStyle(AppTheme.secondary).font(Typography.font(12))
                    }
                    Rectangle().fill(AppTheme.border).frame(width: 1, height: 22)
                    if state.scope == "trash" {
                        Button("恢复") { state.restoreTrash(asset.id) }
                    } else {
                        Button { state.toggleFavorite(asset.id) } label: { Image(systemName: asset.favorite ? "heart.fill" : "heart").foregroundStyle(asset.favorite ? AppTheme.accent : AppTheme.secondary) }.help(asset.favorite ? "取消收藏（F）" : "收藏（F）")
                        Button { state.airDropSelectedFiles() } label: { Image(systemName: "square.and.arrow.up") }
                            .disabled(!state.canAirDropSelectedFiles)
                            .help("隔空投送所选素材")
                            .accessibilityLabel("隔空投送")
                    }
                }.buttonStyle(PreviewChromeButtonStyle()).padding(.horizontal, 18).padding(.vertical, 13).background(AppTheme.canvas)
                Rectangle().fill(AppTheme.border).frame(height: 1)
                GeometryReader { geometry in
                    Group {
                        if asset.kind == .audio {
                            MusicPreview(url: asset.fileURL(in: root), filename: asset.filename, playing: $state.moviePlaying,
                                onDuration: { value in
                                    guard state.root?.standardizedFileURL == root.standardizedFileURL else { return }
                                    state.updateMediaDuration(asset.id, duration: value)
                                }, pageNavigation: pageNavigation, onPage: { state.moveSelection($0) })
                                .id("\(root.path)|\(asset.relativePath)|\(asset.fileIdentity ?? "")|\(asset.byteSize)|\(asset.modifiedAt.timeIntervalSince1970)")
                        } else if asset.kind == .video {
                            MoviePreview(url: asset.fileURL(in: root), playing: $state.moviePlaying, pageNavigation: pageNavigation, onPage: { state.moveSelection($0) })
                                .id("\(root.path)|\(asset.relativePath)|\(asset.fileIdentity ?? "")|\(asset.byteSize)|\(asset.modifiedAt.timeIntervalSince1970)")
                        } else if asset.kind == .animated {
                            AnimatedPreview(url: asset.fileURL(in: root), playing: state.moviePlaying, maxPixelSize: previewPixels(asset, area: geometry.size)) { image in
                                ZoomableImageView(image: image, originalSize: pixelSize(asset, image: image), mode: state.zoomMode, multiplier: state.zoomScale, background: state.backgroundMode, pageNavigation: pageNavigation, onPage: { state.moveSelection($0) })
                            }.id("\(root.path)|\(asset.relativePath)|\(asset.fileIdentity ?? "")|\(asset.byteSize)|\(asset.modifiedAt.timeIntervalSince1970)")
                        } else if let loadedImage {
                            ZoomableImageView(image: loadedImage, originalSize: pixelSize(asset, image: loadedImage), mode: state.zoomMode, multiplier: state.zoomScale, background: state.backgroundMode, pageNavigation: pageNavigation, onPage: { state.moveSelection($0) })
                        } else if failed {
                            VStack(spacing: 12) {
                                Image(systemName: "doc.questionmark").font(.system(size: 34)).foregroundStyle(AppTheme.accent.opacity(0.6))
                                Text("这个格式暂时无法在窗口中预览").font(Typography.font(15, weight: .medium)).foregroundStyle(AppTheme.text)
                                Button("用默认应用打开") { state.openExternally(asset) }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else { ProgressView("正在加载大图…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                    }
                    .task(id: "\(root.path)|\(asset.relativePath)|\(asset.fileIdentity ?? "")|\(asset.byteSize)|\(asset.modifiedAt.timeIntervalSince1970)|\(state.zoomMode)|\(previewPixels(asset, area: geometry.size))") {
                        loadedImage = nil; failed = false
                        if asset.kind == .image || asset.kind == .other {
                            let image = await state.pipeline.preview(for: asset, root: root, maxPixelSize: previewPixels(asset, area: geometry.size))
                            if !Task.isCancelled { loadedImage = image; failed = image == nil }
                        }
                    }
                    .overlay {
                        HStack {
                            PreviewPageButton(direction: -1, enabled: currentIndex > 0) { state.moveSelection(-1) }
                            Spacer(minLength: 30)
                            PreviewPageButton(direction: 1, enabled: currentIndex < list.count - 1) { state.moveSelection(1) }
                        }.padding(.horizontal, 14)
                    }
                }.frame(minHeight: 240)
                Rectangle().fill(AppTheme.border).frame(height: 1)
                HStack(spacing: 16) {
                    if asset.kind == .video || asset.kind == .animated {
                        Button { state.moviePlaying.toggle() } label: { Label(state.moviePlaying ? "暂停" : "播放", systemImage: state.moviePlaying ? "pause.fill" : "play.fill") }
                    }
                    if asset.kind != .video && asset.kind != .audio {
                        HStack(spacing: 4) {
                            Picker("缩放", selection: $state.zoomMode) {
                                Text("适合窗口").tag("fit")
                                Text("适合宽度").tag("width")
                                Text("原始大小").tag("actual")
                            }.labelsHidden().pickerStyle(.menu).frame(width: 114)
                            Button { state.zoomScale = max(0.1, state.zoomScale / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }.help("缩小（⌘－）")
                            Button { state.zoomScale = min(8, state.zoomScale * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }.help("放大（⌘＋）")
                        }
                        Rectangle().fill(AppTheme.border).frame(width: 1, height: 20)
                        Picker("背景", selection: $state.backgroundMode) {
                            Text("透明棋盘").tag("checker")
                            Text("浅色背景").tag("light")
                            Text("深色背景").tag("dark")
                        }.labelsHidden().pickerStyle(.menu).frame(width: 114)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        if asset.kind != .video && asset.kind != .audio {
                            Button { ReferencePanelController.shared.show(state: state) } label: { Label("参考小窗", systemImage: "pip") }.help("固定在其他窗口上方，与主窗口同步翻看")
                        }
                        Button { state.showInspector.toggle() } label: {
                            Label("信息", systemImage: "sidebar.right").foregroundStyle(state.showInspector ? AppTheme.accent : AppTheme.text)
                        }.help(state.showInspector ? "隐藏素材信息" : "显示素材信息")
                    }
                }.buttonStyle(PreviewChromeButtonStyle()).controlSize(.small).padding(.horizontal, 18).padding(.vertical, 11).background(AppTheme.canvas)
                Rectangle().fill(AppTheme.border).frame(height: 1)
                Filmstrip(state: state).padding(.horizontal, 16).padding(.vertical, 11).background(AppTheme.canvas)
            } else {
                ContentUnavailableView("没有可预览的素材", systemImage: "photo", description: Text("返回素材墙，选择另一份素材。"))
                Button("返回素材墙") { state.isPreviewing = false }.padding()
            }
        }.background(AppTheme.canvas).tint(AppTheme.accent)
        .onChange(of: state.selectedID) { _, _ in loadedImage = nil }
    }

    private func previewPixels(_ asset: AssetRecord, area: CGSize) -> Int {
        guard let width = asset.width, let height = asset.height, width > 0, height > 0 else { return 2400 }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let wanted: Double
        if state.zoomMode == "actual" { wanted = Double(max(width, height)) }
        else if state.zoomMode == "width" {
            wanted = Double(max(width, height)) * min(1, Double(area.width * scale) / Double(width))
        } else {
            let ratio = min(Double(area.width * scale) / Double(width), Double(area.height * scale) / Double(height), 1)
            wanted = Double(max(width, height)) * ratio * max(1, Double(state.zoomScale))
        }
        let memoryBound = sqrt(80_000_000 / max(0.001, Double(min(width, height)) / Double(max(width, height))))
        return max(512, min(32768, Int(min(wanted, memoryBound).rounded(.up))))
    }
    private func pixelSize(_ asset: AssetRecord, image: NSImage) -> CGSize { CGSize(width: asset.width.map(CGFloat.init) ?? image.size.width, height: asset.height.map(CGFloat.init) ?? image.size.height) }
}

struct PreviewPageButton: View {
    let direction: Int
    let enabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 38, height: 54)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(hovered ? 0.75 : 0.4)))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? hovered ? 1 : 0.87 : 0.22)
        .onHover { hovered = $0 }
        .help(direction < 0 ? "上一份（← / 向右滑）" : "下一份（→ / 向左滑）")
        .accessibilityLabel(direction < 0 ? "上一份" : "下一份")
    }
}

private struct PreviewChromeButtonStyle: ButtonStyle {
    var typeface = Typography.currentTypeface
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.font(13, typeface: typeface))
            .foregroundStyle(AppTheme.text)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(configuration.isPressed ? AppTheme.accent.opacity(0.1) : isHovered && isEnabled ? AppTheme.subtle : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { isHovered = $0 }
    }
}

func assetSummary(_ asset: AssetRecord) -> String {
    var pieces = [(asset.filename as NSString).pathExtension.uppercased()]
    if let w = asset.width, let h = asset.height { pieces.append("\(w) × \(h)") }
    if asset.kind == .audio, let duration = asset.duration, let value = mediaDurationText(duration) { pieces.append(value) }
    pieces.append(ByteCountFormatter.string(fromByteCount: asset.byteSize, countStyle: .file))
    return pieces.joined(separator: " · ")
}

func mediaDurationText(_ duration: Double) -> String? {
    guard duration.isFinite, duration >= 0, duration < Double(Int.max / 2) else { return nil }
    let seconds = Int(duration.rounded(.down))
    let remainder = String(format: "%02d", seconds % 60)
    if seconds >= 3600 { return "\(seconds / 3600):\(String(format: "%02d", (seconds / 60) % 60)):\(remainder)" }
    return "\(seconds / 60):\(remainder)"
}

private struct Filmstrip: View {
    @ObservedObject var state: LibraryState
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(state.visibleAssets) { asset in
                        FilmstripCell(asset: asset, state: state).id(asset.id)
                    }
                }.padding(3)
            }.scrollIndicators(.hidden).frame(height: 95)
                .onChange(of: state.selectedID) { _, value in if let value { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(value, anchor: .center) } } }
                .onAppear { if let id = state.selectedID { proxy.scrollTo(id, anchor: .center) } }
        }
    }
}

private struct FilmstripCell: View {
    let asset: AssetRecord
    @ObservedObject var state: LibraryState
    @State private var image: NSImage?
    @State private var isHovered = false
    var body: some View {
        NativeLibraryDragSource(assetIDs: dragIDs, root: state.root, enabled: !state.isImporting && !state.isShowingFolderSheet,
            accessibilityLabel: asset.filename,
            onClick: { modifiers in state.selectAsset(asset.id, modifiers: modifiers); state.zoomScale = 1 },
            menuProvider: contextMenu) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(AppTheme.canvas)
                    if let image { Image(nsImage: image).resizable().scaledToFit().padding(4) }
                    else { Image(systemName: asset.kind == .audio ? "music.note" : asset.kind == .video ? "play.rectangle" : "photo").foregroundStyle(AppTheme.accent.opacity(0.45)) }
                }.frame(width: 110, height: 64)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(isSelected ? AppTheme.accent : isHovered ? AppTheme.accent.opacity(0.25) : AppTheme.border, lineWidth: isSelected ? 1.5 : 1))
                    .shadow(color: .black.opacity(0.035), radius: 3, x: 0, y: 1)
                Text(asset.filename)
                    .font(Typography.font(12))
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 110, alignment: .leading)
            }
        }.frame(width: 110, height: 88).help(asset.filename)
            .onHover { isHovered = $0 }
            .task(id: "\(state.root?.path ?? "")|\(asset.relativePath)|\(asset.modifiedAt.timeIntervalSince1970)") {
                guard let root = state.root else { return }
                let loaded = await state.pipeline.thumbnail(for: asset, root: root, pixelSize: 160)
                if !Task.isCancelled { image = loaded }
            }
    }

    private var isSelected: Bool { state.selectedIDs.contains(asset.id) }
    private var dragIDs: [String] {
        isSelected ? state.visibleAssets.filter { state.selectedIDs.contains($0.id) }.map(\.id) : [asset.id]
    }
    private func contextMenu() -> NSMenu? {
        if !isSelected { state.selectAsset(asset.id) }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func action(_ title: String, symbol: String, _ handler: @escaping () -> Void) {
            let item = ClosureMenuItem(title: title, handler: handler)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        if state.scope == "trash" {
            action("恢复所选素材", symbol: "arrow.uturn.backward") {
                let ids = state.visibleAssets.filter { state.selectedIDs.contains($0.id) }.map(\.id)
                for id in ids { state.restoreTrash(id) }
            }
        } else {
            action("复制所选素材", symbol: "doc.on.doc") { state.copySelectedFiles(respectingTextFocus: false) }
            action("隔空投送…", symbol: "square.and.arrow.up") { state.airDropSelectedFiles() }
            action(asset.favorite ? "取消收藏" : "收藏", symbol: "heart") { state.toggleFavorite(asset.id) }
            action("在 Finder 中显示", symbol: "folder") { state.reveal(asset) }
            menu.addItem(.separator())
            action("删除所选素材（移入回收站）", symbol: "trash") { state.deleteSelectedFiles(respectingTextFocus: false) }
        }
        return menu
    }
}

struct ZoomableImageView: NSViewRepresentable {
    var image: NSImage
    var originalSize: CGSize
    var mode: String
    var multiplier: CGFloat
    var background: String
    var pageNavigation: LocalPageSwipeNavigation? = nil
    var onPage: ((Int) -> Void)? = nil

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = AdaptivePreviewScrollView()
        let clip = CenteringClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.allowsMagnification = true; scroll.minMagnification = 0.01; scroll.maxMagnification = 16
        let view = scroll.assetImageView
        view.imageScaling = .scaleAxesIndependently
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let scroll = scroll as? AdaptivePreviewScrollView else { return }
        let scale = scroll.window?.backingScaleFactor ?? 2
        let base = NSSize(width: max(1, originalSize.width / scale), height: max(1, originalSize.height / scale))
        scroll.assetImageView.image = image
        scroll.pageNavigation = pageNavigation
        scroll.onPage = onPage
        scroll.configure(base: base, mode: mode, multiplier: multiplier)
        (scroll.contentView as? CenteringClipView)?.backgroundMode = background
        scroll.contentView.needsDisplay = true
    }
}

final class AdaptivePreviewScrollView: NSScrollView {
    let assetImageView = PannableImageView()
    var pageNavigation: LocalPageSwipeNavigation?
    var onPage: ((Int) -> Void)?
    private var isMagnifying = false
    private var baseSize = NSSize.zero
    private var requestedMode = "fit"
    private var requestedMultiplier: CGFloat = 1
    private var signature = ""
    private var applyingScale = false

    func configure(base: NSSize, mode: String, multiplier: CGFloat) {
        if baseSize != base {
            assetImageView.frame = NSRect(origin: .zero, size: base)
            assetImageView.bounds = NSRect(origin: .zero, size: base)
            baseSize = base
            signature = ""
        }
        requestedMode = mode; requestedMultiplier = multiplier
        needsLayout = true
        applySizing()
    }

    override func layout() { super.layout(); applySizing() }

    private var allowsPageGesture: Bool {
        guard pageNavigation != nil, onPage != nil, !isMagnifying, !LibraryDragSession.nativeActive,
              NSEvent.pressedMouseButtons == 0, let documentView else { return false }
        return documentView.frame.width <= contentView.bounds.width + 1
    }

    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool {
        axis == .horizontal && allowsPageGesture
    }

    override func scrollWheel(with event: NSEvent) {
        if let decision = pageNavigation?.handleScroll(event, enabled: allowsPageGesture), decision.handled {
            if let offset = decision.offset { onPage?(offset) }
            return
        }
        super.scrollWheel(with: event)
    }

    override func swipe(with event: NSEvent) {
        if let decision = pageNavigation?.handleSwipe(event, enabled: allowsPageGesture), decision.handled {
            if let offset = decision.offset { onPage?(offset) }
            return
        }
        super.swipe(with: event)
    }

    override func magnify(with event: NSEvent) {
        isMagnifying = true
        pageNavigation?.cancelCurrentGesture(at: event.timestamp)
        super.magnify(with: event)
        if event.phase.isEmpty || event.phase.contains(.ended) || event.phase.contains(.cancelled) { isMagnifying = false }
    }

    private func applySizing() {
        let visible = contentSize
        guard !applyingScale, visible.width > 1, visible.height > 1, baseSize.width > 0, baseSize.height > 0 else { return }
        let newSignature = "\(requestedMode):\(requestedMultiplier):\(visible):\(baseSize)"
        guard signature != newSignature else { return }
        signature = newSignature; applyingScale = true
        defer { applyingScale = false }
        let fit = min(visible.width / baseSize.width, visible.height / baseSize.height)
        let target = max(0.01, min(16, (requestedMode == "actual" ? 1 : requestedMode == "width" ? visible.width / baseSize.width : fit) * requestedMultiplier))
        setMagnification(target, centeredAt: NSPoint(x: baseSize.width / 2, y: requestedMode == "width" ? 0 : baseSize.height / 2))
        if requestedMode == "width" { contentView.scroll(to: .zero) }
    }
}

final class CenteringClipView: NSClipView {
    var backgroundMode = "checker" { didSet { if oldValue != backgroundMode { needsDisplay = true } } }
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        if rect.width > documentView.frame.width { rect.origin.x = (documentView.frame.width - rect.width) / 2 }
        if rect.height > documentView.frame.height { rect.origin.y = (documentView.frame.height - rect.height) / 2 }
        return rect
    }
    override func draw(_ dirtyRect: NSRect) {
        if backgroundMode == "dark" { NSColor(calibratedWhite: 0.12, alpha: 1).setFill(); dirtyRect.fill() }
        else if backgroundMode == "light" { AppTheme.nsCanvas.setFill(); dirtyRect.fill() }
        else {
            let pattern = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
                NSColor(calibratedWhite: 0.87, alpha: 1).setFill(); rect.fill()
                NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: 12, height: 12).fill(); NSRect(x: 12, y: 12, width: 12, height: 12).fill(); return true
            }
            NSColor(patternImage: pattern).setFill(); dirtyRect.fill()
        }
    }
}

final class PannableImageView: NSImageView {
    override var isFlipped: Bool { true }
    private var dragPoint: NSPoint?
    override func mouseDown(with event: NSEvent) { dragPoint = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let old = dragPoint, let scroll = enclosingScrollView else { return }
        let point = event.locationInWindow
        let ratio = max(0.01, scroll.magnification)
        var origin = scroll.contentView.bounds.origin
        origin.x -= (point.x - old.x) / ratio; origin.y += (point.y - old.y) / ratio
        scroll.contentView.scroll(to: origin); scroll.reflectScrolledClipView(scroll.contentView)
        dragPoint = point
    }
    override func mouseUp(with event: NSEvent) { dragPoint = nil }
}

private struct MoviePreview: NSViewRepresentable {
    let url: URL
    @Binding var playing: Bool
    let pageNavigation: LocalPageSwipeNavigation
    let onPage: (Int) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AVPlayerView {
        let view = PagingPlayerView()
        view.pageNavigation = pageNavigation
        view.onPage = onPage
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.showsSharingServiceButton = false
        let player = AVPlayer(url: url)
        player.isMuted = true
        view.player = player
        context.coordinator.url = url
        context.coordinator.playing = playing
        if playing { player.play() }
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if let paging = view as? PagingPlayerView { paging.pageNavigation = pageNavigation; paging.onPage = onPage }
        if context.coordinator.url != url {
            view.player?.pause()
            view.player?.replaceCurrentItem(with: AVPlayerItem(url: url))
            context.coordinator.url = url
            context.coordinator.playing = !playing
        }
        if context.coordinator.playing != playing {
            context.coordinator.playing = playing
            if playing {
                if let player = view.player, let duration = player.currentItem?.duration.seconds, duration.isFinite, player.currentTime().seconds >= duration - 0.1 { player.seek(to: .zero) }
                view.player?.play()
            } else { view.player?.pause() }
        }
    }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause(); view.player?.replaceCurrentItem(with: nil); view.player = nil
    }
    final class Coordinator {
        var url: URL?
        var playing = false
    }
}

final class PagingPlayerView: AVPlayerView {
    var pageNavigation: LocalPageSwipeNavigation?
    var onPage: ((Int) -> Void)?
    private var allowsPageGesture: Bool { pageNavigation != nil && onPage != nil && !LibraryDragSession.nativeActive && NSEvent.pressedMouseButtons == 0 }
    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool { axis == .horizontal && allowsPageGesture }
    override func scrollWheel(with event: NSEvent) {
        if let decision = pageNavigation?.handleScroll(event, enabled: allowsPageGesture), decision.handled {
            if let offset = decision.offset { onPage?(offset) }
            return
        }
        super.scrollWheel(with: event)
    }
    override func swipe(with event: NSEvent) {
        if let decision = pageNavigation?.handleSwipe(event, enabled: allowsPageGesture), decision.handled {
            if let offset = decision.offset { onPage?(offset) }
            return
        }
        super.swipe(with: event)
    }
}

private final class AnimatedSource: @unchecked Sendable {
    let source: CGImageSource
    let count: Int
    init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        self.source = source; count = CGImageSourceGetCount(source)
    }
    func frame(_ index: Int, pixels: Int) -> (NSImage?, Double) {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true]
        let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
        let timing = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any] ?? properties?[kCGImagePropertyPNGDictionary as String] as? [String: Any] ?? [:]
        let delay = timing["UnclampedDelayTime"] as? Double ?? timing["DelayTime"] as? Double ?? 0.1
        return (image, max(0.02, min(10, delay)))
    }
}

private struct AnimatedPreview<Content: View>: View {
    let url: URL
    let playing: Bool
    let maxPixelSize: Int
    let content: (NSImage) -> Content
    @State private var image: NSImage?
    @State private var frameIndex = 0
    var body: some View {
        Group {
            if let image { content(image) }
            else { ProgressView("正在加载动图…").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.task(id: "\(url.path)-\(playing)-\(maxPixelSize)") {
            guard let source = AnimatedSource(url: url), source.count > 0 else { return }
            repeat {
                let index = frameIndex % source.count
                let result = await Task.detached(priority: .userInitiated) { source.frame(index, pixels: min(2400, maxPixelSize)) }.value
                guard !Task.isCancelled else { return }
                image = result.0
                guard playing else { return }
                frameIndex = (index + 1) % source.count
                try? await Task.sleep(for: .seconds(result.1))
            } while !Task.isCancelled
        }
    }
}
