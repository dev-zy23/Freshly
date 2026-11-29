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
            .commands {
                CommandGroup(after: .newItem) {
                    Button("收集文件或文件夹…") { state.chooseImport() }.keyboardShortcut("o")
                    Button("选择素材库…") { state.chooseLibrary() }.keyboardShortcut("o", modifiers: [.command, .shift])
                    Button("新建项目文件夹…") { state.projectFolderRequested = true }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(state.root == nil)
                    Button("新建参考图册…") { state.collectionRequested = true }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(state.root == nil)
                    Button("重命名当前项目…") { if let name = state.selectedProjectFolder { state.requestProjectRename(name) } }
                        .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(state.selectedProjectFolder == nil || state.isImporting)
                }
                CommandGroup(after: .pasteboard) {
                    Button("粘贴图片或文件到收集箱") { state.pasteFromClipboard() }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(state.root == nil)
                }
                CommandGroup(after: .toolbar) {
                    Button("搜索素材") { state.searchRequested = true }.keyboardShortcut("f")
                    Button("刷新素材库") { state.refresh() }.keyboardShortcut("r")
                    Button("打开收集箱") { state.showInbox() }.keyboardShortcut("i", modifiers: [.command, .shift])
                }
            }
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

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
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

    func installKeys() {
        for window in NSApp.windows where !(window is NSPanel) {
            window.backgroundColor = AppTheme.nsCanvas
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let state = self.state, NSApp.modalWindow == nil, !(NSApp.keyWindow is NSPanel) else { return event }
            let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let command = event.modifierFlags.contains(.command)
            let editing = NSApp.keyWindow?.firstResponder is NSTextView
            if editing { return event }
            if command && characters == "v" && !event.modifierFlags.contains(.shift) { state.pasteFromClipboard(); return nil }
            if command && characters == "f" { state.searchRequested = true; return nil }
            if command && (characters == "+" || characters == "=") && state.isPreviewing { state.zoomScale = min(8, state.zoomScale * 1.25); return nil }
            if command && characters == "-" && state.isPreviewing { state.zoomScale = max(0.1, state.zoomScale / 1.25); return nil }
            if command && characters == "0" && state.isPreviewing { state.zoomMode = "fit"; state.zoomScale = 1; return nil }
            if command { return event }
            switch event.keyCode {
            case 49: state.togglePreview(); return nil
            case 53: if state.isPreviewing { state.isPreviewing = false; return nil }
            case 123: state.moveSelection(-1); return nil
            case 124: state.moveSelection(1); return nil
            default: break
            }
            if characters == "f", let asset = state.selectedAsset, state.scope != "trash" { state.toggleFavorite(asset.id); return nil }
            if characters == "i" { state.showInspector.toggle(); return nil }
            if characters == "p" && state.isPreviewing { state.moviePlaying.toggle(); return nil }
            return event
        }
    }
}
