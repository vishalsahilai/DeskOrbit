// Exercises the real services against disposable TextEdit windows. Run with scripts/integration.sh.
// It moves and minimizes windows, so it only runs on CI machines or when explicitly allowed.
import AppKit
import ApplicationServices
import Carbon.HIToolbox
@testable import PaneHarborCore

@MainActor
enum Integration {
    static var passed = 0, failed = 0
    static func check(_ condition: Bool, _ name: String, _ detail: String = "") {
        if condition { passed += 1; print("PASS  \(name)") } else { failed += 1; print("FAIL  \(name)  \(detail)") }
    }

    /// Moves a window from outside PaneHarbor's services, the way a user's drag would.
    static func dragExternally(pid: Int32, title: String, by dx: CGFloat) {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value)
        for window in value as? [AXUIElement] ?? [] {
            var name: CFTypeRef?, position: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &name)
            guard (name as? String)?.hasPrefix(title) == true, AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success else { continue }
            var point = CGPoint.zero; AXValueGetValue(position as! AXValue, .cgPoint, &point); point.x += dx
            if let new = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, new) }
        }
    }

    static func text(of pid: Int32, title: String) -> String {
        func children(_ e: AXUIElement) -> [AXUIElement] { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v); return v as? [AXUIElement] ?? [] }
        func find(_ e: AXUIElement, _ depth: Int) -> String? {
            var role: CFTypeRef?, value: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role)
            if role as? String == kAXTextAreaRole { AXUIElementCopyAttributeValue(e, kAXValueAttribute as CFString, &value); return value as? String }
            return depth > 6 ? nil : children(e).lazy.compactMap { find($0, depth + 1) }.first
        }
        for window in children(AXUIElementCreateApplication(pid)) {
            var name: CFTypeRef?; AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &name)
            if (name as? String)?.hasPrefix(title) == true { return find(window, 0) ?? "" }
        }
        return ""
    }

    static func until(_ seconds: Double = 8, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if await condition() { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
        return await condition()
    }

    /// Separates a slow or missing desktop from a fault in PaneHarbor by asking macOS directly, without a time limit.
    static func diagnose(_ pid: Int32) {
        let onScreen = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 30)
        let started = Date()
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        print("INFO  Window server lists \(onScreen.count) windows. Accessibility status \(status.rawValue), \((value as? [AXUIElement])?.count ?? 0) windows, answered in \(Date().timeIntervalSince(started)) s")
    }

    static func run(_ folder: URL) async throws {
        guard AXIsProcessTrusted() else { print("SKIPPED: this machine does not allow Accessibility for the test process"); exit(2) }
        let files = ["harbor-one.txt", "harbor-two.txt"].map { folder.appendingPathComponent($0) }
        for file in files { try Data("Sample\n".utf8).write(to: file) }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let app = try await NSWorkspace.shared.open(files, withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        let pid = app.processIdentifier

        let model = try AppModel(dataDirectory: folder.appendingPathComponent("profile"), defaults: UserDefaults(suiteName: folder.appendingPathComponent("Preferences").path)!, dependencies: .live())
        model.settings.value.windowGap = 0
        model.launch()
        func open() async -> [LiveWindow] { await model.windows.refresh().filter { $0.id.pid == pid && $0.ref.title.hasPrefix("harbor-") }.sorted { $0.ref.title < $1.ref.title } }
        let started = Date()
        let found = await until(60) { await open().count == 2 }
        print("INFO  Windows appeared after \(Format.duration(Date().timeIntervalSince(started)))")
        if !found { diagnose(pid) }
        check(found, "Finds real windows", "\(await model.windows.refresh().map(\.ref.appName))")
        guard found else { return }
        var list = await open()
        let (one, two) = (list[0], list[1])
        func frame(_ w: LiveWindow) async -> CGRect { await model.windows.system.window(w.id)?.ref.frame ?? .zero }
        func minimized(_ w: LiveWindow) async -> Bool { await model.windows.system.window(w.id)?.ref.minimized ?? false }
        check(one.ref.documentURL?.contains("harbor-one") == true, "Reads the document of a window")
        let area = model.windows.displays.displays[0].visibleFrame

        guard let group = model.groups.create(name: "Pair", windows: [one, two]) else { return }
        await model.groups.apply(.leftRight, to: group.id)
        let left = await frame(one), right = await frame(two)
        check(abs(left.width - area.width / 2) < 12 && abs(right.minX - area.midX) < 12, "Applies a split layout", "\(left) \(right) in \(area)")
        await model.history.undo()
        check(Geometry.approximatelyEqual(await frame(one), one.ref.frame, tolerance: 6), "Undoes a layout", "\(await frame(one)) expected \(one.ref.frame)")
        await model.history.redo()
        check(Geometry.approximatelyEqual(await frame(one), left, tolerance: 6), "Redoes a layout")

        let small = CGRect(x: area.minX + 40, y: area.minY + 60, width: 360, height: 300)
        await model.windows.apply([WindowChange(one, frame: small), WindowChange(two, frame: small.offsetBy(dx: 380, dy: 0))], kind: .move, title: "Prepare")
        model.groups.edit(group.id) { $0.linkedMove = true }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let before = await frame(two)
        for _ in 0..<5 { dragExternally(pid: pid, title: "harbor-one", by: 12); try await Task.sleep(nanoseconds: 40_000_000) }
        let followed = await until { abs(await frame(two).minX - before.minX - 60) < 6 }
        check(followed, "Moves linked windows together", "\(before) -> \(await frame(two))")
        let entries = model.history.stack.entries.count
        let recorded = await until { model.history.stack.entries.count == entries + 1 }
        check(recorded, "Records a linked drag as one change")
        model.groups.edit(group.id) { $0.linkedMove = false }

        model.settings.value.historyTracksExternal = true
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let count = model.history.stack.entries.count
        for _ in 0..<5 { dragExternally(pid: pid, title: "harbor-two", by: 5); try await Task.sleep(nanoseconds: 40_000_000) }
        let tracked = await until { model.history.stack.entries.count == count + 1 }
        check(tracked, "Records an outside move as one change", "\(model.history.stack.entries.count - count)")
        model.settings.value.historyTracksExternal = false

        let spot = await frame(one)
        await model.parking.park([one])
        check(await minimized(one), "Parks a window")
        await model.parking.restoreAll()
        let returned = await until { let down = await minimized(one), now = await frame(one); return !down && Geometry.approximatelyEqual(now, spot, tolerance: 6) }
        check(returned, "Restores a parked window in place", "expected \(spot)")

        await model.startSession(name: "Interruption")
        let down = [await minimized(one), await minimized(two)]
        check(down == [true, true], "Starts a temporary session")
        await model.sessions.returnToPrevious()
        let back = await until { let state = [await minimized(one), await minimized(two)]; return state == [false, false] }
        check(back, "Returns from a temporary session")

        list = await open()
        model.clipboard.destination = list.first { $0.id == one.id }
        model.clipboard.queue.mutate { $0 = [ClipItem(kind: .text, text: "pasted-by-bridge")] }
        await model.clipboard.pasteNext()
        let pasted = await until { text(of: pid, title: "harbor-one").contains("pasted-by-bridge") }
        check(pasted, "Pastes into the destination window", model.notice?.text ?? "")
        check(!text(of: pid, title: "harbor-two").contains("pasted-by-bridge"), "Leaves other windows alone")

        let combo = AppCommand.defaults[.showQueue]!
        check(model.hotkeys.active[.command(.showQueue)] == combo, "Registers a global shortcut")
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(combo.keyCode), keyDown: down); event?.flags = [.maskControl, .maskAlternate]; event?.post(tap: .cghidEventTap)
        }
        let fired = await until(3) { model.isQueueVisible }
        check(fired, "Responds to a global shortcut", "\(model.hotkeys.problems)")

        let workspace = model.workspaces.create(name: "Sample")
        await model.workspaces.captureArrangement(workspace.id)
        model.workspaces.edit(workspace.id) { w in w.apps.removeAll { $0.bundleID != "com.apple.TextEdit" }; w.windows.removeAll { !$0.title.hasPrefix("harbor-") }; w.pinned = files.map(FileRef.init(url:)); w.openItemsOnActivate = true }
        let saved = await frame(two)
        _ = try? await model.windows.system.setFrame(saved.offsetBy(dx: -30, dy: 30), of: two.id)
        await model.workspaces.activate(workspace.id)
        check(Geometry.approximatelyEqual(await frame(two), saved, tolerance: 6), "Switches workspace and restores positions", "\(await frame(two)) expected \(saved)")
        let real = PowerStatus.current(); check(real.onPower || real.percent != nil, "Reads the power source")
        await model.workspaces.deactivate()
        app.forceTerminate()
        let quit = await until { app.isTerminated }
        check(quit, "Test app closed")
        await model.workspaces.activate(workspace.id)
        let reopened = await until(15) { await model.windows.refresh().filter { $0.ref.title.hasPrefix("harbor-") }.count == 2 }
        check(reopened, "Reopens a closed app and its files")
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").forEach { $0.forceTerminate() }
        model.shutdown()
        check(model.power.owners.isEmpty, "Releases everything on shutdown")
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
guard ProcessInfo.processInfo.environment["CI"] != nil || ProcessInfo.processInfo.environment["PANEHARBOR_ALLOW_REAL_WINDOWS"] == "1" else {
    print("SKIPPED: this test moves real windows. Set PANEHARBOR_ALLOW_REAL_WINDOWS=1 to allow it on this Mac."); exit(2)
}
let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANEHARBOR_TEST_FOLDER"]!)
NSApplication.shared.setActivationPolicy(.accessory)
DispatchQueue.global().asyncAfter(deadline: .now() + 200) { print("FAIL  Timed out"); exit(1) }
Task { @MainActor in
    do { try await Integration.run(folder) } catch { Integration.check(false, "No unexpected error", "\(error)") }
    print("Integration: \(Integration.passed) passed, \(Integration.failed) failed")
    exit(Integration.failed == 0 && Integration.passed > 0 ? 0 : 1)
}
NSApplication.shared.run()
