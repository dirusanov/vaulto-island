import AppKit
import CoreServices
import Foundation

// Плееры во вкладках браузера — напрямую, мимо macOS.
//
// Браузер (Chrome, Brave, Edge, Arc, Safari…) отдаёт macOS одну медиа-сессию на все вкладки и сам
// решает, какую вкладку в ней показать: при YouTube и Яндекс Музыке в одном браузере остров видел
// и нажимал «не ту». Если в браузере включено «Разрешить JavaScript из Apple Events», остров
// спрашивает у вкладок музыкальных и видеосайтов, что в них на самом деле играет, и нажимает
// кнопки в нужной вкладке.
//
// Что читаем: только вкладки с адресами медиа-сайтов (`mediaSites`), и только состояние плеера —
// играет ли, название и исполнитель из Media Session, позиция. Ничего не отправляем в сеть.
// Скрипт идёт отдельным процессом `osascript` — синхронный AppleScript замораживал бы остров.

struct BrowserTab: Equatable {
    let appID: String
    /// Chromium: id вкладки; Safari: «окно:вкладка» (у вкладок Safari нет id).
    let tabID: String
    let title: String
    let artist: String
    let playing: Bool
    let position: Double
    let duration: Double
    let canNext: Bool
    let canPrevious: Bool
    let seenAt: Date

    /// Карточка для острова — в том же виде, что и сессии macOS.
    func nowPlaying(artwork: NSImage?) -> NowPlaying {
        var track = NowPlaying(title: title, artist: artist, album: "", bundleID: appID, parentBundleID: nil,
                               pid: nil, playing: playing, elapsed: position, duration: duration)
        track.receivedAt = seenAt
        track.artwork = artwork
        return track
    }
}

@MainActor
final class BrowserTabs: ObservableObject {
    static let shared = BrowserTabs()

    /// Может ли остров читать вкладки браузера — для подсказки в карточке и в настройках.
    enum Access: Equatable {
        case unknown            // ещё не спрашивали (или браузер не запущен)
        case needsPermission    // macOS ещё не спрашивала, можно ли острову управлять браузером
        case ok
        case javaScriptOff      // в браузере выключено «Разрешить JavaScript из Apple Events»
        case automationDenied   // macOS: Конфиденциальность → Автоматизация → браузер выключен
        case noResponse         // браузер не ответил трижды подряд
    }
    @Published private(set) var access: [String: Access] = [:]

    private func setAccess(_ value: Access, _ appID: String) {
        guard access[appID] != value else { return }
        let wasOK = access[appID] == .ok
        access[appID] = value
        // Только что включили — сразу спросить вкладки, не ждать очередного опроса.
        if value == .ok, !wasOK {
            blockedUntil[appID] = nil
            Task { await MediaService.shared.refreshTabs(force: true) }
        }
    }

    /// Демо-режим для снимков: подсказка «Управлять вкладками» без настоящего браузера.
    func showDemoAccess(_ value: Access, for appID: String) { access[appID] = value }

    /// Кнопка «Включить» (в карточке или в настройках): системный запрос «Автоматизация», затем проверка
    /// JavaScript. Если остался шаг в самом браузере — показать, какой, в настройках.
    func enable(_ appID: String) async {
        let result = await recheck(appID, ask: true)
        log("tabs: включение \(appID) → \(result)")
        if result != .ok { SettingsWindowController.shared.show(pane: .media) }
    }

    enum Action: String { case toggle, play, pause, next, previous }

    /// Браузеры, где JavaScript из Apple Events выключен (или Safari без разрешения), — до этой даты
    /// не спрашиваем: живём по-старому, через сессию macOS.
    private var blockedUntil: [String: Date] = [:]
    private var running: Set<String> = []
    /// Неудачи подряд (нет разрешения «Автоматизация», браузер не отвечает): после трёх — пауза 10 мин.
    private var failures: [String: Int] = [:]

    static let mediaSites = #"youtube\.com/(watch|shorts|live|embed)|music\.youtube\.com|music\.yandex|vk\.com|vkvideo\.ru|soundcloud\.com|rutube\.ru|twitch\.tv|music\.apple\.com|open\.spotify\.com|zvuk\.com|deezer\.com|ok\.ru/(video|music)|kinopoisk\.ru|bandcamp\.com|mixcloud\.com"#

    static func supports(_ appID: String) -> Bool {
        MediaSource.chromium.contains(appID) || MediaSource.safari.contains(appID)
    }

    func isBlocked(_ appID: String) -> Bool {
        (blockedUntil[appID] ?? .distantPast) > Date()
    }

