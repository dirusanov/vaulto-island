import AppKit
import ServiceManagement

enum Branding {
    /// Menu bar glyph: the Vaulto brand bulb with the bolt (same mark as the app icon and Vaulto Note).
    /// Vaulto Note's own menu bar icon is a waveform, so the two never look alike. Template image,
    /// so macOS tints it for light and dark menu bars.
    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let cx: CGFloat = 9, cy: CGFloat = 11.2, r: CGFloat = 5.3
            let shoulder = 38 * CGFloat.pi / 180
            let glass = NSBezierPath()
            glass.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: 218, endAngle: -38, clockwise: true)
            glass.curve(to: NSPoint(x: cx + 2.2, y: 4.9), controlPoint1: NSPoint(x: cx + 2.9, y: 7.6),
                        controlPoint2: NSPoint(x: cx + 2.2, y: 6.2))
            glass.line(to: NSPoint(x: cx - 2.2, y: 4.9))
            glass.curve(to: NSPoint(x: cx - r * cos(shoulder), y: cy - r * sin(shoulder)),
                        controlPoint1: NSPoint(x: cx - 2.2, y: 6.2), controlPoint2: NSPoint(x: cx - 2.9, y: 7.6))
            glass.lineWidth = 1.4
            glass.lineJoinStyle = .round
            glass.stroke()
            // Base.
            NSBezierPath(roundedRect: NSRect(x: cx - 2.25, y: 1.6, width: 4.5, height: 3.4), xRadius: 1.8, yRadius: 1.8).fill()
            // Bolt.
            let points: [(CGFloat, CGFloat)] = [(9.9, 15.0), (11.3, 14.6), (10.2, 12.4), (11.7, 12.3), (8.2, 7.6), (9.3, 10.9), (7.7, 11.0)]
            let bolt = NSBezierPath()
            for (index, point) in points.enumerated() {
                let p = NSPoint(x: point.0, y: point.1)
                index == 0 ? bolt.move(to: p) : bolt.line(to: p)
            }
            bolt.close()
            bolt.lineJoinStyle = .round
            bolt.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Vaulto Island"
        return image
    }

    /// The Vaulto bolt in a box (y up) — same shape as in the app icon.
    static func bolt(in r: NSRect) -> NSBezierPath {
        let pts: [(CGFloat, CGFloat)] = [(0.50, 1.00), (0.92, 0.90), (0.62, 0.56), (0.98, 0.56),
                                         (0.20, 0.00), (0.45, 0.42), (0.06, 0.42)]
        let path = NSBezierPath()
        for (index, (x, y)) in pts.enumerated() {
            let point = NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
            index == 0 ? path.move(to: point) : path.line(to: point)
        }
        path.close()
        return path
    }

    /// Open at login by default — once, on the first launch of a real app bundle.
    /// If the user turns it off later, we never turn it back on.
    @MainActor static func enableLaunchAtLoginOnFirstRun() {
        let key = "islet.loginItemDefaultApplied"
        let env = ProcessInfo.processInfo.environment
        guard !UserDefaults.standard.bool(forKey: key),
              Bundle.main.bundlePath.hasSuffix(".app"),
              env.keys.allSatisfy({ !$0.hasPrefix("ISLAND_") }) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard SMAppService.mainApp.status != .enabled else { return }
        do {
            try SMAppService.mainApp.register()
            log("launch at login: enabled by default")
        } catch {
            log("launch at login: \(error.localizedDescription)")
        }
    }
}
