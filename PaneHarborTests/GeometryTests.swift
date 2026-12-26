import CoreGraphics
import XCTest
@testable import PaneHarborCore

final class GeometryTests: XCTestCase {
    private let main = FakeDisplays.main, external = FakeDisplays.external

    func testPresetsStayInsideAreaWithoutOverlap() {
        for preset in LayoutPreset.allCases {
            let count = preset.capacity ?? 5
            let frames = Geometry.layout(preset, count: count, in: main.visibleFrame)
            XCTAssertEqual(frames.count, count)
            for (i, a) in frames.enumerated() {
                XCTAssertTrue(main.visibleFrame.insetBy(dx: -1, dy: -1).contains(a), "\(preset)")
                for b in frames[(i + 1)...] { XCTAssertTrue(Geometry.area(a.intersection(b)) <= a.height * 2 + a.width * 2, "\(preset)") }
            }
        }
    }

    func testGridFillsAreaForEveryCount() {
        for count in 1...12 {
            let total = LayoutPreset.equalGrid.slots(count: count).reduce(0) { $0 + $1.w * $1.h }
            XCTAssertTrue(abs(total - 1) < 0.0001, "count \(count)")
        }
        XCTAssertTrue(LayoutPreset.equalGrid.slots(count: 0).isEmpty)
    }

    func testClampShrinksOnlyWhenNeeded() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(Geometry.clamp(CGRect(x: 90, y: -20, width: 50, height: 50), to: area), CGRect(x: 50, y: 0, width: 50, height: 50))
        XCTAssertEqual(Geometry.clamp(CGRect(x: 0, y: 0, width: 300, height: 20), to: area).width, 100)
    }

    func testDisconnectedDisplayFallsBackToMain() {
        let saved = CGRect(x: 1512 + 1280, y: 25, width: 1280, height: 1415)
        let restored = Geometry.restoredFrame(saved, savedDisplay: external, displays: [main])
        XCTAssertTrue(main.visibleFrame.insetBy(dx: -1, dy: -1).contains(restored))
        XCTAssertTrue(abs(restored.minX - 756) < 2, "right half stays on the right")
    }

    func testResolutionChangeScalesProportionally() {
        var smaller = external
        smaller.frame.size = CGSize(width: 1280, height: 720); smaller.visibleFrame = CGRect(x: 1512, y: 25, width: 1280, height: 695)
        let restored = Geometry.restoredFrame(external.visibleFrame, savedDisplay: external, displays: [main, smaller])
        XCTAssertTrue(Geometry.approximatelyEqual(restored, smaller.visibleFrame))
    }

    func testRearrangedDisplayKeepsSize() {
        var moved = external
        moved.frame.origin.x = -2560; moved.visibleFrame.origin.x = -2560
        let restored = Geometry.restoredFrame(CGRect(x: 1612, y: 100, width: 800, height: 600), savedDisplay: external, displays: [main, moved])
        XCTAssertEqual(restored, CGRect(x: -2460, y: 100, width: 800, height: 600))
    }

    func testUnreachableWindowIsPulledBack() {
        let lost = CGRect(x: 5000, y: 5000, width: 400, height: 300)
        XCTAssertTrue(main.visibleFrame.contains(Geometry.restoredFrame(lost, savedDisplay: nil, displays: [main])))
        let partial = CGRect(x: 1300, y: 100, width: 600, height: 400)
        XCTAssertEqual(Geometry.ensureReachable(partial, on: main), partial)
    }

    func testLinkedMoveAndResizeKeepRelativeGeometry() {
        let a = CGRect(x: 0, y: 0, width: 400, height: 400), b = CGRect(x: 400, y: 0, width: 400, height: 400)
        XCTAssertEqual(Geometry.linkedMove(others: [b], from: a, to: a.offsetBy(dx: 30, dy: 10)), [b.offsetBy(dx: 30, dy: 10)])
        let grown = CGRect(x: 0, y: 0, width: 600, height: 400)
        XCTAssertEqual(Geometry.linkedResize(others: [b], from: a, to: grown), [CGRect(x: 600, y: 0, width: 600, height: 400)])
        let tiny = Geometry.linkedResize(others: [b], from: a, to: CGRect(x: 0, y: 0, width: 40, height: 40))[0]
        XCTAssertEqual(tiny.size, CGSize(width: 200, height: 120))
    }

    func testScaleNeverExceedsDisplay() {
        let frames = [CGRect(x: 0, y: 33, width: 700, height: 800), CGRect(x: 700, y: 33, width: 700, height: 800)]
        let box = Geometry.boundingBox(Geometry.scale(frames, by: 4, within: main.visibleFrame))
        XCTAssertTrue(main.visibleFrame.insetBy(dx: -2, dy: -2).contains(box))
    }

    func testFlipIsItsOwnInverse() {
        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(Geometry.flip(Geometry.flip(rect, primaryHeight: 982), primaryHeight: 982), rect)
    }

    func testUnitRoundTrip() {
        let frame = CGRect(x: 100, y: 133, width: 500, height: 400)
        XCTAssertTrue(Geometry.approximatelyEqual(Geometry.resolve(Geometry.unit(frame, in: main.visibleFrame), in: main.visibleFrame), frame))
    }

    @MainActor func testParkingPanelStaysInVisibleFrame() {
        let area = CGRect(x: 0, y: 78, width: 1512, height: 871)
        for edge in ScreenEdge.allCases {
            for expanded in [true, false] {
                let frame = PanelController.frame(edge: edge, expanded: expanded, count: 40, width: 240, icon: 64, thumbnails: true, in: area)
                XCTAssertTrue(area.contains(frame), "\(edge)")
            }
        }
    }
}

