import AppKit
import SwiftUI

// Встречи, которых нет в календаре: созвон «на 30 минут прямо сейчас», встреча в 15:00
// с коллегой, договорённость в чате. Хранятся только в острове (не пишем в календари
// пользователя) и подмешиваются в ленту CalendarService как обычные события — поэтому
// работают отсчёт в крыльях, карточка «Далее», напоминания и кнопка «Войти».

struct LocalMeeting: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var start: Date
    var end: Date
    var link: String?
    /// Уже записана в историю.
    var logged = false
}

@MainActor
final class LocalMeetings: ObservableObject {
    static let shared = LocalMeetings()
    static let idPrefix = "local:"
    nonisolated static let tint = Color(red: 0.69, green: 0.45, blue: 1.0)
    static let durationPresets = [15, 30, 45, 60, 90]

    @Published private(set) var items: [LocalMeeting] = [] {
        didSet {
            save()
            CalendarService.shared.publishEvents()
        }
    }
    private var demo = false
    private let key = "islet.localMeetings"
    /// Начатые «сейчас» руками — о их начале не объявляем.
    private var startedNow = Set<UUID>()

    func startedByUser(_ event: AgendaEvent) -> Bool {
        guard let id = Self.uuid(of: event) else { return false }
        return startedNow.contains(id)
    }

    private init() {
        // Прямо в хранилище обёртки, минуя didSet: присваивание `items` здесь вызвало бы
        // publishEvents() → LocalMeetings.shared изнутри его же инициализации — повторный
        // dispatch_once и падение при каждом запуске, если есть сохранённые встречи (0.13.0–0.13.1).
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([LocalMeeting].self, from: data) {
            let horizon = Date().addingTimeInterval(-12 * 3600)
            _items = Published(initialValue: saved.filter { $0.end > horizon })
        }
    }

    static func isLocal(_ event: AgendaEvent) -> Bool { event.id.hasPrefix(idPrefix) }

    private static func uuid(of event: AgendaEvent) -> UUID? {
        guard isLocal(event) else { return nil }
        return UUID(uuidString: String(event.id.dropFirst(idPrefix.count)))
    }

    // MARK: Changes

    func add(title: String, start: Date, minutes: Int, link: String?) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var url = link?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw = url, !raw.isEmpty, !raw.contains("://") { url = "https://" + raw }
        let meeting = LocalMeeting(
            title: trimmed.isEmpty ? L("Встреча", "Meeting") : trimmed,
            start: start, end: start.addingTimeInterval(TimeInterval(max(1, minutes) * 60)),
            link: url?.isEmpty == false ? url : nil
        )
        if start <= Date().addingTimeInterval(30) { startedNow.insert(meeting.id) }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { items.append(meeting) }
        log("local meeting: «\(meeting.title)» \(meeting.start) +\(minutes) min")
    }

    func extend(_ event: AgendaEvent, minutes: Int) {
        guard let id = Self.uuid(of: event), let index = items.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        // Встреча уже «закончилась», но идёт дальше — продлеваем от текущего момента.
        if items[index].logged {
            // Уже записана в историю — убрать запись, чтобы после продления не посчитать дважды.
            let meeting = items[index]
            TimeLog.shared.removeEntries {
                $0.kind == "meeting" && $0.title == meeting.title && abs($0.start.timeIntervalSince(meeting.start)) < 2
            }
        }
        items[index].end = max(items[index].end, now).addingTimeInterval(TimeInterval(minutes * 60))
        items[index].logged = false
    }

    /// Закончилась раньше: фиксируем фактическое время. Не начавшуюся — просто удаляем.
    func finish(_ event: AgendaEvent) {
        guard let id = Self.uuid(of: event), let index = items.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        if items[index].start > now {
            remove(event)
            return
        }
        items[index].end = now
        tick(now)
    }

    func remove(_ event: AgendaEvent) {
        guard let id = Self.uuid(of: event) else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { items.removeAll { $0.id == id } }
    }

    /// Раз в секунду (из TimerService): закончившиеся — в историю, старые — прочь.
    func tick(_ now: Date) {
        guard items.contains(where: { (!$0.logged && $0.end <= now) || $0.end < now.addingTimeInterval(-12 * 3600) }) else { return }
        var list = items
        for index in list.indices where !list[index].logged && list[index].end <= now {
            let meeting = list[index]
            if !demo {
                TimeLog.shared.add(kind: "meeting", title: meeting.title, seconds: meeting.end.timeIntervalSince(meeting.start),
                                   end: meeting.end, completed: true)
            }
            list[index].logged = true
        }
        list.removeAll { $0.end < now.addingTimeInterval(-12 * 3600) }
        items = list
    }

    // MARK: Calendar feed

    /// Как события календаря. Закончившиеся держим 5 минут — как и обычные.
    var agendaEvents: [AgendaEvent] {
        let now = Date()
        return items.filter { $0.end > now.addingTimeInterval(-300) }.map { meeting in
            let url = meeting.link.flatMap(URL.init(string:))
            let isMeeting = url.map(MeetingLinks.isMeeting) ?? false
            return AgendaEvent(
                id: Self.idPrefix + meeting.id.uuidString,
                title: meeting.title,
                start: meeting.start,
                end: meeting.end,
                isAllDay: false,
                calendarTitle: L("Вне календаря", "Not in calendar"),
                calendarID: "vaulto.local",
                color: NSColor(Self.tint).cgColor,
                location: nil,
                notes: nil,
                meetingURL: isMeeting ? url : nil,
                links: url.map { [$0] } ?? [],
                isVideoCall: isMeeting
            )
        }
    }

    /// Идущая сейчас встреча вне календаря (первая по началу).
    var running: AgendaEvent? {
        let now = Date()
        return agendaEvents.filter { $0.start <= now && $0.end > now }.min { $0.start < $1.start }
    }

    /// Встречи вне календаря, которые идут или будут сегодня.
    var today: [AgendaEvent] {
        let now = Date()
        return agendaEvents.filter { $0.end > now && Calendar.current.isDateInToday($0.start) }
    }

    // MARK: Persistence

    private func save() {
        guard !demo, let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func loadDemo() {
        demo = true
        let now = Date()
        let start = Calendar.current.date(bySetting: .second, value: 0, of: now.addingTimeInterval(40 * 60)) ?? now
        items = [LocalMeeting(title: L("Созвон с Андреем", "Call with Alex"), start: start,
                              end: start.addingTimeInterval(30 * 60), link: "https://telemost.yandex.ru/j/12345678901234")]
    }
}
