import CoreGraphics
import Foundation

/// Identifies a window during one run of the app. Never persisted.
public struct WindowID: Hashable {
    public let pid: Int32
    public let serial: Int
    public init(pid: Int32, serial: Int) { self.pid = pid; self.serial = serial }
}

/// A persistent description of a window used to find it again later.
public struct WindowRef: Codable, Hashable {
    public var bundleID: String
    public var appName: String
    public var title: String
    public var documentURL: String?
    public var axIdentifier: String?
    public var frame: CGRect
    public var display: DisplayInfo?
    public var minimized: Bool
    public var hidden: Bool

    public init(bundleID: String, appName: String, title: String, documentURL: String? = nil, axIdentifier: String? = nil,
                frame: CGRect, display: DisplayInfo? = nil, minimized: Bool = false, hidden: Bool = false) {
        self.bundleID = bundleID; self.appName = appName; self.title = title
        self.documentURL = documentURL; self.axIdentifier = axIdentifier
        self.frame = frame; self.display = display; self.minimized = minimized; self.hidden = hidden
    }

    // CGRect is only Hashable on macOS 15 and later, so frames are left out of the hash.
    public func hash(into hasher: inout Hasher) { hasher.combine(bundleID); hasher.combine(title) }

    public var displayTitle: String { title.isEmpty ? appName : title }
}

/// A window that exists right now.
public struct LiveWindow: Identifiable, Hashable {
    public var id: WindowID
    public var ref: WindowRef
    public var canMove: Bool
    public var canResize: Bool
    public var canMinimize: Bool

    public init(id: WindowID, ref: WindowRef, canMove: Bool = true, canResize: Bool = true, canMinimize: Bool = true) {
        self.id = id; self.ref = ref
        self.canMove = canMove; self.canResize = canResize; self.canMinimize = canMinimize
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct WindowState: Codable, Hashable {
    public var frame: CGRect
    public var minimized: Bool
    public var hidden: Bool
    public var display: DisplayInfo?

    public init(frame: CGRect, minimized: Bool = false, hidden: Bool = false, display: DisplayInfo? = nil) {
        self.frame = frame; self.minimized = minimized; self.hidden = hidden; self.display = display
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(minimized); hasher.combine(hidden) }

    public init(_ ref: WindowRef) {
        self.init(frame: ref.frame, minimized: ref.minimized, hidden: ref.hidden, display: ref.display)
    }
}

public struct DesktopSnapshot: Codable, Hashable {
    public var takenAt: Date
    public var windows: [WindowRef]
    public var focused: WindowRef?

    public init(takenAt: Date = Date(), windows: [WindowRef], focused: WindowRef? = nil) {
        self.takenAt = takenAt; self.windows = windows; self.focused = focused
    }
}

public struct AppRef: Codable, Hashable, Identifiable {
    public var bundleID: String
    public var name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

/// A reference to a user file. Only a bookmark is kept; the file itself is never copied or deleted.
public struct FileRef: Codable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String
    public var bookmark: Data?
    public var isDirectory: Bool

    public init(id: UUID = UUID(), name: String, path: String, bookmark: Data? = nil, isDirectory: Bool = false) {
        self.id = id; self.name = name; self.path = path; self.bookmark = bookmark; self.isDirectory = isDirectory
    }

    public init(url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        self.init(name: url.lastPathComponent, path: url.path,
                  bookmark: try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
                  isDirectory: isDir.boolValue)
    }

    /// Follows moved files through the bookmark, falling back to the original path.
    public func resolve() -> URL? {
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }
}

/// Finds saved windows among the ones currently open.
public enum WindowMatcher {
    static let threshold = 25.0

    public static func score(_ saved: WindowRef, _ candidate: WindowRef) -> Double {
        guard saved.bundleID == candidate.bundleID else { return 0 }
        var score = 0.0
        if let a = saved.documentURL, let b = candidate.documentURL, !a.isEmpty { score += a == b ? 100 : -20 }
        if let a = saved.axIdentifier, let b = candidate.axIdentifier, !a.isEmpty, a == b { score += 15 }
        if !saved.title.isEmpty, saved.title == candidate.title {
            score += 50
        } else {
            score += 35 * titleSimilarity(saved.title, candidate.title)
        }
        score += 25 * frameSimilarity(saved.frame, candidate.frame)
        return score
    }

    public static func titleSimilarity(_ a: String, _ b: String) -> Double {
        let left = Set(tokens(a)), right = Set(tokens(b))
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(left.union(right).count)
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func frameSimilarity(_ a: CGRect, _ b: CGRect) -> Double {
        let union = Geometry.area(a.union(b))
        return union > 0 ? Double(Geometry.area(a.intersection(b)) / union) : 0
    }

    /// Returns a map from saved index to live window. Each live window is used at most once.
    public static func match(_ saved: [WindowRef], in live: [LiveWindow]) -> [Int: LiveWindow] {
        var pairs: [(Int, Int, Double)] = []
        for (i, ref) in saved.enumerated() {
            for (j, window) in live.enumerated() where window.ref.bundleID == ref.bundleID {
                pairs.append((i, j, score(ref, window.ref)))
            }
        }
        pairs.sort { $0.2 != $1.2 ? $0.2 > $1.2 : ($0.0, $0.1) < ($1.0, $1.1) }
        var result: [Int: LiveWindow] = [:], used = Set<Int>()
        for (i, j, value) in pairs where value >= threshold && result[i] == nil && !used.contains(j) {
            result[i] = live[j]; used.insert(j)
        }
        // A renamed window is still unambiguous when exactly one saved and one live window remain for its app.
        for bundle in Set(saved.map(\.bundleID)) {
            let openSaved = saved.indices.filter { saved[$0].bundleID == bundle && result[$0] == nil }
            let openLive = live.indices.filter { live[$0].ref.bundleID == bundle && !used.contains($0) }
            if openSaved.count == 1, openLive.count == 1 {
                result[openSaved[0]] = live[openLive[0]]; used.insert(openLive[0])
            }
        }
        return result
    }
}