    /// Что играет во вкладках медиа-сайтов. nil — спросить нельзя (не тот браузер, JS выключен, ошибка).
    func probe(_ appID: String) async -> [BrowserTab]? {
        guard Self.supports(appID), !isBlocked(appID), !running.contains(appID),
              NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty == false else { return nil }
        running.insert(appID)
        defer { running.remove(appID) }
        // Системный запрос «разрешить управлять браузером» сам по себе не показываем: он выскочил бы
        // посреди музыки, а osascript через 4 с всё равно бы закрылся. Просит кнопка «Включить».
        switch await Self.automationPermission(appID, ask: false) {
        case OSStatus(errAEEventWouldRequireUserConsent):
            setAccess(.needsPermission, appID)
            return nil
        case OSStatus(errAEEventNotPermitted):
            setAccess(.automationDenied, appID)
            blockedUntil[appID] = Date().addingTimeInterval(60)
            return nil
        default:
            break
        }
        let safari = MediaSource.safari.contains(appID)
        let result = await Self.osascript(Self.probeScript, args: [appID, safari ? "safari" : "chromium", Self.pageProbe, Self.mediaSites])
        guard let output = result.output else {
            if Self.isAutomationDenied(result.error) {
                log("tabs: \(appID) — нет разрешения «Автоматизация», работаю через macOS")
                setAccess(.automationDenied, appID)
                blockedUntil[appID] = Date().addingTimeInterval(10 * 60)
                failures[appID] = 0
                return nil
            }
            failures[appID, default: 0] += 1
            if failures[appID, default: 0] >= 3 {
                log("tabs: \(appID) не отвечает — работаю через macOS 10 мин")
                setAccess(.noResponse, appID)
                blockedUntil[appID] = Date().addingTimeInterval(10 * 60)
                failures[appID] = 0
            }
            return nil
        }
        failures[appID] = 0
        if output.hasPrefix("BLOCKED") {
            log("tabs: \(appID) — JavaScript из Apple Events выключен, работаю через macOS")
            setAccess(.javaScriptOff, appID)
            blockedUntil[appID] = Date().addingTimeInterval(10 * 60)
            return nil
        }
        // Ответ без медиа-вкладок ещё не доказывает, что JavaScript разрешён.
        if !output.isEmpty { setAccess(.ok, appID) }
        let now = Date()
        return output.split(separator: "\n").compactMap { line -> BrowserTab? in
            guard let data = line.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tabID = row["tab"] as? String,
                  let state = row["state"] as? [String: Any], state["error"] == nil else { return nil }
            let title = (state["title"] as? String) ?? ""
            guard !title.isEmpty || (state["els"] as? Int ?? 0) > 0 else { return nil }
            return BrowserTab(
                appID: appID, tabID: tabID,
                title: title.isEmpty ? ((row["pageTitle"] as? String) ?? "") : title,
                artist: (state["artist"] as? String) ?? "",
                playing: (state["playing"] as? Bool) ?? false,
                position: (state["pos"] as? Double) ?? 0,
                duration: (state["dur"] as? Double) ?? 0,
                canNext: (state["next"] as? Bool) ?? false,
                canPrevious: (state["prev"] as? Bool) ?? false,
                seenAt: now)
        }
    }

    /// Нажать кнопку в конкретной вкладке. true — страница сказала, что нажала.
    func perform(_ action: Action, on tab: BrowserTab) async -> Bool {
        let safari = MediaSource.safari.contains(tab.appID)
        let output = await Self.osascript(Self.commandScript, args: [tab.appID, safari ? "safari" : "chromium", tab.tabID, Self.pageCommand(action)]).output
        let done = output?.contains("\"done\":true") == true
        log("tabs: \(action.rawValue) → \(done ? "нажато" : "не получилось")")
        return done
    }

    // MARK: - osascript

    /// Пользователь включил доступ и нажал «Проверить»: снять паузу и спросить браузер сразу —
    /// безвредным `1` в активной вкладке, чтобы ответ был и без открытых медиа-сайтов.
    /// Первый вызов показывает системный запрос «Разрешить управлять браузером».
    /// `ask: false` — тихо (открыли настройки), `true` — по кнопке: может показать системный запрос.
    @discardableResult
    func recheck(_ appID: String, ask: Bool) async -> Access {
        guard Self.supports(appID) else { return .unknown }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty else {
            setAccess(.unknown, appID)
            return .unknown
        }
        switch await Self.automationPermission(appID, ask: ask) {
        case OSStatus(errAEEventWouldRequireUserConsent):
            setAccess(.needsPermission, appID)
            return .needsPermission
        case OSStatus(errAEEventNotPermitted):
            setAccess(.automationDenied, appID)
            return .automationDenied
        default:
            break
        }
        blockedUntil[appID] = nil
        failures[appID] = 0
        let safari = MediaSource.safari.contains(appID)
        let result = await Self.osascript(Self.checkScript, args: [appID, safari ? "safari" : "chromium"])
        let value: Access
        if let output = result.output {
            value = output.hasPrefix("BLOCKED") ? .javaScriptOff : output.hasPrefix("OK") ? .ok : .unknown
        } else {
            value = Self.isAutomationDenied(result.error) ? .automationDenied : .noResponse
        }
        log("tabs: проверка \(appID) → \(value)")
        setAccess(value, appID)
        return value
    }

