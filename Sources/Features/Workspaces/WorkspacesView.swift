import SwiftUI

struct WorkspacesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: WorkspaceManager
    @State private var selected: UUID?
    @State private var deleting: Workspace?

    var body: some View {
        Group {
            if manager.workspaces.isEmpty {
                EmptyState(symbol: "square.stack.3d.up", title: "No workspaces yet", message: "A workspace remembers the apps, window positions, files, links and notes of one project.") {
                    Button("Create Workspace") { create() }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 0) {
                    List(selection: $selected) {
                        ForEach(manager.workspaces) { workspace in
                            HStack {
                                Label { Text(workspace.name).lineLimit(1) } icon: { Image(systemName: workspace.icon).foregroundStyle(Color(hex: workspace.colorHex)) }
                                Spacer()
                                if workspace.id == manager.currentID { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Active") }
                            }
                            .tag(workspace.id)
                            .contextMenu {
                                Button("Switch") { Task { await manager.activate(workspace.id) } }
                                Button("Duplicate") { selected = manager.duplicate(workspace.id)?.id }
                                Button("Export…") { export([workspace]) }
                                Divider()
                                Button("Delete…", role: .destructive) { deleting = workspace }
                            }
                        }
                        .onMove { manager.move(from: $0, to: $1); model.refreshHotkeys() }
                    }
                    .frame(width: 210)
                    Divider()
                    if let workspace = manager.workspaces.first(where: { $0.id == selected }) { WorkspaceEditor(workspace: workspace, deleting: $deleting).id(workspace.id) }
                    else { EmptyState(symbol: "sidebar.left", title: "Select a workspace", message: "Choose one from the list to see what it contains.") }
                }
                .onAppear { if selected == nil { selected = manager.currentID ?? manager.workspaces.first?.id } }
            }
        }
        .navigationTitle("Workspaces")
        .toolbar {
            Button { create() } label: { Label("New Workspace", systemImage: "plus") }.help("New workspace")
            Menu {
                Button("Import…") { FileDialogs.importConfiguration(model) }
                Button("Export All…") { export(manager.workspaces) }.disabled(manager.workspaces.isEmpty)
                Divider()
                Button("Leave Current Workspace") { Task { await manager.deactivate() } }.disabled(manager.currentID == nil)
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Workspace", role: .destructive) {
                if let deleting { model.clipboard.dropCollection("workspace:\(deleting.id.uuidString)"); manager.delete(deleting.id); model.refreshHotkeys() }
                deleting = nil
            }
        } message: { Text("Its saved arrangement, notes and lists are removed. Your apps, windows and files are not affected.") }
    }

    private func create() { selected = manager.create(name: "New Workspace").id; model.refreshHotkeys() }
    private func export(_ list: [Workspace]) {
        FileDialogs.save(try ConfigurationFile(workspaces: list).encoded(), name: list.count == 1 ? "\(list[0].name).json" : "Workspaces.json", type: .json, model: model)
    }
}

