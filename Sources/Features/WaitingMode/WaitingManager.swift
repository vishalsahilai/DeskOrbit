import AppKit

/// Watches one condition and reports once. All callbacks arrive on the main queue.
@MainActor
final class WaitMonitor {
    enum Result { case completed(String), failed(String) }
    private struct Stamp: Equatable { var size: Int64; var modified: Date }

    static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "tmp"]

    private let target: WaitTarget
    private let report: (Result) -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var fileSource: DispatchSourceFileSystemObject?
    private var watchedPath: String?
    private var process: DispatchSourceProcess?
    private var timer: Timer?
    private var stamp: Stamp?
    private var baseline = Set<String>()
    private var finished = false

    init(_ target: WaitTarget, report: @escaping (Result) -> Void) { self.target = target; self.report = report }

    func start() {
        switch target {
        case .manual: break
        case .duration(let seconds):
            arm(seconds) { [weak self] in self?.finish(.completed("The timer ended after \(Format.duration(seconds)).")) }
        case .app(let identity): watch(identity, "\(identity.name) quit.")
        case .process(let identity): watch(identity, "\(identity.name) (PID \(identity.pid)) exited.")
        case .fileAppears(let path), .fileReachesSize(let path, _):
            guard watchFolder((path as NSString).deletingLastPathComponent) else { return }
            check()
        case .fileStable(let path, _):
            guard read(path) != nil else { finish(.failed("The file does not exist.")); return }
            guard watchFolder((path as NSString).deletingLastPathComponent) else { return }
            check()
        case .download(let folder, _):
            baseline = Set((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            _ = watchFolder(folder)
        }
    }

    func cancel() {
        finished = true
        process?.cancel(); process = nil
        sources.forEach { $0.cancel() }; sources = []
        fileSource?.cancel(); fileSource = nil
        timer?.invalidate(); timer = nil
    }

    private func finish(_ result: Result) {
        guard !finished else { return }
        cancel()
        report(result)
    }

    private func watch(_ identity: ProcessIdentity, _ message: String) {
        let source = DispatchSource.makeProcessSource(identifier: identity.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.finish(.completed(message)) } }
        source.resume()
        process = source
        // Checked after the source is active so that an exit in between is not missed. The start time detects a reused PID.
        if !ProcessService.isAlive(identity) { finish(.completed("\(identity.name) had already exited.")) }
    }

    // MARK: Files

    private func watchFolder(_ folder: String) -> Bool {
        guard let source = makeSource(folder) else { finish(.failed("The folder could not be watched.")); return false }
        sources.append(source)
        return true
    }

    private func makeSource(_ path: String) -> DispatchSourceFileSystemObject? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    /// Follows the file itself. A replaced file has a new identity, so the source is renewed after each event.
    private func watchFile(_ path: String) {
        fileSource?.cancel()
        fileSource = makeSource(path)
        watchedPath = path
    }

    private func read(_ path: String) -> Stamp? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return Stamp(size: (info[.size] as? NSNumber)?.int64Value ?? 0, modified: info[.modificationDate] as? Date ?? .distantPast)
    }

    private func changed() {
        if let path = watchedPath, let source = fileSource, source.data.contains(.delete) || source.data.contains(.rename) { watchFile(path) }
        check()
    }

    private func check() {
        guard !finished else { return }
        switch target {
        case .fileAppears(let path):
            if read(path) != nil { finish(.completed("\((path as NSString).lastPathComponent) appeared.")) }
        case .fileReachesSize(let path, let bytes):
            guard let now = read(path) else { return }
            if now.size >= bytes {
                finish(.completed("The file reached \(ByteCountFormatter.string(fromByteCount: now.size, countStyle: .file))."))
            } else if fileSource == nil { watchFile(path); check() }
        case .fileStable(let path, let seconds):
            guard let now = read(path) else { finish(.failed("The file was moved or deleted.")); return }
            if fileSource == nil { watchFile(path) }
            guard now != stamp || timer == nil else { return }
            stamp = now
            arm(seconds) { [weak self] in self?.settled(path, seconds) }
        case .download(let folder, let seconds): checkDownloads(folder, seconds)
        default: break
        }
    }

    private func settled(_ path: String, _ seconds: Double) {
        timer = nil
        if read(path) == stamp, stamp != nil {
            finish(.completed("\((path as NSString).lastPathComponent) did not change for \(Format.duration(seconds))."))
        } else { check() }
    }

    private func checkDownloads(_ folder: String, _ seconds: Double) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !baseline.contains($0) && !$0.hasPrefix(".") }
        let ready = names.filter { !Self.partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        guard let name = ready.sorted().first else { timer?.invalidate(); timer = nil; stamp = nil; return }
        // Browsers keep a partial file next to the final name until the transfer ends.
        if names.contains(where: { $0 != name && $0.hasPrefix(name) }) { return }
        let path = (folder as NSString).appendingPathComponent(name)
        if watchedPath != path { watchFile(path) }
        let now = read(path)
        guard now != stamp || timer == nil else { return }
        stamp = now
        arm(seconds) { [weak self] in self?.settled(path, seconds) }
    }

    private func arm(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        let next = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}

