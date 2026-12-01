import AppKit
import Combine
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var island: IslandController?
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var sigtermSource: DispatchSourceSignal?
    private var languageWatch: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // pkill/системное завершение → пусть это будет обычный terminate, чтобы
        // успеть погасить дочерний perl-адаптер, а не оставить сироту.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        sigtermSource = source

        Branding.enableLaunchAtLoginOnFirstRun()
        AppLocation.refreshLoginItem()
        UpdateManager.shared.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { AppLocation.offerMoveIfNeeded() }

        if ProcessInfo.processInfo.environment["ISLAND_SELFTEST"] == "stats" {
            exit(StatsSelfTest.run() ? 0 : 1)
        }
        let island = IslandController()
        island.start()
        self.island = island

        // Test hooks: env vars only, so a normal launch never touches the user's calendars.
        let env = ProcessInfo.processInfo.environment

        // Снимок свёрнутого острова — до любых раскрытий.
        if let compactPath = env["ISLAND_SNAPSHOT_COMPACT"], !compactPath.isEmpty {
            island.snapshotCompact(path: compactPath)
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if env["ISLAND_CLEAN_TEST"] != nil {
                CalendarService.shared.removeTestEvents()
            }
            if env["ISLAND_SEED_TEST"] != nil {
                CalendarService.shared.seedTestEvent()
            }
            if let snapshotPath = env["ISLAND_SNAPSHOT"], !snapshotPath.isEmpty {
                island.expandAndSnapshot(path: snapshotPath)
            }
            // ISLAND_TEST_REVEAL=1 — «открыть источник» для текущего трека, как по клику на плеер.
            if env["ISLAND_TEST_REVEAL"] != nil, let now = MediaService.shared.nowPlaying {
                MediaSource.reveal(now)
            }
            if let raw = env["ISLAND_TEST_SEND"], let command = Int(raw) {
                log("media: тестовая команда \(command)")
                switch command {
                case 4: MediaService.shared.nextTrack()      // с проверкой «сработало ли»
                case 5: MediaService.shared.previousTrack()
                default: MediaService.shared.send(command)
                }
            }
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Branding.menuBarIcon()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.menu = menu
        statusItem = item
        installMainMenu()
        languageWatch = AppSettings.shared.$language
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.installMainMenu()
                Task { await CalendarService.shared.refresh(force: true) }
            }

        if env["ISLAND_OPEN_SETTINGS"] != nil { openSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        island?.stop()
    }

    // MARK: - Status menu

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let next = CalendarService.shared.nextEvent
        let header = NSMenuItem(
            title: next.map { "\($0.title) · \(Fmt.time($0.start))" } ?? L("Встреч нет", "No upcoming meetings"),
            action: nil, keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        addTimerItems(to: menu)
        menu.addItem(.separator())

        let settings = NSMenuItem(title: L("Настройки…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let updates = NSMenuItem(title: L("Проверить обновления…", "Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: L("Выйти из Vaulto Island", "Quit Vaulto Island"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: - Timers in the menu

    private func addTimerItems(to menu: NSMenu) {
        let service = TimerService.shared
        let now = Date()
        for timer in service.ordered {
            let item = NSMenuItem(title: "\(timer.displayTitle) — \(timer.clock(at: now))\(timer.isRunning ? "" : " ⏸")",
                                  action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: timer.kind.symbol, accessibilityDescription: nil)
            let sub = NSMenu()
            sub.addItem(action(timer.isRunning ? L("Пауза", "Pause") : L("Продолжить", "Resume")) { service.toggle(timer.id) })
            if timer.duration != nil {
                sub.addItem(action(L("+5 минут", "+5 minutes")) { service.extend(timer.id, minutes: 5) })
            }
            if timer.kind.isPomodoro {
                sub.addItem(action(L("Пропустить фазу", "Skip phase")) { service.skip(timer.id) })
            }
            sub.addItem(action(L("Остановить", "Stop")) { service.stop(timer.id) })
            item.submenu = sub
            menu.addItem(item)
        }

        let start = NSMenuItem(title: L("Новый таймер", "New Timer"), action: nil, keyEquivalent: "")
        start.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        let sub = NSMenu()
        sub.addItem(action(L("Помодоро (\(AppSettings.shared.pomodoroFocus) мин)", "Pomodoro (\(AppSettings.shared.pomodoroFocus) min)")) {
            service.startPomodoro()
        })
        sub.addItem(action(L("Секундомер", "Stopwatch")) { service.startStopwatch() })
        sub.addItem(.separator())
        for minutes in [1] + TimerService.countdownPresets + [60] {
            sub.addItem(action(L("\(minutes) мин", "\(minutes) min")) { service.startCountdown(minutes: minutes) })
        }
        sub.addItem(.separator())
        sub.addItem(action(L("Встреча сейчас, 30 мин", "Meeting now, 30 min")) {
            LocalMeetings.shared.add(title: "", start: Date(), minutes: 30, link: nil)
        })
        start.submenu = sub
        menu.addItem(start)

        if service.timers.count > 1 {
            menu.addItem(action(L("Остановить все таймеры", "Stop All Timers")) { service.stopAllTimers() })
        }
    }

    private func action(_ title: String, _ handler: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        let target = MenuAction(handler)
        item.target = target
        item.representedObject = target  // меню не держит target сильно
        return item
    }

    @objc func checkForUpdates() {
        UpdateManager.shared.checkForUpdates()
    }

    @objc func openSettings() {
        SettingsWindowController.shared.show()
    }

    /// Меню приложения нужно, пока открыты настройки (.regular): без «Правки» не работают ⌘C/⌘V.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: L("Настройки…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L("Закрыть окно", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        let quit = NSMenuItem(title: L("Выйти из Vaulto Island", "Quit Vaulto Island"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Правка", "Edit"))
        edit.addItem(NSMenuItem(title: L("Отменить", "Undo"), action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: L("Повторить", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: L("Вырезать", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: L("Копировать", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: L("Вставить", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: L("Выделить всё", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    @objc private func quit() {
        island?.stop()
        NSApp.terminate(nil)
    }
}

/// Замыкание как target пункта меню.
@MainActor
final class MenuAction: NSObject {
    private let handler: @MainActor () -> Void
    init(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}
