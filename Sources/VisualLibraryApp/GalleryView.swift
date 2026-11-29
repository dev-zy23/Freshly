// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI
import VisualLibraryCore

struct GalleryView: NSViewRepresentable {
    // ContentView observes the state and supplies the matching filtered snapshot. Observing it
    // again here can deliver new filter flags with the parent's previous records snapshot.
    var state: LibraryState
    var records: [AssetRecord]
    // Pass an immutable rendering key from the parent so selection and sizing
    // also trigger updates while the record array retains its shared storage.
    private var updateKey: String

    init(state: LibraryState, records: [AssetRecord]) {
        self.state = state
        self.records = records
        updateKey = "\(state.contentRevision)|\(state.scope)|\(state.query)|\(state.typeFilter)|\(state.sortOrder)|\(state.selectedID ?? "")|\(state.thumbnailSize)|\(state.interfaceTypeface)"
    }

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = AppTheme.nsCanvas
        let collection = AssetCollectionView()
        collection.backgroundColors = [AppTheme.nsCanvas]
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        let layout = AdaptiveGalleryLayout()
        layout.minimumInteritemSpacing = 18
        layout.minimumLineSpacing = 22
        layout.sectionInset = NSEdgeInsets(top: 20, left: 22, bottom: 24, right: 22)
        collection.collectionViewLayout = layout
        collection.register(GalleryItem.self, forItemWithIdentifier: NSUserInterfaceItemIdentifier("Asset"))
        collection.dataSource = context.coordinator
        collection.delegate = context.coordinator
        collection.menuProvider = { [weak coordinator = context.coordinator] point in coordinator?.menu(at: point) }
        scroll.documentView = collection
        context.coordinator.collection = collection
        context.coordinator.attach(to: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.state = state
        let signature = "\(state.root?.path ?? "")|\(state.contentRevision)|\(state.scope)|\(state.query)|\(state.typeFilter)|\(state.sortOrder)|\(state.interfaceTypeface)"
        let scopeChanged = coordinator.preparePosition(root: state.root, scope: state.scope)
        // Array equality has a shared-storage fast path, and also catches the subsequent update
        // where records change after an earlier signature-only update. Never key reloads solely
        // from state flags: the collection's actual data source must match the rendered snapshot.
        let recordsChanged = coordinator.records != records
        coordinator.records = records
        if let layout = coordinator.collection?.collectionViewLayout as? AdaptiveGalleryLayout {
            layout.preferredWidth = CGFloat(state.thumbnailSize)
            if recordsChanged {
                let sample = records.prefix(100)
                let portraits = sample.filter { asset in
                    guard let width = asset.width, let height = asset.height, width > 0 else { return false }
                    return Double(height) > Double(width) * 1.35
                }.count
                layout.imageHeightRatio = !sample.isEmpty && Double(portraits) / Double(sample.count) >= 0.6 ? 1.3 : 0.9
            }
        }
        if coordinator.signature != signature || recordsChanged {
            coordinator.signature = signature
            coordinator.collection?.reloadData()
        }
        if let selectedID = state.selectedID, let index = records.firstIndex(where: { $0.id == selectedID }) {
            coordinator.suppressSelection = true
            coordinator.collection?.selectionIndexPaths = [IndexPath(item: index, section: 0)]
            coordinator.suppressSelection = false
        }
        if scopeChanged || coordinator.needsPositionRestore { coordinator.restorePositionAfterLayout() }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        var state: LibraryState
        weak var collection: NSCollectionView?
        var records: [AssetRecord] = []
        var signature = ""
        var scope = ""
        var positions: [String: NSPoint] = [:]
        var suppressSelection = false
        private weak var scroll: NSScrollView?
        private var boundsObserver: NSObjectProtocol?
        private var positionKey: String?
        private var saveWorkItem: DispatchWorkItem?
        private var restoreTask: Task<Void, Never>?
        private var restoreToken = UUID()
        private var restorePoint: NSPoint = .zero
        private var hasRestoredPosition = false
        private(set) var needsPositionRestore = false
        init(state: LibraryState) { self.state = state }

        func attach(to scroll: NSScrollView) {
            self.scroll = scroll
            scroll.contentView.postsBoundsChangedNotifications = true
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scroll.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.boundsDidChange() }
            }
        }

        /// Save the outgoing viewport before changing records or reloading the layout.
        func preparePosition(root: URL?, scope: String) -> Bool {
            let nextKey = root.map {
                let rootPart = Data($0.standardizedFileURL.path.utf8).base64EncodedString()
                let scopePart = Data(scope.utf8).base64EncodedString()
                return "galleryPosition.v1.\(rootPart).\(scopePart)"
            }
            guard nextKey != positionKey else { return false }
            saveWorkItem?.cancel()
            saveWorkItem = nil
            savePositionImmediately()
            restoreTask?.cancel()
            restoreTask = nil
            restoreToken = UUID()
            positionKey = nextKey
            self.scope = scope
            hasRestoredPosition = false
            needsPositionRestore = nextKey != nil
            if let nextKey {
                if let remembered = positions[nextKey] {
                    restorePoint = remembered
                } else if let saved = UserDefaults.standard.dictionary(forKey: nextKey),
                          let x = saved["x"] as? Double, let y = saved["y"] as? Double,
                          x.isFinite, y.isFinite {
                    restorePoint = NSPoint(x: max(0, x), y: max(0, y))
                    positions[nextKey] = restorePoint
                } else {
                    restorePoint = .zero
                }
            } else {
                restorePoint = .zero
            }
            return true
        }

        func restorePositionAfterLayout() {
            guard needsPositionRestore, restoreTask == nil, let scroll else { return }
            let token = restoreToken
            restoreTask = Task { @MainActor [weak self, weak scroll] in
                // NSCollectionView can report a zero document size during its first
                // SwiftUI update. Wait for a usable viewport rather than saving zero.
                for attempt in 0..<16 {
                    if attempt > 0 {
                        do { try await Task.sleep(nanoseconds: 40_000_000) }
                        catch { return }
                    } else {
                        await Task.yield()
                    }
                    guard !Task.isCancelled, let self, let scroll,
                          self.restoreToken == token, self.needsPositionRestore else { return }
                    scroll.layoutSubtreeIfNeeded()
                    self.collection?.layoutSubtreeIfNeeded()
                    let viewport = scroll.contentView.bounds.size
                    let document = scroll.documentView?.bounds.size ?? .zero
                    let expected = self.collection?.collectionViewLayout?.collectionViewContentSize ?? .zero
                    guard scroll.window != nil, viewport.width > 0, viewport.height > 0,
                          document.width > 0, document.height > 0,
                          expected.height > 0, document.height + 1 >= expected.height else { continue }
                    // Empty initial scans must not replace a saved viewport. The next
                    // content update will retry once records arrive.
                    guard !self.records.isEmpty else { continue }
                    let requested = NSRect(origin: self.restorePoint, size: viewport)
                    let constrained = scroll.contentView.constrainBoundsRect(requested)
                    scroll.contentView.scroll(to: constrained.origin)
                    scroll.reflectScrolledClipView(scroll.contentView)
                    self.hasRestoredPosition = true
                    self.needsPositionRestore = false
                    self.restoreTask = nil
                    return
                }
                guard let self, self.restoreToken == token else { return }
                self.restoreTask = nil
            }
        }

        private func boundsDidChange() {
            if needsPositionRestore {
                if restoreTask == nil { restorePositionAfterLayout() }
                return
            }
            guard let positionKey, hasRestoredPosition, let scroll else { return }
            let point = scroll.contentView.bounds.origin
            guard point.x.isFinite, point.y.isFinite else { return }
            positions[positionKey] = point
            saveWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.positionKey == positionKey else { return }
                    self.savePositionImmediately()
                    self.saveWorkItem = nil
                }
            }
            saveWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        }

        private func savePositionImmediately() {
            guard hasRestoredPosition, !needsPositionRestore,
                  let positionKey, let scroll else { return }
            let point = scroll.contentView.bounds.origin
            guard point.x.isFinite, point.y.isFinite else { return }
            positions[positionKey] = point
            UserDefaults.standard.set(["x": Double(point.x), "y": Double(point.y)], forKey: positionKey)
        }

        func detach() {
            saveWorkItem?.cancel()
            saveWorkItem = nil
            savePositionImmediately()
            restoreTask?.cancel()
            restoreTask = nil
            restoreToken = UUID()
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
            boundsObserver = nil
            scroll = nil
            collection = nil
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { records.count }
        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier("Asset"), for: indexPath) as! GalleryItem
            let asset = records[indexPath.item]
            item.configure(asset, root: state.root, pipeline: state.pipeline, onFavorite: { [weak self] in self?.state.toggleFavorite(asset.id) }, onOpen: { [weak self] in self?.state.select(asset.id, preview: true) })
            return item
        }
        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
            guard !suppressSelection, let path = indexPaths.first, records.indices.contains(path.item) else { return }
            state.select(records[path.item].id)
        }
        func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) { (item as? GalleryItem)?.cancelLoad() }
        func menu(at point: NSPoint) -> NSMenu? {
            guard let collection, let index = collection.indexPathForItem(at: point)?.item, records.indices.contains(index) else { return nil }
            let asset = records[index]
            let menu = NSMenu()
            func action(_ title: String, symbol: String? = nil, _ handler: @escaping () -> Void) {
                let item = ClosureMenuItem(title: title, handler: handler)
                if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
                menu.addItem(item)
            }
            action("打开大图", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in self?.state.select(asset.id, preview: true) }
            if state.scope == "trash" {
                action("恢复素材", symbol: "arrow.uturn.backward") { [weak self] in self?.state.restoreTrash(asset.id) }
            } else {
                action(asset.favorite ? "取消收藏" : "收藏", symbol: "heart") { [weak self] in self?.state.toggleFavorite(asset.id) }
                action("复制原文件", symbol: "doc.on.doc") { [weak self] in self?.state.copyFile(asset) }
                action("在 Finder 中显示", symbol: "folder") { [weak self] in self?.state.reveal(asset) }
                if !state.collections.isEmpty {
                    let entry = NSMenuItem(title: "加入项目图册", action: nil, keyEquivalent: "")
                    let submenu = NSMenu()
                    for group in state.collections {
                        let item = ClosureMenuItem(title: group.name) { [weak self] in self?.state.toggleCollection(assetID: asset.id, collectionID: group.id) }
                        item.state = asset.collectionIDs.contains(group.id) ? .on : .off
                        submenu.addItem(item)
                    }
                    entry.submenu = submenu; menu.addItem(entry)
                }
                if asset.inInbox { action("标记为已整理", symbol: "checkmark") { [weak self] in self?.state.updateAsset(asset.id) { $0.inInbox = false } } }
                menu.addItem(.separator())
                action("移入回收站", symbol: "trash") { [weak self] in self?.state.moveToTrash(asset) }
            }
            return menu
        }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(performHandler), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func performHandler() { handler() }
}