final class WindowMatcherTests: XCTestCase {
    private func ref(_ bundle: String, _ title: String, _ x: CGFloat = 0, doc: String? = nil) -> WindowRef {
        WindowRef(bundleID: bundle, appName: bundle, title: title, documentURL: doc, frame: CGRect(x: x, y: 0, width: 400, height: 300))
    }
    private func live(_ refs: [WindowRef]) -> [LiveWindow] { refs.enumerated().map { LiveWindow(id: WindowID(pid: 1, serial: $0), ref: $1) } }

    func testTitlesDistinguishWindowsOfOneApp() {
        let match = WindowMatcher.match([ref("a", "Budget"), ref("a", "Report")], in: live([ref("a", "Report"), ref("a", "Budget")]))
        XCTAssertEqual(match[0]?.id.serial, 1); XCTAssertEqual(match[1]?.id.serial, 0)
    }
    func testDocumentWinsOverTitle() {
        let match = WindowMatcher.match([ref("a", "Untitled", doc: "file:///a.txt")], in: live([ref("a", "Untitled", doc: "file:///b.txt"), ref("a", "a.txt", doc: "file:///a.txt")]))
        XCTAssertEqual(match[0]?.id.serial, 1)
    }
    func testRenamedSingleWindowStillMatches() {
        XCTAssertNotNil(WindowMatcher.match([ref("a", "Old name", 0)], in: live([ref("a", "Different", 3000)]))[0])
    }
    func testRenamedWindowAmongManyUsesGeometry() {
        let match = WindowMatcher.match([ref("a", "One", 0), ref("a", "Two", 900)], in: live([ref("a", "Changed", 900), ref("a", "One", 0)]))
        XCTAssertEqual(match[1]?.id.serial, 0)
    }
    func testDifferentAppsNeverMatch() { XCTAssertTrue(WindowMatcher.match([ref("a", "Same")], in: live([ref("b", "Same")])).isEmpty) }
    func testEachWindowIsUsedOnce() {
        XCTAssertEqual(WindowMatcher.match([ref("a", "Same"), ref("a", "Same")], in: live([ref("a", "Same")])).count, 1)
    }
}
