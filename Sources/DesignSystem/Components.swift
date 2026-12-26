import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Space { static let s: CGFloat = 8, m: CGFloat = 16, l: CGFloat = 24 }

extension Color {
    init(hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x6366F1
        self.init(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
    /// The accent chosen in Settings. `Color.accentColor` would follow the system accent instead.
    /// Written on the main thread only, when settings change.
    nonisolated(unsafe) static var brand = Color(hex: "#6366F1")
    static let palette = ["#6366F1", "#0EA5E9", "#0D9488", "#16A34A", "#CA8A04", "#EA580C", "#DC2626", "#DB2777", "#64748B"]
    static func name(ofHex hex: String) -> String {
        ["#6366F1": "Indigo", "#0EA5E9": "Blue", "#0D9488": "Teal", "#16A34A": "Green", "#CA8A04": "Gold", "#EA580C": "Orange",
         "#DC2626": "Red", "#DB2777": "Pink", "#64748B": "Slate"][hex] ?? "Custom"
    }
}

/// Page scaffold: scrolling content with a consistent margin and title.
struct Page<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let subtitle { Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                content
            }
            .padding(Space.l)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .navigationTitle(title)
    }
}

struct Panel<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
        }
    }
}

struct Row<Trailing: View>: View {
    var symbol: String?
    var tint: Color = .brand
    var bundleID: String?
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let bundleID { AppIcon(bundleID: bundleID, size: 24) }
            else if let symbol { Image(systemName: symbol).foregroundStyle(tint).frame(width: 24).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: Space.s)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

/// Rows separated by inset dividers.
struct Rows<Data: RandomAccessCollection, Content: View>: View where Data.Element: Identifiable {
    let data: Data
    @ViewBuilder var row: (Data.Element) -> Content
    init(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Content) { self.data = data; self.row = row }
    var body: some View {
        ForEach(data) { element in
            row(element)
            if element.id != data.last?.id { Divider().padding(.leading, 50) }
        }
    }
}

struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 20
    var body: some View {
        Image(nsImage: AppLauncher.icon(for: bundleID)).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            actions.padding(.top, 4)
        }
        .padding(Space.l * 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension EmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String) { self.init(symbol: symbol, title: title, message: message) { EmptyView() } }
}

struct KeyLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel("Shortcut \(text)")
    }
}

/// Explains why window features are unavailable and how to turn them on.
struct AccessibilityBanner: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var permissions: PermissionService
    var body: some View {
        if !permissions.accessibility {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.raised").font(.title2).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Window control is off").font(.headline)
                    Text("macOS requires Accessibility permission before an app can move other apps’ windows. You can still edit everything here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Allow…") { permissions.requestAccessibility() }
                Button("Open System Settings") { permissions.openSettings("Accessibility") }
            }
            .padding(14)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct ModuleOff: View {
    @EnvironmentObject var model: AppModel
    let module: Module
    var body: some View {
        EmptyState(symbol: module.symbol, title: "\(module.title) is off", message: module.summary) {
            Button("Turn On") { model.settings.value.enabledModules.insert(module) }.buttonStyle(.borderedProminent)
        }
        .navigationTitle(module.title)
    }
}

/// Draws windows as labeled rectangles inside their displays.
struct Schematic: View {
    struct Item { var frame: CGRect; var label: String; var dimmed = false }
    let displays: [CGRect]
    let items: [Item]
    var tint: Color = .brand

    init(windows: [WindowRef], displays: [DisplayInfo], tint: Color = .brand) {
        self.displays = Self.frames(windows.compactMap(\.display), fallback: displays)
        items = windows.filter { !$0.hidden }.map { Item(frame: $0.frame, label: $0.appName, dimmed: $0.minimized) }
        self.tint = tint
    }

    init(changes: [HistoryChange], after: Bool, displays: [DisplayInfo]) {
        let states = changes.map { after ? $0.after : $0.before }
        self.displays = Self.frames(states.compactMap(\.display), fallback: displays)
        items = zip(changes, states).map { Item(frame: $1.frame, label: $0.window.appName, dimmed: $1.minimized || $1.hidden) }
        tint = .brand
    }

    private static func frames(_ saved: [DisplayInfo], fallback: [DisplayInfo]) -> [CGRect] {
        saved.isEmpty ? fallback.map(\.frame) : saved.reduce(into: []) { if !$0.contains($1.frame) { $0.append($1.frame) } }
    }

