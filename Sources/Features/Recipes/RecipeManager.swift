import AppKit

@MainActor
public final class RecipeManager: ObservableObject {
    @Published public private(set) var recipes: [Recipe]
    @Published public private(set) var runs: [UUID: RecipeRun] = [:]
    @Published public private(set) var lastRun: RecipeRun?
    @Published public private(set) var nextScheduled: Date?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var finishedAt: [UUID: Date] = [:]
    private var tokens: [NSObjectProtocol] = []
    private var timer: Timer?
    private var active = false
    private let database: Database
    weak var host: RecipeHost?
    var onShortcutsChange: (() -> Void)?
    var onFinished: ((RecipeRun) -> Void)?

    public init(database: Database) {
        self.database = database
        recipes = database.load(Recipe.self, kind: .recipe)
    }

    public func start() {
        guard !active else { return }
        active = true
        let center = NSWorkspace.shared.notificationCenter
        func watch(_ name: Notification.Name, _ body: @escaping @MainActor (String?) -> Void) {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated { body(bundle) }
            })
        }
        watch(NSWorkspace.didLaunchApplicationNotification) { [weak self] bundle in
            self?.fire { if case .appLaunched(let app) = $0 { return app.bundleID == bundle }; return false }
        }
        watch(NSWorkspace.didTerminateApplicationNotification) { [weak self] bundle in
            self?.fire { if case .appTerminated(let app) = $0 { return app.bundleID == bundle }; return false }
        }
        watch(NSWorkspace.didWakeNotification) { [weak self] _ in self?.schedule() }
        schedule()
    }

    public func stop() {
        active = false
        tokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        tokens = []
        timer?.invalidate(); timer = nil; nextScheduled = nil
        tasks.values.forEach { $0.cancel() }
    }

    // MARK: Editing

    public func save(_ recipe: Recipe) {
        if let index = recipes.firstIndex(where: { $0.id == recipe.id }) { recipes[index] = recipe } else { recipes.append(recipe) }
        persist()
    }
    public func add(_ list: [Recipe]) { recipes += list; persist() }
    public func duplicate(_ id: UUID) {
        guard let index = recipes.firstIndex(where: { $0.id == id }) else { return }
        var copy = recipes[index]
        copy.id = UUID(); copy.name += " copy"; copy.shortcut = nil
        copy.actions = copy.actions.map { var a = $0; a.id = UUID(); return a }
        recipes.insert(copy, at: index + 1)
        persist()
    }
    public func delete(_ id: UUID) { stopRun(id); recipes.removeAll { $0.id == id }; persist() }
    public func move(from offsets: IndexSet, to destination: Int) { recipes.move(fromOffsets: offsets, toOffset: destination); persist() }

    private func persist() {
        database.replaceAll(recipes, kind: .recipe)
        if active { schedule() }
        onShortcutsChange?()
    }

    // MARK: Running

    public func isRunning(_ id: UUID) -> Bool { tasks[id] != nil }

    /// Starts a recipe unless it is already running or would repeat itself.
    @discardableResult
    public func run(_ id: UUID) -> Bool {
        let chain = RecipeRunner.chain
        guard active, let host, let recipe = recipes.first(where: { $0.id == id }), recipe.enabled, !recipe.needsReview, tasks[id] == nil,
              !chain.contains(id), chain.count < RecipeRunner.maximumDepth else { return false }
        tasks[id] = Task {
            let result = await RecipeRunner(host: host).run(recipe) { [weak self] in self?.runs[id] = $0 }
            tasks[id] = nil
            runs[id] = nil
            finishedAt[id] = Date()
            lastRun = result
            onFinished?(result)
        }
        return true
    }

    public func stopRun(_ id: UUID) { tasks[id]?.cancel() }

    // MARK: Triggers

    func workspaceActivated(_ workspace: UUID) { fire { $0 == .workspaceActivated(workspace) } }

    private func fire(_ matches: (RecipeTrigger) -> Bool) {
        guard active else { return }
        for recipe in recipes where recipe.triggers.contains(where: matches) {
            // Launch notifications can arrive just after the recipe that caused them has finished.
            if let finished = finishedAt[recipe.id], Date().timeIntervalSince(finished) < 10 { continue }
            run(recipe.id)
        }
    }

    private func schedule() {
        timer?.invalidate(); timer = nil
        let now = Date()
        var due: [(Date, UUID)] = []
        for recipe in recipes where recipe.enabled && !recipe.needsReview {
            for case .schedule(let hour, let minute, let days) in recipe.triggers {
                if let date = RecipeSchedule.next(hour: hour, minute: minute, weekdays: days, after: now) { due.append((date, recipe.id)) }
            }
        }
        nextScheduled = due.map(\.0).min()
        guard let date = nextScheduled else { return }
        let ids = due.filter { $0.0 == date }.map(\.1)
        let next = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                // A schedule missed while the Mac slept is skipped rather than run late.
                if Date().timeIntervalSince(date) < 90 { ids.forEach { self?.run($0) } }
                self?.schedule()
            }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func reset() { stop(); recipes = []; lastRun = nil; runs = [:] }
}

public enum RecipeTemplates {
    private static func action(_ kind: RecipeActionKind, _ edit: (inout RecipeAction) -> Void = { _ in }) -> RecipeAction {
        var action = RecipeAction(kind); edit(&action); return action
    }

    /// Starting points the user can edit. Apps are ones included with macOS.
    public static var all: [Recipe] {
        let terminal = AppRef(bundleID: "com.apple.Terminal", name: "Terminal")
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let notes = AppRef(bundleID: "com.apple.Notes", name: "Notes")
        let mail = AppRef(bundleID: "com.apple.mail", name: "Mail")
        let calendar = AppRef(bundleID: "com.apple.iCal", name: "Calendar")
        func launch(_ app: AppRef) -> RecipeAction { action(.launchApp) { $0.app = app } }
        func ready(_ app: AppRef) -> RecipeAction { action(.waitForApp) { $0.app = app; $0.seconds = 15 } }
        return [
            Recipe(name: "Start Coding", icon: "chevron.left.forwardslash.chevron.right", actions: [
                launch(terminal), launch(safari), ready(safari),
                action(.applyLayout) { $0.preset = .leftRight }, action(.startKeepAwake) { $0.seconds = 7200 },
            ]),
            Recipe(name: "Start Studying", icon: "book", actions: [
                launch(notes), launch(safari), ready(notes), action(.applyLayout) { $0.preset = .mainSidebar },
                action(.startTimer) { $0.seconds = 2700; $0.text = "Study block" },
            ]),
            Recipe(name: "Business Workspace", icon: "briefcase", actions: [
                launch(mail), launch(calendar), ready(calendar), action(.applyLayout) { $0.preset = .leftRight },
            ]),
            Recipe(name: "Presentation Mode", icon: "play.rectangle", actions: [
                action(.startSession) { $0.text = "Presentation" }, action(.startKeepAwake) { $0.seconds = 3600 },
                action(.notify) { $0.text = "Your other windows are minimized and the Mac will stay awake." },
            ]),
            Recipe(name: "Temporary Focus Session", icon: "scope", actions: [
                action(.startSession) { $0.text = "Focus" }, action(.startTimer) { $0.seconds = 1500; $0.text = "Focus session" },
            ]),
            Recipe(name: "Finish Work", icon: "moon", actions: [
                action(.stopKeepAwake), action(.restoreParked), action(.notify) { $0.text = "Keep-awake is off and parked windows are back." },
            ]),
        ]
    }
}