final class AssetCollectionView: NSCollectionView {
    var menuProvider: ((NSPoint) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(convert(event.locationInWindow, from: nil)) }
}

final class AdaptiveGalleryLayout: NSCollectionViewFlowLayout {
    var preferredWidth: CGFloat = 200 { didSet { if oldValue != preferredWidth { invalidateLayout() } } }
    var imageHeightRatio: CGFloat = 0.9 { didSet { if oldValue != imageHeightRatio { invalidateLayout() } } }
    override func prepare() {
        if let collectionView {
            let available = max(160, collectionView.bounds.width - sectionInset.left - sectionInset.right)
            let columns = max(1, Int((available + minimumInteritemSpacing) / (preferredWidth + minimumInteritemSpacing)))
            let width = max(140, floor((available - CGFloat(columns - 1) * minimumInteritemSpacing) / CGFloat(columns)))
            // Reserve a stable two-line filename area without shrinking the image itself.
            let size = NSSize(width: width, height: width * imageHeightRatio + 76)
            if itemSize != size { itemSize = size }
        }
        super.prepare()
    }
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != collectionView?.bounds.width || super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }
}

@MainActor final class GalleryItem: NSCollectionViewItem, NSGestureRecognizerDelegate {
    private var imageViewAsset = NSImageView()
    private var nameLabel = NSTextField(labelWithString: "")
    private var detailLabel = NSTextField(labelWithString: "")
    private var favorite = NSButton()
    private var imageBox = NSView()
    private var loadTask: Task<Void, Never>?
    private var assetID: String?
    private var favoriteHandler: (() -> Void)?
    private var activationHandler: (() -> Void)?
    private var nameHeight: NSLayoutConstraint?
    private var isHovered = false
    private var isFavorite = false

