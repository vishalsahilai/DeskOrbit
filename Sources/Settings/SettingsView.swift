import SwiftUI

struct ShortcutsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var hotkeys: HotkeyCenter
    @EnvironmentObject var workspaces: WorkspaceManager
    var body: some View {
        Page(title: "Keyboard Shortcuts", subtitle: "These work in every app. PaneHarbor never replaces Command-Z or other standard shortcuts.") {
            group("General", nil)
            ForEach(Module.allCases.filter { module in AppCommand.all.contains { $0.module == module } }) { group($0.title, $0) }
            Button("Restore Defaults") { settings.value.shortcuts = [] }.disabled(settings.value.shortcuts.isEmpty)
            Text("VoiceOver also uses Control-Option by default. If you use VoiceOver, choose different keys here or set its modifier to Caps Lock.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func group(_ title: String, _ module: Module?) -> some View {
        Panel(title: title) {
            let commands = AppCommand.all.filter { $0.module == module }
            ForEach(commands, id: \.self) { command in
                Row(title: label(command), detail: problem(command, module)) {
                    ShortcutRecorder(target: .command(command), combo: settings.value.combo(for: command)) { settings.value.setCombo($0, for: command) }
                }
                if command != commands.last { Divider().padding(.leading, 14) }
            }
        }
    }
    private func label(_ command: AppCommand) -> String {
        if case .workspace(let n) = command, workspaces.workspaces.indices.contains(n - 1) { return "Switch to \(workspaces.workspaces[n - 1].name)" }
        return command.title
    }
    private func problem(_ command: AppCommand, _ module: Module?) -> String? {
        if let module, !settings.isEnabled(module) { return "Inactive while \(module.title) is off" }
        return hotkeys.problems[.command(command)].map { "Not active: \($0.lowercased().hasPrefix("used") ? $0.prefix(1).lowercased() + $0.dropFirst() : $0)" }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var permissions: PermissionService
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var resetting = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $settings.value.appearance) { ForEach(AppearanceMode.allCases) { Text($0.rawValue.capitalized).tag($0) } }
                LabeledContent("Accent color") { ColorPalette(hex: $settings.value.accentHex) }
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                    do { try LoginItem.set(on) } catch { model.show(["macOS did not allow the change. Move PaneHarbor to the Applications folder, then try again."]) }
                    launchAtLogin = LoginItem.isEnabled
                }))
                Toggle("Show in the Dock", isOn: $settings.value.showDockIcon)
                Stepper("Space between arranged windows: \(Int(settings.value.windowGap)) pt", value: $settings.value.windowGap, in: 0...40, step: 2)
                Toggle("Minimize other windows when a temporary session starts", isOn: $settings.value.sessionMinimizesWindows)
            }
            Section {
                ForEach(Module.allCases) { module in
                    Toggle(isOn: Binding(get: { settings.isEnabled(module) }, set: { if $0 { settings.value.enabledModules.insert(module) } else { settings.value.enabledModules.remove(module) } })) {
                        Label { VStack(alignment: .leading) { Text(module.title); Text(module.summary).font(.callout).foregroundStyle(.secondary) } } icon: { Image(systemName: module.symbol) }
                    }
                }
            } header: { Text("Features") } footer: { Text("A feature that is off uses no background resources. Its data is kept.").foregroundStyle(.secondary) }
            Section("Permissions") {
                permission("Accessibility", permissions.accessibility, "Needed to move, resize and minimize windows, and to paste.") { permissions.accessibility ? permissions.openSettings("Accessibility") : permissions.requestAccessibility() }
                permission("Screen Recording", permissions.screenRecording, "Optional. Only used for parking previews.") { permissions.openSettings("ScreenCapture") }
            }
            Section("Clipboard") {
                Toggle("Record clipboard history", isOn: $settings.value.clipboardHistoryEnabled)
                Toggle("Keep history after quitting", isOn: $settings.value.clipboardPersist).disabled(!settings.value.clipboardHistoryEnabled && !settings.value.clipboardPersist)
                if settings.value.clipboardPersist { Text("Saved items are encrypted. The key is stored in your Keychain.").font(.callout).foregroundStyle(.secondary) }
                Stepper("Keep up to \(settings.value.clipboardMaxItems) items per workspace", value: $settings.value.clipboardMaxItems, in: 5...500, step: 5)
                Picker("Remove items after", selection: $settings.value.clipboardExpiryMinutes) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("8 hours").tag(480); Text("1 day").tag(1440); Text("Never").tag(0) }
                DisclosureGroup("Apps never recorded (\(settings.value.excludedApps.count))") {
                    ForEach(settings.value.excludedApps, id: \.self) { id in
                        HStack { AppIcon(bundleID: id); Text(id).textSelection(.enabled); Spacer(); Button { settings.value.excludedApps.removeAll { $0 == id } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Remove \(id)") }
                    }
                    AppMenu { if !settings.value.excludedApps.contains($0.bundleID) { settings.value.excludedApps.append($0.bundleID) } }
                }
                Button("Clear All Clipboard History") { model.clipboard.clearHistory(all: true); model.show(["Clipboard history cleared."]) }
            }
            Section("Layout history") {
                Toggle("Track windows moved outside PaneHarbor", isOn: $settings.value.historyTracksExternal)
                Stepper("Keep \(settings.value.historyLimit) changes", value: $settings.value.historyLimit, in: 10...1000, step: 10)
                Stepper("Keep for \(settings.value.historyDays) day\(settings.value.historyDays == 1 ? "" : "s")", value: $settings.value.historyDays, in: 1...90)
                Button("Clear Layout History") { model.history.clear(); model.show(["Layout history cleared."]) }
            }
            Section("Waiting Mode defaults") {
                Stepper("Pause keep-awake below \(settings.value.waitMinimumBattery)% battery", value: $settings.value.waitMinimumBattery, in: 0...95, step: 5)
                Toggle("Keep awake only while connected to power", isOn: $settings.value.waitOnlyOnPower)
                Stepper("Stop after \(Format.duration(settings.value.waitMaximumHours * 3600))", value: $settings.value.waitMaximumHours, in: 0.5...72, step: 0.5)
            }
            Section("Data") {
                HStack {
                    Button("Export Settings…") { export() }
                    Button("Import…") { FileDialogs.importConfiguration(model) }
                    Button("Clear File Shelf") { model.editShelf { $0 = [] } }
                    Button("Show Data in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.database.url]) }
                }
                Button("Reset PaneHarbor…", role: .destructive) { resetting = true }
            }
        }
        .formStyle(.grouped).navigationTitle("Settings")
        .confirmationDialog("Reset PaneHarbor?", isPresented: $resetting) { Button("Delete All PaneHarbor Data", role: .destructive) { model.resetEverything() } }
            message: { Text("Workspaces, recipes, groups, history, notes and settings are deleted. Your own files are not touched. This can’t be undone.") }
    }

    private func export() { FileDialogs.save(try model.exportSettings(), name: "PaneHarbor Settings.json", type: .json, model: model) }

    private func permission(_ title: String, _ granted: Bool, _ detail: String, _ action: @escaping () -> Void) -> some View {
        LabeledContent { HStack { Label(granted ? "Allowed" : "Not allowed", systemImage: granted ? "checkmark.circle.fill" : "circle").foregroundStyle(granted ? .green : .secondary); Button(granted ? "Manage…" : "Allow…", action: action) } }
            label: { Text(title); Text(detail) }
    }
}

