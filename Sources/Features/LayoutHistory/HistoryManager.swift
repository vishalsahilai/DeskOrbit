import Foundation

public enum HistoryKind: String, Codable, CaseIterable, Identifiable {
    case move, layout, group, workspace, session, parking, recipe, external
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .move: return "Moves"
        case .layout: return "Layouts"
        case .group: return "Groups"
        case .workspace: return "Workspaces"
        case .session: return "Sessions"
        case .parking: return "Parking"
        case .recipe: return "Recipes"
        case .external: return "Other apps"
        }
    }
}

public struct HistoryChange: Codable, Hashable {
    public var window: WindowRef
    public var before: WindowState
    public var after: WindowState
    public init(window: WindowRef, before: WindowState, after: WindowState) {
        self.window = window; self.before = before; self.after = after
    }
}

public struct HistoryEntry: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var date = Date()
    public var kind: HistoryKind
    public var title: String
    public var changes: [HistoryChange]
    public init(kind: HistoryKind, title: String, changes: [HistoryChange]) {
        self.kind = kind; self.title = title; self.changes = changes
    }
}

/// A bounded undo and redo list. Entries before `cursor` are applied; the rest can be redone.
public struct HistoryStack {
    public private(set) var entries: [HistoryEntry] = []
    public private(set) var cursor = 0
    public var limit: Int { didSet { trim() } }

    public init(entries: [HistoryEntry] = [], limit: Int) {
        self.entries = entries; cursor = entries.count; self.limit = limit
        trim()
    }

    public var undoEntry: HistoryEntry? { cursor > 0 ? entries[cursor - 1] : nil }
    public var redoEntry: HistoryEntry? { cursor < entries.count ? entries[cursor] : nil }

    /// Ignores empty entries and exact repeats of the latest entry.
    @discardableResult
    public mutating func push(_ entry: HistoryEntry) -> Bool {
        let real = entry.changes.filter { $0.before != $0.after }
        guard !real.isEmpty else { return false }
        if let last = undoEntry, last.changes == real, cursor == entries.count { return false }
        var entry = entry
        entry.changes = real
        entries.removeSubrange(cursor...)
        entries.append(entry)
        cursor = entries.count
        trim()
        return true
    }

    public mutating func stepBack() { if cursor > 0 { cursor -= 1 } }
    public mutating func stepForward() { if cursor < entries.count { cursor += 1 } }

    public mutating func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index)
        if index < cursor { cursor -= 1 }
    }

    public mutating func removeAll() { entries = []; cursor = 0 }

    public mutating func expire(before date: Date) {
        for entry in entries where entry.date < date { remove(entry.id) }
    }

    private mutating func trim() {
        let extra = entries.count - max(1, limit)
        if extra > 0 { entries.removeFirst(extra); cursor = max(0, cursor - extra) }
    }
}

@MainActor
public final class HistoryManager: ObservableObject {
    @Published public private(set) var stack: HistoryStack
    @Published public private(set) var isApplying = false
    private let windows: WindowService
    private let database: Database
    private let settings: SettingsStore
    private var liveIDs: [UUID: [WindowID]] = [:]
    private var baseline: [WindowID: WindowRef] = [:]
    private var pending: [WindowID: WindowRef] = [:]
    private var commitTask: Task<Void, Never>?
    private var running = false
    /// Linked groups record their own drags, so those windows are skipped here.
    var isManagedElsewhere: (WindowID) -> Bool = { _ in false }
    var onProblems: (([String]) -> Void)?
    var debounce: UInt64 = 700_000_000

    public init(windows: WindowService, database: Database, settings: SettingsStore) {
        self.windows = windows; self.database = database; self.settings = settings
        stack = HistoryStack(entries: database.load(HistoryEntry.self, kind: .history), limit: settings.value.historyLimit)
        stack.expire(before: Date().addingTimeInterval(-Double(settings.value.historyDays) * 86_400))
    }

    public func start() {
        running = true
        windows.recorder = { [weak self] kind, title, report in self?.record(kind, title, report) }
        settingsChanged()
    }

    public func stop() {
        running = false
        windows.recorder = nil
        windows.unsubscribe("history")
        commitTask?.cancel(); pending = [:]; baseline = [:]
    }

