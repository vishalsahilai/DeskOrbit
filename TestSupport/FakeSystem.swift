import CoreGraphics
import Foundation
@testable import PaneHarborCore

/// Carbon, which XCTest imports, has an old type with the same name.
typealias WindowRef = PaneHarborCore.WindowRef

/// An in-memory desktop with fictional windows. Shared by the unit tests and the screenshot tool.
@MainActor
final class FakeWindowSystem: WindowSystem {
    nonisolated(unsafe) var trusted = true
    nonisolated var isTrusted: Bool { trusted }
    var list: [LiveWindow] = []
    var focused: WindowID?
    var minimumSizes: [WindowID: CGSize] = [:]
    var frameCalls = 0
    var observed: Set<Int32> = []
    var hiddenPIDs: Set<Int32> = []
    /// When false, focusing another window has no effect.
    var focusWorks = true
    private var handler: (@MainActor (WindowEvent) -> Void)?
    private var serial = 0
    let screens: FakeDisplays

    init(screens: FakeDisplays) { self.screens = screens }

    @discardableResult
    func add(_ bundle: String, _ title: String, _ frame: CGRect, pid: Int32, app: String? = nil, minimizable: Bool = true) -> LiveWindow {
        serial += 1
        let ref = WindowRef(bundleID: bundle, appName: app ?? bundle.components(separatedBy: ".").last!.capitalized, title: title, frame: frame,
                            display: Geometry.display(for: frame, in: screens.displays))
        let window = LiveWindow(id: WindowID(pid: pid, serial: serial), ref: ref, canMinimize: minimizable)
        list.append(window)
        return window
    }

    func remove(_ id: WindowID) { list.removeAll { $0.id == id }; handler?(.closed(id)) }
    func rename(_ id: WindowID, _ title: String) { edit(id) { $0.title = title } }
    func frame(_ id: WindowID) -> CGRect? { list.first { $0.id == id }?.ref.frame }
    func isMinimized(_ id: WindowID) -> Bool { list.first { $0.id == id }?.ref.minimized ?? false }

    /// Moves a window the way a user would, producing an event.
    func userMoves(_ id: WindowID, to frame: CGRect) {
        let old = self.frame(id)
        edit(id) { $0.frame = frame }
        handler?(old?.size == frame.size ? .moved(id) : .resized(id))
    }
    func userRestores(_ id: WindowID) { edit(id) { $0.minimized = false }; handler?(.restored(id)) }

    private func edit(_ id: WindowID, _ body: (inout WindowRef) -> Void) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        body(&list[index].ref)
        list[index].ref.display = Geometry.display(for: list[index].ref.frame, in: screens.displays)
    }

    func windows() async -> [LiveWindow] { trusted ? list : [] }
    func window(_ id: WindowID) async -> LiveWindow? { list.first { $0.id == id } }
    func focusedWindow() async -> LiveWindow? { list.first { $0.id == focused } }
    func setFrame(_ frame: CGRect, of id: WindowID) async throws -> CGRect {
        guard list.contains(where: { $0.id == id }) else { throw WindowError.windowGone }
        frameCalls += 1
        var frame = frame
        if let minimum = minimumSizes[id] { frame.size = CGSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height)) }
        edit(id) { $0.frame = frame }
        handler?(.moved(id))
        return frame
    }
    func setMinimized(_ minimized: Bool, of id: WindowID) async throws {
        guard let window = list.first(where: { $0.id == id }) else { throw WindowError.windowGone }
        guard window.canMinimize else { throw WindowError.notMinimizable }
        edit(id) { $0.minimized = minimized }
        handler?(minimized ? .minimized(id) : .restored(id))
    }
    func focus(_ id: WindowID) async throws { if focusWorks { focused = id } }
    func setAppHidden(_ hidden: Bool, pid: Int32) async {
        if hidden { hiddenPIDs.insert(pid) } else { hiddenPIDs.remove(pid) }
        for window in list where window.id.pid == pid { edit(window.id) { $0.hidden = hidden } }
    }
    func observe(pids: Set<Int32>, handler: @escaping @MainActor (WindowEvent) -> Void) async {
        observed = pids
        self.handler = pids.isEmpty ? nil : handler
    }
}

