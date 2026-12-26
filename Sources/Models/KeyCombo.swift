import AppKit
import Carbon.HIToolbox

public struct KeyCombo: Codable, Hashable {
    public var keyCode: UInt32
    /// Carbon modifier mask.
    public var modifiers: UInt32

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = UInt32(keyCode); self.modifiers = UInt32(modifiers)
    }

    public init?(event: NSEvent) {
        var mask = 0
        let flags = event.modifierFlags
        if flags.contains(.control) { mask |= controlKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.shift) { mask |= shiftKey }
        if flags.contains(.command) { mask |= cmdKey }
        self.init(keyCode: Int(event.keyCode), modifiers: mask)
        guard isAcceptable else { return nil }
    }

    public var isFunctionKey: Bool { Self.functionKeys[Int(keyCode)] != nil }

    /// Requires Control, or Command/Option in a combination that does not shadow ordinary typing.
    public var isAcceptable: Bool {
        let m = Int(modifiers)
        if isFunctionKey { return true }
        if m & controlKey != 0 { return true }
        return m & cmdKey != 0 && m & optionKey != 0
    }

    public var label: String {
        var text = ""
        let m = Int(modifiers)
        if m & controlKey != 0 { text += "⌃" }
        if m & optionKey != 0 { text += "⌥" }
        if m & shiftKey != 0 { text += "⇧" }
        if m & cmdKey != 0 { text += "⌘" }
        return text + Self.keyName(Int(keyCode))
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]
    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋", kVK_LeftArrow: "←",
        kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞",
        kVK_PageDown: "⇟", kVK_ForwardDelete: "⌦",
    ]
    public static let digitKeyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    private static func keyName(_ code: Int) -> String {
        if let name = functionKeys[code] ?? specialKeys[code] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "Key \(code)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// Commands that can be given a global shortcut.
public enum AppCommand: Codable, Hashable {
    case workspace(Int)
    case previousWorkspace, openMain, startSession, returnSession
    case toggleBridge, showQueue, pasteNext, pasteSlot(Int)
    case parkWindow, restoreParked, undoLayout, redoLayout, stopWaiting

    public static let all: [AppCommand] = [.openMain, .previousWorkspace] + (1...9).map { .workspace($0) }
        + [.startSession, .returnSession, .toggleBridge, .showQueue, .pasteNext]
        + (1...5).map { .pasteSlot($0) }
        + [.parkWindow, .restoreParked, .undoLayout, .redoLayout, .stopWaiting]

    public var title: String {
        switch self {
        case .workspace(let n): return "Switch to workspace \(n)"
        case .previousWorkspace: return "Switch to previous workspace"
        case .openMain: return "Open PaneHarbor"
        case .startSession: return "Start temporary session"
        case .returnSession: return "Return to previous session"
        case .toggleBridge: return "Pause or resume bridge capture"
        case .showQueue: return "Show or hide the clipboard queue"
        case .pasteNext: return "Paste next queue item"
        case .pasteSlot(let n): return "Paste clipboard slot \(n)"
        case .parkWindow: return "Park current window"
        case .restoreParked: return "Restore all parked windows"
        case .undoLayout: return "Undo layout change"
        case .redoLayout: return "Redo layout change"
        case .stopWaiting: return "Stop all waiting sessions"
        }
    }

    public var module: Module? {
        switch self {
        case .workspace, .previousWorkspace: return .workspaces
        case .openMain: return nil
        case .startSession, .returnSession: return .sessions
        case .toggleBridge, .showQueue, .pasteNext, .pasteSlot: return .clipboard
        case .parkWindow, .restoreParked: return .parking
        case .undoLayout, .redoLayout: return .history
        case .stopWaiting: return .waiting
        }
    }

    public static var defaults: [AppCommand: KeyCombo] {
        let base = controlKey | optionKey
        var map: [AppCommand: KeyCombo] = [
            .openMain: KeyCombo(keyCode: kVK_ANSI_O, modifiers: base),
            .previousWorkspace: KeyCombo(keyCode: kVK_ANSI_0, modifiers: base),
            .startSession: KeyCombo(keyCode: kVK_ANSI_T, modifiers: base),
            .returnSession: KeyCombo(keyCode: kVK_ANSI_R, modifiers: base),
            .toggleBridge: KeyCombo(keyCode: kVK_ANSI_C, modifiers: base),
            .showQueue: KeyCombo(keyCode: kVK_ANSI_Q, modifiers: base),
            .pasteNext: KeyCombo(keyCode: kVK_ANSI_V, modifiers: base),
            .parkWindow: KeyCombo(keyCode: kVK_ANSI_P, modifiers: base),
            .restoreParked: KeyCombo(keyCode: kVK_ANSI_U, modifiers: base),
            .undoLayout: KeyCombo(keyCode: kVK_ANSI_Z, modifiers: base),
            .redoLayout: KeyCombo(keyCode: kVK_ANSI_Z, modifiers: base | shiftKey),
        ]
        for n in 1...9 { map[.workspace(n)] = KeyCombo(keyCode: KeyCombo.digitKeyCodes[n - 1], modifiers: base) }
        return map
    }
}
