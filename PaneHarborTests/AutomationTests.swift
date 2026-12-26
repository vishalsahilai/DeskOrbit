import Carbon.HIToolbox
import XCTest
@testable import PaneHarborCore

@MainActor
private final class FakeHost: RecipeHost {
    var log: [String] = []
    var failing: Set<RecipeActionKind> = []
    func perform(_ action: RecipeAction) async throws -> RecipeRollback? {
        if failing.contains(action.kind) { throw RecipeError("nope") }
        if action.kind == .wait { try await Task.sleep(nanoseconds: UInt64(action.seconds * 1e9)) }
        log.append(action.kind.rawValue)
        return { [weak self] in self?.log.append("undo " + action.kind.rawValue) }
    }
    func exists(target: UUID, for kind: RecipeActionKind) -> Bool { true }
    func isInstalled(_ bundleID: String) -> Bool { bundleID != "missing" }
}

@MainActor
final class RecipeTests: XCTestCase {
    private func step(_ kind: RecipeActionKind, _ edit: (inout RecipeAction) -> Void = { _ in }) -> RecipeAction { var a = RecipeAction(kind); edit(&a); return a }
    private let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")

    func testRunsInOrderAndSkipsDisabled() async {
        let host = FakeHost()
        let recipe = Recipe(name: "R", actions: [step(.applyLayout), step(.minimizeWindow) { $0.enabled = false }, step(.restoreParked)])
        let run = await RecipeRunner(host: host).run(recipe) { _ in }
        XCTAssertEqual(host.log, ["applyLayout", "restoreParked"]); XCTAssertEqual(run.steps, [.done, .skipped, .done]); XCTAssertEqual(run.outcome, .finished)
    }

    func testFailureStopsAndRollsBackInReverse() async {
        let host = FakeHost(); host.failing = [.parkWindow]
        var recipe = Recipe(name: "R", actions: [step(.applyLayout), step(.minimizeWindow), step(.parkWindow), step(.restoreParked)])
        recipe.rollbackOnFailure = true
        let run = await RecipeRunner(host: host).run(recipe) { _ in }
        XCTAssertEqual(host.log, ["applyLayout", "minimizeWindow", "undo minimizeWindow", "undo applyLayout"])
        XCTAssertEqual(run.steps, [.rolledBack, .rolledBack, .failed("nope"), .skipped]); XCTAssertEqual(run.outcome, .failed)
    }

    func testContinueOnError() async {
        let host = FakeHost(); host.failing = [.parkWindow]
        var recipe = Recipe(name: "R", actions: [step(.parkWindow), step(.applyLayout)]); recipe.stopOnError = false
        let run = await RecipeRunner(host: host).run(recipe) { _ in }
        XCTAssertEqual(host.log, ["applyLayout"]); XCTAssertEqual(run.outcome, .finishedWithErrors)
    }

    func testCancellationIsPrompt() async {
        let host = FakeHost()
        let recipe = Recipe(name: "R", actions: [step(.applyLayout), step(.wait) { $0.seconds = 30 }, step(.restoreParked)])
        let started = Date()
        let task = Task { await RecipeRunner(host: host).run(recipe) { _ in } }
        await pause(0.2); task.cancel()
        let run = await task.value
        XCTAssertEqual(run.outcome, .cancelled); XCTAssertEqual(run.steps, [.done, .cancelled, .cancelled]); XCTAssertTrue(Date().timeIntervalSince(started) < 3)
    }

    func testTimeout() async throws {
        final class Slow: RecipeHost {
            func perform(_ action: RecipeAction) async throws -> RecipeRollback? { try await Task.sleep(nanoseconds: 20_000_000_000); return nil }
            func exists(target: UUID, for kind: RecipeActionKind) -> Bool { true }
            func isInstalled(_ bundleID: String) -> Bool { true }
        }
        let host = Slow(), runner = RecipeRunner(host: host)
        runner.stepTimeout = 0.2
        let run = await runner.run(Recipe(name: "R", actions: [step(.applyLayout)])) { _ in }
        XCTAssertEqual(run.outcome, .failed)
    }

