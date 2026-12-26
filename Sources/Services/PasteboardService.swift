import AppKit
import Carbon.HIToolbox

public protocol PasteboardAccess: AnyObject {
    @MainActor var changeCount: Int { get }
    @MainActor var types: Set<String> { get }
    @MainActor func read() -> ClipItem?
    @MainActor func write(_ items: [ClipItem], keepFormatting: Bool)
}

@MainActor
public final class SystemPasteboard: PasteboardAccess {
    private let board: NSPasteboard
    static let maximumBytes = 20_000_000

    public init(_ board: NSPasteboard = .general) { self.board = board }

    public var changeCount: Int { board.changeCount }
    public var types: Set<String> { Set((board.pasteboardItems ?? []).flatMap { $0.types.map(\.rawValue) }) }

    public func read() -> ClipItem? {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return ClipItem(kind: .files, text: urls.map(\.path).joined(separator: "\n"))
        }
        let text = board.string(forType: .string) ?? ""
        if !text.isEmpty {
            guard text.utf8.count <= Self.maximumBytes else { return nil }
            if !text.contains(where: \.isWhitespace), let url = SafeURL.parse(text), text.lowercased().hasPrefix(url.scheme ?? "-") {
                return ClipItem(kind: .url, text: text)
            }
            if let rtf = board.data(forType: .rtf), rtf.count <= Self.maximumBytes { return ClipItem(kind: .richText, text: text, data: rtf) }
            return ClipItem(kind: .text, text: text)
        }
        if let raw = board.data(forType: .png) ?? board.data(forType: .tiff), raw.count <= Self.maximumBytes,
           let image = NSBitmapImageRep(data: raw), let png = image.representation(using: .png, properties: [:]) {
            return ClipItem(kind: .image, text: "Image \(image.pixelsWide) × \(image.pixelsHigh)", data: png)
        }
        return nil
    }

    public func write(_ items: [ClipItem], keepFormatting: Bool) {
        board.clearContents()
        guard let first = items.first else { return }
        let marker = NSPasteboard.PasteboardType(ClipboardRules.ownType)
        if items.allSatisfy({ $0.kind == .files }) {
            let objects = items.flatMap(\.filePaths).map { path -> NSPasteboardItem in
                let item = NSPasteboardItem()
                item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                item.setData(Data(), forType: marker)
                return item
            }
            board.writeObjects(objects)
            return
        }
        let item = NSPasteboardItem()
        item.setData(Data(), forType: marker)
        if first.kind == .image, items.count == 1, let data = first.data {
            item.setData(data, forType: .png)
        } else {
            let usable = items.filter { $0.kind != .image }
            item.setString(usable.map(\.text).joined(separator: "\n"), forType: .string)
            if keepFormatting, let rtf = Self.richText(usable) { item.setData(rtf, forType: .rtf) }
        }
        board.writeObjects([item])
    }

    static func richText(_ items: [ClipItem]) -> Data? {
        guard items.contains(where: { $0.kind == .richText }) else { return nil }
        let result = NSMutableAttributedString()
        for (index, item) in items.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            let rich = item.kind == .richText ? item.data.flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) } : nil
            result.append(rich ?? NSAttributedString(string: item.text))
        }
        return result.rtf(from: NSRange(location: 0, length: result.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}

public protocol PasteSimulating: AnyObject {
    @MainActor func pressPaste() async -> Bool
    @MainActor var secureInput: Bool { get }
}

@MainActor
public final class SystemPaste: PasteSimulating {
    public init() {}
    public var secureInput: Bool { IsSecureEventInputEnabled() }

    /// Sends exactly one Command-V. No other key is ever simulated.
    public func pressPaste() async -> Bool {
        // Wait for the shortcut's own modifier keys to be released so they do not combine with Command-V.
        for _ in 0..<30 where !NSEvent.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        return true
    }
}
