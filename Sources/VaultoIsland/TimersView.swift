import SwiftUI

// Вкладка «Таймеры» раскрытого острова, баннер «время вышло», полоска активного таймера
// на других вкладках и крылья у выреза.

/// Экран вкладки — общий: контроллер окна держит остров открытым, пока открыта форма.
@MainActor
final class TimerNav: ObservableObject {
    static let shared = TimerNav()

    enum Screen: Equatable {
        case main
        case composer(ComposerKind)
        case today
    }

    enum ComposerKind: String, CaseIterable {
        case countdown, stopwatch, meeting

        @MainActor var name: String {
            switch self {
            case .countdown: return L("Таймер", "Timer")
            case .stopwatch: return L("Учёт", "Track")
            case .meeting: return L("Встреча", "Meeting")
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
        case "meeting": return .composer(.meeting)
        case "today": return .today
        default: return .main
        }
    }()

    var composing: Bool {
        if case .composer = screen { return true }
        return false
    }

    func show(_ screen: Screen) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { self.screen = screen }
    }
}

private let navSpring = Animation.spring(response: 0.35, dampingFraction: 0.86)

// MARK: - Вкладка

struct TimersTabView: View {
    @ObservedObject private var nav = TimerNav.shared

    var body: some View {
        Group {
            switch nav.screen {
            case .composer(let kind): TimerComposer(kind: kind)
            case .today: TodayLogView()
            case .main: TimersMainView()
            }
        }
        .transition(.opacity)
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
            if timers.count > 1 {
                VStack(spacing: 2) {
                    ForEach(timers.dropFirst()) { timer in
                        TimerRow(timer: timer)
                    }
                }
                .padding(.horizontal, -6)
            }
            let local = meetings.today
            if !local.isEmpty {
                VStack(spacing: 2) {
                    ForEach(local.prefix(3)) { event in
                        LocalMeetingRow(event: event)
                    }
                }
                .padding(.horizontal, -6)
            }
            QuickStart(hasTimers: !timers.isEmpty)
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
                .animation(.linear(duration: 1), value: date)
            Image(systemName: timer.isRunning ? timer.kind.symbol : "pause.fill")
                .font(.system(size: symbolSize, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(timer.kind.tint.opacity(timer.isRunning ? 1 : 0.7))
        }
        .frame(width: size, height: size)
    }
}

struct TimerCard: View {
    let timer: IslandTimer
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    TimerRing(timer: timer, date: context.date, size: 44, symbolSize: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(caption.uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .kerning(0.5)
                                .foregroundStyle(Island.tertiary)
                                .lineLimit(1)
                            if !timer.isRunning {
                                Text(L("ПАУЗА", "PAUSED"))
                                    .font(.system(size: 9, weight: .heavy))
                                    .kerning(0.4)
                                    .foregroundStyle(.black.opacity(0.8))
                                    .padding(.horizontal, 5)
                                    .frame(height: 14)
                                    .background(Capsule().fill(timer.kind.tint))
                            }
                        }
                        Text(timer.clock(at: context.date))
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(timer.isRunning ? Island.primary : Island.secondary)
                            .contentTransition(.numericText(countsDown: timer.duration != nil))
                            .animation(.snappy, value: timer.clock(at: context.date))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if timer.hasCustomTitle {
                            Text(timer.displayTitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Island.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    RoundIcon(timer.isRunning ? "pause.fill" : "play.fill", prominent: true, tint: timer.kind.tint,
                              help: timer.isRunning ? L("Пауза", "Pause") : L("Продолжить", "Resume")) {
                        service.toggle(timer.id)
                    }
                    RoundIcon("stop.fill", help: L("Остановить и записать", "Stop and log")) {
                        service.stop(timer.id)
                    }
                }
                footer
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Island.card(timer.kind.tint))
        }
    }

