import AppKit
import ServiceManagement

enum Branding {
    /// Menu bar glyph: the top of a MacBook screen with the island hanging from the notch
    /// and the Vaulto dot inside it. A template image, so macOS tints it for light/dark bars.
    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { _ in
            NSColor.black.set()
            // Screen: rounded outline, open at the bottom like a display edge.
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 17, height: 13), xRadius: 3.5, yRadius: 3.5)
            screen.lineWidth = 1.5
            screen.stroke()
            // Island: a solid pill hanging from the top edge.
            NSBezierPath(roundedRect: NSRect(x: 5, y: 1.5, width: 10, height: 5), xRadius: 2.5, yRadius: 2.5).fill()
            // Vaulto dot: cut out of the pill, so it reads at 16 pt.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: NSRect(x: 6.6, y: 2.8, width: 2.4, height: 2.4)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Vaulto Island"
        return image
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
