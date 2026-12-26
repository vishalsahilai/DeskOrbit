import Foundation

public typealias RecipeRollback = @MainActor () async -> Void

public struct RecipeError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Performs single actions. The app supplies the real one and tests supply a fake.
@MainActor
public protocol RecipeHost: AnyObject {
    /// Returns a closure that reverses the action, or nil when it cannot be reversed.
    func perform(_ action: RecipeAction) async throws -> RecipeRollback?
    func exists(target: UUID, for kind: RecipeActionKind) -> Bool
    func isInstalled(_ bundleID: String) -> Bool
}

public enum RecipeValidator {
    public static let maximumActions = 100

    /// Problems that prevent an action from running, keyed by action.
    @MainActor
    public static func problems(in recipe: Recipe, host: RecipeHost) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for action in recipe.actions where action.enabled {
            if let problem = problem(action, host: host) { result[action.id] = problem }
        }
        return result
    }

    @MainActor
    static func problem(_ action: RecipeAction, host: RecipeHost) -> String? {
        switch action.kind {
        case .launchApp, .waitForApp:
            guard let app = action.app else { return "Choose an application." }
            if !host.isInstalled(app.bundleID) { return "\(app.name) is not installed." }
        case .openFile, .openFolder:
            guard let file = action.file else { return action.kind == .openFile ? "Choose a file." : "Choose a folder." }
            guard let url = file.resolve() else { return "\(file.name) was moved or deleted." }
            if !SafeURL.isSafeDocument(url) { return "\(file.name) can run code, so recipes can’t open it." }
        case .openURL:
            if SafeURL.parse(action.text) == nil { return "Enter a web or mail address." }
        case .activateWorkspace, .activateGroup, .activateClipboard, .activateShelf:
            guard let id = action.targetID, host.exists(target: id, for: action.kind) else {
                return action.kind == .activateGroup ? "Choose a saved group." : "Choose a workspace."
            }
        case .notify:
            if action.text.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a message." }
        default: break
        }
        if [.wait, .waitForApp, .startTimer].contains(action.kind), !(0.1...86_400).contains(action.seconds) {
            return "Choose a duration up to 24 hours."
        }
        return nil
    }

    /// Structural checks for imported data that do not depend on this Mac.
    public static func structuralProblem(_ recipe: Recipe) -> String? {
        if recipe.name.isEmpty || recipe.name.count > 200 { return "The recipe name is not valid." }
        if recipe.actions.count > maximumActions { return "The recipe has more than \(maximumActions) actions." }
        if Set(recipe.actions.map(\.id)).count != recipe.actions.count { return "The recipe repeats an action identifier." }
        for action in recipe.actions {
            if !action.seconds.isFinite || action.seconds < 0 { return "The recipe has a duration that is not valid." }
            if action.kind == .openURL, !action.text.isEmpty, SafeURL.parse(action.text) == nil { return "The recipe contains a blocked address." }
            if let file = action.file, SafeURL.blockedExtensions.contains((file.path as NSString).pathExtension.lowercased()) {
                return "The recipe opens a file that can run code."
            }
        }
        for case .schedule(let hour, let minute, let days) in recipe.triggers
        where !(0..<24).contains(hour) || !(0..<60).contains(minute) || !days.isSubset(of: Set(1...7)) {
            return "The recipe has a schedule that is not valid."
        }
        return nil
    }

    /// Finds a recipe that would start itself through workspace or application triggers.
    public static func hasLoop(startingAt recipe: Recipe, all: [Recipe]) -> Bool {
        let list = all.filter { $0.id != recipe.id && $0.enabled } + [recipe]
        func next(_ recipe: Recipe) -> [Recipe] {
            recipe.actions.filter(\.enabled).flatMap { action -> [Recipe] in
                list.filter { candidate in
                    candidate.triggers.contains { trigger in
                        switch trigger {
                        case .workspaceActivated(let id): return action.kind == .activateWorkspace && action.targetID == id
                        case .appLaunched(let app): return action.kind == .launchApp && action.app?.bundleID == app.bundleID
                        default: return false
                        }
                    }
                }
            }
        }
        var visited = Set<UUID>(), queue = next(recipe)
        while let current = queue.popLast() {
            if current.id == recipe.id { return true }
            if visited.insert(current.id).inserted { queue += next(current) }
        }
        return false
    }
}

