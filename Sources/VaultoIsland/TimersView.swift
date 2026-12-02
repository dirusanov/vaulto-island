import SwiftUI

// Вкладка «Таймеры» раскрытого острова, баннер «время вышло», полоска активного таймера
// на других вкладках и крылья у выреза.
//
// Принцип: за секунду видно, что идёт и сколько осталось; одна строка — запустить
// привычное; одна строка — как идёт день. Остальное — на шаг глубже.

/// Экран вкладки — общий: контроллер окна держит остров открытым, пока открыта форма.
@MainActor
final class TimerNav: ObservableObject {
    static let shared = TimerNav()

    enum Screen: Equatable {
        case main
        case composer(ComposerKind)
        /// Экран «Прогресс» (имя оставлено ради ISLAND_TIMER_SCREEN=today).
        case today
        /// Над чем работаем: задача для идущего таймера.
        case task(UUID)
        /// «Что сделали?» — заметка к записи в истории; fromProgress — вернуться в «Прогресс».
        case note(UUID, fromProgress: Bool)
    }

    enum ComposerKind: String, CaseIterable {
        case countdown, stopwatch, meeting

        @MainActor var title: String {
            switch self {
            case .countdown: return L("Новый таймер", "New timer")
            case .stopwatch: return L("Секундомер", "Stopwatch")
            case .meeting: return L("Встреча вне календаря", "Off-calendar meeting")
            }
        }

        var symbol: String {
            switch self {
            case .countdown: return TimerKind.countdown.symbol
            case .stopwatch: return TimerKind.stopwatch.symbol
            case .meeting: return "person.2.fill"
            }
        }

        var tint: Color {
            switch self {
            case .countdown: return TimerKind.countdown.tint
            case .stopwatch: return TimerKind.stopwatch.tint
            case .meeting: return LocalMeetings.tint
            }
        }
    }

    @Published var screen: Screen = {
        switch ProcessInfo.processInfo.environment["ISLAND_TIMER_SCREEN"] {
        case "composer": return .composer(.countdown)
        case "stopwatch": return .composer(.stopwatch)
        case "meeting": return .composer(.meeting)
        case "today", "progress": return .today
        default: return .main
        }
    }()

    /// Открыт экран с полем ввода — остров закреплён и принимает клавиатуру.
    var composing: Bool {
        switch screen {
        case .composer, .task, .note: return true
        default: return false
        }
    }

    func show(_ screen: Screen) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { self.screen = screen }
    }
}

let navSpring = Animation.spring(response: 0.35, dampingFraction: 0.86)

/// Узкая колонка (рядом с плеером, 268 pt): компактные размеры без угадывания через ViewThatFits.
private struct TimersNarrowKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var timersNarrow: Bool {
        get { self[TimersNarrowKey.self] }
        set { self[TimersNarrowKey.self] = newValue }
    }
}

/// «2 помидора», «5 pomodoros».
@MainActor
func pomodoroNoun(_ n: Int) -> String {
    Lplural(n, ru: "помидор", "помидора", "помидоров", en: "pomodoro", "pomodoros")
}

// MARK: - Вкладка

struct TimersTabView: View {
    @ObservedObject private var nav = TimerNav.shared

    var body: some View {
        Group {
            switch nav.screen {
            case .composer(let kind): TimerComposer(kind: kind)
            case .today: ProgressScreen()
            case .task(let id): TaskPicker(timerID: id)
            case .note(let id, let fromProgress): NoteScreen(entryID: id, fromProgress: fromProgress)
            case .main: TimersMainView()
            }
        }
        .transition(.opacity)
        .onAppear {
            // Тест: ISLAND_TIMER_SCREEN=task — выбор задачи для главного таймера.
            if ProcessInfo.processInfo.environment["ISLAND_TIMER_SCREEN"] == "task", let id = TimerService.shared.primary?.id {
                nav.screen = .task(id)
            }
            // Тест: ISLAND_TIMER_SCREEN=note — заметка к последней сессии.
            if ProcessInfo.processInfo.environment["ISLAND_TIMER_SCREEN"] == "note",
               let id = TimeLog.shared.entries.last(where: { $0.kind == "focus" || $0.kind == "stopwatch" })?.id {
                nav.screen = .note(id, fromProgress: false)
            }
        }
    }
}

private struct TimersMainView: View {
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var meetings = LocalMeetings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let timers = service.ordered
            if let first = timers.first {
                TimerCard(timer: first)
            }
            let rest = Array(timers.dropFirst())
            if !rest.isEmpty {
                VStack(spacing: 2) {
                    ForEach(rest.prefix(2)) { timer in
                        TimerRow(timer: timer)
                    }
                    if rest.count > 2 {
                        Text(L("ещё \(rest.count - 2)", "+\(rest.count - 2) more"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 35)
                    }
                }
                .padding(.horizontal, -6)
            }
            // Будущие встречи вне календаря живут во вкладке «Календарь»; здесь — только идущая.
            if let live = meetings.running {
                LocalMeetingRow(event: live)
                    .padding(.horizontal, -6)
            }
            QuickStart(running: !timers.isEmpty)
            TodaySummaryRow()
        }
    }
}

