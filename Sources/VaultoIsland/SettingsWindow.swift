import AppKit
import ServiceManagement
import SwiftUI

// Окно настроек в стиле macOS: вкладки в тулбаре, сгруппированные формы.
// Приложение — accessory (без Dock), поэтому на время настроек становимся .regular,
// иначе окно открывается за другими окнами и не попадает в Cmd-Tab.

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    var isVisible: Bool { window?.isVisible == true }
    private var tabs: NSTabViewController?
    private let lastTabKey = "islet.settings.lastTab"

    enum Pane: Int, CaseIterable {
        case general, island, calendar, timers, media, dictation, messages, about

        @MainActor var title: String {
            switch self {
            case .general: return L("Основные", "General")
            case .island: return L("Остров", "Island")
            case .calendar: return L("Календарь", "Calendar")
            case .timers: return L("Таймеры", "Timers")
            case .media: return L("Музыка", "Media")
            case .dictation: return L("Диктовка", "Dictation")
            case .messages: return L("Сообщения", "Messages")
            case .about: return L("О программе", "About")
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .island: return "capsule.portrait.tophalf.filled"
            case .calendar: return "calendar"
            case .timers: return "timer"
            case .media: return "music.note"
            case .dictation: return "waveform"
            case .messages: return "bubble.left.and.bubble.right"
            case .about: return "info.circle"
            }
        }

        @MainActor var view: AnyView {
            switch self {
            case .general: return AnyView(GeneralPane())
            case .island: return AnyView(IslandPane())
            case .calendar: return AnyView(CalendarPane())
            case .timers: return AnyView(TimersPane())
            case .media: return AnyView(MediaPane())
            case .dictation: return AnyView(DictationPane())
            case .messages: return AnyView(MessagesPane())
            case .about: return AnyView(AboutPane())
            }
        }
    }

    func show(pane: Pane) {
        UserDefaults.standard.set(pane.rawValue, forKey: lastTabKey)
        if window == nil { build() }
        tabs?.selectedTabViewItemIndex = pane.rawValue
        show()
    }

    func show() {
        if window == nil { build() }
        guard let window else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // Иногда первая активация не доводит окно наверх — повторяем чуть позже.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Язык поменялся — переподписать вкладки и заголовок.
    func relabel() {
        guard let tabs else { return }
        for (index, item) in tabs.tabViewItems.enumerated() {
            if let pane = Pane(rawValue: index) { item.label = pane.title }
        }
        if let pane = Pane(rawValue: tabs.selectedTabViewItemIndex) { window?.title = pane.title }
    }

    private func build() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = [.crossfade, .allowUserInteraction]

        for pane in Pane.allCases {
            let root = pane.view
                .environmentObject(AppSettings.shared)
                // 8 вкладок в тулбаре: при 500 pt последняя («О программе») уезжала за ».
                .frame(width: 600)
                .fixedSize(horizontal: false, vertical: true)
            let host = NSHostingController(rootView: SettingsRoot { root })
            host.sizingOptions = [.preferredContentSize]
            let item = NSTabViewItem(viewController: host)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        tabs.selectedTabViewItemIndex = min(UserDefaults.standard.integer(forKey: lastTabKey), Pane.allCases.count - 1)

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("VaultoIslandSettings")
        self.window = window
        self.tabs = tabs
        relabel()

        tabSelectionObserver = tabs.observe(\.selectedTabViewItemIndex, options: [.new]) { [weak self] tabs, _ in
            MainActor.assumeIsolated {
                let index = tabs.selectedTabViewItemIndex
                UserDefaults.standard.set(index, forKey: self?.lastTabKey ?? "")
                self?.relabel()
            }
        }
    }

    private var tabSelectionObserver: NSKeyValueObservation?

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

/// Корень каждой вкладки: перерисовывается при смене языка и держит локаль для дат.
private struct SettingsRoot<Content: View>: View {
    @ObservedObject private var settings = AppSettings.shared
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .environment(\.locale, settings.locale)
            .id(settings.lang)
    }
}

// MARK: - Panes

