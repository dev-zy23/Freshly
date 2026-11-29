// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import VisualLibraryCore
import SwiftUI

struct InspectorView: View {
    @ObservedObject var state: LibraryState
    @State private var tagsDraft = ""
    @State private var noteDraft = ""
    private let brand = AppTheme.accent

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(brand)
                Text("素材信息")
                    .font(Typography.font(13, weight: .medium))
                Spacer()
                Button { state.showInspector = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppTheme.secondary)
                .help("收起信息栏")
                .accessibilityLabel("收起信息栏")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider().overlay(AppTheme.border)

            if let asset = state.selectedAsset {
                selectedContent(asset)
                    .onAppear { loadDrafts(asset) }
                    .onChange(of: asset.id) { _, _ in loadDrafts(asset) }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(AppTheme.secondary.opacity(0.65))
                    Text("选择一份素材")
                        .font(Typography.font(14, weight: .medium))
                    Text("在这里查看信息、添加标签\n和记录使用备注")
                        .font(Typography.font(13))
                        .foregroundStyle(AppTheme.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                Spacer()
            }
        }
        .frame(minWidth: 250, idealWidth: 280, maxWidth: 320)
        .background(AppTheme.canvas)
        .foregroundStyle(AppTheme.text)
        .tint(AppTheme.accent)
    }

    private func selectedContent(_ asset: AssetRecord) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(asset)
                    metadata(asset)
                    tagsEditor(asset)
                    noteEditor(asset)
                    Divider().overlay(AppTheme.border)
                    collectionsEditor(asset)
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            Divider().overlay(AppTheme.border)
            fileActions(asset)
        }
    }

    private func header(_ asset: AssetRecord) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Label(asset.kind.displayName, systemImage: kindSymbol(asset.kind))
                    .font(Typography.font(12, weight: .medium))
                    .foregroundStyle(brand)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                Spacer()
                if state.scope != "trash" {
                    Button { state.toggleFavorite(asset.id) } label: {
                        Image(systemName: asset.favorite ? "heart.fill" : "heart")
                            .font(.system(size: 15))
                            .foregroundStyle(asset.favorite ? brand : AppTheme.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(asset.favorite ? "取消收藏" : "收藏素材")
                    .accessibilityLabel(asset.favorite ? "取消收藏" : "收藏素材")
                }
            }
            Text(asset.filename)
                .font(Typography.font(16, weight: .medium))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(asset.filename)
        }
    }

    private func metadata(_ asset: AssetRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            metadataRow("格式", value: fileExtension(asset))
            metadataRow("大小", value: ByteCountFormatter.string(fromByteCount: asset.byteSize, countStyle: .file))
            metadataRow("尺寸", value: dimensions(asset))
            if let duration = asset.duration, duration.isFinite, duration >= 0 {
                let seconds = Int(duration.rounded())
                metadataRow("时长", value: String(format: "%d:%02d", seconds / 60, seconds % 60))
            }
            metadataRow("修改", value: asset.modifiedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute()))
            Divider().overlay(AppTheme.border)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text("位置").font(Typography.font(12)).foregroundStyle(AppTheme.secondary)
                Text(asset.relativePath)
                    .font(Typography.font(12))
                    .foregroundStyle(AppTheme.secondary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(asset.relativePath)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.subtle, in: RoundedRectangle(cornerRadius: 10))
    }

    private func metadataRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(AppTheme.secondary)
                .frame(width: 30, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(value)
            Spacer(minLength: 0)
        }
        .font(Typography.font(12))
    }

    private func tagsEditor(_ asset: AssetRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标签").font(Typography.font(13, weight: .medium))
            TextField("用逗号分隔，例如：首页，卡片", text: $tagsDraft)
                .font(Typography.font(13))
                .textFieldStyle(.roundedBorder)
                .disabled(state.scope == "trash")
                .onSubmit { saveTags(asset) }
                .accessibilityLabel("素材标签，用逗号分隔")
            HStack {
                Text("标签可选，随时补充")
                    .font(Typography.font(12))
                    .foregroundStyle(AppTheme.secondary)
                Spacer(minLength: 3)
                if normalizedTags != asset.tags && state.scope != "trash" {
                    Button("保存标签") { saveTags(asset) }
                        .font(Typography.font(12))
                        .buttonStyle(.borderless)
                        .foregroundStyle(brand)
                }
            }
        }
    }

    private func noteEditor(_ asset: AssetRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("使用备注").font(Typography.font(13, weight: .medium))
                Spacer()
                if noteDraft != asset.note && state.scope != "trash" {
                    Button("保存备注") { state.updateAsset(asset.id) { $0.note = noteDraft } }
                        .font(Typography.font(12))
                        .buttonStyle(.borderless)
                        .foregroundStyle(brand)
                }
            }
            TextEditor(text: $noteDraft)
                .font(Typography.font(13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 96, maxHeight: 150)
                .background(AppTheme.subtle, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.border))
                .disabled(state.scope == "trash")
                .accessibilityLabel("素材使用备注")
        }
    }

    private func collectionsEditor(_ asset: AssetRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("参考图册").font(Typography.font(13, weight: .medium))
                Spacer()
                Button { state.collectionRequested = true } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(state.scope == "trash" || state.root == nil)
                .help("新建图册")
                .accessibilityLabel("新建图册")
            }
            if state.collections.isEmpty {
                Text("建一本图册，整理灵感与参考素材。")
                    .font(Typography.font(12))
                    .foregroundStyle(AppTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(state.collections) { collection in
                Toggle(collection.name, isOn: Binding(
                    get: { asset.collectionIDs.contains(collection.id) },
                    set: { value in
                        if value != asset.collectionIDs.contains(collection.id) {
                            state.toggleCollection(assetID: asset.id, collectionID: collection.id)
                        }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(Typography.font(13))
                .lineLimit(2)
                .truncationMode(.middle)
                .help(collection.name)
                .tint(brand)
                .disabled(state.scope == "trash")
            }
            if state.scope == "trash" {
                Text("恢复素材后可继续修改标签、备注和图册。")
                    .font(Typography.font(12))
                    .foregroundStyle(AppTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func fileActions(_ asset: AssetRecord) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { state.reveal(asset) } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryActionButton())
                Button { state.copyFile(asset) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(SecondaryActionButton())
                    .help("复制原文件")
                    .accessibilityLabel("复制原文件")
            }
            .font(Typography.font(12))
            .disabled(state.root == nil)

            if state.scope == "trash" {
                Button { state.restoreTrash(asset.id) } label: {
                    Label("恢复素材", systemImage: "arrow.uturn.backward")
                        .font(Typography.font(13))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryActionButton())
                .tint(brand)
            } else {
                Button(role: .destructive) { state.moveToTrash(asset) } label: {
                    Label("移入回收站", systemImage: "trash")
                        .font(Typography.font(12))
                }
                .buttonStyle(.borderless)
                .help("素材会保留在库内回收站，可以恢复")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
    }

    private var normalizedTags: [String] {
        var seen: Set<String> = []
        return tagsDraft.components(separatedBy: CharacterSet(charactersIn: ",，;；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private func saveTags(_ asset: AssetRecord) {
        guard state.scope != "trash" else { return }
        let tags = normalizedTags
        state.updateAsset(asset.id) { $0.tags = tags }
        tagsDraft = tags.joined(separator: "，")
    }

    private func loadDrafts(_ asset: AssetRecord) {
        tagsDraft = asset.tags.joined(separator: "，")
        noteDraft = asset.note
    }

    private func fileExtension(_ asset: AssetRecord) -> String {
        let ext = (asset.filename as NSString).pathExtension
        return ext.isEmpty ? asset.kind.displayName : ext.uppercased()
    }

    private func dimensions(_ asset: AssetRecord) -> String {
        guard let width = asset.width, let height = asset.height else { return "—" }
        return "\(width) × \(height)"
    }

    private func kindSymbol(_ kind: MediaKind) -> String {
        switch kind {
        case .image: return "photo"
        case .animated: return "play.square.stack"
        case .video: return "video"
        case .other: return "doc"
        }
    }
}