// MARK: - Карточка главного таймера

struct TimerRing: View {
    let timer: IslandTimer
    let date: Date
    var size: CGFloat = 40
    var lineWidth: CGFloat = 3.5
    var symbolSize: CGFloat = 13

    var body: some View {
        ZStack {
            Circle().stroke(Island.fillStrong, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: timer.fraction(at: date))
                .stroke(timer.kind.tint.opacity(timer.isRunning ? 1 : 0.45),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: timer.isRunning ? timer.kind.symbol : "pause.fill")
                .font(.system(size: symbolSize, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(timer.kind.tint.opacity(timer.isRunning ? 1 : 0.7))
        }
        .frame(width: size, height: size)
    }
}

/// Название с номером раунда фокуса: «Фокус 3/4».
@MainActor
func timerLabel(_ timer: IslandTimer) -> String {
    guard timer.kind == .focus, timer.round > 0 else { return timer.displayTitle }
    let round = "\(timer.round)/\(AppSettings.shared.pomodoroRounds)"
    return timer.hasCustomTitle ? timer.displayTitle + " · " + round : timer.displayTitle + " " + round
}

struct TimerCard: View {
    let timer: IslandTimer
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.timersNarrow) private var narrow
    @State private var soundPicker = ProcessInfo.processInfo.environment["ISLAND_SOUND_PICKER"] != nil

    /// У помодоро и секундомера есть задача; у кухонного таймера — просто название.
    private var hasTask: Bool { timer.kind == .focus || timer.kind == .stopwatch }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 11) {
                    TimerRing(timer: timer, date: context.date, size: narrow ? 36 : 42,
                              lineWidth: 3.5, symbolSize: narrow ? 12 : 14)
                    VStack(alignment: .leading, spacing: 0) {
                        if hasTask {
                            Button { TimerNav.shared.show(.task(timer.id)) } label: {
                                HStack(spacing: 4) {
                                    if timer.hasCustomTitle {
                                        Text(timerLabel(timer))
                                            .foregroundStyle(Island.secondary)
                                    } else {
                                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                                        Text(L("Над чем работаете?", "What are you working on?"))
                                    }
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Island.tertiary)
                                .lineLimit(1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .help(L("Задача: попадёт в статистику по задачам", "Task: shows up in your task stats"))
                        } else {
                            Text(timerLabel(timer))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Island.secondary)
                                .lineLimit(1)
                        }
                        Text(timer.clock(at: context.date))
                            .font(.system(size: narrow ? 24 : 26, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(timer.isRunning ? Island.primary : Island.tertiary)
                            .contentTransition(.numericText(countsDown: timer.duration != nil))
                            .animation(.snappy, value: timer.clock(at: context.date))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    RoundIcon(timer.isRunning ? "pause.fill" : "play.fill", prominent: true, tint: timer.kind.tint,
                              size: narrow ? 28 : 30,
                              help: timer.isRunning ? L("Пауза", "Pause") : L("Продолжить", "Resume")) {
                        service.toggle(timer.id)
                    }
                    RoundIcon("stop.fill", size: narrow ? 28 : 30,
                              help: L("Завершить и записать в статистику", "Finish and log it")) {
                        let entry = service.stop(timer.id)
                        // Помодоро и секундомер — спросить, что сделали (можно пропустить).
                        if hasTask, settings.askNote, let entry {
                            TimerNav.shared.show(.note(entry, fromProgress: false))
                        }
                    }
                }
                footer
                if soundPicker {
                    SoundPicker(timer: timer)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Island.card(timer.kind.tint))
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch timer.kind {
        case .countdown:
            HStack(spacing: 6) {
                Pill("+1 " + L("мин", "min")) { service.extend(timer.id, minutes: 1) }
                Pill("+5 " + L("мин", "min")) { service.extend(timer.id, minutes: 5) }
                Spacer(minLength: 0)
                soundButton
            }
        case .focus, .shortBreak, .longBreak:
            ViewThatFits(in: .horizontal) {
                pomodoroFooter(extend: true)
                pomodoroFooter(extend: false)
            }
        case .stopwatch:
            HStack {
                Spacer(minLength: 0)
                soundButton
            }
        }
    }

    /// Фоновый звук для этого таймера: тиканье, дождь, шум.
    private var soundButton: some View {
        let on = SoundPicker.isPlaying(for: timer, settings: settings)
        return Button { withAnimation(navSpring) { soundPicker.toggle() } } label: {
            Image(systemName: on ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(on ? timer.kind.tint : Island.secondary)
                .frame(width: 30, height: 24)
                .background(Capsule().fill(soundPicker ? Island.fillStrong : Island.fill))
        }
        .buttonStyle(PressableStyle())
        .help(L("Фоновый звук: тиканье, дождь, шум", "Background sound: ticking, rain, noise"))
    }

    private func pomodoroFooter(extend: Bool) -> some View {
        HStack(spacing: 8) {
            RoundDots(done: service.pomodoroDone, total: settings.pomodoroRounds,
                      current: timer.kind == .focus ? timer.round : nil)
            Spacer(minLength: 4)
            if extend, timer.kind == .focus {
                Pill("+5 " + L("мин", "min")) { service.extend(timer.id, minutes: 5) }
            }
            Pill(timer.kind == .focus ? L("Перерыв", "Break") : L("Фокус", "Focus"), symbol: "forward.end.fill") {
                service.skip(timer.id)
            }
            .help(timer.kind == .focus ? L("Закончить фокус и начать перерыв", "End focus and start the break")
                                       : L("Закончить перерыв и начать фокус", "End the break and start focusing"))
            if timer.kind == .focus { soundButton }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Раунды помодоро: ● сделано, ◐ текущий, ○ впереди.
struct RoundDots: View {
    let done: Int
    let total: Int
    var current: Int?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...max(1, total), id: \.self) { index in
                Circle()
                    .fill(index <= done ? TimerKind.focus.tint : Island.fillStrong)
                    .overlay {
                        if index == current, index > done {
                            Circle().strokeBorder(TimerKind.focus.tint, lineWidth: 1.5)
                        }
                    }
                    .frame(width: 7, height: 7)
            }
        }
        .help(L("Помидоров в подходе: \(done) из \(total)", "Pomodoros this set: \(done) of \(total)"))
    }
}

/// Остальные таймеры — строками; кнопки появляются при наведении.
struct TimerRow: View {
    let timer: IslandTimer
    @ObservedObject private var service = TimerService.shared
    @State private var hover = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 9) {
                TimerRing(timer: timer, date: context.date, size: 18, lineWidth: 2, symbolSize: 8)
                Text(timerLabel(timer))
                    .font(.system(size: 13))
                    .foregroundStyle(Island.primary.opacity(timer.isRunning ? 0.9 : 0.55))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(timer.clock(at: context.date))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isRunning ? Island.primary : Island.tertiary)
                    .fixedSize()
                if hover || !timer.isRunning {
                    SmallIcon(timer.isRunning ? "pause.fill" : "play.fill",
                              help: timer.isRunning ? L("Пауза", "Pause") : L("Продолжить", "Resume")) {
                        service.toggle(timer.id)
                    }
                }
                if hover {
                    SmallIcon("stop.fill", help: L("Завершить", "Finish")) { service.stop(timer.id) }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Island.fill : .clear))
            .contentShape(Rectangle())
            .onHover { value in withAnimation(.easeOut(duration: 0.12)) { hover = value } }
        }
    }
}

