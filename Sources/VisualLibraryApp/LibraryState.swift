// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import Combine
import CryptoKit
import VisualLibraryCore
import UniformTypeIdentifiers

struct TrashEntry: Codable, Identifiable, Equatable {
    var id: String { asset.id }
    var asset: AssetRecord
    var storedPath: String
    var removedAt: Date
}

@MainActor
final class LibraryState: ObservableObject {
    @Published var root: URL?
    @Published var assets: [AssetRecord] = [] { didSet { visibleCache = nil; contentRevision &+= 1 } }
    @Published var collections: [LibraryCollection] = []
    @Published var trash: [TrashEntry] = [] { didSet { visibleCache = nil; contentRevision &+= 1 } }
    @Published var scope = "all" { didSet { visibleCache = nil } }
    @Published var query = "" { didSet { visibleCache = nil } }
    @Published var typeFilter = "all" { didSet { visibleCache = nil } }
    @Published var sortOrder = "newest" { didSet { visibleCache = nil } }
    @Published var selectedID: String?
    @Published var isPreviewing = false
    @Published var isScanning = false
    @Published var isImporting = false
    @Published var status = "本地素材库"
    @Published var error: String?
    @Published var showInspector = false
    @Published var thumbnailSize: Double = 200
    @Published var backgroundMode = "checker"
    @Published var zoomMode = "fit"
    @Published var zoomScale: CGFloat = 1
    @Published var moviePlaying = true
    @Published var searchRequested = false
    @Published var collectionRequested = false
    @Published var projectFolderRequested = false
    @Published var renamingProject: String?
    @Published var projectFolders: [String] = []
    @Published private(set) var interfaceTypeface = Typography.currentTypeface.rawValue
    @Published var currentPreviewCount = 0

    var pipeline = MediaPipeline()
    private(set) var contentRevision = 0
    private var visibleCache: [AssetRecord]?
    private var database: LibraryDatabase?
    private var watcher: FolderWatcher?
    private var hasSecurityAccess = false
    private var scanTask: Task<Void, Never>?
    private var pendingScan = false
    private var generation = UUID()
    private var cancellables = Set<AnyCancellable>()

    init() {
        thumbnailSize = UserDefaults.standard.object(forKey: "thumbnailSize") as? Double ?? 200
        backgroundMode = UserDefaults.standard.string(forKey: "previewBackground") ?? "checker"
        sortOrder = UserDefaults.standard.string(forKey: "sortOrder") ?? "newest"
        $thumbnailSize.dropFirst().debounce(for: .milliseconds(400), scheduler: RunLoop.main).sink {
            UserDefaults.standard.set($0, forKey: "thumbnailSize")
        }.store(in: &cancellables)
        $backgroundMode.dropFirst().sink { UserDefaults.standard.set($0, forKey: "previewBackground") }.store(in: &cancellables)
        $sortOrder.dropFirst().sink { UserDefaults.standard.set($0, forKey: "sortOrder") }.store(in: &cancellables)
        restoreLibrary()
    }

    var inbox: URL? { root?.appendingPathComponent("收集箱", isDirectory: true) }
    var selectedProjectFolder: String? {
        guard scope.hasPrefix("folder:") else { return nil }
        let name = String(scope.dropFirst(7))
        return projectFolders.contains(name) ? name : nil
    }
    var importDestination: URL? {
        if let name = selectedProjectFolder { return projectFolderURL(name) }
        return inbox
    }
    var importDestinationName: String { selectedProjectFolder ?? "收集箱" }
    func setInterfaceTypeface(_ value: String) {
        guard let face = InterfaceTypeface(rawValue: value), face.rawValue != interfaceTypeface else { return }
        UserDefaults.standard.set(face.rawValue, forKey: "interfaceTypeface")
        interfaceTypeface = face.rawValue
    }
    var title: String {
        if scope == "inbox" { return "收集箱" }
        if scope == "favorite" { return "我的收藏" }
        if scope == "trash" { return "回收站" }
        if scope.hasPrefix("collection:") { return collections.first { "collection:\($0.id)" == scope }?.name ?? "项目图册" }
        if scope.hasPrefix("folder:") { return String(scope.dropFirst(7)) }
        return "全部素材"
    }

