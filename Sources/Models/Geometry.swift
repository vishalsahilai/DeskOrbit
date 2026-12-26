import CoreGraphics
import Foundation

/// All frames in the app use global top-left coordinates (the Accessibility API convention).
public struct DisplayInfo: Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var isMain: Bool

    public init(id: String, name: String, frame: CGRect, visibleFrame: CGRect, isMain: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }

    // CGRect is only Hashable on macOS 15 and later, so frames are left out of the hash.
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A rectangle expressed as fractions of a containing area.
public struct UnitRect: Codable, Hashable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }
}

public enum LayoutPreset: String, Codable, CaseIterable, Identifiable {
    case leftRight, topBottom, threeColumns, fourQuadrants, mainSidebar, mainStack, equalGrid
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .leftRight: return "Left and right split"
        case .topBottom: return "Top and bottom split"
        case .threeColumns: return "Three columns"
        case .fourQuadrants: return "Four quadrants"
        case .mainSidebar: return "Main window with sidebar"
        case .mainStack: return "Main window with two stacked"
        case .equalGrid: return "Equal grid"
        }
    }

    public var symbol: String {
        switch self {
        case .leftRight: return "rectangle.split.2x1"
        case .topBottom: return "rectangle.split.1x2"
        case .threeColumns: return "rectangle.split.3x1"
        case .fourQuadrants: return "rectangle.split.2x2"
        case .mainSidebar: return "sidebar.right"
        case .mainStack: return "rectangle.leadinghalf.inset.filled"
        case .equalGrid: return "square.grid.3x3"
        }
    }

    /// The fixed number of slots, or nil when the preset adapts to any count.
    public var capacity: Int? {
        switch self {
        case .leftRight, .topBottom, .mainSidebar: return 2
        case .threeColumns, .mainStack: return 3
        case .fourQuadrants: return 4
        case .equalGrid: return nil
        }
    }

    public func slots(count: Int) -> [UnitRect] {
        switch self {
        case .leftRight: return [UnitRect(0, 0, 0.5, 1), UnitRect(0.5, 0, 0.5, 1)]
        case .topBottom: return [UnitRect(0, 0, 1, 0.5), UnitRect(0, 0.5, 1, 0.5)]
        case .threeColumns: return (0..<3).map { UnitRect(Double($0) / 3, 0, 1 / 3, 1) }
        case .fourQuadrants:
            return [UnitRect(0, 0, 0.5, 0.5), UnitRect(0.5, 0, 0.5, 0.5),
                    UnitRect(0, 0.5, 0.5, 0.5), UnitRect(0.5, 0.5, 0.5, 0.5)]
        case .mainSidebar: return [UnitRect(0, 0, 0.7, 1), UnitRect(0.7, 0, 0.3, 1)]
        case .mainStack:
            return [UnitRect(0, 0, 0.6, 1), UnitRect(0.6, 0, 0.4, 0.5), UnitRect(0.6, 0.5, 0.4, 0.5)]
        case .equalGrid:
            guard count > 0 else { return [] }
            let columns = Int(ceil(sqrt(Double(count))))
            let rows = Int(ceil(Double(count) / Double(columns)))
            return (0..<count).map { index in
                let row = index / columns
                // The last row stretches so no area is wasted.
                let inRow = row == rows - 1 ? count - row * columns : columns
                let column = index - row * columns
                return UnitRect(Double(column) / Double(inRow), Double(row) / Double(rows),
                                1 / Double(inRow), 1 / Double(rows))
            }
        }
    }
}

