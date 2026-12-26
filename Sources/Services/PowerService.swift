import Foundation
import IOKit.ps
import IOKit.pwr_mgt

public protocol PowerAsserting: AnyObject {
    func create(display: Bool, reason: String) -> UInt32?
    func release(_ id: UInt32)
}

public final class IOKitAssertions: PowerAsserting {
    public init() {}
    public func create(display: Bool, reason: String) -> UInt32? {
        var id: IOPMAssertionID = 0
        let type = display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        let status = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        return status == kIOReturnSuccess ? id : nil
    }
    public func release(_ id: UInt32) { IOPMAssertionRelease(id) }
}

public struct PowerStatus: Hashable {
    public var onPower: Bool
    /// Nil on Macs without a battery.
    public var percent: Int?
    public init(onPower: Bool, percent: Int?) { self.onPower = onPower; self.percent = percent }

    public static func current() -> PowerStatus {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return PowerStatus(onPower: true, percent: nil) }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let capacity = info[kIOPSCurrentCapacityKey] as? Int, let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return PowerStatus(onPower: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, percent: capacity * 100 / maximum)
        }
        return PowerStatus(onPower: true, percent: nil)
    }
}

/// The only place that creates power assertions. Each owner holds at most one of each type.
@MainActor
public final class PowerService: ObservableObject {
    @Published public private(set) var owners: Set<UUID> = []
    @Published public private(set) var status: PowerStatus
    private var held: [UUID: [UInt32]] = [:]
    private let backend: PowerAsserting
    private let readStatus: () -> PowerStatus
    private var source: CFRunLoopSource?
    var onStatusChange: (() -> Void)?

    public init(backend: PowerAsserting = IOKitAssertions(), status: @escaping () -> PowerStatus = PowerStatus.current) {
        self.backend = backend; readStatus = status; self.status = status()
    }

    public var isActive: Bool { !owners.isEmpty }

    @discardableResult
    public func hold(_ owner: UUID, display: Bool, reason: String) -> Bool {
        release(owner)
        var ids: [UInt32] = []
        if let id = backend.create(display: false, reason: reason) { ids.append(id) }
        if display, let id = backend.create(display: true, reason: reason) { ids.append(id) }
        guard !ids.isEmpty else { return false }
        held[owner] = ids; owners.insert(owner)
        return true
    }

    public func release(_ owner: UUID) {
        held.removeValue(forKey: owner)?.forEach(backend.release)
        if owners.contains(owner) { owners.remove(owner) }
    }

    public func releaseAll() { Array(held.keys).forEach(release) }

    /// Battery notifications are only delivered while something needs them.
    public func setMonitoring(_ enabled: Bool) {
        if enabled, source == nil {
            refresh()
            let context = Unmanaged.passUnretained(self).toOpaque()
            source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let service = Unmanaged<PowerService>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { service.refresh() }
            }, context)?.takeRetainedValue()
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        } else if !enabled, let current = source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), current, .defaultMode)
            source = nil
        }
    }

    func refresh() {
        let new = readStatus()
        guard new != status else { return }
        status = new
        onStatusChange?()
    }
}