/// Идущая встреча вне календаря: название, сколько осталось, «Войти». Остальное — в контекстном меню.
struct LocalMeetingRow: View {
    let event: AgendaEvent
    @State private var hover = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            HStack(spacing: 9) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(LocalMeetings.tint)
                    .frame(width: 18, height: 18)
                Text(event.title)
                    .font(.system(size: 13))
                    .foregroundStyle(Island.primary.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("−" + Fmt.duration(max(1, Int((event.end.timeIntervalSince(context.date) / 60).rounded(.up)))))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(LocalMeetings.tint)
                    .fixedSize()
                if hover {
                    SmallIcon("checkmark", help: L("Встреча закончилась", "The meeting is over")) {
                        LocalMeetings.shared.finish(event)
                    }
                }
                if let url = event.meetingURL {
                    JoinButton(url: url, primary: true, compact: true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Island.fill : .clear))
            .contentShape(Rectangle())
            .onHover { value in withAnimation(.easeOut(duration: 0.12)) { hover = value } }
            .contextMenu {
                Button(L("Продлить на 15 мин", "Extend by 15 min")) { LocalMeetings.shared.extend(event, minutes: 15) }
                Button(L("Закончилась", "It's over")) { LocalMeetings.shared.finish(event) }
            }
            .help(L("Встреча вне календаря · правый клик — продлить или закончить",
                    "Off-calendar meeting · right-click to extend or end it"))
        }
    }
}

// MARK: - Быстрый старт

