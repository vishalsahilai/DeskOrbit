import AppKit
import Carbon.HIToolbox

public protocol HotkeyRegistering: AnyObject {
    /// Returns false when another app or macOS already owns the combination.
    func register(id: UInt32, combo: KeyCombo) -> Bool
    func unregister(id: UInt32)
    var onPress: ((UInt32) -> Void)? { get set }
}

/// Registers global shortcuts with the public Carbon hot key API. It never observes other keystrokes.
public final class CarbonHotkeys: HotkeyRegistering {
    public var onPress: ((UInt32) -> Void)?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private let signature: OSType = 0x50484252

    public init() {}

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let context else { return noErr }
            Unmanaged<CarbonHotkeys>.fromOpaque(context).takeUnretainedValue().onPress?(id.id)
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    public func register(id: UInt32, combo: KeyCombo) -> Bool {
        installHandler()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, EventHotKeyID(signature: signature, id: id),
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        return true
    }

    public func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    }

    /// Shortcuts currently enabled in System Settings › Keyboard.
    public static func systemCombos() -> Set<KeyCombo> {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr, let list = array?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(list.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true, let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let mods = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return KeyCombo(keyCode: code, modifiers: mods)
        })
    }
}

public enum ShortcutTarget: Hashable {
    case command(AppCommand), workspace(UUID), recipe(UUID), parked(UUID)
}

@MainActor
public final class HotkeyCenter: ObservableObject {
    /// Shortcuts that could not be registered, with the reason.
    @Published public private(set) var problems: [ShortcutTarget: String] = [:]
    @Published public private(set) var active: [ShortcutTarget: KeyCombo] = [:]
    private var registered: [UInt32: ShortcutTarget] = [:]
    private var nextID: UInt32 = 1
    private let backend: HotkeyRegistering
    private let systemCombos: () -> Set<KeyCombo>
    var onTrigger: ((ShortcutTarget) -> Void)?

    public init(backend: HotkeyRegistering, systemCombos: @escaping () -> Set<KeyCombo>) {
        self.backend = backend
        self.systemCombos = systemCombos
        backend.onPress = { [weak self] id in
            MainActor.assumeIsolated {
                if let target = self?.registered[id] { self?.onTrigger?(target) }
            }
        }
    }

    /// Replaces all registrations. Earlier targets win when two use the same keys.
    public func apply(_ wanted: [(ShortcutTarget, KeyCombo)]) {
        var map: [ShortcutTarget: KeyCombo] = [:], issues: [ShortcutTarget: String] = [:], used = Set<KeyCombo>()
        let system = systemCombos()
        for (target, combo) in wanted {
            if used.contains(combo) { issues[target] = "Already used by another PaneHarbor shortcut"; continue }
            if system.contains(combo) { issues[target] = "Used by macOS"; continue }
            if !combo.isAcceptable { issues[target] = "Add Control, or Command and Option"; continue }
            used.insert(combo); map[target] = combo
        }
        for (id, target) in registered where map[target] != active[target] {
            backend.unregister(id: id); registered[id] = nil; active[target] = nil
        }
        for (target, combo) in map where active[target] == nil {
            let id = nextID; nextID += 1
            if backend.register(id: id, combo: combo) {
                registered[id] = target; active[target] = combo
            } else {
                issues[target] = "Used by another application"
            }
        }
        if issues != problems { problems = issues }
    }

    public func conflict(for combo: KeyCombo, excluding target: ShortcutTarget) -> String? {
        if !combo.isAcceptable { return "Add Control, or Command and Option." }
        if active.contains(where: { $0.value == combo && $0.key != target }) { return "Already used by another PaneHarbor shortcut." }
        if systemCombos().contains(combo) { return "macOS already uses this shortcut." }
        return nil
    }

    public func stop() { apply([]) }
}
