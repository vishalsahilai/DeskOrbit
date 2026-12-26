import SwiftUI
import UniformTypeIdentifiers

struct ClipboardView: View {
    enum Tab: String, CaseIterable { case bridge = "Bridge", history = "History", slots = "Slots" }
    @State private var tab = Tab.bridge
    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280).padding(.top, Space.m)
            switch tab {
            case .bridge: BridgeView()
            case .history: ClipHistoryView()
            case .slots: SlotsView()
            }
        }.navigationTitle("Clipboard Bridge")
    }
}

private struct BridgeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var windows: WindowService
    @State private var header = ""

    var body: some View {
        Page(title: "Clipboard Bridge", subtitle: "Choose where you copy from and where the result goes. While capture is on, each copy in the source window joins the queue.") {
            AccessibilityBanner(permissions: permissions)
            HStack(alignment: .bottom, spacing: Space.s) {
                VStack(alignment: .leading) { Text("Source").font(.callout).foregroundStyle(.secondary); WindowMenu(title: "Source", windows: windows, selection: $clipboard.source).labelsHidden() }
                Button { clipboard.swapWindows() } label: { Image(systemName: "arrow.left.arrow.right") }.accessibilityLabel("Swap source and destination")
                VStack(alignment: .leading) { Text("Destination").font(.callout).foregroundStyle(.secondary); WindowMenu(title: "Destination", windows: windows, selection: $clipboard.destination).labelsHidden() }
                Button { Task { await windows.refresh() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh window list").help("Refresh window list")
            }
            HStack(spacing: Space.s) {
                switch clipboard.bridge {
                case .stopped: Button("Start Capture") { clipboard.startBridge(); if clipboard.bridge == .capturing { model.isQueueVisible = true } }.buttonStyle(.borderedProminent).disabled(clipboard.source == nil)
                case .capturing: Button("Pause") { clipboard.pauseBridge() }; Button("Stop") { clipboard.stopBridge() }
                case .paused: Button("Resume") { clipboard.resumeBridge() }.buttonStyle(.borderedProminent); Button("Stop") { clipboard.stopBridge() }
                }
                Button(model.isQueueVisible ? "Hide Floating Queue" : "Show Floating Queue") { model.isQueueVisible.toggle() }
                if clipboard.bridge == .capturing { Label("Capturing", systemImage: "record.circle").foregroundStyle(.red) }
                Spacer()
            }.controlSize(.large)
            Panel(title: "Queue") {
                QueueList().frame(height: 220)
            }
            HStack {
                Button("Undo") { clipboard.queue.undo() }.disabled(!clipboard.queue.canUndo)
                Button("Redo") { clipboard.queue.redo() }.disabled(!clipboard.queue.canRedo)
                Button("Clear") { clipboard.queue.mutate { $0 = [] } }.disabled(clipboard.queue.items.isEmpty)
                Spacer()
                Button("Paste Next") { Task { await clipboard.pasteNext() } }.disabled(clipboard.queue.next == nil)
            }
            output
        }.task { await windows.refresh() }
    }

    private var isTable: Bool { [.tabRows, .csv, .custom].contains(settings.value.transferMode) }

    private var output: some View {
        Panel(title: "Output") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Format", selection: $settings.value.transferMode) { ForEach(TransferMode.allCases) { Text($0.title).tag($0) } }.frame(maxWidth: 340)
                if settings.value.transferMode == .custom { TextField("Delimiter", text: $settings.value.customDelimiter).frame(maxWidth: 200) }
                if isTable {
                    Stepper("Columns per row: \(max(settings.value.columnsPerRow, settings.value.columnHeaders.count))", value: $settings.value.columnsPerRow, in: 1...50).disabled(!settings.value.columnHeaders.isEmpty)
                    HStack(spacing: 6) {
                        ForEach(Array(settings.value.columnHeaders.enumerated()), id: \.offset) { index, name in
                            Button { settings.value.columnHeaders.remove(at: index) } label: { Label(name, systemImage: "xmark").labelStyle(.titleAndIcon) }.controlSize(.small).accessibilityLabel("Remove column \(name)")
                        }
                        TextField("New column", text: $header).frame(width: 130).onSubmit(addHeader)
                        Button("Add Column", action: addHeader).disabled(header.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if !settings.value.columnHeaders.isEmpty { Toggle("Include column names", isOn: $settings.value.includeHeaders) }
                }
                if !clipboard.queue.items.isEmpty {
                    ScrollView(.horizontal) { Text(clipboard.combined.prefix(1500)).font(.callout.monospaced()).textSelection(.enabled).padding(10) }
                        .frame(maxHeight: 110).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Output preview")
                }
                HStack {
                    Button("Copy Combined") { clipboard.copyCombined() }
                    Button("Paste into Destination") { Task { await clipboard.pasteAll() } }.disabled(clipboard.destination == nil)
                    Button("Copy File References") { clipboard.copyFileReferences() }.disabled(!clipboard.queue.items.contains { $0.kind == .files })
                    Button("Export CSV…") { FileDialogs.save(Data(clipboard.combined(.csv).utf8), name: "Clipboard.csv", type: .commaSeparatedText, model: model) }
                }.disabled(clipboard.queue.items.isEmpty)
            }.padding(14)
        }
    }

    private func addHeader() {
        let name = header.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, settings.value.columnHeaders.count < 50 else { return }
        settings.value.columnHeaders.append(name); header = ""
    }
}

struct QueueList: View {
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var settings: SettingsStore
    @State private var editing: ClipItem?
    var body: some View {
        if clipboard.queue.items.isEmpty {
            EmptyState(symbol: "tray", title: "The queue is empty", message: clipboard.bridge == .capturing ? "Copy something in the source window." : "Start capture, then copy from the source window.")
        } else {
            List {
                ForEach(clipboard.queue.items) { item in
                    HStack {
                        Image(systemName: clipboard.queue.pasted.contains(item.id) ? "checkmark" : item.kind.symbol).foregroundStyle(.secondary).frame(width: 18)
                            .accessibilityLabel(clipboard.queue.pasted.contains(item.id) ? "Pasted" : item.kind.rawValue)
                        ClipPreview(item: item)
                        Spacer()
                        if !settings.value.columnHeaders.isEmpty {
                            Picker("Column", selection: Binding(get: { item.column ?? -1 }, set: { value in clipboard.queue.mutate { items in if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].column = value < 0 ? nil : value } } })) {
                                Text("Auto").tag(-1)
                                ForEach(Array(settings.value.columnHeaders.enumerated()), id: \.offset) { Text($1).tag($0) }
                            }.labelsHidden().frame(width: 100)
                        }
                        if item.kind == .text || item.kind == .url || item.kind == .richText { Button { editing = item } label: { Image(systemName: "pencil") }.buttonStyle(.plain).accessibilityLabel("Edit item") }
                        Button { clipboard.queue.mutate { $0.removeAll { $0.id == item.id } } } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Delete item")
                    }
                }.onMove { from, to in clipboard.queue.mutate { $0.move(fromOffsets: from, toOffset: to) } }
            }
            .sheet(item: $editing) { item in
                EditClipSheet(text: item.text) { text in
                    clipboard.queue.mutate { items in
                        guard let i = items.firstIndex(where: { $0.id == item.id }), items[i].text != text else { return }
                        items[i].text = text; items[i].kind = .text; items[i].data = nil
                    }
                }
            }
        }
    }
}

