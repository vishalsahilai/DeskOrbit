import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var history: HistoryManager
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var settings: SettingsStore
    @State private var filter = ""
    @State private var kind: HistoryKind?
    @State private var selected: UUID?
    @State private var clearing = false

    private var entries: [HistoryEntry] {
        history.stack.entries.reversed().filter { entry in
            (kind == nil || entry.kind == kind) && (filter.isEmpty || entry.title.localizedCaseInsensitiveContains(filter)
                || entry.changes.contains { $0.window.appName.localizedCaseInsensitiveContains(filter) })
        }
    }

    var body: some View {
        Group {
            if history.stack.entries.isEmpty {
                Page(title: "Layout History") { AccessibilityBanner(permissions: permissions)
                    EmptyState(symbol: "clock.arrow.circlepath", title: "No layout changes yet", message: "Arrangements made with PaneHarbor appear here and can be undone. You can also track windows you move yourself.") {
                        Toggle("Track changes made outside PaneHarbor", isOn: $settings.value.historyTracksExternal)
                    } }
            } else {
                VStack(spacing: 0) {
                    HStack {
                        TextField("Filter by action or app", text: $filter).frame(maxWidth: 220)
                        Picker("Kind", selection: $kind) { Text("All changes").tag(HistoryKind?.none); ForEach(HistoryKind.allCases) { Text($0.title).tag(HistoryKind?.some($0)) } }.labelsHidden().frame(width: 140)
                        Spacer()
                        Toggle("Track other apps", isOn: $settings.value.historyTracksExternal).help("Also record windows you move or resize yourself")
                    }.padding(Space.m)
                    Divider()
                    HStack(spacing: 0) {
                        List(entries, selection: $selected) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).lineLimit(1).foregroundStyle(isUndone(entry) ? .tertiary : .primary)
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened) + (isUndone(entry) ? " · undone" : "")).font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 2).tag(entry.id)
                        }.frame(minWidth: 220, maxWidth: 280)
                        Divider()
                        if let entry = history.stack.entries.first(where: { $0.id == selected }) { detail(entry) }
                        else { EmptyState(symbol: "rectangle.on.rectangle", title: "Select a change", message: "See where each window was before and after.") }
                    }
                }
            }
        }
        .navigationTitle("Layout History")
        .toolbar {
            Button { model.perform(.undoLayout) } label: { Label("Undo", systemImage: "arrow.uturn.left") }.help("Undo layout change").disabled(history.stack.undoEntry == nil || history.isApplying)
            Button { model.perform(.redoLayout) } label: { Label("Redo", systemImage: "arrow.uturn.right") }.help("Redo layout change").disabled(history.stack.redoEntry == nil || history.isApplying)
            Button { clearing = true } label: { Label("Clear", systemImage: "trash") }.help("Clear history").disabled(history.stack.entries.isEmpty)
        }
        .confirmationDialog("Clear all layout history?", isPresented: $clearing) { Button("Clear History", role: .destructive) { history.clear() } } message: { Text("Windows stay where they are.") }
        .onAppear { if selected == nil { selected = history.stack.entries.last?.id } }
    }

    private func isUndone(_ entry: HistoryEntry) -> Bool {
        (history.stack.entries.firstIndex { $0.id == entry.id } ?? 0) >= history.stack.cursor
    }

    private func detail(_ entry: HistoryEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(entry.title).font(.title3.weight(.semibold))
                HStack(spacing: Space.m) {
                    ForEach([false, true], id: \.self) { after in
                        VStack(alignment: .leading) { Text(after ? "After" : "Before").font(.callout).foregroundStyle(.secondary); Schematic(changes: entry.changes, after: after, displays: model.windows.displays.displays).frame(height: 150) }
                    }
                }
                HStack {
                    Button("Restore “Before”") { Task { await history.restore(entry, before: true) } }
                    Button("Restore “After”") { Task { await history.restore(entry) } }
                    Spacer()
                    Button("Delete", role: .destructive) { history.remove(entry.id); selected = nil }
                }.disabled(history.isApplying)
                ForEach(Array(entry.changes.enumerated()), id: \.offset) { _, change in
                    HStack(alignment: .top) {
                        AppIcon(bundleID: change.window.bundleID)
                        VStack(alignment: .leading) { Text(change.window.displayTitle).lineLimit(1); Text(describe(change)).font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }.padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func describe(_ change: HistoryChange) -> String {
        if change.before.minimized != change.after.minimized { return change.after.minimized ? "Minimized" : "Restored" }
        if change.before.hidden != change.after.hidden { return change.after.hidden ? "Hidden" : "Shown" }
        func text(_ r: CGRect) -> String { "\(Int(r.width)) × \(Int(r.height)) at \(Int(r.minX)), \(Int(r.minY))" }
        return "\(text(change.before.frame)) → \(text(change.after.frame))"
    }
}