/// Ничего не идёт — два крупных старта и минуты. Что-то идёт — одна тихая строка.
private struct QuickStart: View {
    let running: Bool
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.timersNarrow) private var narrow

    var body: some View {
        VStack(spacing: 6) {
            if !running {
                HStack(spacing: 6) {
                    QuickChip(narrow ? L("Помодоро", "Pomodoro") : L("Помодоро · \(settings.pomodoroFocus) мин", "Pomodoro · \(settings.pomodoroFocus) min"),
                              symbol: TimerKind.focus.symbol, tint: TimerKind.focus.tint,
                              help: L("Фокус \(settings.pomodoroFocus) мин, потом перерыв", "Focus \(settings.pomodoroFocus) min, then a break")) {
                        service.startPomodoro()
                    }
                    QuickChip(L("Секундомер", "Stopwatch"), symbol: TimerKind.stopwatch.symbol, tint: TimerKind.stopwatch.tint,
                              help: L("Сколько ушло на задачу — попадёт в статистику", "How long a task takes — counts in your stats")) {
                        startStopwatch()
                    }
                }
            }
            if !running, !TimeLog.shared.recentTasks.isEmpty {
                ViewThatFits(in: .horizontal) {
                    recentRow(3)
                    recentRow(2)
                    recentRow(1)
                }
            }
            HStack(spacing: 6) {
                if running {
                    if service.pomodoro == nil {
                        IconChip(TimerKind.focus.symbol, tint: TimerKind.focus.tint,
                                 help: L("Помодоро · \(settings.pomodoroFocus) мин", "Pomodoro · \(settings.pomodoroFocus) min")) {
                            service.startPomodoro()
                        }
                    }
                    IconChip(TimerKind.stopwatch.symbol, tint: TimerKind.stopwatch.tint, help: L("Секундомер", "Stopwatch")) {
                        startStopwatch()
                    }
                } else if !narrow {
                    Image(systemName: TimerKind.countdown.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(TimerKind.countdown.tint)
                        .frame(width: 18)
                        .help(L("Таймер", "Timer"))
                }
                ForEach(TimerService.countdownPresets, id: \.self) { minutes in
                    MinuteChip(minutes: minutes) { service.startCountdown(minutes: minutes) }
                }
                IconChip("plus", tint: Island.primary, help: L("Свой таймер или встреча", "Custom timer or a meeting")) {
                    TimerNav.shared.show(.composer(.countdown))
                }
            }
        }
    }

    /// Недавние задачи: нажатие — секундомер на задачу, правый клик — помодоро на неё.
    private func recentRow(_ count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(TimeLog.shared.recentTasks.prefix(count), id: \.self) { title in
                Button { service.startStopwatch(title: title) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(TimerKind.stopwatch.tint)
                        Text(title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Island.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Island.fill))
                    .overlay(Capsule().strokeBorder(Island.hairline, lineWidth: 1))
                    .fixedSize()
                }
                .buttonStyle(PressableStyle())
                .help(L("Засечь «\(title)» · правый клик — помодоро на эту задачу",
                        "Track “\(title)” · right-click for a pomodoro on it"))
                .contextMenu {
                    Button(L("Засечь секундомером", "Track with the stopwatch")) { service.startStopwatch(title: title) }
                    Button(L("Помодоро на эту задачу", "Pomodoro on this task")) { service.startPomodoro(title: title) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Есть недавние задачи — спросить, над чем работаем; нет — сразу старт.
    private func startStopwatch() {
        if TimeLog.shared.recentTasks.isEmpty {
            service.startStopwatch()
        } else {
            TimerNav.shared.show(.composer(.stopwatch))
        }
    }
}

private struct QuickChip: View {
    let title: String
    let symbol: String
    let tint: Color
    var help = ""
    let action: () -> Void

    init(_ title: String, symbol: String, tint: Color, help: String = "", action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(Island.primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }
}

/// Квадратная кнопка-иконка в строке быстрого старта.
private struct IconChip: View {
    let symbol: String
    let tint: Color
    var help = ""
    let action: () -> Void

    init(_ symbol: String, tint: Color, help: String = "", action: @escaping () -> Void) {
        self.symbol = symbol
        self.tint = tint
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(tint == Island.primary ? Island.fillStrong : tint.opacity(0.16)))
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }
}

private struct MinuteChip: View {
    let minutes: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(minutes)" + L("м", "m"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Island.primary)
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(Island.fill))
                .overlay(Capsule().strokeBorder(Island.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .help(L("Таймер на \(minutes) мин", "\(minutes)-minute timer"))
    }
}

// MARK: - Строка «Сегодня» — вход в статистику

private struct TodaySummaryRow: View {
    @ObservedObject private var log = TimeLog.shared
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let days = log.liveDays(now: context.date)
            let todayKey = DayKey(context.date)
            let today = days[todayKey] ?? DayStats(day: todayKey)
            let streak = TimeLog.streak(days: days, today: todayKey, skipWeekends: settings.streakSkipsWeekends)
            Button { TimerNav.shared.show(.today) } label: {
                HStack(spacing: 8) {
                    Text(L("Сегодня", "Today"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Island.tertiary)
                        .fixedSize()
                    if today.work < 60 && today.pomodoros == 0 && streak.current < 2 {
                        Text(L("пока пусто", "nothing yet"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            stats(today, streak: streak, words: true)
                            stats(today, streak: streak, words: false)
                            stats(today, streak: nil, words: false)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Island.tertiary)
                }
                .padding(.horizontal, 2)
                .frame(height: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help(L("Прогресс: день, неделя, задачи", "Progress: day, week, tasks"))
        }
    }

    private func stats(_ today: DayStats, streak: Streak?, words: Bool) -> some View {
        let goal = settings.goalPomodoros
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                GoalRing(progress: goal > 0 ? Double(today.pomodoros) / Double(goal) : 0, size: 12)
                Text(words ? "\(today.pomodoros) " + L("из", "of") + " \(goal) " + pomodoroNoun(goal) : "\(today.pomodoros)/\(goal)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Island.secondary)
            }
            if today.tracked >= 60 {
                HStack(spacing: 3) {
                    Image(systemName: TimerKind.stopwatch.symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(TimerKind.stopwatch.tint)
                    Text(TimerClock.short(today.tracked) + (words ? L(" задач", " on tasks") : ""))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Island.secondary)
                }
            }
            if let streak, streak.current >= 2 {
                HStack(spacing: 2) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(streak.todayActive ? TimerKind.countdown.tint : Island.tertiary)
                    Text("\(streak.current)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Island.secondary)
                }
                .help(L("Дней подряд", "Days in a row"))
            }
        }
        .fixedSize()
    }
}

// MARK: - Форма: свой таймер, секундомер, встреча

private struct TimerComposer: View {
    @State private var kind: TimerNav.ComposerKind
    @State private var title = ""
    @State private var minutes: Int
    /// Встреча: начало (nil — сейчас).
    @State private var startAt: Date?
    @State private var link = ""
    @FocusState private var focus: Field?
    @ObservedObject private var log = TimeLog.shared
    /// Return может прийти и в поле (onSubmit), и в кнопку по умолчанию — запускаем один раз.
    @State private var submitted = false

    private enum Field { case title, link }

    init(kind: TimerNav.ComposerKind) {
        _kind = State(initialValue: kind)
        _minutes = State(initialValue: kind == .meeting ? 30 : 15)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BackHeader(title: kind.title) { close() }

            field(placeholder, text: $title, symbol: kind.symbol, focused: .title)

            if kind != .meeting, !recents.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(recents, id: \.self) { recent in
                            Button { title = recent } label: {
                                Text(recent)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(title == recent ? Island.primary : Island.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .frame(height: 22)
                                    .background(Capsule().fill(title == recent ? Island.fillStrong : Island.fill))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }

            if kind != .stopwatch {
                durationRow
            }
            if kind == .meeting {
                startRow
                field(L("Ссылка (необязательно)", "Link (optional)"), text: $link, symbol: "link", focused: .link)
            }

            HStack(spacing: 8) {
                if kind == .countdown {
                    Button {
                        withAnimation(navSpring) {
                            kind = .meeting
                            minutes = 30
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(L("Встреча вне календаря", "Off-calendar meeting"))
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Island.secondary)
                    }
                    .buttonStyle(PressableStyle())
                    .help(L("Созвон, которого нет в календаре: отсчёт, напоминание и «Войти»",
                            "A call that isn't in your calendar: countdown, reminder and Join"))
                }
                Spacer(minLength: 4)
                Button(action: submit) {
                    HStack(spacing: 5) {
                        Image(systemName: kind == .meeting && startAt != nil ? "calendar.badge.plus" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(submitTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(kind.tint))
                    .fixedSize()
                }
                .buttonStyle(PressableStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .onExitCommand { close() }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focus = .title }
        }
    }

    private var recents: [String] { kind == .stopwatch ? log.recentTasks : log.recentTitles }

    private var placeholder: String {
        switch kind {
        case .countdown: return L("Название", "Name")
        case .stopwatch: return L("Над чем работаете?", "What are you working on?")
        case .meeting: return L("Название встречи", "Meeting name")
        }
    }

    private var submitTitle: String {
        switch kind {
        case .countdown, .stopwatch: return L("Старт", "Start")
        case .meeting: return startAt == nil ? L("Начать сейчас", "Start now") : L("Добавить", "Add")
        }
    }

    private func field(_ placeholder: String, text: Binding<String>, symbol: String, focused: Field) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(kind.tint)
            TextField("", text: text, prompt: Text(placeholder).foregroundStyle(Island.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focus, equals: focused)
                .onSubmit(submit)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Island.fill))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focus == focused ? kind.tint.opacity(0.6) : Island.hairline, lineWidth: 1))
    }

    private var durationRow: some View {
        let presets = kind == .meeting ? [15, 30, 45, 60] : [5, 10, 15, 30]
        return HStack(spacing: 6) {
            SmallIcon("minus") { minutes = max(1, minutes - step(down: true)) }
            Text(Fmt.duration(minutes))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 58)
                .lineLimit(1)
                .fixedSize()
            SmallIcon("plus") { minutes = min(12 * 60, minutes + step(down: false)) }
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                ForEach(presets, id: \.self) { value in
                    Button { minutes = value } label: {
                        Text("\(value)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(minutes == value ? Island.primary : Island.secondary)
                            .frame(minWidth: 22)
                            .padding(.horizontal, 2)
                            .frame(height: 22)
                            .background(Capsule().fill(minutes == value ? kind.tint.opacity(0.35) : Island.fill))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .fixedSize()
        }
    }

    /// До 10 мин — по минуте, до часа — по 5, дальше — по 15.
    private func step(down: Bool) -> Int {
        let edge = down ? minutes - 1 : minutes
        if edge < 10 { return 1 }
        if edge < 60 { return 5 }
        return 15
    }

    private var startRow: some View {
        HStack(spacing: 6) {
            Text(L("Начало", "Starts"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Island.tertiary)
                .fixedSize()
            SmallIcon("minus") { shiftStart(-5) }
            Text(startLabel)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 52)
                .fixedSize()
            SmallIcon("plus") { shiftStart(5) }
            Spacer(minLength: 2)
            if startAt != nil {
                Button { startAt = nil } label: {
                    Text(L("Сейчас", "Now"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Island.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Capsule().fill(Island.fill))
                        .fixedSize()
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private var startLabel: String {
        guard let startAt else { return L("сейчас", "now") }
        return Fmt.time(startAt)
    }

    /// Шаг 5 минут по «круглым» отметкам: 14:07 → 14:10 → 14:15.
    private func shiftStart(_ delta: Int) {
        let now = Date()
        let base = startAt ?? now
        let cal = Calendar.current
        let minute = cal.component(.minute, from: base)
        var next: Date
        if delta > 0 {
            next = base.addingTimeInterval(TimeInterval((5 - minute % 5) * 60))
        } else {
            let back = minute % 5 == 0 ? 5 : minute % 5
            next = base.addingTimeInterval(-TimeInterval(back * 60))
        }
        next = cal.date(bySetting: .second, value: 0, of: next).map { $0 > next ? $0.addingTimeInterval(-60) : $0 } ?? next
        startAt = next <= now.addingTimeInterval(60) ? nil : next
    }

    private func submit() {
        guard !submitted else { return }
        submitted = true
        switch kind {
        case .countdown:
            TimerService.shared.startCountdown(minutes: minutes, title: title)
        case .stopwatch:
            TimerService.shared.startStopwatch(title: title)
        case .meeting:
            LocalMeetings.shared.add(title: title, start: startAt ?? Date(), minutes: minutes, link: link)
        }
        close()
    }

    private func close() {
        focus = nil
        TimerNav.shared.show(.main)
    }
}

// MARK: - Задача для таймера

/// «Над чем работаете?»: поле и недавние задачи. Для помодоро задача переходит в следующие фокусы.
private struct TaskPicker: View {
    let timerID: UUID
    @ObservedObject private var log = TimeLog.shared
    @ObservedObject private var service = TimerService.shared
    @State private var title = ""
    @FocusState private var focused: Bool

    private var timer: IslandTimer? { service.timers.first { $0.id == timerID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BackHeader(title: L("Задача", "Task")) { close() }
            HStack(spacing: 7) {
                Image(systemName: timer.map { $0.kind.symbol } ?? "stopwatch")
                    .font(.system(size: 10, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(timer?.kind.tint ?? TimerKind.stopwatch.tint)
                TextField("", text: $title, prompt: Text(L("Над чем работаете?", "What are you working on?")).foregroundStyle(Island.tertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focused)
                    .onSubmit { save(title) }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Island.fill))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder((timer?.kind.tint ?? .white).opacity(focused ? 0.6 : 0.15), lineWidth: 1))

            if !log.recentTasks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(log.recentTasks, id: \.self) { recent in
                            Button { save(recent) } label: {
                                Text(recent)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Island.secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .frame(height: 22)
                                    .background(Capsule().fill(Island.fill))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if timer?.hasCustomTitle == true {
                    Button { save("") } label: {
                        Text(L("Без задачи", "No task"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Island.secondary)
                    }
                    .buttonStyle(PressableStyle())
                }
                Spacer(minLength: 4)
                Button { save(title) } label: {
                    Text(L("Готово", "Done"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(timer?.kind.tint ?? TimerKind.stopwatch.tint))
                        .fixedSize()
                }
                .buttonStyle(PressableStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .onExitCommand { close() }
        .onAppear {
            title = timer?.title ?? ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }

    private func save(_ value: String) {
        service.rename(timerID, title: value)
        close()
    }

    private func close() {
        focused = false
        TimerNav.shared.show(.main)
    }
}

// MARK: - Заметка к сессии

/// «Что сделали?» после помодоро или секундомера — одна строка, можно пропустить.
private struct NoteScreen: View {
    let entryID: UUID
    let fromProgress: Bool
    @ObservedObject private var log = TimeLog.shared
    @State private var text = ""
    @State private var done = false
    @FocusState private var focused: Bool

    private var entry: TimeEntry? { log.entry(entryID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BackHeader(title: L("Что сделали?", "What did you get done?")) { close() }
            if let entry {
                HStack(spacing: 6) {
                    Image(systemName: entry.kind == "focus" ? TimerKind.focus.symbol : TimerKind.stopwatch.symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(entry.kind == "focus" ? TimerKind.focus.tint : TimerKind.stopwatch.tint)
                    Text(entry.title.isEmpty ? (entry.kind == "focus" ? L("Помодоро", "Pomodoro") : L("Без названия", "Untitled")) : entry.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text("· " + Fmt.time(entry.start) + "–" + Fmt.time(entry.end) + " · " + TimerClock.short(entry.seconds))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Island.tertiary)
                        .lineLimit(1)
                }
            }
            TextField("", text: $text, prompt: Text(L("Например: прошёл 3 урок, разобрал почту", "E.g. finished lesson 3, cleared the inbox"))
                .foregroundStyle(Island.tertiary), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit { save() }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Island.fill))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(focused ? TimerKind.stopwatch.tint.opacity(0.6) : Island.hairline, lineWidth: 1))
            HStack(spacing: 8) {
                Button { close() } label: {
                    Text(entry?.note == nil ? L("Пропустить", "Skip") : L("Отмена", "Cancel"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Island.secondary)
                }
                .buttonStyle(PressableStyle())
                Spacer(minLength: 4)
                Button { save() } label: {
                    Text(L("Сохранить", "Save"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(TimerKind.stopwatch.tint))
                        .fixedSize()
                }
                .buttonStyle(PressableStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .onExitCommand { close() }
        .onAppear {
            text = entry?.note ?? ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }

    private func save() {
        guard !done else { return }
        done = true
        log.setNote(entryID, text)
        close()
    }

    private func close() {
        focused = false
        TimerNav.shared.show(fromProgress ? .today : .main)
    }
}

// MARK: - Фоновый звук на карточке

/// Ряд «Тихо · Тик-так · Дождь · Шум» прямо в карточке таймера.
struct SoundPicker: View {
    let timer: IslandTimer
    @ObservedObject private var settings = AppSettings.shared

    static let options: [FocusNoise] = [.off, .tick, .brown, .pink]

    /// Звук включён и играет для таймеров такого вида.
    @MainActor static func isPlaying(for timer: IslandTimer, settings: AppSettings) -> Bool {
        settings.focusNoise != .off && (timer.kind == .focus || settings.noiseScope == .anyTimer)
    }

    var body: some View {
        let current = Self.isPlaying(for: timer, settings: settings) ? settings.focusNoise : .off
        HStack(spacing: 5) {
            ForEach(Self.options) { option in
                Button { pick(option) } label: {
                    Text(label(option))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(current == option ? Color.black.opacity(0.85) : Island.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(Capsule().fill(current == option ? timer.kind.tint : Island.fill))
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private func label(_ option: FocusNoise) -> String {
        switch option {
        case .off: return L("Тихо", "Off")
        case .tick: return L("Тик-так", "Tick")
        case .brown: return L("Дождь", "Rain")
        case .pink, .white: return L("Шум", "Noise")
        case .tickBrown: return L("Тик+дождь", "Tick+rain")
        }
    }

    private func pick(_ option: FocusNoise) {
        // Выбрали звук на обычном таймере или секундомере — значит, он нужен не только в фокусе.
        if option != .off, timer.kind != .focus { settings.noiseScope = .anyTimer }
        settings.focusNoise = option
    }
}

// MARK: - Баннер «время вышло»

struct TimerAlertBanner: View {
    let alert: TimerAlert
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared

    private var tint: Color { alert.finished.kind.tint }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: alert.finished.kind == .focus ? "checkmark.circle.fill" : "bell.fill")
                .font(.system(size: 14, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint)
                .symbolEffect(.pulse, options: .repeating, isActive: !alert.nextStarted)

            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            actions
            CloseButton(help: L("Готово", "Done")) { service.dismissAlert() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(tint.opacity(0.15)))
    }

    private var headline: String {
        switch alert.finished.kind {
        case .focus: return L("Фокус завершён", "Focus done")
        case .shortBreak, .longBreak: return L("Перерыв окончен", "Break's over")
        default: return L("Время вышло", "Time's up")
        }
    }

    private var subtitle: String {
        let finished = alert.finished
        switch finished.kind {
        case .focus:
            let minutes = Int((alert.next?.duration ?? 300) / 60)
            let day = TimeLog.shared.liveDays()[DayKey(Date())]?.pomodoros ?? 0
            let progress = L("сегодня \(day) из \(settings.goalPomodoros)", "\(day) of \(settings.goalPomodoros) today")
            return alert.nextStarted
                ? L("Перерыв \(minutes) мин идёт · ", "\(minutes)-min break running · ") + progress
                : L("Перерыв \(minutes) мин · ", "\(minutes)-min break · ") + progress
        case .shortBreak, .longBreak:
            let round = alert.next?.round ?? 1
            return alert.nextStarted
                ? L("Фокус \(round) уже идёт", "Focus \(round) is running")
                : L("Пора к фокусу \(round)", "Ready for focus \(round)")
        default:
            return finished.hasCustomTitle ? finished.displayTitle : Fmt.duration(Int((finished.duration ?? 0) / 60))
        }
    }

    @ViewBuilder
    private var actions: some View {
        if alert.finished.kind == .countdown {
            let original = max(1, Int(((alert.finished.duration ?? 300) / 60).rounded()))
            Pill(L("Ещё раз", "Again"), symbol: "arrow.clockwise") { service.again(minutes: original) }
                .help(L("Запустить снова на \(original) мин", "Run it again for \(original) min"))
            Pill("+5 " + L("мин", "min")) { service.again(minutes: 5) }
        } else if alert.finished.kind == .focus, let entry = alert.entryID {
            Pill(L("Заметка", "Note"), symbol: "square.and.pencil") {
                IslandNav.shared.show(.timers)
                TimerNav.shared.show(.note(entry, fromProgress: false))
            }
            .help(L("Записать, что сделали за этот фокус", "Write down what you got done"))
            if let next = alert.next, !alert.nextStarted {
                startNextButton(next)
            }
        } else if let next = alert.next, !alert.nextStarted {
            startNextButton(next)
        }
    }

    private func startNextButton(_ next: IslandTimer) -> some View {
        Group {
            Button { service.startNext() } label: {
                Text(next.kind == .focus ? L("Начать фокус", "Start focus") : L("Начать перерыв", "Start break"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Capsule().fill(next.kind.tint))
                    .fixedSize()
            }
            .buttonStyle(PressableStyle())
        }
    }
}

/// Таймер идёт, а открыта другая вкладка: одна строка с управлением.
struct ActiveTimerStrip: View {
    let timer: IslandTimer
    @ObservedObject private var service = TimerService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 9) {
                TimerRing(timer: timer, date: context.date, size: 18, lineWidth: 2, symbolSize: 8)
                Text(timerLabel(timer))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
                if service.timers.count > 1 {
                    Text(L("ещё \(service.timers.count - 1)", "+\(service.timers.count - 1) more"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                        .fixedSize()
                }
                Spacer(minLength: 4)
                Text(timer.clock(at: context.date))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isRunning ? timer.kind.tint : Island.tertiary)
                    .fixedSize()
                SmallIcon(timer.isRunning ? "pause.fill" : "play.fill") { service.toggle(timer.id) }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(timer.kind.tint.opacity(0.1)))
            .contentShape(Rectangle())
            .onTapGesture { IslandNav.shared.show(.timers) }
            .help(L("Открыть таймеры", "Open timers"))
        }
    }
}

// MARK: - Крылья у выреза

struct TimerLeadingWing: View {
    let wing: TimerWing

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 0) {
                Group {
                    if wing.alerting {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(wing.timer.kind.tint)
                            .symbolEffect(.pulse, options: .repeating)
                    } else if wing.timer.duration == nil {
                        Image(systemName: wing.timer.isRunning ? "stopwatch" : "pause.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(wing.timer.kind.tint.opacity(wing.timer.isRunning ? 1 : 0.6))
                    } else {
                        ZStack {
                            Circle().stroke(.white.opacity(0.15), lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: wing.timer.fraction(at: context.date))
                                .stroke(wing.timer.kind.tint.opacity(wing.timer.isRunning ? 1 : 0.45),
                                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            if !wing.timer.isRunning {
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 6, weight: .bold))
                                    .foregroundStyle(wing.timer.kind.tint)
                            }
                        }
                        .frame(width: 15, height: 15)
                    }
                }
                .frame(width: 20, height: 20)
                Spacer(minLength: 0)
            }
            .frame(width: MeetingWing.width - MeetingWing.inset, height: 22)
            .padding(.leading, MeetingWing.inset)
        }
    }
}

struct TimerTrailingWing: View {
    let wing: TimerWing

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = wing.alerting ? "0:00" : wing.timer.wingClock(at: context.date)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(color(at: context.date))
                    .contentTransition(.numericText(countsDown: wing.timer.duration != nil))
                    .animation(.snappy, value: text)
            }
            .frame(width: MeetingWing.width - MeetingWing.inset, height: 22)
            .padding(.trailing, MeetingWing.inset)
        }
    }

    private func color(at date: Date) -> Color {
        if wing.alerting { return wing.timer.kind.tint }
        guard wing.timer.isRunning else { return .white.opacity(0.45) }
        if let remaining = wing.timer.remaining(at: date), remaining <= 60 { return wing.timer.kind.tint }
        return .white.opacity(0.92)
    }
}

// MARK: - Мелкие кнопки

/// Круглая кнопка; prominent — залита цветом таймера.
struct RoundIcon: View {
    let symbol: String
    var prominent = false
    var tint: Color = .white
    var size: CGFloat = 30
    var help = ""
    let action: () -> Void

    init(_ symbol: String, prominent: Bool = false, tint: Color = .white, size: CGFloat = 30, help: String = "",
         action: @escaping () -> Void) {
        self.symbol = symbol
        self.prominent = prominent
        self.tint = tint
        self.size = size
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.37, weight: .bold))
                .foregroundStyle(prominent ? Color.black.opacity(0.85) : Island.primary)
                .frame(width: size, height: size)
                .background(Circle().fill(prominent ? tint : Island.fillStrong))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }
}

struct SmallIcon: View {
    let symbol: String
    var help = ""
    let action: () -> Void

    init(_ symbol: String, help: String = "", action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Island.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Island.fill))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }
}

struct Pill: View {
    let title: String
    var symbol: String?
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 8, weight: .bold))
                }
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Island.primary)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(Island.fillStrong))
            .fixedSize()
        }
        .buttonStyle(PressableStyle())
    }
}

struct BackHeader: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                    Text(L("Назад", "Back")).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Island.secondary)
                .fixedSize()
            }
            .buttonStyle(PressableStyle())
            Spacer(minLength: 4)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Island.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 2)
    }
}