struct ClipPreview: View {
    let item: ClipItem
    var body: some View {
        if item.kind == .image, let data = item.data, let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 80, maxHeight: 32); Text(item.text).foregroundStyle(.secondary)
        } else { Text(item.preview.prefix(300)).lineLimit(1) }
    }
}

struct EditClipSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    let save: (String) -> Void
    var body: some View {
        VStack(alignment: .leading) {
            Text("Edit Item").font(.headline)
            TextEditor(text: $text).font(.body.monospaced()).frame(width: 420, height: 200).accessibilityLabel("Item text")
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Save") { save(text); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding()
    }
}

struct QueuePanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var settings: SettingsStore
    var body: some View {
        VStack(spacing: 0) {
            QueueList()
            Divider()
            HStack {
                if clipboard.bridge != .stopped {
                    Button { clipboard.toggleBridge() } label: { Image(systemName: clipboard.bridge == .capturing ? "pause.fill" : "record.circle") }
                        .accessibilityLabel(clipboard.bridge == .capturing ? "Pause capture" : "Resume capture")
                }
                Spacer()
                Button("Copy All") { clipboard.copyCombined() }.disabled(clipboard.queue.items.isEmpty)
                Button("Paste Next") { Task { await clipboard.pasteNext() } }.disabled(clipboard.queue.next == nil)
            }.padding(10)
            if let notice = model.notice { Text(notice.text).font(.caption).foregroundStyle(.secondary).padding([.horizontal, .bottom], 10) }
        }.padding(.top, 26).tint(Color(hex: settings.value.accentHex))
    }
}

