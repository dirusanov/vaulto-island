import Foundation

// Статистика по дням для помодоро и задач (секундомер).
// Считается на лету из TimeLog (≤ ~7 тыс. записей за год — миллисекунды) плюс идущие таймеры,
// поэтому кэш не может разойтись с журналом. Простые таймеры, встречи и перерывы
// в прогресс не входят: они видны одной строкой «не в статистике».

struct DayKey: Hashable, Comparable {
    let y: Int, m: Int, d: Int

    init(_ date: Date, _ cal: Calendar = .current) {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        y = c.year ?? 0; m = c.month ?? 0; d = c.day ?? 0
    }

    func start(_ cal: Calendar = .current) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d)) ?? Date()
    }

    func adding(days: Int, _ cal: Calendar = .current) -> DayKey {
        DayKey(cal.date(byAdding: .day, value: days, to: start(cal)) ?? start(cal), cal)
    }

    static func < (a: DayKey, b: DayKey) -> Bool { (a.y, a.m, a.d) < (b.y, b.m, b.d) }
}

struct TaskTotal: Identifiable, Equatable {
    var id: String { key }
    /// "focus" — помидоры без названия, "stopwatch|<нормализованное название>" — задачи.
    let key: String
    let kind: String
    var title: String
    var seconds: TimeInterval = 0
    var sessions = 0
    var pomodoros = 0
    var lastEnd: Date = .distantPast
}

struct DayStats: Equatable {
    let day: DayKey
    var focus: TimeInterval = 0
    var pomodoros = 0
    var tracked: TimeInterval = 0
    var meetings: TimeInterval = 0
    var countdowns: TimeInterval = 0
    var tasks: [String: TaskTotal] = [:]

    /// Работа: фокус и задачи.
    var work: TimeInterval { focus + tracked }
    /// День засчитывается в серию: хотя бы один помидор или 25 минут работы.
    var isActive: Bool { pomodoros >= 1 || work >= 25 * 60 }

    func goalMet(_ goal: Int) -> Bool { goal > 0 && pomodoros >= goal }
}

struct Streak: Equatable {
    var current = 0
    var best = 0
    var todayActive = false
}

extension TimeLog {
    // MARK: Названия задач

