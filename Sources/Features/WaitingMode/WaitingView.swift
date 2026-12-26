import SwiftUI

struct WaitingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var waiting: WaitingManager
    @EnvironmentObject var power: PowerService
    @State private var adding = false

    var body: some View {
        Group {
            if waiting.sessions.isEmpty {
                EmptyState(symbol: "hourglass", title: "Nothing to wait for", message: "Watch an app, process, file or timer. PaneHarbor can keep the Mac awake and tell you what it observed.") {
                    Button("New Waiting Session…") { adding = true }.buttonStyle(.borderedProminent)
                }
            } else {
                Page(title: "Waiting Mode") {
                    HStack {
                        Label(power.isActive ? "This Mac is being kept awake" : "Normal sleep settings apply", systemImage: power.isActive ? "cup.and.saucer.fill" : "moon.zzz").foregroundStyle(power.isActive ? .primary : .secondary)
                        Spacer()
                        if let percent = power.status.percent { Text("Battery \(percent)%\(power.status.onPower ? ", connected to power" : "")").foregroundStyle(.secondary) }
                        Button("Stop All") { waiting.stopAll() }.disabled(waiting.active.isEmpty)
                    }
                    if !waiting.active.isEmpty { Panel(title: "Waiting") { Rows(waiting.active) { active($0) } } }
                    let finished = waiting.sessions.filter { $0.state != .waiting }
                    if !finished.isEmpty {
                        Panel(title: "Finished") {
                            Rows(finished) { session in
                                Row(symbol: session.state == .completed ? "checkmark.circle" : session.state == .failed ? "exclamationmark.triangle" : "stop.circle", tint: .secondary, title: session.name, detail: session.outcome) {
                                    if let end = session.endedAt { Text(end, style: .time).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        Button("Clear Finished") { waiting.clearFinished() }
                    }
                    Text("Keep-awake stops idle sleep only. Closing the lid still puts a MacBook to sleep.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Waiting Mode")
        .toolbar { Button { adding = true } label: { Label("New Session", systemImage: "plus") }.help("New waiting session") }
        .sheet(isPresented: $adding) { NewWaitSheet() }
    }

    private func active(_ session: WaitSession) -> some View {
        let paused = waiting.batteryPaused.contains(session.id)
        return Row(symbol: session.target.symbol, title: session.name, detail: paused ? "Keep-awake is paused by your battery settings." : "Until \(session.target.title)") {
            Text(session.startedAt, style: .timer).monospacedDigit().foregroundStyle(.secondary).accessibilityLabel("Elapsed time")
            if paused { Button("Keep Awake Anyway") { waiting.setOverride(session.id, true) } }
            Button("Mark Complete") { waiting.markComplete(session.id) }
            Button("Cancel") { waiting.cancel(session.id) }
        }
    }
}

struct NewWaitSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case app = "Application quits", process = "Process exits", appears = "File appears", size = "File reaches a size", stable = "File stops changing"
        case download = "Download finishes in a folder", timer = "Timer ends", manual = "I mark it complete"
        var id: String { rawValue }
    }
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var windows: WindowService
    @EnvironmentObject var workspaces: WorkspaceManager
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.app
    @State private var name = ""
    @State private var process: ProcessIdentity?
    @State private var processes: [ProcessIdentity] = []
    @State private var filter = ""
    @State private var path = ""
    @State private var fileName = ""
    @State private var megabytes = 100.0
    @State private var quiet = 10.0
    @State private var minutes = 30.0
    @State private var options = WaitOptions()
    @State private var window: LiveWindow?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Wait until", selection: $kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                    target
                    TextField("Name", text: $name, prompt: Text("Optional"))
                }
                Section("While waiting") {
                    Toggle("Prevent idle sleep", isOn: $options.preventIdleSleep)
                    Toggle("Also keep the display on", isOn: $options.preventDisplaySleep)
                    Toggle("Only while connected to power", isOn: $options.onlyOnPower)
                    Toggle("Pause keep-awake below \(options.minimumBattery ?? model.settings.value.waitMinimumBattery)% battery", isOn: Binding(get: { options.minimumBattery != nil }, set: { options.minimumBattery = $0 ? max(5, model.settings.value.waitMinimumBattery) : nil }))
                    Toggle("Stop after \(Format.duration(options.maximumDuration ?? model.settings.value.waitMaximumHours * 3600))", isOn: Binding(get: { options.maximumDuration != nil }, set: { options.maximumDuration = $0 ? model.settings.value.waitMaximumHours * 3600 : nil }))
                    if model.isEnabled(.parking), model.permissions.accessibility { WindowMenu(title: "Park this window", windows: windows, selection: $window) }
                }
                Section("When it ends") {
                    Toggle("Notify me", isOn: $options.notify)
                    Toggle("Play a sound", isOn: $options.playSound)
                    if window != nil { Toggle("Restore the parked window", isOn: $options.restoreWindow) }
                    if model.isEnabled(.workspaces), !workspaces.workspaces.isEmpty {
                        Picker("Switch to workspace", selection: $options.restoreWorkspaceID) { Text("None").tag(UUID?.none); ForEach(workspaces.workspaces) { Text($0.name).tag(UUID?.some($0.id)) } }
                    }
                }
            }.formStyle(.grouped)
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") { start() }.keyboardShortcut(.defaultAction).disabled(resolved == nil) }.padding()
        }
        .frame(width: 500, height: 560)
        .onAppear { options = model.defaultWaitOptions() }
        .task { await windows.refresh() }
    }

    @ViewBuilder private var target: some View {
        switch kind {
        case .app:
            Picker("Application", selection: $process) {
                Text("Choose").tag(ProcessIdentity?.none)
                ForEach(AppLauncher.runningApps(), id: \.processIdentifier) { app in
                    if let id = ProcessService.identity(pid: app.processIdentifier) { Text(app.localizedName ?? id.name).tag(ProcessIdentity?.some(ProcessIdentity(pid: id.pid, startTime: id.startTime, name: app.localizedName ?? id.name))) }
                }
            }
        case .process:
            TextField("Find a process", text: $filter)
            List(processes.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || String($0.pid).hasPrefix(filter) }, id: \.self, selection: $process) { p in
                HStack { Text(p.name); Spacer(); Text(String(p.pid)).foregroundStyle(.secondary).monospacedDigit() }.tag(p)
            }.frame(height: 130).onAppear { processes = ProcessService.all() }
        case .appears:
            picker("Folder", folder: true)
            TextField("File name", text: $fileName, prompt: Text("report.pdf"))
        case .size: picker("File", folder: false); LabeledContent("Size (MB)") { TextField("Size", value: $megabytes, format: .number).labelsHidden().frame(width: 90) }
        case .stable: picker("File", folder: false); quietStepper
        case .download: picker("Folder", folder: true); quietStepper
        case .timer: LabeledContent("Minutes") { TextField("Minutes", value: $minutes, format: .number).labelsHidden().frame(width: 90) }
        case .manual: Text("The session runs until you mark it complete.").foregroundStyle(.secondary)
        }
    }
    private var quietStepper: some View { Stepper("Unchanged for \(Int(quiet)) seconds", value: $quiet, in: 2...600, step: 2) }
    private func picker(_ title: String, folder: Bool) -> some View {
        LabeledContent(title) { Button(path.isEmpty ? "Choose…" : (path as NSString).lastPathComponent) { if let url = FileDialogs.open(folders: folder, files: !folder).first { path = url.path } } }
    }

    private var resolved: WaitTarget? {
        switch kind {
        case .app: return process.map { .app($0) }
        case .process: return process.map { .process($0) }
        case .appears:
            let clean = fileName.trimmingCharacters(in: .whitespaces)
            return path.isEmpty || clean.isEmpty || clean.contains("/") ? nil : .fileAppears(path: (path as NSString).appendingPathComponent(clean))
        case .size: return path.isEmpty || !(0.001...10_000_000).contains(megabytes) ? nil : .fileReachesSize(path: path, bytes: Int64(megabytes * 1_000_000))
        case .stable: return path.isEmpty ? nil : .fileStable(path: path, seconds: quiet)
        case .download: return path.isEmpty ? nil : .download(folder: path, seconds: quiet)
        case .timer: return (0.05...10_080).contains(minutes) ? .duration(seconds: minutes * 60) : nil
        case .manual: return .manual
        }
    }

    private func start() {
        guard let resolved else { return }
        options.parkWindowID = window?.id
        let title = name.trimmingCharacters(in: .whitespaces)
        model.beginWait(WaitSession(name: title.isEmpty ? "Until \(resolved.title)" : title, target: resolved, options: options))
        dismiss()
    }
}
