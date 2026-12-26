import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }
}

public struct ShortcutBinding: Codable, Hashable {
    public var command: AppCommand
    public var combo: KeyCombo?
}

public struct AppSettings: Codable, Hashable {
    public var onboardingDone = false
    public var enabledModules = Set(Module.allCases)
    public var appearance = AppearanceMode.system
    public var accentHex = "#6366F1"
    public var showDockIcon = true
    /// Only differences from the defaults are stored.
    public var shortcuts: [ShortcutBinding] = []

    public var windowGap = 8.0
    public var sessionMinimizesWindows = true

    public var clipboardHistoryEnabled = false
    public var clipboardPersist = false
    public var clipboardMaxItems = 50
    public var clipboardExpiryMinutes = 60
    public var excludedApps = ClipboardRules.defaultExcluded
    public var transferMode = TransferMode.lines
    public var customDelimiter = ";"
    public var columnsPerRow = 1
    public var columnHeaders: [String] = []
    public var includeHeaders = false

    public var historyTracksExternal = false
    public var historyLimit = 100
    public var historyDays = 7

    public var parkingEdge = ScreenEdge.right
    public var parkingWidth = 240.0
    public var parkingIconSize = 28.0
    public var parkingHideDelay = 0.6
    public var parkingOpacity = 1.0
    public var parkingExpandOnHover = true
    public var parkingThumbnails = false
    public var parkingPerWorkspace = false

    public var waitMinimumBattery = 20
    public var waitOnlyOnPower = false
    public var waitMaximumHours = 8.0

    public init() {}

    /// Tolerates missing keys so settings written by other versions still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        let d = AppSettings()
        onboardingDone = get(.onboardingDone, d.onboardingDone)
        enabledModules = get(.enabledModules, d.enabledModules)
        appearance = get(.appearance, d.appearance)
        accentHex = get(.accentHex, d.accentHex)
        showDockIcon = get(.showDockIcon, d.showDockIcon)
        shortcuts = get(.shortcuts, d.shortcuts)
        windowGap = min(max(get(.windowGap, d.windowGap), 0), 40)
        sessionMinimizesWindows = get(.sessionMinimizesWindows, d.sessionMinimizesWindows)
        clipboardHistoryEnabled = get(.clipboardHistoryEnabled, d.clipboardHistoryEnabled)
        clipboardPersist = get(.clipboardPersist, d.clipboardPersist)
        clipboardMaxItems = min(max(get(.clipboardMaxItems, d.clipboardMaxItems), 5), 500)
        clipboardExpiryMinutes = max(get(.clipboardExpiryMinutes, d.clipboardExpiryMinutes), 0)
        excludedApps = get(.excludedApps, d.excludedApps)
        transferMode = get(.transferMode, d.transferMode)
        customDelimiter = get(.customDelimiter, d.customDelimiter)
        columnsPerRow = min(max(get(.columnsPerRow, d.columnsPerRow), 1), 50)
        columnHeaders = Array(get(.columnHeaders, d.columnHeaders).prefix(50))
        includeHeaders = get(.includeHeaders, d.includeHeaders)
        historyTracksExternal = get(.historyTracksExternal, d.historyTracksExternal)
        historyLimit = min(max(get(.historyLimit, d.historyLimit), 10), 1000)
        historyDays = min(max(get(.historyDays, d.historyDays), 1), 90)
        parkingEdge = get(.parkingEdge, d.parkingEdge)
        parkingWidth = min(max(get(.parkingWidth, d.parkingWidth), 160), 420)
        parkingIconSize = min(max(get(.parkingIconSize, d.parkingIconSize), 16), 64)
        parkingHideDelay = min(max(get(.parkingHideDelay, d.parkingHideDelay), 0), 5)
        parkingOpacity = min(max(get(.parkingOpacity, d.parkingOpacity), 0.4), 1)
        parkingExpandOnHover = get(.parkingExpandOnHover, d.parkingExpandOnHover)
        parkingThumbnails = get(.parkingThumbnails, d.parkingThumbnails)
        parkingPerWorkspace = get(.parkingPerWorkspace, d.parkingPerWorkspace)
        waitMinimumBattery = min(max(get(.waitMinimumBattery, d.waitMinimumBattery), 0), 95)
        waitOnlyOnPower = get(.waitOnlyOnPower, d.waitOnlyOnPower)
        waitMaximumHours = min(max(get(.waitMaximumHours, d.waitMaximumHours), 0.25), 72)
    }

    public func combo(for command: AppCommand) -> KeyCombo? {
        if let override = shortcuts.first(where: { $0.command == command }) { return override.combo }
        return AppCommand.defaults[command]
    }

    public mutating func setCombo(_ combo: KeyCombo?, for command: AppCommand) {
        shortcuts.removeAll { $0.command == command }
        if combo != AppCommand.defaults[command] { shortcuts.append(ShortcutBinding(command: command, combo: combo)) }
    }
}

@MainActor
public final class SettingsStore: ObservableObject {
    nonisolated static let key = "settings"
    private let defaults: UserDefaults
    @Published public var value: AppSettings {
        didSet {
            guard value != oldValue else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
            onChange?(oldValue, value)
        }
    }
    var onChange: ((AppSettings, AppSettings) -> Void)?

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        value = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
    }

    public func isEnabled(_ module: Module) -> Bool { value.enabledModules.contains(module) }

    public func reset() {
        defaults.removeObject(forKey: Self.key)
        value = AppSettings()
    }
}
