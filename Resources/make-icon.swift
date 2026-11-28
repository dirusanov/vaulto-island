// Draws the Vaulto Island app icon in the Vaulto family style (same tile as Vaulto Note:
// white rounded square on Apple's icon grid, bold black line glyph). The glyph is a MacBook
// whose notch has grown into the island, with the Vaulto bolt inside it.
//
//   swift Resources/make-icon.swift <out.iconset>   (then: iconutil -c icns <out.iconset>)
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

/// Vaulto bolt (from the Vaulto logo), in a unit box, y up.
func boltPath(in r: NSRect) -> NSBezierPath {
    let pts: [(CGFloat, CGFloat)] = [(0.50, 1.00), (0.92, 0.90), (0.62, 0.56), (0.98, 0.56),
                                     (0.20, 0.00), (0.45, 0.42), (0.06, 0.42)]
    let p = NSBezierPath()
    for (i, (x, y)) in pts.enumerated() {
        let pt = NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
        i == 0 ? p.move(to: pt) : p.line(to: pt)
    }
    p.close()
    p.lineJoinStyle = .round
    return p
}

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.shouldAntialias = true

    // Tile: identical geometry to Vaulto Note (824/1024 rounded square, soft shadow, sheen).
    let inset = s * 100 / 1024
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.2237, yRadius: tile.width * 0.2237)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 24 / 1024
    shadow.shadowOffset = NSSize(width: 0, height: -s * 10 / 1024)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.white.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(white: 0.93, alpha: 1))?.draw(in: tilePath, angle: -90)
    NSColor.black.withAlphaComponent(0.08).setStroke()
    tilePath.lineWidth = max(1, s * 2 / 1024)
    tilePath.stroke()

    // Glyph: same stroke weight and footprint as the Vaulto bulb (~4% stroke, ~half the tile).
    let u = tile.width
    let line = u * 0.042
    NSColor.black.set()

    // Screen.
    let screen = NSRect(x: tile.midX - u * 0.25, y: tile.minY + u * 0.36, width: u * 0.50, height: u * 0.34)
    let screenPath = NSBezierPath(roundedRect: screen, xRadius: u * 0.045, yRadius: u * 0.045)
    screenPath.lineWidth = line
    screenPath.stroke()

    // Base of the MacBook.
    let base = NSRect(x: tile.midX - u * 0.31, y: screen.minY - line / 2 - u * 0.07, width: u * 0.62, height: u * 0.045)
    NSBezierPath(roundedRect: base, xRadius: base.height / 2, yRadius: base.height / 2).fill()

    // Island hanging from the top edge, with the bolt knocked out of it.
    let island = NSRect(x: tile.midX - u * 0.14, y: screen.maxY - u * 0.125, width: u * 0.28, height: u * 0.125)
    NSBezierPath(roundedRect: island, xRadius: island.height / 2, yRadius: island.height / 2).fill()
    let boltBox = NSRect(x: island.midX - u * 0.035, y: island.minY + u * 0.02, width: u * 0.07, height: island.height - u * 0.04)
    NSColor.white.setFill()
    boltPath(in: boltBox).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
