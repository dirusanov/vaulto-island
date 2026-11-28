// Draws the Vaulto Island icon: a dark squircle with the island and a Vaulto-blue dot. Запуск: swift Resources/make-icon.swift <out.iconset>
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(colors: [NSColor(white: 0.16, alpha: 1), NSColor(white: 0.04, alpha: 1)])!.draw(in: shape, angle: -90)
    // остров
    let w = body.width * 0.56, h = body.width * 0.17
    let island = NSRect(x: body.midX - w / 2, y: body.maxY - body.height * 0.3 - h, width: w, height: h)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: island.insetBy(dx: -s * 0.012, dy: -s * 0.012), xRadius: h, yRadius: h).fill()
    NSColor(white: 1, alpha: 0.10).setStroke()
    let outline = NSBezierPath(roundedRect: island, xRadius: h / 2, yRadius: h / 2)
    outline.lineWidth = max(1, s * 0.006); outline.stroke()
    // крылья: точка и биты
    NSColor(calibratedRed: 0.0, green: 0.45, blue: 1.0, alpha: 1).setFill()
    let dot = h * 0.42
    NSBezierPath(ovalIn: NSRect(x: island.minX + h * 0.38, y: island.midY - dot / 2, width: dot, height: dot)).fill()
    NSColor.white.setFill()
    let barW = h * 0.12
    for (i, k) in [0.45, 0.8, 0.6].enumerated() {
        let bh = h * 0.6 * k
        NSBezierPath(roundedRect: NSRect(x: island.maxX - h * 0.9 + CGFloat(i) * barW * 2, y: island.midY - bh / 2, width: barW, height: bh),
                     xRadius: barW / 2, yRadius: barW / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