    func testValidation() throws {
        let host = FakeHost()
        func problem(_ action: RecipeAction) -> String? { RecipeValidator.problem(action, host: host) }
        XCTAssertNotNil(problem(step(.launchApp))); XCTAssertNil(problem(step(.launchApp) { $0.app = safari }))
        XCTAssertNotNil(problem(step(.launchApp) { $0.app = AppRef(bundleID: "missing", name: "M") }))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "ssh://host", "x-apple.systempreferences:", "shortcuts://run", "", "not a url"] {
            XCTAssertNotNil(problem(step(.openURL) { $0.text = bad }), bad)
        }
        for good in ["https://example.com", "example.com/path", "http://localhost:3000", "mailto:someone@example.com"] { XCTAssertNil(problem(step(.openURL) { $0.text = good }), good) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        for (name, mode, safe) in [("a.command", 0o644, false), ("tool", 0o755, false), ("notes.txt", 0o644, true)] {
            let url = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: url); try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            XCTAssertEqual(problem(step(.openFile) { $0.file = FileRef(url: url) }) == nil, safe, name)
        }
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: folder.appendingPathComponent("a.command"))
        XCTAssertNotNil(problem(step(.openFile) { $0.file = FileRef(url: folder.appendingPathComponent("link.txt")) }), "a link must not hide a script")
        XCTAssertNotNil(problem(step(.wait) { $0.seconds = 1e9 }))
    }

    func testLoopDetection() {
        let w1 = UUID(), w2 = UUID()
        var a = Recipe(name: "A", actions: [step(.activateWorkspace) { $0.targetID = w2 }]); a.triggers = [.workspaceActivated(w1)]
        var b = Recipe(name: "B", actions: [step(.activateWorkspace) { $0.targetID = w1 }]); b.triggers = [.workspaceActivated(w2)]
        XCTAssertTrue(RecipeValidator.hasLoop(startingAt: a, all: [a, b]))
        b.actions = []; XCTAssertFalse(RecipeValidator.hasLoop(startingAt: a, all: [a, b]))
        var own = Recipe(name: "S", actions: [step(.launchApp) { $0.app = safari }]); own.triggers = [.appLaunched(safari)]
        XCTAssertTrue(RecipeValidator.hasLoop(startingAt: own, all: [own]))
    }

    func testLoopStopsAtRunTime() async throws {
        let h = try Harness()
        let w1 = h.model.workspaces.create(name: "1"), w2 = h.model.workspaces.create(name: "2")
        var a = Recipe(name: "A", actions: [step(.activateWorkspace) { $0.targetID = w2.id }]); a.triggers = [.workspaceActivated(w1.id)]
        var b = Recipe(name: "B", actions: [step(.activateWorkspace) { $0.targetID = w1.id }]); b.triggers = [.workspaceActivated(w2.id)]
        h.model.recipes.save(a); h.model.recipes.save(b)
        var finished = 0
        h.model.recipes.onFinished = { _ in finished += 1 }
        await h.model.workspaces.activate(w1.id)
        let both = await eventually { finished == 2 }; XCTAssertTrue(both)
        await pause(0.4); XCTAssertEqual(finished, 2)
    }

    func testImportedRecipesNeedReview() throws {
        let h = try Harness()
        var recipe = Recipe(name: "Shared", actions: [step(.applyLayout)]); recipe.shortcut = KeyCombo(keyCode: 1, modifiers: controlKey)
        _ = try h.model.importConfiguration(ConfigurationFile(recipes: [recipe]).encoded())
        let imported = try XCTUnwrap(h.model.recipes.recipes.first)
        XCTAssertTrue(imported.needsReview); XCTAssertFalse(imported.enabled); XCTAssertNil(imported.shortcut); XCTAssertNotEqual(imported.id, recipe.id)
        XCTAssertFalse(h.model.recipes.run(imported.id))
    }

    func testInvalidImportsAreRejected() throws {
        let h = try Harness()
        let bad = Recipe(name: "Bad", actions: [step(.openURL) { $0.text = "file:///bin/sh" }])
        XCTAssertThrowsError(try h.model.importConfiguration(ConfigurationFile(recipes: [bad]).encoded()))
        XCTAssertThrowsError(try h.model.importConfiguration(Data("{}".utf8))); XCTAssertThrowsError(try h.model.importConfiguration(Data([0xFF, 0x00])))
        XCTAssertThrowsError(try h.model.importConfiguration(ConfigurationFile().encoded()))
        XCTAssertTrue(h.model.recipes.recipes.isEmpty)
        var settings = AppSettings(); settings.clipboardHistoryEnabled = true; settings.clipboardPersist = true; settings.excludedApps = []
        _ = try h.model.importConfiguration(ConfigurationFile(settings: settings).encoded())
        XCTAssertFalse(h.model.settings.value.clipboardPersist, "a file cannot weaken privacy settings"); XCTAssertFalse(h.model.settings.value.excludedApps.isEmpty)
    }

    func testSchedule() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let friday = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 10))!
        let next = try XCTUnwrap(RecipeSchedule.next(hour: 9, minute: 30, weekdays: [2, 3], after: friday, calendar: calendar))
        XCTAssertEqual(calendar.dateComponents([.day, .hour, .minute], from: next), DateComponents(day: 5, hour: 9, minute: 30))
        let daily = try XCTUnwrap(RecipeSchedule.next(hour: 11, minute: 0, weekdays: [], after: friday, calendar: calendar)); XCTAssertEqual(calendar.component(.day, from: daily), 2)
    }

    func testRealHostActions() async throws {
        let h = try Harness { $0.windowGap = 0 }
        let a = h.system.add("com.example.a", "A", CGRect(x: 5, y: 50, width: 400, height: 400), pid: 1); h.system.focused = a.id
        let app = AppRef(bundleID: "com.example.a", name: "A")
        var recipe = Recipe(name: "All", actions: [
            step(.applyLayout), step(.minimizeWindow) { $0.app = app }, step(.restoreWindow) { $0.app = app }, step(.startKeepAwake) { $0.seconds = 60 },
            step(.stopKeepAwake), step(.startTimer) { $0.seconds = 60 }, step(.notify) { $0.text = "Hi" }, step(.parkWindow) { $0.app = app }, step(.restoreParked),
            step(.startSession) { $0.text = "S" }, step(.returnToPrevious), step(.moveToDisplay) { $0.app = app },
        ])
        recipe.stopOnError = false
        let run = await RecipeRunner(host: h.model).run(recipe) { _ in }
        XCTAssertEqual(run.steps.dropLast().filter { $0 != .done }.count, 0, "\(run.steps)")
        XCTAssertEqual(run.steps.last, .failed("Only one display is connected.")); XCTAssertEqual(h.notifier.posts.last?.body, "Hi"); XCTAssertTrue(h.power.held.isEmpty)
    }

    func testTemplatesAreStructurallyValid() {
        XCTAssertEqual(RecipeTemplates.all.count, 6)
        for recipe in RecipeTemplates.all { XCTAssertNil(RecipeValidator.structuralProblem(recipe)); XCTAssertTrue(RecipeValidator.problems(in: recipe, host: FakeHost()).isEmpty, recipe.name) }
    }
}

