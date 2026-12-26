import Foundation

@MainActor
public final class GroupManager: ObservableObject {
    @Published public private(set) var groups: [WindowGroup]
    /// Live windows for each group, in member order. Nil entries are not open.
    @Published public private(set) var live: [UUID: [WindowID?]] = [:]
    private let windows: WindowService
    private let database: Database
    private let settings: SettingsStore
    private var lastFrames: [WindowID: CGRect] = [:]
    private var pendingDrivers = Set<WindowID>()
    private var processing = false
    private var dragStart: [UUID: [WindowID: WindowRef]] = [:]
    private var commitTask: Task<Void, Never>?
    private var running = false
    var onProblems: (([String]) -> Void)?

    public init(windows: WindowService, database: Database, settings: SettingsStore) {
        self.windows = windows; self.database = database; self.settings = settings
        groups = database.load(WindowGroup.self, kind: .group)
    }

    public func start() { running = true; Task { await relink() } }
    public func stop() {
        running = false
        windows.unsubscribe("groups")
        commitTask?.cancel(); lastFrames = [:]; dragStart = [:]; pendingDrivers = []
    }

    // MARK: Editing

    @discardableResult
    public func create(name: String, windows selected: [LiveWindow]) -> WindowGroup? {
        guard selected.count >= 2 else { onProblems?(["Select at least two windows to make a group."]); return nil }
        let group = WindowGroup(name: name.isEmpty ? "Group \(groups.count + 1)" : name, members: selected.map(\.ref))
        groups.append(group)
        live[group.id] = selected.map(\.id)
        save()
        return group
    }

    public func edit(_ id: UUID, _ body: (inout WindowGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let old = groups[index]
        body(&groups[index])
        guard old != groups[index] else { return }
        save()
        if old.linkedMove != groups[index].linkedMove || old.linkedResize != groups[index].linkedResize { Task { await relink() } }
    }

    public func addWindow(_ window: LiveWindow, to id: UUID) {
        guard live[id]?.contains(window.id) != true else { onProblems?(["That window is already in the group."]); return }
        live[id, default: groups.first { $0.id == id }?.members.map { _ in nil } ?? []].append(window.id)
        edit(id) { $0.members.append(window.ref); $0.originals.append(window.ref); $0.customLayout = nil }
        Task { await relink() }
    }

    public func removeMember(_ index: Int, from id: UUID) {
        guard let group = groups.first(where: { $0.id == id }), group.members.indices.contains(index) else { return }
        if live[id]?.indices.contains(index) == true { live[id]?.remove(at: index) }
        edit(id) {
            $0.members.remove(at: index); $0.customLayout = nil
            if $0.originals.indices.contains(index) { $0.originals.remove(at: index) }
        }
        Task { await relink() }
    }

    /// Removes the group. Windows stay where they are.
    public func ungroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        live[id] = nil
        save()
        Task { await relink() }
    }

    /// Unsaved groups only last until the app quits.
    private func save() { database.replaceAll(groups.filter(\.isSaved), kind: .group) }

    // MARK: Resolving

