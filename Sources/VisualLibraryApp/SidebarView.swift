// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import VisualLibraryCore
import SwiftUI

struct SidebarView: View {
    @ObservedObject var state: LibraryState

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
            SidebarNavigationOutline(state: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 8)
            libraryFooter
        }
        .frame(minWidth: 204, idealWidth: 224)
        .background(AppTheme.sidebar)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 38, height: 40)
                .background(AppTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(AppIdentity.displayName).font(Typography.font(20, weight: .medium)).foregroundStyle(AppTheme.text)
                Text("本地视觉素材库").font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 23)
        .padding(.bottom, 26)
    }

    private var libraryFooter: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.root?.lastPathComponent ?? "尚未选择素材库")
                        .font(Typography.font(13, weight: .medium))
                        .foregroundStyle(AppTheme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(state.root == nil ? "选择本机文件夹开始收集" : "本机文件夹 · 原件保存")
                        .font(Typography.font(11))
                        .foregroundStyle(AppTheme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .help(state.root?.path ?? "请选择一个本机文件夹作为素材库")
            if state.root != nil {
                HStack(spacing: 7) {
                    Button { state.showInbox() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "folder.badge.plus").foregroundStyle(AppTheme.accent)
                            Text("打开收集箱").foregroundStyle(AppTheme.text)
                        }
                        .font(Typography.font(12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 33)
                        .background(AppTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.border))
                    }
                    .buttonStyle(.plain)
                    .help("暂未分类的图片、动图、视频和音乐，可以先保存到这里")
                    .accessibilityLabel("打开收集箱")
                    Button { state.copyInboxPath() } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.secondary)
                            .frame(width: 33, height: 33)
                            .background(AppTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.border))
                    }
                    .buttonStyle(.plain)
                    .help("复制收集箱路径")
                    .accessibilityLabel("复制收集箱路径")
                }
            } else {
                Button { state.chooseLibrary() } label: {
                    Label("选择素材库…", systemImage: "folder")
                        .font(Typography.font(13))
                        .foregroundStyle(AppTheme.accent)
                        .frame(maxWidth: .infinity, minHeight: 33)
                        .background(AppTheme.canvas, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.border))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(AppTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.border.opacity(0.8)))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}