public enum Geometry {
    public static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }

    public static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    public static func resolve(_ unit: UnitRect, in area: CGRect, gap: CGFloat = 0) -> CGRect {
        let raw = CGRect(x: area.minX + CGFloat(unit.x) * area.width, y: area.minY + CGFloat(unit.y) * area.height,
                         width: CGFloat(unit.w) * area.width, height: CGFloat(unit.h) * area.height)
        return raw.insetBy(dx: min(gap / 2, raw.width / 4), dy: min(gap / 2, raw.height / 4)).integral
    }

    public static func unit(_ frame: CGRect, in area: CGRect) -> UnitRect {
        guard area.width > 0, area.height > 0 else { return UnitRect(0, 0, 1, 1) }
        return UnitRect(Double((frame.minX - area.minX) / area.width), Double((frame.minY - area.minY) / area.height),
                        Double(frame.width / area.width), Double(frame.height / area.height))
    }

    public static func layout(_ preset: LayoutPreset, count: Int, in area: CGRect, gap: CGFloat = 0) -> [CGRect] {
        Array(preset.slots(count: count).prefix(count)).map { resolve($0, in: area, gap: gap) }
    }

    /// Fits a frame inside an area, shrinking only when it is larger than the area.
    public static func clamp(_ frame: CGRect, to area: CGRect) -> CGRect {
        let width = min(frame.width, area.width), height = min(frame.height, area.height)
        let x = min(max(frame.minX, area.minX), area.maxX - width)
        let y = min(max(frame.minY, area.minY), area.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Maps a frame from one area to another, preserving relative position and size.
    public static func map(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        guard from.width > 0, from.height > 0 else { return clamp(frame, to: to) }
        let sx = to.width / from.width, sy = to.height / from.height
        return CGRect(x: to.minX + (frame.minX - from.minX) * sx, y: to.minY + (frame.minY - from.minY) * sy,
                      width: frame.width * sx, height: frame.height * sy)
    }

    public static func boundingBox(_ frames: [CGRect]) -> CGRect {
        frames.reduce(CGRect.null) { $0.union($1) }
    }

    /// The display showing most of the frame, or the nearest one.
    public static func display(for frame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        let best = displays.max { area($0.frame.intersection(frame)) < area($1.frame.intersection(frame)) }
        if let best, area(best.frame.intersection(frame)) > 0 { return best }
        func distance(_ d: DisplayInfo) -> CGFloat { hypot(d.frame.midX - frame.midX, d.frame.midY - frame.midY) }
        return displays.min { distance($0) < distance($1) }
    }

    /// Chooses the frame to restore. When the saved display is missing or changed size, the frame is
    /// mapped proportionally onto the same display's new size, or onto the main display.
    public static func restoredFrame(_ frame: CGRect, savedDisplay: DisplayInfo?, displays: [DisplayInfo]) -> CGRect {
        guard !displays.isEmpty else { return frame }
        guard let saved = savedDisplay else {
            guard let display = display(for: frame, in: displays) else { return frame }
            return ensureReachable(frame, on: display)
        }
        if let same = displays.first(where: { $0.id == saved.id }) {
            if same.visibleFrame == saved.visibleFrame { return ensureReachable(frame, on: same) }
            if same.frame.size == saved.frame.size {
                let moved = frame.offsetBy(dx: same.frame.minX - saved.frame.minX, dy: same.frame.minY - saved.frame.minY)
                return ensureReachable(moved, on: same)
            }
            return clamp(map(frame, from: saved.visibleFrame, to: same.visibleFrame), to: same.visibleFrame).integral
        }
        let target = displays.first(where: \.isMain) ?? displays[0]
        return clamp(map(frame, from: saved.visibleFrame, to: target.visibleFrame), to: target.visibleFrame).integral
    }

    /// Leaves partially off-screen windows alone but pulls back windows the user could not grab.
    public static func ensureReachable(_ frame: CGRect, on display: DisplayInfo) -> CGRect {
        let visible = display.visibleFrame.intersection(frame)
        let titleBarReachable = frame.minY >= display.frame.minY - 1 && frame.minY <= display.visibleFrame.maxY - 24
        if !visible.isNull, visible.width >= 80, titleBarReachable { return frame }
        return clamp(frame, to: display.visibleFrame)
    }

    /// Moves every other member by the same offset.
    public static func linkedMove(others: [CGRect], from old: CGRect, to new: CGRect) -> [CGRect] {
        others.map { $0.offsetBy(dx: new.minX - old.minX, dy: new.minY - old.minY) }
    }

    /// Applies the transform that turned `old` into `new` to the other members, preserving relative geometry.
    public static func linkedResize(others: [CGRect], from old: CGRect, to new: CGRect,
                                    minimum: CGSize = CGSize(width: 200, height: 120)) -> [CGRect] {
        others.map { frame in
            var mapped = map(frame, from: old, to: new)
            mapped.size.width = max(mapped.width, minimum.width)
            mapped.size.height = max(mapped.height, minimum.height)
            return mapped.integral
        }
    }

    /// Scales a set of frames around the group's top-left corner, kept within the area.
    public static func scale(_ frames: [CGRect], by factor: CGFloat, within area: CGRect) -> [CGRect] {
        let box = boundingBox(frames)
        guard !box.isNull, box.width > 0, box.height > 0 else { return frames }
        let limited = min(factor, area.width / box.width, area.height / box.height)
        let target = clamp(CGRect(x: box.minX, y: box.minY, width: box.width * limited, height: box.height * limited), to: area)
        return frames.map { map($0, from: box, to: target).integral }
    }

    /// Converts a bottom-left (AppKit) rect into top-left global coordinates and back.
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
