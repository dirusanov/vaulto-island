import SwiftUI

// Экран «Прогресс»: цель на день, серия, неделя столбиками, задачи.
// Помещается в узкую колонку 268 pt (рядом с плеером).

/// Кольцо цели: заполняется помидорами; сверх цели — тонкий второй круг, как у колец активности.
struct GoalRing: View {
    let progress: Double
    let size: CGFloat
    var label: String?

    var body: some View {
        let line: CGFloat = size >= 40 ? 5 : 2
        let met = progress >= 1
        ZStack {
            Circle().stroke(Island.fillStrong, lineWidth: line)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(met ? Island.join : TimerKind.focus.tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if progress > 1 {
                Circle()
                    .inset(by: -line - 1.5)
                    .trim(from: 0, to: min(1, progress - 1))
                    .stroke(Island.join.opacity(0.55), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let label {
                VStack(spacing: 0) {
                    if met {
                        // Цель выполнена — лампочка Vaulto загорается.
                        BrandBulb(size: size * 0.36, lit: true)
                    }
                    Text(label)
                        .font(.system(size: met ? size * 0.18 : size * 0.26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(met ? Island.secondary : Island.primary)
                }
            } else if met, size < 20 {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(Island.join)
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: progress)
    }
}

struct ProgressScreen: View {
    @ObservedObject private var log = TimeLog.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var service = TimerService.shared
    @Environment(\.timersNarrow) private var narrow
    /// nil — сегодня.
    @State private var selected: DayKey?
    /// 0 — эта неделя, −1 — прошлая…
    @State private var weekOffset = 0
    @State private var weekScope = false
    @State private var pendingDelete: TaskTotal?
    /// Раскрытая задача: её сессии с заметками.
    @State private var expanded: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let days = log.liveDays(now: context.date)
            let todayKey = DayKey(context.date)
            let anchor = todayKey.adding(days: weekOffset * 7)
            let weekKeys = TimeLog.weekDays(containing: anchor)
            let week = weekKeys.map { days[$0] ?? DayStats(day: $0) }
            let dayKey = selected ?? todayKey
            let day = days[dayKey] ?? DayStats(day: dayKey)
            let streak = TimeLog.streak(days: days, today: todayKey, skipWeekends: settings.streakSkipsWeekends)

            VStack(alignment: .leading, spacing: 0) {
                BackHeader(title: L("Прогресс", "Progress")) { TimerNav.shared.show(.main) }
                if days.values.allSatisfy({ $0.work < 60 && $0.pomodoros == 0 }) {
                    empty.padding(.top, 10)
                } else {
                    hero(day, isToday: dayKey == todayKey, streak: streak)
                        .padding(.top, 8)
                    weekHeader(week, oldest: days.keys.min(), today: todayKey)
                        .padding(.top, 12)
                    WeekBars(week: week, goal: settings.goalPomodoros, today: todayKey, selected: $selected)
                        .padding(.top, 6)
                    taskList(weekScope ? week : [day])
                        .padding(.top, 12)
                    excluded(weekScope ? week : [day])
                        .padding(.top, 6)
                }
            }
        }
        .onAppear {
            // Тест: ISLAND_PROGRESS_EXPAND=1 — раскрыть самую большую задачу дня.
            if ProcessInfo.processInfo.environment["ISLAND_PROGRESS_EXPAND"] != nil {
                let today = DayKey(Date())
                expanded = TimeLog.tasks(in: [log.liveDays()[today] ?? DayStats(day: today)]).first?.key
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            selected = nil
            weekOffset = 0
        }
        .confirmationDialog(L("Удалить «\(pendingDelete?.title ?? "")» за все дни?", "Remove “\(pendingDelete?.title ?? "")” from all days?"),
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button(L("Удалить", "Remove"), role: .destructive) {
                if let task = pendingDelete { TimeLog.shared.removeTask(key: task.key) }
                pendingDelete = nil
            }
        }
    }

    // MARK: Hero

    private func hero(_ day: DayStats, isToday: Bool, streak: Streak) -> some View {
        let goal = settings.goalPomodoros
        return HStack(alignment: .center, spacing: 12) {
            GoalRing(progress: goal > 0 ? Double(day.pomodoros) / Double(goal) : 0, size: 52,
                     label: "\(day.pomodoros)/\(goal)")
            VStack(alignment: .leading, spacing: 3) {
                Text(headline(day, goal: goal, isToday: isToday))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                stat(TimerKind.focus.symbol, TimerKind.focus.tint, L("Фокус", "Focus"), day.focus)
                if day.tracked >= 60 {
                    stat(TimerKind.stopwatch.symbol, TimerKind.stopwatch.tint, L("Задачи", "Tasks"), day.tracked)
                }
            }
            Spacer(minLength: 4)
            if streak.current > 0 || streak.best > 0 {
                VStack(spacing: 1) {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(streak.todayActive ? TimerKind.countdown.tint : Island.tertiary)
                        Text("\(streak.current)")
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    Text(Lplural(streak.current, ru: "день подряд", "дня подряд", "дней подряд",
                                 en: "day in a row", "days in a row"))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Island.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                    if streak.best > streak.current {
                        Text(L("рекорд \(streak.best)", "best \(streak.best)"))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                            .fixedSize()
                    }
                }
                .help(streak.todayActive ? L("Дни подряд с фокусом", "Days in a row with focus")
                                         : L("Сделайте фокус сегодня, чтобы продолжить серию", "Do a pomodoro today to keep your streak"))
            }
        }
    }

    private func headline(_ day: DayStats, goal: Int, isToday: Bool) -> String {
        if !isToday {
            return Self.dayTitle(day.day)
        }
        if day.pomodoros == 0, day.work < 60 { return L("Сегодня пока пусто", "Nothing yet today") }
        if goal > 0, day.pomodoros >= goal { return L("Цель выполнена", "Goal reached") }
        let left = goal - day.pomodoros
        return L("Ещё \(left) до цели", "\(left) more to your goal")
    }

    private func stat(_ symbol: String, _ tint: Color, _ title: String, _ seconds: TimeInterval) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint)
                .frame(width: 12)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Island.tertiary)
            Text(seconds >= 60 ? TimerClock.short(seconds) : "—")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Island.secondary)
        }
        .lineLimit(1)
    }