    /// Разрешение macOS «Автоматизация» для острова → браузер. `ask: true` ждёт ответа пользователя,
    /// поэтому всегда вне главного потока.
    nonisolated static func automationPermission(_ appID: String, ask: Bool) async -> OSStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var target = AEAddressDesc()
                let bytes = Array(appID.utf8)
                let made = AECreateDesc(DescType(typeApplicationBundleID), bytes, bytes.count, &target)
                guard made == noErr else { continuation.resume(returning: OSStatus(made)); return }
                defer { AEDisposeDesc(&target) }
                continuation.resume(returning: AEDeterminePermissionToAutomateTarget(
                    &target, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask))
            }
        }
    }

    /// -1743 errAEEventNotPermitted: в «Автоматизации» браузер для острова выключен.
    private static func isAutomationDenied(_ error: String) -> Bool {
        error.contains("-1743") || error.localizedCaseInsensitiveContains("not authorized") || error.contains("Not authorised")
    }

    private static let checkScript = #"""
    function run(argv) {
      const [appId, kind] = argv;
      const app = Application(appId);
      const windows = app.windows();
      if (!windows.length) return 'NOWINDOW';
      try {
        if (kind === 'safari') app.doJavaScript('1', {in: windows[0].currentTab()});
        else windows[0].activeTab().execute({javascript: '1'});
      } catch (e) {
        const m = String(e);
        if (/turned off|Allow JavaScript|not allowed|JavaScript from Apple Events/i.test(m)) return 'BLOCKED';
        throw e;
      }
      return 'OK';
    }
    """#

    private static func osascript(_ script: String, args: [String]) async -> (output: String?, error: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-l", "JavaScript", "-"] + args
                let input = Pipe(), output = Pipe(), errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                do { try process.run() } catch { continuation.resume(returning: (nil, "")); return }
                input.fileHandleForWriting.write(Data(script.utf8))
                try? input.fileHandleForWriting.close()
                // Зависший браузер не должен держать остров: 4 с и хватит.
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
                // stderr читаем параллельно: иначе полный буфер stderr может подвесить osascript.
                var errorData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { errorData = errors.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                group.wait()
                killer.cancel()
                // Текст ошибки нужен только для кода -1743 — в лог не пишем (там может быть адрес страницы).
                let error = String(decoding: errorData.prefix(2000), as: UTF8.self)
                continuation.resume(returning: (process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil, error))
            }
        }
    }

    /// JXA: обойти вкладки медиа-сайтов и выполнить в каждой `pageProbe`.
    /// Выключенный JavaScript из Apple Events — строка BLOCKED.
    private static let probeScript = #"""
    function run(argv) {
      const [appId, kind, js, sites] = argv;
      const re = new RegExp(sites);
      const app = Application(appId);
      const out = [];
      const windows = app.windows();
      for (let wi = 0; wi < windows.length; wi++) {
        const tabs = windows[wi].tabs();
        for (let ti = 0; ti < tabs.length; ti++) {
          const t = tabs[ti];
          let url = '';
          try { url = t.url() || ''; } catch (e) { continue; }
          if (!re.test(url)) continue;
          let r;
          try {
            r = kind === 'safari' ? app.doJavaScript(js, {in: t}) : t.execute({javascript: js});
          } catch (e) {
            const m = String(e);
            if (/turned off|Allow JavaScript|not allowed|JavaScript from Apple Events/i.test(m)) return 'BLOCKED';
            continue;
          }
          let state = {};
          try { state = JSON.parse(r || '{}'); } catch (e) {}
          const tab = kind === 'safari' ? (wi + ':' + ti) : String(t.id());
          let pageTitle = '';
          try { pageTitle = kind === 'safari' ? t.name() : t.title(); } catch (e) {}
          out.push(JSON.stringify({tab: tab, pageTitle: pageTitle, state: state}));
        }
      }
      return out.join('\n');
    }
    """#

    /// JXA: выполнить `js` в одной вкладке.
    private static let commandScript = #"""
    function run(argv) {
      const [appId, kind, tabId, js] = argv;
      const app = Application(appId);
      const windows = app.windows();
      for (let wi = 0; wi < windows.length; wi++) {
        const tabs = windows[wi].tabs();
        for (let ti = 0; ti < tabs.length; ti++) {
          const t = tabs[ti];
          const id = kind === 'safari' ? (wi + ':' + ti) : String(t.id());
          if (id !== tabId) continue;
          return kind === 'safari' ? app.doJavaScript(js, {in: t}) : t.execute({javascript: js});
        }
      }
      return '{"done":false}';
    }
    """#

    // MARK: - JavaScript в странице

    /// Подписи кнопок плеера: английский и русский интерфейс сайтов.
    private static let pageHelpers = #"""
    var reToggle = /^(play|pause|playback|воспроизв|пауза|слушать|продолжить)/i;
    var reNext = /(^next|next song|next track|next video|следующ)/i;
    var rePrev = /(^prev|previous|предыдущ)/i;
    function mediaEls() {
      var yt = document.querySelector('video.html5-main-video');
      if (yt) return [yt];
      return [].slice.call(document.querySelectorAll('video,audio')).filter(function (e) {
        return (e.duration > 0 || e.currentTime > 0) && !e.muted || (!e.paused && !e.ended);
      });
    }
    function playerRoot() {
      return document.querySelector('[class*=PlayerBar],[class*=player-bar],[class*=playerBar],[class*=player-controls],[class*=PlayerControls],.ytp-chrome-bottom,.ytmusic-player-bar') || document;
    }
    function button(re) {
      var list = [].slice.call(playerRoot().querySelectorAll('button[aria-label],[role=button][aria-label],button[title]'));
      for (var i = 0; i < list.length; i++) {
        var b = list[i], label = b.getAttribute('aria-label') || b.getAttribute('title') || '';
        if (re.test(label.trim()) && !b.disabled) return b;
      }
      return null;
    }
    // Играет — не на паузе, не закончилось и есть данные (не застряло на загрузке).
    function isPlaying(e) { return !e.paused && !e.ended && e.readyState > 2; }
    function ytNext() { return document.querySelector('.ytp-next-button:not([aria-disabled=true])'); }
    function ytPrev() { return document.querySelector('.ytp-prev-button:not([aria-disabled=true])'); }
    """#

    static let pageProbe = pageHelpers + #"""
    (function () {
      var els = mediaEls(), m = navigator.mediaSession, md = m && m.metadata;
      var el = els.filter(isPlaying)[0] || els[0];
      // Есть видео/аудио — верим только им: YouTube оставляет в Media Session «playing», когда видео
      // стоит. Media Session — лишь для сайтов без элемента на странице (Яндекс Музыка).
      var playing = els.length ? els.some(isPlaying) : (!!m && m.playbackState === 'playing');
      return JSON.stringify({
        title: md ? md.title : '', artist: md ? md.artist : '', els: els.length, playing: playing,
        pos: el ? el.currentTime : 0, dur: el && isFinite(el.duration) ? el.duration : 0,
        next: !!(ytNext() || button(reNext)), prev: !!(ytPrev() || button(rePrev) || el)
      });
    })()
    """#

    static func pageCommand(_ action: Action) -> String {
        pageHelpers + """
        (function () {
          var action = '\(action.rawValue)';
          var els = mediaEls();
          var el = els.filter(isPlaying)[0] || els[0];
          var m = navigator.mediaSession;
          var playing = el ? isPlaying(el) : (!!m && m.playbackState === 'playing');
          if (action === 'toggle') action = playing ? 'pause' : 'play';
          // Сначала кнопка плеера сайта (Яндекс Музыка и др. играют без элемента на странице),
          // потом — сам элемент.
          if (action === 'play' || action === 'pause') {
            if (el) { if (action === 'pause') el.pause(); else el.play(); return JSON.stringify({done: true}); }
            var b = button(reToggle); if (b) { b.click(); return JSON.stringify({done: true}); }
            return JSON.stringify({done: false});
          }
          if (action === 'next') {
            var n = ytNext() || button(reNext); if (n) { n.click(); return JSON.stringify({done: true}); }
            return JSON.stringify({done: false});
          }
          if (action === 'previous') {
            if (el && el.currentTime > 3) { el.currentTime = 0; return JSON.stringify({done: true}); }
            var p = ytPrev() || button(rePrev); if (p) { p.click(); return JSON.stringify({done: true}); }
            if (el) { el.currentTime = 0; return JSON.stringify({done: true}); }
            return JSON.stringify({done: false});
          }
          return JSON.stringify({done: false});
        })()
        """
    }
}
