import SwiftUI

struct SessionsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: SessionManager
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var workspaces: WorkspaceManager
    @State private var starting = false
    @State private var confirmDiscard = false

    var body: some View {
        Group {
            if manager.stack.isEmpty {
                EmptyState(symbol: "arrow.uturn.backward.circle", title: "No temporary session", message: "Start one when something interrupts you. Your windows are minimized, and returning puts them back.") {
                    Button("Start Session…") { starting = true }.buttonStyle(.borderedProminent)
                }
            } else {
                Page(title: "Temporary Sessions") {
                    AccessibilityBanner(permissions: permissions)
                    Panel(title: "Session stack") {
                        Row(symbol: workspaces.current?.icon ?? "macwindow", tint: .secondary, title: workspaces.current?.name ?? "Original desktop", detail: "Where you started") {
                            Button("Return Here") { Task { await model.returnToOriginal() } }.disabled(manager.isBusy)
                        }
                        ForEach(Array(manager.stack.enumerated()), id: \.element.id) { depth, session in
                            Divider()
                            Row(symbol: session.id == manager.stack.last?.id ? "largecircle.fill.circle" : "pause.circle", title: session.name, detail: detail(session)) {
                                if session.id == manager.stack.last?.id { Text("Current").foregroundStyle(.secondary) }
                            }.padding(.leading, CGFloat(depth + 1) * 20)
                        }
                    }
                    if let session = manager.stack.last {
                        HStack(spacing: Space.s) {
                            Button("Return to Previous") { model.perform(.returnSession) }.buttonStyle(.borderedProminent).disabled(manager.isBusy)
                            Button("Start Nested Session…") { starting = true }.disabled(manager.isBusy)
                            Button("Save as Workspace") { Task { if let workspace = await manager.makeWorkspace() { workspaces.add([workspace]); model.show(["Saved “\(workspace.name)” as a workspace."]) } } }
                            Button("Discard…", role: .destructive) { confirmDiscard = true }.disabled(manager.isBusy)
                        }.controlSize(.large)
                        HStack(alignment: .top, spacing: Space.l) {
                            Panel(title: "Notes") {
                                TextEditor(text: Binding(get: { session.notes }, set: { value in manager.editCurrent { $0.notes = value } }))
                                    .font(.body).scrollContentBackground(.hidden).padding(8).frame(height: 156).accessibilityLabel("Session notes")
                            }
                            Panel(title: "Desktop you will return to") { Schematic(windows: session.before.windows, displays: model.windows.displays.displays).frame(height: 128).padding(14) }
                        }
                        Panel(title: "File shelf") {
                            if session.shelf.isEmpty { Text("Drop files here. They are released when the session ends; the originals are not touched.").foregroundStyle(.secondary).padding(14) }
                            else { FileRows(files: session.shelf) { file in manager.editCurrent { $0.shelf.removeAll { $0.id == file.id } } } }
                        }.onFileDrop { urls in manager.editCurrent { for url in urls { $0.shelf.append(FileRef(url: url)) } } }
                    }
                }
            }
        }
        .navigationTitle("Temporary Sessions")
        .toolbar { Button { starting = true } label: { Label("Start Session", systemImage: "plus") }.help("Start a temporary session").disabled(manager.isBusy) }
        .sheet(isPresented: $starting) { StartSessionSheet() }
        .confirmationDialog("Discard this session?", isPresented: $confirmDiscard) {
            Button("Discard Session", role: .destructive) { Task { await manager.discardCurrent() } }
        } message: { Text("Its notes, shelf list and clipboard collection are removed. Minimized windows come back, but window positions are not reset.") }
    }

    private func detail(_ session: TemporarySession) -> String {
        var text = "Started \(session.startedAt.formatted(date: .omitted, time: .shortened))"
        if let end = session.timerEndsAt { text += end > Date() ? ", timer ends \(end.formatted(date: .omitted, time: .shortened))" : ", timer ended" }
        if !session.minimizedByUs.isEmpty { text += ", \(session.minimizedByUs.count) minimized" }
        return text
    }
}

struct StartSessionSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var apps: [AppRef] = []
    @State private var useTimer = false
    @State private var minutes = 25

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $name, prompt: Text("Optional"))
                Section {
                    ForEach(apps) { app in HStack { AppIcon(bundleID: app.bundleID); Text(app.name); Spacer(); Button { apps.removeAll { $0 == app } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove \(app.name)") } }
                    AppMenu { if !apps.contains($0) { apps.append($0) } }
                } header: { Text("Apps for this session") } footer: { Text("Windows of these apps stay open. Others are minimized until you return.").foregroundStyle(.secondary) }
                Toggle("Remind me after", isOn: $useTimer)
                if useTimer { Stepper("\(minutes) minutes", value: $minutes, in: 5...240, step: 5) }
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") { let (n, a, m) = (name, apps, useTimer ? minutes : nil); dismiss(); Task { await model.startSession(name: n, apps: a, minutes: m) } }.keyboardShortcut(.defaultAction) }.padding()
        }.frame(width: 440, height: 400)
    }
}