    /// «Code  Review», «code review», «Ёлка»/«елка» — одна задача.
    nonisolated static func normalize(_ title: String) -> String {
        title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Задача — по названию, будь то помидоры или секундомер; без названия — «Помодоро» / «Без названия».
    nonisolated static func taskKey(kind: String, title: String) -> String {
        let name = normalize(title)
        if name.isEmpty { return kind == "focus" ? "focus" : "stopwatch|" }
        return "task|" + name
    }

    // MARK: Дни

    /// Отрезок [start, end] по суткам: сессия через полночь делится между днями.
    nonisolated static func slices(start: Date, end: Date, cal: Calendar = .current) -> [(DayKey, TimeInterval)] {
        guard end > start else { return [] }
        var result: [(DayKey, TimeInterval)] = []
        var cursor = start
        while cursor < end {
            let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: cursor)) ?? end
            let stop = min(next, end)
            result.append((DayKey(cursor, cal), stop.timeIntervalSince(cursor)))
            cursor = stop
        }
        return result
    }

    /// Все дни журнала (без идущих таймеров).
    func historyDays() -> [DayKey: DayStats] {
        var days: [DayKey: DayStats] = [:]
        for entry in entries {
            accumulate(kind: entry.kind, title: entry.title, start: entry.start, end: entry.end,
                       pomodoro: entry.countsAsPomodoro, into: &days)
        }
        return days
    }

    /// Дни журнала + то, что идёт прямо сейчас (таймеры, встречи вне календаря).
    func liveDays(now: Date = Date()) -> [DayKey: DayStats] {
        var days = historyDays()
        for timer in TimerService.shared.timers {
            let elapsed = min(timer.elapsed(at: now), timer.duration ?? .greatestFiniteMagnitude)
            guard elapsed >= Self.minimum else { continue }
            accumulate(kind: timer.kind.logKind, title: timer.title, start: now.addingTimeInterval(-elapsed), end: now,
                       pomodoro: false, into: &days)
        }
        for meeting in LocalMeetings.shared.items where !meeting.logged && meeting.start <= now {
            accumulate(kind: "meeting", title: meeting.title, start: meeting.start, end: min(now, meeting.end),
                       pomodoro: false, into: &days)
        }
        return days
    }

    private func accumulate(kind: String, title: String, start: Date, end: Date, pomodoro: Bool,
                            into days: inout [DayKey: DayStats]) {
        guard kind != "break" else { return }
        let cal = Calendar.current
        for (key, seconds) in Self.slices(start: start, end: end, cal: cal) {
            var day = days[key] ?? DayStats(day: key)
            switch kind {
            case "focus": day.focus += seconds
            case "stopwatch": day.tracked += seconds
            case "meeting": day.meetings += seconds
            case "countdown": day.countdowns += seconds
            default: break
            }
            if kind == "focus" || kind == "stopwatch" {
                let taskKey = Self.taskKey(kind: kind, title: title)
                var task = day.tasks[taskKey] ?? TaskTotal(key: taskKey, kind: kind, title: title)
                task.seconds += seconds
                if end >= task.lastEnd, !title.isEmpty { task.title = title }
                task.lastEnd = max(task.lastEnd, end)
                day.tasks[taskKey] = task
            }
            days[key] = day
        }
        // Сессия и помидор — целиком в день окончания.
        guard kind == "focus" || kind == "stopwatch" else { return }
        let endKey = DayKey(end, cal)
        var day = days[endKey] ?? DayStats(day: endKey)
        let taskKey = Self.taskKey(kind: kind, title: title)
        var task = day.tasks[taskKey] ?? TaskTotal(key: taskKey, kind: kind, title: title)
        task.sessions += 1
        if pomodoro {
            task.pomodoros += 1
            day.pomodoros += 1
        }
        day.tasks[taskKey] = task
        days[endKey] = day
    }

    // MARK: Неделя, задачи, серия

    /// Семь дней недели, в которую входит `day` (начало недели — как в системе).
    static func weekDays(containing day: DayKey, cal: Calendar = .current) -> [DayKey] {
        let date = day.start(cal)
        let weekday = cal.component(.weekday, from: date)
        let back = (weekday - cal.firstWeekday + 7) % 7
        let first = day.adding(days: -back, cal)
        return (0..<7).map { first.adding(days: $0, cal) }
    }

    static func tasks(in days: [DayStats]) -> [TaskTotal] {
        var merged: [String: TaskTotal] = [:]
        for day in days {
            for (key, task) in day.tasks {
                if var existing = merged[key] {
                    existing.seconds += task.seconds
                    existing.sessions += task.sessions
                    existing.pomodoros += task.pomodoros
                    if task.lastEnd > existing.lastEnd, !task.title.isEmpty { existing.title = task.title }
                    existing.lastEnd = max(existing.lastEnd, task.lastEnd)
                    merged[key] = existing
                } else {
                    merged[key] = task
                }
            }
        }
        return merged.values.filter { $0.seconds >= 60 || $0.pomodoros > 0 }
            .sorted { ($0.seconds, $0.lastEnd) > ($1.seconds, $1.lastEnd) }
    }

    /// Дни подряд с фокусом. Сегодня, пока пустое, серию не обрывает; выходные — по настройке.
    static func streak(days: [DayKey: DayStats], today: DayKey, skipWeekends: Bool, cal: Calendar = .current) -> Streak {
        var result = Streak()
        result.todayActive = days[today]?.isActive ?? false
        guard let oldest = days.keys.min() else { return result }
        func isWeekend(_ key: DayKey) -> Bool { cal.isDateInWeekend(key.start(cal)) }

        var cursor = result.todayActive ? today : today.adding(days: -1, cal)
        while cursor >= oldest {
            if days[cursor]?.isActive == true {
                result.current += 1
            } else if !(skipWeekends && isWeekend(cursor)) {
                break
            }
            cursor = cursor.adding(days: -1, cal)
        }

        var run = 0
        var day = oldest
        while day <= today {
            if days[day]?.isActive == true {
                run += 1
                result.best = max(result.best, run)
            } else if !(skipWeekends && isWeekend(day)) && day != today {
                run = 0
            }
            day = day.adding(days: 1, cal)
        }
        result.best = max(result.best, result.current)
        return result
    }

    /// Удалить задачу из истории за все дни.
    func removeTask(key: String) {
        removeEntries { Self.taskKey(kind: $0.kind, title: $0.title) == key && ($0.kind == "focus" || $0.kind == "stopwatch") }
    }
}

