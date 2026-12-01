import AppKit
import ServiceManagement

enum Branding {
    /// Menu bar glyph: a screen with the island hanging from its notch and the Vaulto bolt
    /// knocked out of the island. (A bare bulb here read as a brightness control.) — the app icon's glyph without the base. A template image,
    /// so macOS tints it for light and dark menu bars.
    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 1.25, width: 17.5, height: 13.5), xRadius: 3, yRadius: 3)
            screen.lineWidth = 1.5
            screen.stroke()
            let island = NSRect(x: 4.5, y: 7.6, width: 11, height: 7.2)
            NSBezierPath(roundedRect: island, xRadius: 3.2, yRadius: 3.2).fill()
            NSGraphicsContext.current?.compositingOperation = .clear
            bolt(in: NSRect(x: 8.3, y: 8.6, width: 3.6, height: 5.2)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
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