final class FakeDisplays: DisplayProviding {
    static let main = DisplayInfo(id: "main", name: "Built-in Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  visibleFrame: CGRect(x: 0, y: 33, width: 1512, height: 871), isMain: true)
    static let external = DisplayInfo(id: "external", name: "External Display", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                      visibleFrame: CGRect(x: 1512, y: 25, width: 2560, height: 1415), isMain: false)
    nonisolated(unsafe) var stored: [DisplayInfo]
    @MainActor var displays: [DisplayInfo] { stored }
    init(_ displays: [DisplayInfo] = [FakeDisplays.main]) { stored = displays }
}

final class FakeApps: AppControlling {
    nonisolated(unsafe) var running: Set<String> = []
    nonisolated(unsafe) var missing: Set<String> = []
    nonisolated(unsafe) var launched: [String] = []
    nonisolated(unsafe) var opened: [URL] = []
    nonisolated(unsafe) var onLaunch: (@MainActor (String) -> Void)?
    @MainActor func isRunning(_ bundleID: String) -> Bool { running.contains(bundleID) }
    @MainActor func isInstalled(_ bundleID: String) -> Bool { !missing.contains(bundleID) }
    @MainActor func launch(_ bundleID: String) async throws {
        if missing.contains(bundleID) { throw WindowError.unsupported("Not installed") }
        launched.append(bundleID); running.insert(bundleID)
        onLaunch?(bundleID)
    }
    @MainActor func open(_ url: URL) async throws { opened.append(url) }
}

final class FakePasteboard: PasteboardAccess {
    nonisolated(unsafe) var count = 0
    nonisolated(unsafe) var currentTypes: Set<String> = []
    nonisolated(unsafe) var item: ClipItem?
    nonisolated(unsafe) var written: [[ClipItem]] = []
    @MainActor var changeCount: Int { count }
    @MainActor var types: Set<String> { currentTypes }
    @MainActor func read() -> ClipItem? { item }
    @MainActor func write(_ items: [ClipItem], keepFormatting: Bool) {
        count += 1; written.append(items); item = items.first; currentTypes = [ClipboardRules.ownType]
    }
    func copy(_ text: String, types: Set<String> = ["public.utf8-plain-text"]) {
        count += 1; item = ClipItem(kind: .text, text: text); currentTypes = types
    }
}

final class FakePaste: PasteSimulating {
    nonisolated(unsafe) var presses = 0
    nonisolated(unsafe) var secure = false
    @MainActor var secureInput: Bool { secure }
    @MainActor func pressPaste() async -> Bool { presses += 1; return true }
}

final class FakeNotifier: Notifying {
    nonisolated(unsafe) var posts: [(title: String, body: String)] = []
    @MainActor func post(title: String, body: String, sound: Bool) { posts.append((title, body)) }
}

final class FakeHotkeys: HotkeyRegistering {
    nonisolated(unsafe) var taken: Set<KeyCombo> = []
    nonisolated(unsafe) var registered: [UInt32: KeyCombo] = [:]
    nonisolated(unsafe) var onPress: ((UInt32) -> Void)?
    func register(id: UInt32, combo: KeyCombo) -> Bool {
        if taken.contains(combo) { return false }
        registered[id] = combo; return true
    }
    func unregister(id: UInt32) { registered[id] = nil }
}

final class FakePower: PowerAsserting {
    nonisolated(unsafe) var held: Set<UInt32> = []
    nonisolated(unsafe) var created = 0
    nonisolated(unsafe) var status = PowerStatus(onPower: true, percent: 80)
    func create(display: Bool, reason: String) -> UInt32? { created += 1; held.insert(UInt32(created)); return UInt32(created) }
    func release(_ id: UInt32) { held.remove(id) }
}

/// Preferences that never reach the disk, so tests leave nothing in ~/Library/Preferences.
final class MemoryDefaults: UserDefaults {
    nonisolated(unsafe) private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// A complete app model running on fakes and a temporary database.
@MainActor
final class Harness {
    let displays: FakeDisplays
    let system: FakeWindowSystem
    let apps = FakeApps(), board = FakePasteboard(), paste = FakePaste(), notifier = FakeNotifier(), hotkeys = FakeHotkeys(), power = FakePower()
    let directory: URL
    let defaults: UserDefaults
    private(set) var model: AppModel { didSet { database = model.database } }
    nonisolated(unsafe) private var database: Database?

    init(displays list: [DisplayInfo] = [FakeDisplays.main], settings: (inout AppSettings) -> Void = { _ in }) throws {
        displays = FakeDisplays(list)
        system = FakeWindowSystem(screens: displays)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("paneharbor-tests-\(UUID().uuidString)")
        defaults = MemoryDefaults()
        var initial = AppSettings()
        initial.onboardingDone = true
        settings(&initial)
        defaults.set(try JSONEncoder().encode(initial), forKey: "settings")
        model = try Self.make(directory, defaults, displays, system, apps, board, paste, notifier, hotkeys, power)
        database = model.database
        model.launch()
    }

    /// Simulates quitting and opening the app again with the same data.
    func relaunch(cleanly: Bool = true) throws {
        if cleanly { model.shutdown() } else { model.database.flush() }
        model = try Self.make(directory, defaults, displays, system, apps, board, paste, notifier, hotkeys, power)
        model.launch()
    }

    private static func make(_ directory: URL, _ defaults: UserDefaults, _ displays: FakeDisplays, _ system: FakeWindowSystem, _ apps: FakeApps, _ board: FakePasteboard,
                             _ paste: FakePaste, _ notifier: FakeNotifier, _ hotkeys: FakeHotkeys, _ power: FakePower) throws -> AppModel {
        try AppModel(dataDirectory: directory, defaults: defaults, dependencies: .init(
            system: system, displays: displays, apps: apps, pasteboard: board, paste: paste, notifier: notifier, hotkeys: hotkeys,
            systemCombos: { [] }, power: power, powerStatus: { power.status }))
    }

    deinit { database?.flush(); try? FileManager.default.removeItem(at: directory) }
}

func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

/// Waits for a condition instead of sleeping for a fixed time.
@MainActor
func eventually(_ timeout: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline { if condition() { return true }; await pause(0.02) }
    return condition()
}
