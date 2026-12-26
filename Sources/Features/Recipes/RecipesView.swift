import SwiftUI

struct RecipesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: RecipeManager
    @State private var selected: UUID?
    @State private var deleting: Recipe?

    var body: some View {
        Group {
            if manager.recipes.isEmpty {
                EmptyState(symbol: "list.bullet.rectangle", title: "No recipes yet", message: "A recipe runs several steps in order, such as opening apps and arranging their windows.") {
                    HStack { Button("New Recipe") { create() }.buttonStyle(.borderedProminent); templates }
                }
            } else {
                HStack(spacing: 0) {
                    List(selection: $selected) {
                        ForEach(manager.recipes) { recipe in
                            HStack {
                                Label(recipe.name, systemImage: recipe.icon).lineLimit(1).foregroundStyle(recipe.enabled ? .primary : .secondary)
                                Spacer()
                                if manager.isRunning(recipe.id) { ProgressView().controlSize(.mini) }
                                else if recipe.needsReview { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Needs review") }
                                else if recipe.isFavorite { Image(systemName: "star.fill").foregroundStyle(.secondary).accessibilityLabel("Favorite") }
                            }.tag(recipe.id)
                            .contextMenu {
                                Button("Duplicate") { manager.duplicate(recipe.id) }
                                Button("Export…") { export([recipe]) }
                                Divider(); Button("Delete…", role: .destructive) { deleting = recipe }
                            }
                        }.onMove { manager.move(from: $0, to: $1) }
                    }.frame(width: 210)
                    Divider()
                    if let recipe = manager.recipes.first(where: { $0.id == selected }) { RecipeEditor(saved: recipe, deleting: $deleting).id(recipe.id) }
                    else { EmptyState(symbol: "sidebar.left", title: "Select a recipe", message: "Choose one from the list to edit or run it.") }
                }.onAppear { if selected == nil { selected = manager.recipes.first?.id } }
            }
        }
        .navigationTitle("Recipes")
        .toolbar {
            Button { create() } label: { Label("New Recipe", systemImage: "plus") }.help("New recipe")
            Menu {
                Menu("Add Template") { templateButtons }
                Button("Import…") { FileDialogs.importConfiguration(model) }
                Button("Export All…") { export(manager.recipes) }.disabled(manager.recipes.isEmpty)
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Recipe", role: .destructive) { if let deleting { manager.delete(deleting.id) }; deleting = nil }
        }
    }

    private var templates: some View { Menu("Add Template") { templateButtons }.fixedSize() }
    @ViewBuilder private var templateButtons: some View {
        ForEach(RecipeTemplates.all) { template in Button { manager.save(template); selected = template.id } label: { Label(template.name, systemImage: template.icon) } }
    }
    private func create() { let recipe = Recipe(name: "New Recipe", actions: []); manager.save(recipe); selected = recipe.id }
    private func export(_ list: [Recipe]) { FileDialogs.save(try ConfigurationFile(recipes: list).encoded(), name: list.count == 1 ? "\(list[0].name).json" : "Recipes.json", type: .json, model: model) }
}

struct RecipeEditor: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: RecipeManager
    let saved: Recipe
    @Binding var deleting: Recipe?
    @State private var draft: Recipe
    @State private var showPreview = false

    init(saved: Recipe, deleting: Binding<Recipe?>) { self.saved = saved; _deleting = deleting; _draft = State(initialValue: saved) }

    private var run: RecipeRun? { manager.runs[saved.id] ?? (manager.lastRun?.recipe.id == saved.id ? manager.lastRun : nil) }
    private var problems: [UUID: String] { RecipeValidator.problems(in: draft, host: model) }
    private var loops: Bool { RecipeValidator.hasLoop(startingAt: draft, all: manager.recipes) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if saved.needsReview {
                    Section {
                        Label("This recipe was imported. Check every step before you allow it to run.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Button("Allow This Recipe") { draft.needsReview = false; draft.enabled = true; manager.save(draft) }
                    }
                }
                Section {
                    HStack { IconPicker(icon: $draft.icon); TextField("Name", text: $draft.name).labelsHidden().font(.title3)
                        Button { draft.isFavorite.toggle() } label: { Image(systemName: draft.isFavorite ? "star.fill" : "star") }.buttonStyle(.plain).help("Show on the Overview page").accessibilityLabel(draft.isFavorite ? "Remove from favorites" : "Add to favorites") }
                    LabeledContent("Shortcut") { ShortcutRecorder(target: .recipe(saved.id), combo: draft.shortcut) { draft.shortcut = $0 } }
                    Toggle("Enabled", isOn: $draft.enabled).disabled(saved.needsReview)
                }
                Section {
                    if draft.actions.isEmpty { Text("Add the first step.").foregroundStyle(.secondary) }
                    List {
                        ForEach($draft.actions) { $action in
                            ActionRow(action: $action, problem: problems[action.id], status: status(action.id)) { draft.actions.removeAll { $0.id == action.id } }
                        }.onMove { draft.actions.move(fromOffsets: $0, toOffset: $1) }
                    }.frame(minHeight: draft.actions.isEmpty ? 0 : CGFloat(min(draft.actions.count, 8)) * 40 + CGFloat(problems.count) * 18 + 10).scrollContentBackground(.hidden)
                } header: {
                    HStack { Text("Steps"); Spacer()
                        Menu("Add Step") { ForEach(RecipeActionKind.allCases) { kind in Button { draft.actions.append(RecipeAction(kind)) } label: { Label(kind.title, systemImage: kind.symbol) } } }.fixedSize().disabled(draft.actions.count >= RecipeValidator.maximumActions) }
                }
                TriggerSection(draft: $draft)
                if loops { Label("This recipe would start itself again. PaneHarbor stops such loops, but the triggers should be changed.", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.orange) }
                Section("If a step fails") {
                    Toggle("Stop the recipe", isOn: $draft.stopOnError)
                    Toggle("Undo completed steps that can be reversed", isOn: $draft.rollbackOnFailure)
                }
                Section { Button("Delete Recipe…", role: .destructive) { deleting = saved } }
            }.formStyle(.grouped)
            Divider()
            footer
        }
        .onChange(of: saved) { new in if manager.isRunning(saved.id) == false { draft = new } }
        .sheet(isPresented: $showPreview) { PreviewSheet(recipe: draft, problems: problems) }
    }

    private func status(_ id: UUID) -> RecipeStepStatus? {
        guard let run, let index = run.recipe.actions.firstIndex(where: { $0.id == id }) else { return nil }
        return run.steps[index]
    }

    private var footer: some View {
        HStack {
            if let run {
                if run.outcome == .running { ProgressView(value: run.progress).frame(width: 120) }
                Text(result(run)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Preview") { showPreview = true }
            Button("Revert") { draft = saved }.disabled(draft == saved)
            Button("Save") { manager.save(draft) }.keyboardShortcut("s").disabled(draft == saved)
            if manager.isRunning(saved.id) { Button("Stop") { manager.stopRun(saved.id) } }
            else {
                Button(draft == saved ? "Run" : "Save and Run") { if draft != saved { manager.save(draft) }; manager.run(saved.id) }
                    .buttonStyle(.borderedProminent).disabled(!draft.enabled || saved.needsReview || draft.actions.isEmpty)
            }
        }.padding(12)
    }

    private func result(_ run: RecipeRun) -> String {
        let done = run.steps.filter { $0 == .done }.count
        switch run.outcome {
        case .running: return "Running step \(min(done + 1, run.steps.count)) of \(run.steps.count)"
        case .finished: return "Finished, \(done) step\(done == 1 ? "" : "s") done"
        case .finishedWithErrors: return "Finished, but some steps failed"
        case .failed: return run.steps.contains(.rolledBack) ? "Failed and rolled back" : "Stopped because a step failed"
        case .cancelled: return "Stopped"
        }
    }
}

private struct ActionRow: View {
    @EnvironmentObject var workspaces: WorkspaceManager
    @EnvironmentObject var groups: GroupManager
    @Binding var action: RecipeAction
    let problem: String?
    let status: RecipeStepStatus?
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Toggle("Enabled", isOn: $action.enabled).labelsHidden().toggleStyle(.checkbox).accessibilityLabel("Enable \(action.kind.title)")
                Image(systemName: action.kind.symbol).foregroundStyle(Color.brand).frame(width: 20).accessibilityHidden(true)
                Text(action.kind.title)
                Spacer()
                parameters
                statusIcon
                Button(action: remove) { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove step")
            }
            if case .failed(let message) = status { Text(message).font(.caption).foregroundStyle(.red) }
            else if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }.opacity(action.enabled ? 1 : 0.5).padding(.vertical, 4)
    }

    @ViewBuilder private var statusIcon: some View {
        switch status {
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        case .rolledBack: Image(systemName: "arrow.uturn.backward.circle").foregroundStyle(.secondary).accessibilityLabel("Rolled back")
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary).accessibilityLabel("Stopped")
        default: EmptyView()
        }
    }

    @ViewBuilder private var parameters: some View {
        switch action.kind {
        case .launchApp, .waitForApp:
            AppMenu(title: action.app?.name ?? "Choose App") { action.app = $0 }
            if action.kind == .waitForApp { duration }
        case .minimizeWindow, .restoreWindow, .moveToDisplay, .parkWindow:
            if action.app != nil { Button { action.app = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).help("Use the front window").accessibilityLabel("Use the front window") }
            AppMenu(title: action.app?.name ?? "Front Window") { action.app = $0 }
        case .openFile: Button(action.file?.name ?? "Choose File…") { if let url = FileDialogs.open().first { action.file = FileRef(url: url) } }.lineLimit(1)
        case .openFolder: Button(action.file?.name ?? "Choose Folder…") { if let url = FileDialogs.open(folders: true, files: false).first { action.file = FileRef(url: url) } }.lineLimit(1)
        case .openURL: TextField("Address", text: $action.text, prompt: Text("example.com")).labelsHidden().frame(width: 200)
        case .notify: TextField("Message", text: $action.text, prompt: Text("Message")).labelsHidden().frame(width: 200)
        case .startSession: TextField("Name", text: $action.text, prompt: Text("Session name")).labelsHidden().frame(width: 160)
        case .startTimer: TextField("Name", text: $action.text, prompt: Text("Timer name")).labelsHidden().frame(width: 120); duration
        case .wait, .startKeepAwake: duration
        case .applyLayout: Picker("Layout", selection: $action.preset) { ForEach(LayoutPreset.allCases) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 200)
        case .activateWorkspace, .activateClipboard, .activateShelf:
            Picker("Workspace", selection: $action.targetID) { Text("Choose").tag(UUID?.none); ForEach(workspaces.workspaces) { Text($0.name).tag(UUID?.some($0.id)) } }.labelsHidden().frame(width: 160)
        case .activateGroup:
            Picker("Group", selection: $action.targetID) { Text("Choose").tag(UUID?.none); ForEach(groups.groups) { Text($0.name).tag(UUID?.some($0.id)) } }.labelsHidden().frame(width: 160)
        default: EmptyView()
        }
    }

    private var duration: some View {
        HStack(spacing: 4) {
            let minutes = action.seconds >= 60
            TextField("Duration", value: Binding(get: { minutes ? action.seconds / 60 : action.seconds }, set: { action.seconds = max(0, $0) * (minutes ? 60 : 1) }), format: .number).labelsHidden().frame(width: 50)
            Picker("Unit", selection: Binding(get: { minutes }, set: { on in
                let shown = minutes ? action.seconds / 60 : action.seconds
                action.seconds = on ? max(1, shown) * 60 : min(shown, 59)
            })) { Text("sec").tag(false); Text("min").tag(true) }.labelsHidden().frame(width: 64)
        }
    }
}

