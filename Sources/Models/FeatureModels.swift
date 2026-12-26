import CoreGraphics
import Foundation

public enum Module: String, Codable, CaseIterable, Identifiable {
    case workspaces, sessions, clipboard, groups, history, parking, recipes, waiting
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .workspaces: return "Workspaces"
        case .sessions: return "Temporary Sessions"
        case .clipboard: return "Clipboard Bridge"
        case .groups: return "Window Groups"
        case .history: return "Layout History"
        case .parking: return "Window Parking"
        case .recipes: return "Recipes"
        case .waiting: return "Waiting Mode"
        }
    }

    public var symbol: String {
        switch self {
        case .workspaces: return "square.stack.3d.up"
        case .sessions: return "arrow.uturn.backward.circle"
        case .clipboard: return "arrow.left.arrow.right.square"
        case .groups: return "rectangle.3.group"
        case .history: return "clock.arrow.circlepath"
        case .parking: return "parkingsign.circle"
        case .recipes: return "list.bullet.rectangle"
        case .waiting: return "hourglass"
        }
    }

    public var summary: String {
        switch self {
        case .workspaces: return "Keep the apps, windows, files and notes of each project together."
        case .sessions: return "Pause what you are doing, handle something else, then return."
        case .clipboard: return "Collect several copies from one window and paste them into another."
        case .groups: return "Arrange windows from different apps and move them as one."
        case .history: return "Undo and redo changes to your window layout."
        case .parking: return "Set windows aside at the screen edge and bring them back in place."
        case .recipes: return "Run a sequence of desktop steps with one action."
        case .waiting: return "Watch an app, process, file or timer, and keep the Mac awake."
        }
    }

    public var needsAccessibility: Bool {
        switch self {
        case .workspaces, .sessions, .groups, .history, .parking, .clipboard: return true
        case .recipes, .waiting: return false
        }
    }
}

public struct Workspace: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var icon = "folder"
    public var colorHex = "#6366F1"
    public var apps: [AppRef] = []
    public var windows: [WindowRef] = []
    public var pinned: [FileRef] = []
    public var shelf: [FileRef] = []
    public var urls: [String] = []
    public var notes = ""
    public var shortcut: KeyCombo?
    public var keepAwake = false
    public var timerMinutes: Int?
    public var recipeIDs: [UUID] = []
    public var hideOtherApps = false
    public var openItemsOnActivate = false
    public var autoUpdateArrangement = true
    public var parkingEdge: ScreenEdge?
    public var lastActivated: Date?

    public init(name: String) { self.name = name }

    /// Bundle identifiers this workspace considers its own.
    public var bundleIDs: Set<String> { Set(apps.map(\.bundleID)).union(windows.map(\.bundleID)) }
}

public struct TemporarySession: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var startedAt = Date()
    public var notes = ""
    public var shelf: [FileRef] = []
    public var apps: [AppRef] = []
    public var timerEndsAt: Date?
    /// The desktop as it was before this session started.
    public var before: DesktopSnapshot
    /// Windows this session minimized, so that only those are brought back.
    public var minimizedByUs: [WindowRef] = []
    public var originWorkspaceID: UUID?
}

public enum ScreenEdge: String, Codable, CaseIterable, Identifiable {
    case left, right, top, bottom
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public var isVertical: Bool { self == .left || self == .right }
}

public struct WindowGroup: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var members: [WindowRef]
    public var originals: [WindowRef]
    public var linkedMove = false
    public var linkedResize = false
    public var isSaved = false
    public var customLayout: [UnitRect]?

    public init(name: String, members: [WindowRef]) {
        self.name = name; self.members = members; self.originals = members
    }
}

public struct ParkedWindow: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var ref: WindowRef
    public var parkedAt = Date()
    public var category = ""
    public var returnAt: Date?
    public var contextID: String
    public var shortcut: KeyCombo?

    public init(ref: WindowRef, contextID: String) { self.ref = ref; self.contextID = contextID }
}

// MARK: - Recipes

public enum RecipeActionKind: String, Codable, CaseIterable, Identifiable {
    case launchApp, openFile, openFolder, openURL, activateWorkspace, startSession, returnToPrevious, applyLayout
    case moveToDisplay, minimizeWindow, restoreWindow, activateGroup, parkWindow, restoreParked, startTimer, wait
    case waitForApp, startKeepAwake, stopKeepAwake, activateClipboard, activateShelf, notify, restoreLayout
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .launchApp: return "Launch application"
        case .openFile: return "Open file"
        case .openFolder: return "Open folder"
        case .openURL: return "Open URL"
        case .activateWorkspace: return "Activate workspace"
        case .startSession: return "Start temporary session"
        case .returnToPrevious: return "Return to previous"
        case .applyLayout: return "Apply window layout"
        case .moveToDisplay: return "Move window to next display"
        case .minimizeWindow: return "Minimize window"
        case .restoreWindow: return "Restore window"
        case .activateGroup: return "Activate window group"
        case .parkWindow: return "Park window"
        case .restoreParked: return "Restore parked windows"
        case .startTimer: return "Start timer"
        case .wait: return "Wait"
        case .waitForApp: return "Wait for application"
        case .startKeepAwake: return "Start keep-awake"
        case .stopKeepAwake: return "Stop keep-awake"
        case .activateClipboard: return "Use clipboard collection"
        case .activateShelf: return "Use file shelf"
        case .notify: return "Show notification"
        case .restoreLayout: return "Restore previous layout"
        }
    }

    public var symbol: String {
        switch self {
        case .launchApp: return "app.badge"
        case .openFile: return "doc"
        case .openFolder: return "folder"
        case .openURL: return "link"
        case .activateWorkspace: return "square.stack.3d.up"
        case .startSession: return "pause.circle"
        case .returnToPrevious: return "arrow.uturn.backward"
        case .applyLayout: return "rectangle.split.2x1"
        case .moveToDisplay: return "display.2"
        case .minimizeWindow: return "minus.square"
        case .restoreWindow: return "plus.square"
        case .activateGroup: return "rectangle.3.group"
        case .parkWindow: return "parkingsign.circle"
        case .restoreParked: return "arrow.up.forward.square"
        case .startTimer: return "timer"
        case .wait: return "hourglass"
        case .waitForApp: return "app.connected.to.app.below.fill"
        case .startKeepAwake: return "cup.and.saucer"
        case .stopKeepAwake: return "moon.zzz"
        case .activateClipboard: return "doc.on.clipboard"
        case .activateShelf: return "tray"
        case .notify: return "bell"
        case .restoreLayout: return "arrow.counterclockwise"
        }
    }

    /// Actions acting on one window: a chosen app's window, or the focused window when no app is chosen.
    public var targetsWindow: Bool {
        [.moveToDisplay, .minimizeWindow, .restoreWindow, .parkWindow].contains(self)
    }
}

