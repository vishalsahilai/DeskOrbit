import AppKit

/// Draws the PaneHarbor symbol: two overlapping panes held above a harbor curve.
/// The app icon, menu bar icon and in-app logo all come from this code.
public enum BrandMark {
    static let indigo = CGColor(srgbRed: 0.388, green: 0.400, blue: 0.945, alpha: 1)

    /// Draws the symbol in a 100 × 100 space with the origin at the bottom left.
    static func drawSymbol(in context: CGContext, front: CGColor, back: CGColor, bar: CGColor?) {
        func pane(_ rect: CGRect, _ color: CGColor) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 7, cornerHeight: 7, transform: nil))
            context.setFillColor(color); context.fillPath()
        }
        let frontRect = CGRect(x: 14, y: 34, width: 50, height: 38)
        // The back pane is cut around the front one so both stay distinct at 16 px.
        context.saveGState()
        context.addRect(CGRect(x: -100, y: -100, width: 300, height: 300))
        context.addPath(CGPath(roundedRect: frontRect.insetBy(dx: -4.5, dy: -4.5), cornerWidth: 10, cornerHeight: 10, transform: nil))
        context.clip(using: .evenOdd)
        pane(CGRect(x: 38, y: 48, width: 48, height: 38), back)
        context.restoreGState()
        pane(frontRect, front)
        if let bar {
            context.addPath(CGPath(roundedRect: CGRect(x: 21, y: 60, width: 18, height: 5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
            context.setFillColor(bar); context.fillPath()
        }
        context.setLineWidth(8); context.setLineCap(.round); context.setStrokeColor(front)
        context.move(to: CGPoint(x: 14, y: 22))
        context.addCurve(to: CGPoint(x: 86, y: 22), control1: CGPoint(x: 34, y: 8), control2: CGPoint(x: 66, y: 8))
        context.strokePath()
    }

    public static func drawAppIcon(in context: CGContext, size: CGFloat) {
        context.saveGState()
        context.scaleBy(x: size / 1024, y: size / 1024)
        // Standard macOS icon grid: an 824-point tile inside a 1024-point canvas.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * size / 1024), blur: 24 * size / 1024, color: CGColor(gray: 0, alpha: 0.3))
        context.addPath(shape); context.setFillColor(indigo); context.fillPath()
        context.restoreGState()
        context.addPath(shape); context.clip()
        let colors = [CGColor(srgbRed: 0.31, green: 0.27, blue: 0.86, alpha: 1), CGColor(srgbRed: 0.49, green: 0.47, blue: 0.98, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
        }
        context.translateBy(x: 212, y: 212)
        context.scaleBy(x: 6, y: 6)
        drawSymbol(in: context, front: CGColor(gray: 1, alpha: 1), back: CGColor(gray: 1, alpha: 0.55), bar: indigo)
        context.restoreGState()
    }

    public static func menuBarImage(awake: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: awake ? 34 : 18, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.scaleBy(x: 0.18, y: 0.18)
            drawSymbol(in: context, front: .black, back: CGColor(gray: 0, alpha: 0.55), bar: nil)
            context.restoreGState()
            if awake, let cup = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .regular)) {
                cup.draw(in: NSRect(x: 20, y: 4, width: 13, height: 10))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    public static func appIconImage(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            drawAppIcon(in: context, size: size)
            return true
        }
    }
}
