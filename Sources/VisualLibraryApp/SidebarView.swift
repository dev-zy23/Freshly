// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import VisualLibraryCore
import SwiftUI

struct SidebarView: View {
    @ObservedObject var state: LibraryState

    var body: some View {
        let counts = SidebarAssetCounts(assets: state.assets)
        VStack(spacing: 0) {
            brandHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 3) {
                        navigationRow("全部素材", symbol: "square.grid.2x2", count: counts.total, scope: "all")
                        navigationRow("收集箱", symbol: "tray", count: counts.inbox, scope: "inbox")
                        navigationRow("我的收藏", symbol: "heart", count: counts.favorites, scope: "favorite")
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            sectionTitle("项目文件夹")
                            Spacer()
                            Button { state.projectFolderRequested = true } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                            .disabled(state.root == nil)
                            .help("新建项目文件夹")
                            .accessibilityLabel("新建项目文件夹")
                        }
                        .padding(.horizontal, 11)
                        if state.projectFolders.isEmpty {
                            Text("每个项目，对应一个文件夹")
                                .font(Typography.font(12))
                                .foregroundStyle(AppTheme.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)
                        }
                        VStack(spacing: 3) {
                            ForEach(state.projectFolders, id: \.self) { folder in
                                navigationRow(folder, symbol: "folder", count: counts.folders[folder, default: 0], scope: "folder:\(folder)", project: folder)
                                    .contextMenu {
                                        Button("重命名项目…") { state.requestProjectRename(folder) }
                                        Divider()
                                        Button("打开文件夹") { state.openProjectFolder(folder) }
                                        Button("复制保存路径") { state.copyProjectFolderPath(folder) }
                                    }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            sectionTitle("参考图册")
                            Spacer()
                            Button { state.collectionRequested = true } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                            .disabled(state.root == nil)
                            .help("新建项目图册")
                            .accessibilityLabel("新建项目图册")
                        }
                        .padding(.horizontal, 11)
                        if state.collections.isEmpty {
                            Text("为每个 App 建一本图册")
                                .font(Typography.font(12))
                                .foregroundStyle(AppTheme.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)
                        }
                        VStack(spacing: 3) {
                            ForEach(state.collections) { collection in
                                navigationRow(collection.name, symbol: "rectangle.stack", count: counts.collections[collection.id, default: 0], scope: "collection:\(collection.id)")
                                    .contextMenu {
                                        Button("删除图册", role: .destructive) { state.deleteCollection(collection) }
                                        Text("素材原件会保留")
                                    }
                            }
                        }
                    }
                    VStack(spacing: 12) {
                        Rectangle().fill(AppTheme.border).frame(height: 1).padding(.horizontal, 11)
                        navigationRow("回收站", symbol: "trash", count: state.trash.count, scope: "trash")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 3)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(Typography.font(11, weight: .medium)).foregroundStyle(AppTheme.secondary)
    }

    private func navigationRow(_ title: String, symbol: String, count: Int, scope: String, project: String? = nil) -> some View {
        let projectActions = project.map { folder in
            SidebarProjectActions(
                rename: { state.requestProjectRename(folder) },
                open: { state.openProjectFolder(folder) },
                copyPath: { state.copyProjectFolderPath(folder) }
            )
        }
        return SidebarNavigationButton(title: title, symbol: symbol, count: count, selected: state.scope == scope, projectActions: projectActions) {
            state.setScope(scope)
        }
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
                Menu {
                    Button(state.root == nil ? "选择素材库…" : "更换素材库…") { state.chooseLibrary() }
                    if let root = state.root {
                        Button("在 Finder 中打开素材库") { NSWorkspace.shared.open(root) }
                        Button("复制收集箱路径") { state.copyInboxPath() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(Typography.font(13))
                        .foregroundStyle(AppTheme.secondary)
                        .frame(width: 20, height: 24)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("素材库选项")
                .accessibilityLabel("素材库选项")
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
                    .help("让智能体把生成的图片保存到这里")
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

private struct SidebarProjectActions {
    let rename: () -> Void
    let open: () -> Void
    let copyPath: () -> Void
}

private struct SidebarNavigationButton: View {
    let title: String
    let symbol: String
    let count: Int
    let selected: Bool
    var projectActions: SidebarProjectActions? = nil
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondary)
                        .frame(width: 18)
                    Text(title)
                        .font(Typography.font(13, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 5)
                    Text(count.formatted())
                        .font(Typography.font(11, weight: selected ? .medium : .regular))
                        .monospacedDigit()
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondary)
                }
                .padding(.leading, 12)
                .padding(.trailing, projectActions == nil ? 12 : 5)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel("\(title)，\(count) 份素材")
            .accessibilityValue(selected ? "已选择" : "")
            .accessibilityAddTraits(selected ? .isSelected : [])

            if let projectActions {
                Menu {
                    Button("重命名项目…", action: projectActions.rename)
                    Divider()
                    Button("打开文件夹", action: projectActions.open)
                    Button("复制保存路径", action: projectActions.copyPath)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? AppTheme.accent : AppTheme.secondary)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 5)
                .opacity(hovered || selected ? 1 : 0)
                .allowsHitTesting(hovered || selected)
                .help("项目选项")
                .accessibilityLabel("\(title)的项目选项")
            }
        }
        .background(selected ? AppTheme.accent.opacity(0.085) : hovered ? AppTheme.accent.opacity(0.035) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onHover { hovered = $0 }
    }
}

private struct SidebarAssetCounts {
    var total = 0
    var inbox = 0
    var favorites = 0
    var collections: [String: Int] = [:]
    var folders: [String: Int] = [:]

    init(assets: [AssetRecord]) {
        total = assets.count
        for asset in assets {
            if asset.inInbox { inbox += 1 }
            if asset.favorite { favorites += 1 }
            for id in asset.collectionIDs { collections[id, default: 0] += 1 }
            let components = asset.relativePath.split(separator: "/")
            if components.count > 1, components[0] != "收集箱" { folders[String(components[0]), default: 0] += 1 }
        }
    }
}
