// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Internal drags carry identities, never file URLs that the import area could copy.
struct LibraryDragPayload: Codable, Sendable {
    let assetIDs: [String]
    let libraryPath: String
    static let typeIdentifier = "dev.zy23.visual-library.asset-drag"
    static let contentType = UTType(exportedAs: typeIdentifier, conformingTo: .data)
    static let pasteboardType = NSPasteboard.PasteboardType(typeIdentifier)

    init(assetIDs: [String], root: URL) {
        self.assetIDs = Array(Set(assetIDs)).sorted()
        libraryPath = root.standardizedFileURL.path
    }
    init(assetID: String, root: URL) { self.init(assetIDs: [assetID], root: root) }
    func pasteboardWriter() -> NSPasteboardItem {
        let item = NSPasteboardItem()
        if let data = try? JSONEncoder().encode(self) { item.setData(data, forType: Self.pasteboardType) }
        return item
    }

    /// Sources write these bytes immediately. There is no deferred provider or global payload cache.
    static func read(from pasteboard: NSPasteboard) -> LibraryDragPayload? {
        let payloads = (pasteboard.pasteboardItems ?? []).compactMap { item -> LibraryDragPayload? in
            guard let data = item.data(forType: pasteboardType) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }
        guard let first = payloads.first, !first.assetIDs.isEmpty,
              payloads.allSatisfy({ $0.libraryPath == first.libraryPath && !$0.assetIDs.isEmpty }) else { return nil }
        return LibraryDragPayload(assetIDs: payloads.flatMap(\.assetIDs), root: URL(fileURLWithPath: first.libraryPath))
    }
}

/// Follow AppKit's actual tracking lifetime. This never changes hit-testing.
@MainActor enum LibraryDragSession {
    private static weak var session: NSDraggingSession?
    static var nativeActive: Bool { session != nil }
    static func begin(_ value: NSDraggingSession) { session = value }
    static func end(_ value: NSDraggingSession) { if session === value { session = nil } }
    static func clear() { session = nil }
}

/// Filmstrip tiles use an ordinary AppKit source, with an explicit selection callback.
struct NativeLibraryDragSource<Content: View>: NSViewRepresentable {
    let assetIDs: [String]
    let root: URL?
    let enabled: Bool
    let accessibilityLabel: String?
    let onClick: (NSEvent.ModifierFlags) -> Void
    let menuProvider: (() -> NSMenu?)?
    let content: Content

    init(assetIDs: [String], root: URL?, enabled: Bool = true, accessibilityLabel: String? = nil,
         onClick: @escaping (NSEvent.ModifierFlags) -> Void,
         menuProvider: (() -> NSMenu?)? = nil, @ViewBuilder content: () -> Content) {
        self.assetIDs = assetIDs; self.root = root; self.enabled = enabled
        self.accessibilityLabel = accessibilityLabel
        self.onClick = onClick; self.menuProvider = menuProvider; self.content = content()
    }
    func makeNSView(context: Context) -> LibraryNativeDragContainer<Content> {
        let view = LibraryNativeDragContainer(rootView: content)
        configure(view)
        return view
    }
    func updateNSView(_ view: LibraryNativeDragContainer<Content>, context: Context) {
        view.host.rootView = content
        configure(view)
        view.invalidateIntrinsicContentSize()
    }
    private func configure(_ view: LibraryNativeDragContainer<Content>) {
        view.interaction.payload = enabled ? root.map { LibraryDragPayload(assetIDs: assetIDs, root: $0) } : nil
        view.interaction.onClick = onClick
        view.interaction.menuProvider = menuProvider
        view.interaction.setAccessibilityLabel(accessibilityLabel ?? "选择素材")
    }
}

final class LibraryNativeDragContainer<Content: View>: NSView {
    let host: NSHostingView<Content>
    let interaction = LibraryNativeDragInteractionView()
    init(rootView: Content) {
        host = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        host.sizingOptions = []
        addSubview(host); addSubview(interaction)
        interaction.imageProvider = { [weak host] in
            guard let host, host.bounds.width > 0, host.bounds.height > 0,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = NSImage(size: host.bounds.size)
            image.addRepresentation(bitmap)
            return image
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize { host.fittingSize }
    override func layout() {
        super.layout()
        host.frame = bounds; interaction.frame = bounds
    }
}

final class LibraryNativeDragInteractionView: NSView, NSDraggingSource {
    var payload: LibraryDragPayload?
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var imageProvider: (() -> NSImage?)?
    private var downEvent: NSEvent?
    private var isDragging = false

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            downEvent = nil
            if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        downEvent = event; isDragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let downEvent, let payload, !payload.assetIDs.isEmpty else { return }
        let dx = event.locationInWindow.x - downEvent.locationInWindow.x
        let dy = event.locationInWindow.y - downEvent.locationInWindow.y
        guard dx * dx + dy * dy >= 16 else { return }
        isDragging = true; self.downEvent = nil
        let item = NSDraggingItem(pasteboardWriter: payload.pasteboardWriter())
        let image = imageProvider?() ?? NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: nil)
        item.setDraggingFrame(bounds, contents: image)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    override func mouseUp(with event: NSEvent) {
        let origin = downEvent?.locationInWindow
        let dx = event.locationInWindow.x - (origin?.x ?? event.locationInWindow.x)
        let dy = event.locationInWindow.y - (origin?.y ?? event.locationInWindow.y)
        let wasClick = origin != nil && !isDragging && dx * dx + dy * dy < 16
        downEvent = nil
        if wasClick { onClick?(event.modifierFlags) }
    }
    override func rightMouseDown(with event: NSEvent) {
        downEvent = nil
        if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { LibraryDragSession.begin(session) }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        downEvent = nil; isDragging = false
        LibraryDragSession.end(session)
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { onClick?([]); return true }
}