    var folders: [String] { projectFolders }

    var visibleAssets: [AssetRecord] {
        if let visibleCache { return visibleCache }
        let source: [AssetRecord]
        if scope == "trash" {
            source = trash.map { entry in
                var asset = entry.asset
                asset.relativePath = entry.storedPath
                return asset
            }
        } else { source = assets }
        let collectionID = scope.hasPrefix("collection:") ? String(scope.dropFirst(11)) : nil
        let folder = scope.hasPrefix("folder:") ? String(scope.dropFirst(7)) : nil
        let result = source.filter { asset in
            (scope != "favorite" || asset.favorite) &&
            (scope != "inbox" || asset.inInbox) &&
            (collectionID == nil || asset.collectionIDs.contains(collectionID!)) &&
            (folder == nil || asset.relativePath.hasPrefix(folder! + "/")) &&
            (typeFilter == "all" || asset.kind.rawValue == typeFilter) &&
            (query.isEmpty || ([asset.filename, asset.note, asset.relativePath] + asset.tags).joined(separator: " ").localizedCaseInsensitiveContains(query))
        }.sorted { a, b in
            if sortOrder == "name" { return a.filename.localizedStandardCompare(b.filename) == .orderedAscending }
            if sortOrder == "oldest" { return a.modifiedAt == b.modifiedAt ? a.id < b.id : a.modifiedAt < b.modifiedAt }
            return a.modifiedAt == b.modifiedAt ? a.id < b.id : a.modifiedAt > b.modifiedAt
        }
        visibleCache = result
        return result
    }

    var selectedAsset: AssetRecord? {
        visibleAssets.first { $0.id == selectedID }
    }

    func chooseLibrary() {
        guard renamingProject == nil else { return }
        guard !isImporting else { error = "正在收集素材，请完成后再切换素材库。"; return }
        let panel = NSOpenPanel()
        panel.title = "选择「\(AppIdentity.displayName)」素材库"
        panel.message = "选择一个本机文件夹。里面的图片会直接浏览，不搬移、不重复复制；自动建立「收集箱」。"
        panel.prompt = "用作素材库"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let home = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        panel.directoryURL = root ?? URL(fileURLWithPath: home).appendingPathComponent("Pictures", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url { openLibrary(url, remember: true) }
    }

    private func restoreLibrary() {
        guard let data = UserDefaults.standard.data(forKey: "libraryBookmark") else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            openLibrary(url, remember: stale)
        } catch { status = "请选择素材库文件夹" }
    }

    func openLibrary(_ url: URL, remember: Bool) {
        guard !isImporting else { error = "正在收集素材，请完成后再切换素材库。"; return }
        let enteringNewLibrary = remember && root?.standardizedFileURL != url.standardizedFileURL
        watcher?.stop(); watcher = nil
        invalidateScan()
        if hasSecurityAccess { root?.stopAccessingSecurityScopedResource() }
        hasSecurityAccess = url.startAccessingSecurityScopedResource()
        do {
            let fm = FileManager.default
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw CocoaError(.fileNoSuchFile) }
            let metadata = url.appendingPathComponent(LibraryLayout.metadataDirectoryName, isDirectory: true)
            try fm.createDirectory(at: metadata, withIntermediateDirectories: true)
            try fm.createDirectory(at: url.appendingPathComponent("收集箱"), withIntermediateDirectories: true)
            let db = try LibraryDatabase(url: metadata.appendingPathComponent("library.sqlite"))
            database = db
            root = url
            projectFolders = try LibraryFolders.list(in: url)
            assets = try db.fetchAssets()
            collections = try db.fetchCollections()
            trash = (try? JSONDecoder().decode([TrashEntry].self, from: Data(contentsOf: metadata.appendingPathComponent("trash.json")))) ?? []
            let digest = SHA256.hash(data: Data(url.path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
            let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("\(AppIdentity.bundleIdentifier)/\(digest)")
            pipeline.clearMemoryCache()
            pipeline = MediaPipeline(cacheDirectory: cache)
            if remember, let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(bookmark, forKey: "libraryBookmark")
            }
            if enteringNewLibrary {
                query = ""; typeFilter = "all"
            }
            scope = enteringNewLibrary ? "all" : (UserDefaults.standard.string(forKey: "lastScope") ?? "all")
            if scope.hasPrefix("collection:"), !collections.contains(where: { "collection:\($0.id)" == scope }) { scope = "all" }
            if scope.hasPrefix("folder:"), !projectFolders.contains(String(scope.dropFirst(7))) { scope = "all" }
            selectedID = enteringNewLibrary ? nil : UserDefaults.standard.string(forKey: "lastSelectedID")
            if enteringNewLibrary {
                UserDefaults.standard.set(scope, forKey: "lastScope")
                UserDefaults.standard.removeObject(forKey: "lastSelectedID")
            }
            isPreviewing = false
            watcher = FolderWatcher(url: url) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
            watcher?.start()
            status = "已打开本地素材库"
            refresh()
        } catch {
            if hasSecurityAccess { url.stopAccessingSecurityScopedResource() }
            hasSecurityAccess = false
            self.error = "无法打开素材库：\(error.localizedDescription)"
            root = nil; database = nil
            assets = []; collections = []; trash = []; projectFolders = []
            selectedID = nil; isPreviewing = false
        }
    }

