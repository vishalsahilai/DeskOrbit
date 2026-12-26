import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var workspaces: WorkspaceManager
    @State private var step = 0
    @State private var name = ""
    @State private var icon = "folder"
    @State private var color = "#6366F1"
    @State private var capture = true
    private let last = 4

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: features
                case 2: access
                case 3: shortcuts
                default: workspace
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(Space.l)
            Divider()
            HStack {
                if step > 0 { Button("Back") { step -= 1 } } else { Button("Skip Setup") { finish(create: false) } }
                Spacer()
                Text("Step \(step + 1) of \(last + 1)").foregroundStyle(.secondary)
                Spacer()
                if step == last { Button("Skip") { finish(create: false) } }
                Button(step == last ? "Create Workspace" : "Continue") { step == last ? finish(create: true) : (step += 1) }
                    .keyboardShortcut(.defaultAction).disabled(step == last && name.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(Space.m)
        }.frame(width: 580, height: 500)
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).font(.title2.weight(.semibold)); Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var welcome: some View {
        VStack(spacing: Space.m) {
            Spacer()
            Image(nsImage: BrandMark.appIconImage(size: 120)).accessibilityHidden(true)
            Text("Welcome to PaneHarbor").font(.largeTitle.weight(.semibold))
            Text("Switch tasks. Keep your place.").font(.title3).foregroundStyle(.secondary)
            Text("Everything stays on this Mac. There is no account and nothing to pay.").foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var features: some View {
        VStack(spacing: Space.m) {
            heading("Choose what you need", "You can change this later in Settings. Features that are off use no resources.")
            ScrollView {
                ForEach(Module.allCases) { module in
                    Toggle(isOn: Binding(get: { settings.isEnabled(module) }, set: { if $0 { settings.value.enabledModules.insert(module) } else { settings.value.enabledModules.remove(module) } })) {
                        HStack { Image(systemName: module.symbol).frame(width: 24).foregroundStyle(Color.brand)
                            VStack(alignment: .leading) { Text(module.title); Text(module.summary).font(.callout).foregroundStyle(.secondary) } ; Spacer() }
                    }.toggleStyle(.switch).padding(.vertical, 3)
                }
            }
        }
    }

    private var needsAccess: Bool { settings.value.enabledModules.contains(where: \.needsAccessibility) }

    private var access: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            heading("Window control", needsAccess ? "To move and minimize windows from other apps, macOS requires your permission under Accessibility. PaneHarbor does not read what you type or record your screen." : "The features you chose do not need extra permissions.")
            if needsAccess {
                if permissions.accessibility { Label("Accessibility is allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.title3) }
                else {
                    HStack { Button("Allow Accessibility…") { permissions.requestAccessibility() }.controlSize(.large); Button("Open System Settings") { permissions.openSettings("Accessibility") }.controlSize(.large) }
                    Text("Turn on PaneHarbor in the list. This page updates by itself. You can also continue without it.").foregroundStyle(.secondary)
                }
            }
            Text("Notifications and Screen Recording are optional. You are asked only if you use a feature that needs them.").foregroundStyle(.secondary)
        }
    }

    private var shortcuts: some View {
        let shown: [AppCommand] = [.openMain, .workspace(1), .previousWorkspace, .startSession, .returnSession, .parkWindow, .undoLayout, .pasteNext]
        return VStack(spacing: Space.m) {
            heading("Shortcuts", "These work in any app. Click one to change it.")
            Panel {
                ForEach(shown.filter { $0.module.map(settings.isEnabled) ?? true }, id: \.self) { command in
                    HStack { Text(command.title); Spacer(); ShortcutRecorder(target: .command(command), combo: settings.value.combo(for: command)) { settings.value.setCombo($0, for: command) } }.padding(.horizontal, 14).frame(height: 38)
                }
            }
        }
    }

    private var workspace: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            heading("Your first workspace", "Name it after something you work on, such as Coding or University.")
            HStack { IconPicker(icon: $icon); TextField("Name", text: $name, prompt: Text("Coding")).textFieldStyle(.roundedBorder) }
            ColorPalette(hex: $color)
            Toggle("Save the windows that are open now", isOn: $capture).disabled(!permissions.accessibility)
            if !permissions.accessibility { Text("Needs Accessibility. You can save an arrangement later.").font(.callout).foregroundStyle(.secondary) }
        }
    }

    private func finish(create: Bool) {
        if create, settings.isEnabled(.workspaces) {
            let new = workspaces.create(name: name, icon: icon, colorHex: color)
            let save = capture && permissions.accessibility
            Task { if save { await workspaces.captureArrangement(new.id) }; await workspaces.activate(new.id) }
        }
        settings.value.onboardingDone = true
        model.refreshHotkeys()
    }
}
