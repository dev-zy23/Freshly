// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation

public enum MediaKind: String, Codable, CaseIterable, Hashable, Sendable {
    case image
    case animated
    case video
    case audio
    case other

    public var displayName: String {
        switch self {
        case .image: return "图片"
        case .animated: return "动图"
        case .video: return "视频"
        case .audio: return "音乐"
        case .other: return "其他"
        }
    }
}

public struct AssetRecord: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var relativePath: String
    public var filename: String
    public var kind: MediaKind
    public var byteSize: Int64
    public var modifiedAt: Date
    public var width: Int?
    public var height: Int?
    public var duration: Double?
    public var favorite: Bool
    public var tags: [String]
    public var note: String
    public var collectionIDs: [String]
    /// Legacy persisted field; inbox membership is determined by the original file's path.
    public var inInbox: Bool
    /// Local volume + inode identity, used only for unambiguous same-volume renames.
    public var fileIdentity: String?

    public init(
        id: String = UUID().uuidString,
        relativePath: String,
        filename: String,
        kind: MediaKind = .image,
        byteSize: Int64 = 0,
        modifiedAt: Date = Date(),
        width: Int? = nil,
        height: Int? = nil,
        duration: Double? = nil,
        favorite: Bool = false,
        tags: [String] = [],
        note: String = "",
        collectionIDs: [String] = [],
        inInbox: Bool = true,
        fileIdentity: String? = nil
    ) {
        self.id = id
        self.relativePath = relativePath
        self.filename = filename
        self.kind = kind
        self.byteSize = byteSize
        self.modifiedAt = modifiedAt
        self.width = width
        self.height = height
        self.duration = duration
        self.favorite = favorite
        self.tags = tags
        self.note = note
        self.collectionIDs = collectionIDs
        self.inInbox = inInbox
        self.fileIdentity = fileIdentity
    }

    public func fileURL(in root: URL) -> URL {
        root.appendingPathComponent(relativePath)
    }

    public var isInInboxFolder: Bool {
        relativePath.hasPrefix(LibraryLayout.inboxDirectoryName + "/")
    }
}

public struct LibraryCollection: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}
