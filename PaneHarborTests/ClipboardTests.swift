import AppKit
import CryptoKit
import XCTest
@testable import PaneHarborCore

final class ClipFormatterTests: XCTestCase {
    private func items(_ texts: String...) -> [ClipItem] { texts.map { ClipItem(kind: .text, text: $0) } }

    func testCSVEscaping() {
        XCTAssertEqual(ClipFormatter.combine(items("plain", "a,b", "say \"hi\"", "two\nlines"), mode: .csv, columnsPerRow: 4),
                       "plain,\"a,b\",\"say \"\"hi\"\"\",\"two\nlines\"")
        XCTAssertEqual(ClipFormatter.escape("a\r\nb", delimiter: ","), "\"a\r\nb\"")
    }
    func testTSV() {
        XCTAssertEqual(ClipFormatter.combine(items("a", "b,c", "d\te"), mode: .tabColumns), "a\tb,c\t\"d\te\"")
        XCTAssertEqual(ClipFormatter.combine(items("a", "b", "c"), mode: .tabRows), "a\nb\nc")
        XCTAssertEqual(ClipFormatter.combine(items("a", "b", "c"), mode: .tabRows, columnsPerRow: 2), "a\tb\nc\t")
    }
    func testAssignedColumnsAndHeaders() {
        var list = items("Desk", "120", "Lamp", "35")
        list[0].column = 0; list[1].column = 1; list[2].column = 0; list[3].column = 1
        XCTAssertEqual(ClipFormatter.combine(list, mode: .csv, headers: ["Item", "Price"], includeHeaders: true), "Item,Price\nDesk,120\nLamp,35")
    }
    func testUnassignedItemsFillFreeCells() {
        var list = items("fixed", "x", "y")
        list[0].column = 1
        XCTAssertEqual(ClipFormatter.table(list, headers: ["A", "B"], includeHeaders: false, columnsPerRow: 1), [["x", "fixed"], ["y", ""]])
    }
    func testInvalidColumnIsTreatedAsUnassigned() {
        var list = items("x"); list[0].column = 9
        XCTAssertEqual(ClipFormatter.table(list, headers: ["A"], includeHeaders: false, columnsPerRow: 1), [["x"]])
    }
    func testCustomDelimiterAndLines() {
        XCTAssertEqual(ClipFormatter.combine(items("a;1", "b"), mode: .custom, columnsPerRow: 2, delimiter: ";"), "\"a;1\";b")
        XCTAssertEqual(ClipFormatter.combine(items("a", "b"), mode: .lines), "a\nb")
        XCTAssertEqual(ClipFormatter.combine([], mode: .csv), "")
    }

    func testExclusionRules() {
        let rules = ClipboardRules(excludedBundleIDs: Set(ClipboardRules.defaultExcluded))
        XCTAssertTrue(rules.allows(types: ["public.utf8-plain-text"], frontmostBundleID: "com.apple.Safari", secureInput: false))
        XCTAssertFalse(rules.allows(types: ["public.utf8-plain-text"], frontmostBundleID: "com.1password.1password", secureInput: false))
        XCTAssertFalse(rules.allows(types: ["org.nspasteboard.ConcealedType"], frontmostBundleID: nil, secureInput: false))
        XCTAssertFalse(rules.allows(types: ["org.nspasteboard.TransientType"], frontmostBundleID: nil, secureInput: false))
        XCTAssertFalse(rules.allows(types: [ClipboardRules.ownType], frontmostBundleID: nil, secureInput: false))
        XCTAssertFalse(rules.allows(types: [], frontmostBundleID: nil, secureInput: true))
    }

    func testDestinationValidation() {
        let ref = WindowRef(bundleID: "com.apple.Terminal", appName: "Terminal", title: "", frame: .zero)
        let terminal = LiveWindow(id: WindowID(pid: 1, serial: 1), ref: ref), other = LiveWindow(id: WindowID(pid: 2, serial: 2), ref: ref)
        func check(_ text: String, _ d: LiveWindow?, _ f: LiveWindow?, _ secure: Bool = false) -> Bool {
            BridgeDestinationCheck.validate(text: text, destination: d, frontmost: f, secureInput: secure) == .ok
        }
        XCTAssertTrue(check("ls", terminal, terminal))
        XCTAssertFalse(check("rm x\n", terminal, terminal), "a line break would run the command")
        XCTAssertFalse(check("a\r", terminal, terminal))
        XCTAssertFalse(check("ls", terminal, other)); XCTAssertFalse(check("ls", nil, other)); XCTAssertFalse(check("ls", terminal, nil))
        XCTAssertFalse(check("ls", terminal, terminal, true))
    }

