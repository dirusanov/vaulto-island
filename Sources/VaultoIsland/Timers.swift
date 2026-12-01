import AppKit
import Combine
import SwiftUI

// Таймеры в острове: обратный отсчёт, секундомер (учёт «на что ушло время») и помодоро.
// Время хранится абсолютными датами — таймеры переживают сон Mac и перезапуск приложения.
// Завершённые и остановленные сессии пишутся в TimeLog: из них сводка «сегодня».

enum TimerKind: String, Codable, CaseIterable {
    case countdown, stopwatch, focus, shortBreak, longBreak

    var isPomodoro: Bool { self == .focus || isBreak }
    var isBreak: Bool { self == .shortBreak || self == .longBreak }

    var symbol: String {
        switch self {
        case .countdown: return "timer"
        case .stopwatch: return "stopwatch"
        case .focus: return "brain.head.profile"
        case .shortBreak, .longBreak: return "cup.and.saucer.fill"
        }
    }

    var tint: Color {
        switch self {
        case .countdown: return Color(red: 1.0, green: 0.62, blue: 0.10)
        case .stopwatch: return Color(red: 0.38, green: 0.68, blue: 1.0)
        case .focus: return Color(red: 1.0, green: 0.39, blue: 0.33)
        case .shortBreak, .longBreak: return Island.join
        }
    }

    @MainActor var name: String {
        switch self {
        case .countdown: return L("Таймер", "Timer")
        case .stopwatch: return L("Секундомер", "Stopwatch")
        case .focus: return L("Фокус", "Focus")
        case .shortBreak: return L("Перерыв", "Break")
        case .longBreak: return L("Длинный перерыв", "Long break")
        }
    }

    /// Ключ для истории: перерывы — один вид.
    var logKind: String {
        switch self {
        case .countdown: return "countdown"
        case .stopwatch: return "stopwatch"
        case .focus: return "focus"
        case .shortBreak, .longBreak: return "break"
        }
    }
}

struct IslandTimer: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: TimerKind
    /// Пусто — подпись по виду («Таймер», «Фокус»).
    var title: String = ""
    /// nil — секундомер.
    var duration: TimeInterval?
    /// Идёт с этого момента; nil — на паузе.
    var runningSince: Date?
    /// Набежало до последнего запуска.
    var accumulated: TimeInterval = 0
    var createdAt = Date()
    /// Помодоро: номер фокуса в подходе (1…N).
    var round: Int = 0

    var isRunning: Bool { runningSince != nil }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    func remaining(at now: Date) -> TimeInterval? {
        duration.map { $0 - elapsed(at: now) }
    }

    /// Сколько осталось (1 → 0); у секундомера — доля текущей минуты, чтобы кольцо «дышало».
    func fraction(at now: Date) -> Double {
        if let duration, duration > 0 {
            return min(1, max(0, (duration - elapsed(at: now)) / duration))
        }
        return elapsed(at: now).truncatingRemainder(dividingBy: 60) / 60
    }

    /// Цифры: у таймера — сколько осталось, у секундомера — сколько прошло.
    func clock(at now: Date) -> String {
        if let remaining = remaining(at: now) { return TimerClock.full(remaining, countdown: true) }
        return TimerClock.full(elapsed(at: now), countdown: false)
    }

    @MainActor func wingClock(at now: Date) -> String {
        if let remaining = remaining(at: now) { return TimerClock.wing(remaining, countdown: true) }
        return TimerClock.wing(elapsed(at: now), countdown: false)
    }

    @MainActor var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? kind.name : trimmed
    }

    var hasCustomTitle: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum TimerClock {
    /// «4:05», «24:59», «1:02:03».
    static func full(_ seconds: TimeInterval, countdown: Bool) -> String {
        let total = max(0, Int(countdown ? seconds.rounded(.up) : seconds.rounded(.down)))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Для узкого крыла: от часа — «1ч 05м».
    @MainActor static func wing(_ seconds: TimeInterval, countdown: Bool) -> String {
        let total = max(0, Int(countdown ? seconds.rounded(.up) : seconds.rounded(.down)))
        if total >= 3600 {
            let minutes = total / 60
            return "\(minutes / 60)" + L("ч", "h") + " " + String(format: "%02d", minutes % 60) + L("м", "m")
        }
        return full(seconds, countdown: countdown)
    }

    /// «1 ч 15 мин», «40 мин», «< 1 мин».
    @MainActor static func spent(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return L("< 1 мин", "< 1 min") }
        return Fmt.duration(minutes)
    }
}

