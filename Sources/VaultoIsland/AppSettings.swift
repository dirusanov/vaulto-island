import AppKit
import Combine
import SwiftUI

/// Все пользовательские настройки Vaulto Island (UserDefaults). Меняются из окна настроек и применяются сразу.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    enum Language: String, CaseIterable, Identifiable {
        case system, ru, en
        var id: String { rawValue }
    }

    enum HoverDelay: String, CaseIterable, Identifiable {
        case instant, short, relaxed
        var id: String { rawValue }
        var seconds: Double {
            switch self {
            case .instant: return 0.03
            case .short: return 0.15
            case .relaxed: return 0.4
            }
        }
    }

    @Published var language: Language { didSet { save(language.rawValue, "language") } }
    @Published var hoverDelay: HoverDelay { didSet { save(hoverDelay.rawValue, "hoverDelay") } }
    @Published var haptics: Bool { didSet { save(haptics, "haptics") } }

    @Published var meetingWings: Bool { didSet { save(meetingWings, "meetingWings") } }
    /// За сколько минут до начала появляются крылья встречи.
    @Published var meetingLead: Int { didSet { save(meetingLead, "meetingLead") } }
    /// Календари, скрытые из острова (calendarIdentifier).
    @Published var hiddenCalendars: Set<String> { didSet { save(Array(hiddenCalendars), "hiddenCalendars") } }

    /// Как напоминать о встрече: подпрыгнуть отсчётом у выреза или коротко показать остров.
    enum ReminderStyle: String, CaseIterable, Identifiable {
        case bump, peek
        var id: String { rawValue }
    }
    @Published var reminderStyle: ReminderStyle { didSet { save(reminderStyle.rawValue, "reminderStyle") } }
    /// Встреча началась — раскрыть остров на несколько секунд: что за встреча и «Войти».
    @Published var meetingStartPeek: Bool { didSet { save(meetingStartPeek, "meetingStartPeek") } }
    @Published var meetingStartPeekSeconds: Int { didSet { save(meetingStartPeekSeconds, "meetingStartPeekSeconds") } }
    /// Первую минуту встречи кольцо у выреза светится и пульсирует.
    @Published var meetingStartGlow: Bool { didSet { save(meetingStartGlow, "meetingStartGlow") } }
    static let meetingStartPeekOptions = [5, 10, 20]

    @Published var mediaPlayer: Bool { didSet { save(mediaPlayer, "mediaPlayer") } }
    @Published var mediaWings: Bool { didSet { save(mediaWings, "mediaWings") } }
    /// Подсказку «Управлять вкладками браузера» закрыли крестиком.
    @Published var mediaTabsHintDismissed: Bool { didSet { save(mediaTabsHintDismissed, "mediaTabsHintDismissed") } }
    /// Запись из Vaulto Note в крыльях и баннером в раскрытом острове.
    @Published var dictationWings: Bool { didSet { save(dictationWings, "dictationWings") } }
    @Published var systemTab: Bool { didSet { save(systemTab, "systemTab") } }
    @Published var mirrorTab: Bool { didSet { save(mirrorTab, "mirrorTab") } }

    // Таймеры и помодоро.
    @Published var timersTab: Bool { didSet { save(timersTab, "timersTab") } }
    @Published var timerWings: Bool { didSet { save(timerWings, "timerWings") } }
    /// Когда время вышло — показать остров на несколько секунд (иначе только «подпрыгнуть»).
    @Published var timerPeek: Bool { didSet { save(timerPeek, "timerPeek") } }
    @Published var pomodoroFocus: Int { didSet { save(pomodoroFocus, "pomodoroFocus") } }
    @Published var pomodoroShortBreak: Int { didSet { save(pomodoroShortBreak, "pomodoroShortBreak") } }
    @Published var pomodoroLongBreak: Int { didSet { save(pomodoroLongBreak, "pomodoroLongBreak") } }
    /// Фокусов до длинного перерыва.
    @Published var pomodoroRounds: Int { didSet { save(pomodoroRounds, "pomodoroRounds") } }
    @Published var pomodoroAutoBreak: Bool { didSet { save(pomodoroAutoBreak, "pomodoroAutoBreak") } }
    @Published var pomodoroAutoFocus: Bool { didSet { save(pomodoroAutoFocus, "pomodoroAutoFocus") } }
    /// Имя системного звука или "none".
    @Published var timerSound: String { didSet { save(timerSound, "timerSound") } }
    @Published var timerVolume: Double { didSet { save(timerVolume, "timerVolume") } }
    /// Повторять сигнал, пока не отреагируешь.
    @Published var timerRepeat: Bool { didSet { save(timerRepeat, "timerRepeat") } }
    @Published var focusNoise: FocusNoise {
        didSet {
            save(focusNoise.rawValue, "focusNoise")
            TimerSounds.shared.updateNoise()
        }
    }
    @Published var noiseScope: NoiseScope {
        didSet {
            save(noiseScope.rawValue, "noiseScope")
            TimerSounds.shared.updateNoise()
        }
    }
    /// После сессии помодоро или секундомера спросить «что сделали».
    @Published var askNote: Bool { didSet { save(askNote, "askNote") } }
    /// Цель на день — столько помидоров.
    @Published var goalPomodoros: Int { didSet { save(goalPomodoros, "goalPomodoros") } }
    /// Выходные без фокуса не обрывают серию.
    @Published var streakSkipsWeekends: Bool { didSet { save(streakSkipsWeekends, "streakSkipsWeekends") } }
    /// Тихий сигнал за N минут до конца таймера (0 — выключено).
    @Published var timerWarning: Int { didSet { save(timerWarning, "timerWarning") } }
    /// Звук напоминания о встрече ("none" — без звука).
    @Published var reminderSound: String { didSet { save(reminderSound, "reminderSound") } }
    // Сообщения из мессенджеров (общее для всех источников).
    /// Раскрыть остров на 3 секунды (иначе только подпрыгнуть).
    @Published var messagesPeek: Bool { didSet { save(messagesPeek, "messagesPeek") } }
    /// Показывать текст сообщения (иначе только «Новое сообщение»).
    @Published var messagesShowText: Bool { didSet { save(messagesShowText, "messagesShowText") } }
    /// Значок у выреза: выключен / только лично вам (красный) / все сообщения (красный и синий).
    enum MessageBadgeMode: String, CaseIterable, Identifiable {
        case off, urgent, all
        var id: String { rawValue }
    }
    @Published var messagesBadge: MessageBadgeMode { didSet { save(messagesBadge.rawValue, "messagesBadge") } }
    /// Рядом со значком — сколько прошло с самого старого непрочитанного.
    @Published var messagesElapsed: Bool { didSet { save(messagesElapsed, "messagesElapsed") } }
    // Mattermost. Сессия или токен — в Связке ключей (MattermostToken).
    @Published var mattermostEnabled: Bool { didSet { save(mattermostEnabled, "mattermostEnabled") } }
    @Published var mattermostServer: String { didSet { save(mattermostServer, "mattermostServer") } }
    @Published var noiseVolume: Double {
        didSet {
            save(noiseVolume, "noiseVolume")
            TimerSounds.shared.updateNoise()
        }
    }

    static let meetingLeadOptions = [5, 10, 15, 30]

    private init() {
        Self.migrateFromLocalBuild()
        let store = UserDefaults.standard
        func get<T>(_ key: String, _ fallback: T) -> T {
            store.object(forKey: "islet." + key) as? T ?? fallback
        }
        language = Language(rawValue: get("language", "system")) ?? .system
        hoverDelay = HoverDelay(rawValue: get("hoverDelay", "short")) ?? .short
        haptics = get("haptics", true)
        meetingWings = get("meetingWings", true)
        meetingLead = get("meetingLead", 15)
        hiddenCalendars = Set(get("hiddenCalendars", [String]()))
        reminderStyle = ReminderStyle(rawValue: get("reminderStyle", "bump")) ?? .bump
        meetingStartPeek = get("meetingStartPeek", true)
        meetingStartPeekSeconds = get("meetingStartPeekSeconds", 10)
        meetingStartGlow = get("meetingStartGlow", true)
        mediaPlayer = get("mediaPlayer", true)
        mediaWings = get("mediaWings", true)
        mediaTabsHintDismissed = get("mediaTabsHintDismissed", false)
        dictationWings = get("dictationWings", true)
        systemTab = get("systemTab", true)
        mirrorTab = get("mirrorTab", true)
        timersTab = get("timersTab", true)
        timerWings = get("timerWings", true)
        timerPeek = get("timerPeek", true)
        pomodoroFocus = get("pomodoroFocus", 25)
        pomodoroShortBreak = get("pomodoroShortBreak", 5)
        pomodoroLongBreak = get("pomodoroLongBreak", 15)
        pomodoroRounds = get("pomodoroRounds", 4)
        pomodoroAutoBreak = get("pomodoroAutoBreak", true)
        pomodoroAutoFocus = get("pomodoroAutoFocus", false)
        timerSound = get("timerSound", "Glass")
        timerVolume = get("timerVolume", 0.8)
        timerRepeat = get("timerRepeat", true)
        focusNoise = FocusNoise(rawValue: get("focusNoise", "off")) ?? .off
        noiseVolume = get("noiseVolume", 0.35)
        noiseScope = NoiseScope(rawValue: get("noiseScope", "focus")) ?? .focus
        timerWarning = get("timerWarning", 0)
        goalPomodoros = get("goalPomodoros", 6)
        askNote = get("askNote", true)
        streakSkipsWeekends = get("streakSkipsWeekends", true)
        reminderSound = get("reminderSound", "none")
        mattermostEnabled = get("mattermostEnabled", false)
        mattermostServer = get("mattermostServer", "")
        messagesPeek = get("messagesPeek", true)
        messagesShowText = get("messagesShowText", true)
        messagesBadge = MessageBadgeMode(rawValue: get("messagesBadge", "all")) ?? .all
        messagesElapsed = get("messagesElapsed", true)
    }

    /// Earlier builds were "Islet" (`local.islet`) and "Vaulto Islet" (`com.vaulto.islet`);
    /// carry their settings over once. Keys keep the historical `islet.` prefix.
    private static func migrateFromLocalBuild() {
        let store = UserDefaults.standard
        guard !store.bool(forKey: "islet.migrated") else { return }
        for domain in ["com.vaulto.islet", "local.islet"] where domain != Bundle.main.bundleIdentifier {
            guard let old = UserDefaults(suiteName: domain)?.dictionaryRepresentation() else { continue }
            for (key, value) in old where key.hasPrefix("islet.") && key != "islet.migrated" && store.object(forKey: key) == nil {
                store.set(value, forKey: key)
            }
        }
        store.set(true, forKey: "islet.migrated")
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: "islet." + key)
    }

    /// Язык, которым реально говорит интерфейс.
    var lang: Language {
        if let forced = ProcessInfo.processInfo.environment["ISLAND_LANG"].flatMap(Language.init), forced != .system {
            return forced
        }
        switch language {
        case .ru, .en: return language
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.hasPrefix("ru") ? .ru : .en
        }
    }

    var locale: Locale { Locale(identifier: lang == .ru ? "ru_RU" : "en_US") }
}