    /// Finds the open windows of a group, preferring the exact windows seen earlier in this run.
    func resolve(_ id: UUID) async -> [(index: Int, window: LiveWindow)] {
        guard let group = groups.first(where: { $0.id == id }) else { return [] }
        let open = await windows.refresh()
        let known = live[id] ?? []
        var result: [Int: LiveWindow] = [:]
        for index in group.members.indices where index < known.count {
            if let wanted = known[index], let window = open.first(where: { $0.id == wanted }) { result[index] = window }
        }
        let rest = group.members.indices.filter { result[$0] == nil }
        let taken = Set(result.values.map(\.id))
        let match = WindowMatcher.match(rest.map { group.members[$0] }, in: open.filter { !taken.contains($0.id) })
        for (offset, window) in match { result[rest[offset]] = window }
        live[id] = group.members.indices.map { result[$0]?.id }
        return result.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func members(_ id: UUID) async -> [LiveWindow] {
        let found = await resolve(id).map(\.window)
        if found.isEmpty { onProblems?([windows.system.isTrusted ? "None of this group’s windows are open." : WindowError.notTrusted.localizedDescription]) }
        return found
    }

    private func name(_ id: UUID) -> String { groups.first { $0.id == id }?.name ?? "group" }

    private func run(_ id: UUID, _ title: String, _ changes: [WindowChange]) async {
        let report = await windows.apply(changes, kind: .group, title: "\(title) \(name(id))")
        await rememberFrames()
        if !report.problems.isEmpty { onProblems?(report.problems) }
    }

    // MARK: Operations

    public func activate(_ id: UUID) async {
        let found = await members(id)
        await run(id, "Restored", found.filter { $0.ref.minimized || $0.ref.hidden }.map { WindowChange($0, minimized: false, hidden: false) })
        for window in found.reversed() { try? await windows.system.focus(window.id) }
    }

    public func minimize(_ id: UUID) async {
        await run(id, "Minimized", await members(id).map { WindowChange($0, minimized: true) })
    }

    public func restoreFromDock(_ id: UUID) async {
        await run(id, "Restored", await members(id).map { WindowChange($0, minimized: false, hidden: false) })
    }

    public func apply(_ preset: LayoutPreset, to id: UUID) async {
        let found = await members(id)
        guard let area = area(for: found) else { return }
        if let capacity = preset.capacity, found.count > capacity {
            onProblems?(["\(preset.title) holds \(capacity) windows. The first \(capacity) were arranged."])
        }
        let frames = Geometry.layout(preset, count: found.count, in: area, gap: settings.value.windowGap)
        await run(id, "Arranged", zip(found, frames).map { WindowChange($0, frame: $1, minimized: false, hidden: false) })
    }

    public func saveCustomLayout(_ id: UUID) async {
        let found = await resolve(id)
        guard found.count == groups.first(where: { $0.id == id })?.members.count, let area = area(for: found.map(\.window)) else {
            onProblems?(["Open every window of the group before saving its arrangement."]); return
        }
        edit(id) { $0.customLayout = found.map { Geometry.unit($0.window.ref.frame, in: area) } }
    }

    public func applyCustomLayout(_ id: UUID) async {
        guard let layout = groups.first(where: { $0.id == id })?.customLayout else { return }
        let found = await resolve(id)
        guard let area = area(for: found.map(\.window)) else { return }
        await run(id, "Arranged", found.filter { $0.index < layout.count }.map {
            WindowChange($0.window, frame: Geometry.clamp(Geometry.resolve(layout[$0.index], in: area), to: area), minimized: false, hidden: false)
        })
    }

    public func moveToNextDisplay(_ id: UUID) async {
        let screens = windows.displays.displays
        guard screens.count > 1 else { onProblems?(["Only one display is connected."]); return }
        let found = await members(id)
        guard let first = found.first, let from = Geometry.display(for: first.ref.frame, in: screens),
              let index = screens.firstIndex(of: from) else { return }
        let to = screens[(index + 1) % screens.count]
        await run(id, "Moved", found.map {
            WindowChange($0, frame: Geometry.clamp(Geometry.map($0.ref.frame, from: from.visibleFrame, to: to.visibleFrame), to: to.visibleFrame).integral)
        })
    }

    public func scale(_ id: UUID, by factor: CGFloat) async {
        let found = await members(id)
        guard let area = area(for: found) else { return }
        let frames = Geometry.scale(found.map(\.ref.frame), by: factor, within: area)
        await run(id, "Resized", zip(found, frames).map { WindowChange($0, frame: $1) })
    }

    public func swap(_ a: Int, _ b: Int, in id: UUID) async {
        let found = await resolve(id)
        guard let first = found.first(where: { $0.index == a })?.window, let second = found.first(where: { $0.index == b })?.window else {
            onProblems?(["Both windows must be open to swap them."]); return
        }
        await run(id, "Swapped windows in", [WindowChange(first, frame: second.ref.frame), WindowChange(second, frame: first.ref.frame)])
    }

    public func restoreOriginals(_ id: UUID) async {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        let screens = windows.displays.displays
        await run(id, "Reset", await resolve(id).compactMap { index, window in
            guard index < group.originals.count else { return nil }
            let saved = group.originals[index]
            return WindowChange(window, frame: Geometry.restoredFrame(saved.frame, savedDisplay: saved.display, displays: screens), minimized: saved.minimized)
        })
    }

    private func area(for found: [LiveWindow]) -> CGRect? {
        guard let first = found.first else { return nil }
        return Geometry.display(for: first.ref.frame, in: windows.displays.displays)?.visibleFrame
    }

    // MARK: Linked movement

    public func isLinked(_ id: WindowID) -> Bool {
        groups.contains { ($0.linkedMove || $0.linkedResize) && live[$0.id]?.contains(id) == true }
    }

    func relink() async {
        let linked = groups.filter { $0.linkedMove || $0.linkedResize }
        guard running, !linked.isEmpty else { windows.unsubscribe("groups"); lastFrames = [:]; return }
        for group in linked { _ = await resolve(group.id) }
        await rememberFrames()
        let pids = Set(linked.flatMap { live[$0.id] ?? [] }.compactMap { $0?.pid })
        windows.subscribe("groups", scope: .pids(pids)) { [weak self] in self?.handle($0) }
    }

    private func rememberFrames() async {
        let wanted = Set(groups.filter { $0.linkedMove || $0.linkedResize }.flatMap { live[$0.id] ?? [] }.compactMap { $0 })
        guard !wanted.isEmpty else { return }
        for id in wanted { if let window = await windows.system.window(id) { lastFrames[id] = window.ref.frame } }
    }

    func handle(_ event: WindowEvent) {
        switch event {
        case .closed(let id):
            for (group, ids) in live { live[group] = ids.map { $0 == id ? nil : $0 } }
            lastFrames[id] = nil
        case .moved(let id), .resized(let id):
            guard isLinked(id), !windows.isOwnChange(id) else { return }
            pendingDrivers.insert(id)
            if !processing { processing = true; Task { await processDrivers() } }
        default: break
        }
    }

    /// Handles queued drags one at a time. Events that arrive meanwhile are merged into the next pass.
    private func processDrivers() async {
        defer { processing = false }
        while let driver = pendingDrivers.popFirst() {
            guard let now = await windows.system.window(driver), !now.ref.minimized, let old = lastFrames[driver], old != now.ref.frame,
                  !windows.isOwnChange(driver, frame: now.ref.frame) else { continue }
            windows.userTookOver(driver)
            let new = now.ref.frame
            for group in groups where live[group.id]?.contains(driver) == true {
                let resized = abs(old.width - new.width) > 1 || abs(old.height - new.height) > 1
                guard resized ? group.linkedResize : group.linkedMove else { continue }
                let others = (live[group.id] ?? []).compactMap { $0 }.filter { $0 != driver && lastFrames[$0] != nil }
                await noteDragStart(group.id, driver: now, old: old, others: others)
                let frames = others.compactMap { lastFrames[$0] }
                let targets = resized ? Geometry.linkedResize(others: frames, from: old, to: new) : Geometry.linkedMove(others: frames, from: old, to: new)
                for (id, frame) in zip(others, targets) {
                    guard let window = await windows.system.window(id), !window.ref.minimized else { continue }
                    let area = Geometry.display(for: frame, in: windows.displays.displays)
                    let safe = area.map { Geometry.ensureReachable(frame, on: $0) } ?? frame
                    await windows.apply([WindowChange(window, frame: safe)], kind: .group, title: "", record: false)
                    // The intended frame is kept so that windows stopped at an edge rejoin the group correctly.
                    lastFrames[id] = frame
                }
            }
            lastFrames[driver] = new
            scheduleCommit()
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
    }

    private func noteDragStart(_ group: UUID, driver: LiveWindow, old: CGRect, others: [WindowID]) async {
        guard dragStart[group] == nil else { return }
        var start = driver.ref
        start.frame = old
        var refs = [driver.id: start]
        for id in others { if let window = await windows.system.window(id) { refs[id] = window.ref } }
        dragStart[group] = refs
    }

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            let work = dragStart
            dragStart = [:]
            for (group, refs) in work {
                var report = ChangeReport()
                for (id, before) in refs {
                    guard let now = await windows.system.window(id)?.ref else { continue }
                    lastFrames[id] = now.frame
                    report.changes.append(HistoryChange(window: now, before: WindowState(before), after: WindowState(now)))
                    report.liveIDs.append(id)
                }
                windows.recorder?(.group, "Moved \(name(group)) together", report)
            }
        }
    }

    func reset() { stop(); groups = []; live = [:]; running = true }
}
