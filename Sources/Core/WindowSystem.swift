import CoreGraphics
import Foundation

public enum WindowError: LocalizedError, Equatable {
    case notTrusted, windowGone, notMovable, notResizable, notMinimizable, unsupported(String)
    public var errorDescription: String? {
        switch self {
        case .notTrusted: return "Allow PaneHarbor in System Settings › Privacy & Security › Accessibility to control windows."
        case .windowGone: return "The window is no longer open."
        case .notMovable: return "This window can’t be moved."
        case .notResizable: return "This window can’t be resized."
        case .notMinimizable: return "This window can’t be minimized."
        case .unsupported(let text): return text
        }
    }
}

public enum WindowEvent: Hashable {
    case moved(WindowID), resized(WindowID), minimized(WindowID), restored(WindowID), closed(WindowID)
    case created(Int32), appTerminated(Int32)

    public var windowID: WindowID? {
        switch self {
        case .moved(let id), .resized(let id), .minimized(let id), .restored(let id), .closed(let id): return id
        default: return nil
        }
    }
}

/// Everything the features need from the operating system's windows. Tests supply an in-memory version.
public protocol WindowSystem: AnyObject, Sendable {
    var isTrusted: Bool { get }
    func windows() async -> [LiveWindow]
    func window(_ id: WindowID) async -> LiveWindow?
    func focusedWindow() async -> LiveWindow?
    /// Returns the frame the window actually took, which may differ from the request.
    func setFrame(_ frame: CGRect, of id: WindowID) async throws -> CGRect
    func setMinimized(_ minimized: Bool, of id: WindowID) async throws
    func focus(_ id: WindowID) async throws
    func setAppHidden(_ hidden: Bool, pid: Int32) async
    /// Limits event delivery to these processes. An empty set stops all observation.
    func observe(pids: Set<Int32>, handler: @escaping @MainActor (WindowEvent) -> Void) async
}

public protocol DisplayProviding: AnyObject {
    @MainActor var displays: [DisplayInfo] { get }
}

public protocol AppControlling: AnyObject {
    @MainActor func isRunning(_ bundleID: String) -> Bool
    @MainActor func isInstalled(_ bundleID: String) -> Bool
    @MainActor func launch(_ bundleID: String) async throws
    @MainActor func open(_ url: URL) async throws
}
