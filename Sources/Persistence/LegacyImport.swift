import Foundation
import SQLite3

/// Brings data over from version 1.0.0, when the app was called PaneHarbor.
/// The old files, preferences and Keychain item are only read. They are never changed or deleted.
public enum LegacyImport {
    static let bundleID = "com.vishalsahilai.paneharbor"
    static let clipboardService = bundleID + ".clipboard"
    static let configurationFormat = "paneharbor-configuration"

    public static var databaseURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PaneHarbor/PaneHarbor.sqlite")
    }

    /// Copies the old database unless the new one already exists. Returns true when data was copied.
    public static func copyDatabase(from old: URL, to new: URL) throws -> Bool {
        let files = FileManager.default
        guard !files.fileExists(atPath: new.path), files.fileExists(atPath: old.path) else { return false }
        try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Prepared in a temporary folder, so an interrupted copy is never mistaken for a finished one.
        let work = new.deletingLastPathComponent().appendingPathComponent("import-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let finished = work.appendingPathComponent("finished.sqlite")
        do {
            // Consistent even while the old app is running.
            try export(old, to: finished, flags: SQLITE_OPEN_READONLY)
        } catch {
            // SQLite cannot open a cleanly closed WAL database read-only, so a private copy is opened instead.
            let copy = work.appendingPathComponent("copy.sqlite")
            try? files.removeItem(at: finished)
            try files.copyItem(at: old, to: copy)
            if files.fileExists(atPath: old.path + "-wal") { try files.copyItem(atPath: old.path + "-wal", toPath: copy.path + "-wal") }
            try export(copy, to: finished, flags: SQLITE_OPEN_READWRITE)
        }
        try files.moveItem(at: finished, to: new)
        return true
    }

    private static func export(_ source: URL, to target: URL, flags: Int32) throws {
        var handle: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close_v2(handle) }
        guard sqlite3_open_v2(source.path, &handle, flags, nil) == SQLITE_OK,
              sqlite3_busy_timeout(handle, 3000) == SQLITE_OK,
              sqlite3_prepare_v2(handle, "VACUUM INTO ?", -1, &statement, nil) == SQLITE_OK,
              sqlite3_bind_text(statement, 1, target.path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "The old data could not be opened")
        }
    }

    /// Copies the old settings unless the new app already has some.
    public static func copySettings(from old: UserDefaults?, to new: UserDefaults) -> Bool {
        guard new.data(forKey: SettingsStore.key) == nil, let data = old?.data(forKey: SettingsStore.key),
              (try? JSONDecoder().decode(AppSettings.self, from: data)) != nil else { return false }
        new.set(data, forKey: SettingsStore.key)
        return true
    }

    /// Runs before the normal data is opened. Returns a message for the user, or nil when there was nothing to import.
    static func run(database: URL, defaults: UserDefaults) -> String? {
        let settings = copySettings(from: UserDefaults(suiteName: bundleID), to: defaults)
        do {
            guard try copyDatabase(from: databaseURL, to: database) || settings else { return nil }
            Diagnostics.shared.log("Imported data from the previous app name")
            return "Your PaneHarbor data was copied to DeskOrbit. Allow Accessibility for DeskOrbit, then quit the old app. Its data was left in place."
        } catch {
            Diagnostics.shared.log("Import from the previous app name failed: \(error.localizedDescription)")
            return "Your PaneHarbor data could not be copied and was left in place. \(error.localizedDescription)"
        }
    }
}
