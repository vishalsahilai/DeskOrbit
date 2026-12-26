import Foundation

/// The JSON envelope used for every import and export.
public struct ConfigurationFile: Codable {
    public static let formatName = "deskorbit-configuration"
    public static let maximumBytes = 5_000_000

    public var format = Self.formatName
    public var version = 1
    public var workspaces: [Workspace]?
    public var recipes: [Recipe]?
    public var settings: AppSettings?

    public init(workspaces: [Workspace]? = nil, recipes: [Recipe]? = nil, settings: AppSettings? = nil) {
        self.workspaces = workspaces; self.recipes = recipes; self.settings = settings
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ConfigurationFile {
        guard data.count <= maximumBytes else { throw DatabaseError(message: "The file is too large to be a DeskOrbit configuration.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(ConfigurationFile.self, from: data), [formatName, LegacyImport.configurationFormat].contains(file.format) else {
            throw DatabaseError(message: "This is not a valid DeskOrbit configuration file.")
        }
        guard file.version == 1 else { throw DatabaseError(message: "This file was made by a newer version of DeskOrbit.") }
        return file
    }

    /// Gives imported workspaces new identities and removes anything unsafe.
    public static func sanitized(_ workspaces: [Workspace]) -> [Workspace] {
        workspaces.map { source in
            var copy = source
            copy.id = UUID()
            copy.shortcut = nil
            copy.recipeIDs = []
            copy.lastActivated = nil
            copy.openItemsOnActivate = false
            copy.urls = source.urls.filter { SafeURL.parse($0) != nil }
            return copy
        }
    }

    /// Imported recipes stay disabled until the user reviews them.
    public static func sanitized(_ recipes: [Recipe]) -> [Recipe] {
        recipes.map { source in
            var copy = source
            copy.id = UUID()
            copy.shortcut = nil
            copy.enabled = false
            copy.needsReview = true
            copy.isFavorite = false
            return copy
        }
    }
}

public enum SafeURL {
    static let allowedSchemes: Set<String> = ["http", "https", "mailto"]
    static let blockedExtensions: Set<String> = [
        "app", "command", "sh", "zsh", "bash", "tool", "terminal", "scpt", "scptd", "applescript", "workflow", "action",
        "pkg", "mpkg", "dmg", "jar", "py", "rb", "pl", "js", "php", "shortcut", "prefpane", "kext", "plugin", "bundle",
        "webloc", "inetloc", "fileloc", "mobileconfig", "osax", "service", "saver", "qlgenerator", "url",
    ]

    /// Accepts web and mail links only. A bare domain is treated as https.
    public static func parse(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let hasScheme = trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:(?![0-9])", options: .regularExpression) != nil
        guard let url = URL(string: hasScheme ? trimmed : "https://" + trimmed), let scheme = url.scheme?.lowercased(),
              allowedSchemes.contains(scheme) else { return nil }
        if scheme == "mailto" { return url }
        guard let host = url.host, !host.isEmpty, host == "localhost" || host.contains(".") else { return nil }
        return url
    }

    /// Blocks anything macOS might execute when opened.
    public static func isSafeDocument(_ url: URL) -> Bool {
        let real = url.resolvingSymlinksInPath()
        guard !blockedExtensions.contains(real.pathExtension.lowercased()) else { return false }
        let values = try? real.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isApplicationKey])
        if values?.isApplication == true { return false }
        if values?.isDirectory == true { return true }
        return !FileManager.default.isExecutableFile(atPath: real.path)
    }
}