public struct RecipeAction: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var kind: RecipeActionKind
    public var enabled = true
    public var app: AppRef?
    public var file: FileRef?
    public var text = ""
    public var seconds: Double = 5
    public var targetID: UUID?
    public var preset: LayoutPreset = .leftRight

    public init(_ kind: RecipeActionKind) { self.kind = kind }
}

public enum RecipeTrigger: Codable, Hashable {
    case workspaceActivated(UUID)
    case appLaunched(AppRef)
    case appTerminated(AppRef)
    /// Weekdays use Calendar numbering (1 = Sunday). An empty set means every day.
    case schedule(hour: Int, minute: Int, weekdays: Set<Int>)
}

public struct Recipe: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var name: String
    public var icon = "bolt"
    public var actions: [RecipeAction]
    public var triggers: [RecipeTrigger] = []
    public var shortcut: KeyCombo?
    public var enabled = true
    public var needsReview = false
    public var isFavorite = false
    public var stopOnError = true
    public var rollbackOnFailure = false

    public init(name: String, icon: String = "bolt", actions: [RecipeAction]) {
        self.name = name; self.icon = icon; self.actions = actions
    }
}

// MARK: - Waiting

public struct ProcessIdentity: Codable, Hashable {
    public var pid: Int32
    /// Start time in microseconds since 1970. Combined with the PID this survives PID reuse.
    public var startTime: Int64
    public var name: String
    public init(pid: Int32, startTime: Int64, name: String) { self.pid = pid; self.startTime = startTime; self.name = name }
}

public enum WaitTarget: Hashable {
    case app(ProcessIdentity)
    case process(ProcessIdentity)
    case fileAppears(path: String)
    case fileReachesSize(path: String, bytes: Int64)
    case fileStable(path: String, seconds: Double)
    case download(folder: String, seconds: Double)
    case duration(seconds: Double)
    case manual

    public var title: String {
        switch self {
        case .app(let p): return "\(p.name) quits"
        case .process(let p): return "\(p.name) (PID \(p.pid)) exits"
        case .fileAppears(let path): return "\((path as NSString).lastPathComponent) appears"
        case .fileReachesSize(let path, let bytes):
            return "\((path as NSString).lastPathComponent) reaches \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        case .fileStable(let path, let s): return "\((path as NSString).lastPathComponent) is unchanged for \(Int(s)) s"
        case .download(let folder, _): return "a new download settles in \((folder as NSString).lastPathComponent)"
        case .duration(let s): return "\(Format.duration(s)) passes"
        case .manual: return "you mark it complete"
        }
    }

    public var symbol: String {
        switch self {
        case .app: return "app"
        case .process: return "gearshape.2"
        case .fileAppears, .fileReachesSize, .fileStable: return "doc"
        case .download: return "arrow.down.circle"
        case .duration: return "timer"
        case .manual: return "hand.tap"
        }
    }
}

public struct WaitOptions: Hashable {
    public var preventIdleSleep = true
    public var preventDisplaySleep = false
    public var notify = true
    public var playSound = false
    public var parkWindowID: WindowID?
    public var restoreWindow = false
    public var restoreWorkspaceID: UUID?
    public var maximumDuration: Double?
    public var minimumBattery: Int?
    public var onlyOnPower = false
    /// Keeps the assertion regardless of the battery rules above.
    public var overrideBattery = false
    public init() {}
}

public struct WaitSession: Identifiable, Hashable {
    public enum State: Hashable { case waiting, completed, cancelled, failed }
    public var id = UUID()
    public var name: String
    public var target: WaitTarget
    public var options: WaitOptions
    public var startedAt = Date()
    public var endedAt: Date?
    public var state: State = .waiting
    /// What was actually observed. Never claims that the underlying task succeeded.
    public var outcome = ""
    public init(name: String, target: WaitTarget, options: WaitOptions) {
        self.name = name; self.target = target; self.options = options
    }
}

public enum Format {
    public static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        if m > 0 { return s > 0 ? "\(m) min \(s) s" : "\(m) min" }
        return "\(s) s"
    }

    public static func percentage(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
}
