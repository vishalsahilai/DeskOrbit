import AppKit
import ApplicationServices

/// Controls windows through the public Accessibility API. Calls run on this actor, off the main thread.
public actor AXWindowSystem: WindowSystem {
    private struct Key: Hashable {
        let element: AXUIElement
        static func == (a: Key, b: Key) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private var ids: [Key: WindowID] = [:]
    private var elements: [WindowID: AXUIElement] = [:]
    private var nextSerial = 1
    private var observers: [Int32: WindowObserver] = [:]
    private let displays: @Sendable () async -> [DisplayInfo]

    public init(displays: @escaping @Sendable () async -> [DisplayInfo]) {
        self.displays = displays
        // A hung app must not block window operations for the default six seconds.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.8)
    }

    public nonisolated var isTrusted: Bool { AXIsProcessTrusted() }

    public func windows() async -> [LiveWindow] {
        guard isTrusted else { return [] }
        let screens = await displays()
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid()
        }
        var result: [LiveWindow] = []
        for app in apps {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            let list: [AXUIElement] = attribute(element, kAXWindowsAttribute) ?? []
            result += list.compactMap { describe($0, app: app, displays: screens) }
        }
        let live = Set(result.map(\.id))
        for (id, element) in elements where !live.contains(id) && !exists(element) { forget(id) }
        return frontToBack(result)
    }

    /// Orders windows as they are stacked on screen. Windows that are not visible come last.
    private func frontToBack(_ list: [LiveWindow]) -> [LiveWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return list }
        let stack = info.compactMap { entry -> (Int32, CGRect)? in
            guard entry[kCGWindowLayer as String] as? Int == 0, let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (pid, rect)
        }
        func rank(_ window: LiveWindow) -> Int {
            if window.ref.minimized || window.ref.hidden { return .max }
            return stack.firstIndex { $0.0 == window.id.pid && Geometry.approximatelyEqual($0.1, window.ref.frame) } ?? .max - 1
        }
        return list.map { ($0, rank($0)) }.enumerated()
            .sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
    }

    public func window(_ id: WindowID) async -> LiveWindow? {
        guard isTrusted, let element = elements[id], let app = NSRunningApplication(processIdentifier: id.pid) else { return nil }
        return describe(element, app: app, displays: await displays())
    }

    public func focusedWindow() async -> LiveWindow? {
        guard isTrusted, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let window: AXUIElement = attribute(element, kAXFocusedWindowAttribute) ?? attribute(element, kAXMainWindowAttribute) else { return nil }
        return describe(window, app: app, displays: await displays())
    }

    public func setFrame(_ frame: CGRect, of id: WindowID) async throws -> CGRect {
        let element = try element(id)
        guard let current = self.frame(element) else { throw WindowError.windowGone }
        guard settable(element, kAXPositionAttribute) else { throw WindowError.notMovable }
        let resizable = settable(element, kAXSizeAttribute)
        // Some apps limit size to the current display, so size is set before and after moving.
        if resizable, current.size != frame.size { set(element, kAXSizeAttribute, size: frame.size) }
        if current.origin != frame.origin { set(element, kAXPositionAttribute, point: frame.origin) }
        if resizable, let now = self.frame(element), now.size != frame.size { set(element, kAXSizeAttribute, size: frame.size) }
        if let now = self.frame(element), abs(now.minX - frame.minX) > 1 || abs(now.minY - frame.minY) > 1 {
            set(element, kAXPositionAttribute, point: frame.origin)
        }
        return self.frame(element) ?? frame
    }

    public func setMinimized(_ minimized: Bool, of id: WindowID) async throws {
        let element = try element(id)
        guard settable(element, kAXMinimizedAttribute) else { throw WindowError.notMinimizable }
        let status = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, minimized as CFBoolean)
        guard status == .success else { throw status == .invalidUIElement ? WindowError.windowGone : .notMinimizable }
        // The animation finishes asynchronously, so later reads need the new state to be visible.
        for _ in 0..<20 {
            if (attribute(element, kAXMinimizedAttribute) as Bool?) == minimized { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    public func focus(_ id: WindowID) async throws {
        let element = try element(id)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        let application = AXUIElementCreateApplication(id.pid)
        AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: id.pid)?.activate(options: [])
    }

    public func setAppHidden(_ hidden: Bool, pid: Int32) async {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        if hidden { app.hide() } else { app.unhide() }
    }

    public func observe(pids: Set<Int32>, handler: @escaping @MainActor (WindowEvent) -> Void) async {
        for (pid, observer) in observers where !pids.contains(pid) {
            observer.stop(); observers[pid] = nil
        }
        guard isTrusted else { return }
        for pid in pids where observers[pid] == nil {
            let observer = WindowObserver(pid: pid) { [weak self] notification, element in
                Task { await self?.deliver(notification, element, pid: pid, handler: handler) }
            }
            if let observer { observers[pid] = observer }
        }
        for (pid, observer) in observers {
            let list: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
            list.forEach { _ = identify($0, pid: pid); observer.watchWindow($0) }
        }
    }

    private func deliver(_ notification: String, _ element: AXUIElement, pid: Int32, handler: @escaping @MainActor (WindowEvent) -> Void) async {
        let event: WindowEvent
        switch notification {
        case kAXWindowCreatedNotification:
            observers[pid]?.watchWindow(element)
            event = .created(pid)
        case kAXUIElementDestroyedNotification:
            guard let id = ids[Key(element: element)] else { return }
            forget(id)
            event = .closed(id)
        case kAXWindowMovedNotification: event = .moved(identify(element, pid: pid))
        case kAXWindowResizedNotification: event = .resized(identify(element, pid: pid))
        case kAXWindowMiniaturizedNotification: event = .minimized(identify(element, pid: pid))
        case kAXWindowDeminiaturizedNotification: event = .restored(identify(element, pid: pid))
        default: return
        }
        await handler(event)
    }

    // MARK: Accessibility helpers

    private func element(_ id: WindowID) throws -> AXUIElement {
        guard isTrusted else { throw WindowError.notTrusted }
        guard let element = elements[id], exists(element) else { throw WindowError.windowGone }
        return element
    }

    private func identify(_ element: AXUIElement, pid: Int32) -> WindowID {
        let key = Key(element: element)
        if let id = ids[key] { return id }
        let id = WindowID(pid: pid, serial: nextSerial)
        nextSerial += 1
        ids[key] = id; elements[id] = element
        return id
    }

    private func forget(_ id: WindowID) {
        if let element = elements.removeValue(forKey: id) { ids[Key(element: element)] = nil }
    }

    private func exists(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        return status != .invalidUIElement
    }

    private func describe(_ element: AXUIElement, app: NSRunningApplication, displays: [DisplayInfo]) -> LiveWindow? {
        guard let role: String = attribute(element, kAXRoleAttribute), role == kAXWindowRole, let frame = frame(element) else { return nil }
        let subrole: String? = attribute(element, kAXSubroleAttribute)
        let minimized: Bool = attribute(element, kAXMinimizedAttribute) ?? false
        // Minimized windows may report a dialog subrole; real sheets and palettes are skipped.
        guard subrole == kAXStandardWindowSubrole || minimized, frame.width > 40, frame.height > 40 else { return nil }
        let ref = WindowRef(bundleID: app.bundleIdentifier ?? app.executableURL?.lastPathComponent ?? "unknown",
                            appName: app.localizedName ?? "App", title: attribute(element, kAXTitleAttribute) ?? "",
                            documentURL: attribute(element, kAXDocumentAttribute),
                            axIdentifier: attribute(element, kAXIdentifierAttribute), frame: frame,
                            display: Geometry.display(for: frame, in: displays), minimized: minimized, hidden: app.isHidden)
        return LiveWindow(id: identify(element, pid: app.processIdentifier), ref: ref,
                          canMove: settable(element, kAXPositionAttribute), canResize: settable(element, kAXSizeAttribute),
                          canMinimize: settable(element, kAXMinimizedAttribute))
    }

    private func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self {
            return CFGetTypeID(value) == AXUIElementGetTypeID() ? (value as! T) : nil
        }
        return value as? T
    }

    private func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef, CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(positionRef as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private func set(_ element: AXUIElement, _ name: String, point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(element, name as CFString, value) }
    }

    private func set(_ element: AXUIElement, _ name: String, size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(element, name as CFString, value) }
    }
}

/// Owns one AXObserver. Callbacks arrive on the main run loop.
private final class WindowObserver: @unchecked Sendable {
    private var observer: AXObserver?
    private let callback: (String, AXUIElement) -> Void
    private static let windowNotifications = [
        kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification,
    ]

    init?(pid: Int32, callback: @escaping (String, AXUIElement) -> Void) {
        self.callback = callback
        let status = AXObserverCreate(pid, { _, element, notification, context in
            guard let context else { return }
            Unmanaged<WindowObserver>.fromOpaque(context).takeUnretainedValue().callback(notification as String, element)
        }, &observer)
        guard status == .success, let observer else { return nil }
        AXObserverAddNotification(observer, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString, context)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    func watchWindow(_ element: AXUIElement) {
        guard let observer else { return }
        for name in Self.windowNotifications { AXObserverAddNotification(observer, element, name as CFString, context) }
    }

    func stop() {
        guard let observer else { return }
        self.observer = nil
        let source = AXObserverGetRunLoopSource(observer)
        // Removing on the main thread guarantees no callback is running; `self` stays alive until then.
        DispatchQueue.main.async { [self] in
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            withExtendedLifetime((self, observer)) {}
        }
    }
}