@MainActor
final class WaitingTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wait-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func begin(_ h: Harness, _ target: WaitTarget, _ edit: (inout WaitOptions) -> Void = { _ in }) -> UUID {
        var options = WaitOptions(); edit(&options)
        let session = WaitSession(name: "Test", target: target, options: options); h.model.waiting.begin(session); return session.id
    }
    private func session(_ h: Harness, _ id: UUID) -> WaitSession? { h.model.waiting.sessions.first { $0.id == id } }

    func testTimerCompletesAndReleasesAssertion() async throws {
        let h = try Harness()
        let id = begin(h, .duration(seconds: 0.2)); XCTAssertEqual(h.power.held.count, 1)
        let done = await eventually { self.session(h, id)?.state == .completed }; XCTAssertTrue(done)
        XCTAssertTrue(h.power.held.isEmpty); XCTAssertEqual(h.notifier.posts.count, 1)
    }

    func testAssertionsReleasedOnEveryPath() throws {
        let h = try Harness()
        let a = begin(h, .manual), b = begin(h, .manual) { $0.preventDisplaySleep = true }
        XCTAssertEqual(h.power.held.count, 3)
        h.model.waiting.markComplete(a); XCTAssertEqual(h.power.held.count, 2)
        h.model.waiting.cancel(b); XCTAssertTrue(h.power.held.isEmpty)
        let failed = begin(h, .fileStable(path: "/nonexistent/file", seconds: 1)); XCTAssertEqual(session(h, failed)?.state, .failed); XCTAssertTrue(h.power.held.isEmpty)
        _ = begin(h, .manual); h.model.settings.value.enabledModules.remove(.waiting); XCTAssertTrue(h.power.held.isEmpty)
        h.model.settings.value.enabledModules.insert(.waiting); _ = begin(h, .manual); h.model.shutdown(); XCTAssertTrue(h.power.held.isEmpty)
    }

    func testBatteryRules() throws {
        let h = try Harness()
        let id = begin(h, .manual) { $0.minimumBattery = 20 }
        h.power.status = PowerStatus(onPower: false, percent: 15); h.model.power.refresh()
        XCTAssertTrue(h.power.held.isEmpty); XCTAssertTrue(h.model.waiting.batteryPaused.contains(id)); XCTAssertEqual(session(h, id)?.state, .waiting)
        h.model.waiting.setOverride(id, true); XCTAssertEqual(h.power.held.count, 1)
        h.model.waiting.setOverride(id, false); h.power.status = PowerStatus(onPower: true, percent: 15); h.model.power.refresh(); XCTAssertEqual(h.power.held.count, 1)
        var options = WaitOptions(); options.onlyOnPower = true; XCTAssertFalse(WaitingManager.allowsAwake(options, PowerStatus(onPower: false, percent: 90)))
    }

    func testMaximumDuration() async throws {
        let h = try Harness()
        let id = begin(h, .manual) { $0.maximumDuration = 0.2 }
        let ended = await eventually { self.session(h, id)?.state == .cancelled }; XCTAssertTrue(ended); XCTAssertTrue(session(h, id)!.outcome.contains("not observed"))
    }

    func testProcessExit() async throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/sleep"); process.arguments = ["0.5"]; try process.run()
        let identity = try XCTUnwrap(ProcessService.identity(pid: process.processIdentifier)); XCTAssertEqual(identity.name, "sleep")
        let h = try Harness()
        let id = begin(h, .process(identity))
        var reused = identity; reused.startTime -= 1
        let old = begin(h, .process(reused)); XCTAssertEqual(session(h, old)?.state, .completed, "a reused PID is a different process")
        XCTAssertEqual(session(h, id)?.state, .waiting)
        let done = await eventually { self.session(h, id)?.state == .completed }; XCTAssertTrue(done)
    }

    func testFileAppearsAndReachesSize() async throws {
        let h = try Harness(), dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("export.bin")
        let appears = begin(h, .fileAppears(path: file.path)), size = begin(h, .fileReachesSize(path: file.path, bytes: 1000))
        await pause(0.1); try Data(count: 10).write(to: file)
        let one = await eventually { self.session(h, appears)?.state == .completed }; XCTAssertTrue(one); XCTAssertEqual(session(h, size)?.state, .waiting)
        let handle = try FileHandle(forWritingTo: file); try handle.seekToEnd(); try handle.write(contentsOf: Data(count: 2000)); try handle.close()
        let two = await eventually { self.session(h, size)?.state == .completed }; XCTAssertTrue(two)
    }

    func testFileStableWaitsForWritesToStop() async throws {
        let h = try Harness(), dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("render.mov"); try Data(count: 1).write(to: file)
        let id = begin(h, .fileStable(path: file.path, seconds: 0.6))
        let handle = try FileHandle(forWritingTo: file); try handle.seekToEnd()
        for _ in 0..<5 { try handle.write(contentsOf: Data(count: 100)); await pause(0.25) }
        XCTAssertEqual(session(h, id)?.state, .waiting); try handle.close()
        let done = await eventually { self.session(h, id)?.state == .completed }; XCTAssertTrue(done)
    }

    func testDownloadIgnoresPartialFiles() async throws {
        let h = try Harness(), dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try Data(count: 1).write(to: dir.appendingPathComponent("old.zip"))
        let id = begin(h, .download(folder: dir.path, seconds: 0.4))
        let partial = dir.appendingPathComponent("movie.zip.crdownload"); try Data(count: 5).write(to: partial)
        await pause(0.9); XCTAssertEqual(session(h, id)?.state, .waiting)
        try FileManager.default.moveItem(at: partial, to: dir.appendingPathComponent("movie.zip"))
        let done = await eventually { self.session(h, id)?.state == .completed }; XCTAssertTrue(done); XCTAssertTrue(session(h, id)!.outcome.contains("movie.zip"))
    }

    func testManyConcurrentSessions() async throws {
        let h = try Harness()
        for _ in 0..<200 { _ = begin(h, .duration(seconds: 0.3)) { $0.notify = false } }
        XCTAssertEqual(h.power.held.count, 200)
        let done = await eventually(10) { h.model.waiting.active.isEmpty }; XCTAssertTrue(done); XCTAssertTrue(h.power.held.isEmpty)
    }

    func testRealPowerAssertionCreatesAndReleases() throws {
        let real = IOKitAssertions(); let id = try XCTUnwrap(real.create(display: false, reason: "PaneHarbor test")); real.release(id)
    }

    func testWorkspaceKeepAwakeFollowsWorkspace() async throws {
        let h = try Harness()
        let a = h.model.workspaces.create(name: "A"), b = h.model.workspaces.create(name: "B")
        h.model.workspaces.edit(a.id) { $0.keepAwake = true }
        await h.model.workspaces.activate(a.id); XCTAssertEqual(h.power.held.count, 1)
        await h.model.workspaces.activate(b.id); XCTAssertTrue(h.power.held.isEmpty)
    }
}
