// Renders every raster asset from the drawing code in BrandMark.swift.
// Usage: generate-assets <repository root>
import AppKit

@main
enum GenerateAssets {
    static func write(_ size: CGSize, to path: String, _ draw: (CGContext) -> Void) throws {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(context)
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    static func text(_ string: String, _ point: CGPoint, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]).draw(at: point)
    }

    static func icon(_ context: CGContext, _ rect: CGRect) {
        context.saveGState(); context.translateBy(x: rect.minX, y: rect.minY); BrandMark.drawAppIcon(in: context, size: rect.width); context.restoreGState()
    }

    static func main() throws {
        let root = CommandLine.arguments[1]
        let set = "\(root)/App/Assets.xcassets/AppIcon.appiconset", iconset = "\(root)/build/AppIcon.iconset"
        var images: [String] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png", pixels = CGFloat(points * scale)
                for folder in [set, iconset] { try write(CGSize(width: pixels, height: pixels), to: "\(folder)/\(name)") { BrandMark.drawAppIcon(in: $0, size: pixels) } }
                images.append(#"    {"filename": "\#(name)", "idiom": "mac", "scale": "\#(scale)x", "size": "\#(points)x\#(points)"}"#)
            }
        }
        let info = #""info": {"author": "xcode", "version": 1}"#
        try Data("{\n  \"images\": [\n\(images.joined(separator: ",\n"))\n  ],\n  \(info)\n}\n".utf8).write(to: URL(fileURLWithPath: "\(set)/Contents.json"))
        try Data("{\n  \(info)\n}\n".utf8).write(to: URL(fileURLWithPath: "\(root)/App/Assets.xcassets/Contents.json"))

        let art = "\(root)/assets/artwork"
        try write(CGSize(width: 1024, height: 1024), to: "\(art)/icon-1024.png") { BrandMark.drawAppIcon(in: $0, size: 1024) }
        try write(CGSize(width: 256, height: 256), to: "\(art)/logo.png") { BrandMark.drawAppIcon(in: $0, size: 256) }
        for scale in [1, 2] {
            let pixels = CGFloat(18 * scale)
            try write(CGSize(width: pixels, height: pixels), to: "\(art)/menubar\(scale == 2 ? "@2x" : "").png") { context in
                context.scaleBy(x: pixels / 100, y: pixels / 100)
                BrandMark.drawSymbol(in: context, front: .black, back: CGColor(gray: 0, alpha: 0.55), bar: nil)
            }
        }

        let ink = NSColor(srgbRed: 0.10, green: 0.10, blue: 0.20, alpha: 1), quiet = NSColor(srgbRed: 0.36, green: 0.37, blue: 0.48, alpha: 1)
        for (name, size) in [("banner", CGSize(width: 1600, height: 480)), ("social-preview", CGSize(width: 1280, height: 640))] {
            try write(size, to: "\(art)/\(name).png") { context in
                context.setFillColor(CGColor(srgbRed: 0.945, green: 0.945, blue: 0.992, alpha: 1)); context.fill(CGRect(origin: .zero, size: size))
                // Panes above their orbit line on the right.
                let base = CGPoint(x: size.width * 0.66, y: size.height * 0.30)
                for (dx, dy, w, h, alpha) in [(200.0, 90.0, 260.0, 170.0, 0.18), (105.0, 45.0, 260.0, 170.0, 0.4), (0.0, 0.0, 270.0, 178.0, 1.0)] {
                    let rect = CGRect(x: base.x + dx * 0.75, y: base.y + dy, width: w * 0.9, height: h)
                    context.addPath(CGPath(roundedRect: rect, cornerWidth: 18, cornerHeight: 18, transform: nil))
                    context.setFillColor(CGColor(srgbRed: 0.388, green: 0.4, blue: 0.945, alpha: alpha)); context.fillPath()
                }
                context.addPath(CGPath(roundedRect: CGRect(x: base.x + 24, y: base.y + 140, width: 90, height: 14), cornerWidth: 7, cornerHeight: 7, transform: nil))
                context.setFillColor(CGColor(gray: 1, alpha: 0.9)); context.fillPath()
                context.setStrokeColor(BrandMark.indigo); context.setLineWidth(16); context.setLineCap(.round)
                context.move(to: CGPoint(x: base.x, y: base.y - 44))
                context.addCurve(to: CGPoint(x: base.x + 384, y: base.y - 44), control1: CGPoint(x: base.x + 110, y: base.y - 104), control2: CGPoint(x: base.x + 274, y: base.y - 104)); context.strokePath()
                let middle = size.height / 2
                icon(context, CGRect(x: 70, y: middle - 90, width: 180, height: 180))
                text("DeskOrbit", CGPoint(x: 275, y: middle - 14), 84, .bold, ink)
                text("Switch tasks. Keep your place.", CGPoint(x: 280, y: middle - 66), 36, .regular, quiet)
            }
        }
        try write(CGSize(width: 640, height: 128), to: "\(art)/download-button.png") { context in
            context.scaleBy(x: 2, y: 2)
            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 320, height: 64), cornerWidth: 16, cornerHeight: 16, transform: nil))
            context.setFillColor(BrandMark.indigo); context.fillPath()
            context.setStrokeColor(CGColor(gray: 1, alpha: 1)); context.setLineWidth(3.5); context.setLineCap(.round); context.setLineJoin(.round)
            context.move(to: CGPoint(x: 44, y: 46)); context.addLine(to: CGPoint(x: 44, y: 26)); context.move(to: CGPoint(x: 35, y: 34)); context.addLine(to: CGPoint(x: 44, y: 25)); context.addLine(to: CGPoint(x: 53, y: 34))
            context.move(to: CGPoint(x: 33, y: 17)); context.addLine(to: CGPoint(x: 55, y: 17)); context.strokePath()
            text("Download for macOS", CGPoint(x: 74, y: 19), 22, .semibold, .white)
        }
        for scale in [1, 2] {
            try write(CGSize(width: 600 * scale, height: 380 * scale), to: "\(art)/dmg-background\(scale == 2 ? "@2x" : "").png") { context in
                context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                context.setFillColor(CGColor(srgbRed: 0.965, green: 0.965, blue: 0.992, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 600, height: 380))
                text("Drag DeskOrbit to Applications", CGPoint(x: 172, y: 318), 17, .medium, ink)
                context.setStrokeColor(BrandMark.indigo); context.setLineWidth(5); context.setLineCap(.round); context.setLineJoin(.round)
                context.move(to: CGPoint(x: 262, y: 200)); context.addLine(to: CGPoint(x: 338, y: 200)); context.move(to: CGPoint(x: 322, y: 216)); context.addLine(to: CGPoint(x: 338, y: 200)); context.addLine(to: CGPoint(x: 322, y: 184)); context.strokePath()
            }
        }
    }
}
