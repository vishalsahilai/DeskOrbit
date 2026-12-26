import AppKit
import CoreGraphics
import ServiceManagement
import UserNotifications

@MainActor
public final class DisplayService: DisplayProviding {
    private var cached: [DisplayInfo]?
    private var token: NSObjectProtocol?
    var onChange: (() -> Void)?

    public init() {
        token = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cached = nil; self?.onChange?() }
        }
    }

    public var displays: [DisplayInfo] {
        // The Dock can move without a screen notification, so visible frames are always read fresh.
        let screens = NSScreen.screens
        guard let primary = screens.first else { return cached ?? [] }
        let height = primary.frame.height
        let result = screens.map { screen -> DisplayInfo in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let uuid = CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
            return DisplayInfo(id: uuid ?? "display-\(number)", name: screen.localizedName,
                               frame: Geometry.flip(screen.frame, primaryHeight: height),
                               visibleFrame: Geometry.flip(screen.visibleFrame, primaryHeight: height), isMain: screen == primary)
        }
        cached = result
        return result
    }
}

@MainActor
public final class PermissionService: ObservableObject {
    @Published public private(set) var accessibility = false
    @Published public private(set) var screenRecording = false
    var onAccessibilityChange: ((Bool) -> Void)?
    private var tokens: [NSObjectProtocol] = []
    private var checkTimer: Timer?
    private let trusted: () -> Bool

    public init(trusted: @escaping () -> Bool) {
        self.trusted = trusted
        refresh()
        let refreshSoon: @Sendable (Notification) -> Void = { [weak self] _ in
            // The new state becomes visible shortly after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { self?.refresh() } }
        }
        tokens.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main, using: refreshSoon))
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: refreshSoon))
    }

    public func refresh() {
        let nowTrusted = trusted()
        if nowTrusted != accessibility { accessibility = nowTrusted; onAccessibilityChange?(nowTrusted) }
        let nowScreen = CGPreflightScreenCaptureAccess()
        if nowScreen != screenRecording { screenRecording = nowScreen }
        if nowTrusted { checkTimer?.invalidate(); checkTimer = nil }
    }

    /// Shows the standard macOS prompt, then checks for up to two minutes while the user decides.
    public func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        checkTimer?.invalidate()
        var remaining = 60
        checkTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                remaining -= 1
                if remaining <= 0 { timer.invalidate() }
                self?.refresh()
            }
        }
    }

    public func requestScreenRecording() { _ = CGRequestScreenCaptureAccess(); refresh() }

    public func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") { NSWorkspace.shared.open(url) }
    }
}

@MainActor
public final class AppLauncher: AppControlling {
    public init() {}

    public func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    public func launch(_ bundleID: String) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw WindowError.unsupported("The application \(bundleID) is not installed.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    public func open(_ url: URL) async throws {
        _ = try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    public static func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }

    /// Cached so lists do not repeatedly load full-size icons.
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>(); cache.countLimit = 60; return cache
    }()

    public static func icon(for bundleID: String) -> NSImage {
        if let image = icons.object(forKey: bundleID as NSString) { return image }
        let source = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        let small = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { source.draw(in: $0); return true }
        icons.setObject(small, forKey: bundleID as NSString)
        return small
    }
}

public protocol Notifying: AnyObject {
    @MainActor func post(title: String, body: String, sound: Bool)
}

@MainActor
public final class NotificationService: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private var center: UNUserNotificationCenter? {
        // The framework raises an exception outside an app bundle, for example in unit tests.
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") ? .current() : nil
    }

    /// Permission is requested the first time a notification is needed.
    public func post(title: String, body: String, sound: Bool) {
        guard let center else { return }
        center.delegate = self
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                if sound { NSSound(named: "Glass")?.play() }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title; content.body = body
            if sound { content.sound = .default }
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

public enum LoginItem {
    public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    public static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
