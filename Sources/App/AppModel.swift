import AppKit
import SwiftUI

public enum SidebarItem: Hashable {
    case overview, module(Module), shortcuts, settings, help
}

public struct Notice: Identifiable, Equatable {
    public let id = UUID()
    public var text: String
}

/// Creates the services once and connects the features to each other.
@MainActor
public final class AppModel: ObservableObject {
    public struct Dependencies {
        public var system: WindowSystem
        public var displays: DisplayProviding
        public var apps: AppControlling
        public var pasteboard: PasteboardAccess
        public var paste: PasteSimulating
        public var notifier: Notifying
        public var hotkeys: HotkeyRegistering
        public var systemCombos: () -> Set<KeyCombo>
        public var power: PowerAsserting
        public var powerStatus: () -> PowerStatus

        public init(system: WindowSystem, displays: DisplayProviding, apps: AppControlling, pasteboard: PasteboardAccess, paste: PasteSimulating,
                    notifier: Notifying, hotkeys: HotkeyRegistering, systemCombos: @escaping () -> Set<KeyCombo>,
                    power: PowerAsserting, powerStatus: @escaping () -> PowerStatus) {
            self.system = system; self.displays = displays; self.apps = apps; self.pasteboard = pasteboard; self.paste = paste
            self.notifier = notifier; self.hotkeys = hotkeys; self.systemCombos = systemCombos
            self.power = power; self.powerStatus = powerStatus
        }

        @MainActor public static func live() -> Dependencies {
            let displays = DisplayService()
            return Dependencies(system: AXWindowSystem { await displays.displays }, displays: displays, apps: AppLauncher(),
                                pasteboard: SystemPasteboard(), paste: SystemPaste(), notifier: NotificationService(), hotkeys: CarbonHotkeys(),
                                systemCombos: CarbonHotkeys.systemCombos, power: IOKitAssertions(), powerStatus: PowerStatus.current)
        }
    }

    static let databaseName = "DeskOrbit.sqlite"

    public struct Scratch: Codable { var notes = ""; var shelf: [FileRef] = [] }

    public let settings: SettingsStore
    public let database: Database
    public let permissions: PermissionService
    public let windows: WindowService
    public let history: HistoryManager
    public let workspaces: WorkspaceManager
    public let sessions: SessionManager
    public let clipboard: ClipboardManager
    public let groups: GroupManager
    public let parking: ParkingManager
    public let recipes: RecipeManager
    public let waiting: WaitingManager
    public let power: PowerService
    public let hotkeys: HotkeyCenter
    let apps: AppControlling
    let notifier: Notifying

    @Published public var selection: SidebarItem? = .overview
    @Published public var notice: Notice?
    @Published public var search = ""
    @Published public private(set) var scratch: Scratch
    /// Set by a recipe that selects another workspace's shelf.
    @Published public private(set) var shelfOverride: UUID?
    @Published var isQueueVisible = false

    var openMainWindow: () -> Void = {}
    private var started = Set<Module>()
    private var workspaceAwake: UUID?
    private var noticeTask: Task<Void, Never>?

    public init(dataDirectory: URL, defaults: UserDefaults, dependencies d: Dependencies) throws {
        settings = SettingsStore(defaults: defaults)
        database = try Database(url: dataDirectory.appendingPathComponent(Self.databaseName))
        permissions = PermissionService(trusted: { d.system.isTrusted })
        windows = WindowService(system: d.system, displays: d.displays)
        history = HistoryManager(windows: windows, database: database, settings: settings)
        workspaces = WorkspaceManager(windows: windows, apps: d.apps, database: database)
        sessions = SessionManager(windows: windows, database: database, settings: settings, notifier: d.notifier)
        clipboard = ClipboardManager(windows: windows, board: d.pasteboard, paste: d.paste, database: database, settings: settings)
        groups = GroupManager(windows: windows, database: database, settings: settings)
        parking = ParkingManager(windows: windows, database: database, settings: settings)
        recipes = RecipeManager(database: database)
        power = PowerService(backend: d.power, status: d.powerStatus)
        waiting = WaitingManager(power: power, notifier: d.notifier)
        hotkeys = HotkeyCenter(backend: d.hotkeys, systemCombos: d.systemCombos)
        apps = d.apps
        notifier = d.notifier
        scratch = database.loadOne(Scratch.self, kind: .state, id: "scratch") ?? Scratch()
        connect()
    }