    func testVaultRoundTripAndTampering() throws {
        let vault = ClipVault(key: SymmetricKey(size: .bits256))
        let item = ClipItem(kind: .text, text: "example")
        var sealed = try vault.seal(item)
        XCTAssertNil(sealed.range(of: Data("example".utf8)))
        XCTAssertEqual(try vault.open(sealed), item)
        sealed[sealed.count - 1] ^= 1
        XCTAssertThrowsError(try vault.open(sealed))
        XCTAssertThrowsError(try ClipVault(key: SymmetricKey(size: .bits256)).open(vault.seal(item)))
    }
}

@MainActor
final class ClipboardManagerTests: XCTestCase {
    func testQueueOrderingAndUndo() {
        var queue = ClipQueue()
        queue.mutate { $0 = ["a", "b", "c"].map { ClipItem(kind: .text, text: $0) } }
        queue.mutate { $0.move(fromOffsets: [2], toOffset: 0) }
        XCTAssertEqual(queue.items.map(\.text), ["c", "a", "b"])
        queue.markPasted(queue.items[0].id)
        XCTAssertEqual(queue.next?.text, "a")
        queue.undo(); XCTAssertEqual(queue.items.map(\.text), ["a", "b", "c"])
        queue.redo(); XCTAssertEqual(queue.items.map(\.text), ["c", "a", "b"])
        queue.mutate { _ in }
        queue.undo(); queue.undo(); XCTAssertTrue(queue.items.isEmpty); XCTAssertFalse(queue.canUndo)
    }

    private func bridge(_ h: Harness) -> (ClipboardManager, LiveWindow, LiveWindow) {
        let source = h.system.add("com.example.browser", "Prices", CGRect(x: 0, y: 40, width: 600, height: 600), pid: 10)
        let target = h.system.add("com.example.sheet", "Budget", CGRect(x: 700, y: 40, width: 600, height: 600), pid: 11)
        let manager = ClipboardManager(windows: h.model.windows, board: h.board, paste: h.paste, database: h.model.database, settings: h.model.settings,
                                       frontmost: { (h.system.focused?.pid ?? 0, h.system.list.first { $0.id == h.system.focused }?.ref.bundleID) })
        manager.start()
        manager.source = source; manager.destination = target
        return (manager, source, target)
    }

    func testBridgeCapturesOnlyFromSource() async throws {
        let h = try Harness()
        let (manager, source, target) = bridge(h)
        manager.startBridge()
        h.system.focused = source.id
        h.board.copy("12"); await manager.poll()
        h.system.focused = target.id
        h.board.copy("other"); await manager.poll()
        h.system.focused = source.id
        manager.pauseBridge()
        h.board.copy("paused"); await manager.poll()
        manager.resumeBridge()
        h.board.copy("30"); await manager.poll()
        h.board.copy("secret", types: ["org.nspasteboard.ConcealedType"]); await manager.poll()
        XCTAssertEqual(manager.queue.items.map(\.text), ["12", "30"])
        XCTAssertTrue(manager.history.isEmpty, "history is off by default")
        manager.stop()
        XCTAssertFalse(manager.isPolling)
    }

    func testPasteNextOnlyIntoDestination() async throws {
        let h = try Harness()
        let (manager, source, target) = bridge(h)
        manager.queue.mutate { $0 = [ClipItem(kind: .text, text: "1"), ClipItem(kind: .text, text: "2")] }
        h.system.focused = source.id
        await manager.pasteNext()
        XCTAssertEqual(h.system.focused, target.id); XCTAssertEqual(h.paste.presses, 1); XCTAssertEqual(manager.queue.next?.text, "2")
        h.system.focused = source.id; h.system.focusWorks = false
        await manager.pasteNext()
        XCTAssertEqual(h.paste.presses, 1, "nothing is pasted when the destination does not come forward")
        XCTAssertEqual(manager.queue.next?.text, "2")
        h.system.focused = target.id; h.paste.secure = true
        await manager.pasteNext()
        XCTAssertEqual(h.paste.presses, 1)
    }

