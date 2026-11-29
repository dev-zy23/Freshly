// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import VisualLibraryCore

struct ContentView: View {
    @ObservedObject var state: LibraryState
    @State private var collectionName = ""
    @State private var projectFolderName = ""
    @State private var projectFolderError: String?
    @State private var projectRenameName = ""
    @State private var projectRenameError: String?
    @FocusState private var renameNameFocused: Bool
    @FocusState private var projectNameFocused: Bool
    @State private var isDropping = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        HSplitView {
            SidebarView(state: state).frame(minWidth: 210, idealWidth: 224, maxWidth: 260)
            VStack(spacing: 0) {
                if state.root == nil { WelcomeView(state: state) }
                else {
                    ZStack {
                        VStack(spacing: 0) {
                            libraryHeader
                            Divider()
                            ZStack {
                                if state.visibleAssets.isEmpty { emptyView }
                                else { GalleryView(state: state, records: state.visibleAssets) }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .opacity(state.isPreviewing ? 0 : 1)
                        .allowsHitTesting(!state.isPreviewing)
                        .accessibilityHidden(state.isPreviewing)
                        if state.isPreviewing { PreviewView(state: state) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    footer
                }
            }.frame(minWidth: 610, maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.canvas)
            if state.showInspector && state.root != nil {
                InspectorView(state: state).frame(minWidth: 250, idealWidth: 280, maxWidth: 340)
            }
        }
        .frame(minWidth: 850, minHeight: 620)
        .tint(AppTheme.accent)
        .background(AppTheme.canvas)
        .preferredColorScheme(.light)
        .font(Typography.font(14))
        .navigationTitle(AppIdentity.displayName)
        .overlay {
            if isDropping {
                RoundedRectangle(cornerRadius: 12).fill(AppTheme.accent.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.accent, style: StrokeStyle(lineWidth: 3, dash: [9])))
                    .overlay(Label("松开，收进素材库", systemImage: "tray.and.arrow.down.fill").font(.title2).padding(25).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)))
                    .padding(9).allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropping, perform: receiveDrop)
        .alert(AppIdentity.displayName, isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("知道了", role: .cancel) { state.error = nil }
        } message: { Text(state.error ?? "") }
        .sheet(isPresented: $state.collectionRequested) {
            VStack(alignment: .leading, spacing: 18) {
                Text("新建项目图册").font(Typography.font(21, weight: .medium))
                Text("同一份素材可以加入多个图册，原件只保存一份。").font(Typography.font(13)).foregroundStyle(.secondary)
                TextField("例如：阅读 App / 欢迎页参考", text: $collectionName).textFieldStyle(.roundedBorder).onSubmit(createCollection)
                HStack { Spacer(); Button("取消") { state.collectionRequested = false }; Button("创建", action: createCollection).buttonStyle(.borderedProminent).disabled(collectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }.padding(26).frame(width: 420)
        }
        .sheet(isPresented: $state.projectFolderRequested) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: "folder.badge.plus").font(.system(size: 27)).foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("新建项目文件夹").font(Typography.font(20, weight: .medium)).foregroundStyle(AppTheme.text)
                        Text("每个项目的素材，保存在自己的文件夹中。")
                            .font(Typography.font(13)).foregroundStyle(AppTheme.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text("项目名称").font(Typography.font(13, weight: .medium)).foregroundStyle(AppTheme.text)
                    TextField("例如：阅读 App", text: $projectFolderName)
                        .textFieldStyle(.roundedBorder).controlSize(.large).focused($projectNameFocused)
                        .onSubmit(createProjectFolder)
                    Text("创建在当前素材库中；打开项目后，收集的素材会保存到这里。")
                        .font(Typography.font(12)).foregroundStyle(AppTheme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let projectFolderError {
                    Text(projectFolderError).font(Typography.font(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button("取消") { state.projectFolderRequested = false }.buttonStyle(SecondaryActionButton()).keyboardShortcut(.cancelAction)
                    Button("创建文件夹", action: createProjectFolder).buttonStyle(PrimaryActionButton())
                        .disabled(projectFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(28).frame(width: 450).background(AppTheme.canvas)
                .onAppear { projectFolderName = ""; projectFolderError = nil; projectNameFocused = true }
        }
        .sheet(isPresented: Binding(get: { state.renamingProject != nil }, set: { if !$0 { state.renamingProject = nil } })) {
            projectRenameSheet
        }
        .onChange(of: state.searchRequested) { _, wanted in if wanted { state.isPreviewing = false; searchFocused = true; state.searchRequested = false } }
        .onChange(of: state.query) { _, _ in state.isPreviewing = false }
        .onChange(of: state.isPreviewing) { _, previewing in if previewing { searchFocused = false } }
        .onChange(of: state.zoomMode) { _, _ in state.zoomScale = 1 }
    }

    private var libraryHeader: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(state.title).font(Typography.font(23, weight: .medium))
                        .foregroundStyle(AppTheme.text).lineLimit(1).truncationMode(.middle).help(state.title)
                    Text(state.visibleAssets.count.formatted())
                        .font(Typography.font(13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(AppTheme.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(AppTheme.subtle, in: Capsule())
                }
                Spacer(minLength: 5)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(Typography.font(14)).foregroundStyle(AppTheme.secondary)
                    TextField("搜索素材…", text: $state.query)
                        .textFieldStyle(.plain).focused($searchFocused)
                        .font(Typography.font(14)).foregroundStyle(AppTheme.text)
                        .help("搜索名称、标签和备注")
                    if !state.query.isEmpty {
                        Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(AppTheme.secondary)
                    } else {
                        Text("⌘F").font(Typography.font(11)).foregroundStyle(AppTheme.secondary.opacity(0.7))
                    }
                }.padding(.horizontal, 12).frame(height: 38)
                    .frame(minWidth: 140, idealWidth: 230, maxWidth: 290)
                    .background(AppTheme.subtle, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(searchFocused ? AppTheme.accent.opacity(0.45) : .clear, lineWidth: 1))
                if !showsCollectionEmptyState {
                    Button { state.chooseImport() } label: { Label("收集素材", systemImage: "plus") }
                        .buttonStyle(PrimaryActionButton()).help("收集到「\(state.importDestinationName)」（⌘O）")
                }
                libraryMenu
            }
            HStack(spacing: 20) {
                HStack(spacing: 5) {
                    mediaTab("全部", value: "all")
                    mediaTab("图片", value: "image")
                    mediaTab("动图", value: "animated")
                    mediaTab("视频", value: "video")
                }
                Spacer(minLength: 5)
                Menu {
                    Button("最新收集") { state.sortOrder = "newest" }
                    Button("最早在前") { state.sortOrder = "oldest" }
                    Button("文件名称") { state.sortOrder = "name" }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up.arrow.down").font(Typography.font(12))
                        Text(state.sortOrder == "name" ? "文件名称" : state.sortOrder == "oldest" ? "最早在前" : "最新收集")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }.font(Typography.font(13)).foregroundStyle(AppTheme.secondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("排序")
                Rectangle().fill(AppTheme.border).frame(width: 1, height: 16)
                HStack(spacing: 9) {
                    Image(systemName: "square.grid.3x3").font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
                    Slider(value: $state.thumbnailSize, in: 145...360).frame(width: 70).controlSize(.small).help("缩略图大小")
                    Image(systemName: "square.grid.2x2").font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
                }
                Button { state.showInspector.toggle() } label: {
                    Image(systemName: "sidebar.right").font(Typography.font(14)).foregroundStyle(state.showInspector ? AppTheme.accent : AppTheme.secondary)
                }.buttonStyle(.plain).help("素材信息（I）").accessibilityLabel("素材信息")
            }
        }.padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 15)
            .background(AppTheme.canvas)
    }

    private func mediaTab(_ title: String, value: String) -> some View {
        Button { state.isPreviewing = false; state.typeFilter = value } label: {
            Text(title).font(Typography.font(13.5, weight: state.typeFilter == value ? .medium : .regular))
                .foregroundStyle(state.typeFilter == value ? AppTheme.accent : AppTheme.secondary)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(state.typeFilter == value ? AppTheme.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel("素材类型：\(title)")
    }

    private var libraryMenu: some View {
        Menu {
            Button("新建项目文件夹…") { state.projectFolderRequested = true }.disabled(state.root == nil)
            if let name = state.selectedProjectFolder {
                Button("重命名项目…") { state.requestProjectRename(name) }
                Button("打开项目文件夹") { state.openProjectFolder(name) }
                Button("复制项目保存路径") { state.copyProjectFolderPath(name) }
                Divider()
            }
            Button("打开收集箱") { state.showInbox() }.disabled(state.root == nil)
            Button("复制收集箱路径") { state.copyInboxPath() }.disabled(state.root == nil)
            Divider()
            Button("选择其他素材库…") { state.chooseLibrary() }
            Button("刷新素材库") { state.refresh() }.disabled(state.root == nil)
            Button("清理预览缓存") { state.clearCache() }.disabled(state.root == nil)
            Divider()
            Menu("中文字体") {
                ForEach(InterfaceTypeface.allCases) { face in
                    Toggle(face.title, isOn: Binding(
                        get: { state.interfaceTypeface == face.rawValue },
                        set: { chosen in if chosen { state.setInterfaceTypeface(face.rawValue) } }
                    ))
                }
            }
            Divider()
            Button("快捷键与使用说明") { showHelp() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17)).foregroundStyle(AppTheme.secondary)
                .frame(width: 24, height: 34)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("素材库选项")
    }

    private var emptyView: some View {
        VStack(spacing: 0) {
            if showsCollectionEmptyState {
                EmptyLibraryArtwork().padding(.bottom, 30)
                Text(state.selectedProjectFolder == nil ? "从第一份灵感开始" : "项目文件夹已就绪")
                    .font(Typography.font(25, weight: .medium)).foregroundStyle(AppTheme.text)
                Text(state.selectedProjectFolder.map { "拖入图片、动图或视频\n素材会保存到「\($0)」文件夹。" } ?? "拖入喜欢的图片、动图或视频\n让每一份好设计，都有自己的位置。")
                    .font(Typography.font(14)).foregroundStyle(AppTheme.secondary)
                    .multilineTextAlignment(.center).lineSpacing(7).padding(.top, 13)
                HStack(spacing: 12) {
                    Button { state.chooseImport() } label: { Label("收集第一份素材", systemImage: "plus") }
                        .buttonStyle(PrimaryActionButton())
                    if let name = state.selectedProjectFolder {
                        Button("打开项目文件夹") { state.openProjectFolder(name) }.buttonStyle(SecondaryActionButton())
                    } else {
                        Button("打开收集箱") { state.showInbox() }.buttonStyle(SecondaryActionButton())
                    }
                }.padding(.top, 28)
                if let name = state.selectedProjectFolder {
                    Button { state.copyProjectFolderPath(name) } label: { Label("复制项目保存路径", systemImage: "doc.on.doc") }
                        .buttonStyle(.plain).font(Typography.font(13)).foregroundStyle(AppTheme.accent).padding(.top, 20)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc").font(Typography.font(12))
                        Text("也可以直接拖放到这个窗口")
                    }.font(Typography.font(12)).foregroundStyle(AppTheme.secondary.opacity(0.8)).padding(.top, 20)
                }
            } else {
                Image(systemName: state.scope == "trash" ? "trash" : "magnifyingglass")
                    .font(.system(size: 37, weight: .light)).foregroundStyle(AppTheme.secondary.opacity(0.6)).padding(.bottom, 22)
                Text(state.scope == "trash" ? "回收站是空的" : "这里还没有素材")
                    .font(Typography.font(22, weight: .medium)).foregroundStyle(AppTheme.text)
                Text(state.scope == "trash" ? "移入回收站的素材，可以随时恢复。" : "试试其他图册、类型或关键词。")
                    .font(Typography.font(14)).foregroundStyle(AppTheme.secondary).padding(.top, 10)
                if !state.query.isEmpty || state.typeFilter != "all" {
                    Button("清除筛选") { state.query = ""; state.typeFilter = "all" }
                        .buttonStyle(SecondaryActionButton()).padding(.top, 24)
                }
            }
        }.padding(35).frame(maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.canvas)
    }

    private var showsCollectionEmptyState: Bool {
        state.visibleAssets.isEmpty && (state.assets.isEmpty || state.selectedProjectFolder != nil)
            && state.scope != "trash" && state.query.isEmpty && state.typeFilter == "all"
    }

    private var footer: some View {
        HStack(spacing: 7) {
            if state.isScanning || state.isImporting { ProgressView().controlSize(.mini) }
            else { Circle().fill(AppTheme.accent.opacity(0.7)).frame(width: 5, height: 5) }
            Text(state.status).lineLimit(1)
            Spacer()
            Text(state.isPreviewing ? "← → 翻看    Esc 返回" : "空格预览    ⌘V 收集").lineLimit(1)
        }.font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
            .padding(.horizontal, 26).padding(.vertical, 11).background(AppTheme.canvas)
    }

    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        if state.root == nil { state.chooseLibrary(); if state.root == nil { return false } }
        let dropRoot = state.root
        let destination = state.importDestination
        let group = DispatchGroup()
        let box = DropURLs()
        for provider in providers {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil) { box.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard state.root?.standardizedFileURL == dropRoot?.standardizedFileURL else { state.error = "素材库已切换，请重新拖入素材。"; return }
            state.importURLs(box.urls, into: destination)
        }
        return !providers.isEmpty
    }
    private func createCollection() { state.createCollection(name: collectionName); collectionName = ""; state.collectionRequested = false }
    private var projectRenameSheet: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 13) {
                Image(systemName: "pencil.line").font(.system(size: 23)).foregroundStyle(AppTheme.accent)
                    .frame(width: 44, height: 44).background(AppTheme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text("重命名项目").font(Typography.font(21, weight: .medium)).foregroundStyle(AppTheme.text)
                    Text("文件夹名称和项目名称会一起更新。")
                        .font(Typography.font(13)).foregroundStyle(AppTheme.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("项目名称").font(Typography.font(13, weight: .medium))
                TextField("项目名称", text: $projectRenameName).textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($renameNameFocused).onSubmit(renameProject)
                Text("图片、收藏、标签和备注都会保留。")
                    .font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
            }
            if let projectRenameError { Text(projectRenameError).font(Typography.font(13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { state.renamingProject = nil }.buttonStyle(SecondaryActionButton()).keyboardShortcut(.cancelAction)
                Button("保存名称", action: renameProject).buttonStyle(PrimaryActionButton())
                    .disabled(projectRenameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(28).frame(width: 440).background(AppTheme.canvas)
            .onAppear { projectRenameName = state.renamingProject ?? ""; projectRenameError = nil; renameNameFocused = true }
    }
    private func renameProject() {
        guard let original = state.renamingProject else { return }
        do { try state.renameProject(original, to: projectRenameName); state.renamingProject = nil }
        catch { projectRenameError = error.localizedDescription }
    }
    private func createProjectFolder() {
        do {
            try state.createProjectFolder(name: projectFolderName)
            state.projectFolderRequested = false
        } catch { projectFolderError = error.localizedDescription }
    }
    private func showHelp() {
        let alert = NSAlert(); alert.messageText = "\(AppIdentity.displayName) · 快捷键"
        alert.informativeText = "单击：打开大图\n空格：预览 / 返回素材墙\n← / →：上一张 / 下一张\nEsc：返回素材墙\nF：收藏 / 取消收藏\n⌘F：搜索\n⌘O：收集文件或文件夹\n⌘V：粘贴图片或文件\n⌘＋ / ⌘－：放大 / 缩小\n⌘0：适合窗口\nI：显示 / 隐藏信息\n\n让智能体保存到收集箱，软件会自动发现。备份时复制整个素材库文件夹，包含隐藏的 \(LibraryLayout.metadataDirectoryName)。"
        alert.addButton(withTitle: "知道了"); alert.runModal()
    }
}

private final class DropURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []
    func append(_ url: URL) { lock.lock(); storage.append(url); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return storage }
}

private struct EmptyLibraryArtwork: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 19).fill(Color(red: 0.95, green: 0.96, blue: 1))
                .frame(width: 141, height: 103).rotationEffect(.degrees(-13)).offset(x: -30, y: -6)
            RoundedRectangle(cornerRadius: 19).fill(Color.white)
                .frame(width: 151, height: 116)
                .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(AppTheme.border, lineWidth: 1))
                .shadow(color: Color(red: 0.20, green: 0.29, blue: 0.50).opacity(0.08), radius: 18, x: 0, y: 10)
                .rotationEffect(.degrees(5)).offset(x: 16, y: 2)
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(LinearGradient(colors: [Color(red: 0.86, green: 0.92, blue: 1), Color(red: 0.94, green: 0.96, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(.white.opacity(0.95)).frame(width: 24, height: 24).offset(x: 30, y: -20)
                Image(systemName: "mountain.2.fill").resizable().scaledToFit()
                    .foregroundStyle(AppTheme.accent.opacity(0.65)).frame(width: 103, height: 60).offset(y: 19)
            }.frame(width: 126, height: 89).clipped().clipShape(RoundedRectangle(cornerRadius: 13))
                .rotationEffect(.degrees(5)).offset(x: 16, y: -2)
            Text("GIF").font(.system(size: 10, weight: .bold)).tracking(0.5)
                .foregroundStyle(Color(red: 0.50, green: 0.37, blue: 0.79))
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Color(red: 0.96, green: 0.93, blue: 1), in: RoundedRectangle(cornerRadius: 8))
                .rotationEffect(.degrees(-8)).offset(x: -69, y: 50)
            Image(systemName: "sparkle").font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color(red: 0.98, green: 0.70, blue: 0.35)).offset(x: 104, y: -54)
        }.frame(width: 250, height: 155).accessibilityHidden(true)
    }
}

private struct WelcomeView: View {
    @ObservedObject var state: LibraryState
    var body: some View {
        VStack(spacing: 22) {
            EmptyLibraryArtwork()
            VStack(spacing: 12) {
                Text("欢迎来到 \(AppIdentity.displayName)").font(Typography.font(28, weight: .medium)).foregroundStyle(AppTheme.text)
                Text("为好图片，留一个好位置。")
                    .font(Typography.font(15)).foregroundStyle(AppTheme.secondary)
            }
            Text("选择本机的素材库文件夹，就可以开始收集。")
                .font(Typography.font(14)).foregroundStyle(AppTheme.secondary).padding(.top, 3)
            Button { state.chooseLibrary() } label: { Label("选择素材库", systemImage: "folder.badge.plus") }
                .buttonStyle(PrimaryActionButton()).padding(.top, 3)
            HStack(spacing: 20) {
                Label("本地保存", systemImage: "internaldrive")
                Label("离线浏览", systemImage: "wifi.slash")
            }.font(Typography.font(12)).foregroundStyle(AppTheme.secondary).padding(.top, 7)
        }.padding(45).frame(maxWidth: .infinity, maxHeight: .infinity).background(AppTheme.canvas)
    }
}
