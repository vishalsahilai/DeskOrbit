import SwiftUI

struct ParkingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var parking: ParkingManager
    @EnvironmentObject var permissions: PermissionService
    @EnvironmentObject var settings: SettingsStore
    @State private var choosing = false

    var body: some View {
        Page(title: "Window Parking", subtitle: "Parked windows are minimized and listed at the screen edge. Restoring returns each one to its earlier position.") {
            AccessibilityBanner(permissions: permissions)
            HStack {
                Button("Park Windows…") { choosing = true }.buttonStyle(.borderedProminent).disabled(!permissions.accessibility)
                Button("Restore All") { model.perform(.restoreParked) }.disabled(parking.visible.isEmpty)
                Menu("Restore into Layout") {
                    ForEach(LayoutPreset.allCases) { preset in Button { Task { await parking.restore(parking.visible.map(\.id), layout: preset) } } label: { Label(preset.title, systemImage: preset.symbol) } }
                }.fixedSize().disabled(parking.visible.isEmpty)
                Spacer()
            }.controlSize(.large)
            Panel(title: "Parked") {
                if parking.parked.isEmpty { Text("Nothing is parked.").foregroundStyle(.secondary).padding(14) }
                else {
                    List {
                        ForEach(parking.parked) { ParkedRow(item: $0) }.onMove { parking.move(from: $0, to: $1) }
                    }.frame(height: min(CGFloat(parking.parked.count) * 48 + 24, 340))
                }
            }
            Panel(title: "Edge panel") {
                Form {
                    Picker("Edge", selection: $settings.value.parkingEdge) { ForEach(ScreenEdge.allCases) { Text($0.title).tag($0) } }
                    Toggle("Open when the pointer is over it", isOn: $settings.value.parkingExpandOnHover)
                    LabeledContent("Width") { Slider(value: $settings.value.parkingWidth, in: 160...420) }
                    LabeledContent("Icon size") { Slider(value: $settings.value.parkingIconSize, in: 16...64) }
                    LabeledContent("Opacity") { Slider(value: $settings.value.parkingOpacity, in: 0.4...1) }
                    Stepper("Hide after \(settings.value.parkingHideDelay.formatted(.number.precision(.fractionLength(1)))) s", value: $settings.value.parkingHideDelay, in: 0...5, step: 0.2)
                    Toggle("Show only windows parked in the current workspace", isOn: $settings.value.parkingPerWorkspace)
                    if #available(macOS 14.0, *) {
                        Toggle("Show a preview image", isOn: Binding(get: { settings.value.parkingThumbnails }, set: { on in
                            settings.value.parkingThumbnails = on
                            if on, !permissions.screenRecording { permissions.requestScreenRecording() }
                        }))
                        if settings.value.parkingThumbnails {
                            Text(permissions.screenRecording ? "One still image is taken when you park a window. It is kept in memory only." : "Screen Recording is not allowed yet, so icons are shown instead.").font(.callout).foregroundStyle(.secondary)
                            if !permissions.screenRecording { Button("Open System Settings") { permissions.openSettings("ScreenCapture") } }
                        }
                    }
                }.padding(14)
            }
        }
        .sheet(isPresented: $choosing) { WindowSheet(title: "Park Windows", action: "Park") { _, list in Task { await parking.park(list) } } }
    }
}

private struct ParkedRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var parking: ParkingManager
    let item: ParkedWindow
    @State private var showDetails = false
    var body: some View {
        HStack {
            AppIcon(bundleID: item.ref.bundleID, size: 24)
            VStack(alignment: .leading) {
                Text(item.ref.displayTitle).lineLimit(1)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button("Restore") { Task { await parking.restore(item.id) } }.disabled(parking.unavailable.contains(item.id))
            Button { showDetails = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Options for \(item.ref.displayTitle)")
                .popover(isPresented: $showDetails) { details.padding().frame(width: 320) }
            Button { parking.forget(item.id) } label: { Image(systemName: "xmark") }.help("Remove from the list. The window stays minimized in the Dock.").accessibilityLabel("Remove \(item.ref.displayTitle) from the list")
        }.padding(.vertical, 3)
    }
    private var status: String? {
        var parts: [String] = []
        if parking.unavailable.contains(item.id) { parts.append("Not open") }
        if !item.category.isEmpty { parts.append(item.category) }
        if let date = item.returnAt { parts.append("Returns \(date.formatted(date: .omitted, time: .shortened))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Category", text: Binding(get: { item.category }, set: { v in parking.edit(item.id) { $0.category = v } }))
                if !parking.categories.isEmpty { Menu("Choose") { ForEach(parking.categories, id: \.self) { c in Button(c) { parking.edit(item.id) { $0.category = c } } } }.fixedSize() }
            }
            Menu(item.returnAt == nil ? "Return automatically…" : "Change return time") {
                ForEach([5, 15, 30, 60, 120], id: \.self) { m in Button("In \(Format.duration(Double(m) * 60))") { parking.edit(item.id) { $0.returnAt = Date().addingTimeInterval(Double(m) * 60) } } }
                if item.returnAt != nil { Divider(); Button("Don’t return automatically") { parking.edit(item.id) { $0.returnAt = nil } } }
            }
            LabeledContent("Shortcut") { ShortcutRecorder(target: .parked(item.id), combo: item.shortcut) { c in parking.edit(item.id) { $0.shortcut = c }; model.refreshHotkeys() } }
        }
    }
}

/// The collapsible strip at the screen edge.
struct ParkingStrip: View {
    @ObservedObject var state: ParkingPanelState
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var parking: ParkingManager
    @EnvironmentObject var settings: SettingsStore
    var body: some View {
        Group {
            if state.expanded { list } else {
                Button { state.toggle() } label: {
                    Capsule().fill(Color(hex: settings.value.accentHex))
                        .frame(width: state.edge.isVertical ? 5 : 56, height: state.edge.isVertical ? 56 : 5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Show \(parking.visible.count) parked windows")
            }
        }.onHover { state.setHovering($0) }
    }
    private var list: some View {
        VStack(spacing: 0) {
            HStack { Text("Parked").font(.headline); Spacer()
                Button("Restore All") { Task { await parking.restoreAll() } }.controlSize(.small)
                Button { state.toggle() } label: { Image(systemName: "chevron.\(state.edge == .left ? "left" : state.edge == .right ? "right" : state.edge == .top ? "up" : "down")") }.buttonStyle(.plain).accessibilityLabel("Collapse")
            }.padding(.horizontal, 12).frame(height: 44)
            ScrollView {
                ForEach(parking.visible) { item in
                    Button { Task { await parking.restore(item.id) } } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let image = parking.thumbnails[item.id] { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 88).clipShape(RoundedRectangle(cornerRadius: 5)) }
                            HStack { AppIcon(bundleID: item.ref.bundleID, size: settings.value.parkingIconSize); Text(item.ref.displayTitle).lineLimit(1); Spacer()
                                if let combo = item.shortcut { Text(combo.label).font(.caption).foregroundStyle(.secondary) } }
                        }.padding(.horizontal, 12).padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(parking.unavailable.contains(item.id)).opacity(parking.unavailable.contains(item.id) ? 0.45 : 1).accessibilityLabel("Restore \(item.ref.displayTitle)")
                }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))).padding(4)
    }
}
