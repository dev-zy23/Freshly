// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI
import VisualLibraryCore

@MainActor
final class ReferencePanelController: NSWindowController, NSWindowDelegate {
    static let shared = ReferencePanelController()
    private init() {
        let panel = NSPanel(contentRect: NSRect(x: 180, y: 180, width: 520, height: 460), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "参考小窗"
        panel.identifier = NSUserInterfaceItemIdentifier("reference")
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 220, height: 200)
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = AppTheme.nsCanvas
        super.init(window: panel)
        panel.delegate = self
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func show(state: LibraryState) {
        updateTitle(state.selectedAsset?.filename)
        window?.contentView = NSHostingView(rootView: ReferencePanelContent(state: state))
        showWindow(nil)
        window?.orderFront(nil)
    }
    func updateTitle(_ filename: String?) { window?.title = filename.map { "参考 · " + $0 } ?? "参考小窗" }
    func windowWillClose(_ notification: Notification) {
        // Release subscriptions and decoded images while the utility window is closed.
        window?.contentView = nil
    }
}

private struct ReferencePanelContent: View {
    @ObservedObject var state: LibraryState
    @AppStorage("interfaceTypeface") private var interfaceTypeface = "pingfang"
    @State private var image: NSImage?
    @State private var mode = "fit"
    @State private var background = "checker"
    @StateObject private var pageNavigation = LocalPageSwipeNavigation()
    private var currentIndex: Int { state.visibleAssets.firstIndex { $0.id == state.selectedID } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            if let asset = state.selectedAsset, let root = state.root {
                HStack(spacing: 8) {
                    Text(asset.filename).lineLimit(1).truncationMode(.middle).help(asset.filename)
                    Spacer(minLength: 4)
                    if asset.kind == .video { Text("视频封面").foregroundStyle(AppTheme.secondary) }
                    if asset.kind == .audio { Text("音乐").foregroundStyle(AppTheme.secondary) }
                    Text("\(currentIndex + 1) / \(state.visibleAssets.count)")
                        .monospacedDigit().foregroundStyle(AppTheme.secondary)
                }
                .font(Typography.font(12, typeface: InterfaceTypeface(rawValue: interfaceTypeface) ?? .pingfang))
                .padding(.horizontal, 12).padding(.vertical, 9)
                Divider().overlay(AppTheme.border)
                Group {
                    if let image {
                        ZoomableImageView(image: image, originalSize: CGSize(width: asset.width.map(CGFloat.init) ?? image.size.width, height: asset.height.map(CGFloat.init) ?? image.size.height), mode: mode, multiplier: 1, background: background, pageNavigation: pageNavigation, onPage: { state.moveSelection($0) })
                    } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .overlay {
                    HStack {
                        PreviewPageButton(direction: -1, enabled: currentIndex > 0) { state.moveSelection(-1) }
                        Spacer(minLength: 20)
                        PreviewPageButton(direction: 1, enabled: currentIndex < state.visibleAssets.count - 1) { state.moveSelection(1) }
                    }.padding(.horizontal, 10)
                }
                .task(id: "\(root.path)|\(asset.relativePath)|\(asset.modifiedAt.timeIntervalSince1970)") {
                    image = nil
                    ReferencePanelController.shared.updateTitle(asset.filename)
                    let loaded = await state.pipeline.preview(for: asset, root: root, maxPixelSize: 2000)
                    if !Task.isCancelled { image = loaded }
                }
                Rectangle().fill(AppTheme.border).frame(height: 1)
                HStack {
                    Picker("缩放", selection: $mode) { Text("适合窗口").tag("fit"); Text("适合宽度").tag("width") }.labelsHidden().frame(width: 100)
                    Spacer()
                    Picker("背景", selection: $background) { Text("棋盘").tag("checker"); Text("浅色").tag("light"); Text("深色").tag("dark") }.labelsHidden().frame(width: 90)
                }.font(Typography.font(12, typeface: InterfaceTypeface(rawValue: interfaceTypeface) ?? .pingfang)).padding(9).controlSize(.small).background(AppTheme.canvas)
            } else {
                ContentUnavailableView("没有选中的素材", systemImage: "photo", description: Text("在主窗口选择素材，这里会同步显示。"))
                    .onAppear { image = nil; ReferencePanelController.shared.updateTitle(nil) }
            }
        }.frame(minWidth: 220, minHeight: 150).background(AppTheme.canvas).tint(AppTheme.accent).foregroundStyle(AppTheme.text)
    }
}
