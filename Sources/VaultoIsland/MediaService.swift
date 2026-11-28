import AppKit
import Foundation

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var bundleID: String
    var parentBundleID: String?
    var pid: Int32?
    var playing: Bool
    var elapsed: Double
    var duration: Double
    var receivedAt: Date = Date()
    var artwork: NSImage?

    var id: String { "\(bundleID)|\(title)|\(artist)" }
}

/// Now Playing через MediaRemoteAdapter (BSD-3, ungive/mediaremote-adapter).
/// Главное отличие от boringNotch: мы не просто рисуем то, что пришло, а проверяем,
/// что источник ещё жив — по PID медиа-сессии, по запущенному приложению и по тому,
/// что пришло пустым payload.
@MainActor
final class MediaService: ObservableObject {
    static let shared = MediaService()

    @Published private(set) var nowPlaying: NowPlaying?
    /// `ISLAND_MEDIA_TRACE=1` — журнал каждого сообщения от macOS (для разбора «пропал плеер»).
    static let trace = ProcessInfo.processInfo.environment["ISLAND_MEDIA_TRACE"] != nil
    @Published private(set) var adapterRunning = false

    /// Крылья в свёрнутом виде показываем только пока реально играет.
    var isPlaying: Bool { nowPlaying?.playing == true }

    private var process: Process?
    private var stdoutBuffer = Data()
    private var livenessTimer: Timer?
    private var terminateObserver: NSObjectProtocol?
    private var staleSince: Date?
    private var lastElapsedSample: (elapsed: Double, at: Date)?
    private var lastArtworkKey: String?
    private var lastPublish: Date = .distantPast
    private var restarts = 0

