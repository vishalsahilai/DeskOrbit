import Foundation

@MainActor
public final class WorkspaceManager: ObservableObject {
    @Published public private(set) var workspaces: [Workspace]
    @Published public private(set) var currentID: UUID?
    @Published public private(set) var previousID: UUID?
    @Published public private(set) var isSwitching = false

    private struct State: Codable { var current: UUID?; var previous: UUID? }
    private let windows: WindowService
    private let apps: AppControlling
    private let database: Database
    private var generation = 0
    /// Called after the active workspace changes so that clipboard, notes and shelf follow it.
    var onContextChange: (() -> Void)?
    var onActivated: ((Workspace) -> Void)?
    var onProblems: (([String]) -> Void)?
    var launchTimeout = 10.0

    public init(windows: WindowService, apps: AppControlling, database: Database) {
        self.windows = windows; self.apps = apps; self.database = database
        let loaded = database.load(Workspace.self, kind: .workspace)
        workspaces = loaded
        let state = database.loadOne(State.self, kind: .state, id: "workspaces")
        currentID = state?.current.flatMap { id in loaded.contains { $0.id == id } ? id : nil }
        previousID = state?.previous.flatMap { id in loaded.contains { $0.id == id } ? id : nil }
    }

    public var current: Workspace? { workspaces.first { $0.id == currentID } }
    public var previous: Workspace? { workspaces.first { $0.id == previousID } }

    // MARK: Editing

    @discardableResult
    public func create(name: String, icon: String = "folder", colorHex: String = "#6366F1") -> Workspace {
        var workspace = Workspace(name: uniqueName(name))
        workspace.icon = icon; workspace.colorHex = colorHex
        workspaces.append(workspace)
        save()
        return workspace
    }

    public func add(_ list: [Workspace]) {
        for var workspace in list { workspace.name = uniqueName(workspace.name); workspaces.append(workspace) }
        save()
    }

    public func update(_ workspace: Workspace) {
        guard let index = workspaces.firstIndex(where: { $0.id == workspace.id }), workspaces[index] != workspace else { return }
        workspaces[index] = workspace
        database.save(workspace, kind: .workspace, id: workspace.id.uuidString, position: index)
    }

    public func edit(_ id: UUID, _ body: (inout Workspace) -> Void) {
        guard var workspace = workspaces.first(where: { $0.id == id }) else { return }
        body(&workspace)
        update(workspace)
    }

    @discardableResult
    public func duplicate(_ id: UUID) -> Workspace? {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = workspaces[index]
        copy.id = UUID(); copy.shortcut = nil; copy.lastActivated = nil
        copy.name = uniqueName(copy.name + " copy")
        workspaces.insert(copy, at: index + 1)
        save()
        return copy
    }

    public func move(from offsets: IndexSet, to destination: Int) {
        workspaces.move(fromOffsets: offsets, toOffset: destination)
        save()
    }

    public func delete(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        if previousID == id { previousID = nil }
        let wasCurrent = currentID == id
        if wasCurrent { currentID = nil }
        save()
        if wasCurrent { onContextChange?() }
    }

    private func uniqueName(_ name: String) -> String {
        let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Workspace" : name.trimmingCharacters(in: .whitespaces)
        var candidate = base, n = 2
        while workspaces.contains(where: { $0.name == candidate }) { candidate = "\(base) \(n)"; n += 1 }
        return candidate
    }

    private func save() {
        database.replaceAll(workspaces, kind: .workspace)
        saveState()
    }

    private func saveState() { database.save(State(current: currentID, previous: previousID), kind: .state, id: "workspaces") }

    // MARK: Arrangements

    /// Saves the visible windows of the chosen apps, or of every app when none are chosen.
    public func captureArrangement(_ id: UUID) async {
        let live = await windows.refresh()
        edit(id) { workspace in
            let wanted = Set(workspace.apps.map(\.bundleID))
            workspace.windows = live.map(\.ref).filter { !$0.hidden && (wanted.isEmpty || wanted.contains($0.bundleID)) }
            for ref in workspace.windows where !workspace.apps.contains(where: { $0.bundleID == ref.bundleID }) {
                workspace.apps.append(AppRef(bundleID: ref.bundleID, name: ref.appName))
            }
        }
    }