    private func connect() {
        let problems: ([String]) -> Void = { [weak self] in self?.show($0) }
        history.onProblems = problems; workspaces.onProblems = problems; sessions.onProblems = problems
        groups.onProblems = problems; parking.onProblems = problems
        clipboard.onMessage = { [weak self] in self?.show([$0]) }
        history.isManagedElsewhere = { [weak self] in self?.groups.isLinked($0) ?? false }
        workspaces.onContextChange = { [weak self] in self?.contextChanged() }
        workspaces.onActivated = { [weak self] in self?.workspaceActivated($0) }
        sessions.onContextChange = { [weak self] in self?.contextChanged() }
        sessions.onEnded = { [weak self] in self?.clipboard.dropCollection("session:\($0.uuidString)") }
        parking.contextID = { [weak self] in self?.contextID ?? "default" }
        parking.onListChange = { [weak self] in self?.refreshHotkeys() }
        recipes.host = self
        recipes.onShortcutsChange = { [weak self] in self?.refreshHotkeys() }
        recipes.onFinished = { [weak self] run in
            if case .failed = run.outcome { self?.show(["\(run.recipe.name) stopped because a step failed. Open Recipes to see the result."]) }
        }
        waiting.onCompleted = { [weak self] in self?.waitCompleted($0) }
        hotkeys.onTrigger = { [weak self] in self?.trigger($0) }
        permissions.onAccessibilityChange = { [weak self] _ in self?.accessibilityChanged() }
        settings.onChange = { [weak self] old, new in self?.settingsChanged(old, new) }
    }

    public func launch() {
        Module.allCases.filter(settings.isEnabled).forEach(start)
        contextChanged()
        refreshHotkeys()
        if let message = database.recoveryMessage { show([message]) }
        Task { await windows.refresh() }
    }

    public func shutdown() {
        Module.allCases.forEach(stop)
        hotkeys.stop()
        power.releaseAll()
        database.flush()
    }

    // MARK: Modules

    public func isEnabled(_ module: Module) -> Bool { settings.isEnabled(module) }

    private func start(_ module: Module) {
        guard started.insert(module).inserted else { return }
        switch module {
        case .workspaces: break
        case .sessions: sessions.start()
        case .clipboard: clipboard.start()
        case .groups: groups.start()
        case .history: history.start()
        case .parking: parking.start()
        case .recipes: recipes.start()
        case .waiting: waiting.start()
        }
    }

    private func stop(_ module: Module) {
        guard started.remove(module) != nil else { return }
        switch module {
        case .workspaces: endWorkspaceAwake()
        case .sessions: sessions.stop()
        case .clipboard: clipboard.stop(); isQueueVisible = false
        case .groups: groups.stop()
        case .history: history.stop()
        case .parking: parking.stop()
        case .recipes: recipes.stop()
        case .waiting: waiting.stop(); workspaceAwake = nil
        }
    }

    private func settingsChanged(_ old: AppSettings, _ new: AppSettings) {
        for module in Module.allCases where old.enabledModules.contains(module) != new.enabledModules.contains(module) {
            if new.enabledModules.contains(module) { start(module) } else { stop(module) }
        }
        if started.contains(.history) { history.settingsChanged() }
        if started.contains(.clipboard) { clipboard.settingsChanged(from: old) }
        if !new.parkingThumbnails { parking.clearThumbnails() }
        if old.shortcuts != new.shortcuts || old.enabledModules != new.enabledModules { refreshHotkeys() }
        if old.enabledModules != new.enabledModules { contextChanged() }
        onAppearanceChange?()
    }
    var onAppearanceChange: (() -> Void)?

    private func accessibilityChanged() {
        Task {
            await windows.refresh()
            windows.updateObservation()
            if started.contains(.history) { history.settingsChanged() }
            if started.contains(.groups) { await groups.relink() }
            if started.contains(.parking) { await parking.reconcile() }
        }
    }

    // MARK: Messages

