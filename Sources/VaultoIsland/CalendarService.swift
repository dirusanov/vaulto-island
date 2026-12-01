import AppKit
import EventKit
import Combine
import Foundation

struct CalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let source: String
    let color: CGColor?
}

struct AgendaEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarTitle: String
    var calendarID: String = ""
    let color: CGColor?
    let location: String?
    let notes: String?
    let meetingURL: URL?
    let links: [URL]
    let isVideoCall: Bool
    /// Я отклонил приглашение — такие не считаем встречами.
    var declined: Bool = false
    /// Повторяющаяся: ссылка ical:// открыла бы первое вхождение серии, а не сегодняшнее.
    var recurring: Bool = false

    /// «Zoom», «Google Meet», «Телемост»… — где проходит встреча.
    /// Все ссылки на встречи (бывает и Контур.Толк, и Jitsi в одном событии).
    var meetingLinks: [URL] { links.filter(MeetingLinks.isMeeting) }

    var meetingService: String? {
        guard let name = meetingURL.flatMap({ MeetingLinks.provider(for: $0)?.name }), !name.isEmpty else { return nil }
        return name
    }
}

/// Reads the calendars already synced by macOS (Google, iCloud, Exchange…) through EventKit.
/// No OAuth, no Google Cloud project: if the account is in System Settings → Internet Accounts,
/// its events are here.
@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    @Published private(set) var authorization: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    /// События календарей и встречи вне календаря (LocalMeetings), по времени.
    @Published private(set) var events: [AgendaEvent] = []
    /// Только то, что пришло из календарей macOS.
    private var fetched: [AgendaEvent] = []
    @Published private(set) var calendarNames: [String] = []
    /// Все календари macOS (для настроек), включая скрытые.
    @Published private(set) var calendars: [CalendarInfo] = []
    private var settingsWatch: AnyCancellable?
    @Published private(set) var statusLine: String = ""
    @Published private(set) var tick: Date = Date()

    /// Called when a meeting crosses one of the configured lead times.
    var onReminder: ((AgendaEvent, Int) -> Void)?

    private var firedReminders: [String: Date] = [:]
    private var lastCheck: Date = Date()

    private let store = EKEventStore()
    private var refreshTimer: Timer?
    private var observer: NSObjectProtocol?
    private var lastFetch: Date = .distantPast

    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh(force: true) }
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tick = Date()
                self.checkReminders()
                if Date().timeIntervalSince(self.lastFetch) > 120 {
                    await self.refresh(force: true)
                }
            }
        }

        settingsWatch = AppSettings.shared.$hiddenCalendars
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { @MainActor in await self?.refresh(force: true) } }

        Task { await requestAccess() }
    }

    func requestAccess() async {
        authorization = EKEventStore.authorizationStatus(for: .event)
        if authorization == .notDetermined {
            do {
                _ = try await store.requestFullAccessToEvents()
            } catch {
                log("calendar access error: \(error.localizedDescription)")
            }
            authorization = EKEventStore.authorizationStatus(for: .event)
        }
        log("calendar authorization = \(authorization.rawValue) (3 = full access)")
        await refresh(force: true)
    }

    func refresh(force: Bool = false) async {
        guard authorization == .fullAccess else {
            publishEvents()
            statusLine = authorization == .denied
                ? L("нет доступа: Системные настройки → Конфиденциальность → Календари",
                    "no access: System Settings → Privacy → Calendars")
                : L("жду разрешения на календарь", "waiting for calendar access")
            return
        }
        if !force, Date().timeIntervalSince(lastFetch) < 45 { return }
        lastFetch = Date()

        let all = store.calendars(for: .event).filter { !$0.title.isEmpty }
        self.calendars = all
            .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title, color: $0.cgColor) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
        let hidden = AppSettings.shared.hiddenCalendars
        let calendars = all.filter { !hidden.contains($0.calendarIdentifier) }
        calendarNames = calendars.map { "\($0.title)" }.sorted()
        guard !calendars.isEmpty else {
            fetched = []
            publishEvents()
            statusLine = L("все календари скрыты в настройках", "all calendars are hidden in Settings")
            return
        }

        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-12 * 3600)
        let end = Date().addingTimeInterval(8 * 24 * 3600)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let raw = store.events(matching: predicate)

        if force {
            for cal in calendars {
                let wide = store.predicateForEvents(
                    withStart: Date().addingTimeInterval(-30 * 86400),
                    end: Date().addingTimeInterval(30 * 86400),
                    calendars: [cal]
                )
                log("calendar «\(cal.title)» source=\(cal.source.title) type=\(cal.source.sourceType.rawValue) ±30d=\(store.events(matching: wide).count)")
            }
        }

        let now = Date()
        let mapped: [AgendaEvent] = raw.compactMap { event in
            // keep finished events only briefly, so "now" rows can show «до 11:00»
            guard event.endDate > now.addingTimeInterval(-300) else { return nil }
            let links = Self.links(event: event)
            let meeting = links.first(where: Self.isMeeting)
            return AgendaEvent(
                id: event.eventIdentifier ?? UUID().uuidString,
                title: event.title?.isEmpty == false ? event.title : L("(без названия)", "(untitled)"),
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                calendarTitle: event.calendar?.title ?? "",
                calendarID: event.calendar?.calendarIdentifier ?? "",
                color: event.calendar?.cgColor,
                location: event.location?.isEmpty == false ? event.location : nil,
                notes: Self.cleanNotes(event.notes),
                meetingURL: meeting,
                links: links,
                isVideoCall: meeting != nil,
                declined: event.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .declined,
                recurring: event.hasRecurrenceRules
            )
        }
        .sorted { ($0.start, $0.title) < ($1.start, $1.title) }

        fetched = mapped
        publishEvents()
        if ProcessInfo.processInfo.environment["ISLAND_DUMP_EVENTS"] != nil {
            for event in mapped where !event.links.isEmpty {
                log("event «\(event.title)» \(event.start) meeting=\(event.meetingURL?.absoluteString ?? "—") links=\(event.links.map(\.absoluteString))")
            }
        }
        tick = Date()
        if let next = nextEvent {
            log("next: «\(next.title)» \(next.start.formatted(date: .omitted, time: .shortened)) meeting=\(next.meetingURL?.absoluteString ?? "нет")")
        }
        statusLine = mapped.isEmpty
            ? L("в ближайшие дни свободно", "nothing coming up")
            : L("\(mapped.count) событий", "\(mapped.count) events")
        log("calendar refresh: \(mapped.count) events from \(calendarNames.count) calendars")
        checkReminders()
    }

    /// Собрать ленту: календари + встречи вне календаря (+ тестовая встреча).
    func publishEvents() {
        var all = fetched + LocalMeetings.shared.agendaEvents
        if let fake = Self.fakeMeetingEvent { all.append(fake) }
        events = all.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    // MARK: - Reminders

    /// Fires at most one reminder per event per crossing: 10 мин → 5 мин → старт.
    func checkReminders() {
        let settings = ReminderSettings.shared
        guard settings.enabled, !settings.leads.isEmpty else { return }
        let now = Date()

        // Чистим по времени, а не по наличию события: список может на миг прийти без него
        // (store ещё не проиндексировал), и тогда напоминание сработало бы дважды.
        firedReminders = firedReminders.filter { Date().timeIntervalSince($0.value) < 12 * 3600 }

        for event in events where !event.isAllDay && event.start > now {
            let minutesUntilStart = event.start.timeIntervalSince(now) / 60
            // Наименьший порог, который уже наступил: 8 мин до встречи → порог 10,
            // 4 мин → порог 5. Так один переход = одно напоминание.
            let applicable = settings.leads
                .filter { Double($0) >= minutesUntilStart }
                .min()
            guard let lead = applicable else { continue }

            let key = "\(event.id)@\(lead)"
            guard firedReminders[key] == nil else { continue }
            guard ReminderCenter.shared.pending?.event.id != event.id else { continue }
            // Пороги, которые уже пройдены раньше, помечаем, чтобы не объявить их задним числом.
            for earlier in settings.leads where earlier > lead {
                firedReminders["\(event.id)@\(earlier)"] = Date()
            }
            log("reminder -\(lead) мин: «\(event.title)» в \(event.start.formatted(date: .omitted, time: .shortened))")
            onReminder?(event, lead)
        }
        lastCheck = now
    }

    /// Events that are running right now or start later today.
    var upcomingToday: [AgendaEvent] {
        let endOfDay = Calendar.current.startOfDay(for: Date()).addingTimeInterval(24 * 3600)
        return events.filter { !$0.isAllDay && $0.start < endOfDay && !isMeetingDismissed($0) }
    }

    /// Скрытые руками встречи, которые сейчас идут или скоро начнутся — их можно вернуть.
    var hiddenActive: [AgendaEvent] {
        let now = Date()
        return events.filter {
            !$0.isAllDay && isMeetingDismissed($0) && $0.end > now
                && $0.start.timeIntervalSince(now) <= MeetingActivity.leadWindow
        }
    }

    /// Первая встреча завтра (без «весь день» и скрытых).
    var firstTomorrow: AgendaEvent? {
        events.first { !$0.isAllDay && !isMeetingDismissed($0) && Calendar.current.isDateInTomorrow($0.start) }
    }

    var nextEvent: AgendaEvent? {
        let now = Date()
        let visible = events.filter { !$0.isAllDay && !isMeetingDismissed($0) }
        if let running = visible.first(where: { $0.start <= now && $0.end > now }) {
            return running
        }
        return visible.first {
            $0.start > now && $0.start.timeIntervalSince(now) < 7 * 24 * 3600
        }
    }

    // MARK: - Debug hooks (driven by env vars, never by normal UI)

    /// `ISLAND_SEED_TEST=1` — create a throwaway event 10 minutes from now.
    func seedTestEvent() {
        guard authorization == .fullAccess else {
            log("seed skipped: no calendar access")
            return
        }
        guard let calendar = store.calendars(for: .event).first(where: { $0.allowsContentModifications }) else {
            log("seed skipped: no writable calendar")
            return
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = "Тест Vaulto Island"
        let offset = Double(ProcessInfo.processInfo.environment["ISLAND_SEED_MIN"] ?? "") ?? 10
        event.startDate = Date().addingTimeInterval(offset * 60)
        event.endDate = event.startDate.addingTimeInterval(30 * 60)
        event.notes = "Проверка ссылки на встречу: https://meet.google.com/island-smoke-test"
        do {
            try store.save(event, span: .thisEvent)
            log("seeded test event in «\(calendar.title)»")
        } catch {
            log("seed failed: \(error.localizedDescription)")
        }
        Task { await refresh(force: true) }
    }

    /// `ISLAND_CLEAN_TEST=1` — delete every event whose title is the test marker.
    func removeTestEvents() {
        guard authorization == .fullAccess else { return }
        let predicate = store.predicateForEvents(
            withStart: Date().addingTimeInterval(-2 * 86400),
            end: Date().addingTimeInterval(2 * 86400),
            calendars: nil
        )
        let marks = store.events(matching: predicate).filter { $0.title == "Тест Vaulto Island" }
        for mark in marks {
            do {
                try store.remove(mark, span: .thisEvent)
                log("removed test event")
            } catch {
                log("remove failed: \(error.localizedDescription)")
            }
        }
        Task { await refresh(force: true) }
    }

    /// Есть ли что показать про сегодня. Без доступа к календарю — да: нужна подсказка про доступ.
    var hasAgendaToday: Bool {
        guard authorization == .fullAccess || !LocalMeetings.shared.today.isEmpty else { return true }
        if let next = nextEvent, Calendar.current.isDateInToday(next.start) || next.start <= Date() { return true }
        return !hiddenActive.isEmpty || !allDayToday.isEmpty
    }

    var allDayToday: [AgendaEvent] {
        events.filter { $0.isAllDay && Calendar.current.isDateInToday($0.start) }
    }

    /// Открыть событие в Calendar.app. Без AppleScript: он синхронный, если Календарь не запущен —
    /// висит ~6 с на главном потоке и падает с -600, и весь остров на это время замерзает.
    /// Схему `ical://ekevent/<id>?method=show&options=more` Календарь понимает сам (так делает MeetingBar).
    func openInCalendar(_ event: AgendaEvent) {
        guard !LocalMeetings.isLocal(event) else { return }
        if event.recurring {
            showDayInCalendar(event.start)
            return
        }
        // Двоеточие и @ в id оставляем как есть: с «%3A» Календарь ссылку не узнаёт.
        let allowed = CharacterSet.urlPathAllowed.union(CharacterSet(charactersIn: ":@"))
        let encoded = event.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? event.id
        if let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more") {
            log("calendar open: \(url.absoluteString)")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(url, configuration: config)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        }
    }

    /// День встречи в Календаре (вид «День»). osascript — отдельным процессом в фоне,
    /// чтобы запуск Календаря не держал главный поток.
    private func showDayInCalendar(_ date: Date) {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour], from: date)
        let script = """
        tell application "Calendar"
            launch
            activate
            set d to current date
            set day of d to 1
            set year of d to \(c.year ?? 2026)
            set month of d to \(c.month ?? 1)
            set day of d to \(c.day ?? 1)
            set hours of d to \(c.hour ?? 9)
            switch view to day view
            view calendar at d
        end tell
        """
        log("calendar open day \(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        task.terminationHandler = { process in
            let status = process.terminationStatus
            guard status != 0 else { return }
            DispatchQueue.main.async {
                log("calendar day view failed (\(status)), открываю Календарь")
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
            }
        }
        do { try task.run() } catch {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        }
    }

    // MARK: - Meeting links



    /// Ссылка на встречу ищется во всём тексте (в том числе в служебном блоке Google Meet),
    /// а «прочие ссылки» — только в очищенных заметках, без tel.meet / support.google.
    private static func links(event: EKEvent) -> [URL] {
        var text: [String] = []
        if let url = event.url?.absoluteString { text.append(url) }
        if let location = event.location { text.append(location) }
        if let notes = event.notes { text.append(notes) }

        var seen = Set<String>()
        var meetings: [URL] = []
        for chunk in text {
            for url in allLinks(in: chunk) where isMeeting(url) && seen.insert(url.absoluteString).inserted {
                meetings.append(url)
            }
        }
        var others: [URL] = []
        var cleanText: [String] = []
        if let url = event.url?.absoluteString { cleanText.append(url) }
        if let location = event.location { cleanText.append(location) }
        if let notes = cleanNotes(event.notes) { cleanText.append(notes) }
        for chunk in cleanText {
            for url in allLinks(in: chunk) where !isMeeting(url) && seen.insert(url.absoluteString).inserted {
                others.append(url)
            }
        }
        return meetings + others
    }

    /// Убирает служебный блок, который Google Calendar вставляет в описание:
    /// «-::~:~::~:~…::-  Присоединиться через Google Meet: …  -::~:~::~:~…::-».
    static func cleanNotes(_ notes: String?) -> String? {
        guard var text = notes else { return nil }
        let marker = #"-::~[:~]*::-"#
        if let regex = try? NSRegularExpression(pattern: marker + #"[\s\S]*?"# + marker) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        // Если закрывающего маркера нет — режем от первого маркера до конца.
        if let range = text.range(of: marker, options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        text = text
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)   // HTML из Google
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func isMeeting(_ url: URL) -> Bool { MeetingLinks.isMeeting(url) }

    private static func allLinks(in text: String) -> [URL] {
        // Только ASCII-символы адреса: в описаниях к ссылке бывает приклеено слово
        // («…/ixo68qe9ua14Онлайн») — кириллица уже не часть ссылки.
        let pattern = #"https?://[A-Za-z0-9\-._~:/?#\[\]@!$&*+,;=%]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var result: [URL] = []
        for match in regex.matches(in: text, range: range) {
            guard let r = Range(match.range, in: text) else { continue }
            let raw = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);"))
            if let url = URL(string: raw) { result.append(MeetingLinks.unwrap(url)) }
        }
        return result
    }
}

