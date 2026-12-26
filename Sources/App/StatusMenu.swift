import AppKit
import Combine

/// The menu bar item. The menu is built when it opens, so it costs nothing while closed.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private final class Action: NSObject {
        let run: @MainActor () -> Void
        init(_ run: @escaping @MainActor () -> Void) { self.run = run }
        @objc func fire() { MainActor.assumeIsolated { run() } }
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: AppModel
    private var actions: [Action] = []
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.image = BrandMark.menuBarImage()
        item.button?.setAccessibilityLabel("PaneHarbor")
        model.power.$owners.map(\.isEmpty).removeDuplicates().sink { [weak self] empty in
            guard let button = self?.item.button else { return }
            // A cup beside the icon shows that the Mac is being kept awake.
            button.image = empty ? BrandMark.menuBarImage() : BrandMark.menuBarImage(awake: true)
            button.toolTip = empty ? "PaneHarbor" : "PaneHarbor is keeping this Mac awake"
            button.setAccessibilityLabel(empty ? "PaneHarbor" : "PaneHarbor, keeping this Mac awake")
        }.store(in: &cancellables)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        actions = []
        Self.build(model, into: menu) { [weak self] title, symbol, enabled, run in
            let action = Action(run)
            self?.actions.append(action)
            let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: "")
            item.target = action
            item.isEnabled = enabled
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return item
        }
    }

    typealias Factory = (String, String?, Bool, @escaping @MainActor () -> Void) -> NSMenuItem

    static func build(_ model: AppModel, into menu: NSMenu, _ make: Factory) {
        func add(_ title: String, _ symbol: String? = nil, _ enabled: Bool = true, _ command: AppCommand? = nil, _ run: @escaping @MainActor () -> Void) {
            let item = make(title, symbol, enabled, run)
            // Shown as a hint only: the global shortcut is what responds.
            if let command, let combo = model.hotkeys.active[.command(command)] { item.setHint(combo.label) }
            menu.addItem(item)
        }
        func submenu(_ title: String, _ symbol: String, _ items: [NSMenuItem]) {
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            parent.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let child = NSMenu()
            child.autoenablesItems = false
            items.forEach(child.addItem)
            parent.submenu = child
            parent.isEnabled = !items.isEmpty
            menu.addItem(parent)
        }
        func command(_ command: AppCommand) -> @MainActor () -> Void { { model.perform(command) } }

        let header = NSMenuItem(title: model.contextName, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if !model.permissions.accessibility {
            add("Allow Window Control…", "exclamationmark.triangle") { model.permissions.requestAccessibility() }
        }
        menu.addItem(.separator())

        if model.isEnabled(.workspaces) {
            submenu("Switch Workspace", "square.stack.3d.up", model.workspaces.workspaces.map { workspace in
                let item = make(workspace.name, workspace.icon, true) { Task { await model.workspaces.activate(workspace.id) } }
                item.state = workspace.id == model.workspaces.currentID ? .on : .off
                return item
            })
        }
        if model.isEnabled(.sessions) {
            add("Start Temporary Session", "pause.circle", !model.sessions.needsRecovery, .startSession, command(.startSession))
            add("Return to Previous Session", "arrow.uturn.backward", model.sessions.current != nil, .returnSession, command(.returnSession))
        }
        if model.isEnabled(.clipboard) {
            let title: String
            switch model.clipboard.bridge {
            case .capturing: title = "Pause Clipboard Bridge"
            case .paused: title = "Resume Clipboard Bridge"
            case .stopped: title = "Set Up Clipboard Bridge…"
            }
            add(title, "arrow.left.arrow.right", true, .toggleBridge) {
                if model.clipboard.bridge == .stopped { model.selection = .module(.clipboard); model.openMainWindow() } else { model.clipboard.toggleBridge() }
            }
        }
        if model.isEnabled(.parking) {
            add("Park Current Window", "parkingsign.circle", model.permissions.accessibility, .parkWindow, command(.parkWindow))
            var items = model.parking.visible.prefix(20).map { parked in
                make(parked.ref.displayTitle, nil, !model.parking.unavailable.contains(parked.id)) { Task { await model.parking.restore(parked.id) } }
            }
            if items.count > 1 { items.insert(contentsOf: [make("Restore All", nil, true, command(.restoreParked)), .separator()], at: 0) }
            submenu("Restore Parked Windows", "arrow.up.forward.square", items)
        }
        if model.isEnabled(.history) {
            add("Undo Layout Change", "arrow.uturn.left", model.history.stack.undoEntry != nil, .undoLayout, command(.undoLayout))
        }
        if model.isEnabled(.recipes) {
            submenu("Run Recipe", "list.bullet.rectangle", model.recipes.recipes.filter { $0.enabled && !$0.needsReview }.map { recipe in
                make(model.recipes.isRunning(recipe.id) ? "Stop \(recipe.name)" : recipe.name, recipe.icon, true) {
                    if model.recipes.isRunning(recipe.id) { model.recipes.stopRun(recipe.id) } else { model.recipes.run(recipe.id) }
                }
            })
        }
        if model.isEnabled(.waiting) {
            var items = model.waiting.active.map { session in
                make("Cancel “\(session.name)”", session.target.symbol, true) { model.waiting.cancel(session.id) }
            }
            if items.count > 1 { items += [.separator(), make("Stop All", nil, true) { model.waiting.stopAll() }] }
            submenu(items.isEmpty ? "No Waiting Sessions" : "Waiting Sessions", "hourglass", items)
        }
        menu.addItem(.separator())
        add("Open PaneHarbor", nil, true, .openMain) { model.openMainWindow() }
        add("Settings…") { model.selection = .settings; model.openMainWindow() }
        menu.addItem(.separator())
        add("Quit PaneHarbor") { NSApp.terminate(nil) }
    }
}

private extension NSMenuItem {
    func setHint(_ text: String) {
        if #available(macOS 14.0, *) { badge = NSMenuItemBadge(string: text) } else { toolTip = text }
    }
}
