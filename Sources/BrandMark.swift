import AppKit

/// Original API Tracker artwork: an open credit gauge framing a four-point AI star.
@MainActor enum BrandMark {
    static func draw(in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 18, y: rect.height / 18)
        context.setStrokeColor(NSColor.black.cgColor)
        context.setFillColor(NSColor.black.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let center = CGPoint(x: 9, y: 9)
        // A speedometer-style gauge arc, open at the bottom right.
        context.setLineWidth(1.85)
        context.addArc(
            center: center,
            radius: 6.9,
            startAngle: 214 * .pi / 180,
            endAngle: -34 * .pi / 180,
            clockwise: true
        )
        context.strokePath()

        // Short indicator mark at the open end of the gauge.
        context.setLineWidth(1.85)
        context.move(to: CGPoint(x: 14.4, y: 7.4))
        context.addLine(to: CGPoint(x: 13.4, y: 5.4))
        context.strokePath()

        drawSparkle(in: context, center: center, radius: 3.1, inner: 0.75)
        context.restoreGState()
    }

    private static func drawSparkle(in context: CGContext, center: CGPoint, radius: CGFloat, inner: CGFloat) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: center.y + radius))
        path.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: CGPoint(x: center.x + inner, y: center.y + inner))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: CGPoint(x: center.x + inner, y: center.y - inner))
        path.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: CGPoint(x: center.x - inner, y: center.y - inner))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: CGPoint(x: center.x - inner, y: center.y + inner))
        path.closeSubpath()
        context.addPath(path)
        context.fillPath()
    }

    static func appIconImage(size: CGFloat = 128) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        let inset = size * 0.094
        let tile = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2), xRadius: size * 0.18, yRadius: size * 0.18)
        NSColor.white.setFill(); tile.fill()
        NSColor.black.withAlphaComponent(0.12).setStroke(); tile.lineWidth = max(1, size * 0.005); tile.stroke()
        let markInset = size * 0.254
        draw(in: NSRect(x: markInset, y: markInset, width: size - markInset * 2, height: size - markInset * 2))
        image.unlockFocus()
        return image
    }

    private static var cached: NSImage?
    static func image() -> NSImage {
        if let cached { return cached }
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        for scale in [1, 2, 3] {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18 * scale, pixelsHigh: 18 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            let context = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = context
            draw(in: NSRect(origin: .zero, size: size))
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.isTemplate = true; cached = image
        return image
    }
}
