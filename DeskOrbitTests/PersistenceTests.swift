import Carbon.HIToolbox
import XCTest
@testable import DeskOrbitCore

@MainActor
final class PersistenceTests: XCTestCase {
    private func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("db-\(UUID().uuidString)/DeskOrbit.sqlite") }

    func testMigrationKeepsDataAndMakesBackup() throws {
        let url = temporary(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try autoreleasepool {
            let old = try Database(url: url, upTo: 2)
            XCTAssertEqual(old.schemaVersion, 2)
            old.saveClip(id: "c", collection: "x", created: Date(), sealed: Data([1, 2])); old.flush()
        }
        let seeded = Workspace(name: "Kept")
        try insertLegacy(url, seeded)
        let new = try Database(url: url)
        XCTAssertEqual(new.schemaVersion, Database.latestVersion); XCTAssertEqual(new.load(Workspace.self, kind: .workspace).map(\.name), ["Kept"])
        XCTAssertEqual(new.loadClips().count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: new.backupURL.path))
    }

    private func insertLegacy(_ url: URL, _ workspace: Workspace) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        let hex = try JSONEncoder().encode(workspace).map { String(format: "%02x", $0) }.joined()
        process.arguments = [url.path, "INSERT INTO documents(kind,id,position,body) VALUES('workspace','\(workspace.id)',0,x'\(hex)')"]
        try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
    }

    func testDamagedDatabaseIsReplacedAndKept() throws {
        let url = temporary(), folder = url.deletingLastPathComponent(); defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 8192).write(to: url)
        let database = try Database(url: url)
        XCTAssertNotNil(database.recoveryMessage); database.save(Workspace(name: "New"), kind: .workspace, id: "1"); XCTAssertEqual(database.load(Workspace.self, kind: .workspace).count, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("damaged") })
    }

    func testDamagedDatabaseRestoresBackup() throws {
        let url = temporary(), folder = url.deletingLastPathComponent(); defer { try? FileManager.default.removeItem(at: folder) }
        try autoreleasepool {
            let database = try Database(url: url)
            database.save(Workspace(name: "Saved"), kind: .workspace, id: "1"); database.flush(); try database.backup()
        }
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        try Data(repeating: 0x41, count: 8192).write(to: url)
        XCTAssertEqual(try Database(url: url).load(Workspace.self, kind: .workspace).map(\.name), ["Saved"])
    }

    // MARK: Data from the previous app name

    func testLegacyDatabaseIsCopiedOnceAndLeftInPlace() throws {
        let old = temporary(), new = temporary()
        defer { for url in [old, new] { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        XCTAssertFalse(try LegacyImport.copyDatabase(from: old, to: new), "nothing to import")
        // Kept open, as if the old app were still running with unsaved WAL content.
        let previous = try Database(url: old)
        previous.save(Workspace(name: "Thesis"), kind: .workspace, id: "1"); previous.flush()
        let before = try Data(contentsOf: old)
        XCTAssertTrue(try LegacyImport.copyDatabase(from: old, to: new))
        XCTAssertEqual(try Database(url: new).load(Workspace.self, kind: .workspace).map(\.name), ["Thesis"])
        XCTAssertEqual(try Data(contentsOf: old), before); XCTAssertEqual(previous.load(Workspace.self, kind: .workspace).count, 1)
        previous.save(Workspace(name: "Later"), kind: .workspace, id: "2"); previous.flush()
        XCTAssertFalse(try LegacyImport.copyDatabase(from: old, to: new), "existing data is never replaced")
        XCTAssertEqual(try Database(url: new).load(Workspace.self, kind: .workspace).count, 1)
    }

    func testLegacyDatabaseIsCopiedAfterTheOldAppQuit() throws {
        let old = temporary(), new = temporary()
        defer { for url in [old, new] { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        try autoreleasepool {
            let previous = try Database(url: old)
            previous.save(Workspace(name: "Thesis"), kind: .workspace, id: "1"); previous.flush()
        }
        // Other SQLite tools merge the WAL file and remove it, which leaves only the main file.
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); tool.arguments = [old.path, "PRAGMA wal_checkpoint(TRUNCATE)"]
        tool.standardOutput = FileHandle.nullDevice; try tool.run(); tool.waitUntilExit()
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: old.path + suffix) }
        let before = try Data(contentsOf: old)
        XCTAssertTrue(try LegacyImport.copyDatabase(from: old, to: new))
        XCTAssertEqual(try Database(url: new).load(Workspace.self, kind: .workspace).map(\.name), ["Thesis"])
        XCTAssertEqual(try Data(contentsOf: old), before)
    }

    func testDamagedLegacyDatabaseIsReportedAndLeavesNothingBehind() throws {
        let old = temporary(), new = temporary()
        defer { for url in [old, new] { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: old)
        XCTAssertThrowsError(try LegacyImport.copyDatabase(from: old, to: new))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: new.deletingLastPathComponent().path).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
    }

    func testLegacySettingsAndExportsAreAccepted() throws {
        let old = MemoryDefaults(), new = MemoryDefaults()
        XCTAssertFalse(LegacyImport.copySettings(from: old, to: new))
        var settings = AppSettings(); settings.accentHex = "#0D9488"
        old.set(try JSONEncoder().encode(settings), forKey: "settings")
        XCTAssertTrue(LegacyImport.copySettings(from: old, to: new)); XCTAssertEqual(SettingsStore(defaults: new).value.accentHex, "#0D9488")
        settings.accentHex = "#DC2626"; old.set(try JSONEncoder().encode(settings), forKey: "settings")
        XCTAssertFalse(LegacyImport.copySettings(from: old, to: new), "existing settings are never replaced")
        var file = ConfigurationFile(workspaces: [Workspace(name: "Old export")]); file.format = "paneharbor-configuration"
        XCTAssertEqual(try ConfigurationFile.decode(file.encoded()).workspaces?.count, 1)
    }

    func testUnreadableRecordDoesNotHideOthers() throws {
        let url = temporary(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let database = try Database(url: url)
        database.save(["junk": 1], kind: .workspace, id: "bad"); database.save(Workspace(name: "Good"), kind: .workspace, id: "good", position: 1)
        XCTAssertEqual(database.load(Workspace.self, kind: .workspace).map(\.name), ["Good"])
    }

    func testNewerDatabaseIsRefused() throws {
        let url = temporary(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try autoreleasepool { _ = try Database(url: url) }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); process.arguments = [url.path, "PRAGMA user_version=99"]; try process.run(); process.waitUntilExit()
        XCTAssertThrowsError(try Database(url: url))
    }

    func testSettingsTolerateMissingAndInvalidValues() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(##"{"historyLimit":-5,"parkingWidth":99999,"accentHex":"#0D9488","parkingEdge":"nowhere"}"##.utf8))
        XCTAssertEqual(decoded.historyLimit, 10); XCTAssertEqual(decoded.parkingWidth, 420); XCTAssertEqual(decoded.accentHex, "#0D9488"); XCTAssertEqual(decoded.parkingEdge, .right)
    }

    func testWorkspaceImportIsSanitized() throws {
        let h = try Harness()
        var workspace = Workspace(name: "Shared"); workspace.urls = ["https://example.com", "file:///etc/hosts"]; workspace.openItemsOnActivate = true
        _ = try h.model.importConfiguration(ConfigurationFile(workspaces: [workspace]).encoded())
        let imported = try XCTUnwrap(h.model.workspaces.workspaces.first)
        XCTAssertEqual(imported.urls, ["https://example.com"]); XCTAssertFalse(imported.openItemsOnActivate); XCTAssertNotEqual(imported.id, workspace.id)
    }

    func testShelfNeverDeletesFiles() throws {
        let h = try Harness()
        let file = h.directory.appendingPathComponent("notes.txt"); try Data("x".utf8).write(to: file)
        h.model.addToShelf([file, file]); XCTAssertEqual(h.model.shelf.count, 1)
        let moved = h.directory.appendingPathComponent("renamed.txt"); try FileManager.default.moveItem(at: file, to: moved)
        XCTAssertEqual(h.model.shelf[0].resolve()?.lastPathComponent, "renamed.txt", "moved files are followed")
        h.model.editShelf { $0 = [] }; XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    func testResetRemovesEverything() async throws {
        let h = try Harness()
        h.model.workspaces.create(name: "A"); h.model.recipes.add(RecipeTemplates.all); h.model.notes = "n"
        h.model.resetEverything(); try h.relaunch()
        XCTAssertTrue(h.model.workspaces.workspaces.isEmpty); XCTAssertTrue(h.model.recipes.recipes.isEmpty); XCTAssertEqual(h.model.notes, "")
    }

    // MARK: Shortcuts

    func testShortcutConflicts() {
        let backend = FakeHotkeys()
        let one = KeyCombo(keyCode: kVK_ANSI_A, modifiers: controlKey | optionKey), system = KeyCombo(keyCode: kVK_Space, modifiers: controlKey), other = KeyCombo(keyCode: kVK_ANSI_B, modifiers: controlKey)
        backend.taken = [other]
        let center = HotkeyCenter(backend: backend) { [system] }
        center.apply([(.command(.openMain), one), (.command(.parkWindow), one), (.command(.undoLayout), system), (.command(.redoLayout), other)])
        XCTAssertEqual(center.active, [.command(.openMain): one]); XCTAssertEqual(center.problems.count, 3)
        XCTAssertNotNil(center.conflict(for: one, excluding: .command(.parkWindow))); XCTAssertNil(center.conflict(for: one, excluding: .command(.openMain)))
        var fired: [ShortcutTarget] = []; center.onTrigger = { fired.append($0) }
        backend.registered.keys.forEach { backend.onPress?($0) }; XCTAssertEqual(fired, [.command(.openMain)])
        center.stop(); XCTAssertTrue(backend.registered.isEmpty)
    }

    func testStandardShortcutsAreRefused() {
        XCTAssertFalse(KeyCombo(keyCode: kVK_ANSI_Z, modifiers: cmdKey).isAcceptable); XCTAssertFalse(KeyCombo(keyCode: kVK_ANSI_Z, modifiers: cmdKey | shiftKey).isAcceptable)
        XCTAssertFalse(KeyCombo(keyCode: kVK_ANSI_A, modifiers: optionKey).isAcceptable); XCTAssertTrue(KeyCombo(keyCode: kVK_ANSI_Z, modifiers: controlKey | optionKey).isAcceptable)
        XCTAssertEqual(Set(AppCommand.defaults.values).count, AppCommand.defaults.count, "defaults do not collide")
    }

    func testDisabledModulesReleaseShortcuts() throws {
        let h = try Harness()
        let before = h.hotkeys.registered.count
        h.model.settings.value.enabledModules = []
        XCTAssertTrue(h.hotkeys.registered.count < before); XCTAssertEqual(h.hotkeys.registered.count, 1); XCTAssertFalse(h.model.windows.isObserving)
    }
}