private struct UpdatesSection: View {
    @ObservedObject private var updates = UpdateManager.shared

    var body: some View {
        Section {
            Toggle(L("Проверять обновления автоматически", "Check for updates automatically"),
                   isOn: Binding(get: { updates.automaticallyChecksForUpdates },
                                 set: { updates.setAutomaticChecks($0) }))
                .disabled(!updates.isStarted)
            LabeledContent(L("Версия", "Version") + " " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")) {
                Button(L("Проверить обновления…", "Check for Updates…")) { updates.checkForUpdates() }
                    .disabled(updates.isStarted && !updates.canCheckForUpdates)
            }
        } footer: {
            Text(L("Обновления подписаны и проверяются перед установкой. Устанавливаются, только когда вы нажмёте «Установить».",
                   "Updates are signed and verified before installing, and only install when you click Install."))
                .foregroundStyle(.secondary)
        }
    }
}

private struct GeneralPane: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Picker(L("Язык", "Language"), selection: $settings.language) {
                    Text(L("Как в системе", "System default")).tag(AppSettings.Language.system)
                    Text("Русский").tag(AppSettings.Language.ru)
                    Text("English").tag(AppSettings.Language.en)
                }
                .onChange(of: settings.language) { _, _ in
                    SettingsWindowController.shared.relabel()
                }
            }
            Section {
                Toggle(L("Запускать при входе в систему", "Launch at login"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            log("login item error: \(error.localizedDescription)")
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
            UpdatesSection()
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button(L("Выйти из Vaulto Island", "Quit Vaulto Island")) { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct IslandPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker(L("Открывать при наведении", "Open on hover"), selection: $settings.hoverDelay) {
                    Text(L("Сразу", "Instantly")).tag(AppSettings.HoverDelay.instant)
                    Text(L("Через 0,15 с", "After 0.15 s")).tag(AppSettings.HoverDelay.short)
                    Text(L("Через 0,4 с", "After 0.4 s")).tag(AppSettings.HoverDelay.relaxed)
                }
                Toggle(L("Отклик трекпада при открытии", "Trackpad feedback on open"), isOn: $settings.haptics)
            } footer: {
                Text(L("0,4 с — если остров открывается случайно, когда тянешься к меню.",
                       "0.4 s helps if the island opens by accident on the way to the menu bar."))
                    .foregroundStyle(.secondary)
            }
            Section(L("Разделы", "Sections")) {
                Toggle(L("Вкладка «Система» (CPU, память, диск)", "System tab (CPU, memory, disk)"), isOn: $settings.systemTab)
                Toggle(L("Зеркало — проверить камеру перед звонком", "Mirror — check your camera before a call"), isOn: $settings.mirrorTab)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct CalendarPane: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var reminders = ReminderSettings.shared
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        Form {
            Section {
                Toggle(L("Отсчёт у выреза", "Countdown next to the notch"), isOn: $settings.meetingWings)
                Picker(L("Показывать за", "Show it"), selection: $settings.meetingLead) {
                    ForEach(AppSettings.meetingLeadOptions, id: \.self) { minutes in
                        Text(L("\(minutes) мин до начала", "\(minutes) min before")).tag(minutes)
                    }
                }
                .disabled(!settings.meetingWings)
            } header: {
                Text(L("Встречи", "Meetings"))
            } footer: {
                Text(L("Отсчёт у выреза виден всё это время: до начала — сколько ждать, во время встречи — сколько осталось. Напоминания ниже — это короткие сигналы в выбранные минуты. Закончилась раньше — крестик на карточке встречи.",
                       "The countdown stays next to the notch the whole time: time until it starts, then time left. Reminders below are short nudges at the chosen minutes. Ended early? Hit × on the meeting card."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("Показывать остров, когда встреча началась", "Show the island when a meeting starts"), isOn: $settings.meetingStartPeek)
                Picker(L("На сколько", "For"), selection: $settings.meetingStartPeekSeconds) {
                    ForEach(AppSettings.meetingStartPeekOptions, id: \.self) { seconds in
                        Text(L("\(seconds) секунд", "\(seconds) seconds")).tag(seconds)
                    }
                }
                .disabled(!settings.meetingStartPeek)
                Toggle(L("Первую минуту подсвечивать отсчёт у выреза", "Make the notch glow for the first minute"), isOn: $settings.meetingStartGlow)
            } header: {
                Text(L("Начало встречи", "When a meeting starts"))
            } footer: {
                Text(L("Остров раскрывается сам: что за встреча и кнопка «Войти». Наведите курсор — останется открытым. Пока вы диктуете, только подпрыгивает.",
                       "The island opens by itself with the meeting and a Join button. Hover to keep it open. While you dictate, it only bounces."))
                    .foregroundStyle(.secondary)
            }

            Section(L("Напоминания", "Reminders")) {
                Toggle(L("Напоминать перед встречей", "Remind me before meetings"), isOn: $reminders.enabled)
                Picker(L("Как", "How"), selection: $settings.reminderStyle) {
                    Text(L("Подпрыгнуть отсчётом у выреза", "Bounce the countdown")).tag(AppSettings.ReminderStyle.bump)
                    Text(L("Показать остров на 2 секунды", "Show the island for 2 seconds")).tag(AppSettings.ReminderStyle.peek)
                }
                .disabled(!reminders.enabled)
                HStack {
                    Picker(L("Звук", "Sound"), selection: $settings.reminderSound) {
                        Text(L("Без звука", "None")).tag(TimerSounds.silent)
                        Divider()
                        ForEach(TimerSounds.systemSounds, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .onChange(of: settings.reminderSound) { _, name in TimerSounds.shared.play(name) }
                }
                .disabled(!reminders.enabled)
                HStack {
                    Text(L("Когда", "When"))
                    Spacer()
                    ForEach(ReminderSettings.allLeads, id: \.self) { lead in
                        Toggle(L("\(lead) мин", "\(lead) min"), isOn: Binding(
                            get: { reminders.leads.contains(lead) },
                            set: { on in
                                if on { reminders.leads.insert(lead) } else { reminders.leads.remove(lead) }
                            }
                        ))
                        .toggleStyle(.button)
                    }
                }
                .disabled(!reminders.enabled)
            }

            Section {
                if calendar.calendars.isEmpty {
                    Text(calendar.statusLine.isEmpty ? L("Нет доступа к календарям", "No calendar access") : calendar.statusLine)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(groupedSources, id: \.self) { source in
                        ForEach(calendar.calendars.filter { $0.source == source }) { item in
                            Toggle(isOn: Binding(
                                get: { !settings.hiddenCalendars.contains(item.id) },
                                set: { visible in
                                    if visible { settings.hiddenCalendars.remove(item.id) } else { settings.hiddenCalendars.insert(item.id) }
                                }
                            )) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(item.color.map { Color(cgColor: $0) } ?? .gray)
                                        .frame(width: 9, height: 9)
                                    Text(item.title)
                                    Text(source).foregroundStyle(.tertiary).font(.caption)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(L("Показывать календари", "Show calendars"))
            } footer: {
                Text(L("Календари берутся из macOS: Системные настройки → Учётные записи интернета.",
                       "Calendars come from macOS: System Settings → Internet Accounts."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private var groupedSources: [String] {
        var seen = Set<String>()
        return calendar.calendars.map(\.source).filter { seen.insert($0).inserted }
    }
}

private struct TimersPane: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var log = TimeLog.shared
    @State private var previewingNoise = TimerSounds.shared.previewingNoise
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Toggle(L("Вкладка «Таймеры» в острове", "Timers tab in the island"), isOn: $settings.timersTab)
                Toggle(L("Отсчёт у выреза", "Countdown next to the notch"), isOn: $settings.timerWings)
                Toggle(L("Показать остров, когда время вышло", "Show the island when time is up"), isOn: $settings.timerPeek)
            } footer: {
                Text(L("Встреча из календаря у выреза важнее таймера, но закончившийся таймер покажется поверх неё.",
                       "A calendar meeting takes the notch over a timer, but a finished timer still shows on top."))
                    .foregroundStyle(.secondary)
            }

            Section(L("Помодоро", "Pomodoro")) {
                Stepper(value: $settings.pomodoroFocus, in: 5...120, step: 5) {
                    LabeledContent(L("Фокус", "Focus"), value: Fmt.duration(settings.pomodoroFocus))
                }
                Stepper(value: $settings.pomodoroShortBreak, in: 1...30) {
                    LabeledContent(L("Короткий перерыв", "Short break"), value: Fmt.duration(settings.pomodoroShortBreak))
                }
                Stepper(value: $settings.pomodoroLongBreak, in: 5...60, step: 5) {
                    LabeledContent(L("Длинный перерыв", "Long break"), value: Fmt.duration(settings.pomodoroLongBreak))
                }
                Stepper(value: $settings.pomodoroRounds, in: 2...8) {
                    LabeledContent(L("Фокусов до длинного перерыва", "Focus rounds before a long break"), value: "\(settings.pomodoroRounds)")
                }
                Toggle(L("Начинать перерыв сам", "Start breaks automatically"), isOn: $settings.pomodoroAutoBreak)
                Toggle(L("Начинать следующий фокус сам", "Start the next focus automatically"), isOn: $settings.pomodoroAutoFocus)
            }

            Section {
                HStack {
                    Picker(L("Сигнал", "Sound"), selection: $settings.timerSound) {
                        Text(L("Без звука", "None")).tag(TimerSounds.silent)
                        Divider()
                        ForEach(TimerSounds.systemSounds, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    Button {
                        TimerSounds.shared.play()
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .disabled(settings.timerSound == TimerSounds.silent)
                    .help(L("Прослушать", "Preview"))
                }
                .onChange(of: settings.timerSound) { _, _ in TimerSounds.shared.play() }
                LabeledContent(L("Громкость", "Volume")) {
                    Slider(value: $settings.timerVolume, in: 0.1...1) { editing in
                        if !editing { TimerSounds.shared.play() }
                    }
                }
                Toggle(L("Повторять, пока не отреагирую", "Repeat until I respond"), isOn: $settings.timerRepeat)
                Picker(L("Предупредить, что скоро конец", "Warn before the end"), selection: $settings.timerWarning) {
                    Text(L("Нет", "Off")).tag(0)
                    Text(L("За 1 минуту", "1 minute before")).tag(1)
                    Text(L("За 5 минут", "5 minutes before")).tag(5)
                }
                .onChange(of: settings.timerWarning) { _, value in
                    if value > 0 { TimerSounds.shared.play(TimerSounds.warningSound) }
                }
            } header: {
                Text(L("Звук", "Sound"))
            } footer: {
                Text(L("Сигнал повторяется до 30 секунд — пока вы не наведёте на остров или не нажмёте кнопку. Предупреждение — один тихий щелчок.",
                       "The sound repeats for up to 30 seconds — until you hover over the island or press a button. The warning is a single soft tick."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(L("Звук", "Sound"), selection: $settings.focusNoise) {
                    ForEach(FocusNoise.allCases) { noise in
                        Text(noise.name).tag(noise)
                    }
                }
                Picker(L("Когда играть", "Play while"), selection: $settings.noiseScope) {
                    Text(L("Идёт фокус помодоро", "A Pomodoro focus runs")).tag(NoiseScope.focus)
                    Text(L("Идёт любой таймер или секундомер", "Any timer or stopwatch runs")).tag(NoiseScope.anyTimer)
                }
                .disabled(settings.focusNoise == .off)
                LabeledContent(L("Громкость", "Volume")) {
                    HStack {
                        Slider(value: $settings.noiseVolume, in: 0.05...1)
                        Button(previewingNoise ? L("Стоп", "Stop") : L("Прослушать", "Preview")) {
                            TimerSounds.shared.togglePreview()
                            previewingNoise = TimerSounds.shared.previewingNoise
                        }
                    }
                }
                .disabled(settings.focusNoise == .off)
            } header: {
                Text(L("Фоновый звук", "Background sound"))
            } footer: {
                Text(L("На перерывах и на паузе молчит. Звук генерируется на Mac, без файлов и интернета.",
                       "Silent during breaks and pauses. Generated on your Mac — no files, no internet."))
                    .foregroundStyle(.secondary)
            }

            Section {
                Stepper(value: $settings.goalPomodoros, in: 1...16) {
                    LabeledContent(L("Цель: помидоров в день", "Goal: pomodoros a day"), value: "\(settings.goalPomodoros)")
                }
                Toggle(L("Выходные не прерывают серию", "Weekends don't break the streak"), isOn: $settings.streakSkipsWeekends)
                Toggle(L("После сессии спрашивать, что сделано", "Ask what you got done after a session"), isOn: $settings.askNote)
                ProgressHeatmap()
                    .padding(.vertical, 4)
            } header: {
                Text(L("Прогресс", "Progress"))
            } footer: {
                Text(L("Серия — дни подряд хотя бы с одним помидором или 25 минутами работы. Простые таймеры и встречи не считаются.",
                       "A streak is consecutive days with at least one pomodoro or 25 minutes of work. Plain timers and meetings don't count."))
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(L("Записей", "Entries"), value: "\(log.entries.count)")
                Button(L("Очистить историю…", "Clear history…"), role: .destructive) { confirmClear = true }
                    .disabled(log.entries.isEmpty)
            } header: {
                Text(L("История", "History"))
            } footer: {
                Text(L("Сколько длились помидоры, задачи на секундомере, таймеры и встречи вне календаря. Хранится только на этом Mac, \(TimeLog.keepDays) дней.",
                       "How long your pomodoros, stopwatch tasks, timers and off-calendar meetings ran. Stays on this Mac for \(TimeLog.keepDays) days."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
        .confirmationDialog(L("Удалить всю историю таймеров? Пропадут статистика и серия.",
                              "Delete all timer history? Your stats and streak will be lost."), isPresented: $confirmClear) {
            Button(L("Удалить", "Delete"), role: .destructive) { TimeLog.shared.clear() }
        }
        .onDisappear {
            if TimerSounds.shared.previewingNoise { TimerSounds.shared.togglePreview() }
            previewingNoise = false
        }
    }
}

private struct MediaPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle(L("Плеер в раскрытом острове", "Player in the expanded island"), isOn: $settings.mediaPlayer)
                Toggle(L("Обложка и эквалайзер у выреза", "Artwork and equalizer next to the notch"), isOn: $settings.mediaWings)
            } footer: {
                Text(L("Работает с Музыкой, Spotify, браузерами и любым приложением, которое видно в Пункте управления.",
                       "Works with Music, Spotify, browsers and anything shown in Control Center."))
                    .foregroundStyle(.secondary)
            }
            BrowserTabsSection()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Доступ к вкладкам браузеров: состояние по каждому установленному браузеру и что нажать.
private struct BrowserTabsSection: View {
    @ObservedObject private var tabs = BrowserTabs.shared
    /// Перерисовать раз в 2 с: браузер могли открыть или закрыть.
    @State private var tick = 0
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private struct Browser: Identifiable { let id: String; let name: String; let icon: NSImage }

    private static let order = [
        "com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "ru.yandex.desktop.yandex-browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "org.chromium.Chromium",
    ]

    private var browsers: [Browser] {
        Self.order.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return Browser(id: id, name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
        }
    }

    private static func isRunning(_ id: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    var body: some View {
        Section {
            let _ = tick
            ForEach(browsers) { browser in
                BrowserAccessRow(id: browser.id, name: browser.name, icon: browser.icon,
                                 access: tabs.access[browser.id] ?? .unknown, running: Self.isRunning(browser.id))
            }
        } header: {
            Text(L("Вкладки браузеров", "Browser tabs"))
        } footer: {
            Text(L("Браузер показывает macOS только одну вкладку. С доступом остров видит каждую вкладку YouTube, Яндекс Музыки и других медиа-сайтов и управляет той, что вы включили последней. Читаются только название, исполнитель и позиция трека — ничего не уходит в сеть. Firefox так не умеет: в нём остров работает через macOS.",
                   "A browser shows macOS only one tab. With access, the island sees every YouTube, Yandex Music or other media tab and controls the one you started last. It reads only the title, artist and position — nothing leaves your Mac. Firefox doesn't allow this, so there the island works through macOS."))
                .foregroundStyle(.secondary)
        }
        .onAppear { refresh() }
        // Пока открыты настройки — подхватываем включение сами, без кнопки «Проверить».
        .onReceive(timer) { _ in
            guard SettingsWindowController.shared.isVisible else { return }
            tick &+= 1
            refresh()
        }
    }

    private func refresh() {
        for browser in browsers where Self.isRunning(browser.id) && tabs.access[browser.id] != .ok {
            Task { await tabs.recheck(browser.id, ask: false) }
        }
    }
}

private struct BrowserAccessRow: View {
    let id: String
    let name: String
    let icon: NSImage
    let access: BrowserTabs.Access
    let running: Bool

    private var safari: Bool { MediaSource.safari.contains(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                    Text(status).font(.caption).foregroundStyle(access == .ok ? Color.green : .secondary)
                }
                Spacer()
                action
            }
            if running, access == .javaScriptOff {
                Text(instruction)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 32)
            }
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        if !running, access != .ok { return L("Не запущен — откройте, чтобы проверить", "Not running — open it to check") }
        switch access {
        case .ok: return L("Работает", "Works")
        case .javaScriptOff: return L("Остался один шаг в самом браузере", "One last step in the browser")
        case .automationDenied: return L("macOS запретила острову управлять браузером", "macOS doesn't let the island control it")
        case .noResponse: return L("Браузер не ответил", "The browser didn't respond")
        case .needsPermission, .unknown: return L("Выключено", "Off")
        }
    }

    @ViewBuilder private var action: some View {
        if running {
            switch access {
            case .ok:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .javaScriptOff:
                Button(L("Открыть \(name)", "Open \(name)")) {
                    NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate()
                }
            case .automationDenied:
                Button(L("Настройки macOS…", "macOS Settings…")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            case .needsPermission, .unknown, .noResponse:
                Button(L("Включить", "Turn On")) { Task { await BrowserTabs.shared.enable(id) } }
            }
        }
    }

    private var instruction: String {
        safari
            ? L("В Safari: Настройки → Дополнения → «Показывать функции для веб-разработчиков», затем меню «Разработка» → «Разрешить JavaScript из событий Apple». Остров заметит это сам.",
                "In Safari: Settings → Advanced → “Show features for web developers”, then Develop → “Allow JavaScript from Apple Events”. The island picks it up by itself.")
            : L("В меню \(name): «Вид» → «Разработчикам» → «Разрешить JavaScript из событий Apple» (View → Developer → Allow JavaScript from Apple Events). Остров заметит это сам.",
                "In the \(name) menu: View → Developer → Allow JavaScript from Apple Events. The island picks it up by itself.")
    }
}

private struct DictationPane: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var installed = VaultoNote.isInstalled

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if installed {
                        Label(L("Установлен", "Installed"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button(L("Скачать бесплатно", "Get it free")) { VaultoNote.openOrDownload() }
                            .buttonStyle(.borderedProminent)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Vaulto Note")
                        Text(L("Бесплатная офлайн-диктовка на Whisper: зажмите клавишу, говорите — текст появится в любом приложении.",
                               "Free offline Whisper dictation: hold a key, speak, and the text appears in any app."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle(L("Показывать запись у выреза", "Show dictation next to the notch"), isOn: $settings.dictationWings)
                    .disabled(!installed)
            } footer: {
                Text(L("Пока вы диктуете, слева — красная точка и громкость, справа — таймер; потом расшифровка и галочка. Vaulto Note передаёт только состояние записи, но не текст и не звук.",
                       "While you dictate: a red dot and your voice level on the left, a timer on the right; then transcription and a checkmark. Vaulto Note shares only the recording state — never your text or audio."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .onAppear { installed = VaultoNote.isInstalled }
    }
}

/// «Сообщения»: секция на каждый мессенджер, ниже — общее «как показывать».
/// Новый мессенджер — ещё одна секция вроде `MattermostSection`.
private struct MessagesPane: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            MattermostSection()
            Section {
                Toggle(L("Раскрывать остров на 3 секунды", "Open the island for 3 seconds"), isOn: $settings.messagesPeek)
                Toggle(L("Показывать текст сообщения", "Show message text"), isOn: $settings.messagesShowText)
            } header: {
                Text(L("Показ", "Display"))
            } footer: {
                Text(L("Личные сообщения, групповые чаты и @упоминания. Во время диктовки, встреч и звонков остров только подпрыгивает, а пока мессенджер открыт или в нём «Не беспокоить» — молчит.",
                       "Direct messages, group chats and @mentions. During dictation, meetings and calls the island just bounces; it stays quiet while the messenger is in front or set to Do Not Disturb."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(L("Значок у выреза", "Badge by the notch"), selection: $settings.messagesBadge) {
                    Text(L("Все сообщения", "All messages")).tag(AppSettings.MessageBadgeMode.all)
                    Text(L("Только лично мне", "Only to me")).tag(AppSettings.MessageBadgeMode.urgent)
                    Text(L("Не показывать", "Off")).tag(AppSettings.MessageBadgeMode.off)
                }
                Toggle(L("Сколько прошло с сообщения", "Time since the message"), isOn: $settings.messagesElapsed)
                    .disabled(settings.messagesBadge == .off)
            } footer: {
                Text(L("Красный — вам написали лично или упомянули, синий — остальное, включая обычные сообщения в каналах (заглушённые каналы не считаются). Время — с самого старого непрочитанного. Значок пропадает, когда вы прочитаете переписку.",
                       "Red: a direct message or mention. Blue: everything else, including regular channel messages (muted channels don't count). The time is since the oldest unread one. The badge clears once you read the conversation."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct MattermostSection: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var service = MattermostService.shared

    @State private var server = AppSettings.shared.mattermostServer
    @State private var login = ""
    @State private var password = ""
    @State private var code = ""
    @State private var token = ""
    @State private var useToken = false
    @State private var needsCode = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            if service.signedIn { signedInView } else { signInView }
        }
        // Закрыли настройки — пароль и токен не держим в памяти.
        .onDisappear { password = ""; token = ""; code = "" }
        .animation(.easeInOut(duration: 0.2), value: service.signedIn)
        .animation(.easeInOut(duration: 0.2), value: needsCode)
    }

    // MARK: Вход выполнен

    @ViewBuilder
    private var signedInView: some View {
        Section {
            LabeledContent {
                Button(L("Выйти", "Sign Out")) { service.signOut() }
            } label: {
                HStack(spacing: 10) {
                    appIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account)
                        statusLine.font(.callout)
                    }
                }
            }
            Toggle(L("Показывать сообщения", "Show messages"), isOn: $settings.mattermostEnabled)
                .onChange(of: settings.mattermostEnabled) { _, _ in service.restart() }
        } header: {
            Text("Mattermost")
        }
    }

    private var account: String {
        if case .connected(let username) = service.status { return "@\(username) · \(service.serverHost)" }
        return service.serverHost
    }

    @ViewBuilder
    private var statusLine: some View {
        switch service.status {
        case .off:
            Text(L("Выключено", "Off")).foregroundStyle(.secondary)
        case .connecting:
            Text(L("Подключение…", "Connecting…")).foregroundStyle(.secondary)
        case .connected:
            Label(L("Подключено", "Connected"), systemImage: "circle.fill")
                .labelStyle(StatusDotStyle(color: .green))
                .foregroundStyle(.secondary)
        case .failed(let reason):
            Label(reason, systemImage: "circle.fill")
                .labelStyle(StatusDotStyle(color: .orange))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Вход

    @ViewBuilder
    private var signInView: some View {
        Section {
            LabeledContent {
                EmptyView()
            } label: {
                HStack(spacing: 10) {
                    appIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mattermost")
                        Text(L("Войдите, чтобы видеть сообщения в острове", "Sign in to see messages in the island"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            TextField(L("Сервер", "Server"), text: $server, prompt: Text("mattermost.company.com"))
            if useToken {
                SecureField(L("Токен", "Token"), text: $token, prompt: Text("Personal Access Token"))
            } else {
                TextField(L("Логин", "Username"), text: $login, prompt: Text(L("имя или почта", "name or email")))
                SecureField(L("Пароль", "Password"), text: $password, prompt: Text(L("обязательно", "required")))
                if needsCode {
                    TextField(L("Код 2FA", "2FA code"), text: $code, prompt: Text("123456"))
                }
            }
        } footer: {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 10) {
                    Button(useToken ? L("Войти по паролю", "Use password") : L("Войти по токену", "Use a token")) {
                        useToken.toggle(); error = nil
                    }
                    .buttonStyle(.link)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button(L("Войти", "Sign In"), action: signIn)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || !canSubmit)
                }
                if let message = error ?? serverHint ?? expiredMessage {
                    Text(message)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(useToken
                     ? L("Токен: Профиль → Безопасность → Personal Access Tokens, если их разрешил администратор.",
                         "Token: Profile → Security → Personal Access Tokens, if your admin allows them.")
                     : L("Пароль не сохраняется — в Связке ключей остаётся только сессия. Вход через SSO не поддерживается.",
                         "Your password isn't stored — only the session, in the Keychain. SSO sign-in isn't supported."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Адрес введён, но не годится (например, http://) — говорим почему кнопка неактивна.
    private var serverHint: String? {
        let trimmed = server.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, MattermostService.normalize(trimmed) == nil else { return nil }
        return L("Нужен адрес https:// — по http пароль ушёл бы открытым текстом",
                 "An https:// address is required — over http your password would travel in clear text")
    }

    /// Сервер отверг прежнюю сессию — объясняем, почему снова просим войти.
    private var expiredMessage: String? {
        if case .failed(let reason) = service.status { return reason }
        return nil
    }

    private var appIcon: some View {
        Group {
            if let icon = MessageSource.mattermost.appIcon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .resizable().scaledToFit().padding(4)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 32, height: 32)
    }

    private var canSubmit: Bool {
        guard MattermostService.normalize(server) != nil else { return false }
        if useToken { return !token.trimmingCharacters(in: .whitespaces).isEmpty }
        return !login.isEmpty && !password.isEmpty && (!needsCode || !code.isEmpty)
    }

    private func signIn() {
        guard canSubmit, let url = MattermostService.normalize(server) else { return }
        error = nil
        server = url.absoluteString
        if useToken {
            finish(url, token.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        busy = true
        Task {
            let result = await MattermostService.login(server: url, login: login, password: password, code: code)
            busy = false
            switch result {
            case .token(let session):
                finish(url, session)
            case .needsCode:
                needsCode = true
                error = L("Введите код из приложения 2FA", "Enter the code from your 2FA app")
            case .failed(let reason):
                error = reason
            }
        }
    }

    private func finish(_ url: URL, _ secret: String) {
        password = ""; code = ""; token = ""; needsCode = false
        service.signIn(server: url, secret: secret)
    }
}

/// «● Подключено» — цветная точка и серый текст.
private struct StatusDotStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 6)).foregroundStyle(color)
            configuration.title
        }
    }
}

private struct AboutPane: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            Text("Vaulto Island").font(.title2.weight(.semibold))
            Text(L("Версия", "Version") + " " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"))
                .foregroundStyle(.secondary)
            Text(L("Динамический остров для MacBook: встречи, музыка, система.\nБесплатно и с открытым кодом. Часть экосистемы Vaulto.",
                   "A Dynamic Island for your MacBook: meetings, music, system.\nFree and open source. Part of the Vaulto family."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Link("GitHub", destination: URL(string: "https://github.com/dirusanov/vaulto-island")!)
                Link(L("Сообщить о проблеме", "Report an issue"),
                     destination: URL(string: "https://github.com/dirusanov/vaulto-island/issues")!)
                Link("Vaulto Note", destination: URL(string: "https://github.com/dirusanov/vaulto-note-mac")!)
            }
            .font(.callout)
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}
