// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI
import VisualLibraryCore

struct LibraryCommands: Commands {
    @ObservedObject var state: LibraryState

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(state.selectedProjectFolder == nil ? "新建作品集…" : "新建子文件夹…") { state.createProject(parentPath: state.selectedProjectFolder) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(state.root == nil)
            Button("导入文件或文件夹…") { state.chooseImport() }
                .keyboardShortcut("o")
                .disabled(state.isImporting)
            Button { state.airDropSelectedFiles() } label: { Label("隔空投送…", systemImage: "square.and.arrow.up") }
                .disabled(!state.canAirDropSelectedFiles)
            Button(state.root == nil ? "选择素材库…" : "切换素材库…") { state.chooseLibrary() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("重命名当前作品集…") {
                if let name = state.selectedProjectFolder { state.requestProjectRename(name) }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(state.selectedProjectFolder == nil || state.isImporting)
            Button("在 Finder 中打开当前作品集") {
                if let name = state.selectedProjectFolder { state.openProjectFolder(name) }
            }
            .disabled(state.selectedProjectFolder == nil)
            Button("复制当前作品集路径") {
                if let name = state.selectedProjectFolder { state.copyProjectFolderPath(name) }
            }
            .disabled(state.selectedProjectFolder == nil)
            Divider()
            Button("在 Finder 中打开素材库") {
                if let root = state.root { NSWorkspace.shared.open(root) }
            }
            .disabled(state.root == nil)
            Button("打开收集箱") { state.showInbox() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(state.root == nil)
            Button("复制收集箱路径") { state.copyInboxPath() }
                .disabled(state.root == nil)
        }
        CommandGroup(after: .pasteboard) {
            Button("全选素材") { state.selectAllAssets() }
                .disabled(state.visibleAssets.isEmpty)
            Button("粘贴到「\(state.importDestinationName)」") { state.pasteFromClipboard(respectingTextFocus: false) }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(!state.canPasteFiles)
        }
        CommandGroup(after: .toolbar) {
            Button("上一份素材") { state.moveSelection(-1) }
                .disabled(state.visibleAssets.isEmpty)
            Button("下一份素材") { state.moveSelection(1) }
                .disabled(state.visibleAssets.isEmpty)
            Divider()
            Button("搜索素材") { state.searchRequested = true }
                .keyboardShortcut("f")
                .disabled(state.root == nil)
            Button("刷新素材库") { state.refresh() }
                .keyboardShortcut("r")
                .disabled(state.root == nil)
            Toggle("显示素材信息", isOn: $state.showInspector)
                .disabled(state.root == nil)
            Divider()
            Menu("中文字体") {
                ForEach(InterfaceTypeface.allCases) { face in
                    Toggle(face.title, isOn: Binding(
                        get: { state.interfaceTypeface == face.rawValue },
                        set: { chosen in if chosen { state.setInterfaceTypeface(face.rawValue) } }
                    ))
                }
            }
            Button("清理预览缓存") { state.clearCache() }
                .disabled(state.root == nil)
        }
        CommandGroup(replacing: .help) {
            Button("快捷键与使用说明") { showHelp() }
        }
    }

    private func showHelp() {
        let alert = NSAlert()
        alert.messageText = "\(AppIdentity.displayName) · 使用说明"
        alert.informativeText = "每个作品集对应素材库中的一个真实文件夹，可存放图片、动图、视频和音乐。让智能体直接保存到作品集文件夹，应用会自动发现。\n\n收集箱：暂时存放尚未分类的素材。拖到左侧作品集，即可移动原件。\n我的收藏：点击爱心添加或取消收藏，集中查看已收藏的素材，不接收拖放。\n隔空投送：选择一份或多份素材，点右上角方框向上箭头，在系统窗口选择接收设备；原件保留。\n\n拖到左侧作品集 / 收集箱：移动原件，原文件夹不再保留\n拖到回收站：删除（可恢复）\n从回收站拖到作品集：恢复到目标位置\n双击 / 空格：预览（音乐预览中空格为播放 / 暂停）\n⌘ 点击：不连续多选\nShift 点击：连续多选\n⌘A：全选素材\n← / →：上一份 / 下一份（也可触控板双指左右滑，Magic Mouse 单指）\nEsc：返回素材墙\nF：收藏 / 取消收藏\n⌘F：搜索\n⌘O：导入文件或文件夹\n⌘C：复制所选素材（支持多选）\n⌘V：粘贴图片或文件\nDelete / ⌘Delete：删除所选素材（支持多选，可从回收站恢复）\n⌘⇧N：在当前位置新建作品集或子文件夹\n⌘＋ / ⌘－：放大 / 缩小\n⌘0：适合窗口\nI：显示 / 隐藏素材信息\n\n从应用外导入、拖入或粘贴的素材保存到当前作品集；未选作品集时保存到收集箱。备份时复制整个素材库，包括隐藏的 \(LibraryLayout.metadataDirectoryName) 文件夹。"
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }
}