/// The navigation list is one native outline, so AppKit can route a drop directly
/// to a real row without SwiftUI hit-test interception or cached drag identities.
private struct SidebarNavigationOutline: NSViewRepresentable {
    var state: LibraryState
    // SwiftUI must see an immutable value change, not just the same observable
    // object reference, after a background scan fills the initially empty list.
    private let updateKey: String
    init(state: LibraryState) {
        self.state = state
        updateKey = "\(state.root?.path ?? "")|\(state.contentRevision)|\(state.scope)|\(state.projectFolderEntries.map(\.relativePath).joined(separator: "\u{1f}"))|\(state.interfaceTypeface)"
    }
    func makeCoordinator() -> Coordinator { Coordinator(state: state) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(AppTheme.sidebar)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let outline = SidebarOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("navigation"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.autoresizingMask = [.width]
        outline.backgroundColor = NSColor(AppTheme.sidebar)
        outline.intercellSpacing = NSSize(width: 0, height: 3)
        outline.indentationPerLevel = 12
        outline.rowHeight = 36
        outline.allowsMultipleSelection = false
        outline.selectionHighlightStyle = .regular
        outline.focusRingType = .none
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.registerForDraggedTypes([LibraryDragPayload.pasteboardType])
        outline.menuProvider = { [weak coordinator = context.coordinator] point in coordinator?.menu(at: point) }
        scroll.documentView = outline
        context.coordinator.outline = outline
        context.coordinator.update(state)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(state) }

    @MainActor final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var state: LibraryState
        weak var outline: NSOutlineView?
        private var roots: [SidebarNode] = []
        private var nodes: [String: SidebarNode] = [:]
        private var signature = ""
        private var suppressSelection = false
        init(state: LibraryState) { self.state = state }

        func update(_ state: LibraryState) {
            self.state = state
            guard let outline else { return }
            let counts = SidebarAssetCounts(assets: state.assets)
            let nextSignature = "\(state.root?.path ?? "")|\(state.projectFolderEntries.map(\.relativePath).joined(separator: "\u{1f}"))|\(counts.total)|\(counts.inbox)|\(counts.favorites)|\(state.trash.count)|\(counts.folders.sorted { $0.key < $1.key })|\(state.interfaceTypeface)"
            if signature != nextSignature {
                let expanded = Set(nodes.values.filter { outline.isItemExpanded($0) }.map(\.id))
                let wasEmpty = roots.isEmpty
                signature = nextSignature
                rebuild(counts: counts)
                suppressSelection = true
                outline.reloadData()
                for id in expanded { if let node = nodes[id] { outline.expandItem(node) } }
                if wasEmpty, let section = nodes["section:portfolios"] { outline.expandItem(section) }
                suppressSelection = false
            }
            if let node = nodes[state.scope] {
                var parent = node.parent
                while let current = parent { outline.expandItem(current); parent = current.parent }
                let row = outline.row(forItem: node)
                if row >= 0, outline.selectedRow != row {
                    suppressSelection = true
                    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    suppressSelection = false
                }
            }
            for row in 0..<outline.numberOfRows {
                guard let node = outline.item(atRow: row) as? SidebarNode,
                      let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarNativeCell else { continue }
                cell.configure(node, selected: node.id == state.scope, create: { [weak self] in self?.state.createProject(parentPath: nil) })
            }
        }

        private func rebuild(counts: SidebarAssetCounts) {
            nodes = [:]
            func node(_ id: String, _ title: String, _ symbol: String, _ count: Int, section: Bool = false) -> SidebarNode {
                let value = SidebarNode(id: id, title: title, symbol: symbol, count: count, section: section)
                nodes[id] = value
                return value
            }
            let all = node("all", "全部素材", "square.grid.2x2", counts.total)
            let inbox = node("inbox", "收集箱", "tray", counts.inbox)
            let favorite = node("favorite", "我的收藏", "heart", counts.favorites)
            let section = node("section:portfolios", "作品集", "", 0, section: true)
            for entry in state.projectFolderEntries {
                let folder = node("folder:\(entry.relativePath)", entry.name, "folder", counts.folders[entry.relativePath, default: 0])
                let parent = entry.parentPath.flatMap { nodes["folder:\($0)"] } ?? section
                folder.parent = parent
                parent.children.append(folder)
            }
            let trash = node("trash", "回收站", "trash", state.trash.count)
            roots = [all, inbox, favorite, section, trash]
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            (item as? SidebarNode)?.children.count ?? roots.count
        }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let node = item as? SidebarNode { return node.children[index] }
            return roots[index]
        }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            !(item as! SidebarNode).children.isEmpty
        }
        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as! SidebarNode).section }
        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { !(item as! SidebarNode).section }
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat { (item as! SidebarNode).section ? 42 : 36 }
        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            let node = item as! SidebarNode
            let identifier = NSUserInterfaceItemIdentifier("sidebar-cell")
            let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? SidebarNativeCell ?? SidebarNativeCell()
            cell.identifier = identifier
            cell.configure(node, selected: node.id == state.scope, create: { [weak self] in self?.state.createProject(parentPath: nil) })
            return cell
        }
        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { SidebarNativeRow() }
        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !suppressSelection, let outline, outline.selectedRow >= 0,
                  let node = outline.item(atRow: outline.selectedRow) as? SidebarNode, !node.section else { return }
            state.setScope(node.id)
        }
        private func acceptedPayload(_ info: NSDraggingInfo, node: SidebarNode) -> LibraryDragPayload? {
            guard info.draggingSource != nil, !node.section,
                  let payload = LibraryDragPayload.read(from: info.draggingPasteboard),
                  state.canAcceptAssetDrop(assetIDs: payload.assetIDs, libraryPath: payload.libraryPath, targetScope: node.id) else { return nil }
            return payload
        }
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
            let row = outlineView.row(at: outlineView.convert(info.draggingLocation, from: nil))
            guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode,
                  acceptedPayload(info, node: node) != nil else { return [] }
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .move
        }
        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            guard let node = item as? SidebarNode, let payload = acceptedPayload(info, node: node) else { return false }
            // Let AppKit finish tracking before file changes reload the source/destination views.
            let target = node.id
            DispatchQueue.main.async { [weak self] in
                self?.state.acceptAssetDrop(assetIDs: payload.assetIDs, libraryPath: payload.libraryPath, targetScope: target)
            }
            return true
        }
        func menu(at point: NSPoint) -> NSMenu? {
            guard let outline else { return nil }
            let row = outline.row(at: point)
            let node = row >= 0 ? outline.item(atRow: row) as? SidebarNode : nil
            let menu = NSMenu()
            menu.autoenablesItems = false
            func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
                let item = ClosureMenuItem(title: title, handler: action); item.isEnabled = enabled; menu.addItem(item)
            }
            if let node, node.id.hasPrefix("folder:") {
                let path = String(node.id.dropFirst(7))
                add("新建子文件夹…", enabled: state.root != nil) { [weak self] in self?.state.createProject(parentPath: path) }
                menu.addItem(.separator())
                add("重命名…") { [weak self] in self?.state.requestProjectRename(path) }
                add("打开文件夹") { [weak self] in self?.state.openProjectFolder(path) }
                add("复制保存路径") { [weak self] in self?.state.copyProjectFolderPath(path) }
            } else if node?.id == "inbox" {
                add("打开收集箱") { [weak self] in self?.state.showInbox() }
                add("复制保存路径") { [weak self] in self?.state.copyInboxPath() }
            } else if node == nil || node?.section == true {
                add("新建作品集…", enabled: state.root != nil) { [weak self] in self?.state.createProject(parentPath: nil) }
            }
            return menu.items.isEmpty ? nil : menu
        }
    }
}

