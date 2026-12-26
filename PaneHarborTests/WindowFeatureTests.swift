import CoreGraphics
import XCTest
@testable import PaneHarborCore

@MainActor
final class WindowFeatureTests: XCTestCase {
    private let left = CGRect(x: 0, y: 40, width: 600, height: 700), right = CGRect(x: 700, y: 40, width: 600, height: 700)

    // MARK: Workspaces

    func testWorkspacePersistsAcrossRelaunch() async throws {
        let h = try Harness()
        h.system.add("com.example.editor", "main.swift", left, pid: 1)
        let w = h.model.workspaces.create(name: "Coding")
        await h.model.workspaces.captureArrangement(w.id)
        h.model.workspaces.edit(w.id) { $0.notes = "Ship it"; $0.urls = ["example.com"] }
        await h.model.workspaces.activate(w.id)
        try h.relaunch()
        let loaded = try XCTUnwrap(h.model.workspaces.current)
        XCTAssertEqual(loaded.name, "Coding"); XCTAssertEqual(loaded.notes, "Ship it"); XCTAssertEqual(loaded.windows.first?.frame, left)
        XCTAssertEqual(loaded.apps.map(\.bundleID), ["com.example.editor"])
    }

    func testSwitchingSavesAndRestoresPositions() async throws {
        let h = try Harness()
        let window = h.system.add("com.example.editor", "main.swift", left, pid: 1)
        h.apps.running = ["com.example.editor"]
        let a = h.model.workspaces.create(name: "A"), b = h.model.workspaces.create(name: "B")
        await h.model.workspaces.captureArrangement(a.id)
        await h.model.workspaces.activate(a.id)
        h.system.userMoves(window.id, to: right)
        await h.model.workspaces.activate(b.id)
        XCTAssertEqual(h.model.workspaces.workspaces[0].windows[0].frame, right, "outgoing positions are saved")
        h.system.userMoves(window.id, to: left)
        await h.model.workspaces.activatePrevious()
        XCTAssertEqual(h.system.frame(window.id), right)
        XCTAssertEqual(h.model.workspaces.currentID, a.id); XCTAssertEqual(h.model.workspaces.previousID, b.id)
    }

    func testSwitchLaunchesMissingAppsAndReportsUninstalled() async throws {
        let h = try Harness()
        let w = h.model.workspaces.create(name: "A")
        let ref = WindowRef(bundleID: "com.example.notes", appName: "Notes", title: "Todo", frame: right)
        h.model.workspaces.edit(w.id) {
            $0.apps = [AppRef(bundleID: "com.example.notes", name: "Notes"), AppRef(bundleID: "com.example.gone", name: "Gone")]; $0.windows = [ref]
        }
        h.apps.missing = ["com.example.gone"]
        h.apps.onLaunch = { _ in h.system.add("com.example.notes", "Todo", self.left, pid: 5) }
        await h.model.workspaces.activate(w.id)
        XCTAssertEqual(h.apps.launched, ["com.example.notes"]); XCTAssertEqual(h.system.list[0].ref.frame, right)
        XCTAssertTrue(h.model.notice?.text.contains("Gone") == true)
    }

    func testHideOthersKeepsSharedApps() async throws {
        let h = try Harness()
        h.system.add("com.example.shared", "Mail", left, pid: 1); h.system.add("com.example.other", "Game", right, pid: 2)
        let w = h.model.workspaces.create(name: "A")
        h.model.workspaces.edit(w.id) { $0.apps = [AppRef(bundleID: "com.example.shared", name: "Mail")]; $0.hideOtherApps = true }
        h.apps.running = ["com.example.shared"]
        await h.model.workspaces.activate(w.id)
        XCTAssertEqual(h.system.hiddenPIDs, [2])
        await h.model.history.undo()
        XCTAssertTrue(h.system.hiddenPIDs.isEmpty)
    }

    func testWorkspaceEditing() throws {
        let h = try Harness()
        let m = h.model.workspaces
        let a = m.create(name: "A"); _ = m.create(name: "A")
        XCTAssertEqual(m.workspaces.map(\.name), ["A", "A 2"])
        _ = m.duplicate(a.id)
        XCTAssertEqual(m.workspaces.map(\.name), ["A", "A copy", "A 2"]); XCTAssertEqual(Set(m.workspaces.map(\.id)).count, 3)
        m.move(from: [2], to: 0); XCTAssertEqual(m.workspaces[0].name, "A 2")
        m.delete(a.id); XCTAssertEqual(m.workspaces.count, 2)
    }

    // MARK: Sessions

