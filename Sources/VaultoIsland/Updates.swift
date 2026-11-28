import AppKit
import Combine
import ServiceManagement
import Sparkle

/// In-app updates through Sparkle: a signed feed on GitHub Releases, verified ZIPs,
/// and a normal "Install update" window — never a silent install.
/// Feed: https://github.com/dirusanov/vaulto-island/releases/latest/download/appcast.xml
@MainActor
final class UpdateManager: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdateManager()

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = true
    @Published private(set) var isStarted = false

    private var controller: SPUStandardUpdaterController?
    private var subscriptions = Set<AnyCancellable>()

    /// Only a real, installed app checks for updates: not demo/snapshot runs, not dev builds.
    static var isEligible: Bool {
        let env = ProcessInfo.processInfo.environment
        return Bundle.main.bundlePath.hasSuffix(".app")
            && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
            && env.keys.allSatisfy { !$0.hasPrefix("ISLAND_") }
    }

    func start() {
        guard controller == nil, Self.isEligible else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
            .store(in: &subscriptions)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.automaticallyChecksForUpdates = $0 }
            .store(in: &subscriptions)
        do {
            try updater.start()
            isStarted = true
            log("updates: started, feed \(updater.feedURL?.absoluteString ?? "—")")
        } catch {
            log("updates: failed to start — \(error.localizedDescription)")
            self.controller = nil
            subscriptions.removeAll()
        }
    }

    func checkForUpdates() {
        if controller == nil { start() }
        // The updater is a menu-bar app's window: bring it to the front.
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }
}

/// Where the app lives. Running from Downloads or a DMG breaks updates and the login item,
/// so we offer — once — to move it to Applications, like most Mac apps do.
@MainActor
enum AppLocation {
    private static let askedKey = "islet.askedMoveToApplications"

    static func offerMoveIfNeeded() {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let path = bundle.path
        guard path.hasSuffix(".app"),
              !path.hasPrefix("/Applications/"),
              !path.hasPrefix(NSHomeDirectory() + "/Applications/"),
              bundle.deletingLastPathComponent().lastPathComponent != "build",  // developer build
              ProcessInfo.processInfo.environment.keys.allSatisfy({ !$0.hasPrefix("ISLAND_") }),
              !UserDefaults.standard.bool(forKey: askedKey) else { return }
        UserDefaults.standard.set(true, forKey: askedKey)

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Переместить Vaulto Island в «Программы»?", "Move Vaulto Island to Applications?")
        alert.informativeText = L("Так он будет обновляться и запускаться при входе в систему. Приложение перезапустится.",
                                  "That way it can update itself and start when you log in. The app will relaunch.")
        alert.addButton(withTitle: L("Переместить", "Move to Applications"))
        alert.addButton(withTitle: L("Не сейчас", "Not Now"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let target = URL(fileURLWithPath: "/Applications").appendingPathComponent(bundle.lastPathComponent)
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: target.path) {
                try fm.trashItem(at: target, resultingItemURL: nil)
            }
            // App Translocation runs a read-only copy: copy, don't move.
            if path.contains("/AppTranslocation/") {
                try fm.copyItem(at: bundle, to: target)
            } else {
                try fm.moveItem(at: bundle, to: target)
            }
            log("moved to \(target.path)")
            relaunch(at: target)
        } catch {
            let failure = NSAlert(error: error)
            failure.runModal()
        }
    }

    private static func relaunch(at url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// The login item remembers the path it was registered from. After the app moves
    /// (a DMG, Homebrew, a manual drag), point it at the current copy.
    static func refreshLoginItem() {
        let key = "islet.loginItemPath"
        let current = Bundle.main.bundlePath
        guard current.hasSuffix(".app"),
              ProcessInfo.processInfo.environment.keys.allSatisfy({ !$0.hasPrefix("ISLAND_") }),
              SMAppService.mainApp.status == .enabled else { return }
        let stored = UserDefaults.standard.string(forKey: key)
        guard stored != current else { return }
        if stored != nil {
            try? SMAppService.mainApp.unregister()
            do {
                try SMAppService.mainApp.register()
                log("launch at login: moved to \(current)")
            } catch {
                log("launch at login: \(error.localizedDescription)")
            }
        }
        UserDefaults.standard.set(current, forKey: key)
    }
}