    func start() {
        reapStaleAdapters()
        launchStream()

        livenessTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkLiveness() }
        }

        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            Task { @MainActor in
                guard let current = self?.nowPlaying else { return }
                if current.bundleID == bundleID || current.parentBundleID == bundleID {
                    self?.clear(reason: "приложение \(bundleID) закрыто")
                }
            }
        }
    }

    func stop() {
        if let livenessTimer { livenessTimer.invalidate() }
        if let terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminateObserver)
        }
        if let process, process.isRunning {
            log("media: останавливаю адаптер \(process.processIdentifier)")
            process.terminate()
        }
        process = nil
    }

    /// Приложение могли убить (или оно упало) — тогда perl-адаптер остаётся сиротой с ppid=1.
    private func reapStaleAdapters() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid,ppid,command"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        let bundlePath = Bundle.main.bundlePath
        guard let text = String(data: data, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            guard line.contains("mediaremote-adapter.pl"), line.contains(bundlePath) else { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count > 1, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            guard ppid == 1 else { continue }
            kill(pid, SIGTERM)
            log("media: убит осиротевший адаптер \(pid)")
        }
    }

    // MARK: - Adapter process

    private var adapterPaths: (script: String, framework: String)? {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let frameworks = Bundle.main.privateFrameworksPath else { return nil }
        let framework = frameworks + "/MediaRemoteAdapter.framework"
        guard FileManager.default.fileExists(atPath: framework) else { return nil }
        return (script.path, framework)
    }

    private func launchStream() {
        guard let paths = adapterPaths else {
            log("media: адаптер не найден в бандле")
            adapterRunning = false
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [
            paths.script, paths.framework, "stream",
            "--no-diff", "--debounce=150"
        ]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.consume(data) }
        }
        proc.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self else { return }
                log("media: адаптер завершился (\(finished.terminationStatus))")
                self.adapterRunning = false
                self.clear(reason: "адаптер остановлен")
                guard self.restarts < 5 else { return }
                self.restarts += 1
                try? await Task.sleep(for: .seconds(5))
                self.launchStream()
            }
        }
        do {
            try proc.run()
            process = proc
            adapterRunning = true
            log("media: адаптер запущен, pid \(proc.processIdentifier)")
        } catch {
            log("media: адаптер не стартовал: \(error.localizedDescription)")
            adapterRunning = false
        }
    }

    func send(_ commandID: Int) {
        guard let paths = adapterPaths else { return }
        let script = paths.script, framework = paths.framework
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            // Бандл-версия адаптера не понимает `--force` («Too many arguments», exit 1),
            // поэтому передаём только id команды и проверяем код возврата.
            proc.arguments = [script, framework, "send", String(commandID)]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            Task { @MainActor in
                let status = proc.terminationStatus
                log("media: send \(commandID) → \(status)\(status == 0 ? "" : " (команда не поддерживается плеером)")")
            }
        }
    }

    // MRMediaRemoteCommand: 2 = togglePlayPause, 4 = nextTrack, 5 = previousTrack
    func togglePlayPause() { send(2) }
    func nextTrack() { sendChecked(4) }
    func previousTrack() { sendChecked(5) }

    /// Плеер не отреагировал на «следующий/предыдущий». Так бывает в браузере: команда
    /// доходит, но сайт её молча игнорирует (YouTube на одиночном видео). Карточка
    /// показывает подсказку «откройте вкладку», а не делает вид, что всё сработало.
    @Published private(set) var ignoredCommand = false
    private var ignoredTask: Task<Void, Never>?

    /// Отправить команду и через 1,5 с спросить у macOS свежее состояние: сменился трек
    /// или (для «предыдущего») позиция ушла в начало — значит, сработало.
    private func sendChecked(_ commandID: Int) {
        guard let paths = adapterPaths, let before = nowPlaying else { return send(commandID) }
        send(commandID)
        let script = paths.script, framework = paths.framework
        let beforeTitle = before.title
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            proc.arguments = [script, framework, "get", "--now"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = FileHandle.nullDevice
            guard (try? proc.run()) != nil else { return }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let title = info["title"] as? String ?? ""
            let position = info["elapsedTimeNow"] as? Double ?? .greatestFiniteMagnitude
            let worked = title != beforeTitle || (commandID == 5 && position < 4)
            Task { @MainActor in
                log("media: команда \(commandID) \(worked ? "сработала" : "проигнорирована плеером")")
                guard !worked, self.nowPlaying?.title == beforeTitle else { return }
                self.showIgnored()
            }
        }
    }

    func showIgnored(seconds: Double = 4) {
        ignoredTask?.cancel()
        ignoredCommand = true
        ignoredTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self.ignoredCommand = false
        }
    }

    // MARK: - Stream parsing

    private func consume(_ data: Data) {
        stdoutBuffer.append(data)
        while let index = stdoutBuffer.firstIndex(of: 0x0A) {
            let line = stdoutBuffer[stdoutBuffer.startIndex..<index]
            stdoutBuffer = stdoutBuffer[stdoutBuffer.index(after: index)...]
            handle(line: Data(line))
        }
    }

    private func handle(line: Data) {
        guard !line.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any] else { return }

        if Self.trace {
            log("media trace: \(payload.isEmpty ? "EMPTY" : "playing=\(payload["playing"] ?? "nil") elapsed=\(payload["elapsedTime"] ?? "nil") title=\((payload["title"] as? String)?.prefix(30) ?? "nil") pid=\(payload["processIdentifier"] ?? "nil")")")
        }
        guard !payload.isEmpty else {
            // Штатный сигнал «ничего не играет». macOS отдаёт его с задержкой,
            // поэтому ждём пару секунд, чтобы не мигало при смене трека.
            if staleSince == nil { staleSince = Date() }
            return
        }
        staleSince = nil

        let playing = payload["playing"] as? Bool ?? false
        let elapsed = payload["elapsedTime"] as? Double ?? 0
        let next = NowPlaying(
            title: payload["title"] as? String ?? "",
            artist: payload["artist"] as? String ?? "",
            album: payload["album"] as? String ?? "",
            bundleID: payload["bundleIdentifier"] as? String ?? "",
            parentBundleID: payload["parentApplicationBundleIdentifier"] as? String,
            pid: (payload["processIdentifier"] as? NSNumber)?.int32Value,
            playing: playing,
            elapsed: elapsed,
            duration: payload["duration"] as? Double ?? 0
        )
        guard !next.title.isEmpty || !next.artist.isEmpty else {
            if staleSince == nil { staleSince = Date() }
            return
        }

        if next.id != nowPlaying?.id {
            log("media: «\(next.title)» — \(next.artist) [\(next.bundleID) pid=\(next.pid.map(String.init) ?? "?")]")
            lastElapsedSample = nil
            lastArtworkKey = nil
        }
        if playing { lastElapsedSample = (elapsed, Date()) }

        let artworkText = payload["artworkData"] as? String
        let artworkKey = artworkText.map { "\($0.count)-\($0.prefix(32))-\($0.suffix(32))" }
        let artworkChanged = artworkKey != nil && artworkKey != lastArtworkKey
        let sameTrack = nowPlaying?.id == next.id
        let sameState = nowPlaying?.playing == next.playing

        // Поток присылает полный payload на каждое изменение прогресса (~150 мс).
        // Перерисовывать панель из-за этого незачем: прогресс мы считаем локально
        // от receivedAt, поэтому тикающие обновления отбрасываем.
        if sameTrack, sameState, !artworkChanged,
           Date().timeIntervalSince(lastPublish) < 3 {
            return
        }
        lastPublish = Date()

        // Обложка/превью: приходит в base64, декодируем только когда она правда изменилась,
        // и не на главном потоке — иначе видео с частыми обновлениями подвешивает UI.
        if let artworkText, let artworkKey {
            let keep = nowPlaying?.artwork
            nowPlaying = next
            nowPlaying?.artwork = keep
            if artworkKey != lastArtworkKey {
                lastArtworkKey = artworkKey
                decodeArtwork(artworkText, for: next.id)
            }
        } else {
            nowPlaying = next
        }
    }

    private func decodeArtwork(_ base64: String, for trackID: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  let image = NSImage(data: data) else { return }
            Task { @MainActor in
                guard let self, self.nowPlaying?.id == trackID else { return }
                self.nowPlaying?.artwork = image
                log("media: обложка \(Int(image.size.width))x\(Int(image.size.height))")
            }
        }
    }

    // MARK: - Liveness: главное, чего не хватает boringNotch

    /// Сколько ждать «залипшую паузу» прежде чем спрятать карточку; nil — не прятать.
    /// Пока трек на паузе, macOS вообще ничего не присылает, поэтому тишина — это норма,
    /// а не «плеер закрыли». Честная пауза не должна убирать плеер: у приложений карточка
    /// живёт, пока приложение открыто. Браузер иногда держит сессию уже закрытой вкладки,
    /// поэтому для него — щедрые 30 минут (раньше была минута, и плеер пропадал на паузе).
    private func pauseTimeout(for current: NowPlaying) -> TimeInterval? {
        let browserMarks = [
            "com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
            "org.mozilla.firefox", "com.apple.WebKit", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
            "company.thebrowser.Browser"
        ]
        let ids = [current.bundleID, current.parentBundleID ?? ""]
        if let override = ProcessInfo.processInfo.environment["ISLAND_PAUSE_TIMEOUT"].flatMap(Double.init) {
            return override  // тестовый хук
        }
        return ids.contains { id in browserMarks.contains { id.hasPrefix($0) } } ? 30 * 60 : nil
    }

    private func checkLiveness() {
        if let stale = staleSince {
            if Date().timeIntervalSince(stale) > 4 {
                clear(reason: "пустой payload дольше 4 с")
            }
            return
        }
        guard let current = nowPlaying else { return }

        // 1. Процесс медиа-сессии исчез — вкладку/плеер закрыли.
        if let pid = current.pid, pid > 0, kill(pid, 0) != 0 {
            clear(reason: "процесс \(pid) больше не существует")
            return
        }

        // 2. Приложение-владелец не запущено.
        let appBundle = current.parentBundleID ?? current.bundleID
        if !appBundle.isEmpty,
           NSRunningApplication.runningApplications(withBundleIdentifier: appBundle).isEmpty,
           let pid = current.pid, pid > 0, kill(pid, 0) != 0 {
            clear(reason: "приложение \(appBundle) не запущено")
            return
        }

        // 3. Пауза без движения прогресса: трек «залип» после закрытия вкладки.
        if current.playing {
            lastElapsedSample = (current.elapsed, Date())
            return
        }
        // 4. Трек доиграл до конца — это не «пауза», но и держать его незачем.
        if !current.playing, current.duration > 0, current.elapsed >= current.duration - 1,
           let sample = lastElapsedSample, Date().timeIntervalSince(sample.at) > 30 {
            clear(reason: "трек доиграл")
            return
        }

        if let timeout = pauseTimeout(for: current),
           let sample = lastElapsedSample,
           abs(sample.elapsed - current.elapsed) < 0.5,
           Date().timeIntervalSince(sample.at) > timeout {
            clear(reason: "пауза без изменений \(Int(timeout)) с")
            return
        }
        if let sample = lastElapsedSample, abs(sample.elapsed - current.elapsed) >= 0.5 {
            lastElapsedSample = (current.elapsed, Date())
        }
    }

    private func clear(reason: String) {
        // Пустой payload на старте — это норма, а не «плеер закрылся»: писать в лог незачем.
        guard nowPlaying != nil else {
            staleSince = nil
            lastElapsedSample = nil
            return
        }
        log("media: очистка — \(reason)")
        nowPlaying = nil
        staleSince = nil
        lastElapsedSample = nil
    }

    /// Ручное скрытие карточки пользователем.
    func hideCurrent() {
        clear(reason: "скрыто пользователем")
    }
}