    /// An old scan must never commit after a library switch or a file move.
    private func invalidateScan() {
        generation = UUID()
        scanTask?.cancel(); scanTask = nil
        isScanning = false; pendingScan = false
    }

    func refresh() {
        guard let root, let db = database else { return }
        refreshProjectFolders()
        if isScanning { pendingScan = true; return }
        isScanning = true
        let snapshot = assets
        let projectNames = Set(projectFolders)
        let token = generation
        scanTask = Task { [weak self] in
            do {
                let result = try await Task.detached(priority: .utility) {
                    try MediaScanner().scan(root: root, existing: snapshot)
                }.value
                guard let self, !Task.isCancelled, self.generation == token else { return }
                let latest = Dictionary(uniqueKeysWithValues: self.assets.map { ($0.id, $0) })
                let trashedIDs = Set(self.trash.map(\.id))
                let merged = result.filter { !trashedIDs.contains($0.id) }.map { record -> AssetRecord in
                    var record = record
                    if let user = latest[record.id] {
                        record.favorite = user.favorite; record.tags = user.tags; record.note = user.note
                        record.collectionIDs = user.collectionIDs; record.inInbox = user.inInbox
                    }
                    if let first = record.relativePath.split(separator: "/").first,
                       projectNames.contains(String(first)) { record.inInbox = false }
                    return record
                }
                let newIDs = Set(merged.map(\.id))
                let removed = self.assets.filter { !newIDs.contains($0.id) }.map(\.id)
                let changes = merged.filter { record in
                    guard let old = latest[record.id] else { return true }
                    return record.relativePath != old.relativePath || record.modifiedAt != old.modifiedAt || record.byteSize != old.byteSize || record.width != old.width || record.height != old.height || record.fileIdentity != old.fileIdentity || record.inInbox != old.inInbox
                }
                if !changes.isEmpty { try db.upsert(changes) }
                if !removed.isEmpty { try db.delete(ids: removed) }
                if !changes.isEmpty || !removed.isEmpty { self.assets = merged }
                self.status = merged.isEmpty ? "收集箱已就绪，等待你的第一张图片" : "\(merged.count) 份素材 · 本地保存"
                self.isScanning = false
                if self.pendingScan { self.pendingScan = false; self.refresh() }
            } catch {
                guard let self, self.generation == token else { return }
                self.isScanning = false
                self.error = "扫描素材失败：\(error.localizedDescription)"
            }
        }
    }

    func setScope(_ value: String) {
        guard scope != value else { return }
        scope = value; isPreviewing = false
        UserDefaults.standard.set(value, forKey: "lastScope")
    }

    func select(_ id: String, preview: Bool = false) {
        let changed = selectedID != id
        selectedID = id
        UserDefaults.standard.set(id, forKey: "lastSelectedID")
        if preview || (isPreviewing && changed) {
            NSApp.keyWindow?.makeFirstResponder(nil)
            isPreviewing = true
            let item = visibleAssets.first { $0.id == id }
            zoomMode = (item?.height ?? 0) > (item?.width ?? Int.max / 4) * 3 ? "width" : "fit"
            zoomScale = 1; moviePlaying = true
        }
    }