    private var caption: String {
        switch timer.kind {
        case .focus:
            return TimerKind.focus.name + " · \(timer.round)/\(settings.pomodoroRounds)"
        case .countdown, .stopwatch:
            return timer.kind.name
        case .shortBreak, .longBreak:
            return timer.kind.name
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
            }
        case .focus, .shortBreak, .longBreak:
            HStack(spacing: 8) {
                RoundDots(done: service.pomodoroDone, total: settings.pomodoroRounds,
                          current: timer.kind == .focus ? timer.round : nil)
                Spacer(minLength: 0)
                if timer.kind == .focus {
                    Pill("+5 " + L("мин", "min")) { service.extend(timer.id, minutes: 5) }
                }
                Pill(timer.kind == .focus ? L("К перерыву", "Take break") : L("К фокусу", "Back to focus"),
                     symbol: "forward.end.fill") { service.skip(timer.id) }
            }
        case .stopwatch:
            EmptyView()
        }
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

/// Остальные таймеры — строками.
struct TimerRow: View {
    let timer: IslandTimer
    @ObservedObject private var service = TimerService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 9) {
                TimerRing(timer: timer, date: context.date, size: 18, lineWidth: 2, symbolSize: 8)
                Text(timer.displayTitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Island.primary.opacity(timer.isRunning ? 0.9 : 0.55))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(timer.clock(at: context.date))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isRunning ? Island.primary : Island.tertiary)
                SmallIcon(timer.isRunning ? "pause.fill" : "play.fill") { service.toggle(timer.id) }
                SmallIcon("xmark") { service.stop(timer.id) }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
    }
}

/// Встреча вне календаря в списке таймеров: идёт — сколько осталось, впереди — когда.
struct LocalMeetingRow: View {
    let event: AgendaEvent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let running = event.start <= context.date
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
                Text(running ? Fmt.left(event.end.timeIntervalSince(context.date)) : Fmt.time(event.start))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(running ? LocalMeetings.tint : Island.tertiary)
                    .lineLimit(1)
                if let url = event.meetingURL {
                    JoinButton(url: url, primary: running, compact: true)
                }
                if running {
                    SmallIcon("plus", help: L("Продлить на 15 мин", "Extend by 15 min")) {
                        LocalMeetings.shared.extend(event, minutes: 15)
                    }
                }
                SmallIcon(running ? "checkmark" : "xmark",
                          help: running ? L("Закончилась", "It's over") : L("Удалить", "Delete")) {
                    LocalMeetings.shared.finish(event)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
    }
}

// MARK: - Быстрый старт

private struct QuickStart: View {
    let hasTimers: Bool
    @ObservedObject private var service = TimerService.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if service.pomodoro == nil {
                    QuickChip(L("Помодоро", "Pomodoro"), symbol: TimerKind.focus.symbol, tint: TimerKind.focus.tint,
                              help: L("Фокус \(settings.pomodoroFocus) мин, потом перерыв", "Focus \(settings.pomodoroFocus) min, then a break")) {
                        service.startPomodoro()
                    }
                }
                QuickChip(L("Учёт", "Track"), symbol: TimerKind.stopwatch.symbol, tint: TimerKind.stopwatch.tint,
                          help: L("Секундомер: сколько ушло на задачу", "Stopwatch: how long a task takes")) {
                    TimerNav.shared.show(.composer(.stopwatch))
                }
                QuickChip(L("Встреча", "Meeting"), symbol: "person.2.fill", tint: LocalMeetings.tint,
                          help: L("Встреча, которой нет в календаре", "A meeting that isn't in your calendar")) {
                    TimerNav.shared.show(.composer(.meeting))
                }
            }
            HStack(spacing: 6) {
                ForEach(TimerService.countdownPresets, id: \.self) { minutes in
                    MinuteChip(minutes: minutes) { service.startCountdown(minutes: minutes) }
                }
                Button { TimerNav.shared.show(.composer(.countdown)) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Island.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Capsule().fill(Island.fillStrong))
                }
                .buttonStyle(PressableStyle())
                .help(L("Свой таймер", "Custom timer"))
            }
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
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Island.primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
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
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(Island.fill))
                .overlay(Capsule().strokeBorder(Island.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .help(L("Таймер на \(minutes) мин", "\(minutes)-minute timer"))
    }
}

// MARK: - Сегодня