/// Что закончилось и что дальше (для баннера и звука).
struct TimerAlert: Identifiable, Equatable {
    let id = UUID()
    let finished: IslandTimer
    /// Следующая фаза помодоро.
    let next: IslandTimer?
    /// Следующая фаза уже запущена сама.
    let nextStarted: Bool
    let at: Date

    static func == (lhs: TimerAlert, rhs: TimerAlert) -> Bool { lhs.id == rhs.id }
}

/// То, что показывают крылья у выреза.
struct TimerWing: Equatable {
    let timer: IslandTimer
    /// Время вышло и ждёт реакции.
    let alerting: Bool
}

// MARK: - Сервис

@MainActor
final class TimerService: ObservableObject {
    static let shared = TimerService()
    static let maxTimers = 6
    static let countdownPresets = [5, 10, 15, 25, 45]

    @Published private(set) var timers: [IslandTimer] = [] {
        didSet {
            save()
            TimerSounds.shared.updateNoise()
        }
    }
    @Published private(set) var alert: TimerAlert?
    /// Фокусов, завершённых в текущем подходе (сбрасывается длинным перерывом и новым днём).
    @Published private(set) var pomodoroDone: Int = 0 { didSet { savePomodoro() } }

    var onFinish: ((TimerAlert) -> Void)?

    private var ticker: Timer?
    private var alertTask: Task<Void, Never>?
    private var demo = false
    private let storeKey = "islet.timers.active"
    private let pomodoroKey = "islet.timers.pomodoro"

    // MARK: Lifecycle

