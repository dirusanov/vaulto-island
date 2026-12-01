import SwiftUI

// «Живая активность» встречи в свёрнутом острове: крылья по бокам выреза.
// До начала — обратный отсчёт, во время — сколько осталось и убывающее кольцо.

struct MeetingActivity: Equatable {
    enum Stage: Equatable {
        case upcoming   // до начала больше минуты
        case starting   // последняя минута до начала
        case live       // идёт
        case ending     // идёт, осталось ≤ 5 мин
    }

    let event: AgendaEvent

    /// За сколько до начала появляются крылья (из настроек).
    @MainActor static var leadWindow: TimeInterval { TimeInterval(AppSettings.shared.meetingLead * 60) }
    /// Встречи длиннее — это блоки «Работа 9–18», а не встречи.
    static let maxDuration: TimeInterval = 4 * 3600

    func stage(at now: Date) -> Stage {
        if now < event.start {
            return event.start.timeIntervalSince(now) <= 60 ? .starting : .upcoming
        }
        return event.end.timeIntervalSince(now) <= 5 * 60 ? .ending : .live
    }

    /// Доля оставшегося времени встречи (1 → 0).
    func remainingFraction(at now: Date) -> Double {
        let total = event.end.timeIntervalSince(event.start)
        guard total > 0 else { return 0 }
        return min(1, max(0, event.end.timeIntervalSince(now) / total))
    }

    /// Короткий текст для правого крыла: до начала — сколько ждать, во время — сколько осталось.
    @MainActor func label(at now: Date) -> String {
        switch stage(at: now) {
        case .upcoming, .starting: return Self.clock(event.start.timeIntervalSince(now))
        case .live, .ending: return Self.clock(event.end.timeIntervalSince(now))
        }
    }

    /// 42 с → «0:42», 12 мин 5 с → «12:05», 65 мин → «1ч 05м».
    @MainActor static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        if total >= 3600 {
            let minutes = (total + 59) / 60
            return "\(minutes / 60)" + L("ч", "h") + " " + String(format: "%02d", minutes % 60) + L("м", "m")
        }
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

extension CalendarService {
    /// Встреча, которую стоит показывать в крыльях прямо сейчас.
    func meetingActivity(at now: Date = Date()) -> MeetingActivity? {
        guard AppSettings.shared.meetingWings else { return nil }
        if let fake = Self.fakeMeeting, !isMeetingDismissed(fake.event) { return fake }

        let usable = events.filter {
            !$0.isAllDay && !$0.declined && !isMeetingDismissed($0)
                && $0.end.timeIntervalSince($0.start) <= MeetingActivity.maxDuration
        }
        let upcoming = usable
            .filter { $0.start > now && $0.start.timeIntervalSince(now) <= MeetingActivity.leadWindow }
            .min { $0.start < $1.start }

        if let live = usable.filter({ $0.start <= now && $0.end > now }).min(by: { $0.end < $1.end }) {
            // Встречи подряд: в последнюю минуту текущей показываем следующую.
            if live.end.timeIntervalSince(now) <= 60, let upcoming, upcoming.start.timeIntervalSince(now) <= 120 {
                return MeetingActivity(event: upcoming)
            }
            return MeetingActivity(event: live)
        }
        return upcoming.map(MeetingActivity.init)
    }

    /// `ISLAND_FAKE_MEETING=<сек до начала>` (отрицательное — уже идёт), длительность 30 мин.
    /// Только для проверки вида, календарь не трогает.
    static let fakeMeetingEvent: AgendaEvent? = {
        guard let raw = ProcessInfo.processInfo.environment["ISLAND_FAKE_MEETING"],
              let offset = Double(raw) else { return nil }
        let start = Date().addingTimeInterval(offset)
        let links = [URL(string: "https://example.ktalk.ru/ixo68qe9ua14")!,
                     URL(string: "https://telemost.yandex.ru/j/12345678901234")!]
        return AgendaEvent(
            id: "fake", title: "Design review", start: start, end: start.addingTimeInterval(30 * 60),
            isAllDay: false, calendarTitle: "Тест", color: NSColor.systemTeal.cgColor,
            location: nil, notes: nil, meetingURL: links[0],
            links: links, isVideoCall: true
        )
    }()

    private static let fakeMeeting: MeetingActivity? = fakeMeetingEvent.map(MeetingActivity.init)
}

// MARK: - «Завершилась» / «Скрыть»

/// Встречи, которые пользователь закрыл руками (закончилась раньше / не иду).
/// Ключ — id + время начала: у повторяющихся встреч id один на всю серию.
@MainActor
final class DismissedMeetings: ObservableObject {
    static let shared = DismissedMeetings()
    private let key = "islet.meetings.dismissed"
    /// ключ → когда встреча кончается по расписанию (после этого запись не нужна)
    @Published private(set) var items: [String: Date]