struct WorkspaceEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: WorkspaceManager
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var recipes: RecipeManager
    let workspace: Workspace
    @Binding var deleting: Workspace?
    @State private var link = ""

    private func bind<T>(_ path: WritableKeyPath<Workspace, T>) -> Binding<T> {
        Binding(get: { (manager.workspaces.first { $0.id == workspace.id } ?? workspace)[keyPath: path] }, set: { value in
            guard var copy = manager.workspaces.first(where: { $0.id == workspace.id }) else { return }
            copy[keyPath: path] = value
            model.workspaceEdited(copy)
        })
    }
    private func edit(_ body: (inout Workspace) -> Void) { var copy = workspace; body(&copy); model.workspaceEdited(copy) }

    var body: some View {
        Form {
            Section {
                HStack {
                    IconPicker(icon: bind(\.icon))
                    TextField("Name", text: bind(\.name)).labelsHidden().font(.title3)
                    Button("Switch") { Task { await manager.activate(workspace.id) } }.buttonStyle(.borderedProminent)
                        .disabled(manager.isSwitching)
                }
                LabeledContent("Color") { ColorPalette(hex: bind(\.colorHex)) }
                LabeledContent("Shortcut") { ShortcutRecorder(target: .workspace(workspace.id), combo: workspace.shortcut) { combo in edit { $0.shortcut = combo } } }
            }
            Section {
                AccessibilityBanner(permissions: permissions)
                if workspace.windows.isEmpty { Text("No window positions saved yet.").foregroundStyle(.secondary) }
                else {
                    Schematic(windows: workspace.windows, displays: model.windows.displays.displays, tint: Color(hex: workspace.colorHex)).frame(height: 150)
                    ForEach(Array(workspace.windows.enumerated()), id: \.offset) { index, ref in
                        HStack {
                            AppIcon(bundleID: ref.bundleID); Text(ref.displayTitle).lineLimit(1); Spacer()
                            Text("\(Int(ref.frame.width)) × \(Int(ref.frame.height))").foregroundStyle(.secondary).monospacedDigit()
                            Button { edit { $0.windows.remove(at: index) } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove \(ref.displayTitle)")
                        }
                    }
                }
                Toggle("Update positions when switching away", isOn: bind(\.autoUpdateArrangement))
                Toggle("Hide other apps after switching", isOn: bind(\.hideOtherApps))
            } header: {
                HStack { Text("Windows"); Spacer()
                    Button(workspace.windows.isEmpty ? "Save Current Arrangement" : "Update Arrangement") { Task { await manager.captureArrangement(workspace.id) } }.disabled(!permissions.accessibility) }
            }
            Section {
                ForEach(workspace.apps) { app in
                    HStack { AppIcon(bundleID: app.bundleID); Text(app.name); Spacer()
                        Button { edit { $0.apps.removeAll { $0.id == app.id } } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove \(app.name)") }
                }
                if workspace.apps.isEmpty { Text("Apps added here open when you switch.").foregroundStyle(.secondary) }
            } header: { HStack { Text("Apps"); Spacer(); AppMenu { app in edit { if !$0.apps.contains(app) { $0.apps.append(app) } } } } }
            Section {
                if !workspace.pinned.isEmpty { FileRows(files: workspace.pinned) { file in edit { $0.pinned.removeAll { $0.id == file.id } } } }
                ForEach(workspace.urls, id: \.self) { url in
                    HStack { Image(systemName: "link").foregroundStyle(.secondary); Text(url).lineLimit(1); Spacer()
                        Button("Open") { if let url = SafeURL.parse(url) { NSWorkspace.shared.open(url) } }
                        Button { edit { $0.urls.removeAll { $0 == url } } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove link") }
                }
                HStack { TextField("Add a link", text: $link, prompt: Text("example.com")).onSubmit(addLink); Button("Add", action: addLink).disabled(SafeURL.parse(link) == nil) }
                Toggle("Open these files and links when switching", isOn: bind(\.openItemsOnActivate))
            } header: { HStack { Text("Files, folders and links"); Spacer(); Button("Add Files…") { add(FileDialogs.open(folders: true, multiple: true)) } } }
            Section {
                if workspace.shelf.isEmpty { Text("Drop files here. The shelf keeps references, not copies.").foregroundStyle(.secondary) }
                else { FileRows(files: workspace.shelf) { file in edit { $0.shelf.removeAll { $0.id == file.id } } } }
            } header: { HStack { Text("File shelf"); Spacer(); Button("Clear") { edit { $0.shelf = [] } }.disabled(workspace.shelf.isEmpty) } }
            Section("Notes") { TextEditor(text: bind(\.notes)).frame(minHeight: 90).accessibilityLabel("Workspace notes") }
            Section("While active") {
                Toggle("Keep the Mac awake", isOn: bind(\.keepAwake))
                if workspace.keepAwake, !model.isEnabled(.waiting) { Text("Waiting Mode is off, so this has no effect.").foregroundStyle(.secondary) }
                Toggle("Start a timer", isOn: Binding(get: { workspace.timerMinutes != nil }, set: { on in edit { $0.timerMinutes = on ? 50 : nil } }))
                if workspace.timerMinutes != nil {
                    Stepper("\(workspace.timerMinutes ?? 0) minutes", value: Binding(get: { workspace.timerMinutes ?? 50 }, set: { value in edit { $0.timerMinutes = value } }), in: 5...480, step: 5)
                }
                Picker("Parking edge", selection: bind(\.parkingEdge)) {
                    Text("Same as Settings").tag(ScreenEdge?.none)
                    ForEach(ScreenEdge.allCases) { Text($0.title).tag(ScreenEdge?.some($0)) }
                }
            }
            if !recipes.recipes.isEmpty {
                Section("Associated recipes") {
                    ForEach(recipes.recipes) { recipe in
                        HStack {
                            Toggle(recipe.name, isOn: Binding(get: { workspace.recipeIDs.contains(recipe.id) }, set: { on in edit { if on { $0.recipeIDs.append(recipe.id) } else { $0.recipeIDs.removeAll { $0 == recipe.id } } } }))
                            if workspace.recipeIDs.contains(recipe.id) { Button("Run") { if !recipes.run(recipe.id) { model.show(["\(recipe.name) can’t run right now. Check that it is enabled."]) } } }
                        }
                    }
                }
            }
            Section { Button("Delete Workspace…", role: .destructive) { deleting = workspace } }
        }
        .formStyle(.grouped)
        .onFileDrop { urls in edit { for url in urls { $0.shelf.append(FileRef(url: url)) } } }
    }

    private func addLink() {
        guard SafeURL.parse(link) != nil else { return }
        let value = link.trimmingCharacters(in: .whitespaces)
        edit { if !$0.urls.contains(value) { $0.urls.append(value) } }
        link = ""
    }
    private func add(_ urls: [URL]) { edit { for url in urls { $0.pinned.append(FileRef(url: url)) } } }
}
