import AppKit

/// «Где это играет?» — по клику на плеер выводит вперёд приложение-источник,
/// а для браузера ещё и переключает на вкладку с этим треком.
///
/// MediaRemote не сообщает адрес вкладки, поэтому вкладку ищем по заголовку: у YouTube,
/// SoundCloud, Яндекс Музыки и т. п. в нём есть название трека. AppleScript запускается
/// отдельным процессом (`osascript`): синхронный NSAppleScript замораживал остров на секунды.
/// Первый раз macOS спросит разрешение «управлять браузером»; без него просто откроем браузер.
enum MediaSource {
    /// Браузеры со словарём AppleScript как у Chrome (windows → tabs, active tab index).
    static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.brave.Browser.beta", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", "com.operasoftware.Opera", "ru.yandex.desktop.yandex-browser",
    ]
    static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]

    /// Приложение, которому принадлежит медиа-сессия (вкладки браузера играют из helper-процессов).
    static func owner(of now: NowPlaying) -> String {
        let id = now.parentBundleID ?? now.bundleID
        if id.hasPrefix("com.apple.WebKit") { return "com.apple.Safari" }
        return id
    }

    @MainActor static func appName(of now: NowPlaying) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner(of: now))
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    @MainActor static func reveal(_ now: NowPlaying) {
        let app = owner(of: now)
        log("media: reveal \(app) «\(now.title)»")
        guard let script = tabScript(app: app, title: now.title) else {
            activate(app)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        process.terminationHandler = { proc in
            let result = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task { @MainActor in
                log("media: tab search → \(result.isEmpty ? "status \(proc.terminationStatus)" : result)")
                // Вкладка не нашлась или автоматизацию запретили — хотя бы открыть браузер.
                if result != "found" { activate(app) }
            }
        }
        do {
            try process.run()
        } catch {
            activate(app)
        }
    }

    private static func activate(_ bundleID: String) {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Строка для AppleScript: кавычки и обратные слэши экранированы, длина ограничена —
    /// браузер может сократить заголовок вкладки, а начало названия совпадёт всё равно.
    private static func needle(_ title: String) -> String {
        let trimmed = String(title.trimmingCharacters(in: .whitespaces).prefix(60))
        return trimmed.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func tabScript(app: String, title: String) -> String? {
        let needle = needle(title)
        guard !needle.isEmpty else { return nil }
        if chromium.contains(app) {
            return """
            tell application id "\(app)"
              repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                  set i to i + 1
                  if title of t contains "\(needle)" then
                    set active tab index of w to i
                    set index of w to 1
                    activate
                    return "found"
                  end if
                end repeat
              end repeat
            end tell
            return "none"
            """
        }
        if safari.contains(app) {
            return """
            tell application id "\(app)"
              repeat with w in windows
                repeat with t in tabs of w
                  if name of t contains "\(needle)" then
                    set current tab of w to t
                    set index of w to 1
                    activate
                    return "found"
                  end if
                end repeat
              end repeat
            end tell
            return "none"
            """
        }
        return nil
    }
}