    public func show(_ problems: [String]) {
        guard let text = problems.summary else { return }
        notice = Notice(text: text)
        let id = notice?.id
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            if !Task.isCancelled, notice?.id == id { notice = nil }
        }
    }

    // MARK: Context: the active session, else the active workspace, else a shared default

    public var contextID: String {
        if isEnabled(.sessions), let session = sessions.current { return "session:\(session.id.uuidString)" }
        if isEnabled(.workspaces), let id = workspaces.currentID { return "workspace:\(id.uuidString)" }
        return "default"
    }

    public var contextName: String {
        if isEnabled(.sessions), let session = sessions.current { return session.name }
        if isEnabled(.workspaces), let workspace = workspaces.current { return workspace.name }
        return "No workspace"
    }

    private func contextChanged() {
        shelfOverride = nil
        clipboard.setActive(contextID)
        updateWorkspaceAwake()
        refreshHotkeys()
        objectWillChange.send()
    }

    public var notes: String {
        get {
            if isEnabled(.sessions), let session = sessions.current { return session.notes }
            if isEnabled(.workspaces), let workspace = workspaces.current { return workspace.notes }
            return scratch.notes
        }
        set {
            objectWillChange.send()
            if isEnabled(.sessions), sessions.current != nil { sessions.editCurrent { $0.notes = newValue } }
            else if isEnabled(.workspaces), let id = workspaces.currentID { workspaces.edit(id) { $0.notes = newValue } }
            else { scratch.notes = newValue; saveScratch() }
        }
    }

    public var shelf: [FileRef] {
        if let id = shelfOverride, let workspace = workspaces.workspaces.first(where: { $0.id == id }) { return workspace.shelf }
        if isEnabled(.sessions), let session = sessions.current { return session.shelf }
        if isEnabled(.workspaces), let workspace = workspaces.current { return workspace.shelf }
        return scratch.shelf
    }

    /// The shelf stores references. Adding or removing an item never copies or deletes the file.
    public func editShelf(_ body: (inout [FileRef]) -> Void) {
        objectWillChange.send()
        if let id = shelfOverride { workspaces.edit(id) { body(&$0.shelf) } }
        else if isEnabled(.sessions), sessions.current != nil { sessions.editCurrent { body(&$0.shelf) } }
        else if isEnabled(.workspaces), let id = workspaces.currentID { workspaces.edit(id) { body(&$0.shelf) } }
        else { body(&scratch.shelf); saveScratch() }
    }

    public func addToShelf(_ urls: [URL]) {
        editShelf { shelf in
            for url in urls where url.isFileURL && !shelf.contains(where: { $0.path == url.path }) { shelf.append(FileRef(url: url)) }
        }
    }

    private func saveScratch() { database.save(scratch, kind: .state, id: "scratch") }

    public func openFile(_ file: FileRef) {
        guard let url = file.resolve() else { show(["\(file.name) was moved or deleted."]); return }
        guard SafeURL.isSafeDocument(url) else { NSWorkspace.shared.activateFileViewerSelecting([url]); return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Workspace side effects

    private func workspaceActivated(_ workspace: Workspace) {
        if let minutes = workspace.timerMinutes, minutes > 0, isEnabled(.waiting) {
            var options = WaitOptions()
            options.preventIdleSleep = false; options.playSound = true
            waiting.begin(WaitSession(name: "\(workspace.name) timer", target: .duration(seconds: Double(minutes) * 60), options: options))
        }
        recipes.workspaceActivated(workspace.id)
    }

    private func updateWorkspaceAwake() {
        let wanted = isEnabled(.workspaces) ? workspaces.current.flatMap { $0.keepAwake ? $0 : nil } : nil
        let running = workspaceAwake.flatMap { id in waiting.active.first { $0.id == id } }
        let name = wanted.map { "Keep awake: \($0.name)" }
        if running?.name == name, name != nil { return }
        endWorkspaceAwake()
        guard let name, isEnabled(.waiting) else { return }
        let session = WaitSession(name: name, target: .manual, options: defaultWaitOptions(notify: false))
        if waiting.begin(session) { workspaceAwake = session.id }
    }

    private func endWorkspaceAwake() { if let id = workspaceAwake { waiting.cancel(id); workspaceAwake = nil } }

    /// Applies edits that affect the active workspace straight away.
    public func workspaceEdited(_ workspace: Workspace) {
        workspaces.update(workspace)
        if workspace.id == workspaces.currentID { updateWorkspaceAwake() }
        refreshHotkeys()
    }

    public func defaultWaitOptions(notify: Bool = true) -> WaitOptions {
        var options = WaitOptions()
        options.notify = notify
        options.onlyOnPower = settings.value.waitOnlyOnPower
        options.minimumBattery = settings.value.waitMinimumBattery > 0 ? settings.value.waitMinimumBattery : nil
        options.maximumDuration = settings.value.waitMaximumHours * 3600
        return options
    }

    private func waitCompleted(_ session: WaitSession) {
        Task {
            if session.options.restoreWindow, let id = session.options.parkWindowID,
               let item = await parkedItem(for: id) { await parking.restore(item) }
            if let workspace = session.options.restoreWorkspaceID, isEnabled(.workspaces) { await workspaces.activate(workspace) }
        }
    }

    private func parkedItem(for id: WindowID) async -> UUID? {
        guard let window = await windows.system.window(id) else { return nil }
        return parking.parked.first { WindowMatcher.score($0.ref, window.ref) >= WindowMatcher.threshold }?.id
    }

    /// Starts a waiting session and parks its window when requested.
    public func beginWait(_ session: WaitSession) {
        guard waiting.begin(session) else { show(["Turn on Waiting Mode in Settings first."]); return }
        if let id = session.options.parkWindowID, isEnabled(.parking) {
            Task { if let window = await windows.system.window(id) { await parking.park([window], category: "Waiting") } }
        }
    }

    // MARK: Shortcuts and commands

    public func refreshHotkeys() {
        var wanted: [(ShortcutTarget, KeyCombo)] = []
        for command in AppCommand.all {
            if let module = command.module, !isEnabled(module) { continue }
            if case .workspace(let n) = command, n > max(workspaces.workspaces.count, 0) { continue }
            if let combo = settings.value.combo(for: command) { wanted.append((.command(command), combo)) }
        }
        if isEnabled(.workspaces) { for item in workspaces.workspaces { if let combo = item.shortcut { wanted.append((.workspace(item.id), combo)) } } }
        if isEnabled(.recipes) { for item in recipes.recipes where item.enabled && !item.needsReview { if let combo = item.shortcut { wanted.append((.recipe(item.id), combo)) } } }
        if isEnabled(.parking) { for item in parking.parked { if let combo = item.shortcut { wanted.append((.parked(item.id), combo)) } } }
        hotkeys.apply(wanted)
    }

    private func trigger(_ target: ShortcutTarget) {
        switch target {
        case .command(let command): perform(command)
        case .workspace(let id): Task { await workspaces.activate(id) }
        case .recipe(let id): recipes.run(id)
        case .parked(let id): Task { await parking.restore(id) }
        }
    }

    public func perform(_ command: AppCommand) {
        if let module = command.module, !isEnabled(module) { show(["\(module.title) is turned off in Settings."]); return }
        Task {
            switch command {
            case .workspace(let n): if workspaces.workspaces.indices.contains(n - 1) { await workspaces.activate(workspaces.workspaces[n - 1].id) }
            case .previousWorkspace: await workspaces.activatePrevious()
            case .openMain: openMainWindow()
            case .startSession: await startSession()
            case .returnSession: await sessions.returnToPrevious()
            case .toggleBridge: clipboard.toggleBridge()
            case .showQueue: isQueueVisible.toggle()
            case .pasteNext: await clipboard.pasteNext()
            case .pasteSlot(let n): await clipboard.pasteSlot(n)
            case .parkWindow: await parking.parkCurrent()
            case .restoreParked: await parking.restoreAll()
            case .undoLayout: await history.undo()
            case .redoLayout: await history.redo()
            case .stopWaiting: waiting.stopAll()
            }
        }
    }

    public func startSession(name: String = "", apps: [AppRef] = [], minutes: Int? = nil) async {
        await sessions.begin(name: name, apps: apps, minutes: minutes, workspaceID: workspaces.currentID)
        for app in apps where !self.apps.isRunning(app.bundleID) {
            do { try await self.apps.launch(app.bundleID) } catch { show(["\(app.name) could not be opened."]) }
        }
    }

    public func returnToOriginal() async {
        let origin = sessions.stack.first?.originWorkspaceID
        await sessions.returnToOriginal()
        if let origin, origin != workspaces.currentID { await workspaces.activate(origin) }
    }

    /// Arranges the front windows on the main display.
    @discardableResult
    public func arrangeFront(_ preset: LayoutPreset, kind: HistoryKind = .layout) async throws -> ChangeReport {
        guard windows.system.isTrusted else { throw WindowError.notTrusted }
        let open = await windows.refresh().filter { !$0.ref.minimized && !$0.ref.hidden && $0.canMove }
        let focused = await windows.system.focusedWindow() ?? open.first
        guard let area = focused.flatMap({ Geometry.display(for: $0.ref.frame, in: windows.displays.displays) }) else {
            throw WindowError.unsupported("There are no open windows to arrange.")
        }
        let here = open.filter { Geometry.display(for: $0.ref.frame, in: windows.displays.displays)?.id == area.id }
        let chosen = Array(here.prefix(preset.capacity ?? 9))
        let frames = Geometry.layout(preset, count: chosen.count, in: area.visibleFrame, gap: settings.value.windowGap)
        return await windows.apply(zip(chosen, frames).map { WindowChange($0, frame: $1) }, kind: kind, title: preset.title)
    }

    // MARK: Import, export and reset

    public func exportSettings() throws -> Data { try ConfigurationFile(settings: settings.value).encoded() }

    /// Returns a description of what was imported.
    public func importConfiguration(_ data: Data) throws -> String {
        let file = try ConfigurationFile.decode(data)
        var parts: [String] = []
        if let list = file.workspaces, !list.isEmpty { workspaces.add(ConfigurationFile.sanitized(list)); parts.append("\(list.count) workspace\(list.count == 1 ? "" : "s")") }
        if let list = file.recipes, !list.isEmpty {
            if let problem = list.lazy.compactMap(RecipeValidator.structuralProblem).first { throw DatabaseError(message: problem) }
            recipes.add(ConfigurationFile.sanitized(list))
            parts.append("\(list.count) recipe\(list.count == 1 ? "" : "s") to review")
        }
        if var imported = file.settings {
            // Privacy choices are never changed by a file.
            imported.clipboardHistoryEnabled = settings.value.clipboardHistoryEnabled
            imported.clipboardPersist = settings.value.clipboardPersist
            imported.parkingThumbnails = settings.value.parkingThumbnails
            imported.excludedApps = Array(Set(imported.excludedApps).union(settings.value.excludedApps)).sorted()
            imported.onboardingDone = true
            settings.value = imported
            parts.append("settings")
        }
        guard !parts.isEmpty else { throw DatabaseError(message: "The file is empty.") }
        refreshHotkeys()
        return "Imported " + parts.joined(separator: ", ") + "."
    }

    public func resetEverything() {
        shutdown()
        started = []
        workspaces.reset(); sessions.reset(); clipboard.reset(); groups.reset(); parking.reset(); recipes.reset()
        history.clear(); waiting.clearFinished()
        scratch = Scratch()
        database.deleteEverything()
        settings.reset()
        Module.allCases.filter(settings.isEnabled).forEach(start)
        contextChanged()
    }
}

// MARK: - Recipe actions

extension AppModel: RecipeHost {
    public func exists(target: UUID, for kind: RecipeActionKind) -> Bool {
        kind == .activateGroup ? groups.groups.contains { $0.id == target } : workspaces.workspaces.contains { $0.id == target }
    }

    public func isInstalled(_ bundleID: String) -> Bool { apps.isInstalled(bundleID) }

    private func require(_ module: Module) throws {
        if !isEnabled(module) { throw RecipeError("\(module.title) is turned off in Settings.") }
    }

    private func targetWindow(_ action: RecipeAction, minimized: Bool = false) async throws -> LiveWindow {
        guard windows.system.isTrusted else { throw WindowError.notTrusted }
        guard let app = action.app else {
            if let window = await windows.system.focusedWindow() { return window }
            throw RecipeError("No window was in front. Choose an application for this step.")
        }
        let open = await windows.refresh().filter { $0.ref.bundleID == app.bundleID }
        guard let window = open.first(where: { $0.ref.minimized == minimized }) ?? open.first else { throw RecipeError("\(app.name) has no open window.") }
        return window
    }

    private func change(_ change: WindowChange, _ title: String) async throws -> RecipeRollback? {
        let report = await windows.apply([change], kind: .recipe, title: title)
        if report.changes.isEmpty, let problem = report.problems.first { throw RecipeError(problem) }
        return reversal(report)
    }

    private func reversal(_ report: ChangeReport) -> RecipeRollback? {
        guard !report.changes.isEmpty else { return nil }
        return { [weak self] in
            guard let self else { return }
            let live = await self.windows.refresh()
            let changes = zip(report.liveIDs, report.changes).compactMap { id, change in
                live.first { $0.id == id }.map {
                    WindowChange($0, frame: change.before.minimized ? nil : change.before.frame, minimized: change.before.minimized, hidden: change.before.hidden)
                }
            }
            await self.windows.apply(changes, kind: .recipe, title: "Rolled back a recipe")
        }
    }

    public func perform(_ action: RecipeAction) async throws -> RecipeRollback? {
        switch action.kind {
        case .launchApp:
            if let app = action.app { try await apps.launch(app.bundleID) }
        case .openFile, .openFolder:
            guard let url = action.file?.resolve(), SafeURL.isSafeDocument(url) else { throw RecipeError("The item can’t be opened.") }
            try await apps.open(url)
        case .openURL:
            guard let url = SafeURL.parse(action.text) else { throw RecipeError("The address is not allowed.") }
            try await apps.open(url)
        case .activateWorkspace:
            try require(.workspaces)
            guard let id = action.targetID else { return nil }
            let before = workspaces.currentID
            await workspaces.activate(id)
            guard let before, before != id else { return nil }
            return { [weak self] in await self?.workspaces.activate(before) }
        case .startSession:
            try require(.sessions)
            await startSession(name: action.text)
            return { [weak self] in await self?.sessions.returnToPrevious() }
        case .returnToPrevious:
            if isEnabled(.sessions), sessions.current != nil { await sessions.returnToPrevious() }
            else if isEnabled(.workspaces), workspaces.previousID != nil { await workspaces.activatePrevious() }
            else { throw RecipeError("There is nothing to return to.") }
        case .applyLayout:
            return reversal(try await arrangeFront(action.preset, kind: .recipe))
        case .moveToDisplay:
            let window = try await targetWindow(action)
            let screens = windows.displays.displays
            guard screens.count > 1, let from = Geometry.display(for: window.ref.frame, in: screens), let index = screens.firstIndex(of: from) else {
                throw RecipeError("Only one display is connected.")
            }
            let to = screens[(index + 1) % screens.count]
            let frame = Geometry.clamp(Geometry.map(window.ref.frame, from: from.visibleFrame, to: to.visibleFrame), to: to.visibleFrame)
            return try await change(WindowChange(window, frame: frame.integral), "Moved \(window.ref.appName)")
        case .minimizeWindow:
            let window = try await targetWindow(action)
            return try await change(WindowChange(window, minimized: true), "Minimized \(window.ref.appName)")
        case .restoreWindow:
            let window = try await targetWindow(action, minimized: true)
            return try await change(WindowChange(window, minimized: false, hidden: false), "Restored \(window.ref.appName)")
        case .activateGroup:
            try require(.groups)
            if let id = action.targetID { await groups.activate(id) }
        case .parkWindow:
            try require(.parking)
            let items = await parking.park([try await targetWindow(action)])
            guard !items.isEmpty else { throw RecipeError("The window could not be parked.") }
            return { [weak self] in await self?.parking.restore(items.map(\.id)) }
        case .restoreParked:
            try require(.parking)
            await parking.restoreAll()
        case .startTimer:
            try require(.waiting)
            var options = WaitOptions()
            options.preventIdleSleep = false; options.playSound = true
            let session = WaitSession(name: action.text.isEmpty ? "Timer" : action.text, target: .duration(seconds: action.seconds), options: options)
            waiting.begin(session)
            return { [weak self] in self?.waiting.cancel(session.id) }
        case .wait:
            try await Task.sleep(nanoseconds: UInt64(action.seconds * 1_000_000_000))
        case .waitForApp:
            guard let app = action.app else { return nil }
            // A recipe is short-lived, so a brief check is simpler than an observer.
            while !apps.isRunning(app.bundleID) { try await Task.sleep(nanoseconds: 300_000_000) }
            if windows.system.isTrusted {
                for _ in 0..<12 {
                    if await windows.refresh().contains(where: { $0.ref.bundleID == app.bundleID }) { break }
                    try await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        case .startKeepAwake:
            try require(.waiting)
            var options = defaultWaitOptions(notify: false)
            options.maximumDuration = nil
            let session = WaitSession(name: "Keep awake", target: .duration(seconds: max(60, action.seconds)), options: options)
            waiting.begin(session)
            return { [weak self] in self?.waiting.cancel(session.id) }
        case .stopKeepAwake:
            waiting.active.filter(\.options.preventIdleSleep).forEach { waiting.cancel($0.id) }
        case .activateClipboard:
            try require(.clipboard)
            let before = clipboard.activeID
            if let id = action.targetID { clipboard.setActive("workspace:\(id.uuidString)") }
            return { [weak self] in self?.clipboard.setActive(before) }
        case .activateShelf:
            let before = shelfOverride
            shelfOverride = action.targetID
            return { [weak self] in self?.shelfOverride = before }
        case .notify:
            notifier.post(title: "DeskOrbit", body: action.text, sound: false)
        case .restoreLayout:
            try require(.history)
            guard history.stack.undoEntry != nil else { throw RecipeError("There is no earlier layout.") }
            await history.undo()
            return { [weak self] in await self?.history.redo() }
        }
        return nil
    }
}