@MainActor
public final class WaitingManager: ObservableObject {
    @Published public private(set) var sessions: [WaitSession] = []
    /// Sessions whose keep-awake is off because of a battery rule.
    @Published public private(set) var batteryPaused = Set<UUID>()
    public let power: PowerService
    private var monitors: [UUID: WaitMonitor] = [:]
    private var limits: [UUID: Timer] = [:]
    private var running = false
    private let notifier: Notifying
    /// Runs the optional window and workspace steps after a session ends.
    var onCompleted: ((WaitSession) -> Void)?

    public init(power: PowerService, notifier: Notifying) {
        self.power = power; self.notifier = notifier
        power.onStatusChange = { [weak self] in self?.updateAssertions() }
    }

    public var active: [WaitSession] { sessions.filter { $0.state == .waiting } }

    public func start() { running = true }
    public func stop() { running = false; stopAll() }

    @discardableResult
    public func begin(_ session: WaitSession) -> Bool {
        guard running else { return false }
        sessions.insert(session, at: 0)
        let id = session.id
        if let maximum = session.options.maximumDuration {
            limits[session.id] = Timer.scheduledTimer(withTimeInterval: maximum, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.end(id, .cancelled, "Stopped at the \(Format.duration(maximum)) limit. The condition was not observed.")
                }
            }
        }
        updateAssertions()
        let monitor = WaitMonitor(session.target) { [weak self] result in
            switch result {
            case .completed(let text): self?.end(session.id, .completed, text)
            case .failed(let text): self?.end(session.id, .failed, text)
            }
        }
        monitors[session.id] = monitor
        monitor.start()
        return true
    }

    public func markComplete(_ id: UUID) { end(id, .completed, "Marked complete by you.") }
    public func cancel(_ id: UUID) { end(id, .cancelled, "Cancelled.") }
    public func stopAll() { active.forEach { cancel($0.id) }; power.releaseAll() }
    public func clearFinished() { sessions.removeAll { $0.state != .waiting } }

    public func setOverride(_ id: UUID, _ value: Bool) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].options.overrideBattery = value
        updateAssertions()
    }

    private func end(_ id: UUID, _ state: WaitSession.State, _ outcome: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].state == .waiting else { return }
        power.release(id)
        monitors.removeValue(forKey: id)?.cancel()
        limits.removeValue(forKey: id)?.invalidate()
        sessions[index].state = state
        sessions[index].outcome = outcome
        sessions[index].endedAt = Date()
        let session = sessions[index]
        let finished = sessions.filter { $0.state != .waiting }
        if finished.count > 20 { let old = Set(finished.dropFirst(20).map(\.id)); sessions.removeAll { old.contains($0.id) } }
        updateAssertions()
        guard state != .cancelled || outcome != "Cancelled." else { return }
        if session.options.notify { notifier.post(title: session.name, body: outcome, sound: session.options.playSound) }
        else if session.options.playSound { NSSound(named: "Glass")?.play() }
        onCompleted?(session)
    }

    public static func allowsAwake(_ options: WaitOptions, _ status: PowerStatus) -> Bool {
        guard options.preventIdleSleep || options.preventDisplaySleep else { return false }
        if options.overrideBattery || status.onPower { return true }
        if options.onlyOnPower { return false }
        if let minimum = options.minimumBattery, let percent = status.percent, percent < minimum { return false }
        return true
    }

    private func updateAssertions() {
        let wanting = active.filter { $0.options.preventIdleSleep || $0.options.preventDisplaySleep }
        power.setMonitoring(!wanting.isEmpty)
        var paused = Set<UUID>()
        for session in wanting {
            if Self.allowsAwake(session.options, power.status) {
                if !power.owners.contains(session.id) {
                    power.hold(session.id, display: session.options.preventDisplaySleep, reason: "PaneHarbor waiting session")
                }
            } else {
                power.release(session.id); paused.insert(session.id)
            }
        }
        if paused != batteryPaused { batteryPaused = paused }
    }
}
