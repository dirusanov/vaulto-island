// Places island snapshots on a desktop-like backdrop for the README.
//
//   swift scripts/compose.swift shot <island.png> <out.png>
//   swift scripts/compose.swift banner <expanded.png> <compact.png> <out.png>
//
// Snapshots come from the app's demo mode (see scripts/make-docs.sh), so no real
// calendar data ever lands in the repository.
import AppKit

let args = CommandLine.arguments
func load(_ path: String) -> NSBitmapImageRep {
    guard let data = FileManager.default.contents(atPath: path), let rep = NSBitmapImageRep(data: data) else {
        fatalError("cannot read \(path)")
    }
    rep.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)  // work in pixels
    return rep
}

/// Height of the non-transparent part (island + shadow), in pixels from the top.
func contentHeight(_ rep: NSBitmapImageRep) -> Int {
    var last = 0
    for y in 0..<rep.pixelsHigh {
        for x in stride(from: 0, to: rep.pixelsWide, by: 4) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.03 {
            last = y
            break
        }
    }
    return last + 1
}

func render(width: Int, height: Int, _ draw: (CGRect) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func backdrop(_ rect: CGRect, islandWidth: CGFloat = 1200) {
    NSGradient(colors: [NSColor(red: 0.03, green: 0.05, blue: 0.13, alpha: 1),
                        NSColor(red: 0.02, green: 0.20, blue: 0.55, alpha: 1),
                        NSColor(red: 0.30, green: 0.18, blue: 0.62, alpha: 1)])!
        .draw(in: rect, angle: -35)
    // soft light blobs, like a macOS wallpaper
    for (cx, cy, r, color) in [(0.15, 0.2, 0.55, NSColor(red: 0.0, green: 0.42, blue: 1.0, alpha: 0.35)),
                               (0.85, 0.75, 0.5, NSColor(red: 0.62, green: 0.3, blue: 0.95, alpha: 0.3))] {
        let radius = rect.width * r
        let center = CGPoint(x: rect.width * cx, y: rect.height * cy)
        NSGradient(colors: [color, color.withAlphaComponent(0)])!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    // menu bar (24 pt)
    let bar = CGRect(x: 0, y: rect.height - 48, width: rect.width, height: 48)
    NSColor(white: 0, alpha: 0.28).setFill()
    bar.fill()
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold),
                                                .foregroundColor: NSColor(white: 1, alpha: 0.92)]
    let dim: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .regular),
                                              .foregroundColor: NSColor(white: 1, alpha: 0.85)]
    var x: CGFloat = 40
    for (i, item) in ["Finder", "File", "Edit", "View", "Go", "Window"].enumerated() {
        let s = NSAttributedString(string: item, attributes: i == 0 ? attrs : dim)
        guard x + s.size().width < rect.midX - islandWidth / 2 - 24 else { break }
        s.draw(at: CGPoint(x: x, y: bar.minY + 8))
        x += s.size().width + 36
    }
    let clock = NSAttributedString(string: "Fri 28 Nov  9:41", attributes: dim)
    if rect.width - clock.size().width - 40 > rect.midX + islandWidth / 2 + 24 { clock.draw(at: CGPoint(x: rect.width - clock.size().width - 40, y: bar.minY + 8)) }
}

/// Width of the visible island (opaque black pixels in the first row below the top).
func islandWidth(_ rep: NSBitmapImageRep) -> CGFloat {
    let y = 20
    var minX = rep.pixelsWide, maxX = 0
    for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.9 {
        minX = min(minX, x); maxX = max(maxX, x)
    }
    return maxX > minX ? CGFloat(maxX - minX) : CGFloat(rep.pixelsWide)
}

func place(_ island: NSBitmapImageRep, centerX: CGFloat, top: CGFloat, height: Int) {
    let w = CGFloat(island.pixelsWide)
    let src = CGRect(x: 0, y: CGFloat(island.pixelsHigh - height), width: w, height: CGFloat(height))
    let dst = CGRect(x: centerX - w / 2, y: top - CGFloat(height), width: w, height: CGFloat(height))
    island.draw(in: dst, from: src, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
}

func save(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
}

switch args.dropFirst().first {
case "shot":
    let island = load(args[2])
    let h = contentHeight(island) + 24
    let width = args.count > 4 ? Int(args[4]) ?? 1800 : 1800
    let out = render(width: width, height: max(h + 40, 220)) { rect in
        backdrop(rect, islandWidth: islandWidth(island))
        place(island, centerX: rect.midX, top: rect.maxY, height: h)
    }
    save(out, args[3])
case "banner":
    let expanded = load(args[2]), compact = load(args[3])
    let out = render(width: 2560, height: 1280) { rect in
        backdrop(rect, islandWidth: islandWidth(expanded))
        place(expanded, centerX: rect.midX, top: rect.maxY, height: contentHeight(expanded) + 24)
        // title block
        let title = NSAttributedString(string: "Vaulto Island", attributes: [
            .font: NSFont.systemFont(ofSize: 120, weight: .bold), .foregroundColor: NSColor.white])
        let tagline = NSAttributedString(string: "A free, open-source Dynamic Island for your MacBook notch", attributes: [
            .font: NSFont.systemFont(ofSize: 50, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.78)])
        let pills = NSAttributedString(string: "Meetings  ·  Music  ·  System  ·  Camera mirror", attributes: [
            .font: NSFont.systemFont(ofSize: 38, weight: .semibold), .foregroundColor: NSColor(red: 0.55, green: 0.75, blue: 1, alpha: 1)])
        title.draw(at: CGPoint(x: rect.midX - title.size().width / 2, y: 250))
        tagline.draw(at: CGPoint(x: rect.midX - tagline.size().width / 2, y: 170))
        pills.draw(at: CGPoint(x: rect.midX - pills.size().width / 2, y: 95))
        _ = compact
    }
    save(out, args[4])
default:
    print("usage: compose.swift shot|banner …")
    exit(1)
}
