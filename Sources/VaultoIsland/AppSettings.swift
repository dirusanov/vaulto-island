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

    @Published var mediaPlayer: Bool { didSet { save(mediaPlayer, "mediaPlayer") } }
    @Published var mediaWings: Bool { didSet { save(mediaWings, "mediaWings") } }
    /// Запись из Vaulto Note в крыльях и баннером в раскрытом острове.
    @Published var dictationWings: Bool { didSet { save(dictationWings, "dictationWings") } }
    @Published var systemTab: Bool { didSet { save(systemTab, "systemTab") } }
    @Published var mirrorTab: Bool { didSet { save(mirrorTab, "mirrorTab") } }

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
        mediaPlayer = get("mediaPlayer", true)
        mediaWings = get("mediaWings", true)
        dictationWings = get("dictationWings", true)
        systemTab = get("systemTab", true)
        mirrorTab = get("mirrorTab", true)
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
