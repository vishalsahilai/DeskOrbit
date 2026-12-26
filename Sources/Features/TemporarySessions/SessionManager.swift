import Foundation

@MainActor
public final class SessionManager: ObservableObject {
    /// Outermost session first.
    @Published public private(set) var stack: [TemporarySession]
    /// True when sessions from an earlier run are waiting for the user's decision.
    @Published public private(set) var needsRecovery: Bool
    @Published public private(set) var isBusy = false

    private let windows: WindowService
    private let database: Database
    private let settings: SettingsStore
    private let notifier: Notifying
    private var timer: Timer?
    private var notifiedTimers = Set<UUID>()
    var onContextChange: (() -> Void)?
    var onEnded: ((UUID) -> Void)?
    var onProblems: (([String]) -> Void)?

    public init(windows: WindowService, database: Database, settings: SettingsStore, notifier: Notifying) {
        self.windows = windows; self.database = database; self.settings = settings; self.notifier = notifier
        let saved = database.load(TemporarySession.self, kind: .session)
        stack = saved
        needsRecovery = !saved.isEmpty
    }

    public var current: TemporarySession? { needsRecovery ? nil : stack.last }

    public func start() { scheduleTimer() }
    public func stop() { timer?.invalidate(); timer = nil }

    @discardableResult
    public func begin(name: String = "", apps: [AppRef] = [], minutes: Int? = nil, workspaceID: UUID? = nil) async -> TemporarySession? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        needsRecovery = false
        let before = await windows.snapshot()
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var session = TemporarySession(name: trimmed.isEmpty ? "Session \(stack.count + 1)" : trimmed, before: before)
        session.apps = apps
        session.originWorkspaceID = workspaceID
        session.timerEndsAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        if settings.value.sessionMinimizesWindows {
            // Apps chosen for the session are shared, so their windows stay visible.
            let keep = Set(apps.map(\.bundleID))
            session.minimizedByUs = windows.windows.filter {
                !$0.ref.minimized && !$0.ref.hidden && $0.canMinimize && !keep.contains($0.ref.bundleID)
            }.map(\.ref)
        }
        // Saved before any window changes so an unexpected quit can still be undone.
        stack.append(session)
        save()
        onContextChange?()
        let targets = windows.windows.filter { session.minimizedByUs.contains($0.ref) }
        let report = await windows.apply(targets.map { WindowChange($0, minimized: true) }, kind: .session, title: "Started \(session.name)")
        if !report.problems.isEmpty { onProblems?(report.problems) }
        scheduleTimer()
        return session
    }

    public func returnToPrevious() async { await unwind(to: stack.count - 1) }
    public func returnToOriginal() async { await unwind(to: 0) }

    /// Ends sessions until `depth` remain, then restores the desktop from before the outermost ended one.
    private func unwind(to depth: Int) async {
        guard !isBusy, depth >= 0, depth < stack.count else { return }
        isBusy = true
        defer { isBusy = false }
        needsRecovery = false
        let ending = Array(stack[depth...])
        let target = ending[0]
        let (report, missing) = await windows.restore(target.before.windows, kind: .session, title: "Returned from \(target.name)")
        await windows.focus(target.before.focused)
        finish(ending, depth: depth)
        var problems = report.problems
        if !missing.isEmpty { problems.append("\(missing.count) window\(missing.count == 1 ? " was" : "s were") closed in the meantime.") }
        if !problems.isEmpty { onProblems?(problems) }
    }

    /// Drops the current session but still brings back the windows it minimized.
    public func discardCurrent() async {
        guard !isBusy, let session = stack.last else { return }
        isBusy = true
        defer { isBusy = false }
        needsRecovery = false
        let live = await windows.refresh()
        let match = WindowMatcher.match(session.minimizedByUs, in: live)
        await windows.apply(match.values.filter(\.ref.minimized).map { WindowChange($0, minimized: false) }, kind: .session, title: "Discarded \(session.name)")
        finish([session], depth: stack.count - 1)
    }

    private func finish(_ ending: [TemporarySession], depth: Int) {
        stack.removeSubrange(depth...)
        save()
        ending.forEach { onEnded?($0.id); notifiedTimers.remove($0.id) }
        scheduleTimer()
        onContextChange?()
    }

    /// Builds a permanent workspace from the current session's notes, shelf and open windows.
    public func makeWorkspace() async -> Workspace? {
        guard let session = stack.last else { return nil }
        var workspace = Workspace(name: session.name)
        workspace.notes = session.notes; workspace.shelf = session.shelf; workspace.apps = session.apps
        workspace.windows = await windows.refresh().map(\.ref).filter { !$0.minimized && !$0.hidden }
        for ref in workspace.windows where !workspace.apps.contains(where: { $0.bundleID == ref.bundleID }) {
            workspace.apps.append(AppRef(bundleID: ref.bundleID, name: ref.appName))
        }
        return workspace
    }

    public func editCurrent(_ body: (inout TemporarySession) -> Void) {
        guard !stack.isEmpty else { return }
        body(&stack[stack.count - 1])
        save()
    }

    // MARK: Recovery

    public func resumeRecovered() { needsRecovery = false; scheduleTimer(); onContextChange?() }
    public func forgetRecovered() {
        let old = stack
        stack = []; needsRecovery = false
        save()
        old.forEach { onEnded?($0.id) }
        onContextChange?()
    }

    private func scheduleTimer() {
        timer?.invalidate(); timer = nil
        guard !needsRecovery, let next = stack.filter({ !notifiedTimers.contains($0.id) }).compactMap(\.timerEndsAt).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(0.1, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerFired() }
        }
    }

    private func timerFired() {
        for session in stack where (session.timerEndsAt ?? .distantFuture) <= Date() && notifiedTimers.insert(session.id).inserted {
            notifier.post(title: "\(session.name): time is up", body: "Return to your previous task when you are ready.", sound: true)
        }
        scheduleTimer()
    }

    private func save() { database.replaceAll(stack, kind: .session) }
    func reset() { stack = []; needsRecovery = false; stop() }
}
