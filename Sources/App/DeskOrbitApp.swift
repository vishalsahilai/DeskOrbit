import AppKit
import SwiftUI

public struct DeskOrbitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    public init() {}

    public var body: some Scene {
        Window("DeskOrbit", id: "main") {
            RootView().environmentObject(delegate.model)
        }
        .defaultSize(width: 1050, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.model.selection = .settings; delegate.showMain() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button("DeskOrbit Help") { delegate.model.selection = .help; delegate.showMain() }
            }
        }
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public static var dependencies: @MainActor () -> AppModel.Dependencies = { .live() }
    public private(set) lazy var model: AppModel = Self.makeModel()
    public private(set) static weak var current: AppDelegate?
    private var statusMenu: StatusMenuController?
    private var panels: PanelController?

    /// `DESKORBIT_DATA_DIR` runs the app with a separate, isolated profile.
    private static func makeModel() -> AppModel {
        var directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeskOrbit")
        var defaults = UserDefaults.standard
        if let custom = ProcessInfo.processInfo.environment["DESKORBIT_DATA_DIR"], !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
            // An absolute path keeps the profile's settings beside its data instead of in ~/Library/Preferences.
            defaults = UserDefaults(suiteName: directory.appendingPathComponent("Preferences").path) ?? .standard
        }
        let isStandard = defaults === UserDefaults.standard
        let imported = isStandard ? LegacyImport.run(database: directory.appendingPathComponent(AppModel.databaseName), defaults: defaults) : nil
        do {
            let model = try AppModel(dataDirectory: directory, defaults: defaults, dependencies: dependencies())
            if let imported { model.show([imported]) }
            return model
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "DeskOrbit can’t open its data"
            alert.informativeText = error.localizedDescription + "\n\nYour files were not changed."
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            exit(1)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Self.current = self
        model.openMainWindow = { [weak self] in self?.showMain() }
        model.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        applyAppearance()
        statusMenu = StatusMenuController(model: model)
        panels = PanelController(model: model)
        model.launch()
        if launchedAtLogin {
            // Stay in the menu bar instead of covering the desktop during login.
            DispatchQueue.main.async { NSApp.windows.filter { $0.canBecomeMain && $0.styleMask.contains(.titled) }.forEach { $0.close() } }
        }
    }

    private var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applyAppearance() {
        Color.brand = Color(hex: model.settings.value.accentHex)
        switch model.settings.value.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        let policy: NSApplication.ActivationPolicy = model.settings.value.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .accessory { DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) } }
        }
    }

    public func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else { RootView.reopen?() }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMain() }
        return false
    }
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    public func applicationWillTerminate(_ notification: Notification) { model.shutdown() }
    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
