import Foundation
import os

/// Keeps the last few technical events in memory. Callers must never pass titles, paths, URLs or clipboard text.
public final class Diagnostics: @unchecked Sendable {
    public static let shared = Diagnostics()
    private let logger = Logger(subsystem: "com.vishalsahilai.paneharbor", category: "app")
    private let lock = NSLock()
    private var entries: [String] = []

    public func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        lock.lock(); defer { lock.unlock() }
        entries.append("\(ISO8601DateFormatter().string(from: Date()))  \(message)")
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }

    public var recent: [String] { lock.lock(); defer { lock.unlock() }; return entries }
}