func log(_ line: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    let stamp = formatter.string(from: Date())
    FileHandle.standardError.write("[\(stamp)] \(line)\n".data(using: .utf8)!)
}

// MARK: - Demo data (`ISLAND_DEMO=1`): screenshots and UI work without touching real calendars

extension CalendarService {
    func loadDemo() {
        let now = Date()
        let cal = Calendar.current
        func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }
        func todayAt(_ h: Int, _ m: Int) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: now) ?? now }
        let scenario = ProcessInfo.processInfo.environment["ISLAND_DEMO"] ?? "1"
        // Hero meeting: "live" — 18 min in; default — starts in 6 min.
        let heroStart = scenario == "live" ? at(-18) : at(6)
        let indigo = NSColor.systemIndigo.cgColor, teal = NSColor.systemTeal.cgColor
        let orange = NSColor.systemOrange.cgColor, pink = NSColor.systemPink.cgColor
        let meet = URL(string: "https://meet.google.com/abc-defg-hij")!
        let zoom = URL(string: "https://us02web.zoom.us/j/81234567890")!
        func event(_ id: String, _ title: String, _ start: Date, _ minutes: Double, _ color: CGColor,
                   links: [URL] = [], allDay: Bool = false, notes: String? = nil) -> AgendaEvent {
            AgendaEvent(id: id, title: title, start: start, end: start.addingTimeInterval(minutes * 60),
                        isAllDay: allDay, calendarTitle: color == indigo ? "Work" : "Personal", color: color,
                        location: nil, notes: notes, meetingURL: links.first, links: links,
                        isVideoCall: !links.isEmpty)
        }
        let later = max(heroStart.addingTimeInterval(45 * 60), now.addingTimeInterval(40 * 60))
        if scenario == "empty" {
            func dayAt(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(byAdding: .day, value: d, to: todayAt(h, m))! }
            fetched = [
                event("t1", L("Стендап", "Stand-up"), dayAt(1, 10, 0), 15, indigo, links: [meet]),
                event("t2", L("Обед с Аней", "Lunch with Alex"), dayAt(1, 13, 30), 60, orange),
                event("t3", L("Ревью дизайна", "Design review"), dayAt(2, 11, 0), 45, indigo, links: [zoom]),
                event("t4", L("1:1 с Марией", "1:1 with Maria"), dayAt(2, 16, 0), 30, teal, links: [meet]),
                event("t5", L("День рождения мамы", "Mom's birthday"), cal.startOfDay(for: dayAt(3, 0, 0)), 24 * 60, pink, allDay: true),
                event("t6", L("Планирование спринта", "Sprint planning"), dayAt(3, 10, 0), 60, indigo, links: [zoom]),
            ]
            publishEvents()
            calendarNames = ["Work"]
            authorization = .fullAccess
            tick = now
            return
        }
        fetched = [
            event("hero", L("Дизайн-ревью: онбординг", "Design review: onboarding"), heroStart, 45, indigo,
                  links: [meet, zoom], notes: L("Финальные макеты и тексты первого запуска.",
                                                "Final mockups and first-run copy.")),
            event("e2", L("Обед с Аней", "Lunch with Alex"), later.addingTimeInterval(15 * 60), 60, orange),
            event("e3", L("1:1 с Марией", "1:1 with Maria"), later.addingTimeInterval(105 * 60), 30, teal, links: [meet]),
            event("e4", L("Планирование спринта", "Sprint planning"), later.addingTimeInterval(165 * 60), 60, indigo, links: [zoom]),
            event("ad", L("Релиз 1.0", "Release day"), cal.startOfDay(for: now), 24 * 60, pink, allDay: true),
            event("t1", L("Стендап", "Stand-up"), cal.date(byAdding: .day, value: 1, to: todayAt(10, 0))!, 15, indigo, links: [meet]),
        ]
        publishEvents()
        calendarNames = ["Personal", "Work"]
        authorization = .fullAccess
        statusLine = ""
        tick = now
    }
}
