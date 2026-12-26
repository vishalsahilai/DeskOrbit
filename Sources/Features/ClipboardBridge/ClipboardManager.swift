import AppKit

/// The bridge queue with its own undo and redo.
public struct ClipQueue {
    public private(set) var items: [ClipItem] = []
    /// Items already pasted by the one-at-a-time mode.
    public private(set) var pasted = Set<UUID>()
    private var past: [[ClipItem]] = [], future: [[ClipItem]] = []

    public init() {}
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var next: ClipItem? { items.first { !pasted.contains($0.id) } }

    public mutating func mutate(_ body: (inout [ClipItem]) -> Void) {
        let old = items
        body(&items)
        guard old != items else { return }
        past.append(old); future = []
        if past.count > 50 { past.removeFirst() }
        pasted.formIntersection(items.map(\.id))
    }
    public mutating func undo() { if let last = past.popLast() { future.append(items); items = last } }
    public mutating func redo() { if let last = future.popLast() { past.append(items); items = last } }
    public mutating func markPasted(_ id: UUID) { pasted.insert(id) }
    public mutating func resetPasted() { pasted = [] }
}

@MainActor
public final class ClipboardManager: ObservableObject {
    public enum BridgeState { case stopped, capturing, paused }

    /// Internal collections keyed by workspace or session. The macOS clipboard itself stays shared.
    @Published public private(set) var collections: [String: [ClipItem]] = [:]
    @Published public private(set) var activeID = "default"
    @Published public private(set) var slots: [Int: ClipItem] = [:]
    @Published public var historyPaused = false { didSet { schedule() } }
    @Published public private(set) var bridge = BridgeState.stopped
    @Published public var source: LiveWindow?
    @Published public var destination: LiveWindow?
    @Published public var queue = ClipQueue()

    private let windows: WindowService
    private let board: PasteboardAccess
    private let paste: PasteSimulating
    private let database: Database
    private let settings: SettingsStore
    private let frontmost: () -> (pid: Int32, bundleID: String?)?
    private var vault: ClipVault?
    private var timer: Timer?
    private var expiryTimer: Timer?
    private var lastCount = 0
    private var lastChange = Date()
    private var running = false
    var onMessage: ((String) -> Void)?

    public init(windows: WindowService, board: PasteboardAccess, paste: PasteSimulating, database: Database, settings: SettingsStore,
                frontmost: @escaping () -> (pid: Int32, bundleID: String?)? = {
                    NSWorkspace.shared.frontmostApplication.map { ($0.processIdentifier, $0.bundleIdentifier) }
                }) {
        self.windows = windows; self.board = board; self.paste = paste
        self.database = database; self.settings = settings; self.frontmost = frontmost
    }

    // MARK: Lifecycle

    public func start() {
        guard !running else { return }
        running = true
        lastCount = board.changeCount
        if settings.value.clipboardPersist { openVault(); loadSaved() }
        schedule()
    }

    public func stop() {
        running = false
        bridge = .stopped
        timer?.invalidate(); timer = nil
        expiryTimer?.invalidate(); expiryTimer = nil
    }

    public func settingsChanged(from old: AppSettings) {
        guard running else { return }
        let new = settings.value
        if new.clipboardPersist != old.clipboardPersist {
            if new.clipboardPersist {
                openVault()
                for (collection, items) in collections { items.forEach { persist($0, in: collection) } }
            } else {
                database.deleteAllClips(); vault = nil; ClipVault.deleteKey()
            }
        }
        prune()
        schedule()
    }

    private func openVault() {
        do { vault = try ClipVault.keychain() } catch {
            vault = nil
            onMessage?("Clipboard history will not be saved. \(error.localizedDescription)")
        }
    }

    private func loadSaved() {
        guard let vault else { return }
        for row in database.loadClips() {
            if let item = try? vault.open(row.sealed) { collections[row.collection, default: []].append(item) }
        }
        prune()
    }

    private var wantsPolling: Bool {
        running && (bridge == .capturing || (settings.value.clipboardHistoryEnabled && !historyPaused))
    }
    public var isPolling: Bool { timer != nil }