// MARK: - Demo (`ISLAND_DEMO_MUSIC=1`)

extension MediaService {
    func loadDemo() {
        let mode = ProcessInfo.processInfo.environment["ISLAND_DEMO_MUSIC"]
        let long = mode == "long"
        if mode == "ignored" { showIgnored(seconds: 600) }  // подсказка «не переключает» для снимков
        nowPlaying = NowPlaying(title: long ? "Glass Harbor (Extended Night Mix) — Live at the Northern Lights Festival, Reykjavík 2026" : "Glass Harbor",
                                artist: "Lumen Drive", album: long ? "Night Ferries: The Complete Sessions, Remastered" : "Night Ferries",
                                bundleID: mode == "ignored" ? "com.brave.Browser" : "com.apple.Music", playing: true, elapsed: 74, duration: 213,
                                artwork: Self.demoArtwork())
    }

    /// Generated cover: no third-party artwork in public screenshots.
    static func demoArtwork() -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [NSColor(red: 1.0, green: 0.42, blue: 0.36, alpha: 1),
                                NSColor(red: 0.55, green: 0.24, blue: 0.85, alpha: 1),
                                NSColor(red: 0.12, green: 0.28, blue: 0.75, alpha: 1)])!
                .draw(in: rect, angle: -60)
            NSColor(white: 1, alpha: 0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: 170, y: 170, width: 70, height: 70)).fill()
            NSColor(white: 0, alpha: 0.25).setFill()
            let wave = NSBezierPath()
            wave.move(to: .init(x: 0, y: 90))
            wave.curve(to: .init(x: 300, y: 110), controlPoint1: .init(x: 100, y: 150), controlPoint2: .init(x: 200, y: 40))
            wave.line(to: .init(x: 300, y: 0)); wave.line(to: .init(x: 0, y: 0)); wave.close(); wave.fill()
            return true
        }
    }
}