    func testNestedSessionsReturnOneLevelAtATime() async throws {
        let h = try Harness()
        let one = h.system.add("com.example.editor", "main.swift", left, pid: 1)
        h.system.focused = one.id
        await h.model.startSession(name: "University")
        XCTAssertTrue(h.system.isMinimized(one.id))
        let two = h.system.add("com.example.pdf", "Lecture", right, pid: 2)
        await h.model.startSession(name: "Business")
        XCTAssertTrue(h.system.isMinimized(two.id)); XCTAssertEqual(h.model.sessions.stack.map(\.name), ["University", "Business"])
        await h.model.sessions.returnToPrevious()
        XCTAssertFalse(h.system.isMinimized(two.id)); XCTAssertTrue(h.system.isMinimized(one.id))
        h.system.userMoves(one.id, to: right)
        await h.model.sessions.returnToPrevious()
        XCTAssertFalse(h.system.isMinimized(one.id)); XCTAssertEqual(h.system.frame(one.id), left); XCTAssertEqual(h.system.focused, one.id)
        XCTAssertNotNil(h.system.frame(two.id), "windows opened during a session are kept"); XCTAssertTrue(h.model.sessions.stack.isEmpty)
    }

    func testReturnToOriginalAndSharedApps() async throws {
        let h = try Harness()
        let editor = h.system.add("com.example.editor", "main.swift", left, pid: 1), mail = h.system.add("com.example.mail", "Inbox", right, pid: 2)
        await h.model.startSession(name: "One", apps: [AppRef(bundleID: "com.example.mail", name: "Mail")])
        XCTAssertFalse(h.system.isMinimized(mail.id), "chosen apps stay visible"); XCTAssertTrue(h.system.isMinimized(editor.id))
        await h.model.startSession(name: "Two"); await h.model.startSession(name: "Three")
        await h.model.returnToOriginal()
        XCTAssertTrue(h.model.sessions.stack.isEmpty); XCTAssertFalse(h.system.isMinimized(editor.id)); XCTAssertFalse(h.system.isMinimized(mail.id))
    }

    func testAlreadyMinimizedWindowsStayMinimized() async throws {
        let h = try Harness()
        let window = h.system.add("com.example.editor", "main.swift", left, pid: 1)
        try await h.system.setMinimized(true, of: window.id)
        await h.model.startSession(name: "S"); await h.model.sessions.returnToPrevious()
        XCTAssertTrue(h.system.isMinimized(window.id))
    }

    func testRecoveryAsksBeforeChangingAnything() async throws {
        let h = try Harness()
        let window = h.system.add("com.example.editor", "main.swift", left, pid: 1)
        await h.model.startSession(name: "S")
        try h.relaunch(cleanly: false)
        XCTAssertTrue(h.model.sessions.needsRecovery); XCTAssertTrue(h.system.isMinimized(window.id)); XCTAssertEqual(h.model.contextID, "default")
        await h.model.returnToOriginal()
        XCTAssertFalse(h.system.isMinimized(window.id)); XCTAssertFalse(h.model.sessions.needsRecovery)
    }

    func testDiscardAndSaveAsWorkspace() async throws {
        let h = try Harness()
        let old = h.system.add("com.example.editor", "main.swift", left, pid: 1)
        await h.model.startSession(name: "Trip")
        h.system.add("com.example.maps", "Route", right, pid: 2)
        h.model.notes = "Pack"
        let made = await h.model.sessions.makeWorkspace()
        XCTAssertEqual(made?.notes, "Pack"); XCTAssertEqual(made?.windows.map(\.title), ["Route"])
        await h.model.sessions.discardCurrent()
        XCTAssertFalse(h.system.isMinimized(old.id)); XCTAssertTrue(h.model.sessions.stack.isEmpty)
    }

    // MARK: Groups

    func testGroupLayoutSwapAndReset() async throws {
        let h = try Harness { $0.windowGap = 0 }
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", right, pid: 2)
        let g = try XCTUnwrap(h.model.groups.create(name: "Pair", windows: [a, b]))
        await h.model.groups.apply(.leftRight, to: g.id)
        XCTAssertEqual(h.system.frame(a.id), CGRect(x: 0, y: 33, width: 756, height: 871)); XCTAssertEqual(h.system.frame(b.id)?.minX, 756)
        XCTAssertEqual(h.model.history.stack.entries.count, 1, "one operation is one undo step")
        await h.model.groups.swap(0, 1, in: g.id); XCTAssertEqual(h.system.frame(a.id)?.minX, 756)
        await h.model.groups.restoreOriginals(g.id); XCTAssertEqual(h.system.frame(a.id), left); XCTAssertEqual(h.system.frame(b.id), right)
        await h.model.groups.minimize(g.id); XCTAssertTrue(h.system.isMinimized(a.id))
        await h.model.groups.activate(g.id); XCTAssertFalse(h.system.isMinimized(b.id)); XCTAssertEqual(h.system.focused, a.id)
    }