    public func settingsChanged() {
        if stack.limit != settings.value.historyLimit { stack.limit = settings.value.historyLimit; persist() }
        let old = stack.entries.count
        stack.expire(before: Date().addingTimeInterval(-Double(settings.value.historyDays) * 86_400))
        if stack.entries.count != old { persist() }
        guard running, settings.value.historyTracksExternal else {
            windows.unsubscribe("history"); baseline = [:]; pending = [:]
            return
        }
        Task { [weak self, windows] in
            let open = await windows.refresh()
            guard let self else { return }
            for window in open { self.baseline[window.id] = window.ref }
            windows.subscribe("history", scope: .all) { [weak self] in self?.handle($0) }
        }
    }

    func record(_ kind: HistoryKind, _ title: String, _ report: ChangeReport) {
        guard running, !isApplying else { return }
        let entry = HistoryEntry(kind: kind, title: title, changes: report.changes)
        if stack.push(entry) { liveIDs[entry.id] = report.liveIDs }
        for (id, change) in zip(report.liveIDs, report.changes) { baseline[id] = change.window }
        persist()
    }

    // MARK: External changes

    func handle(_ event: WindowEvent) {
        if case .closed(let id) = event { baseline[id] = nil; pending[id] = nil; return }
        if case .created = event {
            Task { for window in await windows.refresh() where baseline[window.id] == nil { baseline[window.id] = window.ref } }
            return
        }
        guard let id = event.windowID, !isApplying, !isManagedElsewhere(id), !windows.isOwnChange(id) else { return }
        if pending[id] == nil { pending[id] = baseline[id] }
        // One drag produces many events; only the state after they stop is recorded.
        commitTask?.cancel()
        commitTask = Task { [debounce] in
            try? await Task.sleep(nanoseconds: debounce)
            if !Task.isCancelled { await commitExternal() }
        }
    }

    private func commitExternal() async {
        let work = pending
        pending = [:]
        var report = ChangeReport()
        for (id, before) in work {
            guard let now = await windows.system.window(id)?.ref else { continue }
            baseline[id] = now
            guard !windows.isOwnChange(id, frame: now.frame) else { continue }
            report.changes.append(HistoryChange(window: now, before: WindowState(before), after: WindowState(now)))
            report.liveIDs.append(id)
        }
        let name = report.changes.count == 1 ? report.changes[0].window.appName : "\(report.changes.count) windows"
        record(.external, "Adjusted \(name)", report)
    }

    // MARK: Undo and redo

    public func undo() async {
        guard !isApplying, let entry = stack.undoEntry else { return }
        await apply(entry, useBefore: true)
        stack.stepBack()
    }

    public func redo() async {
        guard !isApplying, let entry = stack.redoEntry else { return }
        await apply(entry, useBefore: false)
        stack.stepForward()
    }

    /// Applies one entry's result as a new, undoable change.
    public func restore(_ entry: HistoryEntry, before: Bool = false) async {
        guard !isApplying else { return }
        let report = await transform(entry, useBefore: before, record: true)
        onProblems?(report)
    }

    private func apply(_ entry: HistoryEntry, useBefore: Bool) async {
        isApplying = true
        defer { isApplying = false }
        onProblems?(await transform(entry, useBefore: useBefore, record: false))
    }

    private func transform(_ entry: HistoryEntry, useBefore: Bool, record: Bool) async -> [String] {
        let live = await windows.refresh()
        let known = liveIDs[entry.id]
        let matches = WindowMatcher.match(entry.changes.map(\.window), in: live)
        let screens = windows.displays.displays
        var missing = 0
        let changes = entry.changes.enumerated().compactMap { index, change -> WindowChange? in
            let exact = known.flatMap { ids in index < ids.count ? live.first { $0.id == ids[index] } : nil }
            guard let window = exact ?? matches[index] else { missing += 1; return nil }
            let state = useBefore ? change.before : change.after
            let frame = Geometry.restoredFrame(state.frame, savedDisplay: state.display, displays: screens)
            return WindowChange(window, frame: state.minimized ? nil : frame, minimized: state.minimized, hidden: state.hidden)
        }
        var problems = await windows.apply(changes, kind: entry.kind, title: "Restored “\(entry.title)”", record: record).problems
        for change in changes { if let now = await windows.system.window(change.window.id) { baseline[now.id] = now.ref } }
        if missing > 0 { problems.append("\(missing) window\(missing == 1 ? " is" : "s are") no longer open.") }
        return problems
    }

    public func remove(_ id: UUID) { stack.remove(id); liveIDs[id] = nil; persist() }
    public func clear() { stack.removeAll(); liveIDs = [:]; persist() }

    private func persist() {
        let ids = Set(stack.entries.map(\.id))
        liveIDs = liveIDs.filter { ids.contains($0.key) }
        database.replaceAll(stack.entries, kind: .history)
    }
}
