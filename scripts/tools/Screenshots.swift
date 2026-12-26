// Runs the real PaneHarbor interface with fictional windows and data, and saves an image of each page.
// It never reads or controls the real desktop. The output folder comes from PANEHARBOR_SCREENSHOTS.
import AppKit
import SwiftUI
@testable import PaneHarborCore

@MainActor
enum Demo {
    static let displays = FakeDisplays([FakeDisplays.main])
    static let system = FakeWindowSystem(screens: displays)
    static let apps = FakeApps(), board = FakePasteboard(), power = FakePower()
    static let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PANEHARBOR_SCREENSHOTS"]!, isDirectory: true)

    static func dependencies() -> AppModel.Dependencies {
        .init(system: system, displays: displays, apps: apps, pasteboard: board, paste: FakePaste(), notifier: FakeNotifier(),
              hotkeys: FakeHotkeys(), systemCombos: { [] }, power: power, powerStatus: { PowerStatus(onPower: true, percent: 84) })
    }

    static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    static func seed(_ model: AppModel) async {
        let terminal = system.add("com.apple.Terminal", "server logs", rect(904, 33, 608, 430), pid: 102, app: "Terminal")
        let safari = system.add("com.apple.Safari", "Sample Store: Desk Lamps", rect(904, 467, 608, 437), pid: 103, app: "Safari")
        apps.running = ["com.apple.Terminal", "com.apple.Safari", "com.apple.Notes", "com.apple.mail", "com.apple.iCal", "com.apple.Preview", "com.apple.TextEdit"]
        let notes = system.add("com.apple.TextEdit", "Release plan", rect(0, 33, 900, 871), pid: 104, app: "TextEdit")
        await model.windows.refresh()
        let w = model.workspaces
        let coding = w.create(name: "Coding", icon: "chevron.left.forwardslash.chevron.right")
        await w.captureArrangement(coding.id)
        w.edit(coding.id) { $0.notes = "Finish the export screen, then review the sample data."; $0.urls = ["https://example.com/docs"]; $0.keepAwake = true }
        for (name, icon, color, list) in [("University", "graduationcap", "#0D9488", [("com.apple.Preview", "Preview", "Lecture 7.pdf"), ("com.apple.Notes", "Notes", "Seminar notes")]),
                                          ("Business", "briefcase", "#EA580C", [("com.apple.mail", "Mail", "Inbox"), ("com.apple.iCal", "Calendar", "Week")]),
                                          ("Personal", "house", "#DB2777", [("com.apple.Notes", "Notes", "Groceries")])] {
            let item = w.create(name: name, icon: icon, colorHex: color)
            w.edit(item.id) { value in
                value.apps = list.map { AppRef(bundleID: $0.0, name: $0.1) }
                value.windows = list.enumerated().map { i, app in WindowRef(bundleID: app.0, appName: app.1, title: app.2, frame: rect(Double(i) * 756, 33, list.count == 1 ? 1100 : 752, 871), display: FakeDisplays.main) }
            }
        }
        await w.activate(coding.id)
        model.clipboard.source = safari; model.clipboard.destination = notes
        model.settings.value.columnHeaders = ["Item", "Price"]; model.settings.value.includeHeaders = true; model.settings.value.transferMode = .tabRows
        model.clipboard.queue.mutate { items in
            for (i, text) in ["Brass desk lamp", "48.00", "Clip-on lamp", "19.50", "Floor lamp", "112.00"].enumerated() { items.append(ClipItem(kind: .text, text: text, column: i % 2)) }
        }
        model.clipboard.startBridge()
        if let group = model.groups.create(name: "Web project", windows: [notes, safari, terminal]) {
            model.groups.edit(group.id) { $0.linkedMove = true; $0.isSaved = true }
            await model.groups.apply(.leftRight, to: group.id); await model.groups.apply(.mainStack, to: group.id); await model.groups.swap(1, 2, in: group.id)
        }
        let mail = system.add("com.apple.mail", "Inbox", rect(200, 100, 900, 600), pid: 105, app: "Mail"), calendar = system.add("com.apple.iCal", "Week", rect(300, 120, 900, 600), pid: 106, app: "Calendar")
        let parked = await model.parking.park([mail, calendar])
        if let first = parked.first { model.parking.edit(first.id) { $0.category = "Later"; $0.returnAt = Date().addingTimeInterval(1800) } }
        for (index, recipe) in RecipeTemplates.all.enumerated() { var copy = recipe; copy.isFavorite = index < 2; model.recipes.save(copy) }
        var download = model.defaultWaitOptions(); download.preventDisplaySleep = false
        model.waiting.begin(WaitSession(name: "Sample render", target: .fileAppears(path: output.appendingPathComponent("render.mov").path), options: download))
        model.waiting.begin(WaitSession(name: "Tea timer", target: .duration(seconds: 240), options: download))
        let short = WaitSession(name: "Archive copy", target: .manual, options: download)
        model.waiting.begin(short); model.waiting.markComplete(short.id)
    }