    override func loadView() {
        let container = AssetCellView()
        container.openHandler = { [weak self] in self?.activationHandler?() }
        container.hoverHandler = { [weak self] hovered in
            self?.isHovered = hovered
            self?.updateSelection()
        }
        view = container
        view.wantsLayer = true
        let click = NSClickGestureRecognizer(target: self, action: #selector(openAsset))
        click.numberOfClicksRequired = 1
        click.delegate = self
        view.addGestureRecognizer(click)
        imageBox.wantsLayer = true
        imageBox.layer?.backgroundColor = AppTheme.nsCanvas.cgColor
        imageBox.layer?.cornerRadius = 10
        imageBox.layer?.borderWidth = 1
        imageBox.layer?.borderColor = AppTheme.nsBorder.cgColor
        imageBox.layer?.shadowColor = NSColor.black.cgColor
        imageBox.layer?.shadowOpacity = 0.035
        imageBox.layer?.shadowRadius = 5
        imageBox.layer?.shadowOffset = NSSize(width: 0, height: -1)
        imageBox.layer?.masksToBounds = false
        imageViewAsset.imageScaling = .scaleProportionallyUpOrDown
        imageViewAsset.translatesAutoresizingMaskIntoConstraints = false
        imageBox.addSubview(imageViewAsset)
        imageBox.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(imageBox)
        nameLabel.font = Typography.nsFont(13)
        nameLabel.textColor = NSColor(AppTheme.text)
        nameLabel.usesSingleLineMode = false
        nameLabel.maximumNumberOfLines = 2
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.cell?.truncatesLastVisibleLine = true
        nameLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        detailLabel.font = Typography.nsFont(12)
        detailLabel.textColor = NSColor(AppTheme.secondary)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nameLabel); view.addSubview(detailLabel)
        favorite.bezelStyle = .inline
        favorite.isBordered = false
        favorite.wantsLayer = true
        favorite.layer?.backgroundColor = AppTheme.nsCanvas.withAlphaComponent(0.94).cgColor
        favorite.layer?.cornerRadius = 7
        favorite.target = self; favorite.action = #selector(toggleFavorite)
        favorite.translatesAutoresizingMaskIntoConstraints = false
        imageBox.addSubview(favorite)
        let nameHeight = nameLabel.heightAnchor.constraint(equalToConstant: 18)
        self.nameHeight = nameHeight
        NSLayoutConstraint.activate([
            imageBox.topAnchor.constraint(equalTo: view.topAnchor, constant: 3),
            imageBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            imageBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            imageBox.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -72),
            imageViewAsset.topAnchor.constraint(equalTo: imageBox.topAnchor, constant: 7),
            imageViewAsset.bottomAnchor.constraint(equalTo: imageBox.bottomAnchor, constant: -7),
            imageViewAsset.leadingAnchor.constraint(equalTo: imageBox.leadingAnchor, constant: 7),
            imageViewAsset.trailingAnchor.constraint(equalTo: imageBox.trailingAnchor, constant: -7),
            nameLabel.topAnchor.constraint(equalTo: imageBox.bottomAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            nameHeight,
            detailLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            detailLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            favorite.topAnchor.constraint(equalTo: imageBox.topAnchor, constant: 6),
            favorite.trailingAnchor.constraint(equalTo: imageBox.trailingAnchor, constant: -6),
            favorite.widthAnchor.constraint(equalToConstant: 25), favorite.heightAnchor.constraint(equalToConstant: 25)
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateNameHeight()
        imageBox.layer?.shadowPath = CGPath(roundedRect: imageBox.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
    }

    private func updateNameHeight() {
        guard nameLabel.bounds.width > 0, let cell = nameLabel.cell else { return }
        // Keep the collection's fixed cell size, while placing metadata directly
        // below the actual one- or two-line title rather than a vacant second line.
        let measured = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: nameLabel.bounds.width, height: 1000)).height
        let height = min(38, max(16, ceil(measured)))
        if nameHeight?.constant != height { nameHeight?.constant = height }
    }

    override var isSelected: Bool { didSet { updateSelection() } }
    private func updateSelection() {
        imageBox.layer?.borderWidth = isSelected ? 1.5 : 1
        imageBox.layer?.borderColor = (isSelected ? AppTheme.nsAccent : isHovered ? AppTheme.nsAccent.withAlphaComponent(0.25) : AppTheme.nsBorder).cgColor
        imageBox.layer?.backgroundColor = (isHovered ? AppTheme.nsSubtle : AppTheme.nsCanvas).cgColor
        imageBox.layer?.shadowOpacity = isSelected ? 0.075 : isHovered ? 0.06 : 0.035
        favorite.isHidden = !isFavorite && !isHovered
    }

    func configure(_ asset: AssetRecord, root: URL?, pipeline: MediaPipeline, onFavorite: @escaping () -> Void, onOpen: @escaping () -> Void) {
        loadTask?.cancel(); assetID = asset.id
        favoriteHandler = onFavorite
        activationHandler = onOpen
        view.setAccessibilityLabel("查看大图：\(asset.filename)")
        nameLabel.font = Typography.nsFont(13)
        detailLabel.font = Typography.nsFont(12)
        nameLabel.stringValue = asset.filename
        nameLabel.toolTip = asset.filename
        updateNameHeight()
        let size = asset.width.flatMap { w in asset.height.map { "\(w) × \($0)" } } ?? ByteCountFormatter.string(fromByteCount: asset.byteSize, countStyle: .file)
        detailLabel.stringValue = "\((asset.filename as NSString).pathExtension.uppercased()) · \(size)"
        favorite.image = NSImage(systemSymbolName: asset.favorite ? "heart.fill" : "heart", accessibilityDescription: asset.favorite ? "取消收藏" : "收藏")
        favorite.contentTintColor = asset.favorite ? AppTheme.nsAccent : NSColor(AppTheme.secondary)
        favorite.toolTip = asset.favorite ? "取消收藏" : "收藏"
        isFavorite = asset.favorite
        imageViewAsset.image = NSImage(systemSymbolName: asset.kind == .video ? "play.rectangle" : "photo", accessibilityDescription: nil)
        imageViewAsset.contentTintColor = AppTheme.nsAccent.withAlphaComponent(0.48)
        updateSelection()
        guard let root else { return }
        loadTask = Task { [weak self] in
            let image = await pipeline.thumbnail(for: asset, root: root, pixelSize: 640)
            guard !Task.isCancelled, let self, self.assetID == asset.id else { return }
            self.imageViewAsset.contentTintColor = nil
            self.imageViewAsset.image = image
        }
    }
    @objc private func toggleFavorite() { favoriteHandler?() }
    @objc private func openAsset() { activationHandler?() }
    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        favorite.isHidden || !favorite.frame.contains(imageBox.convert(event.locationInWindow, from: nil))
    }
    func cancelLoad() { loadTask?.cancel() }
    override func prepareForReuse() { super.prepareForReuse(); loadTask?.cancel(); assetID = nil; imageViewAsset.image = nil; favoriteHandler = nil; activationHandler = nil; isHovered = false; isFavorite = false; favorite.isHidden = true }
    deinit { loadTask?.cancel() }
}

final class AssetCellView: NSView {
    var openHandler: (() -> Void)?
    var hoverHandler: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
        // Collection items are initially laid out at a shared origin. Inferring
        // hover from that provisional frame would highlight every new card.
        hoverHandler?(false)
    }

    override func mouseEntered(with event: NSEvent) { hoverHandler?(true) }
    override func mouseExited(with event: NSEvent) { hoverHandler?(false) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { openHandler?(); return true }
}