    func testPasteFallsBackToCopyWithoutPermission() async throws {
        let h = try Harness()
        let (manager, _, _) = bridge(h)
        h.system.trusted = false
        manager.queue.mutate { $0 = [ClipItem(kind: .text, text: "1")] }
        await manager.pasteNext()
        XCTAssertEqual(h.paste.presses, 0); XCTAssertEqual(h.board.written.last?.first?.text, "1")
    }

    func testHistoryLimitExpiryAndDuplicates() throws {
        let h = try Harness { $0.clipboardHistoryEnabled = true; $0.clipboardMaxItems = 5; $0.clipboardExpiryMinutes = 60 }
        let manager = h.model.clipboard
        for n in 0..<8 { manager.add(ClipItem(kind: .text, text: "\(n)")) }
        manager.add(ClipItem(kind: .text, text: "5"))
        XCTAssertEqual(manager.history.map(\.text), ["5", "7", "6", "4", "3"])
        manager.prune(now: Date().addingTimeInterval(3601))
        XCTAssertTrue(manager.history.isEmpty)
    }

    func testCollectionsFollowWorkspaceAndSession() async throws {
        let h = try Harness { $0.clipboardHistoryEnabled = true }
        let a = h.model.workspaces.create(name: "A"), b = h.model.workspaces.create(name: "B")
        await h.model.workspaces.activate(a.id)
        h.model.clipboard.add(ClipItem(kind: .text, text: "in A"))
        await h.model.workspaces.activate(b.id)
        XCTAssertTrue(h.model.clipboard.history.isEmpty)
        await h.model.startSession(name: "S")
        h.model.clipboard.add(ClipItem(kind: .text, text: "in S"))
        await h.model.sessions.returnToPrevious()
        XCTAssertTrue(h.model.clipboard.history.isEmpty)
        await h.model.workspaces.activate(a.id)
        XCTAssertEqual(h.model.clipboard.history.map(\.text), ["in A"])
        XCTAssertFalse(h.model.clipboard.collections.keys.contains { $0.hasPrefix("session:") }, "session clips are released")
    }

    func testDisablingModuleStopsPolling() throws {
        let h = try Harness { $0.clipboardHistoryEnabled = true }
        XCTAssertTrue(h.model.clipboard.isPolling)
        h.model.settings.value.enabledModules.remove(.clipboard)
        XCTAssertFalse(h.model.clipboard.isPolling)
    }

    func testRealPasteboardRoundTrip() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("paneharbor-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = SystemPasteboard(board)
        service.write([ClipItem(kind: .text, text: "hello")], keepFormatting: false)
        XCTAssertTrue(service.types.contains(ClipboardRules.ownType)); XCTAssertEqual(service.read()?.text, "hello")
        service.write([ClipItem(kind: .files, text: "/tmp\n/usr")], keepFormatting: false)
        XCTAssertEqual(service.read()?.kind, .files); XCTAssertEqual(service.read()?.filePaths.count, 2)
        let rich = NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
        let rtf = try XCTUnwrap(rich.rtf(from: NSRange(location: 0, length: 4), documentAttributes: [:]))
        service.write([ClipItem(kind: .richText, text: "bold", data: rtf)], keepFormatting: true); XCTAssertEqual(service.read()?.kind, .richText)
        service.write([ClipItem(kind: .richText, text: "bold", data: rtf)], keepFormatting: false); XCTAssertEqual(service.read()?.kind, .text)
        board.clearContents(); board.setString("https://example.com/a", forType: .string); XCTAssertEqual(service.read()?.kind, .url)
        let png = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:]))
        service.write([ClipItem(kind: .image, text: "", data: png)], keepFormatting: true); XCTAssertEqual(service.read()?.text, "Image 4 × 3")
    }
}