private struct ClipHistoryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clipboard: ClipboardManager
    @EnvironmentObject var settings: SettingsStore
    @State private var filter = ""
    var body: some View {
        let items = clipboard.history.filter { filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter) }
        Page(title: "Clipboard Bridge", subtitle: "Items for \(model.contextName). Collections are kept inside PaneHarbor; the macOS clipboard itself is always shared.") {
            HStack {
                Toggle("Record clipboard history", isOn: $settings.value.clipboardHistoryEnabled)
                if settings.value.clipboardHistoryEnabled { Button(clipboard.historyPaused ? "Resume" : "Pause") { clipboard.historyPaused.toggle() } }
                Spacer()
                TextField("Filter", text: $filter).frame(width: 160)
                Button("Add Current Clipboard") { clipboard.addCurrentClipboard() }
                Button("Clear") { clipboard.clearHistory() }.disabled(clipboard.history.isEmpty)
            }
            Panel {
                if items.isEmpty { Text(filter.isEmpty ? "Nothing here yet." : "No items match.").foregroundStyle(.secondary).padding(14) }
                else {
                    Rows(items) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.kind.symbol).foregroundStyle(.secondary).frame(width: 24)
                            ClipPreview(item: item); Spacer()
                            Text(item.createdAt, style: .time).foregroundStyle(.secondary).font(.callout)
                            Button("Copy") { clipboard.copy(item) }
                            Menu {
                                Button("Copy as Plain Text") { clipboard.copy(item, plain: true) }
                                Button("Add to Queue") { clipboard.queue.mutate { var copy = item; copy.id = UUID(); $0.append(copy) } }
                                Menu("Store in Slot") { ForEach(1...9, id: \.self) { n in Button("Slot \(n)") { clipboard.fillSlot(n, with: item) } } }
                                Button("Delete", role: .destructive) { clipboard.remove(item.id) }
                            } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
                        }.padding(.horizontal, 14).frame(minHeight: 44)
                    }
                }
            }
            Text("Passwords and other content marked private are never recorded, and neither are apps on the exclusion list in Settings.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SlotsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var clipboard: ClipboardManager
    var body: some View {
        Page(title: "Clipboard Bridge", subtitle: "Nine numbered places for things you paste often. Slots are cleared when PaneHarbor quits.") {
            Panel {
                ForEach(1...9, id: \.self) { number in
                    let item = clipboard.slots[number]
                    HStack(spacing: 12) {
                        Text("\(number)").font(.headline.monospacedDigit()).frame(width: 24)
                        if let item { ClipPreview(item: item) } else { Text("Empty").foregroundStyle(.tertiary) }
                        Spacer()
                        if number <= 5, let combo = model.hotkeys.active[.command(.pasteSlot(number))] { KeyLabel(text: combo.label) }
                        if let item { Button("Copy") { clipboard.copy(item) } }
                        Button("Store Clipboard") { clipboard.fillSlot(number) }
                        Button { clipboard.clearSlot(number) } label: { Image(systemName: "xmark") }.disabled(item == nil).accessibilityLabel("Clear slot \(number)")
                    }.padding(.horizontal, 14).frame(minHeight: 44)
                    if number < 9 { Divider().padding(.leading, 50) }
                }
            }
        }
    }
}
