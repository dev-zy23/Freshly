// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import SwiftUI
import AppKit
import ImageIO
import VisualLibraryCore

@main
struct VisualLibraryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state: LibraryState

    init() {
        if CommandLine.arguments.contains("--self-check") { Self.selfCheck() }
        if let index = CommandLine.arguments.firstIndex(of: "--diagnostic-library"), CommandLine.arguments.count > index + 1 {
            Self.diagnosticLibrary(URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        _state = StateObject(wrappedValue: LibraryState())
    }

    var body: some Scene {
        Window(AppIdentity.displayName, id: "library") {
            ContentView(state: state)
                .onAppear { delegate.state = state; delegate.installKeys(); NSApp.activate(ignoringOtherApps: true) }
        }.defaultSize(width: 1180, height: 810)
            .windowStyle(.titleBar)
            .commands { LibraryCommands(state: state) }
    }

    private static func emit(_ object: [String: Any], code: Int32 = 0) -> Never {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        exit(code)
    }

    private static func selfCheck() -> Never {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("visual-library-self-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let imageURL = root.appendingPathComponent("自检.png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: imageURL)
            let scanner = MediaScanner(stabilityInterval: 0)
            let found = try scanner.scan(root: root, existing: [])
            guard found.count == 1, found[0].width == 48, found[0].height == 32 else { throw NSError(domain: "LibrarySelfCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "图片扫描失败"]) }
            let db = try LibraryDatabase(url: root.appendingPathComponent("check.sqlite"))
            try db.upsert(found)
            let collection = try db.createCollection(name: "自检图册")
            var asset = found[0]; asset.favorite = true; asset.collectionIDs = [collection.id]
            try db.upsert([asset])
            guard try db.fetchAssets().first?.favorite == true else { throw NSError(domain: "LibrarySelfCheck", code: 2) }
            try db.deleteCollection(id: collection.id)
            guard try db.fetchAssets().first?.collectionIDs.isEmpty == true else { throw NSError(domain: "LibrarySelfCheck", code: 3) }
            try FileManager.default.removeItem(at: root)
            let version = AppIdentity.version
            emit(["app": AppIdentity.displayName, "version": version, "sqlite": true, "imageIO": true, "scanner": true, "collectionPersistence": true, "networkRequired": false, "temporaryArtifactsRemoved": !FileManager.default.fileExists(atPath: root.path), "status": "passed"])
        } catch { try? FileManager.default.removeItem(at: root); emit(["app": AppIdentity.displayName, "status": "failed", "error": error.localizedDescription], code: 1) }
    }

    private static func diagnosticLibrary(_ root: URL) -> Never {
        do {
            let result = try MediaScanner(stabilityInterval: 0).scan(root: root, existing: [])
            emit(["root": root.path, "count": result.count, "files": result.map { ["path": $0.relativePath, "kind": $0.kind.rawValue, "width": $0.width ?? 0, "height": $0.height ?? 0] }])
        } catch { emit(["status": "failed", "error": error.localizedDescription], code: 1) }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    weak var state: LibraryState?
    private var keyMonitor: Any?
    private var pressureSource: DispatchSourceMemoryPressure?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .aqua)
        if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            NSApp.applicationIconImage = NSImage(contentsOf: icon)
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in self?.state?.pipeline.clearMemoryCache() }
        pressure.resume(); pressureSource = pressure
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; pressureSource?.cancel() }

    // Standard Edit commands follow the responder chain, so text fields retain native editing.
    @objc func copy(_ sender: Any?) { state?.copySelectedFiles() }
    @objc func paste(_ sender: Any?) { state?.pasteFromClipboard() }
    @objc func delete(_ sender: Any?) { state?.deleteSelectedFiles() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)): return state?.canCopySelectedFile == true
        case #selector(paste(_:)): return state?.canPasteFiles == true
        case #selector(delete(_:)): return state?.canDeleteSelectedFile == true
        default: return true
        }
    }

    func installKeys() {
        for window in NSApp.windows where !(window is NSPanel) {
            window.backgroundColor = AppTheme.nsCanvas
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let state = self.state, NSApp.modalWindow == nil, !state.isShowingFolderSheet else { return event }
            // AppKit owns cancellation while a native drag is tracking. Never remove
            // its source view in response to Escape or an editing/navigation key.
            if LibraryDragSession.nativeActive { return event }
            // The system sharing window owns Escape, arrows, and editing keys.
            // Library shortcuts must not act on media behind that window.
            if AirDropSharingController.shared.isSharing { return event }
            let isReference = NSApp.keyWindow?.identifier?.rawValue == "reference"
            if NSApp.keyWindow is NSPanel && !isReference { return event }
            let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let command = event.modifierFlags.contains(.command)
            let editing = NSApp.keyWindow?.firstResponder is NSTextView
            if editing { return event }
            if command && characters == "a" { state.selectAllAssets(); return nil }
            if command && characters == "c" { state.copySelectedFile(); return nil }
            if command && event.keyCode == 51 { state.deleteSelectedFile(); return nil }
            if !command && event.keyCode == 51 { state.deleteSelectedFile(); return nil }
            if command && characters == "v" && !event.modifierFlags.contains(.shift) { state.pasteFromClipboard(); return nil }
            if command && characters == "f" { state.searchRequested = true; return nil }
            if command && (characters == "+" || characters == "=") && state.isPreviewing { state.zoomScale = min(8, state.zoomScale * 1.25); return nil }
            if command && characters == "-" && state.isPreviewing { state.zoomScale = max(0.1, state.zoomScale / 1.25); return nil }
            if command && characters == "0" && state.isPreviewing { state.zoomMode = "fit"; state.zoomScale = 1; return nil }
            if command { return event }
            switch event.keyCode {
            case 49:
                if state.isPreviewing && state.selectedAsset?.kind == .audio { state.moviePlaying.toggle() }
                else { state.togglePreview() }
                return nil
            case 53: if state.isPreviewing && !isReference { state.isPreviewing = false; return nil }
            case 123, 124:
                guard state.isPreviewing || isReference else { return event }
                state.moveSelection(event.keyCode == 123 ? -1 : 1, extendingSelection: event.modifierFlags.contains(.shift))
                return nil
            default: break
            }
            if characters == "f", let asset = state.selectedAsset, state.scope != "trash" { state.toggleFavorite(asset.id); return nil }
            if characters == "i" { state.showInspector.toggle(); return nil }
            if characters == "p" && state.isPreviewing { state.moviePlaying.toggle(); return nil }
            return event
        }
    }
}
