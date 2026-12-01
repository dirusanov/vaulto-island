// Draws the Vaulto Island app icon: the Vaulto brand glyph (light bulb with a bolt, the same
// artwork as Vaulto Note — Resources/brand-glyph.png) in white on a dark tile with a notch at
// the top edge. Same tile geometry as Vaulto Note (824/1024 rounded square, soft shadow), dark
// because the island is black: the family glyph, and at a glance "the notch one".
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

    let tile = NSRect(x: 100 * k, y: 100 * k, width: s - 200 * k, height: s - 200 * k)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.2237, yRadius: tile.width * 0.2237)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 24 * k
    shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(white: 0.17, alpha: 1), ending: NSColor(white: 0.03, alpha: 1))?.draw(in: tilePath, angle: -90)

    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    // The notch: a pure-black island hanging from the top edge.
    let notch = NSRect(x: tile.midX - 120 * k, y: tile.maxY - 70 * k, width: 240 * k, height: 110 * k)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: notch, xRadius: 55 * k, yRadius: 55 * k).fill()
    // The brand glyph (its PNG has generous padding), nudged down to balance the notch.
    whiteGlyph.draw(in: tile.insetBy(dx: -40 * k, dy: -40 * k).offsetBy(dx: 0, dy: -30 * k),
                    from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.10).setStroke()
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