private struct TodaySummaryRow: View {
    @ObservedObject private var log = TimeLog.shared
    @ObservedObject private var service = TimerService.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let summary = log.today(now: context.date)
            Button { TimerNav.shared.show(.today) } label: {
                HStack(spacing: 8) {
                    Text(L("Сегодня", "Today"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Island.tertiary)
                        .fixedSize()
                    if summary.isEmpty {
                        Text(L("пока ничего не засечено", "nothing tracked yet"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            stats(summary, full: true)
                            stats(summary, full: false)
                            stats(summary, full: false, focusTime: false)
                            stats(summary, full: false, focusTime: false, tracked: false)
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
        }
    }

    private func stats(_ summary: DaySummary, full: Bool, focusTime: Bool = true, tracked: Bool = true) -> some View {
        HStack(spacing: 8) {
            if summary.pomodoros > 0 {
                stat(TimerKind.focus.symbol, TimerKind.focus.tint, "×\(summary.pomodoros)")
            }
            if summary.focus >= 60, focusTime || summary.pomodoros == 0 {
                stat("brain", TimerKind.focus.tint, TimerClock.spent(summary.focus), hideSymbol: summary.pomodoros > 0 || !full)
            }
            if summary.meetings >= 60 {
                stat("person.2.fill", LocalMeetings.tint, TimerClock.spent(summary.meetings))
            }
            if summary.tracked >= 60, tracked {
                stat("stopwatch", TimerKind.stopwatch.tint, TimerClock.spent(summary.tracked))
            }
        }
        .fixedSize()
    }

    private func stat(_ symbol: String, _ tint: Color, _ text: String, hideSymbol: Bool = false) -> some View {
        HStack(spacing: 3) {
            if !hideSymbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).symbolRenderingMode(.monochrome).foregroundStyle(tint)
            }
            Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Island.secondary)
        }
    }
}

private struct TodayLogView: View {
    @ObservedObject private var log = TimeLog.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BackHeader(title: L("Сегодня", "Today")) { TimerNav.shared.show(.main) }
            let summary = log.today()
            if summary.items.isEmpty {
                Text(L("Запустите таймер, помодоро или учёт — здесь появится, на что ушло время.",
                       "Start a timer, a pomodoro or tracking — this is where your day adds up."))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 2)
            } else {
                HStack(spacing: 6) {
                    total(L("Фокус", "Focus"), summary.focus, TimerKind.focus.tint,
                          extra: summary.pomodoros > 0 ? "×\(summary.pomodoros)" : nil)
                    total(L("Встречи", "Meetings"), summary.meetings, LocalMeetings.tint)
                    total(L("Учёт", "Tracked"), summary.tracked, TimerKind.stopwatch.tint)
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(summary.items) { item in
                            HStack(spacing: 9) {
                                Image(systemName: TimeLog.symbol(item.kind))
                                    .font(.system(size: 9, weight: .semibold))
                                    .symbolRenderingMode(.monochrome)
                                    .foregroundStyle(TimeLog.tint(item.kind))
                                    .frame(width: 18)
                                Text(item.title)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                if item.count > 1 {
                                    Text("×\(item.count)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Island.tertiary)
                                }
                                Spacer(minLength: 4)
                                Text(TimerClock.spent(item.seconds))
                                    .font(.system(size: 12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Island.secondary)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                        }
                    }
                    .padding(.horizontal, -6)
                }
                .frame(maxHeight: 170)
            }
        }
    }

    private func total(_ title: String, _ seconds: TimeInterval, _ tint: Color, extra: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(Island.tertiary).lineLimit(1)
                if let extra {
                    Text(extra).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
                }
            }
            Text(seconds >= 60 ? TimerClock.spent(seconds) : "—")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Island.card(tint))
    }
}

// MARK: - Форма: свой таймер, учёт, встреча

private struct TimerComposer: View {
    @State private var kind: TimerNav.ComposerKind
    @State private var title = ""
    @State private var minutes: Int
    /// Встреча: начало (nil — сейчас).
    @State private var startAt: Date?
    @State private var link = ""
    @FocusState private var focus: Field?
    @ObservedObject private var log = TimeLog.shared

    private enum Field { case title, link }