    func testLinkedMoveMovesOthersOnceAndRecordsOneEntry() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", CGRect(x: 610, y: 40, width: 600, height: 700), pid: 2)
        let g = try XCTUnwrap(h.model.groups.create(name: "Pair", windows: [a, b]))
        h.model.groups.edit(g.id) { $0.linkedMove = true }
        let observing = await eventually { h.system.observed == [1, 2] }; XCTAssertTrue(observing)
        await pause(0.1)
        for step in 1...20 { h.system.userMoves(a.id, to: left.offsetBy(dx: CGFloat(step) * 5, dy: 0)); await pause(0.01) }
        let moved = await eventually { h.system.frame(b.id)?.minX == 710 }
        XCTAssertTrue(moved, "\(String(describing: h.system.frame(b.id)))"); XCTAssertEqual(h.system.frame(a.id)?.minX, 100, "the dragged window is never moved by us")
        let recorded = await eventually { h.model.history.stack.entries.count == 1 }; XCTAssertTrue(recorded)
        let calls = h.system.frameCalls; await pause(0.5); XCTAssertEqual(h.system.frameCalls, calls, "no feedback loop")
        await h.model.history.undo()
        XCTAssertEqual(h.system.frame(a.id), left); XCTAssertEqual(h.system.frame(b.id)?.minX, 610)
        h.model.groups.edit(g.id) { $0.linkedMove = false }
        let stopped = await eventually { h.system.observed.isEmpty }; XCTAssertTrue(stopped)
    }

    func testOnlySavedGroupsPersist() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", right, pid: 2)
        h.model.groups.create(name: "Temporary", windows: [a, b])
        let saved = try XCTUnwrap(h.model.groups.create(name: "Saved", windows: [a, b]))
        h.model.groups.edit(saved.id) { $0.isSaved = true }
        try h.relaunch()
        XCTAssertEqual(h.model.groups.groups.map(\.name), ["Saved"])
        await h.model.groups.minimize(saved.id); XCTAssertTrue(h.system.isMinimized(a.id))
    }

    func testMoveGroupBetweenDisplays() async throws {
        let h = try Harness(displays: [FakeDisplays.main, FakeDisplays.external])
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", right, pid: 2)
        let g = try XCTUnwrap(h.model.groups.create(name: "Pair", windows: [a, b]))
        await h.model.groups.moveToNextDisplay(g.id)
        XCTAssertTrue(FakeDisplays.external.visibleFrame.contains(h.system.frame(a.id)!)); XCTAssertTrue(FakeDisplays.external.visibleFrame.contains(h.system.frame(b.id)!))
    }

    // MARK: Parking

    func testParkAndRestore() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1)
        h.system.focused = a.id
        await h.model.parking.parkCurrent()
        XCTAssertTrue(h.system.isMinimized(a.id)); XCTAssertEqual(h.model.parking.parked.count, 1)
        await h.model.parking.park([a]); XCTAssertEqual(h.model.parking.parked.count, 1, "a window is parked once")
        await h.model.parking.restoreAll()
        XCTAssertFalse(h.system.isMinimized(a.id)); XCTAssertEqual(h.system.frame(a.id), left); XCTAssertTrue(h.model.parking.parked.isEmpty)
    }

    func testParkingUsesCurrentPosition() async throws {
        let h = try Harness()
        let stale = h.system.add("com.example.a", "A", left, pid: 1)
        h.system.userMoves(stale.id, to: right)
        await h.model.parking.park([stale]); await h.model.parking.restoreAll()
        XCTAssertEqual(h.system.frame(stale.id), right)
    }

    func testParkedWindowsSurviveCrashAndFollowTheUser() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", right, pid: 2), c = h.system.add("com.example.c", "C", right, pid: 3)
        await h.model.parking.park([a, b, c])
        try h.relaunch(cleanly: false)
        let found = await eventually { h.system.observed == [1, 2, 3] }; XCTAssertTrue(found)
        h.system.userRestores(a.id); XCTAssertEqual(h.model.parking.parked.count, 2, "restored from the Dock")
        h.system.remove(b.id); XCTAssertEqual(h.model.parking.parked.count, 1, "closed")
        h.model.parking.handle(.appTerminated(3)); XCTAssertEqual(h.model.parking.unavailable.count, 1)
    }

    func testUnminimizableWindowIsNotParked() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1, minimizable: false)
        await h.model.parking.park([a])
        XCTAssertTrue(h.model.parking.parked.isEmpty); XCTAssertNotNil(h.model.notice)
    }

    func testAutomaticReturnAndLayoutRestore() async throws {
        let h = try Harness { $0.windowGap = 0 }
        let a = h.system.add("com.example.a", "A", left, pid: 1), b = h.system.add("com.example.b", "B", right, pid: 2)
        await h.model.parking.park([a], returnAfter: 0.3)
        let back = await eventually { !h.system.isMinimized(a.id) }; XCTAssertTrue(back)
        let items = await h.model.parking.park([a, b])
        await h.model.parking.restore(items.map(\.id), layout: .topBottom)
        XCTAssertEqual(h.system.frame(a.id)?.width, 1512); XCTAssertTrue(h.system.frame(b.id)!.minY > 400)
    }

    // MARK: History

    private func entry(_ n: Int) -> HistoryEntry {
        let ref = WindowRef(bundleID: "a", appName: "A", title: "T", frame: .zero)
        return HistoryEntry(kind: .move, title: "\(n)", changes: [HistoryChange(window: ref, before: WindowState(frame: CGRect(x: n, y: 0, width: 1, height: 1)), after: WindowState(frame: CGRect(x: n + 1, y: 0, width: 1, height: 1)))])
    }

    func testHistoryStackRules() {
        var stack = HistoryStack(limit: 3)
        for n in 1...5 { stack.push(entry(n)) }
        XCTAssertEqual(stack.entries.map(\.title), ["3", "4", "5"])
        XCTAssertFalse(stack.push(entry(5)), "an exact repeat is ignored")
        stack.stepBack(); stack.stepBack(); XCTAssertEqual(stack.undoEntry?.title, "3"); XCTAssertEqual(stack.redoEntry?.title, "4")
        stack.push(entry(9)); XCTAssertEqual(stack.entries.map(\.title), ["3", "9"]); XCTAssertNil(stack.redoEntry)
        var same = entry(1); same.changes[0].after = same.changes[0].before; XCTAssertFalse(stack.push(same))
        stack.remove(stack.entries[0].id); XCTAssertEqual(stack.cursor, 1)
        stack.expire(before: Date().addingTimeInterval(10)); XCTAssertNil(stack.undoEntry)
    }

    func testUndoRedoDoNotCreateEntries() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1)
        await h.model.windows.apply([WindowChange(a, frame: right)], kind: .move, title: "Move")
        h.system.rename(a.id, "Renamed")
        await h.model.history.undo(); XCTAssertEqual(h.system.frame(a.id), left)
        await h.model.history.redo(); XCTAssertEqual(h.system.frame(a.id), right)
        XCTAssertEqual(h.model.history.stack.entries.count, 1)
        h.system.remove(a.id); await h.model.history.undo(); XCTAssertTrue(h.model.notice?.text.contains("no longer open") == true)
    }

    func testExternalDragBecomesOneEntry() async throws {
        let h = try Harness { $0.historyTracksExternal = true }
        h.model.history.debounce = 150_000_000
        let a = h.system.add("com.example.a", "A", left, pid: 1)
        h.model.history.stop(); h.model.history.start()
        await pause(0.2)
        for step in 1...50 { h.system.userMoves(a.id, to: left.offsetBy(dx: CGFloat(step), dy: 0)); h.model.history.handle(.moved(a.id)) }
        let recorded = await eventually { h.model.history.stack.entries.count == 1 }; XCTAssertTrue(recorded)
        XCTAssertEqual(h.model.history.stack.entries.first?.changes.first?.before.frame, left)
        await h.model.history.undo(); XCTAssertEqual(h.system.frame(a.id), left)
        await pause(0.4); XCTAssertEqual(h.model.history.stack.entries.count, 1)
    }

    func testMinimumSizeIsReported() async throws {
        let h = try Harness()
        let a = h.system.add("com.example.a", "A", left, pid: 1)
        h.system.minimumSizes[a.id] = CGSize(width: 900, height: 500)
        let report = await h.model.windows.apply([WindowChange(a, frame: CGRect(x: 0, y: 40, width: 300, height: 300))], kind: .move, title: "Resize")
        XCTAssertEqual(report.problems.count, 1); XCTAssertEqual(report.changes.first?.after.frame.width, 900)
    }

    func testMissingPermissionIsExplained() async throws {
        let h = try Harness()
        h.system.trusted = false
        await h.model.parking.parkCurrent()
        XCTAssertTrue(h.model.notice?.text.contains("Accessibility") == true)
    }
}