    func start() {
        let env = ProcessInfo.processInfo.environment
        if env["ISLAND_DEMO_TIMERS"] != nil {
            loadDemo()
        } else {
            load()
        }
        if env["ISLAND_TEST_POMODORO"] != nil { startPomodoro() }
        if let raw = env["ISLAND_TEST_TIMER"], let seconds = Double(raw) {
            // Тест: таймер на N секунд — проверить звук, баннер и крылья.
            var timer = IslandTimer(kind: .countdown, title: "Test", duration: seconds)
            timer.runningSince = Date()
            timers.append(timer)
        }
        let ticker = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { TimerService.shared.tick() }
        }
        ticker.tolerance = 0.2
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
        tick()
        TimerSounds.shared.updateNoise()
    }

    func stop() {
        ticker?.invalidate()
        TimerSounds.shared.stopAll()
    }

    /// Таймеры, о которых уже предупредили «скоро конец».
    private var warned = Set<UUID>()

    private func tick() {
        let now = Date()
        let lead = TimeInterval(AppSettings.shared.timerWarning * 60)
        for timer in timers where timer.isRunning {
            guard let remaining = timer.remaining(at: now), let duration = timer.duration else { continue }
            if remaining <= 0 {
                finish(timer, at: now)
            } else if lead > 0, remaining <= lead, duration >= lead * 2, !warned.contains(timer.id) {
                // Тихий сигнал «скоро конец» — один раз; продлили таймер — предупредим снова.
                warned.insert(timer.id)
                TimerSounds.shared.play(TimerSounds.warningSound)
                log("timer warning: \(timer.kind.rawValue) «\(timer.title)» \(Int(lead / 60)) min left")
            }
        }
        warned = warned.filter { id in
            timers.contains { $0.id == id && ($0.remaining(at: now) ?? 0) <= lead }
        }
        LocalMeetings.shared.tick(now)
        if Calendar.current.isDateInToday(pomodoroDate) == false, pomodoroDone != 0 {
            pomodoroDone = 0
        }
    }

    // MARK: Order

    /// Сначала идущие (ближайший к концу — первым), потом секундомеры, потом на паузе.
    var ordered: [IslandTimer] {
        let now = Date()
        return timers.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            switch (a.remaining(at: now), b.remaining(at: now)) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.createdAt < b.createdAt
            }
        }
    }

    var primary: IslandTimer? { ordered.first }

    var pomodoro: IslandTimer? { timers.first { $0.kind.isPomodoro } }

    var wing: TimerWing? {
        guard AppSettings.shared.timerWings else { return nil }
        if let alert, !alert.nextStarted {
            return TimerWing(timer: alert.finished, alerting: true)
        }
        return primary.map { TimerWing(timer: $0, alerting: false) }
    }

    // MARK: Start

    func startCountdown(minutes: Int, title: String = "") {
        guard minutes > 0 else { return }
        var timer = IslandTimer(kind: .countdown, title: title, duration: TimeInterval(minutes * 60))
        timer.runningSince = Date()
        add(timer)
        log("timer: countdown \(minutes) min «\(title)»")
    }

    func startStopwatch(title: String = "") {
        var timer = IslandTimer(kind: .stopwatch, title: title)
        timer.runningSince = Date()
        add(timer)
        log("timer: stopwatch «\(title)»")
    }

    /// Новый фокус (идущий помодоро заменяется).
    func startPomodoro() {
        if let current = pomodoro { stop(current.id) }
        if pomodoroDone >= AppSettings.shared.pomodoroRounds { pomodoroDone = 0 }
        let focus = makePhase(.focus, round: pomodoroDone + 1)
        dismissAlert()
        add(focus)
        log("timer: pomodoro focus \(focus.round)/\(AppSettings.shared.pomodoroRounds)")
    }

    func startBreak(long: Bool = false) {
        if let current = pomodoro { stop(current.id) }
        add(makePhase(long ? .longBreak : .shortBreak, round: pomodoroDone))
    }

    private func makePhase(_ kind: TimerKind, round: Int) -> IslandTimer {
        let settings = AppSettings.shared
        let minutes: Int
        switch kind {
        case .focus: minutes = settings.pomodoroFocus
        case .shortBreak: minutes = settings.pomodoroShortBreak
        case .longBreak: minutes = settings.pomodoroLongBreak
        default: minutes = 25
        }
        // Тест: ISLAND_TEST_POMODORO=<сек> — все фазы по столько секунд.
        if let raw = ProcessInfo.processInfo.environment["ISLAND_TEST_POMODORO"], let seconds = Double(raw) {
            return IslandTimer(kind: kind, duration: seconds, round: round)
        }
        return IslandTimer(kind: kind, duration: TimeInterval(minutes * 60), round: round)
    }

    private func add(_ timer: IslandTimer) {
        var timer = timer
        if timer.runningSince == nil { timer.runningSince = Date() }
        var list = timers
        if list.count >= Self.maxTimers {
            // Самый старый на паузе — или просто самый старый — уступает место.
            let victim = list.filter { !$0.isRunning }.min { $0.createdAt < $1.createdAt }
                ?? list.min { $0.createdAt < $1.createdAt }
            if let victim {
                record(victim, at: Date(), completed: false)
                list.removeAll { $0.id == victim.id }
            }
        }
        list.append(timer)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { timers = list }
    }

    // MARK: Controls

    func toggle(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        var timer = timers[index]
        let now = Date()
        if timer.isRunning {
            timer.accumulated = timer.elapsed(at: now)
            timer.runningSince = nil
        } else {
            timer.runningSince = now
        }
        timers[index] = timer
    }

    func extend(_ id: UUID, minutes: Int) {
        guard let index = timers.firstIndex(where: { $0.id == id }), timers[index].duration != nil else { return }
        timers[index].duration! += TimeInterval(minutes * 60)
    }

    /// Остановить и записать, сколько прошло.
    func stop(_ id: UUID) {
        guard let timer = timers.first(where: { $0.id == id }) else { return }
        record(timer, at: Date(), completed: false)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            timers.removeAll { $0.id == id }
        }
    }

    /// Помодоро: закончить фазу сейчас и сразу начать следующую.
    func skip(_ id: UUID) {
        guard let timer = timers.first(where: { $0.id == id }), timer.kind.isPomodoro else { return }
        finish(timer, at: Date(), skipped: true)
    }

    func stopAllTimers() {
        for timer in timers { stop(timer.id) }
        dismissAlert()
    }

    // MARK: Finish

    private func finish(_ timer: IslandTimer, at now: Date, skipped: Bool = false) {
        timers.removeAll { $0.id == timer.id }
        let elapsed = min(timer.elapsed(at: now), timer.duration ?? .greatestFiniteMagnitude)
        record(timer, at: now, completed: !skipped)

        let settings = AppSettings.shared
        var next: IslandTimer?
        var autoStart = skipped
        if timer.kind == .focus {
            // Пропущенный фокус засчитывается, если прошла хотя бы половина.
            if !skipped || elapsed >= (timer.duration ?? 0) / 2 { pomodoroDone += 1 }
            next = makePhase(pomodoroDone >= settings.pomodoroRounds ? .longBreak : .shortBreak, round: timer.round)
            autoStart = autoStart || settings.pomodoroAutoBreak
        } else if timer.kind.isBreak {
            if timer.kind == .longBreak { pomodoroDone = 0 }
            next = makePhase(.focus, round: pomodoroDone + 1)
            autoStart = autoStart || settings.pomodoroAutoFocus
        }
        if let next, autoStart { add(next) }
        log("timer finished: \(timer.kind.rawValue) «\(timer.title)» skipped=\(skipped) next=\(next?.kind.rawValue ?? "—") auto=\(autoStart)")
        guard !skipped else { return }

        let alert = TimerAlert(finished: timer, next: next, nextStarted: next != nil && autoStart, at: now)
        self.alert = alert
        TimerSounds.shared.ring(repeating: settings.timerRepeat && !alert.nextStarted)
        onFinish?(alert)

        alertTask?.cancel()
        alertTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(alert.nextStarted ? 20 : 180))
            guard !Task.isCancelled, let self, self.alert?.id == alert.id else { return }
            self.dismissAlert()
        }
    }

    func dismissAlert() {
        alertTask?.cancel()
        TimerSounds.shared.stopRinging()
        guard alert != nil else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { alert = nil }
    }

    /// Кнопка в баннере: начать следующую фазу помодоро.
    func startNext() {
        guard let next = alert?.next, alert?.nextStarted == false else { return }
        dismissAlert()
        if let current = pomodoro { stop(current.id) }
        add(next)
    }

    /// Кнопка «+N мин» у закончившегося таймера: ещё столько же с тем же названием.
    func again(minutes: Int) {
        guard let finished = alert?.finished else { return }
        dismissAlert()
        startCountdown(minutes: minutes, title: finished.title)
    }

    // MARK: Log

    private func record(_ timer: IslandTimer, at now: Date, completed: Bool) {
        let elapsed = min(timer.elapsed(at: now), timer.duration ?? .greatestFiniteMagnitude)
        TimeLog.shared.add(kind: timer.kind.logKind, title: timer.title, seconds: elapsed, end: now, completed: completed)
    }

    // MARK: Persistence

    private var pomodoroDate = Date()

    private func save() {
        guard !demo, let data = try? JSONEncoder().encode(timers) else { return }
        UserDefaults.standard.set(data, forKey: storeKey)
    }

    private func savePomodoro() {
        guard !demo else { return }
        pomodoroDate = Date()
        UserDefaults.standard.set(["done": pomodoroDone, "date": pomodoroDate.timeIntervalSince1970], forKey: pomodoroKey)
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let saved = try? JSONDecoder().decode([IslandTimer].self, from: data) {
            timers = saved
        }
        if let raw = UserDefaults.standard.dictionary(forKey: pomodoroKey),
           let done = raw["done"] as? Int, let date = raw["date"] as? Double {
            let day = Date(timeIntervalSince1970: date)
            if Calendar.current.isDateInToday(day) {
                pomodoroDate = day
                pomodoroDone = done
            }
        }
        log("timers loaded: \(timers.count) active, pomodoro done=\(pomodoroDone)")
    }

    /// `ISLAND_DEMO_TIMERS=1` — для снимков: фокус, секундомер и встреча вне календаря.
    private func loadDemo() {
        demo = true
        let now = Date()
        var focus = IslandTimer(kind: .focus, duration: 25 * 60, round: 3)
        focus.runningSince = now.addingTimeInterval(-(7 * 60 + 18))
        var review = IslandTimer(kind: .stopwatch, title: "Code review")
        review.accumulated = 42 * 60 + 9
        var tea = IslandTimer(kind: .countdown, title: L("Чай", "Tea"), duration: 4 * 60)
        tea.runningSince = now.addingTimeInterval(-75)
        timers = [focus, review, tea]
        pomodoroDone = 2
        TimeLog.shared.loadDemo()
        LocalMeetings.shared.loadDemo()
    }
}

