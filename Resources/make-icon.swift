// Draws the Vaulto Island app icon: a Dynamic Island (black capsule) on the Vaulto blue tile,
// showing a "live activity" — the Vaulto brand bulb with the bolt (Resources/brand-glyph.png,
// the same artwork as Vaulto Note) on the left and a green countdown ring on the right.
// The island is the main shape, so it never reads as Vaulto Note (white tile, big bulb) and
// the bulb alone never reads as a brightness control. Tile geometry matches Vaulto Note.
//
//   swift Resources/make-icon.swift Resources/brand-glyph.png <out.iconset>
//   iconutil -c icns <out.iconset> -o Resources/VaultoIsland.icns
import AppKit

let glyphURL = URL(fileURLWithPath: CommandLine.arguments[1])
let out = CommandLine.arguments[2]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

/// The glyph as a white mask: dark pixels of the source become opaque white.
let whiteGlyph: NSImage = {
    let source = NSImage(contentsOf: glyphURL)!
    let n = 1024
    let flat = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: flat)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: n, height: n).fill()
    source.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    NSGraphicsContext.restoreGraphicsState()
    let maskRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32)!
    let src = flat.bitmapData!, dst = maskRep.bitmapData!
    for i in 0..<(n * n) {
        let lum = (Int(src[i * 4]) + Int(src[i * 4 + 1]) + Int(src[i * 4 + 2])) / 3
        let a = UInt8(255 - lum)
        dst[i * 4] = a; dst[i * 4 + 1] = a; dst[i * 4 + 2] = a; dst[i * 4 + 3] = a  // premultiplied white
    }
    let image = NSImage(size: NSSize(width: n, height: n))
    image.addRepresentation(maskRep)
    return image
}()

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let k = s / 1024

    // Tile: Vaulto blue.
    let tile = NSRect(x: 100 * k, y: 100 * k, width: s - 200 * k, height: s - 200 * k)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.2237, yRadius: tile.width * 0.2237)
    let blueTop = NSColor(red: 0.16, green: 0.52, blue: 1.0, alpha: 1)
    let blueBottom = NSColor(red: 0.0, green: 0.30, blue: 0.86, alpha: 1)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 24 * k
    shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    blueTop.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: blueTop, ending: blueBottom)?.draw(in: tilePath, angle: -90)

    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    // The island.
    let height = 250 * k, width = 660 * k
    let pill = NSRect(x: tile.midX - width / 2, y: tile.midY - height / 2, width: width, height: height)
    let pillShadow = NSShadow()
    pillShadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    pillShadow.shadowBlurRadius = 30 * k
    pillShadow.shadowOffset = NSSize(width: 0, height: -12 * k)
    NSGraphicsContext.saveGraphicsState()
    pillShadow.set()
    NSColor.black.setFill()
    NSBezierPath(roundedRect: pill, xRadius: height / 2, yRadius: height / 2).fill()
    NSGraphicsContext.restoreGraphicsState()
    // Left: the brand bulb (its PNG has padding; the bulb is ~53% of the canvas height).
    let bulbBox = NSRect(x: pill.minX + height * 0.30, y: pill.minY + height * 0.10, width: height * 0.7, height: height * 0.8)
    let side = bulbBox.height / 0.53
    whiteGlyph.draw(in: NSRect(x: bulbBox.midX - side / 2, y: bulbBox.midY - side / 2, width: side, height: side),
                    from: .zero, operation: .sourceOver, fraction: 1)
    // Right: a green countdown ring, like the meeting wing.
    let ringD = height * 0.5
    let ring = NSRect(x: pill.maxX - height * 0.32 - ringD, y: pill.midY - ringD / 2, width: ringD, height: ringD)
    let line = height * 0.09
    let track = NSBezierPath(ovalIn: ring.insetBy(dx: line / 2, dy: line / 2))
    track.lineWidth = line
    NSColor.white.withAlphaComponent(0.18).setStroke()
    track.stroke()
    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x: ring.midX, y: ring.midY), radius: ring.width / 2 - line / 2,
                  startAngle: 90, endAngle: -160, clockwise: true)
    arc.lineWidth = line
    arc.lineCapStyle = .round
    NSColor(red: 0.19, green: 0.80, blue: 0.40, alpha: 1).setStroke()
    arc.stroke()
    NSGraphicsContext.restoreGraphicsState()

    NSColor.black.withAlphaComponent(0.10).setStroke()
    tilePath.lineWidth = max(1, 2 * k)
    tilePath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
try! draw(1024).write(to: URL(fileURLWithPath: "\(out)/../icon-1024.png"))
