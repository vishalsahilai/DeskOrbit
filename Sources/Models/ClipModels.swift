import Foundation

public enum ClipKind: String, Codable, CaseIterable {
    case text, richText, url, image, files
    public var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .url: return "link"
        case .image: return "photo"
        case .files: return "doc"
        }
    }
}

public struct ClipItem: Codable, Identifiable, Hashable {
    public var id = UUID()
    public var kind: ClipKind
    /// Plain text form. For files, newline-separated paths.
    public var text: String
    /// RTF for rich text, PNG for images.
    public var data: Data?
    public var createdAt = Date()
    public var sourceApp: String?
    /// Index of the assigned spreadsheet column, if any.
    public var column: Int?

    public init(kind: ClipKind, text: String, data: Data? = nil, sourceApp: String? = nil, column: Int? = nil) {
        self.kind = kind; self.text = text; self.data = data; self.sourceApp = sourceApp; self.column = column
    }

    public var filePaths: [String] { kind == .files ? text.components(separatedBy: "\n").filter { !$0.isEmpty } : [] }

    public var preview: String {
        switch kind {
        case .image: return text.isEmpty ? "Image" : text
        case .files: return filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        default: return text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ ")
        }
    }

    public func hasSameContent(as other: ClipItem) -> Bool {
        kind == other.kind && text == other.text && data == other.data
    }
}

public enum TransferMode: String, Codable, CaseIterable, Identifiable {
    case oneAtATime, lines, tabColumns, tabRows, csv, custom, plain, formatted
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .oneAtATime: return "One item at a time"
        case .lines: return "Separate lines"
        case .tabColumns: return "Tab-separated columns"
        case .tabRows: return "Tab-separated rows"
        case .csv: return "Comma-separated values"
        case .custom: return "Custom delimiter"
        case .plain: return "Plain text"
        case .formatted: return "Keep formatting"
        }
    }
}

public enum ClipFormatter {
    /// Quotes a field following RFC 4180 when it contains the delimiter, quotes or line breaks.
    public static func escape(_ field: String, delimiter: String) -> String {
        let special = (!delimiter.isEmpty && field.contains(delimiter)) || field.contains("\"")
            || field.contains(where: \.isNewline)
        return special ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
    }

    public static func delimited(_ rows: [[String]], delimiter: String, newline: String = "\n") -> String {
        rows.map { $0.map { escape($0, delimiter: delimiter) }.joined(separator: delimiter) }.joined(separator: newline)
    }

    /// Builds table rows. Items with a column go to the next free row of that column; the rest fill
    /// the table left to right.
    public static func table(_ items: [ClipItem], headers: [String], includeHeaders: Bool, columnsPerRow: Int) -> [[String]] {
        let width = max(headers.count, columnsPerRow, 1)
        var rows: [[String?]] = []
        func place(_ text: String, _ row: Int, _ column: Int) {
            while rows.count <= row { rows.append(Array(repeating: nil, count: width)) }
            rows[row][column] = text
        }
        for item in items {
            guard let column = item.column, column >= 0, column < width else { continue }
            var row = 0
            while row < rows.count, rows[row][column] != nil { row += 1 }
            place(item.text, row, column)
        }
        var cursor = 0
        for item in items where item.column == nil || item.column! < 0 || item.column! >= width {
            while cursor / width < rows.count, rows[cursor / width][cursor % width] != nil { cursor += 1 }
            place(item.text, cursor / width, cursor % width)
            cursor += 1
        }
        let body = rows.map { $0.map { $0 ?? "" } }
        guard includeHeaders, !headers.isEmpty else { return body }
        return [headers + Array(repeating: "", count: width - headers.count)] + body
    }

    public static func combine(_ items: [ClipItem], mode: TransferMode, headers: [String] = [], includeHeaders: Bool = false,
                               columnsPerRow: Int = 1, delimiter: String = ";") -> String {
        let rows = { table(items, headers: headers, includeHeaders: includeHeaders, columnsPerRow: columnsPerRow) }
        switch mode {
        case .oneAtATime, .lines, .plain, .formatted: return items.map(\.text).joined(separator: "\n")
        case .tabColumns: return delimited([items.map(\.text)], delimiter: "\t")
        case .tabRows: return delimited(rows(), delimiter: "\t")
        case .csv: return delimited(rows(), delimiter: ",")
        case .custom: return delimited(rows(), delimiter: delimiter)
        }
    }
}

public struct ClipboardRules: Hashable {
    public var excludedBundleIDs: Set<String>
    public init(excludedBundleIDs: Set<String>) { self.excludedBundleIDs = excludedBundleIDs }

    public static let defaultExcluded = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx", "com.apple.Passwords",
        "com.apple.keychainaccess", "com.bitwarden.desktop", "com.dashlane.Dashlane", "com.lastpass.LastPass",
        "org.keepassxc.keepassxc", "com.callpod.keepermac.lite", "in.sinew.Enpass-Desktop", "com.nordsec.nordpass",
        "me.proton.pass.electron", "com.markmcguill.strongbox.mac", "com.maxgoedjen.Secretive.Host",
    ]
    /// Pasteboard types that well-behaved apps use to mark private or short-lived content.
    public static let blockedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping",
        "Pasteboard generator type",
    ]
    public static let ownType = "com.vishalsahilai.paneharbor.own"

    public func allows(types: Set<String>, frontmostBundleID: String?, secureInput: Bool) -> Bool {
        if secureInput || types.contains(Self.ownType) || !types.isDisjoint(with: Self.blockedTypes) { return false }
        if let frontmostBundleID, excludedBundleIDs.contains(frontmostBundleID) { return false }
        return true
    }
}

public enum BridgeDestinationCheck: Equatable {
    case ok
    case blocked(String)

    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
    ]

    /// Decides whether a simulated paste is safe right now.
    public static func validate(text: String, destination: LiveWindow?, frontmost: LiveWindow?, secureInput: Bool) -> BridgeDestinationCheck {
        guard let destination else { return .blocked("Choose a destination window first.") }
        guard let frontmost, frontmost.id == destination.id else {
            return .blocked("The destination window is not in front, so nothing was pasted.")
        }
        if secureInput { return .blocked("A secure text field is active, so nothing was pasted.") }
        if terminals.contains(destination.ref.bundleID), text.contains(where: \.isNewline) {
            return .blocked("Multi-line text can run commands in a terminal. It was copied instead; paste it yourself if you are sure.")
        }
        return .ok
    }
}