    var body: some View {
        Canvas { context, size in
            let bounds = Geometry.boundingBox(displays)
            guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return }
            let scale = min(size.width / bounds.width, size.height / bounds.height)
            let dx = (size.width - bounds.width * scale) / 2, dy = (size.height - bounds.height * scale) / 2
            func place(_ rect: CGRect) -> CGRect {
                CGRect(x: dx + (rect.minX - bounds.minX) * scale, y: dy + (rect.minY - bounds.minY) * scale,
                       width: rect.width * scale, height: rect.height * scale).insetBy(dx: 1, dy: 1)
            }
            for display in displays {
                context.fill(Path(roundedRect: place(display), cornerRadius: 6), with: .color(Color(nsColor: .quaternaryLabelColor).opacity(0.6)))
            }
            for item in items.reversed() {
                let rect = place(item.frame)
                let path = Path(roundedRect: rect, cornerRadius: 4)
                context.fill(path, with: .color(Color(nsColor: .windowBackgroundColor).opacity(item.dimmed ? 0.3 : 0.9)))
                context.fill(path, with: .color(tint.opacity(item.dimmed ? 0.06 : 0.22)))
                context.stroke(path, with: .color(tint.opacity(item.dimmed ? 0.4 : 1)), style: StrokeStyle(lineWidth: 1, dash: item.dimmed ? [3] : []))
                if item.dimmed, rect.width > 44, rect.height > 18 {
                    // Minimized windows often overlap, so their labels sit in the corner.
                    context.draw(Text(item.label).font(.caption2).foregroundColor(.secondary), at: CGPoint(x: rect.minX + 5, y: rect.minY + 4), anchor: .topLeading)
                } else if rect.width > 44, rect.height > 18 {
                    let text = context.resolve(Text(item.label).font(.caption2))
                    let measured = text.measure(in: CGSize(width: rect.width - 8, height: 16))
                    context.draw(text, in: CGRect(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2, width: measured.width, height: measured.height))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Layout with \(items.count) windows: \(items.map(\.label).joined(separator: ", "))")
    }
}

struct IconPicker: View {
    @Binding var icon: String
    static let icons = ["folder", "chevron.left.forwardslash.chevron.right", "terminal", "graduationcap", "book", "briefcase", "chart.bar", "envelope",
                        "house", "person", "heart", "gamecontroller", "paintbrush", "photo", "film", "music.note", "magnifyingglass", "flask",
                        "globe", "cart", "airplane", "hammer", "wrench.and.screwdriver", "bolt", "scope", "moon", "play.rectangle", "calendar"]
    @State private var shown = false
    var body: some View {
        Button { shown = true } label: { Image(systemName: icon).frame(width: 22, height: 18) }
            .accessibilityLabel("Choose icon")
            .popover(isPresented: $shown) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34)), count: 7), spacing: 6) {
                    ForEach(Self.icons, id: \.self) { name in
                        Button { icon = name; shown = false } label: { Image(systemName: name).frame(width: 30, height: 28) }
                            .buttonStyle(.plain)
                            .background(name == icon ? Color.brand.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel(name.replacingOccurrences(of: ".", with: " "))
                    }
                }.padding(12)
            }
    }
}

struct ColorPalette: View {
    @Binding var hex: String
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Color.palette, id: \.self) { value in
                Button { hex = value } label: {
                    Circle().fill(Color(hex: value)).frame(width: 18, height: 18)
                        .overlay { if value == hex { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                }
                .buttonStyle(.plain).accessibilityLabel(Color.name(ofHex: value)).accessibilityAddTraits(value == hex ? .isSelected : [])
            }
        }
    }
}

/// Records a shortcut. Global shortcuts pause while recording so that pressing one does not trigger it.
struct ShortcutRecorder: View {
    @EnvironmentObject var model: AppModel
    let target: ShortcutTarget
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        HStack(spacing: 6) {
            if let message { Text(message).font(.caption).foregroundStyle(.orange).lineLimit(2) }
            Button(monitor != nil ? "Press keys…" : combo?.label ?? "Record") { monitor == nil ? begin() : end() }
                .accessibilityLabel(combo.map { "Shortcut \($0.label). Press to change." } ?? "Record shortcut")
            if combo != nil {
                Button { message = nil; onChange(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove shortcut")
            }
        }
        .onDisappear(perform: end)
    }

    private func begin() {
        message = nil
        let conflicts = model.hotkeys.active
        model.hotkeys.stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { end(); return nil }
            guard let new = KeyCombo(event: event) else { message = "Add Control, or Command and Option"; return nil }
            if conflicts.contains(where: { $0.value == new && $0.key != target }) {
                message = "Already used in PaneHarbor"
            } else if let problem = model.hotkeys.conflict(for: new, excluding: target) {
                message = problem
            } else { onChange(new) }
            end()
            return nil
        }
    }