    init(kind: TimerNav.ComposerKind) {
        _kind = State(initialValue: kind)
        _minutes = State(initialValue: kind == .meeting ? 30 : 15)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button { close() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text(L("Назад", "Back")).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Island.secondary)
                }
                .buttonStyle(PressableStyle())
                Spacer(minLength: 4)
                kindPicker
            }

            field(placeholder, text: $title, symbol: kind.symbol, focused: .title)

            if kind != .meeting, !log.recentTitles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(log.recentTitles, id: \.self) { recent in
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
                field(L("Ссылка на звонок (необязательно)", "Call link (optional)"), text: $link, symbol: "link", focused: .link)
            }
            if kind == .stopwatch {
                Text(L("Секундомер считает, сколько ушло на задачу. Остановите — время попадёт в сводку «Сегодня».",
                       "The stopwatch counts how long a task takes. Stop it and the time lands in Today."))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(action: submit) {
                    HStack(spacing: 5) {
                        Image(systemName: kind == .meeting && startAt != nil ? "calendar.badge.plus" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(submitTitle).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(kind.tint))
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

    private var kindPicker: some View {
        HStack(spacing: 0) {
            ForEach(TimerNav.ComposerKind.allCases, id: \.self) { item in
                Button {
                    withAnimation(navSpring) {
                        if item == .meeting, kind != .meeting { minutes = 30 }
                        kind = item
                    }
                } label: {
                    Text(item.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item == kind ? Island.primary : Island.tertiary)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background {
                            if item == kind { Capsule().fill(Island.fillStrong) }
                        }
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(2)
        .background(Capsule().fill(Island.fill))
    }

    private var placeholder: String {
        switch kind {
        case .countdown: return L("Название (необязательно): чай, стирка…", "Name (optional): tea, laundry…")
        case .stopwatch: return L("На что уходит время? Код-ревью, почта…", "What are you tracking? Code review, email…")
        case .meeting: return L("Что за встреча? Созвон с Андреем…", "What's the meeting? Call with Alex…")
        }
    }

    private var submitTitle: String {
        switch kind {
        case .countdown: return L("Старт", "Start")
        case .stopwatch: return L("Начать учёт", "Start tracking")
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
        let presets = kind == .meeting ? LocalMeetings.durationPresets : [5, 10, 15, 25, 45, 60]
        return HStack(spacing: 6) {
            SmallIcon("minus") { minutes = max(1, minutes - step(down: true)) }
            Text(Fmt.duration(minutes))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 62)
                .lineLimit(1)
            SmallIcon("plus") { minutes = min(12 * 60, minutes + step(down: false)) }
            Spacer(minLength: 2)
            ViewThatFits(in: .horizontal) {
                presetChips(presets)
                presetChips(Array(presets.prefix(4)))
                presetChips(Array(presets.prefix(3)))
            }
        }
    }

    private func presetChips(_ presets: [Int]) -> some View {
        HStack(spacing: 4) {
            ForEach(presets, id: \.self) { value in
                Button { minutes = value } label: {
                    Text("\(value)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(minutes == value ? Island.primary : Island.secondary)
                        .frame(minWidth: 24)
                        .padding(.horizontal, 3)
                        .frame(height: 22)
                        .background(Capsule().fill(minutes == value ? kind.tint.opacity(0.35) : Island.fill))
                }
                .buttonStyle(PressableStyle())
            }
        }
        .fixedSize()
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
            SmallIcon("minus") { shiftStart(-5) }
            Text(startLabel)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 62)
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

// MARK: - Баннер «время вышло»

struct TimerAlertBanner: View {
    let alert: TimerAlert
    @ObservedObject private var service = TimerService.shared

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
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
            }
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
            let rest = alert.next?.kind == .longBreak ? L("длинный перерыв", "long break") : L("перерыв", "break")
            return alert.nextStarted
                ? L("Идёт \(rest) — \(minutes) мин", "\(rest.capitalizedFirst) — \(minutes) min, running")
                : L("Время на \(rest): \(minutes) мин", "Time for a \(rest): \(minutes) min")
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
            Pill("+1") { service.again(minutes: 1) }
            Pill("+5") { service.again(minutes: 5) }
        } else if let next = alert.next, !alert.nextStarted {
            Button { service.startNext() } label: {
                Text(next.kind == .focus ? L("Фокус", "Focus") : L("Перерыв", "Break"))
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
                Text(timer.displayTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
                if service.timers.count > 1 {
                    Text("+\(service.timers.count - 1)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                }
                Spacer(minLength: 4)
                Text(timer.clock(at: context.date))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isRunning ? timer.kind.tint : Island.tertiary)
                SmallIcon(timer.isRunning ? "pause.fill" : "play.fill") { service.toggle(timer.id) }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(timer.kind.tint.opacity(0.1)))
            .contentShape(Rectangle())
            .onTapGesture { IslandNav.shared.show(.timers) }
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
                                .animation(.linear(duration: 1), value: context.date)
                            if !wing.timer.isRunning {
                                Image(systemName: "pause.fill")
                                    .font(.system(size: 6, weight: .bold))
                                    .symbolRenderingMode(.monochrome)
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

/// Круглая кнопка 28 pt; prominent — залита цветом таймера.
struct RoundIcon: View {
    let symbol: String
    var prominent = false
    var tint: Color = .white
    var help = ""
    let action: () -> Void

    init(_ symbol: String, prominent: Bool = false, tint: Color = .white, help: String = "", action: @escaping () -> Void) {
        self.symbol = symbol
        self.prominent = prominent
        self.tint = tint
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(prominent ? Color.black.opacity(0.85) : Island.primary)
                .frame(width: 30, height: 30)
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
        HStack {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                    Text(L("Назад", "Back")).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Island.secondary)
            }
            .buttonStyle(PressableStyle())
            Spacer()
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Island.tertiary)
        }
        .padding(.horizontal, 2)
    }
}
