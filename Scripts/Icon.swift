import AppKit

// Two terminal strokes cut into a midnight tile, at the native sizes required by iconutil.
func icon(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let tile = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 192, yRadius: 192)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -13), blur: 22, color: NSColor.black.withAlphaComponent(0.23).cgColor)
    NSColor(srgbRed: 0.105, green: 0.126, blue: 0.20, alpha: 1).setFill()
    tile.fill()
    ctx.restoreGState()
    let orbit = NSBezierPath()
    let endpoint: CGFloat = 67 * .pi / 180
    orbit.appendArc(withCenter: CGPoint(x: 512, y: 512), radius: 282, startAngle: 67, endAngle: 316, clockwise: false)
    orbit.curve(to: CGPoint(x: 512 + 282 * cos(endpoint), y: 512 + 282 * sin(endpoint)),
                controlPoint1: CGPoint(x: 432, y: 255), controlPoint2: CGPoint(x: 350, y: 659))
    orbit.close()
    NSColor.white.setFill()
    orbit.fill()
    let caret = NSBezierPath()
    caret.move(to: CGPoint(x: 608, y: 633))
    caret.line(to: CGPoint(x: 713, y: 538))
    caret.line(to: CGPoint(x: 608, y: 443))
    caret.lineWidth = 66
    caret.lineJoinStyle = .round
    caret.lineCapStyle = .round
    NSColor(srgbRed: 0.48, green: 0.84, blue: 1.0, alpha: 1).setStroke()
    caret.stroke()
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for length in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let name = "icon_\(length)x\(length)" + (multiplier == 2 ? "@2x" : "") + ".png"
        try icon(length * multiplier).write(to: folder.appendingPathComponent(name))
    }
}