    /// macOS has no clipboard-change notification, so the change counter is read at an adaptive pace.
    private func schedule() {
        timer?.invalidate(); timer = nil
        guard wantsPolling else { return }
        let idle = Date().timeIntervalSince(lastChange)
        let interval = bridge == .capturing ? 0.35 : idle > 300 ? 2.0 : idle > 60 ? 1.2 : 0.7
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.poll(); self.schedule() }
            }
        }
        next.tolerance = interval * 0.3
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func poll() async {
        let count = board.changeCount
        guard count != lastCount else { return }
        lastCount = count
        lastChange = Date()
        let front = frontmost()
        let rules = ClipboardRules(excludedBundleIDs: Set(settings.value.excludedApps))
        guard rules.allows(types: board.types, frontmostBundleID: front?.bundleID, secureInput: paste.secureInput) else { return }
        let bridging = await isFromBridgeSource(front?.pid)
        guard bridging || (settings.value.clipboardHistoryEnabled && !historyPaused), var item = board.read() else { return }
        item.sourceApp = front?.bundleID
        if bridging { queue.mutate { $0.append(item) } }
        if settings.value.clipboardHistoryEnabled, !historyPaused { add(item) }
    }

    /// macOS does not report which app copied something, so the frontmost window is checked instead.
    private func isFromBridgeSource(_ pid: Int32?) async -> Bool {
        guard bridge == .capturing, let source, pid == source.id.pid else { return false }
        guard let focused = await windows.system.focusedWindow() else { return true }
        return focused.id == source.id
    }

    // MARK: Collections

    public var history: [ClipItem] { Array((collections[activeID] ?? []).reversed()) }

    public func setActive(_ id: String) { if activeID != id { activeID = id } }

    public func add(_ item: ClipItem) {
        var list = collections[activeID] ?? []
        if let same = list.firstIndex(where: { $0.hasSameContent(as: item) }) {
            database.deleteClips(ids: [list[same].id.uuidString])
            list.remove(at: same)
        }
        list.append(item)
        collections[activeID] = list
        persist(item, in: activeID)
        prune()
    }

    public func addCurrentClipboard() {
        let rules = ClipboardRules(excludedBundleIDs: [])
        guard rules.allows(types: board.types.subtracting([ClipboardRules.ownType]), frontmostBundleID: nil, secureInput: false) else {
            onMessage?("The clipboard is marked as private, so it was not added."); return
        }
        guard let item = board.read() else { onMessage?("The clipboard has nothing that can be added."); return }
        add(item)
    }

    public func remove(_ id: UUID) {
        collections[activeID]?.removeAll { $0.id == id }
        database.deleteClips(ids: [id.uuidString])
    }

    public func clearHistory(all: Bool = false) {
        if all { collections = [:]; database.deleteAllClips(); return }
        database.deleteClips(ids: (collections[activeID] ?? []).map(\.id.uuidString))
        collections[activeID] = nil
    }

    public func dropCollection(_ id: String) {
        database.deleteClips(ids: (collections[id] ?? []).map(\.id.uuidString))
        collections[id] = nil
    }

    private func persist(_ item: ClipItem, in collection: String) {
        guard settings.value.clipboardPersist, let vault, let sealed = try? vault.seal(item) else { return }
        database.saveClip(id: item.id.uuidString, collection: collection, created: item.createdAt, sealed: sealed)
    }

    /// Enforces the item limit and expiry for every collection.
    func prune(now: Date = Date()) {
        let limit = settings.value.clipboardMaxItems, minutes = settings.value.clipboardExpiryMinutes
        var removed: [String] = [], result: [String: [ClipItem]] = [:]
        for (id, items) in collections {
            let fresh = minutes > 0 ? items.filter { now.timeIntervalSince($0.createdAt) < Double(minutes) * 60 } : items
            let kept = Array(fresh.suffix(limit))
            let keptIDs = Set(kept.map(\.id))
            removed += items.filter { !keptIDs.contains($0.id) }.map(\.id.uuidString)
            if !kept.isEmpty { result[id] = kept }
        }
        if !removed.isEmpty { database.deleteClips(ids: removed) }
        if result != collections { collections = result }
        expiryTimer?.invalidate(); expiryTimer = nil
        guard running, minutes > 0, let oldest = result.values.flatMap({ $0 }).map(\.createdAt).min() else { return }
        let delay = max(1, oldest.addingTimeInterval(Double(minutes) * 60).timeIntervalSince(now))
        expiryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
    }

    // MARK: Copying

    public func copy(_ item: ClipItem, plain: Bool = false) {
        board.write([item], keepFormatting: !plain)
        lastCount = board.changeCount
    }

    // MARK: Slots

    public func fillSlot(_ number: Int, with item: ClipItem? = nil) {
        guard let item = item ?? board.read() else { onMessage?("The clipboard has nothing that can be stored."); return }
        slots[number] = item
    }
    public func clearSlot(_ number: Int) { slots[number] = nil }

    /// Pastes a slot into whichever window is in front when the shortcut is pressed.
    public func pasteSlot(_ number: Int) async {
        guard let item = slots[number] else { onMessage?("Clipboard slot \(number) is empty."); return }
        let target = await windows.system.focusedWindow()
        await deliver([item], keepFormatting: true, to: target)
    }

    // MARK: Bridge

    public func startBridge() {
        guard running else { return }
        guard source != nil else { onMessage?("Choose a source window first."); return }
        guard source?.id != destination?.id else { onMessage?("Choose two different windows."); return }
        lastCount = board.changeCount
        bridge = .capturing
        schedule()
    }
    public func pauseBridge() { if bridge == .capturing { bridge = .paused; schedule() } }
    public func resumeBridge() { if bridge == .paused { lastCount = board.changeCount; bridge = .capturing; schedule() } }
    public func stopBridge() { bridge = .stopped; schedule() }
    public func toggleBridge() {
        switch bridge {
        case .capturing: pauseBridge()
        case .paused: resumeBridge()
        case .stopped: startBridge()
        }
    }
    public func swapWindows() { (source, destination) = (destination, source) }

    /// The whole queue in the selected transfer mode.
    public var combined: String { combined(settings.value.transferMode) }
    public func combined(_ mode: TransferMode) -> String {
        let s = settings.value
        return ClipFormatter.combine(queue.items.filter { $0.kind != .image }, mode: mode, headers: s.columnHeaders,
                                     includeHeaders: s.includeHeaders, columnsPerRow: s.columnsPerRow, delimiter: s.customDelimiter)
    }

    private var output: (items: [ClipItem], formatted: Bool) {
        let mode = settings.value.transferMode
        if mode == .formatted { return (queue.items, true) }
        return ([ClipItem(kind: .text, text: combined(mode))], false)
    }

    public func copyCombined() {
        guard !queue.items.isEmpty else { return }
        board.write(output.items, keepFormatting: output.formatted)
        lastCount = board.changeCount
        onMessage?("Copied. Paste it where you need it.")
    }

    public func copyFileReferences() {
        let files = queue.items.filter { $0.kind == .files }
        guard !files.isEmpty else { onMessage?("The queue has no files."); return }
        board.write(files, keepFormatting: false)
        lastCount = board.changeCount
    }

    public func pasteNext() async {
        guard let item = queue.next else { onMessage?(queue.items.isEmpty ? "The queue is empty." : "Every item has been pasted."); return }
        if await deliver([item], keepFormatting: settings.value.transferMode == .formatted, to: destination, activate: true) { queue.markPasted(item.id) }
    }

    public func pasteAll() async {
        guard !queue.items.isEmpty else { return }
        if settings.value.transferMode == .oneAtATime { await pasteNext(); return }
        await deliver(output.items, keepFormatting: output.formatted, to: destination, activate: true)
    }

    /// Copies the items, then pastes only after confirming that the right window is in front.
    @discardableResult
    private func deliver(_ items: [ClipItem], keepFormatting: Bool, to target: LiveWindow?, activate: Bool = false) async -> Bool {
        board.write(items, keepFormatting: keepFormatting)
        lastCount = board.changeCount
        guard windows.system.isTrusted else {
            onMessage?("Copied. Press Command-V in the destination, or allow Accessibility to paste from here."); return false
        }
        var front = await windows.system.focusedWindow()
        if activate, let target, front?.id != target.id {
            try? await windows.system.focus(target.id)
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                front = await windows.system.focusedWindow()
                if front?.id == target.id { break }
            }
        }
        let text = items.map(\.text).joined(separator: "\n")
        switch BridgeDestinationCheck.validate(text: text, destination: target, frontmost: front, secureInput: paste.secureInput) {
        case .blocked(let reason):
            onMessage?(reason + " The content is on the clipboard.")
            return false
        case .ok:
            guard await paste.pressPaste() else { onMessage?("Copied. Press Command-V to paste."); return false }
            return true
        }
    }

    func reset() { stop(); collections = [:]; slots = [:]; queue = ClipQueue(); activeID = "default"; ClipVault.deleteKey(); vault = nil }
}