private struct TriggerSection: View {
    @EnvironmentObject var workspaces: WorkspaceManager
    @Binding var draft: Recipe
    var body: some View {
        Section {
            if draft.triggers.isEmpty { Text("Runs only when you start it.").foregroundStyle(.secondary) }
            ForEach(Array(draft.triggers.enumerated()), id: \.offset) { index, trigger in
                HStack {
                    switch trigger {
                    case .workspaceActivated(let id): Text("When \(workspaces.workspaces.first { $0.id == id }?.name ?? "a deleted workspace") becomes active")
                    case .appLaunched(let app): Text("When \(app.name) opens")
                    case .appTerminated(let app): Text("When \(app.name) quits")
                    case .schedule(let hour, let minute, let days): ScheduleEditor(hour: hour, minute: minute, days: days) { if draft.triggers.indices.contains(index) { draft.triggers[index] = $0 } }
                    }
                    Spacer()
                    Button { draft.triggers.remove(at: index) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove trigger")
                }
            }
        } header: {
            HStack { Text("Start automatically"); Spacer()
                Menu("Add Trigger") {
                    Button("On a Schedule") { draft.triggers.append(.schedule(hour: 9, minute: 0, weekdays: [2, 3, 4, 5, 6])) }
                    Menu("When a Workspace Becomes Active") { ForEach(workspaces.workspaces) { w in Button(w.name) { add(.workspaceActivated(w.id)) } } }
                    Menu("When an App Opens") { appButtons { .appLaunched($0) } }
                    Menu("When an App Quits") { appButtons { .appTerminated($0) } }
                }.fixedSize() }
        }
    }
    private func add(_ trigger: RecipeTrigger) { if !draft.triggers.contains(trigger) { draft.triggers.append(trigger) } }
    @ViewBuilder private func appButtons(_ make: @escaping (AppRef) -> RecipeTrigger) -> some View {
        ForEach(AppLauncher.runningApps(), id: \.processIdentifier) { app in
            Button(app.localizedName ?? "App") { add(make(AppRef(bundleID: app.bundleIdentifier ?? "", name: app.localizedName ?? "App"))) }
        }
        Button("Choose Application…") { if let url = FileDialogs.open(types: [.application], directory: URL(fileURLWithPath: "/Applications")).first, let ref = AppMenu.ref(url) { add(make(ref)) } }
    }
}

private struct ScheduleEditor: View {
    let hour: Int, minute: Int, days: Set<Int>
    let change: (RecipeTrigger) -> Void
    var body: some View {
        HStack {
            DatePicker("At", selection: Binding(get: { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() }, set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                change(.schedule(hour: parts.hour ?? 9, minute: parts.minute ?? 0, weekdays: days))
            }), displayedComponents: .hourAndMinute).fixedSize()
            ForEach(1...7, id: \.self) { day in
                let on = days.contains(day)
                Button(Calendar.current.veryShortWeekdaySymbols[day - 1]) { change(.schedule(hour: hour, minute: minute, weekdays: on ? days.subtracting([day]) : days.union([day]))) }
                    .buttonStyle(.plain).frame(width: 22, height: 22).background(on ? Color.brand : Color(nsColor: .quaternaryLabelColor), in: Circle()).foregroundStyle(on ? .white : .primary)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1]).accessibilityAddTraits(on ? .isSelected : [])
            }
            if days.isEmpty { Text("Every day").foregroundStyle(.secondary) }
        }
    }
}

