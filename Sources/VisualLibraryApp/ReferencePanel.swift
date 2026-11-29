// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI
import VisualLibraryCore

@MainActor
final class ReferencePanelController: NSWindowController {
    static let shared = ReferencePanelController()
    private init() {
        let panel = NSPanel(contentRect: NSRect(x: 180, y: 180, width: 520, height: 460), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "参考小窗"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 220, height: 200)
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = AppTheme.nsCanvas
        super.init(window: panel)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func show(asset: AssetRecord, root: URL, pipeline: MediaPipeline) {
        window?.title = "参考 · \(asset.filename)"
        window?.contentView = NSHostingView(rootView: ReferencePanelContent(asset: asset, root: root, pipeline: pipeline))
        showWindow(nil)
        window?.orderFront(nil)
    }
}

private struct ReferencePanelContent: View {
    let asset: AssetRecord
    let root: URL
    let pipeline: MediaPipeline
    @AppStorage("interfaceTypeface") private var interfaceTypeface = "pingfang"
    @State private var image: NSImage?
    @State private var mode = "fit"
    @State private var background = "checker"
    var body: some View {
        VStack(spacing: 0) {
            if let image {
                ZoomableImageView(image: image, originalSize: CGSize(width: asset.width.map(CGFloat.init) ?? image.size.width, height: asset.height.map(CGFloat.init) ?? image.size.height), mode: mode, multiplier: 1, background: background)
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            Rectangle().fill(AppTheme.border).frame(height: 1)
            HStack {
                Picker("缩放", selection: $mode) { Text("适合窗口").tag("fit"); Text("适合宽度").tag("width") }.labelsHidden().frame(width: 100)
                Spacer()
                Picker("背景", selection: $background) { Text("棋盘").tag("checker"); Text("浅色").tag("light"); Text("深色").tag("dark") }.labelsHidden().frame(width: 90)
            }.font(Typography.font(12, typeface: InterfaceTypeface(rawValue: interfaceTypeface) ?? .pingfang)).padding(9).controlSize(.small).background(AppTheme.canvas)
        }.frame(minWidth: 220, minHeight: 150).background(AppTheme.canvas).tint(AppTheme.accent).foregroundStyle(AppTheme.text)
            .task(id: asset.id) { image = await pipeline.preview(for: asset, root: root, maxPixelSize: 3000) }
    }
}