// MARK: - Локализация
// Два языка, переключение на лету без перезапуска: строка пишется парой прямо в месте использования.

@MainActor
func L(_ ru: String, _ en: String) -> String {
    AppSettings.shared.lang == .en ? en : ru
}

/// «1 минута / 2 минуты / 5 минут» и «1 minute / 2 minutes».
@MainActor
func Lplural(_ n: Int, ru one: String, _ few: String, _ many: String, en enOne: String, _ enMany: String) -> String {
    if AppSettings.shared.lang == .en { return n == 1 ? enOne : enMany }
    let mod10 = n % 10, mod100 = n % 100
    if (11...14).contains(mod100) { return many }
    switch mod10 {
    case 1: return one
    case 2, 3, 4: return few
    default: return many
    }
}

enum Fmt {
    /// Время в формате системы (12/24 ч берём из настроек macOS, а не из языка интерфейса).
    @MainActor static func time(_ date: Date) -> String {
        let lang = AppSettings.shared.lang
        if let cached = timeFormatters[lang] { return cached.string(from: date) }
        let f = DateFormatter()
        f.locale = AppSettings.shared.locale
        f.dateFormat = uses24h ? "HH:mm" : "h:mm a"
        timeFormatters[lang] = f
        return f.string(from: date)
    }

    @MainActor private static var timeFormatters: [AppSettings.Language: DateFormatter] = [:]

    static let uses24h: Bool = {
        (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "H").contains("H")
    }()

    /// «через 25 мин», «через 1 ч 20 мин» / «in 25 min», «in 1 h 20 min».
    @MainActor static func until(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded(.up)))
        return L("через ", "in ") + duration(minutes)
    }

    /// «ещё 23 мин» / «23 min left».
    @MainActor static func left(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return AppSettings.shared.lang == .en ? "\(duration(minutes)) left" : "ещё \(duration(minutes))"
    }

    @MainActor static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) " + L("мин", "min") }
        let h = minutes / 60, m = minutes % 60
        let hours = "\(h) " + L("ч", "h")
        return m == 0 ? hours : "\(hours) \(m) " + L("мин", "min")
    }
}
