import AppKit
import Combine
import SwiftUI

/// Shows the parking strip and the floating clipboard queue without taking focus from the current app.
@MainActor
final class PanelController {
    private let model: AppModel
    private var parking: NSPanel?
    private var queue: NSPanel?
    private var cancellables = Set<AnyCancellable>()
    private var expanded = false
    private var collapseTask: Task<Void, Never>?
    private let state = ParkingPanelState()

    init(model: AppModel) {
        self.model = model
        state.setHovering = { [weak self] in self?.hover($0) }
        state.toggle = { [weak self] in guard let self else { return }; self.setExpanded(!self.expanded) }
        // Published values change after this fires, so the update waits for the next run loop pass.
        Publishers.Merge4(model.parking.objectWillChange.map { _ in () }, model.settings.objectWillChange.map { _ in () },
                          model.objectWillChange.map { _ in () },
                          NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] in self?.update() }.store(in: &cancellables)
    }

    private func makePanel(_ content: some View, title: String, resizable: Bool) -> NSPanel {
        var style: NSWindow.StyleMask = [.nonactivatingPanel, .fullSizeContentView]
        if resizable { style.formUnion([.titled, .closable, .resizable, .utilityWindow]) } else { style.insert(.borderless) }
        let panel = NSPanel(contentRect: .zero, styleMask: style, backing: .buffered, defer: true)
        panel.title = title
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if !resizable { panel.isOpaque = false; panel.backgroundColor = .clear }
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func update() { updateParking(); updateQueue() }

    // MARK: Parking strip

    private func updateParking() {
        guard model.isEnabled(.parking), !model.parking.visible.isEmpty, let screen = NSScreen.main ?? NSScreen.screens.first else {
            parking?.orderOut(nil); expanded = false; state.expanded = false
            return
        }
        if parking == nil {
            parking = makePanel(ParkingStrip(state: state).environmentObject(model).environmentObject(model.parking).environmentObject(model.settings),
                                title: "Parked windows", resizable: false)
        }
        let settings = model.settings.value
        let edge = (model.workspaces.current?.parkingEdge).flatMap { model.isEnabled(.workspaces) ? $0 : nil } ?? settings.parkingEdge
        state.edge = edge
        let frame = Self.frame(edge: edge, expanded: expanded, count: model.parking.visible.count, width: settings.parkingWidth,
                               icon: settings.parkingIconSize, thumbnails: settings.parkingThumbnails, in: screen.visibleFrame)
        parking?.alphaValue = settings.parkingOpacity
        if parking?.frame != frame { parking?.setFrame(frame, display: true, animate: false) }
        parking?.orderFrontRegardless()
    }

    /// Always inside the visible frame, so the strip never covers the menu bar or Dock.
    static func frame(edge: ScreenEdge, expanded: Bool, count: Int, width: Double, icon: Double, thumbnails: Bool, in area: CGRect) -> CGRect {
        let row = max(icon + 16, 40) + (thumbnails ? 96 : 0)
        let height = min(area.height - 40, CGFloat(count) * row + 52)
        let size: CGSize
        if expanded { size = CGSize(width: min(CGFloat(width), area.width), height: height) }
        else { size = edge.isVertical ? CGSize(width: 14, height: 96) : CGSize(width: 96, height: 14) }
        switch edge {
        case .left: return CGRect(x: area.minX, y: area.midY - size.height / 2, width: size.width, height: size.height)
        case .right: return CGRect(x: area.maxX - size.width, y: area.midY - size.height / 2, width: size.width, height: size.height)
        case .top: return CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height, width: size.width, height: size.height)
        case .bottom: return CGRect(x: area.midX - size.width / 2, y: area.minY, width: size.width, height: size.height)
        }
    }

    private func hover(_ inside: Bool) {
        collapseTask?.cancel()
        if inside {
            if model.settings.value.parkingExpandOnHover { setExpanded(true) }
        } else if expanded {
            let delay = model.settings.value.parkingHideDelay
            collapseTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if !Task.isCancelled { self?.setExpanded(false) }
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value
        state.expanded = value
        updateParking()
    }

    // MARK: Clipboard queue

    private func updateQueue() {
        guard model.isQueueVisible, model.isEnabled(.clipboard) else { queue?.orderOut(nil); return }
        if queue == nil {
            let panel = makePanel(QueuePanel().environmentObject(model).environmentObject(model.clipboard).environmentObject(model.settings),
                                  title: "Clipboard Queue", resizable: true)
            panel.setContentSize(NSSize(width: 300, height: 380))
            panel.minSize = NSSize(width: 260, height: 240)
            if let area = NSScreen.main?.visibleFrame { panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - 330, y: area.maxY - 30)) }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { if model?.isQueueVisible == true { model?.isQueueVisible = false } }
            }
            queue = panel
        }
        if queue?.isVisible == false { queue?.orderFrontRegardless() }
    }
}

@MainActor
final class ParkingPanelState: ObservableObject {
    @Published var expanded = false
    @Published var edge = ScreenEdge.right
    var setHovering: (Bool) -> Void = { _ in }
    var toggle: () -> Void = {}
}
