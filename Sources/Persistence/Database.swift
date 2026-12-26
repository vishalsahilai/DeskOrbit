import Foundation
import SQLite3

public struct DatabaseError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

/// A small SQLite document store. All access happens on a private serial queue.
public final class Database: @unchecked Sendable {
    public enum Kind: String, CaseIterable {
        case workspace, session, group, history, parked, recipe, state
    }

    struct Migration { let version: Int; let destructive: Bool; let sql: String }

    static let migrations = [
        Migration(version: 1, destructive: false, sql: """
            CREATE TABLE documents(kind TEXT NOT NULL, id TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0,
                body BLOB NOT NULL, PRIMARY KEY(kind, id)) WITHOUT ROWID;
            """),
        Migration(version: 2, destructive: false, sql: """
            CREATE TABLE clipboard(id TEXT PRIMARY KEY, collection TEXT NOT NULL, created REAL NOT NULL, sealed BLOB NOT NULL);
            CREATE INDEX clipboard_collection ON clipboard(collection, created);
            """),
        // Rebuilt to order documents by position without a sort step.
        Migration(version: 3, destructive: true, sql: """
            CREATE TABLE documents_new(kind TEXT NOT NULL, id TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0,
                body BLOB NOT NULL, updated REAL NOT NULL DEFAULT 0, PRIMARY KEY(kind, id));
            INSERT INTO documents_new(kind, id, position, body) SELECT kind, id, position, body FROM documents;
            DROP TABLE documents;
            ALTER TABLE documents_new RENAME TO documents;
            CREATE INDEX documents_order ON documents(kind, position);
            """),
    ]
    public static var latestVersion: Int { migrations.last?.version ?? 0 }

    public let url: URL
    /// Set when the previous database could not be read and was replaced.
    public private(set) var recoveryMessage: String?
    private var handle: OpaquePointer?
    private let queue = DispatchQueue(label: "com.vishalsahilai.paneharbor.database", qos: .utility)
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public convenience init(url: URL) throws { try self.init(url: url, upTo: Self.latestVersion) }

    init(url: URL, upTo version: Int) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        do {
            try openAndCheck()
        } catch {
            try recover()
        }
        try migrate(upTo: version)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    deinit { sqlite3_close_v2(handle) }

    var backupURL: URL { url.appendingPathExtension("backup") }