    func moveSelection(_ offset: Int) {
        let list = visibleAssets
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == selectedID } ?? (offset > 0 ? -1 : list.count)
        let next = min(list.count - 1, max(0, index + offset))
        select(list[next].id)
        if isPreviewing {
            let item = list[next]
            zoomMode = (item.height ?? 0) > (item.width ?? Int.max / 4) * 3 ? "width" : "fit"
            zoomScale = 1; moviePlaying = true
        }
    }

    func togglePreview() {
        if isPreviewing { isPreviewing = false; pipeline.clearMemoryCache() }
        else if let first = selectedAsset ?? visibleAssets.first { select(first.id, preview: true) }
    }

    func updateAsset(_ id: String, change: (inout AssetRecord) -> Void) {
        guard let index = assets.firstIndex(where: { $0.id == id }), let database else { return }
        var asset = assets[index]; change(&asset)
        do { try database.upsert([asset]); assets[index] = asset }
        catch { self.error = "保存素材信息失败：\(error.localizedDescription)" }
    }

    func toggleFavorite(_ id: String) { updateAsset(id) { $0.favorite.toggle() } }
    func toggleCollection(assetID: String, collectionID: String) {
        updateAsset(assetID) { asset in
            if asset.collectionIDs.contains(collectionID) { asset.collectionIDs.removeAll { $0 == collectionID } }
            else { asset.collectionIDs.append(collectionID); asset.inInbox = false }
        }
    }

    func createCollection(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let database else { return }
        do { collections.append(try database.createCollection(name: clean)) }
        catch { self.error = error.localizedDescription }
    }

    func createProjectFolder(name: String) throws {
        guard let root else { throw CocoaError(.fileNoSuchFile) }
        let created = try LibraryFolders.createProject(named: name, in: root)
        refreshProjectFolders()
        query = ""; typeFilter = "all"; selectedID = nil
        setScope("folder:\(created.lastPathComponent)")
        status = "已创建项目文件夹「\(created.lastPathComponent)」"
    }

    func requestProjectRename(_ name: String) {
        guard !isImporting else { error = "素材收集完成后，就可以重命名项目。"; return }
        guard projectFolderURL(name) != nil else { error = "项目文件夹已移动，请刷新素材库。"; return }
        renamingProject = name
    }

    func renameProject(_ oldName: String, to proposedName: String) throws {
        guard let root, let database, !isImporting else {
            throw NSError(domain: "LibraryProject", code: 1, userInfo: [NSLocalizedDescriptionKey: "请在素材收集完成后重命名项目。"])
        }
        invalidateScan()
        defer { refresh() }
        let oldAssets = assets
        let oldTrash = trash
        let destination = try LibraryFolders.renameProject(named: oldName, to: proposedName, in: root)
        let newName = destination.lastPathComponent
        guard newName != oldName else { return }
        let oldPrefix = oldName + "/"
        let newPrefix = newName + "/"
        func relocated(_ record: AssetRecord) -> AssetRecord {
            var result = record
            if result.relativePath.hasPrefix(oldPrefix) {
                result.relativePath = newPrefix + result.relativePath.dropFirst(oldPrefix.count)
            }
            return result
        }
        let updatedAssets = oldAssets.map(relocated)
        let changed = updatedAssets.filter { $0.relativePath.hasPrefix(newPrefix) }
        let updatedTrash = oldTrash.map { entry -> TrashEntry in
            var entry = entry; entry.asset = relocated(entry.asset); return entry
        }
        do {
            if updatedTrash != oldTrash { try persistTrash(updatedTrash, root: root) }
            try database.upsert(changed)
        } catch {
            let originalError: String
            if let issue = error as? LibraryDatabaseError, case .sqlite(let detail) = issue,
               detail.localizedCaseInsensitiveContains("locked") || detail.localizedCaseInsensitiveContains("busy") {
                originalError = "素材库暂时被其他操作占用，请稍后再试。"
            } else { originalError = error.localizedDescription }
            do {
                _ = try LibraryFolders.renameProject(named: newName, to: oldName, in: root)
                // upsert is transactional and is the final throwing step above;
                // on failure its old rows remain intact. Do not retry a blocked
                // database here and thereby skip restoring the trash manifest.
                try persistTrash(oldTrash, root: root)
            } catch {
                // Keep the records aligned with the directory that actually survived rollback.
                if FileManager.default.fileExists(atPath: destination.path) {
                    assets = updatedAssets; trash = updatedTrash
                    try? database.upsert(changed)
                    try? persistTrash(updatedTrash, root: root)
                }
                throw NSError(domain: "LibraryProject", code: 2, userInfo: [NSLocalizedDescriptionKey: "项目名称保存未完成：\(originalError)\n素材仍保留在素材库中。\(error.localizedDescription)"])
            }
            throw NSError(domain: "LibraryProject", code: 3, userInfo: [NSLocalizedDescriptionKey: "重命名未完成，已恢复原名称：\(originalError)"])
        }
        let rootKey = Data(root.standardizedFileURL.path.utf8).base64EncodedString()
        let oldKey = "galleryPosition.v1.\(rootKey).\(Data("folder:\(oldName)".utf8).base64EncodedString())"
        let newKey = "galleryPosition.v1.\(rootKey).\(Data("folder:\(newName)".utf8).base64EncodedString())"
        if let position = UserDefaults.standard.dictionary(forKey: oldKey) { UserDefaults.standard.set(position, forKey: newKey) }
        assets = updatedAssets
        trash = updatedTrash
        if scope == "folder:\(oldName)" {
            scope = "folder:\(newName)"
            UserDefaults.standard.set(scope, forKey: "lastScope")
        }
        refreshProjectFolders()
        status = "已将「\(oldName)」重命名为「\(newName)」"
    }

    private func refreshProjectFolders() {
        guard let root, let names = try? LibraryFolders.list(in: root) else { return }
        if projectFolders != names { projectFolders = names }
        if scope.hasPrefix("folder:"), !names.contains(String(scope.dropFirst(7))) { setScope("all") }
    }

    private func projectFolderURL(_ name: String) -> URL? {
        guard let root, projectFolders.contains(name) else { return nil }
        let url = root.appendingPathComponent(name, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path == root.resolvingSymlinksInPath().standardizedFileURL.path else { return nil }
        return url
    }

    func openProjectFolder(_ name: String) {
        guard let url = projectFolderURL(name) else { error = "项目文件夹不存在，请刷新素材库。"; return }
        NSWorkspace.shared.open(url)
    }

    func copyProjectFolderPath(_ name: String) {
        guard let url = projectFolderURL(name) else { error = "项目文件夹不存在，请刷新素材库。"; return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        status = "已复制「\(name)」保存路径"
    }

    func deleteCollection(_ collection: LibraryCollection) {
        do {
            try database?.deleteCollection(id: collection.id)
            collections.removeAll { $0.id == collection.id }
            assets = try database?.fetchAssets() ?? assets
            if scope == "collection:\(collection.id)" { setScope("all") }
        } catch { self.error = error.localizedDescription }
    }

    func showInbox() { if let inbox { NSWorkspace.shared.open(inbox) } }
    func copyInboxPath() { guard let inbox else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(inbox.path, forType: .string); status = "已复制收集箱路径" }
    func reveal(_ asset: AssetRecord) { guard let root else { return }; NSWorkspace.shared.activateFileViewerSelecting([asset.fileURL(in: root)]) }
    func openExternally(_ asset: AssetRecord) { guard let root else { return }; NSWorkspace.shared.open(asset.fileURL(in: root)) }
    func copyFile(_ asset: AssetRecord) {
        guard let root else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([asset.fileURL(in: root) as NSURL])
        status = "已复制原文件"
    }

    func chooseImport() {
        guard root != nil else { chooseLibrary(); return }
        let destination = importDestination
        let panel = NSOpenPanel(); panel.title = "收集素材"; panel.prompt = "收集"
        panel.message = "复制到「\(importDestinationName)」，保留来源文件；同名文件会自动编号。"
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { importURLs(panel.urls, into: destination) }
    }

    func importURLs(_ urls: [URL], into requestedDestination: URL? = nil) {
        guard let target = requestedDestination ?? importDestination, let root, !isImporting else { return }
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let canonicalTarget = target.standardizedFileURL.resolvingSymlinksInPath()
        guard canonicalTarget.path.hasPrefix(canonicalRoot.path + "/"),
              !canonicalTarget.path.hasPrefix(canonicalRoot.appendingPathComponent(LibraryLayout.metadataDirectoryName).path + "/"),
              canonicalTarget.lastPathComponent != LibraryLayout.metadataDirectoryName else { error = "保存位置不在当前素材库内。"; return }
        isImporting = true; status = "正在收集素材…"
        Task {
            let failures = await Task.detached(priority: .utility) {
                var failures: [String] = []
                for source in urls {
                    let access = source.startAccessingSecurityScopedResource()
                    defer { if access { source.stopAccessingSecurityScopedResource() } }
                    do {
                        let canonicalSource = source.standardizedFileURL.resolvingSymlinksInPath()
                        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
                        let canonicalInbox = target.standardizedFileURL.resolvingSymlinksInPath()
                        let sourceValues = try canonicalSource.resourceValues(forKeys: [.isDirectoryKey])
                        // A folder must not be copied into its own descendant, including importing
                        // the whole library, its inbox, or an ancestor containing the library.
                        let sourcePrefix = canonicalSource.path.hasSuffix("/") ? canonicalSource.path : canonicalSource.path + "/"
                        if sourceValues.isDirectory == true &&
                            (canonicalInbox.path == canonicalSource.path || canonicalInbox.path.hasPrefix(sourcePrefix)) {
                            failures.append("\(source.lastPathComponent)：不能把素材库、收集箱或它们的上级文件夹导入自身。请选择库外的素材文件夹。")
                            continue
                        }
                        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
                        if canonicalSource.path.hasPrefix(rootPrefix) { continue }
                        let destination = Self.uniqueDestination(in: target, filename: source.lastPathComponent)
                        let temporary = target.appendingPathComponent(".import-\(UUID().uuidString).partial")
                        defer { try? FileManager.default.removeItem(at: temporary) }
                        try FileManager.default.copyItem(at: source, to: temporary)
                        try FileManager.default.moveItem(at: temporary, to: destination)
                    } catch { failures.append("\(source.lastPathComponent)：\(error.localizedDescription)") }
                }
                return failures
            }.value
            self.isImporting = false
            if !failures.isEmpty { self.error = failures.joined(separator: "\n") }
            self.refresh()
        }
    }

    nonisolated static func uniqueDestination(in directory: URL, filename: String) -> URL {
        let original = directory.appendingPathComponent(filename)
        var result = original, number = 2
        while FileManager.default.fileExists(atPath: result.path) {
            let ext = original.pathExtension
            let base = original.deletingPathExtension().lastPathComponent
            result = directory.appendingPathComponent("\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)")); number += 1
        }
        return result
    }

    func pasteFromClipboard() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { text.paste(nil); return }
        guard let target = importDestination else { chooseLibrary(); return }
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { importURLs(urls); return }
        let data: Data?
        if let png = board.data(forType: .png) { data = png }
        else if let tiff = board.data(forType: .tiff), let bitmap = NSBitmapImageRep(data: tiff) { data = bitmap.representation(using: .png, properties: [:]) }
        else { data = nil }
        guard let data else { status = "剪贴板中没有图片或文件"; return }
        do {
            let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
            let path = Self.uniqueDestination(in: target, filename: "截图-\(formatter.string(from: Date())).png")
            try data.write(to: path, options: .atomic); refresh()
        } catch { self.error = "粘贴失败：\(error.localizedDescription)" }
    }

    func moveToTrash(_ asset: AssetRecord) {
        guard let root, let database, scope != "trash", !trash.contains(where: { $0.id == asset.id }) else { return }
        invalidateScan()
        let fm = FileManager.default
        let original = asset.fileURL(in: root)
        let relative = "\(LibraryLayout.metadataDirectoryName)/Trash/\(asset.id)/\(asset.filename)"
        let destination = root.appendingPathComponent(relative)
        let oldTrash = trash
        let entry = TrashEntry(asset: asset, storedPath: relative, removedAt: Date())
        var fileMoved = false
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: original, to: destination)
            fileMoved = true
            // Commit the manifest before removing the DB row, so the moved original has a
            // recovery record throughout the rest of the operation.
            try persistTrash(oldTrash + [entry], root: root)
            try database.delete(ids: [asset.id])
            trash = oldTrash + [entry]
            assets.removeAll { $0.id == asset.id }
            isPreviewing = false
            status = "已移入回收站，可随时恢复"
        } catch {
            let failure = error.localizedDescription
            var rollbackErrors: [String] = []
            var restored = !fileMoved
            if fileMoved {
                do {
                    try fm.moveItem(at: destination, to: original)
                    restored = true
                } catch { rollbackErrors.append("原件仍保存在：\(destination.path)") }
            }
            if restored {
                do { try database.upsert([asset]) } catch { rollbackErrors.append("索引回滚失败：\(error.localizedDescription)") }
                do { try persistTrash(oldTrash, root: root) } catch { rollbackErrors.append("回收站记录回滚失败：\(error.localizedDescription)") }
                trash = oldTrash
            } else {
                // Never hide a moved original from the UI when rollback itself fails.
                trash = oldTrash + [entry]
                try? persistTrash(trash, root: root)
                try? database.delete(ids: [asset.id])
                assets.removeAll { $0.id == asset.id }
            }
            let recovery = !fileMoved ? "文件移动未完成，应用未删除任何原件。" : restored ? "原件已回到原位置。" : "原件未删除，可从回收站或上述路径取回。"
            self.error = (["移入回收站失败：\(failure)", recovery] + rollbackErrors).joined(separator: "\n")
        }
        refresh()
    }

    func restoreTrash(_ id: String) {
        guard let root, let database, let entry = trash.first(where: { $0.id == id }) else { return }
        invalidateScan()
        let fm = FileManager.default
        let stored = root.appendingPathComponent(entry.storedPath)
        let old = entry.asset.fileURL(in: root)
        let destination = Self.uniqueDestination(in: old.deletingLastPathComponent(), filename: old.lastPathComponent)
        let oldTrash = trash
        var record = entry.asset
        record.relativePath = String(destination.path.dropFirst(root.path.count + 1))
        record.filename = destination.lastPathComponent
        var fileMoved = false
        do {
            try fm.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: stored, to: destination)
            fileMoved = true
            try database.upsert([record])
            try persistTrash(oldTrash.filter { $0.id != id }, root: root)
            assets.removeAll { $0.id == record.id }; assets.append(record)
            trash = oldTrash.filter { $0.id != id }
            isPreviewing = false; status = "素材已恢复"
        } catch {
            let failure = error.localizedDescription
            var rollbackErrors: [String] = []
            var returnedToTrash = !fileMoved
            if fileMoved {
                do {
                    try fm.moveItem(at: destination, to: stored)
                    returnedToTrash = true
                } catch { rollbackErrors.append("原件已经位于：\(destination.path)") }
            }
            if returnedToTrash {
                do { try database.delete(ids: [record.id]) } catch { rollbackErrors.append("索引回滚失败：\(error.localizedDescription)") }
                do { try persistTrash(oldTrash, root: root) } catch { rollbackErrors.append("回收站记录回滚失败：\(error.localizedDescription)") }
                assets.removeAll { $0.id == record.id }
                trash = oldTrash
            } else {
                // The original is now back in the visible tree even if metadata failed.
                try? database.upsert([record])
                assets.removeAll { $0.id == record.id }; assets.append(record)
                trash = oldTrash.filter { $0.id != id }
                try? persistTrash(trash, root: root)
            }
            let recovery = !fileMoved ? "文件移动未完成，回收站记录已保留。请检查原件是否仍在回收站目录。" : returnedToTrash ? "原件仍保留在回收站。" : "原件未删除，可在上述位置找到。"
            self.error = (["恢复失败：\(failure)", recovery] + rollbackErrors).joined(separator: "\n")
        }
        refresh()
    }

    private func persistTrash(_ entries: [TrashEntry], root: URL) throws {
        try JSONEncoder().encode(entries).write(to: root.appendingPathComponent("\(LibraryLayout.metadataDirectoryName)/trash.json"), options: .atomic)
    }

    func clearCache() { pipeline.clearCache(); status = "预览缓存已清理，浏览时会自动重建"; objectWillChange.send() }
}
