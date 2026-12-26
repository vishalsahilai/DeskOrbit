import AppKit
import ScreenCaptureKit

@MainActor
public final class ParkingManager: ObservableObject {
    @Published public private(set) var parked: [ParkedWindow]
    /// Parked windows that are not open at the moment.
    @Published public private(set) var unavailable = Set<UUID>()
    /// Held in memory only, and only when the user enables previews.
    @Published public private(set) var thumbnails: [UUID: NSImage] = [:]
    private var live: [UUID: WindowID] = [:]
    private let windows: WindowService
    private let database: Database
    private let settings: SettingsStore
    private var timer: Timer?
    private var running = false
    var onListChange: (() -> Void)?
    var contextID: () -> String = { "default" }
    var onProblems: (([String]) -> Void)?

    public init(windows: WindowService, database: Database, settings: SettingsStore) {
        self.windows = windows; self.database = database; self.settings = settings
        parked = database.load(ParkedWindow.self, kind: .parked)
    }

    public func start() { running = true; Task { await reconcile() }; schedule() }
    public func stop() { running = false; timer?.invalidate(); timer = nil; windows.unsubscribe("parking"); thumbnails = [:] }

    /// Windows shown in the panel, limited to the current workspace when that option is on.
    public var visible: [ParkedWindow] {
        settings.value.parkingPerWorkspace ? parked.filter { $0.contextID == contextID() } : parked
    }

    public var categories: [String] { Array(Set(parked.map(\.category).filter { !$0.isEmpty })).sorted() }

    // MARK: Parking

    @discardableResult
    public func park(_ list: [LiveWindow], category: String = "", returnAfter seconds: Double? = nil) async -> [ParkedWindow] {
        var added: [ParkedWindow] = [], changes: [WindowChange] = []
        for candidate in list where !live.values.contains(candidate.id) {
            // The window may have moved since the caller listed it, and this position is the one restored later.
            guard let window = await windows.system.window(candidate.id) else { continue }
            guard window.canMinimize else { onProblems?(["\(window.ref.appName): \(WindowError.notMinimizable.localizedDescription)"]); continue }
            var item = ParkedWindow(ref: window.ref, contextID: contextID())
            item.category = category
            item.returnAt = seconds.map { Date().addingTimeInterval($0) }
            if settings.value.parkingThumbnails, let image = await Thumbnailer.capture(window) { thumbnails[item.id] = image }
            live[item.id] = window.id
            added.append(item)
            changes.append(WindowChange(window, minimized: true))
        }
        guard !added.isEmpty else { return [] }
        // Stored first: if the app quits now, the windows are listed again on the next launch.
        parked += added
        save()
        let name = added.count == 1 ? added[0].ref.appName : "\(added.count) windows"
        let report = await windows.apply(changes, kind: .parking, title: "Parked \(name)")
        // A window that refused to minimize was never parked.
        for item in added {
            guard let id = live[item.id] else { continue }
            if await windows.system.window(id)?.ref.minimized != true { forget(item.id) }
        }
        if !report.problems.isEmpty { onProblems?(report.problems) }
        observe(); schedule()
        return added.filter { item in parked.contains { $0.id == item.id } }
    }

    public func parkCurrent() async {
        guard let window = await windows.system.focusedWindow() else {
            onProblems?([windows.system.isTrusted ? "There is no window in front to park." : WindowError.notTrusted.localizedDescription])
            return
        }
        await park([window])
    }

    // MARK: Restoring

    public func restore(_ id: UUID) async { await restore([id]) }
    public func restoreAll() async { await restore(visible.map(\.id)) }