    private func openAndCheck() throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw lastError()
        }
        sqlite3_busy_timeout(handle, 2000)
        guard try rows("PRAGMA quick_check(1)", [], { String(cString: sqlite3_column_text($0, 0)) }).first == "ok" else {
            throw DatabaseError(message: "Integrity check failed")
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON;")
    }

    private func recover() throws {
        sqlite3_close_v2(handle); handle = nil
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: source.path) {
                try fm.moveItem(at: source, to: URL(fileURLWithPath: url.path + ".damaged-\(stamp)" + suffix))
            }
        }
        if fm.fileExists(atPath: backupURL.path) {
            try fm.copyItem(at: backupURL, to: url)
            if (try? openAndCheck()) != nil {
                recoveryMessage = "The data file was damaged. PaneHarbor restored the last backup and kept the damaged file."
                return
            }
            sqlite3_close_v2(handle); handle = nil
            try? fm.removeItem(at: url)
        }
        try openAndCheck()
        recoveryMessage = "The data file was damaged. PaneHarbor started with a new one and kept the damaged file."
    }

    public var schemaVersion: Int {
        (try? queue.sync { try rows("PRAGMA user_version", []) { Int(sqlite3_column_int($0, 0)) }.first }) ?? 0
    }

    private func migrate(upTo target: Int) throws {
        let current = try rows("PRAGMA user_version", []) { Int(sqlite3_column_int($0, 0)) }.first ?? 0
        guard current <= Self.latestVersion else {
            throw DatabaseError(message: "This data was created by a newer version of PaneHarbor.")
        }
        let pending = Self.migrations.filter { $0.version > current && $0.version <= target }
        if current > 0, pending.contains(where: \.destructive) { try writeBackup() }
        for migration in pending {
            try transaction { try exec(migration.sql + "PRAGMA user_version=\(migration.version);") }
        }
    }

    private func writeBackup() throws {
        let temporary = url.appendingPathExtension("backup-new")
        try? FileManager.default.removeItem(at: temporary)
        try run("VACUUM INTO ?", [.text(temporary.path)])
        _ = try? FileManager.default.removeItem(at: backupURL)
        try FileManager.default.moveItem(at: temporary, to: backupURL)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
    }

    /// Writes a consistent copy next to the database.
    public func backup() throws { try queue.sync { try writeBackup() } }

    // MARK: Documents

    public func load<T: Decodable>(_ type: T.Type, kind: Kind) -> [T] {
        let bodies = (try? queue.sync {
            try rows("SELECT body FROM documents WHERE kind=? ORDER BY position", [.text(kind.rawValue)], Self.blob(0))
        }) ?? []
        let decoder = JSONDecoder()
        // One unreadable record must not prevent the others from loading.
        return bodies.compactMap { try? decoder.decode(T.self, from: $0) }
    }

    public func loadOne<T: Decodable>(_ type: T.Type, kind: Kind, id: String) -> T? {
        let body = try? queue.sync {
            try rows("SELECT body FROM documents WHERE kind=? AND id=?", [.text(kind.rawValue), .text(id)], Self.blob(0)).first
        }
        return body.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    public func save<T: Encodable>(_ value: T, kind: Kind, id: String, position: Int = 0) {
        write { [self] in try insert(value, kind: kind, id: id, position: position) }
    }

    /// Atomically replaces every record of a kind.
    public func replaceAll<T: Encodable & Identifiable>(_ values: [T], kind: Kind) where T.ID == UUID {
        write { [self] in
            try transaction {
                try run("DELETE FROM documents WHERE kind=?", [.text(kind.rawValue)])
                for (index, value) in values.enumerated() {
                    try insert(value, kind: kind, id: value.id.uuidString, position: index)
                }
            }
        }
    }

    public func delete(kind: Kind, id: String) {
        write { [self] in try run("DELETE FROM documents WHERE kind=? AND id=?", [.text(kind.rawValue), .text(id)]) }
    }

    public func deleteEverything() {
        write { [self] in
            try exec("BEGIN; DELETE FROM documents; DELETE FROM clipboard; COMMIT; VACUUM;")
            try? FileManager.default.removeItem(at: backupURL)
        }
    }

    private func insert<T: Encodable>(_ value: T, kind: Kind, id: String, position: Int) throws {
        let body = try JSONEncoder().encode(value)
        try run("INSERT OR REPLACE INTO documents(kind,id,position,body,updated) VALUES(?,?,?,?,?)",
                [.text(kind.rawValue), .text(id), .int(position), .blob(body), .real(Date().timeIntervalSince1970)])
    }

    // MARK: Encrypted clipboard rows

    public func saveClip(id: String, collection: String, created: Date, sealed: Data) {
        write { [self] in
            try run("INSERT OR REPLACE INTO clipboard VALUES(?,?,?,?)",
                    [.text(id), .text(collection), .real(created.timeIntervalSince1970), .blob(sealed)])
        }
    }

    public func loadClips() -> [(collection: String, sealed: Data)] {
        (try? queue.sync {
            try rows("SELECT collection, sealed FROM clipboard ORDER BY created", []) {
                (String(cString: sqlite3_column_text($0, 0)), Self.blob(1)($0))
            }
        }) ?? []
    }

    public func deleteClips(ids: [String]) {
        write { [self] in
            try transaction { for id in ids { try run("DELETE FROM clipboard WHERE id=?", [.text(id)]) } }
        }
    }

    public func deleteAllClips() { write { [self] in try run("DELETE FROM clipboard", []) } }

    /// Waits for queued writes. Used before quitting and in tests.
    public func flush() { queue.sync {} }

    // MARK: SQLite plumbing

    private enum Value { case text(String), int(Int), real(Double), blob(Data) }

    private func write(_ body: @escaping () throws -> Void) {
        queue.async {
            do { try body() } catch { Diagnostics.shared.log("Database write failed: \(error.localizedDescription)") }
        }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    private func run(_ sql: String, _ values: [Value]) throws { _ = try rows(sql, values) { _ in 0 } }

    private func rows<T>(_ sql: String, _ values: [Value], _ map: (OpaquePointer) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .int(let int): sqlite3_bind_int64(statement, index, Int64(int))
            case .real(let real): sqlite3_bind_double(statement, index, real)
            case .blob(let data):
                _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), Self.transient) }
            }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(map(statement))
            case SQLITE_DONE: return result
            default: throw lastError()
            }
        }
    }

    private static func blob(_ column: Int32) -> (OpaquePointer) -> Data {
        { statement in
            guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }

    private func lastError() -> DatabaseError {
        DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "The database could not be opened")
    }
}
