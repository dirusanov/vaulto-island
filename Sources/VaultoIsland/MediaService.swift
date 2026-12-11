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

    /// По расчёту трек уже должен был закончиться (позиция ушла за длину) — значит, он не играет.
    /// Нужен для «другой вкладки»: фоновая вкладка браузера о себе не сообщает, а трек с известной
    /// длиной не может звучать дольше неё.
    func hasEnded(at now: Date, slack: Double = 5) -> Bool {
        guard duration > 0 else { return false }
        return elapsed + now.timeIntervalSince(receivedAt) > duration + slack
    }
}

/// Now Playing через MediaRemoteAdapter (BSD-3, ungive/mediaremote-adapter).
/// Главное отличие от boringNotch: мы не просто рисуем то, что пришло, а проверяем,
/// что источник ещё жив — по PID медиа-сессии, по запущенному приложению и по тому,
/// что пришло пустым payload.
@MainActor
final class MediaService: ObservableObject {
    static let shared = MediaService()

    /// Что показывает остров. Обычно это `elected`, но см. `source`.
    @Published private(set) var nowPlaying: NowPlaying?
    /// Откуда взят `nowPlaying`. macOS держит «выбранным» последний поставленный на паузу
    /// плеер, даже если рядом что-то продолжает играть, поэтому остров сверяется со всеми
    /// медиа-сессиями и с реальным выводом звука (см. `AudioActivity`).
    enum Source: Equatable {
        /// Плеер, который выбрала macOS: кнопки управляют им.
        case elected
        /// Другое приложение играет, пока выбранный плеер на паузе (Music, QuickTime…).
        case otherApp
        /// Соседняя вкладка того же браузера: браузер отдаёт системе одну сессию на всё
        /// приложение, поэтому трек мы помним с момента, когда он был выбранным.
        case otherTab
        /// Вкладка браузера, у которой мы спросили состояние напрямую (`BrowserTabs`): кнопки
        /// нажимаются в ней, а не в той вкладке, которую браузер отдал macOS.
        case browserTab
    }
    @Published private(set) var source: Source = .elected
    /// Кнопки карточки управляют плеером (а не открывают источник).
    var controllable: Bool { source == .elected || source == .browserTab }

    /// Что пользователь включил последним. Карточка держится его — и на паузе тоже — и не прыгает
    /// на то, что продолжает играть фоном или что браузер сам отдал macOS. Меняется, только когда
    /// включили другой источник (вкладка перешла на «играет», другое приложение начало играть).
    enum Focus: Equatable {
        case tab(app: String, id: String)
        case app(String)
    }
    private(set) var focus: Focus?
    private var focusTitle: String?
    /// Браузер стал выбранным и заиграл, а прошлого списка его вкладок нет — какую вкладку включили,
    /// решит ближайший опрос вкладок.
    private var pendingBrowserStart: (app: String, title: String, at: Date)?
    /// Когда вкладку («браузер|id») последний раз видели играющей: короткий провал (буферизация,
    /// переход к следующему видео, реклама) — не «включили заново».
    private var tabLastPlaying: [String: (at: Date, position: Double, title: String)] = [:]
    /// С какого момента каждый процесс непрерывно выводит звук (CoreAudio, раз в 2 с). Если macOS
    /// делает выбранным приложение, которое звучит уже давно, — это передача сессии, а не «включили».
    private var audibleSince: [pid_t: (output: AudioActivity.Output, since: Date)] = [:]
    /// С какого момента вкладки в фокусе нет в опросе (перезагрузка, Memory Saver).
    private var focusMissingSince: Date?

    /// Последний опрос вкладок браузера, чья сессия выбрана (nil — спросить нельзя).
    private var tabs: (appID: String, list: [BrowserTab], at: Date)?
    /// Вкладка, которой сейчас управляют кнопки карточки.
    private var currentTab: BrowserTab?
    private var lastTabsProbe: Date = .distantPast
    private var tabsProbeRunning = false
    /// До этого времени вкладки опрашиваем часто: только что нажали или сменился трек.
    private var tabsHotUntil: Date = .distantPast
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

    /// Сессия, которую сейчас выбрала macOS (поток адаптера).
    private var elected: NowPlaying?
    /// Треки, которые мы видели играющими и ещё не видели на паузе, — кандидаты на
    /// «играет в другой вкладке».
    private var heardPlaying: [String: NowPlaying] = [:]
    /// Другие приложения, которые MediaRemote считает играющими (последний опрос).
    private var otherPlayers: [NowPlaying] = []
    /// Скрытые крестиком: не возвращаем их подменой, пока снова не станут выбранными.
    private var hiddenIDs: Set<String> = []
    private var probeTimer: Timer?
    private var lastAudioPIDs: [pid_t] = []
    private var lastPlayersProbe: Date = .distantPast
    private var playersProbeRunning = false
    private var artworkRequested: Set<String> = []
    /// Когда выбранный плеер встал на паузу (или пропал). Chromium ещё ~10–20 с после паузы
    /// держит звуковой вывод открытым — по звуку «играет соседняя вкладка» решаем только позже.
    private var electedPausedAt: Date?
    static let lingerGrace: TimeInterval = 25
    /// Трек, на котором плеер ответил «не умею» на «вперёд/назад» (одиночное видео YouTube).
    @Published private(set) var skipUnsupportedID: String?
    var skipUnsupported: Bool { skipUnsupportedID != nil && skipUnsupportedID == nowPlaying?.id }