    // MARK: Week

    private func weekHeader(_ week: [DayStats], oldest: DayKey?, today: DayKey) -> some View {
        let total = week.reduce(0) { $0 + $1.work }
        let active = week.filter { $0.day <= today }.count
        return HStack(spacing: 6) {
            Button {
                withAnimation(navSpring) { weekOffset -= 1; selected = nil }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18)
            }
            .buttonStyle(PressableStyle())
            .disabled(oldest.map { $0 >= week.first!.day } ?? true)
            .foregroundStyle(Island.secondary)

            Text(weekTitle(week) + (total >= 60 ? " · " + TimerClock.short(total) : ""))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Island.tertiary)
                .lineLimit(1)
                .help(active > 0 && total >= 60 ? L("В среднем \(TimerClock.short(total / Double(active))) в день",
                                                    "Avg \(TimerClock.short(total / Double(active))) a day") : "")
            Spacer(minLength: 2)
            Button {
                withAnimation(navSpring) { weekOffset += 1; selected = nil }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18)
            }
            .buttonStyle(PressableStyle())
            .disabled(weekOffset >= 0)
            .foregroundStyle(weekOffset >= 0 ? Island.fillStrong : Island.secondary)
        }
    }

    private func weekTitle(_ week: [DayStats]) -> String {
        if weekOffset == 0 { return L("Эта неделя", "This week") }
        if weekOffset == -1 { return L("Прошлая неделя", "Last week") }
        guard let first = week.first?.day.start(), let last = week.last?.day.start() else { return "" }
        let f = DateFormatter()
        f.locale = AppSettings.shared.locale
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f.string(from: first) + "–" + f.string(from: last)
    }

    // MARK: Tasks

    private func taskList(_ days: [DayStats]) -> some View {
        let tasks = TimeLog.tasks(in: days)
        let top = tasks.map(\.seconds).max() ?? 1
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Задачи", "Tasks"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Island.tertiary)
                Spacer()
                scopePicker
            }
            if tasks.isEmpty {
                Text(weekScope ? L("За эту неделю ничего не засечено", "Nothing tracked this week")
                               : L("В этот день ничего не засечено", "Nothing tracked that day"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.tertiary)
                    .padding(.vertical, 4)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(tasks) { task in
                            taskRow(task, top: top)
                            if expanded == task.key {
                                sessionList(task, days: Set(days.map(\.day)))
                                    .transition(.opacity)
                            }
                        }
                    }
                }
                .frame(maxHeight: narrow ? 130 : 160)
            }
        }
    }

    private var scopePicker: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { week in
                Button { withAnimation(navSpring) { weekScope = week } } label: {
                    Text(week ? L("Неделя", "Week") : L("День", "Day"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(weekScope == week ? Island.primary : Island.tertiary)
                        .padding(.horizontal, 8)
                        .frame(height: 18)
                        .background { if weekScope == week { Capsule().fill(Island.fillStrong) } }
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(2)
        .background(Capsule().fill(Island.fill))
        .fixedSize()
    }

    private func taskRow(_ task: TaskTotal, top: TimeInterval) -> some View {
        // «Помодоро» — фокусы без задачи; у задачи может быть и помидоры, и секундомер.
        let isFocus = task.key == "focus"
        let byPomodoro = task.pomodoros > 0 || task.kind == "focus"
        let tint = byPomodoro ? TimerKind.focus.tint : TimerKind.stopwatch.tint
        let title = isFocus ? L("Помодоро", "Pomodoro") : (task.title.isEmpty ? L("Без названия", "Untitled") : task.title)
        let count = byPomodoro ? task.pomodoros : task.sessions
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: byPomodoro ? TimerKind.focus.symbol : TimerKind.stopwatch.symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(tint)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                if count > 1 {
                    Text("×\(count)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                        .fixedSize()
                }
                Spacer(minLength: 4)
                Text(TimerClock.short(task.seconds))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Island.secondary)
                    .fixedSize()
            }
            GeometryReader { proxy in
                Capsule().fill(tint.opacity(0.55))
                    .frame(width: max(3, proxy.size.width * task.seconds / max(1, top)))
            }
            .frame(height: 2)
            .padding(.leading, 22)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(navSpring) { expanded = expanded == task.key ? nil : task.key } }
        .contextMenu {
            if isFocus {
                Button(L("Начать фокус", "Start focus")) { TimerService.shared.startPomodoro(); TimerNav.shared.show(.main) }
            } else {
                Button(L("Засечь «\(title)» снова", "Track “\(title)” again")) {
                    TimerService.shared.startStopwatch(title: task.title)
                    TimerNav.shared.show(.main)
                }
                Button(L("Помодоро на «\(title)»", "Pomodoro on “\(title)”")) {
                    TimerService.shared.startPomodoro(title: task.title)
                    TimerNav.shared.show(.main)
                }
                Button(L("Удалить «\(title)» из истории…", "Remove “\(title)” from history…"), role: .destructive) {
                    pendingDelete = task
                }
            }
        }
        .help(L("Нажмите — сессии и заметки · правый клик — засечь снова или удалить",
                "Click for sessions and notes · right-click to track again or remove"))
    }

    /// Сессии раскрытой задачи: время, длительность, заметка (или «＋ заметка»).
    private func sessionList(_ task: TaskTotal, days: Set<DayKey>) -> some View {
        let sessions = TimeLog.shared.sessions(taskKey: task.key, days: days)
        return VStack(alignment: .leading, spacing: 4) {
            if sessions.isEmpty {
                Text(L("Сессия ещё идёт — заметку можно добавить после ■", "Still running — add a note after ■"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.tertiary)
            }
            ForEach(sessions.prefix(8)) { session in
                Button { TimerNav.shared.show(.note(session.id, fromProgress: true)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(sessionTime(session))
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Island.tertiary)
                            .fixedSize()
                        if let note = session.note {
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(Island.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        } else {
                            Text(L("＋ заметка", "＋ note"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Island.tertiary.opacity(0.8))
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .help(session.note == nil ? L("Добавить заметку", "Add a note") : L("Изменить заметку", "Edit the note"))
            }
        }
        .padding(.leading, 22)
        .padding(.bottom, 4)
    }

    private func sessionTime(_ session: TimeEntry) -> String {
        let day = Calendar.current.isDateInToday(session.end) ? "" : Self.dayTitle(DayKey(session.end)) + " "
        return day + Fmt.time(session.start) + "–" + Fmt.time(session.end) + " · " + TimerClock.short(session.seconds)
    }

    private func excluded(_ days: [DayStats]) -> some View {
        let meetings = days.reduce(0) { $0 + $1.meetings }
        let countdowns = days.reduce(0) { $0 + $1.countdowns }
        var parts: [String] = []
        if meetings >= 60 { parts.append(L("встречи ", "meetings ") + TimerClock.short(meetings)) }
        if countdowns >= 60 { parts.append(L("таймеры ", "timers ") + TimerClock.short(countdowns)) }
        return Group {
            if !parts.isEmpty {
                Text(L("Не в статистике: ", "Not counted: ") + parts.joined(separator: " · "))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Island.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: 8) {
            GoalRing(progress: 0, size: 44)
                .overlay(Image(systemName: TimerKind.focus.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Island.tertiary))
            Text(L("Здесь будет ваш прогресс", "Your progress lives here"))
                .font(.system(size: 13, weight: .semibold))
            Text(L("Помидоры и задачи на секундомере складываются в дни, недели и серию.",
                   "Pomodoros and stopwatch tasks add up into days, weeks and a streak."))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Island.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Pill(L("Начать фокус", "Start focus"), symbol: "play.fill") {
                    TimerService.shared.startPomodoro()
                    TimerNav.shared.show(.main)
                }
                Pill(L("Секундомер", "Stopwatch"), symbol: "stopwatch") {
                    TimerService.shared.startStopwatch()
                    TimerNav.shared.show(.main)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    static func dayTitle(_ key: DayKey) -> String {
        let f = DateFormatter()
        f.locale = AppSettings.shared.locale
        f.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return f.string(from: key.start()).capitalizedFirst
    }
}

/// Неделя столбиками: фокус (красный) под задачами (синий), пунктир — цель, точка — цель выполнена.
private struct WeekBars: View {
    let week: [DayStats]
    let goal: Int
    let today: DayKey
    @Binding var selected: DayKey?
    @ObservedObject private var settings = AppSettings.shared

    private let height: CGFloat = 60

    var body: some View {
        let goalSeconds = TimeInterval(goal * settings.pomodoroFocus * 60)
        let top = max(week.map(\.work).max() ?? 0, goalSeconds, 1800)
        let current = selected ?? today
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(week, id: \.day) { day in
                let isSelected = day.day == current
                let future = day.day > today
                VStack(spacing: 3) {
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        if day.tracked >= 30 { bar(TimerKind.stopwatch.tint, day.tracked / top * height) }
                        if day.focus >= 30 { bar(TimerKind.focus.tint, day.focus / top * height) }
                        if day.work < 30 { bar(future ? Island.hairline : Island.fill, 3) }
                    }
                    .frame(width: 16, height: height)
                    .opacity(isSelected || future ? 1 : 0.6)
                    Text(weekday(day.day))
                        .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? Island.primary : Island.tertiary)
                    Circle()
                        .fill(day.goalMet(goal) ? Island.join : .clear)
                        .frame(width: 4, height: 4)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !future else { return }
                    withAnimation(navSpring) { selected = (day.day == today || isSelected) ? nil : day.day }
                }
                .help(help(day))
            }
        }
        .overlay(alignment: .top) {
            // Пунктир цели — на высоте цели от низа столбиков.
            GeometryReader { _ in
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 2000, y: 0))
                }
                .stroke(Island.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 1)
                .offset(y: height - CGFloat(goalSeconds / top) * height)
            }
            .frame(height: height)
            .clipped()
            .allowsHitTesting(false)
            .opacity(goal > 0 ? 0.7 : 0)
        }
    }

    private func bar(_ color: Color, _ value: Double) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(color)
            .frame(height: max(3, value))
    }

    private func weekday(_ key: DayKey) -> String {
        let f = DateFormatter()
        f.locale = AppSettings.shared.locale
        f.setLocalizedDateFormatFromTemplate("EEEEEE")
        let s = f.string(from: key.start())
        return AppSettings.shared.lang == .ru ? s.lowercased() : s
    }

    private func help(_ day: DayStats) -> String {
        let title = ProgressScreen.dayTitle(day.day)
        guard day.work >= 60 || day.pomodoros > 0 else { return title }
        return title + " — " + TimerClock.short(day.work) + ", \(day.pomodoros) " + pomodoroNoun(day.pomodoros)
    }
}

/// Карта активности за полгода для окна настроек (светлая/тёмная тема — системная).
struct ProgressHeatmap: View {
    @ObservedObject private var log = TimeLog.shared
    @ObservedObject private var settings = AppSettings.shared
    private let weeks = 26
    private let cell: CGFloat = 11
    private let gap: CGFloat = 3

    var body: some View {
        let days = log.historyDays()
        let todayKey = DayKey(Date())
        let lastWeek = TimeLog.weekDays(containing: todayKey)
        let firstDay = lastWeek[0].adding(days: -(weeks - 1) * 7)
        let values = days.values.map(\.work).filter { $0 > 0 }.sorted()
        func level(_ v: TimeInterval) -> Double {
            guard v > 0, !values.isEmpty else { return 0 }
            let rank = Double(values.firstIndex(where: { $0 >= v }) ?? values.count - 1) / Double(max(1, values.count - 1))
            return [0.25, 0.45, 0.7, 0.95][min(3, Int(rank * 4))]
        }
        let streak = TimeLog.streak(days: days, today: todayKey, skipWeekends: settings.streakSkipsWeekends)
        let totalPomodoros = days.values.reduce(0) { $0 + $1.pomodoros }
        let totalWork = days.values.reduce(0) { $0 + $1.work }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: gap) {
                ForEach(0..<weeks, id: \.self) { w in
                    VStack(spacing: gap) {
                        ForEach(0..<7, id: \.self) { d in
                            let key = firstDay.adding(days: w * 7 + d)
                            let work = days[key]?.work ?? 0
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(key > todayKey ? Color.clear
                                      : (work > 0 ? TimerKind.focus.tint.opacity(level(work)) : Color.secondary.opacity(0.12)))
                                .frame(width: cell, height: cell)
                                .help(key > todayKey ? "" : ProgressScreen.dayTitle(key) + (work >= 60 ? " — " + TimerClock.short(work) : ""))
                        }
                    }
                }
            }
            Text(L("Рекорд серии: \(streak.best) · Всего: \(totalPomodoros) \(pomodoroNoun(totalPomodoros)), \(TimerClock.short(totalWork))",
                   "Best streak: \(streak.best) · Total: \(totalPomodoros) \(pomodoroNoun(totalPomodoros)), \(TimerClock.short(totalWork))"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
