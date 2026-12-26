import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var workspaces: WorkspaceManager
    @EnvironmentObject var sessions: SessionManager
    @EnvironmentObject var parking: ParkingManager
    @EnvironmentObject var history: HistoryManager
    @EnvironmentObject var recipes: RecipeManager
    @EnvironmentObject var waiting: WaitingManager
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var windows: WindowService

    var body: some View {
        Page(title: "Overview") {
            AccessibilityBanner(permissions: permissions)
            current
            quickActions
            if model.isEnabled(.workspaces) { switcher }
            HStack(alignment: .top, spacing: Space.l) {
                notes
                shelf
            }
            if !sessions.stack.isEmpty || !waiting.active.isEmpty || !parking.parked.isEmpty { activity }
            if model.isEnabled(.recipes), !favorites.isEmpty {
                Panel(title: "Favorite recipes") {
                    Rows(favorites) { recipe in
                        Row(symbol: recipe.icon, title: recipe.name) {
                            Button(recipes.isRunning(recipe.id) ? "Stop" : "Run") { recipes.isRunning(recipe.id) ? recipes.stopRun(recipe.id) : { recipes.run(recipe.id) }() }
                        }
                    }
                }
            }
            if model.isEnabled(.history), !history.stack.entries.isEmpty {
                Panel(title: "Recent layouts") {
                    Rows(Array(history.stack.entries.suffix(4).reversed())) { entry in
                        Row(symbol: "clock", tint: .secondary, title: entry.title, detail: entry.date.formatted(.relative(presentation: .named))) {
                            Button("Restore") { Task { await history.restore(entry) } }.disabled(!permissions.accessibility)
                        }
                    }
                }
            }
        }
    }

    private var favorites: [Recipe] { recipes.recipes.filter { $0.isFavorite && $0.enabled && !$0.needsReview } }

    private var current: some View {
        HStack(spacing: Space.m) {
            let workspace = sessions.current == nil && model.isEnabled(.workspaces) ? workspaces.current : nil
            Image(systemName: sessions.current != nil ? "pause.circle" : workspace?.icon ?? "macwindow")
                .font(.system(size: 24)).foregroundStyle(.white).frame(width: 52, height: 52)
                .background(Color(hex: workspace?.colorHex ?? model.settings.value.accentHex), in: RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(sessions.current != nil ? "Temporary session" : "Current workspace").font(.callout).foregroundStyle(.secondary)
                Text(model.contextName).font(.title.weight(.semibold)).lineLimit(1)
            }
            Spacer()
            if workspaces.isSwitching { ProgressView().controlSize(.small) }
            if sessions.current != nil { Button("Return") { model.perform(.returnSession) }.buttonStyle(.borderedProminent).controlSize(.large) }
            else if let previous = workspaces.previous, model.isEnabled(.workspaces) {
                Button("Back to \(previous.name)") { model.perform(.previousWorkspace) }.controlSize(.large)
            }
        }
    }

    private var quickActions: some View {
        HStack(spacing: Space.s) {
            if model.isEnabled(.sessions) { Button { model.perform(.startSession) } label: { Label("Start Session", systemImage: "pause.circle") }.disabled(sessions.isBusy) }
            Menu {
                ForEach(LayoutPreset.allCases) { preset in
                    Button { Task { do { model.show(try await model.arrangeFront(preset).problems) } catch { model.show([error.localizedDescription]) } } }
                        label: { Label(preset.title, systemImage: preset.symbol) }
                }
            } label: { Label("Arrange Windows", systemImage: "rectangle.split.2x1") }.fixedSize().disabled(!permissions.accessibility)
            if model.isEnabled(.history) {
                Button { model.perform(.undoLayout) } label: { Label("Undo Layout", systemImage: "arrow.uturn.left") }.disabled(history.stack.undoEntry == nil)
            }
            if model.isEnabled(.parking), !parking.visible.isEmpty { Button { model.perform(.restoreParked) } label: { Label("Restore Parked", systemImage: "arrow.up.forward.square") } }
            Spacer()
        }.controlSize(.large)
    }

    private var switcher: some View {
        Panel(title: "Workspaces") {
            if workspaces.workspaces.isEmpty {
                Row(symbol: "square.stack.3d.up", title: "No workspaces yet", detail: "Create one for each project you switch between.") {
                    Button("Create Workspace") { model.selection = .module(.workspaces) }
                }
            } else {
                Rows(workspaces.workspaces) { workspace in
                    Row(symbol: workspace.icon, tint: Color(hex: workspace.colorHex), title: workspace.name, detail: summary(workspace)) {
                        if let index = workspaces.workspaces.firstIndex(of: workspace), index < 9, let combo = model.hotkeys.active[.command(.workspace(index + 1))] { KeyLabel(text: combo.label) }
                        if workspace.id == workspaces.currentID { Label("Active", systemImage: "checkmark").foregroundStyle(.secondary) }
                        else { Button("Switch") { Task { await workspaces.activate(workspace.id) } } }
                    }
                }
            }
        }
    }

    private func summary(_ workspace: Workspace) -> String {
        "\(workspace.apps.count) app\(workspace.apps.count == 1 ? "" : "s"), \(workspace.windows.count) window\(workspace.windows.count == 1 ? "" : "s")"
    }

    private var notes: some View {
        Panel(title: "Notes") {
            TextEditor(text: Binding(get: { model.notes }, set: { model.notes = $0 }))
                .font(.body).scrollContentBackground(.hidden).padding(8).frame(height: 146).accessibilityLabel("Notes for \(model.contextName)")
        }
    }

    private var shelf: some View {
        Panel(title: "File shelf") {
            Group {
                if model.shelf.isEmpty { Text("Drop files here to keep them at hand. The originals stay where they are.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ScrollView { FileRows(files: model.shelf) { file in model.editShelf { $0.removeAll { $0.id == file.id } } } } }
            }.frame(height: 146)
        }.onFileDrop(model.addToShelf)
    }

    private var activity: some View {
        Panel(title: "In progress") {
            if !sessions.stack.isEmpty { Row(symbol: Module.sessions.symbol, title: "\(sessions.stack.count) temporary session\(sessions.stack.count == 1 ? "" : "s")", detail: sessions.stack.map(\.name).joined(separator: " › ")) { Button("Show") { model.selection = .module(.sessions) } } }
            if !waiting.active.isEmpty { Row(symbol: Module.waiting.symbol, title: "\(waiting.active.count) waiting session\(waiting.active.count == 1 ? "" : "s")", detail: waiting.active.map(\.name).joined(separator: ", ")) { Button("Show") { model.selection = .module(.waiting) } } }
            if !parking.parked.isEmpty { Row(symbol: Module.parking.symbol, title: "\(parking.parked.count) parked window\(parking.parked.count == 1 ? "" : "s")") { Button("Show") { model.selection = .module(.parking) } } }
        }
    }
}