    /// Returns windows to where they were, or into a layout when one is given.
    public func restore(_ ids: [UUID], layout: LayoutPreset? = nil) async {
        let items = parked.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        await reconcile()
        let screens = windows.displays.displays
        var changes: [WindowChange] = [], done: [UUID] = []
        for item in items {
            guard let id = live[item.id], let window = await windows.system.window(id) else { continue }
            let frame = Geometry.restoredFrame(item.ref.frame, savedDisplay: item.ref.display, displays: screens)
            changes.append(WindowChange(window, frame: frame, minimized: false, hidden: false))
            done.append(item.id)
        }
        if let layout, let first = changes.first, let area = Geometry.display(for: first.frame ?? .zero, in: screens)?.visibleFrame {
            let frames = Geometry.layout(layout, count: changes.count, in: area, gap: settings.value.windowGap)
            for (index, frame) in frames.enumerated() { changes[index].frame = frame }
        }
        done.forEach(forget)
        let report = await windows.apply(changes, kind: .parking, title: changes.count == 1 ? "Restored \(changes[0].window.ref.appName)" : "Restored \(changes.count) windows")
        if let last = changes.last { try? await windows.system.focus(last.window.id) }
        var problems = report.problems
        let missing = items.count - done.count
        if missing > 0 { problems.append("\(missing) parked window\(missing == 1 ? " is" : "s are") not open.") }
        if !problems.isEmpty { onProblems?(problems) }
    }

    /// Removes an entry without touching the window, which stays minimized in the Dock.
    public func forget(_ id: UUID) {
        parked.removeAll { $0.id == id }
        live[id] = nil; thumbnails[id] = nil; unavailable.remove(id)
        save(); observe(); schedule()
    }

    public func edit(_ id: UUID, _ body: (inout ParkedWindow) -> Void) {
        guard let index = parked.firstIndex(where: { $0.id == id }) else { return }
        body(&parked[index])
        save(); schedule()
    }

    public func move(from offsets: IndexSet, to destination: Int) {
        parked.move(fromOffsets: offsets, toOffset: destination)
        save()
    }

    func clearThumbnails() { thumbnails = [:] }

    // MARK: Tracking

    /// Reconnects saved entries with open windows, for example after a relaunch.
    func reconcile() async {
        guard !parked.isEmpty, windows.system.isTrusted else { observe(); return }
        let open = await windows.refresh()
        let ids = Set(open.map(\.id))
        live = live.filter { ids.contains($0.value) }
        let lost = parked.filter { live[$0.id] == nil }
        let taken = Set(live.values)
        let match = WindowMatcher.match(lost.map(\.ref), in: open.filter { !taken.contains($0.id) && $0.ref.minimized })
        for (index, window) in match { live[lost[index].id] = window.id }
        let missing = Set(parked.map(\.id)).subtracting(live.keys)
        if missing != unavailable { unavailable = missing }
        observe()
    }

    private func observe() {
        guard running, !live.isEmpty else { windows.unsubscribe("parking"); return }
        windows.subscribe("parking", scope: .pids(Set(live.values.map(\.pid)))) { [weak self] in self?.handle($0) }
    }

    func handle(_ event: WindowEvent) {
        switch event {
        case .closed(let id):
            if let item = live.first(where: { $0.value == id })?.key { forget(item) }
        case .restored(let id):
            // The user brought the window back from the Dock.
            if let item = live.first(where: { $0.value == id })?.key { forget(item) }
        case .appTerminated(let pid):
            for (item, id) in live where id.pid == pid { live[item] = nil; unavailable.insert(item) }
        default: break
        }
    }

    private func schedule() {
        timer?.invalidate(); timer = nil
        guard running, let next = parked.compactMap(\.returnAt).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(0.1, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let due = self.parked.filter { ($0.returnAt ?? .distantFuture) <= Date() }.map(\.id)
                due.forEach { id in self.edit(id) { $0.returnAt = nil } }
                Task { await self.restore(due) }
            }
        }
    }

    private func save() { database.replaceAll(parked, kind: .parked); onListChange?() }
    func reset() { stop(); parked = []; live = [:]; unavailable = []; running = true }
}

/// Takes one still image of one window when it is parked. Nothing is captured continuously.
enum Thumbnailer {
    @MainActor
    static func capture(_ window: LiveWindow) async -> NSImage? {
        guard #available(macOS 14.0, *), CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        let candidates = content.windows.filter { $0.owningApplication?.processID == window.id.pid }
        guard let match = candidates.first(where: { Geometry.approximatelyEqual($0.frame, window.ref.frame) }) else { return nil }
        let configuration = SCStreamConfiguration()
        let scale = min(1, 480 / max(match.frame.width, 1))
        configuration.width = Int(match.frame.width * scale)
        configuration.height = Int(match.frame.height * scale)
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: match), configuration: configuration) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