struct HelpView: View {
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development" }
    private let topics: [(String, String)] = [
        ("Why does macOS ask for Accessibility?", "It is the only public way for one app to move, resize or minimize another app’s windows. PaneHarbor uses it for that, and to press Command-V when you ask it to paste."),
        ("Why didn’t a window return to its saved size?", "Some apps limit their window sizes. PaneHarbor accepts the closest size the app allows and tells you."),
        ("Does each workspace have its own clipboard?", "Each has its own collection inside PaneHarbor. macOS has one clipboard, which every app shares."),
        ("What happens to parked windows if PaneHarbor quits?", "They are minimized in the Dock, so you can always open them from there."),
        ("Does PaneHarbor manage macOS Spaces?", "No. Apple provides no public way to do that. Windows are restored on the current Space."),
        ("Will my Mac stay awake with the lid closed?", "No. PaneHarbor prevents idle sleep only."),
    ]
    var body: some View {
        Page(title: "Help and About") {
            HStack(spacing: Space.m) {
                Image(nsImage: BrandMark.appIconImage(size: 72)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text("PaneHarbor").font(.title.weight(.semibold)); Text("Switch tasks. Keep your place.").foregroundStyle(.secondary); Text("Version \(version)").foregroundStyle(.secondary) }
            }
            Panel(title: "Common questions") {
                ForEach(topics, id: \.0) { topic in
                    DisclosureGroup { Text(topic.1).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6) } label: { Text(topic.0) }.padding(.horizontal, 14).padding(.vertical, 10)
                    if topic.0 != topics.last?.0 { Divider().padding(.leading, 14) }
                }
            }
            Panel(title: "Links") {
                Row(symbol: "book", title: "Documentation and source code") { Link("GitHub", destination: URL(string: "https://github.com/vishalsahilai/PaneHarbor")!) }
                Divider().padding(.leading, 50)
                Row(symbol: "ladybug", title: "Report a problem") { Link("Issues", destination: URL(string: "https://github.com/vishalsahilai/PaneHarbor/issues")!) }
                Divider().padding(.leading, 50)
                Row(symbol: "person", title: "Made by Vishal Sahil") { Link("Website", destination: URL(string: "https://vishalsahilai.vercel.app")!) }
            }
            HStack {
                Button("Copy Diagnostics") {
                    let text = (["PaneHarbor \(version)", ProcessInfo.processInfo.operatingSystemVersionString] + Diagnostics.shared.recent).joined(separator: "\n")
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                }
                Text("Contains technical messages only. Nothing is sent anywhere.").font(.callout).foregroundStyle(.secondary)
            }
            Text("PaneHarbor is free, open source under the MIT License, and works without an internet connection.").foregroundStyle(.secondary)
        }
    }
}