// MARK: - История

struct TimeEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    /// focus, break, countdown, stopwatch, meeting
    let kind: String
    let title: String
    let start: Date
    let end: Date
    var completed: Bool

    var seconds: TimeInterval { end.timeIntervalSince(start) }
}

struct DaySummary {
    struct Item: Identifiable {
        var id: String { kind + "|" + title }
        let kind: String
        let title: String
        var seconds: TimeInterval
        var count: Int
    }

    var focus: TimeInterval = 0
    var pomodoros = 0
    var meetings: TimeInterval = 0
    /// Таймеры и секундомеры.
    var tracked: TimeInterval = 0
    var items: [Item] = []

    var isEmpty: Bool { focus + meetings + tracked < 60 && pomodoros == 0 }
}

@MainActor
final class TimeLog: ObservableObject {
    static let shared = TimeLog()
    /// Короче не пишем: случайный старт и сразу стоп.
    static let minimum: TimeInterval = 30
    static let keepDays = 90

    @Published private(set) var entries: [TimeEntry] = []
    private var demo = false

    private let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Vaulto Island", isDirectory: true).appendingPathComponent("time-log.json")
    }()

    private init() {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([TimeEntry].self, from: data) else { return }
        let horizon = Date().addingTimeInterval(-Double(Self.keepDays) * 86400)
        entries = saved.filter { $0.end > horizon }
    }

    func add(kind: String, title: String, seconds: TimeInterval, end: Date, completed: Bool) {
        guard seconds >= Self.minimum else { return }
        let entry = TimeEntry(kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                              start: end.addingTimeInterval(-seconds), end: end, completed: completed)
        entries.append(entry)
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            log("time log save failed: \(error.localizedDescription)")
        }
    }

    /// Недавние названия для повторного запуска одним нажатием.
    var recentTitles: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in entries.reversed() where !entry.title.isEmpty && entry.kind != "focus" && entry.kind != "break" {
            if seen.insert(entry.title.lowercased()).inserted { result.append(entry.title) }
            if result.count == 6 { break }
        }
        return result
    }

    /// Сводка за сегодня: записанное + то, что идёт прямо сейчас.
    func today(now: Date = Date()) -> DaySummary {
        let cal = Calendar.current
        var rows: [(kind: String, title: String, seconds: TimeInterval, completed: Bool)] =
            entries.filter { cal.isDate($0.end, inSameDayAs: now) }.map { ($0.kind, $0.title, $0.seconds, $0.completed) }
        for timer in TimerService.shared.timers {
            let elapsed = min(timer.elapsed(at: now), timer.duration ?? .greatestFiniteMagnitude)
            if elapsed >= Self.minimum { rows.append((timer.kind.logKind, timer.title, elapsed, false)) }
        }
        for meeting in LocalMeetings.shared.items where !meeting.logged && meeting.start <= now && cal.isDateInToday(meeting.start) {
            rows.append(("meeting", meeting.title, min(now, meeting.end).timeIntervalSince(meeting.start), false))
        }

        var summary = DaySummary()
        var items: [String: DaySummary.Item] = [:]
        for row in rows {
            switch row.kind {
            case "focus":
                summary.focus += row.seconds
                if row.completed { summary.pomodoros += 1 }
            case "meeting": summary.meetings += row.seconds
            case "break": continue
            default: summary.tracked += row.seconds
            }
            let title = row.title.isEmpty ? Self.kindName(row.kind) : row.title
            let key = row.kind + "|" + title.lowercased()
            if var item = items[key] {
                item.seconds += row.seconds
                item.count += 1
                items[key] = item
            } else {
                items[key] = DaySummary.Item(kind: row.kind, title: title, seconds: row.seconds, count: 1)
            }
        }
        summary.items = items.values.sorted { $0.seconds > $1.seconds }
        return summary
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "focus": return TimerKind.focus.name
        case "break": return TimerKind.shortBreak.name
        case "countdown": return TimerKind.countdown.name
        case "stopwatch": return TimerKind.stopwatch.name
        default: return L("Встреча", "Meeting")
        }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "focus": return TimerKind.focus.symbol
        case "break": return TimerKind.shortBreak.symbol
        case "countdown": return TimerKind.countdown.symbol
        case "stopwatch": return TimerKind.stopwatch.symbol
        default: return "person.2.fill"
        }
    }

    static func tint(_ kind: String) -> Color {
        switch kind {
        case "focus": return TimerKind.focus.tint
        case "break": return TimerKind.shortBreak.tint
        case "countdown": return TimerKind.countdown.tint
        case "stopwatch": return TimerKind.stopwatch.tint
        default: return LocalMeetings.tint
        }
    }

    func loadDemo() {
        demo = true
        let now = Date()
        func at(_ minutesAgo: Double, _ length: Double, _ kind: String, _ title: String, _ done: Bool = true) -> TimeEntry {
            let end = now.addingTimeInterval(-minutesAgo * 60)
            return TimeEntry(kind: kind, title: title, start: end.addingTimeInterval(-length * 60), end: end, completed: done)
        }
        entries = [
            at(150, 25, "focus", ""), at(120, 25, "focus", ""),
            at(90, 45, "meeting", L("Синк с дизайном", "Design sync")),
            at(40, 32, "stopwatch", "Code review"),
        ]
    }
}
