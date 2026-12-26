import SwiftUI

struct RootView: View {
    /// Lets AppKit code reopen the window after it has been closed.
    static var reopen: (() -> Void)?
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainView(settings: model.settings, sessions: model.sessions)
            .environmentObject(model.settings).environmentObject(model.workspaces).environmentObject(model.sessions)
            .environmentObject(model.clipboard).environmentObject(model.groups).environmentObject(model.history)
            .environmentObject(model.parking).environmentObject(model.recipes).environmentObject(model.waiting)
            .environmentObject(model.hotkeys).environmentObject(model.permissions).environmentObject(model.windows)
            .environmentObject(model.power)
            .onAppear { let open = openWindow; Self.reopen = { open(id: "main") } }
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var settings: SettingsStore
    @ObservedObject var sessions: SessionManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selection) {
                Label("Overview", systemImage: "square.grid.2x2").tag(SidebarItem.overview)
                Section("Multitasking") {
                    ForEach(Module.allCases) { module in
                        Label(module.title, systemImage: module.symbol).tag(SidebarItem.module(module))
                            .foregroundStyle(settings.isEnabled(module) ? .primary : .tertiary)
                    }
                }
                Section("App") {
                    Label("Keyboard Shortcuts", systemImage: "keyboard").tag(SidebarItem.shortcuts)
                    Label("Settings", systemImage: "gearshape").tag(SidebarItem.settings)
                    Label("Help and About", systemImage: "questionmark.circle").tag(SidebarItem.help)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { toast }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search")
        .frame(minWidth: 820, minHeight: 520)
        .tint(Color(hex: settings.value.accentHex))
        .sheet(isPresented: Binding(get: { !settings.value.onboardingDone }, set: { if !$0 { settings.value.onboardingDone = true } })) {
            OnboardingView().tint(Color(hex: settings.value.accentHex)).interactiveDismissDisabled()
        }
        .alert("Your last session was interrupted", isPresented: Binding(get: { sessions.needsRecovery && settings.value.onboardingDone && settings.isEnabled(.sessions) }, set: { _ in })) {
            Button("Restore Windows") { Task { await model.returnToOriginal() } }
            Button("Continue Session") { sessions.resumeRecovered() }
            Button("Discard", role: .destructive) { sessions.forgetRecovered() }
        } message: {
            Text("“\(sessions.stack.last?.name ?? "")” was still open when PaneHarbor quit. Nothing moves until you choose.")
        }
    }

    @ViewBuilder private var detail: some View {
        if !model.search.trimmingCharacters(in: .whitespaces).isEmpty { SearchResults(query: model.search) }
        else {
            switch model.selection ?? .overview {
            case .overview: OverviewView()
            case .module(let module):
                if !settings.isEnabled(module) { ModuleOff(module: module) }
                else {
                    switch module {
                    case .workspaces: WorkspacesView()
                    case .sessions: SessionsView()
                    case .clipboard: ClipboardView()
                    case .groups: GroupsView()
                    case .history: HistoryView()
                    case .parking: ParkingView()
                    case .recipes: RecipesView()
                    case .waiting: WaitingView()
                    }
                }
            case .shortcuts: ShortcutsView()
            case .settings: SettingsView()
            case .help: HelpView()
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let notice = model.notice {
            HStack(alignment: .top, spacing: 10) {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Dismiss message")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
            .frame(maxWidth: 480).padding(Space.m)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .id(notice.id)
        }
    }
}

struct SearchResults: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var workspaces: WorkspaceManager
    @EnvironmentObject var recipes: RecipeManager
    @EnvironmentObject var groups: GroupManager
    @EnvironmentObject var parking: ParkingManager
    let query: String

    private struct Hit: Identifiable { let id: String; let symbol: String; let title: String; let detail: String; let button: String; let run: () -> Void }

    private var hits: [Hit] {
        func matches(_ text: String) -> Bool { text.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespaces)) }
        func open(_ item: SidebarItem) { model.search = ""; model.selection = item }
        var list = Module.allCases.filter { matches($0.title) || matches($0.summary) }.map { m in
            Hit(id: m.id, symbol: m.symbol, title: m.title, detail: m.summary, button: "Open") { open(.module(m)) }
        }
        if model.isEnabled(.workspaces) {
            list += workspaces.workspaces.filter { matches($0.name) || matches($0.notes) }.map { w in
                Hit(id: w.id.uuidString, symbol: w.icon, title: w.name, detail: "Workspace", button: "Switch") { model.search = ""; Task { await workspaces.activate(w.id) } }
            }
        }
        if model.isEnabled(.recipes) {
            list += recipes.recipes.filter { matches($0.name) }.map { r in
                Hit(id: r.id.uuidString, symbol: r.icon, title: r.name, detail: "Recipe", button: "Open") { open(.module(.recipes)) }
            }
        }
        if model.isEnabled(.groups) {
            list += groups.groups.filter { matches($0.name) }.map { g in
                Hit(id: g.id.uuidString, symbol: Module.groups.symbol, title: g.name, detail: "Window group", button: "Activate") { model.search = ""; Task { await groups.activate(g.id) } }
            }
        }
        if model.isEnabled(.parking) {
            list += parking.parked.filter { matches($0.ref.displayTitle) || matches($0.ref.appName) }.map { p in
                Hit(id: p.id.uuidString, symbol: Module.parking.symbol, title: p.ref.displayTitle, detail: "Parked window", button: "Restore") { model.search = ""; Task { await parking.restore(p.id) } }
            }
        }
        return list
    }

    var body: some View {
        if hits.isEmpty { EmptyState(symbol: "magnifyingglass", title: "No results", message: "Nothing in PaneHarbor matches “\(query)”.").navigationTitle("Search") }
        else {
            Page(title: "Search") {
                Panel { Rows(hits) { hit in Row(symbol: hit.symbol, title: hit.title, detail: hit.detail) { Button(hit.button, action: hit.run) } } }
            }
        }
    }
}