    /// Runs the system tool, giving up after ten seconds.
    nonisolated static func screenshot(_ number: Int, _ name: String) {
        let folder = ProcessInfo.processInfo.environment["PANEHARBOR_SCREENSHOTS"]!
        let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); tool.arguments = ["-x", "-o", "-l\(number)", "\(folder)/\(name).png"]
        try? tool.run()
        for _ in 0..<200 where tool.isRunning { usleep(50_000) }
        if tool.isRunning { tool.terminate(); print("Capturing \(name) took too long") }
    }

    static func capture(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        let path = output.appendingPathComponent(name + ".png").path
        // The system tool includes materials and shadows but needs Screen Recording, which hosted CI machines have.
        if CGPreflightScreenCaptureAccess() {
            screenshot(window.windowNumber, name); return
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Opens the parking panel in its expanded state, using the app's own view.
    static func parkingPanel(_ model: AppModel) async {
        let state = ParkingPanelState(); state.expanded = true
        let host = NSHostingView(rootView: ParkingStrip(state: state).environmentObject(model).environmentObject(model.parking).environmentObject(model.settings))
        let panel = NSPanel(contentRect: NSRect(x: 200, y: 300, width: 250, height: 150), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.contentView = host; panel.orderFrontRegardless()
        await pause(0.8)
        capture(panel, "parking-panel"); panel.orderOut(nil)
    }

    /// Opens the real menu and captures its window. Menus cannot be drawn offscreen, so this needs Screen Recording.
    static func menu(_ model: AppModel) {
        guard CGPreflightScreenCaptureAccess() else { return }
        let menu = NSMenu(); menu.autoenablesItems = false
        StatusMenuController.build(model, into: menu) { title, symbol, enabled, _ in
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""); item.isEnabled = enabled
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return item
        }
        // The main thread is busy tracking the menu, so the capture runs on another one.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            if let found = windows.first(where: { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) }),
               let number = found[kCGWindowNumber as String] as? Int { screenshot(number, "menu-bar") }
            let modes = [RunLoop.Mode.eventTracking.rawValue, CFRunLoopMode.commonModes.rawValue as String] as CFArray
            CFRunLoopPerformBlock(CFRunLoopGetMain(), modes) { menu.cancelTracking() }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 300, y: 800), in: nil)
    }

    static func run() async {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = await eventually(15) { NSApp.windows.contains { $0.canBecomeMain && $0.isVisible } }
        guard let model = AppDelegate.current?.model, let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { print("No window", AppDelegate.current != nil, NSApp.windows); exit(1) }
        model.settings.value.appearance = .light
        window.setContentSize(NSSize(width: 1050, height: 700)); window.center(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        await pause(0.8)
        if let sheet = window.attachedSheet { capture(sheet, "onboarding") }
        model.settings.value.onboardingDone = true
        await seed(model)
        await pause(0.8)
        func pages(_ suffix: String, _ list: [(SidebarItem, String)]) async {
            for (item, name) in list { model.selection = item; model.notice = nil; await pause(0.9); capture(window, name + suffix) }
        }
        await pages("", [(.overview, "overview"), (.module(.workspaces), "workspaces"), (.module(.clipboard), "clipboard-bridge"), (.module(.groups), "window-groups"), (.module(.history), "layout-history"),
                         (.module(.parking), "window-parking"), (.module(.recipes), "recipes"), (.module(.waiting), "waiting-mode"), (.shortcuts, "shortcuts"), (.settings, "settings"), (.help, "help")])
        await parkingPanel(model)
        model.isQueueVisible = true; await pause(0.8)
        if let queue = NSApp.windows.first(where: { $0.title == "Clipboard Queue" }) { capture(queue, "clipboard-queue") }
        model.isQueueVisible = false
        await model.startSession(name: "University task", minutes: 25)
        model.notes = "Send the seminar outline before lunch."
        await model.startSession(name: "Quick business reply")
        await pages("", [(.module(.sessions), "temporary-sessions")])
        await model.returnToOriginal()
        model.settings.value.appearance = .dark
        await pages("-dark", [(.overview, "overview"), (.module(.workspaces), "workspaces"), (.module(.recipes), "recipes")])
        if window.minSize.width > 0 { model.settings.value.appearance = .light; window.setContentSize(NSSize(width: 820, height: 520)); await pages("-small", [(.overview, "overview"), (.module(.workspaces), "workspaces"), (.module(.clipboard), "clipboard-bridge"), (.module(.groups), "window-groups")]) }
        menu(model)
        print("Saved to \(output.path)")
        exit(0)
    }
}

@main
struct Screenshots {
    @MainActor static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 120) { print("Timed out"); exit(1) }
        AppDelegate.dependencies = { Demo.dependencies() }
        Task { await Demo.run() }
        PaneHarborApp.main()
    }
}
