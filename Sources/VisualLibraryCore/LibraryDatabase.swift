// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import Foundation
import CSQLite

public enum LibraryDatabaseError: LocalizedError {
    case sqlite(String)
    case unsupportedSchema(Int32)
    case invalidCollectionName
    case invalidRelativePath(String)
    case missingCollection

    public var errorDescription: String? {
        switch self {
        case .sqlite(let message): return "素材索引操作失败：\(message)"
        case .unsupportedSchema(let version): return "素材库版本 \(version) 高于当前软件支持的版本，请使用较新的应用打开。"
        case .invalidCollectionName: return "请为图册填写名称。"
        case .invalidRelativePath: return "素材路径必须位于当前素材库中。"
        case .missingCollection: return "该图册已不存在。"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// All database access is serialized. Store image bytes in ordinary files, not SQLite.
public final class LibraryDatabase: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.visual-library.database", qos: .utility)
    private var connection: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var opened: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let opened { sqlite3_close(opened) }
            throw LibraryDatabaseError.sqlite(message)
        }
        connection = opened
        do {
            try queue.sync {
                sqlite3_busy_timeout(opened, 2_000)
                try execute("PRAGMA journal_mode=WAL;")
                try execute("PRAGMA synchronous=NORMAL;")
                try execute("PRAGMA foreign_keys=ON;")
                try migrate()
            }
        } catch {
            sqlite3_close(opened)
            connection = nil
            throw error
        }
    }

    deinit {
        queue.sync {
            if let connection { sqlite3_close(connection) }
        }
    }

    public func fetchAssets() throws -> [AssetRecord] {
        try queue.sync { try readAssets() }
    }

    public func upsert(_ assets: [AssetRecord]) throws {
        guard !assets.isEmpty else { return }
        try queue.sync {
            try transaction { try writeAssets(assets) }
        }
    }

    public func delete(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try queue.sync {
            try transaction {
                let statement = try prepare("DELETE FROM assets WHERE id=?;")
                defer { sqlite3_finalize(statement) }
                for id in Set(ids) {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    try bind(id, at: 1, to: statement)
                    try done(statement)
                }
            }
        }
    }

    public func fetchCollections() throws -> [LibraryCollection] {
        try queue.sync {
            let statement = try prepare("SELECT payload FROM collections ORDER BY created_at ASC, name COLLATE NOCASE ASC;")
            defer { sqlite3_finalize(statement) }
            var collections: [LibraryCollection] = []
            while true {
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { return collections }
                guard result == SQLITE_ROW else { throw databaseError() }
                collections.append(try decode(LibraryCollection.self, from: statement, column: 0))
            }
        }
    }