// MARK: - Самотест (`ISLAND_SELFTEST=stats`): чистые функции статистики, результат в лог.

@MainActor
enum StatsSelfTest {
    static func run() -> Bool {
        var failures: [String] = []
        func check(_ ok: Bool, _ name: String) { if !ok { failures.append(name) } }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        cal.firstWeekday = 2

        // Полночь: 23:40 → 00:25 делится 20 + 25 минут.
        let d1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 40))!
        let parts = TimeLog.slices(start: d1, end: d1.addingTimeInterval(45 * 60), cal: cal)
        check(parts.count == 2 && abs(parts[0].1 - 1200) < 1 && abs(parts[1].1 - 1500) < 1, "slices across midnight")
        check(parts.first?.0 == DayKey(d1, cal) && parts.last?.0 == DayKey(d1, cal).adding(days: 1, cal), "slice day keys")

        // Названия: регистр, пробелы, ё/е.
        check(TimeLog.normalize("Code  Review ") == TimeLog.normalize("code review"), "normalize spaces/case")
        check(TimeLog.normalize("Ёлка") == TimeLog.normalize("елка"), "normalize yo")

        // Засчитанный помидор: завершён, или пройдена половина, или старый незавершённый — нет.
        let s = Date()
        check(TimeEntry(kind: "focus", title: "", start: s, end: s + 1500, completed: true).countsAsPomodoro, "completed focus")
        check(TimeEntry(kind: "focus", title: "", start: s, end: s + 800, completed: false, planned: 1500).countsAsPomodoro, "half focus counts")
        check(!TimeEntry(kind: "focus", title: "", start: s, end: s + 600, completed: false, planned: 1500).countsAsPomodoro, "short focus doesn't")
        check(!TimeEntry(kind: "focus", title: "", start: s, end: s + 1400, completed: false).countsAsPomodoro, "legacy incomplete doesn't")

        // Неделя: 7 дней с понедельника.
        let wed = DayKey(cal.date(from: DateComponents(year: 2026, month: 12, day: 2))!, cal)
        let week = TimeLog.weekDays(containing: wed, cal: cal)
        check(week.count == 7 && week[0] == DayKey(cal.date(from: DateComponents(year: 2026, month: 11, day: 30))!, cal), "week starts Monday")

        // Серия: пт, сб/вс пусто, пн, вт активны, сегодня (ср) пусто → 3 при пропуске выходных, 2 без.
        let fri = wed.adding(days: -5, cal), mon = wed.adding(days: -2, cal), tue = wed.adding(days: -1, cal)
        var days: [DayKey: DayStats] = [:]
        for key in [fri, mon, tue] { var d = DayStats(day: key); d.pomodoros = 2; days[key] = d }
        check(TimeLog.streak(days: days, today: wed, skipWeekends: true, cal: cal).current == 3, "streak skips weekend")
        check(TimeLog.streak(days: days, today: wed, skipWeekends: false, cal: cal).current == 2, "streak breaks on weekend")
        check(TimeLog.streak(days: days, today: wed, skipWeekends: true, cal: cal).best == 3, "best streak")

        check(TimeLog.taskKey(kind: "focus", title: "Английский") == TimeLog.taskKey(kind: "stopwatch", title: "английский"),
              "titled focus and stopwatch share a task")
        check(TimeLog.taskKey(kind: "focus", title: "") == "focus" && TimeLog.taskKey(kind: "stopwatch", title: " ") == "stopwatch|",
              "untitled keys")

        // Медиа: трек, который по расчёту доиграл, не может звучать в «другой вкладке».
        let t0 = Date().addingTimeInterval(-300)
        var track = NowPlaying(title: "Song", artist: "A", album: "", bundleID: "com.brave.Browser", parentBundleID: nil,
                               pid: 1, playing: true, elapsed: 30, duration: 200, receivedAt: t0)
        check(track.hasEnded(at: Date()), "media: track past its end")
        track.receivedAt = Date().addingTimeInterval(-60)
        check(!track.hasEnded(at: Date()), "media: track still within its length")
        track.duration = 0
        check(!track.hasEnded(at: Date()), "media: unknown length never ends")

        log(failures.isEmpty ? "SELFTEST stats: PASS" : "SELFTEST stats: FAIL \(failures)")
        return failures.isEmpty
    }
}