    private func end() {
        guard let current = monitor else { return }
        NSEvent.removeMonitor(current)
        monitor = nil
        model.refreshHotkeys()
    }
}

/// Lists open windows with checkboxes.
struct WindowChecklist: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var windows: WindowService
    @Binding var selection: Set<WindowID>
    var body: some View {
        Group {
            if windows.windows.isEmpty {
                Text(model.permissions.accessibility ? "No windows are open." : "Allow Accessibility to see open windows.").foregroundStyle(.secondary).padding()
            } else {
                List(windows.windows) { window in
                    Toggle(isOn: Binding(get: { selection.contains(window.id) }, set: { if $0 { selection.insert(window.id) } else { selection.remove(window.id) } })) {
                        HStack { AppIcon(bundleID: window.ref.bundleID); Text(window.ref.displayTitle).lineLimit(1); Spacer()
                            if window.ref.minimized { Text("Minimized").font(.caption).foregroundStyle(.secondary) } }
                    }
                }
            }
        }
        .task { await windows.refresh() }
    }
}

struct WindowMenu: View {
    let title: String
    @ObservedObject var windows: WindowService
    @Binding var selection: LiveWindow?
    var body: some View {
        Picker(title, selection: $selection) {
            Text("None").tag(LiveWindow?.none)
            ForEach(options) { Text("\($0.ref.appName): \($0.ref.displayTitle)").tag(LiveWindow?.some($0)) }
        }
    }
    /// The chosen window stays listed even after its title or position has changed.
    private var options: [LiveWindow] {
        guard let selection else { return windows.windows }
        return [selection] + windows.windows.filter { $0.id != selection.id }
    }
}

/// Offers running apps and a file chooser for the rest.
struct AppMenu: View {
    var title = "Add App"
    let onPick: (AppRef) -> Void
    var body: some View {
        Menu(title) {
            ForEach(AppLauncher.runningApps(), id: \.processIdentifier) { app in
                Button(app.localizedName ?? "App") { onPick(AppRef(bundleID: app.bundleIdentifier ?? "", name: app.localizedName ?? "App")) }
            }
            Divider()
            Button("Choose Application…") {
                let urls = FileDialogs.open(types: [.application], directory: URL(fileURLWithPath: "/Applications"))
                for url in urls { if let ref = AppMenu.ref(url) { onPick(ref) } }
            }
        }.fixedSize()
    }
    static func ref(_ url: URL) -> AppRef? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        return AppRef(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }
}

@MainActor
enum FileDialogs {
    static func open(types: [UTType] = [], folders: Bool = false, files: Bool = true, multiple: Bool = false, directory: URL? = nil) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = files; panel.canChooseDirectories = folders; panel.allowsMultipleSelection = multiple
        if !types.isEmpty { panel.allowedContentTypes = types }
        if let directory { panel.directoryURL = directory }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func save(_ data: @autoclosure () throws -> Data, name: String, type: UTType, model: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name; panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data().write(to: url, options: .atomic) } catch { model.show(["The file could not be saved. \(error.localizedDescription)"]) }
    }

    static func importConfiguration(_ model: AppModel) {
        guard let url = open(types: [.json]).first else { return }
        do { model.show([try model.importConfiguration(Data(contentsOf: url))]) } catch { model.show([error.localizedDescription]) }
    }
}

struct FileRows: View {
    @EnvironmentObject var model: AppModel
    let files: [FileRef]
    let remove: (FileRef) -> Void
    var body: some View {
        Rows(files) { file in
            let url = file.resolve()
            Row(symbol: file.isDirectory ? "folder" : "doc", tint: .secondary, title: file.name, detail: url == nil ? "Moved or deleted" : nil) {
                Button("Open") { model.openFile(file) }.disabled(url == nil)
                Button { if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) } } label: { Image(systemName: "magnifyingglass") }
                    .disabled(url == nil).help("Show in Finder").accessibilityLabel("Show \(file.name) in Finder")
                Button { remove(file) } label: { Image(systemName: "xmark") }.help("Remove from this list. The file is not deleted.")
                    .accessibilityLabel("Remove \(file.name) from this list")
            }
            .onDrag { url.map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider() }
        }
    }
}

extension View {
    /// Accepts dropped files.
    func onFileDrop(_ action: @escaping ([URL]) -> Void) -> some View {
        dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { action(files) }
            return !files.isEmpty
        }
    }
}
