import SwiftUI

struct GroupsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: GroupManager
    @EnvironmentObject var permissions: PermissionService
    @State private var creating = false

    var body: some View {
        Group {
            if manager.groups.isEmpty {
                // Inside a scroll view, wrapped text cannot raise the window's minimum height.
                Page(title: "Window Groups") { AccessibilityBanner(permissions: permissions)
                    EmptyState(symbol: "rectangle.3.group", title: "No window groups", message: "Group windows from different apps to arrange, minimize or move them together.") {
                        Button("Create Group…") { creating = true }.buttonStyle(.borderedProminent).disabled(!permissions.accessibility)
                    } }
            } else {
                Page(title: "Window Groups") {
                    AccessibilityBanner(permissions: permissions)
                    ForEach(manager.groups) { GroupCard(group: $0) }
                }
            }
        }
        .navigationTitle("Window Groups")
        .toolbar { Button { creating = true } label: { Label("New Group", systemImage: "plus") }.help("New group").disabled(!permissions.accessibility) }
        .sheet(isPresented: $creating) {
            WindowSheet(title: "New Group", action: "Create", minimum: 2, named: true) { manager.create(name: $0, windows: $1) }
        }
    }
}

/// Picks windows and optionally a name.
struct WindowSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: String
    var minimum = 1
    var named = false
    let done: (String, [LiveWindow]) -> Void
    @State private var name = ""
    @State private var selection = Set<WindowID>()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if named { TextField("Name", text: $name) }
            WindowChecklist(windows: model.windows, selection: $selection).frame(height: 260)
            HStack { if minimum > 1 { Text("Select at least \(minimum) windows").foregroundStyle(.secondary) }; Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) { done(name, model.windows.windows.filter { selection.contains($0.id) }); dismiss() }.keyboardShortcut(.defaultAction).disabled(selection.count < minimum) }
        }.padding().frame(width: 460)
    }
}

private struct GroupCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var manager: GroupManager
    @EnvironmentObject var permissions: PermissionService
    let group: WindowGroup
    @State private var adding = false

    private func run(_ work: @escaping () async -> Void) { Task { await work() } }
    private func isOpen(_ index: Int) -> Bool { let ids = manager.live[group.id] ?? []; return ids.indices.contains(index) && ids[index] != nil }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("Group name", text: Binding(get: { group.name }, set: { value in manager.edit(group.id) { $0.name = value } })).textFieldStyle(.plain).font(.title3.weight(.semibold))
                    Button("Activate") { run { await manager.activate(group.id) } }.buttonStyle(.borderedProminent)
                    Button("Minimize") { run { await manager.minimize(group.id) } }
                    Button("Restore") { run { await manager.restoreFromDock(group.id) } }
                    Menu {
                        ForEach(LayoutPreset.allCases) { preset in Button { run { await manager.apply(preset, to: group.id) } } label: { Label(preset.title, systemImage: preset.symbol) } }
                        Divider()
                        Button("Apply Custom Arrangement") { run { await manager.applyCustomLayout(group.id) } }.disabled(group.customLayout == nil)
                        Button("Save Current Positions as Custom") { run { await manager.saveCustomLayout(group.id) } }
                    } label: { Label("Layout", systemImage: "rectangle.split.2x1") }.fixedSize()
                    Menu {
                        Button("Make Larger") { run { await manager.scale(group.id, by: 1.15) } }
                        Button("Make Smaller") { run { await manager.scale(group.id, by: 0.87) } }
                        Button("Move to Next Display") { run { await manager.moveToNextDisplay(group.id) } }
                        Button("Restore Original Positions") { run { await manager.restoreOriginals(group.id) } }
                        if model.isEnabled(.parking) { Button("Park Group") { run { await model.parking.park(await manager.resolve(group.id).map(\.window), category: group.name) } } }
                        Divider()
                        Button("Ungroup", role: .destructive) { manager.ungroup(group.id) }
                    } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize().accessibilityLabel("More group actions")
                }.disabled(!permissions.accessibility)
                HStack(alignment: .top, spacing: Space.m) {
                    VStack(spacing: 6) {
                        ForEach(Array(group.members.enumerated()), id: \.offset) { index, ref in
                            HStack {
                                AppIcon(bundleID: ref.bundleID); Text(ref.displayTitle).lineLimit(1)
                                if !isOpen(index) { Text("Not open").font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                Menu {
                                    ForEach(Array(group.members.enumerated()).filter { $0.offset != index }, id: \.offset) { other, target in
                                        Button("Swap with \(target.displayTitle)") { run { await manager.swap(index, other, in: group.id) } }
                                    }
                                } label: { Image(systemName: "arrow.left.arrow.right") }.menuIndicator(.hidden).fixedSize().accessibilityLabel("Swap \(ref.displayTitle)")
                                Button { manager.removeMember(index, from: group.id) } label: { Image(systemName: "xmark") }.accessibilityLabel("Remove \(ref.displayTitle)")
                            }
                        }
                        HStack { Button("Add Windows…") { adding = true }.disabled(!permissions.accessibility); Spacer() }
                    }
                    Schematic(windows: group.members, displays: model.windows.displays.displays).frame(width: 220, height: 130)
                }
                Divider()
                HStack(spacing: Space.l) {
                    Toggle("Move together", isOn: Binding(get: { group.linkedMove }, set: { v in manager.edit(group.id) { $0.linkedMove = v } }))
                    Toggle("Resize together", isOn: Binding(get: { group.linkedResize }, set: { v in manager.edit(group.id) { $0.linkedResize = v } }))
                    Toggle("Keep after quitting", isOn: Binding(get: { group.isSaved }, set: { v in manager.edit(group.id) { $0.isSaved = v } }))
                }
            }.padding(14)
        }
        .sheet(isPresented: $adding) { WindowSheet(title: "Add Windows", action: "Add") { _, list in list.forEach { manager.addWindow($0, to: group.id) } } }
        .task(id: group.id) { _ = await manager.resolve(group.id) }
    }
}