private struct PreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    let problems: [UUID: String]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What “\(recipe.name)” will do").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(recipe.actions.filter(\.enabled).enumerated()), id: \.element.id) { index, action in
                        HStack(alignment: .top) {
                            Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                            VStack(alignment: .leading) { Text(describe(action)); if let problem = problems[action.id] { Text(problem).font(.callout).foregroundStyle(.orange) } }
                        }
                    }
                    if !recipe.actions.contains(where: \.enabled) { Text("No steps are enabled.").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Nothing has been changed. This is only a preview.").font(.callout).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding().frame(width: 420, height: 340)
    }
    private func describe(_ action: RecipeAction) -> String {
        switch action.kind {
        case .launchApp: return "Open \(action.app?.name ?? "an application")"
        case .openFile, .openFolder: return "Open \(action.file?.name ?? "an item")"
        case .openURL: return "Open \(action.text)"
        case .applyLayout: return "Arrange the front windows: \(action.preset.title)"
        case .wait: return "Wait \(Format.duration(action.seconds))"
        case .waitForApp: return "Wait up to \(Format.duration(action.seconds)) for \(action.app?.name ?? "an application")"
        case .startTimer: return "Start a \(Format.duration(action.seconds)) timer"
        case .startKeepAwake: return "Keep the Mac awake for \(Format.duration(max(60, action.seconds)))"
        case .notify: return "Show “\(action.text)”"
        default: return action.kind.targetsWindow ? "\(action.kind.title): \(action.app?.name ?? "front window")" : action.kind.title
        }
    }
}