public enum RecipeStepStatus: Equatable {
    case pending, running, done, skipped, failed(String), rolledBack, cancelled
}

public struct RecipeRun: Identifiable {
    public enum Outcome: Equatable { case running, finished, finishedWithErrors, failed, cancelled }
    public let id = UUID()
    public let recipe: Recipe
    public var steps: [RecipeStepStatus]
    public var outcome = Outcome.running
    public let startedAt = Date()
    public var endedAt: Date?

    public var progress: Double {
        guard !steps.isEmpty else { return 1 }
        return Double(steps.filter { $0 != .pending && $0 != .running }.count) / Double(steps.count)
    }
}

public enum RecipeSchedule {
    public static func next(hour: Int, minute: Int, weekdays: Set<Int>, after date: Date, calendar: Calendar = .current) -> Date? {
        let days: [Int?] = weekdays.isEmpty ? [nil] : weekdays.map { $0 }
        return days.compactMap { day in
            calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: day), matchingPolicy: .nextTime)
        }.min()
    }
}

/// Runs one recipe from start to finish.
@MainActor
public final class RecipeRunner {
    /// Recipes that led to the current task, used to stop loops.
    @TaskLocal static var chain: [UUID] = []
    static let maximumDepth = 5
    var stepTimeout = 30.0
    private let host: RecipeHost

    public init(host: RecipeHost) { self.host = host }

    public func run(_ recipe: Recipe, update: (RecipeRun) -> Void) async -> RecipeRun {
        var state = RecipeRun(recipe: recipe, steps: recipe.actions.map { $0.enabled ? .pending : .skipped })
        var rollbacks: [(Int, RecipeRollback)] = []
        var failed = false
        update(state)
        await Self.$chain.withValue(Self.chain + [recipe.id]) {
            for (index, action) in recipe.actions.enumerated() where action.enabled {
                if Task.isCancelled { state.outcome = .cancelled; break }
                state.steps[index] = .running
                update(state)
                do {
                    if let problem = RecipeValidator.problem(action, host: host) { throw RecipeError(problem) }
                    if let rollback = try await withTimeout(limit(action), { try await self.host.perform(action) }) {
                        rollbacks.append((index, rollback))
                    }
                    try Task.checkCancellation()
                    state.steps[index] = .done
                } catch is CancellationError {
                    state.steps[index] = .cancelled
                    state.outcome = .cancelled
                } catch {
                    state.steps[index] = .failed(error.localizedDescription)
                    failed = true
                }
                update(state)
                if state.outcome == .cancelled || (failed && recipe.stopOnError) { break }
            }
        }
        for index in state.steps.indices where state.steps[index] == .pending {
            state.steps[index] = state.outcome == .cancelled ? .cancelled : .skipped
        }
        if state.outcome != .cancelled { state.outcome = !failed ? .finished : recipe.stopOnError ? .failed : .finishedWithErrors }
        if recipe.rollbackOnFailure, state.outcome == .failed || state.outcome == .cancelled {
            // A cancelled task would cancel the rollback's own waits, so it runs in a new one.
            let work = Array(rollbacks.reversed())
            await Task { for (_, rollback) in work { await rollback() } }.value
            for (index, _) in work { state.steps[index] = .rolledBack }
        }
        state.endedAt = Date()
        update(state)
        return state
    }

    private func limit(_ action: RecipeAction) -> Double {
        switch action.kind {
        case .wait: return action.seconds + 5
        case .waitForApp: return action.seconds + 1
        default: return stepTimeout
        }
    }

    private func withTimeout(_ seconds: Double, _ work: @escaping @MainActor () async throws -> RecipeRollback?) async throws -> RecipeRollback? {
        final class Box: @unchecked Sendable { var value: RecipeRollback? }
        let box = Box()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in box.value = try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw RecipeError("The step took longer than \(Format.duration(seconds)).")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
        return box.value
    }
}