    private init() {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let now = Date()
        items = raw.mapValues { Date(timeIntervalSince1970: $0) }.filter { $0.value > now }
    }

    static func key(_ event: AgendaEvent) -> String {
        "\(event.id)@\(Int(event.start.timeIntervalSince1970))"
    }

    func contains(_ event: AgendaEvent) -> Bool { items[Self.key(event)] != nil }

    /// Вернуть случайно скрытую встречу.
    func restore(_ event: AgendaEvent) {
        items[Self.key(event)] = nil
        UserDefaults.standard.set(items.mapValues { $0.timeIntervalSince1970 }, forKey: key)
        log("meeting restored: «\(event.title)»")
    }

    func dismiss(_ event: AgendaEvent) {
        let now = Date()
        items = items.filter { $0.value > now }
        items[Self.key(event)] = event.end
        UserDefaults.standard.set(items.mapValues { $0.timeIntervalSince1970 }, forKey: key)
        log("meeting dismissed: «\(event.title)»")
    }
}

extension CalendarService {
    func isMeetingDismissed(_ event: AgendaEvent) -> Bool {
        DismissedMeetings.shared.contains(event)
    }
}

// MARK: - Крылья

enum MeetingWing {
    static let width: CGFloat = 50
    static let inset: CGFloat = 8
}

/// Первая минута встречи: кольцо и время светятся и пульсируют, чтобы начало не прошло мимо.
@MainActor
func meetingJustStarted(_ activity: MeetingActivity, at now: Date) -> Bool {
    guard AppSettings.shared.meetingStartGlow else { return false }
    let since = now.timeIntervalSince(activity.event.start)
    return since >= 0 && since < 60
}

struct MeetingLeadingWing: View {
    let activity: MeetingActivity
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let stage = activity.stage(at: context.date)
            HStack(spacing: 0) {
                Group {
                    switch stage {
                    case .upcoming, .starting:
                        Image(systemName: activity.event.isVideoCall ? "video.fill" : "calendar")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(stage == .starting ? .green : tint)
                            .frame(width: 20, height: 20)
                    case .live, .ending:
                        let fresh = meetingJustStarted(activity, at: context.date)
                        ZStack {
                            Circle().stroke(.white.opacity(0.15), lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: activity.remainingFraction(at: context.date))
                                .stroke(fresh ? Island.join : (stage == .ending ? .orange : tint),
                                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            if fresh {
                                // Расходящаяся волна, как у «живого» эфира.
                                Circle()
                                    .stroke(Island.join, lineWidth: 1.5)
                                    .scaleEffect(pulse ? 1.9 : 1)
                                    .opacity(pulse ? 0 : 0.9)
                                    .animation(.easeOut(duration: 1.1).repeatForever(autoreverses: false), value: pulse)
                                Circle()
                                    .fill(Island.join)
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(width: 15, height: 15)
                        .shadow(color: fresh ? Island.join.opacity(pulse ? 0.9 : 0.3) : .clear, radius: fresh ? 6 : 0)
                        .frame(width: 20, height: 20)
                        .onAppear { pulse = true }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: MeetingWing.width - MeetingWing.inset, height: 22)
            .padding(.leading, MeetingWing.inset)
        }
    }

    private var tint: Color {
        activity.event.color.map { Color(cgColor: $0) } ?? .white
    }
}

struct MeetingTrailingWing: View {
    let activity: MeetingActivity
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let stage = activity.stage(at: context.date)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(activity.label(at: context.date))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(meetingJustStarted(activity, at: context.date)
                                     ? Island.join : color(stage, remaining: activity.event.end.timeIntervalSince(context.date)))
                    .opacity(meetingJustStarted(activity, at: context.date) && pulse ? 0.55 : 1)
                    .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: pulse)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: activity.label(at: context.date))
            }
            .frame(width: MeetingWing.width - MeetingWing.inset, height: 22)
            .padding(.trailing, MeetingWing.inset)
        }
        .onAppear { pulse = true }
    }

    private func color(_ stage: MeetingActivity.Stage, remaining: TimeInterval) -> Color {
        switch stage {
        case .upcoming: return .white
        case .starting: return .green
        case .live: return .white.opacity(0.9)
        case .ending: return remaining <= 60 ? .red : .orange
        }
    }
}
