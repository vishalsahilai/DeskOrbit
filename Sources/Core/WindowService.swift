import AppKit

public struct WindowChange {
    public var window: LiveWindow
    public var frame: CGRect?
    public var minimized: Bool?
    public var hidden: Bool?
    public init(_ window: LiveWindow, frame: CGRect? = nil, minimized: Bool? = nil, hidden: Bool? = nil) {
        self.window = window; self.frame = frame; self.minimized = minimized; self.hidden = hidden
    }
}

public struct ChangeReport {
    public var changes: [HistoryChange] = []
    public var liveIDs: [WindowID] = []
    public var problems: [String] = []
}

/// The single path through which every feature moves, resizes, hides or minimizes windows.
@MainActor
public final class WindowService: ObservableObject {
    public enum Scope: Equatable { case all, pids(Set<Int32>) }

    @Published public private(set) var windows: [LiveWindow] = []
    public let system: WindowSystem
    public let displays: DisplayProviding
    /// Receives each completed multi-window operation as one transaction.
    var recorder: ((HistoryKind, String, ChangeReport) -> Void)?

    private struct Expectation { var frame: CGRect?; var minimized: Bool?; var at: Date }
    private var expectations: [WindowID: Expectation] = [:]
    private var subscribers: [String: (scope: Scope, handler: (WindowEvent) -> Void)] = [:]
    private var tokens: [NSObjectProtocol] = []

    public init(system: WindowSystem, displays: DisplayProviding) {
        self.system = system; self.displays = displays
    }

    @discardableResult
    public func refresh() async -> [LiveWindow] {
        let list = await system.windows()
        if list != windows { windows = list }
        let ids = Set(list.map(\.id))
        expectations = expectations.filter { ids.contains($0.key) }
        return list
    }

    public func snapshot() async -> DesktopSnapshot {
        let list = await refresh()
        return DesktopSnapshot(windows: list.map(\.ref), focused: await system.focusedWindow()?.ref)
    }

    /// Applies changes in order. Failures are collected, and the remaining windows are still handled.
    @discardableResult
    public func apply(_ changes: [WindowChange], kind: HistoryKind, title: String, record: Bool = true) async -> ChangeReport {
        var report = ChangeReport()
        for change in changes {
            let id = change.window.id
            let before = await system.window(id)?.ref ?? change.window.ref
            expectations[id] = Expectation(frame: change.frame, minimized: change.minimized, at: Date())
            do {
                if change.hidden == false, before.hidden { await system.setAppHidden(false, pid: id.pid) }
                if change.minimized == false, before.minimized { try await system.setMinimized(false, of: id) }
                if let frame = change.frame, !Geometry.approximatelyEqual(frame, before.frame, tolerance: 1) {
                    let actual = try await system.setFrame(frame, of: id)
                    expectations[id] = Expectation(frame: actual, minimized: change.minimized, at: Date())
                    if abs(actual.width - frame.width) > 12 || abs(actual.height - frame.height) > 12 {
                        report.problems.append("\(before.appName) kept its own size limit.")
                    }
                }
                if change.minimized == true, !before.minimized { try await system.setMinimized(true, of: id) }
                if change.hidden == true, !before.hidden { await system.setAppHidden(true, pid: id.pid) }
            } catch {
                report.problems.append("\(before.appName): \(error.localizedDescription)")
            }
            guard let after = await system.window(id)?.ref else { continue }
            var state = WindowState(after)
            // Hiding is asynchronous, so the requested value is recorded.
            if let hidden = change.hidden { state.hidden = hidden }
            if state != WindowState(before) {
                report.changes.append(HistoryChange(window: after, before: WindowState(before), after: state))
                report.liveIDs.append(id)
            }
        }
        report.problems = Array(NSOrderedSet(array: report.problems)) as? [String] ?? report.problems
        if record, !report.changes.isEmpty { recorder?(kind, title, report) }
        return report
    }

    /// Restores saved states onto whichever of the saved windows are still open.
    public func restore(_ saved: [WindowRef], kind: HistoryKind, title: String, record: Bool = true) async -> (ChangeReport, missing: [WindowRef]) {
        let live = await refresh()
        let match = WindowMatcher.match(saved, in: live)
        let screens = displays.displays
        let changes = saved.indices.compactMap { index -> WindowChange? in
            guard let window = match[index] else { return nil }
            let ref = saved[index]
            let frame = ref.minimized ? nil : Geometry.restoredFrame(ref.frame, savedDisplay: ref.display, displays: screens)
            return WindowChange(window, frame: frame, minimized: ref.minimized, hidden: ref.hidden ? nil : false)
        }
        let report = await apply(changes, kind: kind, title: title, record: record)
        return (report, saved.indices.filter { match[$0] == nil }.map { saved[$0] })
    }

    public func focus(_ ref: WindowRef?) async {
        guard let ref, let window = WindowMatcher.match([ref], in: windows)[0] else { return }
        try? await system.focus(window.id)
    }

    /// True when an event was caused by this app rather than by the user.
    public func isOwnChange(_ id: WindowID, frame: CGRect? = nil, minimized: Bool? = nil) -> Bool {
        guard let expected = expectations[id] else { return false }
        if Date().timeIntervalSince(expected.at) < 0.4 { return true }
        if let frame, let wanted = expected.frame { return Geometry.approximatelyEqual(frame, wanted) }
        if let minimized, let wanted = expected.minimized { return minimized == wanted }
        return false
    }

    /// Forgets our last change once the user has taken over the window.
    func userTookOver(_ id: WindowID) { expectations[id] = nil }

    // MARK: Observation

    public func subscribe(_ name: String, scope: Scope, handler: @escaping (WindowEvent) -> Void) {
        subscribers[name] = (scope, handler)
        updateObservation()
    }

    public func unsubscribe(_ name: String) {
        guard subscribers.removeValue(forKey: name) != nil else { return }
        updateObservation()
    }

    public var isObserving: Bool { !subscribers.isEmpty }

    public func updateObservation() {
        var pids = Set<Int32>()
        for subscriber in subscribers.values {
            switch subscriber.scope {
            case .all: pids.formUnion(AppLauncher.runningApps().map(\.processIdentifier))
            case .pids(let set): pids.formUnion(set)
            }
        }
        if subscribers.isEmpty {
            tokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            tokens = []
        } else if tokens.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            tokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                // New apps need a moment before they accept accessibility observers.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { self?.updateObservation() } }
            })
            tokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    if let pid { self?.dispatch(.appTerminated(pid)) }
                    self?.updateObservation()
                }
            })
        }
        let system = system
        let handler: @MainActor (WindowEvent) -> Void = { [weak self] event in self?.dispatch(event) }
        Task { await system.observe(pids: pids, handler: handler) }
    }

    func dispatch(_ event: WindowEvent) {
        for subscriber in subscribers.values { subscriber.handler(event) }
    }
}

public extension Array where Element == String {
    /// A readable single message for a list of problems.
    var summary: String? {
        isEmpty ? nil : prefix(3).joined(separator: "\n") + (count > 3 ? "\nand \(count - 3) more." : "")
    }
}