    @discardableResult
    public func createCollection(name: String) throws -> LibraryCollection {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw LibraryDatabaseError.invalidCollectionName }
        let collection = LibraryCollection(name: cleanName)
        return try queue.sync {
            let statement = try prepare("INSERT INTO collections (id,name,created_at,payload) VALUES (?,?,?,?);")
            defer { sqlite3_finalize(statement) }
            try bind(collection.id, at: 1, to: statement)
            try bind(collection.name, at: 2, to: statement)
            sqlite3_bind_double(statement, 3, collection.createdAt.timeIntervalSince1970)
            try bindPayload(collection, at: 4, to: statement)
            try done(statement)
            return collection
        }
    }

    public func updateCollection(_ collection: LibraryCollection) throws {
        var clean = collection
        clean.name = clean.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.name.isEmpty else { throw LibraryDatabaseError.invalidCollectionName }
        try queue.sync {
            let statement = try prepare("UPDATE collections SET name=?,created_at=?,payload=? WHERE id=?;")
            defer { sqlite3_finalize(statement) }
            try bind(clean.name, at: 1, to: statement)
            sqlite3_bind_double(statement, 2, clean.createdAt.timeIntervalSince1970)
            try bindPayload(clean, at: 3, to: statement)
            try bind(clean.id, at: 4, to: statement)
            try done(statement)
            guard sqlite3_changes(connection) > 0 else { throw LibraryDatabaseError.missingCollection }
        }
    }

    /// Removes collection membership without touching original files or deleting assets.
    public func deleteCollection(id: String) throws {
        try queue.sync {
            try transaction {
                let statement = try prepare("DELETE FROM collections WHERE id=?;")
                defer { sqlite3_finalize(statement) }
                try bind(id, at: 1, to: statement)
                try done(statement)
                var changed: [AssetRecord] = []
                for var asset in try readAssets() where asset.collectionIDs.contains(id) {
                    asset.collectionIDs.removeAll { $0 == id }
                    changed.append(asset)
                }
                try writeAssets(changed)
            }
        }
    }

    private func migrate() throws {
        let statement = try prepare("PRAGMA user_version;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw databaseError() }
        let version = sqlite3_column_int(statement, 0)
        guard version <= 1 else { throw LibraryDatabaseError.unsupportedSchema(version) }
        if version == 0 {
            try transaction {
                try execute("""
                    CREATE TABLE IF NOT EXISTS assets (
                        id TEXT PRIMARY KEY NOT NULL,
                        relative_path TEXT NOT NULL UNIQUE,
                        filename TEXT NOT NULL,
                        kind TEXT NOT NULL,
                        modified_at REAL NOT NULL,
                        payload BLOB NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS assets_modified_at ON assets(modified_at DESC);
                    CREATE INDEX IF NOT EXISTS assets_filename ON assets(filename COLLATE NOCASE);
                    CREATE INDEX IF NOT EXISTS assets_kind ON assets(kind);
                    CREATE TABLE IF NOT EXISTS collections (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL COLLATE NOCASE UNIQUE,
                        created_at REAL NOT NULL,
                        payload BLOB NOT NULL
                    );
                    PRAGMA user_version=1;
                    """)
            }
        }
    }

    private func readAssets() throws -> [AssetRecord] {
        let statement = try prepare("SELECT payload FROM assets ORDER BY modified_at DESC, filename COLLATE NOCASE ASC;")
        defer { sqlite3_finalize(statement) }
        var assets: [AssetRecord] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return assets }
            guard result == SQLITE_ROW else { throw databaseError() }
            assets.append(try decode(AssetRecord.self, from: statement, column: 0))
        }
    }

    private func writeAssets(_ assets: [AssetRecord]) throws {
        guard !assets.isEmpty else { return }
        let statement = try prepare("""
            INSERT INTO assets (id,relative_path,filename,kind,modified_at,payload) VALUES (?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET relative_path=excluded.relative_path,filename=excluded.filename,
                kind=excluded.kind,modified_at=excluded.modified_at,payload=excluded.payload;
            """)
        defer { sqlite3_finalize(statement) }
        for asset in assets {
            let components = asset.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard !asset.relativePath.isEmpty, !asset.relativePath.hasPrefix("/"), !components.contains("..") else {
                throw LibraryDatabaseError.invalidRelativePath(asset.relativePath)
            }
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(asset.id, at: 1, to: statement)
            try bind(asset.relativePath, at: 2, to: statement)
            try bind(asset.filename, at: 3, to: statement)
            try bind(asset.kind.rawValue, at: 4, to: statement)
            sqlite3_bind_double(statement, 5, asset.modifiedAt.timeIntervalSince1970)
            try bindPayload(asset, at: 6, to: statement)
            try done(statement)
        }
    }

    private func transaction<T>(_ operation: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try operation()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(connection, sql, nil, nil, &message)
        guard result == SQLITE_OK else {
            let text = message.map { String(cString: $0) } ?? "SQLite 操作失败"
            sqlite3_free(message)
            throw LibraryDatabaseError.sqlite(text)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        return statement
    }

    private func bind(_ value: String, at index: Int32, to statement: OpaquePointer) throws {
        guard sqlite3_bind_text(statement, index, value, -1, sqliteTransient) == SQLITE_OK else { throw databaseError() }
    }

    private func bindPayload<T: Encodable>(_ value: T, at index: Int32, to statement: OpaquePointer) throws {
        let data = try encoder.encode(value)
        let result = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), sqliteTransient) }
        guard result == SQLITE_OK else { throw databaseError() }
    }

    private func decode<T: Decodable>(_ type: T.Type, from statement: OpaquePointer, column: Int32) throws -> T {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard let bytes = sqlite3_column_blob(statement, column), count > 0 else {
            throw LibraryDatabaseError.sqlite("索引记录为空")
        }
        return try decoder.decode(type, from: Data(bytes: bytes, count: count))
    }

    private func done(_ statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError() }
    }

    private func databaseError() -> LibraryDatabaseError {
        .sqlite(connection.map { String(cString: sqlite3_errmsg($0)) } ?? "数据库未打开")
    }
}