    /// Refreshes the saved positions of windows that already belong to the workspace.
    private func updateOutgoing(_ id: UUID) async {
        guard let workspace = workspaces.first(where: { $0.id == id }), workspace.autoUpdateArrangement, windows.system.isTrusted else { return }
        let live = await windows.refresh()
        let match = WindowMatcher.match(workspace.windows, in: live)
        edit(id) { value in
            guard value.windows.count == workspace.windows.count else { return }
            for (index, window) in match { value.windows[index] = window.ref; value.windows[index].hidden = false }
        }
    }

    // MARK: Switching

    public func activate(_ id: UUID) async {
        guard let target = workspaces.first(where: { $0.id == id }) else { return }
        generation += 1
        let mine = generation
        isSwitching = true
        defer { if mine == generation { isSwitching = false } }

        if let currentID, currentID != id { await updateOutgoing(currentID) }
        guard mine == generation else { return }
        if currentID != id { previousID = currentID }
        currentID = id
        edit(id) { $0.lastActivated = Date() }
        saveState()
        onContextChange?()

        var problems: [String] = []
        for app in target.apps where !apps.isRunning(app.bundleID) {
            do { try await apps.launch(app.bundleID) } catch { problems.append("\(app.name) could not be opened. It may not be installed.") }
        }
        guard mine == generation else { return }
        if target.openItemsOnActivate { problems += await openItems(of: target) }

        if windows.system.isTrusted {
            await waitForWindows(target.windows, generation: mine)
            guard mine == generation else { return }
            problems += await arrange(target)
        } else if !target.windows.isEmpty {
            problems.append("Window positions were not restored. \(WindowError.notTrusted.localizedDescription)")
        }
        guard mine == generation else { return }
        onActivated?(target)
        if !problems.isEmpty { onProblems?(problems) }
    }

    public func activatePrevious() async {
        if let previousID { await activate(previousID) }
    }

    /// Leaves workspace mode without touching any window.
    public func deactivate() async {
        generation += 1
        isSwitching = false
        if let currentID { await updateOutgoing(currentID); previousID = currentID }
        currentID = nil
        saveState()
        onContextChange?()
    }

    private func arrange(_ workspace: Workspace) async -> [String] {
        let live = await windows.refresh()
        let match = WindowMatcher.match(workspace.windows, in: live)
        let screens = windows.displays.displays
        var changes: [WindowChange] = workspace.windows.indices.compactMap { index in
            guard let window = match[index] else { return nil }
            let ref = workspace.windows[index]
            let frame = Geometry.restoredFrame(ref.frame, savedDisplay: ref.display, displays: screens)
            return WindowChange(window, frame: ref.minimized ? nil : frame, minimized: ref.minimized, hidden: false)
        }
        if workspace.hideOtherApps {
            let own = workspace.bundleIDs
            var seen = Set<Int32>()
            for window in live where !own.contains(window.ref.bundleID) && !window.ref.hidden && seen.insert(window.id.pid).inserted {
                changes.append(WindowChange(window, hidden: true))
            }
        }
        let report = await windows.apply(changes, kind: .workspace, title: "Switched to \(workspace.name)")
        let missing = workspace.windows.count - match.count
        return report.problems + (missing > 0 ? ["\(missing) saved window\(missing == 1 ? " is" : "s are") not open."] : [])
    }

    private func waitForWindows(_ refs: [WindowRef], generation mine: Int) async {
        let installed = refs.filter { apps.isRunning($0.bundleID) }
        let deadline = Date().addingTimeInterval(launchTimeout)
        var stable = 0, lastCount = -1
        while Date() < deadline, mine == generation {
            let live = await windows.refresh()
            let found = WindowMatcher.match(installed, in: live).count
            if found >= installed.count { return }
            // Apps that open fewer windows than saved settle quickly; there is no point in waiting longer.
            stable = live.count == lastCount ? stable + 1 : 0
            lastCount = live.count
            if stable >= 6 { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
    }

    public func openItems(of workspace: Workspace) async -> [String] {
        var problems: [String] = []
        for file in workspace.pinned {
            guard let url = file.resolve() else { problems.append("\(file.name) was moved or deleted."); continue }
            guard SafeURL.isSafeDocument(url) else { problems.append("\(file.name) is executable and was not opened."); continue }
            do { try await apps.open(url) } catch { problems.append("\(file.name) could not be opened.") }
        }
        for text in workspace.urls {
            guard let url = SafeURL.parse(text) else { problems.append("A saved link is not a web address."); continue }
            do { try await apps.open(url) } catch { problems.append("A saved link could not be opened.") }
        }
        return problems
    }

    /// Replaces the in-memory state after a data reset.
    func reset() { generation += 1; workspaces = []; currentID = nil; previousID = nil }
}