    func start() {
        reapStaleAdapters()
        launchStream()

        livenessTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkLiveness() }
        }
        probeTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.probe() }
        }
        probeTimer?.tolerance = 0.5

        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            Task { @MainActor in self?.forget(app: bundleID) }
        }
    }

    func stop() {
        if let livenessTimer { livenessTimer.invalidate() }
        probeTimer?.invalidate()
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
                self.elected = nil
                self.otherPlayers = []
                self.resolve(reason: "адаптер остановлен")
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
                // «Вперёд/назад» не поддерживаются (одиночное видео YouTube) — стрелки бледнеют
                // для этого трека, нажатие открывает вкладку.
                if status != 0, commandID == 4 || commandID == 5 { self.skipUnsupportedID = self.nowPlaying?.id }
                if status == 0, commandID == 4 || commandID == 5 { self.skipUnsupportedID = nil }
            }
        }
    }

    // MRMediaRemoteCommand: 2 = togglePlayPause, 4 = nextTrack, 5 = previousTrack
    func togglePlayPause() {
        if let tab = currentTab { return pressInTab(.toggle, tab) }
        if probeTabsFirst(.toggle) { return }
        if revealInstead() { return }
        send(2)
        // Браузер отдаёт системе одну сессию на все вкладки. Когда сайт на паузе отпускает её
        // (так делает Яндекс Музыка), «Играть» уходит другой вкладке — например, YouTube.
        if let card = nowPlaying, !card.playing, Self.isBrowser(card) { verifyResume(card) }
    }
    func nextTrack() {
        if let tab = currentTab { return pressInTab(.next, tab) }
        if probeTabsFirst(.next) { return }
        if !revealInstead(), !revealIfSkipUnsupported() { sendChecked(4) }
    }
    func previousTrack() {
        if let tab = currentTab { return pressInTab(.previous, tab) }
        if probeTabsFirst(.previous) { return }
        if !revealInstead(), !revealIfSkipUnsupported() { sendChecked(5) }
    }

    // MARK: - Вкладки браузера напрямую

    /// Нажать в нужной вкладке и сразу переспросить вкладки: карточка обновится по факту.
    private func pressInTab(_ action: BrowserTabs.Action, _ tab: BrowserTab) {
        tabsHotUntil = Date().addingTimeInterval(10)
        if action == .toggle, var card = nowPlaying {
            // Отклик сразу, не дожидаясь опроса (~0,4 с).
            card.playing.toggle()
            card.elapsed = card.elapsed + (card.playing ? 0 : Date().timeIntervalSince(card.receivedAt))
            card.receivedAt = Date()
            nowPlaying = card
        }
        Task { @MainActor in
            let done = await BrowserTabs.shared.perform(action, on: tab)
            if !done, action == .next || action == .previous {
                skipUnsupportedID = nowPlaying?.id
                if let now = nowPlaying { MediaSource.reveal(now) }
            }
            try? await Task.sleep(for: .milliseconds(450))
            await refreshTabs(force: true)
        }
    }

    /// Карточка — плеер браузера, а вкладки ещё не спрошены (нажали в первую секунду): сначала
    /// спросить вкладки (~0,3 с), потом нажать в нужной; не вышло — по-старому.
    private func probeTabsFirst(_ action: BrowserTabs.Action) -> Bool {
        guard let card = nowPlaying, BrowserTabs.supports(MediaSource.owner(of: card)),
              !BrowserTabs.shared.isBlocked(MediaSource.owner(of: card)) else { return false }
        Task { @MainActor in
            await refreshTabs(force: true)
            if let tab = currentTab {
                pressInTab(action, tab)
            } else if !controllable, let now = nowPlaying {
                MediaSource.reveal(now)
            } else {
                switch action {
                case .next: sendChecked(4)
                case .previous: sendChecked(5)
                default: send(2)
                }
            }
        }
        return true
    }

    /// Чей браузер сейчас в карточке (или в выбранной сессии).
    private var browserApp: String? {
        #if DEBUG
        // Тесты: беззвучные вкладки-заглушки не создают сессию macOS — опрашивать браузер всё равно.
        if let forced = ProcessInfo.processInfo.environment["ISLAND_DEBUG_TABS_APP"] { return forced }
        #endif
        // Выбранная сессия, карточка и другие плееры macOS (браузер мог оказаться только там).
        for track in [elected, nowPlaying].compactMap({ $0 }) + otherPlayers {
            let owner = MediaSource.owner(of: track)
            if BrowserTabs.supports(owner), !BrowserTabs.shared.isBlocked(owner) { return owner }
        }
        return nil
    }

    /// Спросить вкладки браузера (не чаще раза в 1,5 с, если не `force`) и пересобрать карточку.
    func refreshTabs(force: Bool = false) async {
        guard let app = browserApp else {
            // Прошлый список вкладок оставляем: когда браузер вернётся, по нему видно, что там уже
            // играло фоном, а что включили заново.
            if currentTab != nil { currentTab = nil; resolve() }
            return
        }
        guard !tabsProbeRunning, force || Date().timeIntervalSince(lastTabsProbe) > 1.5 else { return }
        tabsProbeRunning = true
        lastTabsProbe = Date()
        let list = await BrowserTabs.shared.probe(app)
        tabsProbeRunning = false
        if let list {
            noteTabStarts(app: app, old: tabs?.appID == app ? tabs?.list : nil, new: list)
            tabs = (app, list, Date())
        } else {
            if BrowserTabs.shared.isBlocked(app) || tabs?.appID != app {
                tabs = nil
                currentTab = nil
            }
            // Вкладки не спросить — включили этот браузер целиком.
            if let pending = pendingBrowserStart, pending.app == app, Date().timeIntervalSince(pending.at) < 10 {
                pendingBrowserStart = nil
                setFocus(.app(app), title: pending.title, why: "браузер заиграл, вкладки недоступны")
            }
        }
        // Разовый сбой опроса (браузер занят) — живём прошлым ответом, пока ему меньше 8 с.
        if Self.trace {
            let summary = list.map { $0.map { "«\($0.title.prefix(24))» \($0.playing ? "▶︎" : "⏸")" }.joined(separator: ", ") } ?? "нет доступа"
            log("tabs: \(app) — \(summary)")
        }
        resolve()
    }

    // MARK: - Последний включённый источник

    private func setFocus(_ new: Focus, title: String?, why: String) {
        focusTitle = title
        guard new != focus else { return }
        focus = new
        log("media: в фокусе \(new) — \(why)")
    }

    /// Какие вкладки пользователь включил с прошлого опроса: была на паузе (или не было) — теперь играет.
    private func noteTabStarts(app: String, old: [BrowserTab]?, new: [BrowserTab]) {
        guard let old else {
            // Первый взгляд на этот браузер: прошлого нет, сравнивать не с чем. Если он только что
            // заиграл в macOS — включили вкладку с этим названием (или единственную играющую).
            for tab in new where tab.playing { tabLastPlaying["\(app)|\(tab.tabID)"] = (Date(), tab.position, tab.title) }
            guard let pending = pendingBrowserStart, pending.app == app,
                  Date().timeIntervalSince(pending.at) < 10 else { return }
            pendingBrowserStart = nil
            let playing = new.filter(\.playing)
            if let tab = playing.first(where: { $0.title == pending.title }) ?? (playing.count == 1 ? playing.first : nil) {
                setFocus(.tab(app: app, id: tab.tabID), title: tab.title, why: "браузер заиграл")
            } else {
                setFocus(.app(app), title: pending.title, why: "браузер заиграл")
            }
            return
        }
        pendingBrowserStart = nil
        let now = Date()
        let started = new.filter { tab in
            guard tab.playing else { return false }
            if let last = tabLastPlaying["\(app)|\(tab.tabID)"], Self.isBlip(since: last, now: tab, at: now) { return false }
            if let before = old.first(where: { $0.tabID == tab.tabID }) { return !before.playing }
            // Новой вкладки не было. У Safari номер вкладки сдвигается, если закрыть соседнюю, —
            // та же музыка под другим номером не «включение».
            return !old.contains { $0.playing && $0.title == tab.title }
        }
        for tab in new where tab.playing { tabLastPlaying["\(app)|\(tab.tabID)"] = (now, tab.position, tab.title) }
        tabLastPlaying = tabLastPlaying.filter { now.timeIntervalSince($0.value.at) < 600 }
        guard !started.isEmpty else {
            // Фокус — этот браузер целиком, а вкладку мы теперь видим: уточняем.
            if focus == .app(app), let tab = new.first(where: { $0.title == (focusTitle ?? elected?.title) }) {
                setFocus(.tab(app: app, id: tab.tabID), title: tab.title, why: "уточнил вкладку")
            }
            return
        }
        let tab = started.first { Focus.tab(app: app, id: $0.tabID) != focus } ?? started[0]
        setFocus(.tab(app: app, id: tab.tabID), title: tab.title, why: "включили «\(tab.title.prefix(30))»")
    }

    /// Вкладка снова играет — но стояла ли она по-настоящему? Считаем не по опросам (они раз в 2–20 с),
    /// а по самой вкладке: прошло времени минус сколько проиграно = сколько она стояла.
    /// Меньше 5 с — буферизация, реклама, провал: не «включили». Сменилось название меньше чем за
    /// 10 с — сайт сам перешёл к следующему видео/треку. Позиции нет (сайт без элемента) — только время.
    private static func isBlip(since last: (at: Date, position: Double, title: String), now tab: BrowserTab, at now: Date) -> Bool {
        let wall = now.timeIntervalSince(last.at)
        if tab.title != last.title { return wall < 10 }
        if last.position > 0 || tab.position > 0 {
            let played = tab.position - last.position
            if played >= 0 { return wall - played < 5 }
            return wall < 10                         // позиция ушла назад: перемотка/повтор внутри сайта
        }
        return wall < 9
    }

    /// Обновить, кто сколько звучит (каждый тик `probe`).
    private func trackAudible(_ outputs: [AudioActivity.Output]) {
        let now = Date()
        var next: [pid_t: (output: AudioActivity.Output, since: Date)] = [:]
        for output in outputs { next[output.pid] = (output, audibleSince[output.pid]?.since ?? now) }
        audibleSince = next
    }

    /// Приложение звучит дольше `seconds` — значит, играло ещё до того, как macOS его выбрала.
    private func wasAudible(_ track: NowPlaying, forAtLeast seconds: TimeInterval) -> Bool {
        let now = Date()
        let ids = [track.bundleID, track.parentBundleID ?? ""]
        return audibleSince.values.contains { entry in
            now.timeIntervalSince(entry.since) >= seconds
                && AudioActivity.isOutputting([entry.output], pid: track.pid, bundleIDs: ids)
        }
    }

    /// Выбранный macOS плеер начал играть (был на паузе или это новый трек).
    private func noteElectedStart(_ track: NowPlaying, previousOwner: String?) {
        let owner = Self.owner(track)
        if BrowserTabs.supports(owner), !BrowserTabs.shared.isBlocked(owner) {
            // Браузер отдаёт macOS одну вкладку на всё приложение и сам меняет её, когда соседняя
            // встаёт на паузу, — «заиграл в macOS» ещё не значит «включили». Решат вкладки.
            if case .tab(let app, _) = focus, app == owner { return }
            pendingBrowserStart = (owner, track.title, Date())
            return
        }
        // macOS переключилась на плеер, который и так звучал фоном (выбранный встал на паузу), —
        // пользователь его не включал. Только что включённый звучит секунду-две, не больше.
        if let previousOwner, previousOwner != owner, wasAudible(track, forAtLeast: 4) {
            log("media: \(owner) играл фоном — фокус не меняю")
            return
        }
        setFocus(.app(owner), title: track.title, why: "заиграл «\(track.title.prefix(30))»")
    }

    /// Карточка последнего включённого источника — в том состоянии, в каком он сейчас (на паузе тоже).
    /// nil — фокуса нет или о нём нечего сказать: решаем по-старому.
    private func resolveFocus() -> (NowPlaying, Source, BrowserTab?)? {
        guard let focus else { return nil }
        switch focus {
        case let .tab(app, id):
            // Держим прошлую карточку, пока о вкладке нет свежих сведений (опрос не удался, браузер занят).
            let holdCard = nowPlaying.flatMap { MediaSource.owner(of: $0) == app ? ($0, source, currentTab) : nil }
            // Вкладки больше не спросить (доступ выключили, браузер не отвечает) или давно не спрашивали —
            // фокус остаётся на браузере, но дальше верим macOS: иначе карточка застыла бы.
            guard let tabs, tabs.appID == app, !BrowserTabs.shared.isBlocked(app),
                  Date().timeIntervalSince(tabs.at) < 45 else {
                self.focus = .app(app)
                log("media: вкладки \(app) недоступны — фокус на браузере целиком")
                return resolveFocus()
            }
            // У Safari номер вкладки — позиция, она сдвигается: там вернее название.
            let safari = MediaSource.safari.contains(app)
            let byID = tabs.list.first(where: { $0.tabID == id })
            let byTitle = tabs.list.first(where: { $0.title == focusTitle })
            guard let tab = safari ? (byTitle ?? byID) : (byID ?? byTitle) else {
                // Вкладки нет в опросе: перезагружается или её выгрузил браузер. Закрытой считаем
                // через 10 с — тогда фокуса больше нет.
                let since = focusMissingSince ?? Date()
                focusMissingSince = since
                if Date().timeIntervalSince(since) < 10 { return holdCard }
                self.focus = nil
                focusMissingSince = nil
                log("media: вкладки в фокусе нет — фокус снят")
                return nil
            }
            focusMissingSince = nil
            if tab.tabID != id { self.focus = .tab(app: app, id: tab.tabID) }
            focusTitle = tab.title
            if let elected, Self.owner(elected) == app, elected.title == tab.title {
                // Это и есть вкладка, которую браузер отдал macOS: данные и обложка оттуда, а играет
                // ли — по самой вкладке (YouTube держит в macOS «играет» и на паузе).
                var card = elected
                if card.playing != tab.playing {
                    card.playing = tab.playing
                    card.elapsed = tab.position
                    card.receivedAt = tab.seenAt
                }
                return (card, .elected, tab)
            }
            if let current = nowPlaying, current.title == tab.title, current.playing == tab.playing,
               source == .browserTab, abs(current.elapsed + (current.playing ? Date().timeIntervalSince(current.receivedAt) : 0) - tab.position) < 3 {
                return (current, .browserTab, tab)          // то же самое — не дёргаем панель
            }
            let artwork = nowPlaying?.title == tab.title ? nowPlaying?.artwork
                : heardPlaying.values.first { $0.title == tab.title }?.artwork
            return (tab.nowPlaying(artwork: artwork), .browserTab, tab)
        case let .app(owner):
            if let elected, Self.owner(elected) == owner {
                let tab = tabs.flatMap { tabs in
                    tabs.appID == owner && Date().timeIntervalSince(tabs.at) < 30
                        ? tabs.list.first { $0.title == elected.title } : nil
                }
                return (elected, .elected, tab)
            }
            if var other = otherPlayers.first(where: { Self.owner($0) == owner && !hiddenIDs.contains($0.id) }) {
                if nowPlaying?.id == other.id, let current = nowPlaying { other = current }
                if other.artwork == nil { other.artwork = heardPlaying[other.id]?.artwork }
                fetchArtwork(for: other)
                return (other, .otherApp, nil)
            }
            return nil
        }
    }

    /// Карточка по вкладкам, если они свежие: играет — та, что правда играет; иначе выбранная на паузе.
    /// nil — вкладок нет или они устарели, решаем по-старому.
    private func resolveFromTabs() -> (NowPlaying?, Source, BrowserTab?)? {
        guard let tabs, Date().timeIntervalSince(tabs.at) < 8, !tabs.list.isEmpty else { return nil }
        // Выбранный плеер — другая программа (QuickTime, Музыка…) или его нет. Пока он играет, он
        // главный; на паузе — показываем играющую вкладку браузера, и кнопки нажимаются в ней
        // (команды macOS дошли бы только до выбранной программы).
        guard let elected, MediaSource.owner(of: elected) == tabs.appID else {
            if elected?.playing == true { return nil }
            let visible = tabs.list.filter { $0.playing && !hiddenIDs.contains($0.nowPlaying(artwork: nil).id) }
            guard let tab = visible.first(where: { $0.title == nowPlaying?.title }) ?? visible.first else { return nil }
            let artwork = nowPlaying?.title == tab.title ? nowPlaying?.artwork : heardPlaying.values.first { $0.title == tab.title }?.artwork
            return (tab.nowPlaying(artwork: artwork), .browserTab, tab)
        }
        let sameAsElected = tabs.list.first { $0.title == elected.title }
        if elected.playing {
            return (elected, .elected, sameAsElected ?? tabs.list.first(where: \.playing))
        }
        let playing = tabs.list.filter { $0.playing && !hiddenIDs.contains($0.nowPlaying(artwork: nil).id) }
        // Играет вкладка, которую браузер не показал macOS: показываем её. Если играет несколько —
        // та, что уже на экране, иначе первая.
        if let tab = playing.first(where: { $0.title == nowPlaying?.title }) ?? playing.first {
            let artwork = tab.title == elected.title ? elected.artwork : heardPlaying.values.first { $0.title == tab.title }?.artwork
            var card = tab.nowPlaying(artwork: artwork ?? (nowPlaying?.title == tab.title ? nowPlaying?.artwork : nil))
            if tab.title == elected.title { card = elected; card.playing = true }
            return (card, .browserTab, tab)
        }
        // Ничего не играет: карточка — выбранная на паузе, «Играть» запускает именно её вкладку.
        return (elected, .elected, sameAsElected)
    }

    /// Плеер уже сказал, что не переключает треки, — не притворяемся: открываем источник.
    private func revealIfSkipUnsupported() -> Bool {
        guard skipUnsupported, let now = nowPlaying else { return false }
        MediaSource.reveal(now)
        return true
    }

    /// Медиакоманды macOS доставляет только выбранному плееру: адресная отправка
    /// (`MRMediaRemoteSendCommandToPlayer/ToApp`) возвращает успех, но не-выбранное
    /// приложение её не получает (проверено на QuickTime и Brave, macOS 27). Нажать
    /// «пауза» на подменённой карточке значило бы снять с паузы чужую вкладку, поэтому
    /// кнопки открывают источник — пользователь управляет им там.
    private func revealInstead() -> Bool {
        guard !controllable, let now = nowPlaying else { return false }
        MediaSource.reveal(now)
        return true
    }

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

    /// «Играть» запустил не ту вкладку браузера: вернуть её на паузу и открыть нужную.
    @Published private(set) var redirectedPlay = false
    private var redirectedTask: Task<Void, Never>?

    static func isBrowser(_ track: NowPlaying) -> Bool {
        let owner = MediaSource.owner(of: track)
        return MediaSource.chromium.contains(owner) || MediaSource.safari.contains(owner)
    }

    private func verifyResume(_ expected: NowPlaying) {
        guard let paths = adapterPaths else { return }
        let script = paths.script, framework = paths.framework
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) {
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
            let playing = (info["playing"] as? Bool) ?? ((info["playbackRate"] as? Double ?? 0) > 0)
            Task { @MainActor in
                guard playing, !title.isEmpty, title != expected.title else {
                    log("media: «Играть» — заиграло то, что ждали")
                    return
                }
                log("media: браузер включил другую вкладку («\(title)» вместо «\(expected.title)») — ставлю её на паузу, открываю нужную")
                self.send(1)
                MediaSource.reveal(expected)
                self.redirectedTask?.cancel()
                self.redirectedPlay = true
                self.redirectedTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    self.redirectedPlay = false
                }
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

        if next.id != elected?.id {
            log("media: «\(next.title)» — \(next.artist) [\(next.bundleID) pid=\(next.pid.map(String.init) ?? "?")]")
            lastArtworkKey = nil
            // Та же сессия (одно приложение — у браузера одна на все вкладки) сменила трек:
            // прежний больше не кандидат на «играет в другой вкладке». Отличить «вкладка
            // переключилась на следующее видео» от «две вкладки играют разом» по данным macOS
            // нельзя, а фантом хуже: на паузе остров показывал прошлое видео YouTube или прошлый
            // трек Яндекс Музыки, и «Играть» открывал вкладку вместо команды.
            // Новый трек в приложении: из памяти этого приложения остаётся только трек, который
            // играл прямо перед ним (он может звучать в соседней вкладке). Всё более старое —
            // фантомы: так на паузе YouTube выскакивало давно выключенное видео из другой вкладки,
            // особенно если перед этим сессия пустела (previous == nil и чистить было нечего).
            let owner = Self.owner(next)
            if let previous = elected, Self.owner(previous) == owner, previous.title == next.title {
                // Тот же трек, сменились только исполнитель/альбом: Chromium в момент переключения
                // вкладок присылает «склейку» — название нового трека с исполнителем старого.
                // Это не отдельный трек и не кандидат.
                heardPlaying[previous.id] = nil
            } else {
                let keep = elected.flatMap { Self.owner($0) == owner && $0.playing ? $0.id : nil }
                let before = heardPlaying.count
                heardPlaying = heardPlaying.filter { Self.owner($0.value) != owner || $0.key == keep || $0.key == next.id }
                if Self.trace, heardPlaying.count != before {
                    log("media: новый трек в \(owner) — убрал \(before - heardPlaying.count) старых кандидатов")
                }
            }
        }

        let artworkText = payload["artworkData"] as? String
        let artworkKey = artworkText.map { "\($0.count)-\($0.prefix(32))-\($0.suffix(32))" }
        let artworkChanged = artworkKey != nil && artworkKey != lastArtworkKey
        let sameTrack = elected?.id == next.id
        let sameState = elected?.playing == next.playing

        // Поток присылает полный payload на каждое изменение прогресса (~150 мс).
        // Перерисовывать панель из-за этого незачем: прогресс мы считаем локально
        // от receivedAt, поэтому тикающие обновления отбрасываем.
        if sameTrack, sameState, !artworkChanged,
           Date().timeIntervalSince(lastPublish) < 3 {
            return
        }
        lastPublish = Date()
        // Выбранный плеер встал на паузу или сменился — прежний список сессий мог устареть
        // (там может числиться играющим то, что уже на паузе), поэтому сразу спрашиваем заново.
        let refreshNeeded = !playing && (elected?.playing != false || !sameTrack)
        if refreshNeeded { otherPlayers = [] }

        var updated = next
        if sameTrack { updated.artwork = elected?.artwork }
        if updated.artwork == nil { updated.artwork = heardPlaying[next.id]?.artwork }
        if updated.playing {
            electedPausedAt = nil
        } else if elected?.playing != false || !sameTrack {
            electedPausedAt = Date()
        }
        let started = updated.playing && !(sameTrack && elected?.playing == true)
        let previousOwner = elected.map(Self.owner)
        elected = updated
        remember(updated)
        if started { noteElectedStart(updated, previousOwner: previousOwner) }
        // Сменился трек или пауза/игра в браузере — сразу спросить вкладки.
        if !(sameTrack && sameState), browserApp != nil {
            tabsHotUntil = Date().addingTimeInterval(10)
            Task { await refreshTabs(force: true) }
        }
        // На паузе выбранного решение ждёт свежий список сессий (~30 мс): иначе на экран
        // на мгновение попадает устаревший кандидат.
        if !(refreshNeeded && refreshPlayers()) { resolve() }
        if playing, source == .elected { lastElapsedSample = (elapsed, Date()) }

        // Обложка/превью: приходит в base64, декодируем только когда она правда изменилась,
        // и не на главном потоке — иначе видео с частыми обновлениями подвешивает UI.
        if let artworkText, let artworkKey, artworkKey != lastArtworkKey {
            lastArtworkKey = artworkKey
            decodeArtwork(artworkText, for: next.id)
        }
    }

    private func decodeArtwork(_ base64: String, for trackID: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  let image = NSImage(data: data) else { return }
            Task { @MainActor in self?.apply(artwork: image, to: trackID) }
        }
    }

    private func apply(artwork image: NSImage, to trackID: String) {
        var used = false
        if elected?.id == trackID { elected?.artwork = image; used = true }
        if heardPlaying[trackID] != nil { heardPlaying[trackID]?.artwork = image; used = true }
        if let index = otherPlayers.firstIndex(where: { $0.id == trackID }) {
            otherPlayers[index].artwork = image; used = true
        }
        if nowPlaying?.id == trackID { nowPlaying?.artwork = image; used = true }
        if used { log("media: обложка \(Int(image.size.width))x\(Int(image.size.height))") }
    }

    // MARK: - Несколько источников сразу

    /// Запомнить состояние выбранного трека: играющий — кандидат на «другую вкладку»,
    /// поставленный на паузу — точно не играет.
    private func remember(_ track: NowPlaying) {
        if track.playing {
            heardPlaying[track.id] = track
            hiddenIDs.remove(track.id)
            if heardPlaying.count > 12,
               let oldest = heardPlaying.values.min(by: { $0.receivedAt < $1.receivedAt }) {
                heardPlaying[oldest.id] = nil
            }
        } else {
            heardPlaying[track.id] = nil
        }
    }

    private static func owner(_ track: NowPlaying) -> String { track.parentBundleID ?? track.bundleID }

    /// Каждые 2 с, пока выбранный плеер не играет: CoreAudio (дёшево, в процессе) и,
    /// если звук где-то есть, список всех медиа-сессий через адаптер (отдельный perl, поэтому
    /// не чаще раза в 10 с, или сразу, когда сменился набор звучащих процессов).
    private func probe() {
        let tickOutputs = AudioActivity.outputs()
        if let tickOutputs { trackAudible(tickOutputs) }
        // Браузер с доступом к вкладкам. Опрос — отдельный osascript (~0,3 с), поэтому часто только
        // когда есть что ловить: браузер звучит или только что нажали / сменился трек.
        if let app = browserApp {
            let sinceProbe = Date().timeIntervalSince(lastTabsProbe)
            var interval: TimeInterval
            if elected?.playing == true {
                // Несколько медиа-вкладок — чаще: не включили ли соседнюю.
                interval = (tabs?.appID == app ? tabs?.list.count ?? 0 : 0) >= 2 ? 4 : 10
            } else if Date().timeIntervalSince(tabsHotUntil) < 0 {
                interval = 2                                    // первые 10 с после нажатия/смены
            } else if let outputs = tickOutputs,
                      AudioActivity.isOutputting(outputs, pid: nil, bundleIDs: [app]) {
                interval = 2                                    // браузер звучит — где-то играет вкладка
            } else {
                interval = 20                                   // тишина — изредка
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["ISLAND_DEBUG_TABS_APP"] != nil { interval = 2 }
            #endif
            if sinceProbe >= interval { Task { await refreshTabs() } }
        }
        guard adapterRunning, elected?.playing != true else {
            lastAudioPIDs = []
            if source != .elected { resolve() }
            return
        }
        guard let outputs = tickOutputs else { return }
        let pids = outputs.map(\.pid).sorted()
        let changed = pids != lastAudioPIDs
        lastAudioPIDs = pids
        if outputs.isEmpty {
            otherPlayers = []
        } else if changed || Date().timeIntervalSince(lastPlayersProbe) > 10 {
            refreshPlayers()
        }
        resolve(outputs: outputs)
    }

    /// Запросить все сессии; true — запрос идёт и по готовности вызовет `resolve()`.
    @discardableResult
    private func refreshPlayers() -> Bool {
        if playersProbeRunning { return true }
        guard let paths = adapterPaths else { return false }
        playersProbeRunning = true
        lastPlayersProbe = Date()
        let script = paths.script, framework = paths.framework
        DispatchQueue.global(qos: .utility).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            proc.arguments = [script, framework, "get", "--bundle-id=*", "--no-artwork", "--now"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = FileHandle.nullDevice
            var list: [[String: Any]] = []
            if (try? proc.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
            }
            let players: [NowPlaying] = list.compactMap { info in
                guard info["playing"] as? Bool == true else { return nil }
                let track = NowPlaying(
                    title: info["title"] as? String ?? "",
                    artist: info["artist"] as? String ?? "",
                    album: info["album"] as? String ?? "",
                    bundleID: info["bundleIdentifier"] as? String ?? "",
                    parentBundleID: info["parentApplicationBundleIdentifier"] as? String,
                    pid: (info["processIdentifier"] as? NSNumber)?.int32Value,
                    playing: true,
                    elapsed: info["elapsedTimeNow"] as? Double ?? info["elapsedTime"] as? Double ?? 0,
                    duration: info["duration"] as? Double ?? 0)
                return track.title.isEmpty && track.artist.isEmpty ? nil : track
            }
            Task { @MainActor in
                self.playersProbeRunning = false
                self.otherPlayers = players
                if Self.trace {
                    log("media trace: сессии \(players.map { "\(Self.owner($0)) «\($0.title.prefix(20))»" })")
                }
                self.resolve()
            }
        }
        return true
    }

    /// Обложку не-выбранного плеера берём отдельным запросом, один раз на трек.
    private func fetchArtwork(for track: NowPlaying) {
        guard track.artwork == nil, !artworkRequested.contains(track.id), let paths = adapterPaths else { return }
        artworkRequested.insert(track.id)
        let script = paths.script, framework = paths.framework, trackID = track.id
        DispatchQueue.global(qos: .utility).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            proc.arguments = [script, framework, "get", "--bundle-id=\(track.bundleID)"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = FileHandle.nullDevice
            guard (try? proc.run()) != nil else { return }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
            guard let base64 = list.first(where: { $0["title"] as? String == track.title })?["artworkData"] as? String
            else { return }
            Task { @MainActor in self.decodeArtwork(base64, for: trackID) }
        }
    }

    /// Выбрать, что показывать:
    /// 1. выбранный macOS плеер, если он играет;
    /// 2. иначе — другое приложение, которое MediaRemote считает играющим и которое
    ///    действительно выводит звук (сессии, «зависшие» в playing, отсекаются CoreAudio);
    /// 3. иначе — трек, который мы видели играющим и не видели на паузе, если его приложение
    ///    звучит: так находится соседняя вкладка браузера (браузер отдаёт системе одну сессию
    ///    на всё приложение, и MediaRemote про вторую вкладку не знает);
    /// 4. иначе — выбранный плеер как есть (на паузе).
    private func resolve(outputs given: [AudioActivity.Output]? = nil, reason: String? = nil) {
        // Последний включённый источник важнее того, что ещё играет фоном.
        if let (shown, newSource, tab) = resolveFocus() {
            currentTab = tab
            publish(shown, newSource, reason: reason)
            return
        }
        // Браузер с доступом к вкладкам: решаем по фактическому состоянию вкладок.
        if let (shown, newSource, tab) = resolveFromTabs() {
            currentTab = tab
            publish(shown, newSource, reason: reason)
            return
        }
        currentTab = nil
        // Треки, которые по расчёту уже доиграли, точно не звучат в другой вкладке.
        let now = Date()
        heardPlaying = heardPlaying.filter { !$0.value.hasEnded(at: now) }
        var shown = elected
        var newSource = Source.elected
        if elected?.playing != true, let outputs = given ?? AudioActivity.outputs(), !outputs.isEmpty {
            let electedOwner = elected.map(Self.owner)
            if let other = otherPlayers.first(where: { player in
                Self.owner(player) != electedOwner && !hiddenIDs.contains(player.id)
                    && AudioActivity.isOutputting(outputs, pid: player.pid,
                                                  bundleIDs: [player.bundleID, player.parentBundleID ?? ""])
            }) {
                var track = other
                // Тот же трек уже на экране — не дёргаем панель новым receivedAt.
                if nowPlaying?.id == track.id, source == .otherApp, let current = nowPlaying { track = current }
                if track.artwork == nil { track.artwork = heardPlaying[track.id]?.artwork }
                shown = track
                newSource = .otherApp
                fetchArtwork(for: track)
            } else if now.timeIntervalSince(electedPausedAt ?? .distantPast) >= Self.lingerGrace,
                      let tab = heardPlaying.values
                          .filter({ track in
                              track.id != elected?.id && track.title != elected?.title && !hiddenIDs.contains(track.id)
                                  && AudioActivity.isOutputting(outputs, pid: track.pid,
                                                                bundleIDs: [track.bundleID, track.parentBundleID ?? ""])
                          })
                          .max(by: { $0.receivedAt < $1.receivedAt }) {
                shown = tab
                newSource = Self.owner(tab) == electedOwner ? .otherTab : .otherApp
            }
        }

        publish(shown, newSource, reason: reason)
    }

    private func publish(_ shown: NowPlaying?, _ newSource: Source, reason: String?) {
        // Карточкой стал плеер браузера, вкладки которого мы ещё не спрашивали, — спросить сразу.
        if let shown, BrowserTabs.supports(MediaSource.owner(of: shown)), tabs?.appID != MediaSource.owner(of: shown),
           !BrowserTabs.shared.isBlocked(MediaSource.owner(of: shown)) {
            Task { await refreshTabs(force: true) }
        }
        if shown?.id != nowPlaying?.id { lastElapsedSample = nil }
        if newSource != source || shown?.id != nowPlaying?.id {
            let what = shown.map { "«\($0.title)» [\(Self.owner($0))]" } ?? "ничего"
            log("media: показываю \(what), источник \(newSource)\(reason.map { " — \($0)" } ?? "")")
        }
        if shown != nowPlaying { nowPlaying = shown }
        if newSource != source { source = newSource }
    }

    /// Приложение закрыли — забываем все его сессии.
    private func forget(app bundleID: String) {
        let matches = { (track: NowPlaying) in track.bundleID == bundleID || track.parentBundleID == bundleID }
        heardPlaying = heardPlaying.filter { !matches($0.value) }
        otherPlayers.removeAll(where: matches)
        switch focus {
        case .tab(let app, _) where app == bundleID: focus = nil
        case .app(let app) where app == bundleID: focus = nil
        default: break
        }
        if let current = elected, matches(current) { elected = nil }
        resolve(reason: "приложение \(bundleID) закрыто")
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
                staleSince = nil
                if elected != nil {
                    elected = nil
                    electedPausedAt = Date()
                    resolve(reason: "пустой payload дольше 4 с")
                }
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
        guard let shown = nowPlaying else {
            staleSince = nil
            lastElapsedSample = nil
            return
        }
        log("media: очистка — \(reason)")
        focus = nil
        staleSince = nil
        lastElapsedSample = nil
        if source == .elected {
            elected = nil
        } else {
            // Подменённый трек: больше его не подставляем, пока он снова не станет выбранным.
            heardPlaying[shown.id] = nil
            otherPlayers.removeAll { $0.id == shown.id }
            hiddenIDs.insert(shown.id)
        }
        resolve()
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
        if mode == "tabs" { BrowserTabs.shared.showDemoAccess(.javaScriptOff, for: "com.brave.Browser") }
        elected = NowPlaying(title: long ? "Glass Harbor (Extended Night Mix) — Live at the Northern Lights Festival, Reykjavík 2026" : "Glass Harbor",
                                artist: "Lumen Drive", album: long ? "Night Ferries: The Complete Sessions, Remastered" : "Night Ferries",
                                bundleID: mode == "ignored" || mode == "tabs" ? "com.brave.Browser" : "com.apple.Music", playing: true, elapsed: 74, duration: 213,
                                artwork: Self.demoArtwork())
        nowPlaying = elected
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