private final class SidebarNode: NSObject {
    let id: String
    let title: String
    let symbol: String
    let count: Int
    let section: Bool
    weak var parent: SidebarNode?
    var children: [SidebarNode] = []
    init(id: String, title: String, symbol: String, count: Int, section: Bool) {
        self.id = id; self.title = title; self.symbol = symbol; self.count = count; self.section = section
    }
}

private final class SidebarOutlineView: NSOutlineView {
    var menuProvider: ((NSPoint) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(convert(event.locationInWindow, from: nil)) }
}

private final class SidebarNativeRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(AppTheme.accent).withAlphaComponent(0.085).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 8, yRadius: 8).fill()
    }
}

private final class SidebarNativeCell: NSTableCellView {
    private let symbol = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let add = NSButton()
    private var create: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [symbol, title, count, add] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        imageView = symbol; textField = title
        symbol.imageScaling = .scaleProportionallyDown
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.alignment = .right
        add.isBordered = false
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "新建作品集")
        add.contentTintColor = AppTheme.nsAccent
        add.target = self; add.action = #selector(createProject)
        NSLayoutConstraint.activate([
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5), symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbol.widthAnchor.constraint(equalToConstant: 18), symbol.heightAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 9), title.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), count.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -8),
            add.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8), add.centerYAnchor.constraint(equalTo: centerYAnchor),
            add.widthAnchor.constraint(equalToConstant: 24), add.heightAnchor.constraint(equalToConstant: 24)
        ])
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ node: SidebarNode, selected: Bool, create: @escaping () -> Void) {
        self.create = create
        title.stringValue = node.title
        title.font = Typography.nsFont(node.section ? 11 : 13, weight: selected || node.section ? .medium : .regular)
        title.textColor = NSColor(node.section ? AppTheme.secondary : selected ? AppTheme.accent : AppTheme.text)
        count.stringValue = node.section ? "" : node.count.formatted()
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = NSColor(selected ? AppTheme.accent : AppTheme.secondary)
        symbol.image = node.section ? nil : NSImage(systemSymbolName: node.symbol, accessibilityDescription: nil)
        symbol.contentTintColor = NSColor(selected ? AppTheme.accent : AppTheme.secondary)
        add.isHidden = !node.section
        toolTip = node.id == "favorite" ? "点击爱心收藏素材；这里集中查看，不接收拖放" : node.title
        setAccessibilityLabel(node.section ? node.title : "\(node.title)，\(node.count) 份素材")
    }
    @objc private func createProject() { create?() }
}

private struct SidebarAssetCounts {
    var total = 0
    var inbox = 0
    var favorites = 0
    var folders: [String: Int] = [:]
    init(assets: [AssetRecord]) {
        total = assets.count
        for asset in assets {
            if asset.favorite { favorites += 1 }
            if asset.isInInboxFolder { inbox += 1; continue }
            let components = asset.relativePath.split(separator: "/").dropLast()
            var path: [Substring] = []
            for component in components {
                path.append(component)
                folders[path.joined(separator: "/"), default: 0] += 1
            }
        }
    }
}
