import SwiftUI

// MARK: - Compact (collapsed): по бокам превью слева и биты справа, как на iPhone

enum IslandWing {
    static let width: CGFloat = 26
    static let inset: CGFloat = 6
    static let content: CGFloat = width - inset  // 20
}

struct IslandLeadingView: View {
    @ObservedObject private var media = MediaService.shared

    var body: some View {
        if media.isPlaying {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                artwork(media.nowPlaying)
            }
            .frame(width: IslandWing.width, height: 22)
            .padding(.leading, IslandWing.inset)
            .transition(.opacity.combined(with: .scale(scale: 0.6)))
        }
    }

    @ViewBuilder
    private func artwork(_ now: NowPlaying?) -> some View {
        let thumb = Group {
            if let art = now?.artwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.white.opacity(0.16))
                    Image(systemName: "music.note")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: IslandWing.content, height: IslandWing.content)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

        thumb.overlay(alignment: .bottomTrailing) {
            Circle()
                .fill(Color.green)
                .frame(width: 5, height: 5)
                .padding(1.5)
        }
    }
}

struct IslandTrailingView: View {
    @ObservedObject private var media = MediaService.shared

    var body: some View {
        if media.isPlaying {
            HStack(spacing: 0) {
                AudioVisualizer(playing: true, bars: 4, height: 11)
                    .frame(width: IslandWing.content, height: 22)
                Spacer(minLength: 0)
            }
            .frame(width: IslandWing.width, height: 22)
            .padding(.trailing, IslandWing.inset)
            .transition(.opacity.combined(with: .scale(scale: 0.6)))
        }
    }
}

// MARK: - Equalizer bars (как биты в boringNotch)

struct AudioVisualizer: View {
    var playing: Bool
    var bars: Int = 5
    var height: CGFloat = 18
    var color: Color = .white
    var fps: Double = 12

    @State private var animating = false

    var body: some View {
        // Анимацию отдаём Core Animation (scaleEffect + repeatForever), а не гоняем
        // SwiftUI-кадры через TimelineView: рендер-сервер анимирует сам, CPU почти ноль.
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<bars, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(0.9))
                    .frame(width: 2.5, height: height)
                    .scaleEffect(y: animating ? 1.0 : 0.22)
                    .animation(
                        .easeInOut(duration: 0.32 + Double(index) * 0.13)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.08),
                        value: animating
                    )
            }
        }
        .frame(width: CGFloat(bars) * 5, height: height)
        .onAppear { animating = playing }
        .onChange(of: playing) { _, value in animating = value }
    }
}

// MARK: - Expanded: дизайн-система

/// Единые размеры и прозрачности раскрытого острова.
/// Геометрия концентрическая: внешний радиус 24, отступ 14 → у карточек 10.
enum Island {
    static let padding: CGFloat = 14
    static let cardRadius: CGFloat = 10
    static let singleWidth: CGFloat = 392
    static let calendarColumn: CGFloat = 268
    static let playerColumn: CGFloat = 252
    static let columnGap: CGFloat = 14

    static let primary = Color.white
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.42)
    static let fill = Color.white.opacity(0.07)
    static let fillStrong = Color.white.opacity(0.14)
    static let hairline = Color.white.opacity(0.06)
    static let join = Color(red: 0.19, green: 0.80, blue: 0.40)
    /// Vaulto accent (shared with Vaulto Note).
    static let accent = Color(red: 0.0, green: 0.42, blue: 1.0)

    /// Card surface: a soft wash of the event colour over the neutral fill.
    static func card(_ tint: Color? = nil) -> some View {
        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
            .fill(fill)
            .overlay {
                if let tint {
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0.04)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 1)
            }
    }
}

private struct NotchWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 185 }
private struct NotchHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 32 }

extension EnvironmentValues {
    var notchWidth: CGFloat {
        get { self[NotchWidthKey.self] }
        set { self[NotchWidthKey.self] = newValue }
    }
    var notchHeight: CGFloat {
        get { self[NotchHeightKey.self] }
        set { self[NotchHeightKey.self] = newValue }
    }
}

/// Кнопка без системного оформления, с лёгкой реакцией на нажатие.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Expanded content

enum IslandTab: String, CaseIterable {
    case calendar, timers, system, mirror

    var symbol: String {
        switch self {
        case .calendar: return "calendar"
        case .timers: return "timer"
        case .system: return "cpu"
        case .mirror: return "camera.fill"
        }
    }

    @MainActor var title: String {
        switch self {
        case .calendar: return L("Календарь", "Calendar")
        case .timers: return L("Таймеры и помодоро", "Timers & Pomodoro")
        case .system: return L("Система: процессор, память, диск", "System: CPU, memory, disk")
        case .mirror: return L("Камера", "Camera")
        }
    }
}

/// Выбранная вкладка — общая, чтобы карточка встречи могла открыть зеркало.
@MainActor
final class IslandNav: ObservableObject {
    static let shared = IslandNav()
    @Published var tab: IslandTab = ProcessInfo.processInfo.environment["ISLAND_TAB"].flatMap(IslandTab.init) ?? .calendar

    func show(_ tab: IslandTab) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { self.tab = tab }
    }
}

struct IslandExpandedView: View {
    @ObservedObject private var reminders = ReminderCenter.shared
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.notchHeight) private var notchHeight
    @ObservedObject private var nav = IslandNav.shared
    @ObservedObject private var dictation = DictationService.shared
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var timers = TimerService.shared
    @ObservedObject private var messages = MessageCenter.shared

    private var showsPlayer: Bool { settings.mediaPlayer && media.nowPlaying != nil }

    /// Календарю сегодня нечего сказать — рядом с плеером он не нужен, плеер на всю ширину.
    private var playerOnly: Bool { showsPlayer && tab == .calendar && !calendar.hasAgendaToday }

    private var availableTabs: [IslandTab] {
        var tabs: [IslandTab] = [.calendar]
        if settings.timersTab { tabs.append(.timers) }
        if settings.systemTab { tabs.append(.system) }
        if settings.mirrorTab { tabs.append(.mirror) }
        return tabs
    }

    private var tab: IslandTab {
        availableTabs.contains(nav.tab) ? nav.tab : .calendar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IslandHeader(tab: tab, tabs: availableTabs) { picked in
                nav.show(picked)
            }
            .frame(height: notchHeight)

            if let activity = dictation.activity {
                DictationBanner(activity: activity)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let pending = reminders.pending {
                ReminderBanner(reminder: pending)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Баннер — самое свежее личное. Под ним (или вместо него) — последние непрочитанные
            // переписки строками, как в боковой панели мессенджера.
            let listRows = settings.messagesBadge == .off ? []
                : messages.previews(excluding: messages.latest, limit: messages.latest == nil ? 3 : 2)
            if let message = messages.latest {
                MessageBanner(message: message, more: listRows.isEmpty ? messages.unreadBesidesLatest : 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !listRows.isEmpty {
                MessagesList(rows: listRows,
                             more: messages.moreConversations(shown: listRows.count, banner: messages.latest))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let alert = timers.alert {
                TimerAlertBanner(alert: alert)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if tab != .timers, settings.timersTab, timers.alert == nil, let active = timers.primary {
                ActiveTimerStrip(timer: active)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            HStack(alignment: .top, spacing: Island.columnGap) {
                if playerOnly {
                    // idealWidth обязателен: остров меряется по «идеальной» ширине (fixedSize),
                    // и без него длинное название трека растягивало остров на весь экран.
                    PlayerColumn()
                        .frame(minWidth: Island.singleWidth - 2 * Island.padding,
                               idealWidth: Island.singleWidth - 2 * Island.padding,
                               maxWidth: .infinity)
                        .transition(.opacity)
                } else if showsPlayer {
                    PlayerColumn()
                        .frame(width: Island.playerColumn)
                        .transition(.opacity)
                }
                if !playerOnly {
                Group {
                    switch tab {
                    case .calendar: CalendarTabView()
                    case .timers: TimersTabView().environment(\.timersNarrow, showsPlayer)
                    case .system: SystemTabView()
                    case .mirror: MirrorTabView(height: showsPlayer ? 151 : 205)
                    }
                }
                // Одна колонка тянется до ширины шапки (она бывает шире, когда видна батарея),
                // чтобы баннеры сверху и карточки снизу были одной ширины.
                .frame(minWidth: showsPlayer ? Island.calendarColumn : Island.singleWidth - 2 * Island.padding,
                       idealWidth: showsPlayer ? Island.calendarColumn : Island.singleWidth - 2 * Island.padding,
                       maxWidth: showsPlayer ? Island.calendarColumn : .infinity,
                       alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
                .id(tab)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Island.padding)
        .padding(.bottom, Island.padding)
        .foregroundStyle(Island.primary)
        .environment(\.locale, settings.locale)
        .onChange(of: tab) { _, newTab in
            // Форма держит остров открытым и забирает клавиатуру — уйти с вкладки значит закрыть её.
            if newTab != .timers, TimerNav.shared.composing { TimerNav.shared.screen = .main }
        }
        .onChange(of: reminders.pending) { _, newValue in
            if newValue != nil, nav.tab == .system { nav.show(.calendar) }
        }
        .onDisappear {
            // Камера не должна включаться сама при следующем наведении.
            if nav.tab == .mirror { nav.tab = .calendar }
            // Форму не трогаем: пока она открыта, остров закреплён и закрывается только через неё.
            if TimerNav.shared.screen == .today { TimerNav.shared.screen = .main }
        }
    }
}

// MARK: - Header: обтекает камеру

struct IslandHeader: View {
    let tab: IslandTab
    let tabs: [IslandTab]
    var onPick: (IslandTab) -> Void
    @Environment(\.notchWidth) private var notchWidth
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                if tabs.count > 1 {
                    HStack(spacing: 0) {
                        ForEach(tabs, id: \.self) { item in
                            Button { onPick(item) } label: {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(item == tab ? Island.primary : Island.tertiary)
                                    .frame(width: IslandHeader.tabWidth, height: 22)
                                    .background {
                                        if item == tab {
                                            Capsule()
                                                .fill(Island.fillStrong)
                                                .matchedGeometryEffect(id: "thumb", in: thumb)
                                        }
                                    }
                            }
                            .buttonStyle(PressableStyle())
                            .help(item.title)
                        }
                    }
                    .padding(2)
                    .background(Capsule().fill(Island.fill))
                    .overlay(Capsule().strokeBorder(Island.hairline, lineWidth: 1))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: notchWidth + 8)

            HStack(spacing: 8) {
                BatteryBadge()
                // Тихий знак Vaulto рядом с настройками.
                BrandBulb(size: 14, color: Island.tertiary.opacity(0.8))
                    .help("Vaulto Island")
                Button { SettingsWindowController.shared.show() } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Island.tertiary)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(PressableStyle())
                .help(L("Настройки", "Settings"))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        // Остров не должен быть уже «вырез + обе стороны шапки»: иначе вкладки слева
        // заезжают под физический вырез и прячутся за камерой MacBook.
        .frame(minWidth: notchWidth + 8 + 2 * sideWidth)
    }

    static let tabWidth: CGFloat = 28

    /// Ширина самой широкой стороны шапки: вкладки слева или батарея с шестерёнкой справа.
    private var sideWidth: CGFloat {
        let tabsWidth = tabs.count > 1 ? CGFloat(tabs.count) * Self.tabWidth + 4 : 0
        let stats = SystemStats.shared
        let battery = !BatteryBadge.demo && (stats.batteryCharging || (stats.batteryPercent > 0 && stats.batteryPercent <= 20))
        let settingsWidth: CGFloat = 26 + 8 + 14 + (battery ? 8 + 58 : 0)
        return max(tabsWidth, settingsWidth) + 4
    }
}

struct BatteryBadge: View {
    @ObservedObject private var stats = SystemStats.shared
    static let demo = ProcessInfo.processInfo.environment["ISLAND_DEMO"] != nil

    var body: some View {
        // В меню-баре батарея и так есть — здесь только когда это важно.
        // В демо-режиме не показываем: настоящая батарея не должна попадать в картинки.
        if !Self.demo, stats.batteryCharging || (stats.batteryPercent > 0 && stats.batteryPercent <= 20) {
            badge
        }
    }

    private var badge: some View {
        HStack(spacing: 4) {
            Text("\(stats.batteryPercent)%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Island.secondary)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(Island.tertiary, lineWidth: 1)
                    .frame(width: 22, height: 11)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, 18 * CGFloat(stats.batteryPercent) / 100), height: 7)
                    .padding(.leading, 2)
                if stats.batteryCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 1)
                        .frame(width: 22, height: 11)
                }
            }
        }
    }

    private var color: Color {
        if stats.batteryCharging { return Island.join }
        if stats.batteryPercent <= 20 { return .red }
        return .white.opacity(0.85)
    }
}

// MARK: - Reminder

struct ReminderBanner: View {
    let reminder: MeetingReminder

    /// Начало встречи — зелёным, предупреждение заранее — оранжевым.
    private var started: Bool { reminder.lead == 0 }
    private var tint: Color { started ? Island.join : .orange }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: started ? (reminder.event.isVideoCall ? "video.fill" : "person.2.fill") : "bell.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.pulse, options: .repeating)

            VStack(alignment: .leading, spacing: 1) {
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    Text(headline)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                }
                Text(reminder.event.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if let url = reminder.event.meetingURL {
                JoinButton(url: url)
            }
            CloseButton { ReminderCenter.shared.dismiss() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(tint.opacity(0.15)))
        .overlay {
            if started {
                RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous)
                    .strokeBorder(tint.opacity(0.45), lineWidth: 1)
            }
        }
    }

    private var headline: String {
        let seconds = reminder.event.start.timeIntervalSinceNow
        if started, seconds > -120 { return L("Встреча началась", "Meeting started") }
        if seconds <= 0 { return L("Встреча идёт", "Meeting in progress") }
        if seconds <= 90 { return L("Начинается", "Starting now") }
        return L("Встреча ", "Meeting ") + Fmt.until(seconds)
    }
}

// MARK: - Messages

/// Значок сообщений у выреза: иконка мессенджера с цветной точкой, как значок на иконке приложения.
/// Красный — лично вам (личка, @упоминание), синий — остальное.
enum MessageWing {
    static let inset: CGFloat = 8
    /// Обе стороны одной ширины — остров ровно по центру чёлки.
    static let width: CGFloat = 38
    static let icon: CGFloat = 18
    /// Полоска под маленькую иконку, когда крылья заняты другим.
    static let edge: CGFloat = 24
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)
    static func color(_ badge: MessageBadge) -> Color { badge.urgent ? red : Island.accent }

    /// «1м», «12м», «2ч», «3д» — коротко, чтобы влезло в крыло.
    @MainActor static func elapsed(since date: Date, now: Date) -> String {
        let minutes = max(1, Int(now.timeIntervalSince(date) / 60))
        if minutes < 60 { return "\(minutes)" + L("м", "m") }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)" + L("ч", "h") }
        return "\(hours / 24)" + L("д", "d")
    }
}

/// Последние непрочитанные переписки строками: «● # Канал   Борис: текст…   12м».
/// Нажатие — открыть это сообщение в мессенджере; × — убрать значок и список до новых сообщений.
struct MessagesList: View {
    let rows: [ChatMessage]
    let more: Int
    @ObservedObject private var settings = AppSettings.shared
    @State private var sensitive = false
    @State private var revealed = false

    private var hidden: Bool { sensitive && !revealed }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 0) {
                if hidden {
                    hiddenRow
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, message in
                        row(message, now: context.date, first: index == 0)
                    }
                }
                if more > 0, !hidden {
                    Text(Lplural(more, ru: "ещё \(more) переписка", "ещё \(more) переписки", "ещё \(more) переписок",
                                 en: "\(more) more conversation", "\(more) more conversations"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                        .padding(.leading, 26)
                        .padding(.vertical, 5)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(Island.fill))
            .overlay {
                RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous)
                    .strokeBorder(Island.hairline, lineWidth: 1)
            }
        }
        .frame(minWidth: 0, idealWidth: Island.singleWidth - 2 * Island.padding, maxWidth: .infinity)
        .onAppear { sensitive = MessagePrivacy.shared.shouldHideContent }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            let now = MessagePrivacy.shared.shouldHideContent
            if now, !sensitive { revealed = false }
            if now != sensitive { sensitive = now }
        }
    }

    private func row(_ message: ChatMessage, now: Date, first: Bool) -> some View {
        HStack(spacing: 9) {
            Circle()
                .fill(message.kind.urgent ? MessageWing.red : Island.accent)
                .frame(width: 7, height: 7)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(message.channel.map { $0.hasPrefix("@") ? $0 : "# " + $0 } ?? message.sender)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.primary)
                    .lineLimit(1)
                Text(subtitle(message))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(MessageWing.elapsed(since: message.date, now: now))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Island.tertiary)
                .fixedSize()
            if first {
                SmallIcon("xmark", help: L("Убрать значок и список до новых сообщений", "Clear the badge and list until new messages")) {
                    MessageCenter.shared.clearAll()
                }
            } else {
                Color.clear.frame(width: 22, height: 22)
            }
        }
        .frame(height: 36)
        .contentShape(Rectangle())
        .onTapGesture { MessageCenter.shared.open(message) }
        .help(L("Открыть в ", "Open in ") + message.source.name)
    }

    /// «Борис: текст» в канале, просто текст в личке; без текста — только кто.
    private func subtitle(_ message: ChatMessage) -> String {
        guard settings.messagesShowText else {
            return message.channel == nil ? L("Новое сообщение", "New message") : message.sender
        }
        return message.channel == nil ? message.text : message.sender + ": " + message.text
    }

    private var hiddenRow: some View {
        HStack(spacing: 9) {
            Image(systemName: "eye.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Island.tertiary)
                .frame(width: 16)
            Button { revealed = true } label: {
                Text(L("Новые сообщения · Скрыто · Показать", "New messages · Hidden · Show"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.secondary)
            }
            .buttonStyle(PressableStyle())
            .help(L("Идёт звонок, показ экрана или вас нет за компьютером", "A call, screen sharing, or you're away"))
            Spacer(minLength: 6)
        }
        .frame(height: 34)
    }
}

/// Иконка мессенджера с цветной точкой в углу.
struct MessageSourceIcon: View {
    let badge: MessageBadge
    var size: CGFloat = MessageWing.icon

    var body: some View {
        Group {
            if let icon = badge.source.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "bubble.left.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.12)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        // Точка в нижнем углу — как зелёная «играет» на обложке музыки; сверху она упиралась в край острова.
        .overlay(alignment: .bottomTrailing) {
            Circle()
                .fill(MessageWing.color(badge))
                .frame(width: size * 0.56, height: size * 0.56)
                .overlay(Circle().strokeBorder(.black, lineWidth: 1.5))
                .offset(x: size * 0.2, y: size * 0.18)
        }
        .help(badge.source.name + " · " + (badge.urgent ? L("вам написали лично или упомянули", "a direct message or mention")
                                                         : L("новые сообщения", "new messages")))
    }
}

/// Слева: иконка мессенджера с точкой.
struct MessageLeadingWing: View {
    let badge: MessageBadge

    var body: some View {
        HStack(spacing: 0) {
            MessageSourceIcon(badge: badge)
            Spacer(minLength: 0)
        }
        .padding(.leading, MessageWing.inset)
        .frame(width: MessageWing.width, height: 22)
    }
}

/// Справа цветом значка: сколько прошло (если включено) или сколько непрочитанных.
struct MessageTrailingWing: View {
    let badge: MessageBadge
    let elapsed: Bool

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(elapsed ? MessageWing.elapsed(since: badge.since, now: context.date)
                             : (badge.count > 99 ? "99+" : "\(badge.count)"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(MessageWing.color(badge))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: badge.count)
            }
        }
        .padding(.trailing, MessageWing.inset)
        .frame(width: MessageWing.width, height: 22)
    }
}

/// Крылья заняты — маленькая иконка мессенджера с точкой у правого края.
struct MessageEdgeDot: View {
    let badge: MessageBadge

    var body: some View {
        MessageSourceIcon(badge: badge, size: 14)
            .padding(.trailing, MessageWing.edge - 14 - 2)
            .allowsHitTesting(false)
    }
}

/// Новое сообщение из мессенджера: аватар с иконкой источника, кто и где, текст в две строки,
/// «Открыть» и крестик. Один вид для всех мессенджеров.
struct MessageBanner: View {
    let message: ChatMessage
    let more: Int
    @ObservedObject private var settings = AppSettings.shared
    /// Идёт звонок, показ экрана или презентация — текст прячем до нажатия.
    @State private var sensitive = false
    @State private var revealed = false

    /// Звонок, показ экрана, проектор, отошли от Mac: прячем и текст, и кто/где — до нажатия.
    private var hidden: Bool { sensitive && !revealed }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if hidden { hiddenAvatar } else { avatar }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(hidden ? L("Новое сообщение", "New message") : message.sender)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !hidden, let channel = message.channel, !channel.isEmpty {
                        // Упоминание — «@ Канал», групповой чат — его участники.
                        Text((message.mention ? "@ " : "") + channel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                            .lineLimit(1)
                    }
                    if more > 0 {
                        Text("+\(more)")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(height: 15)
                            .background(Capsule().fill(Island.accent))
                            .help(L("Ещё непрочитанные сообщения", "More unread messages"))
                    }
                }
                if !settings.messagesShowText {
                    Text(L("Новое сообщение", "New message"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Island.secondary)
                } else if hidden {
                    Button { revealed = true } label: {
                        Label(L("Скрыто · Показать", "Hidden · Show"), systemImage: "eye.slash")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Island.tertiary)
                    }
                    .buttonStyle(PressableStyle())
                    .help(L("Идёт звонок, показ экрана или вас нет за компьютером", "A call, screen sharing, or you're away"))
                } else {
                    Text(message.text)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Island.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 6)

            Button { MessageCenter.shared.open(message) } label: {
                Text(L("Открыть", "Open"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Capsule().fill(Island.accent))
                    .fixedSize()
            }
            .buttonStyle(PressableStyle())
            CloseButton(help: L("Скрыть", "Dismiss")) { MessageCenter.shared.dismiss() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(Island.accent.opacity(0.16)))
        .overlay {
            RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous)
                .strokeBorder(Island.accent.opacity(0.35), lineWidth: 1)
        }
        // Остров меряется по «идеальной» ширине: без этого длинное сообщение тянуло его
        // на весь экран одной строкой. Так текст переносится, а баннер равен ширине острова.
        .frame(minWidth: 0, idealWidth: Island.singleWidth - 2 * Island.padding, maxWidth: .infinity)
        // Проверяем, когда баннер показался (остров раскрылся) и когда пришло новое сообщение.
        .onAppear { sensitive = MessagePrivacy.shared.shouldHideContent }
        .onChange(of: message.id) { _, _ in
            revealed = false
            sensitive = MessagePrivacy.shared.shouldHideContent
        }
        // Пока остров открыт: начался звонок или показ — спрятать снова. Баннер живёт только
        // в раскрытом острове, так что проверка раз в 2 с идёт лишь пока на него смотрят.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            let now = MessagePrivacy.shared.shouldHideContent
            if now, !sensitive { revealed = false }
            if now != sensitive { sensitive = now }
        }
    }

    /// Вместо аватара — иконка мессенджера: по инициалам и фото понятно, кто пишет.
    private var hiddenAvatar: some View {
        ZStack {
            Circle().fill(Island.fillStrong)
            if let icon = message.source.appIcon {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: "bubble.left.fill").font(.system(size: 11)).foregroundStyle(Island.secondary)
            }
        }
        .frame(width: 28, height: 28)
    }

    @ViewBuilder
    private var avatar: some View {
        Group {
            if let image = message.avatar {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(Island.fillStrong)
                    Text(initials)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Island.primary)
                }
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(Circle())
        .overlay(alignment: .bottomTrailing) {
            // Откуда сообщение: иконка приложения мессенджера, если оно установлено.
            Group {
                if let icon = message.source.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 15, height: 15)
                } else {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 12, height: 12)
                        .background(Circle().fill(Island.accent))
                        .overlay(Circle().strokeBorder(.black, lineWidth: 1.5))
                }
            }
            .offset(x: 4, y: 4)
        }
    }

    private var initials: String {
        let parts = message.sender.split(separator: " ").prefix(2)
        return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

/// Кнопка входа во встречу, подписанная сервисом: «Контур.Толк», «Телемост», «Google Meet».
/// Открывает сразу в приложении сервиса, если оно есть (Zoom, Teams), иначе в браузере.
struct JoinButton: View {
    let url: URL
    var primary = true
    /// Только иконка — когда кнопки не помещаются в узкую колонку.
    var compact = false

    var body: some View {
        Button { MeetingLinks.open(url) } label: {
            HStack(spacing: 5) {
                Image(systemName: "video.fill").font(.system(size: 10, weight: .semibold))
                if !compact {
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(primary ? Color.black.opacity(0.85) : .white)
            .padding(.horizontal, compact ? 0 : 11)
            .frame(minWidth: 26)
            .frame(height: 26)
            .background(Capsule().fill(primary ? Island.join : Island.fillStrong))
            .fixedSize()
        }
        .buttonStyle(PressableStyle())
        .help(compact ? "\(title) · \(url.absoluteString)" : url.absoluteString)
    }

    private var title: String {
        if let name = MeetingLinks.provider(for: url)?.name, !name.isEmpty { return name }
        return L("Войти", "Join")
    }
}

/// Все ссылки на встречу в событии — по кнопке на сервис, первая главная.
struct MeetingButtons: View {
    let event: AgendaEvent
    var limit = 3
    /// Сколько первых кнопок подписаны названием сервиса; остальные — только иконкой.
    var named = Int.max

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(event.meetingLinks.prefix(limit).enumerated()), id: \.element.absoluteString) { index, url in
                JoinButton(url: url, primary: index == 0, compact: index >= named)
            }
        }
    }
}

struct CloseButton: View {
    var help: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Island.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Island.fillStrong))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .help(help)
    }
}

// MARK: - Calendar

struct CalendarTabView: View {
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var dismissed = DismissedMeetings.shared
    @State private var selected: AgendaEvent?
    /// Список ближайших событий по дням (кнопка «Календарь» в пустой день).
    @State private var showAgenda = ProcessInfo.processInfo.environment["ISLAND_OPEN_AGENDA"] != nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            content
        }
        .onAppear {
            // Тестовый хук: ISLAND_OPEN_EVENT=<id> — сразу открыть детали события (для снимков без мыши).
            if selected == nil, let id = ProcessInfo.processInfo.environment["ISLAND_OPEN_EVENT"] {
                selected = calendar.events.first { $0.id == id }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let selected {
            // «Назад» из деталей возвращает туда, откуда пришли (в список дней или на главный вид).
            EventDetailView(event: selected) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { self.selected = nil }
            }
            .transition(.opacity)
        } else if showAgenda {
            AgendaView(onOpen: open) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { showAgenda = false }
            }
            .transition(.opacity)
        } else if calendar.authorization != .fullAccess && calendar.events.isEmpty {
            CalendarAccessView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(calendar.hiddenActive) { hidden in
                    HiddenMeetingRow(event: hidden)
                }
                if let next = calendar.nextEvent, Calendar.current.isDateInToday(next.start) || next.start <= Date() {
                    HeroEventCard(event: next) { open(next) }
                    laterList(excluding: next)
                } else {
                    QuietDayView {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { showAgenda = true }
                    }
                }
                if !calendar.allDayToday.isEmpty {
                    AllDayChips(events: calendar.allDayToday)
                }
            }
        }
    }

    @ViewBuilder
    private func laterList(excluding next: AgendaEvent) -> some View {
        let rest = calendar.upcomingToday.filter { $0.id != next.id && $0.start > Date() }
        if rest.isEmpty, let tomorrow = calendar.firstTomorrow {
            // Сегодня больше ничего — подсказываем, с чего начнётся завтра.
            HStack(spacing: 10) {
                Circle()
                    .fill(Island.fillStrong)
                    .frame(width: 6, height: 6)
                Text(L("Завтра", "Tomorrow"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Island.tertiary)
                Text("\(Fmt.time(tomorrow.start)) · \(tomorrow.title)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 26)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .onTapGesture { open(tomorrow) }
        } else if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rest.prefix(3)) { event in
                    EventRow(event: event) { open(event) }
                }
                if rest.count > 3 {
                    Text(L("ещё \(rest.count - 3)", "+\(rest.count - 3) more"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                        .padding(.leading, 24)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, -6)
        }
    }

    private func open(_ event: AgendaEvent) {
        log("tap event: \(event.title)")
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { selected = event }
    }
}

/// Скрытая крестиком встреча, которая ещё идёт: одна тихая строка с «Вернуть».
struct HiddenMeetingRow: View {
    let event: AgendaEvent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Island.tertiary)
            Text(event.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Island.secondary)
                .lineLimit(1)
            Text(L("скрыта", "hidden"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Island.tertiary)
            Spacer(minLength: 6)
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    DismissedMeetings.shared.restore(event)
                }
            } label: {
                Text(L("Вернуть", "Restore"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Capsule().fill(Island.fillStrong))
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(Island.fill.opacity(0.6)))
    }
}

/// Главная карточка: что дальше и когда. Время — крупно и относительно, «Войти» — только тут.
struct HeroEventCard: View {
    let event: AgendaEvent
    var onOpen: () -> Void

    var body: some View {
        let now = Date()
        let running = event.start <= now && event.end > now
        let soon = event.start.timeIntervalSince(now) <= MeetingActivity.leadWindow

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(running ? Island.join : tint)
                    .frame(width: 6, height: 6)
                    .shadow(color: (running ? Island.join : tint).opacity(0.8), radius: 3)
                Text(running ? L("СЕЙЧАС", "NOW") : L("ДАЛЕЕ", "UP NEXT"))
                    .font(.system(size: 10, weight: .bold))
                    .kerning(0.6)
                    .foregroundStyle(Island.tertiary)
                Text("\(Fmt.time(event.start))–\(Fmt.time(event.end))")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Island.tertiary)
                    .lineLimit(1)
            }
            .padding(.trailing, closable ? 24 : 0)

            Text(relative(now: now, running: running))
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(running ? Island.join : Island.primary)
                .contentTransition(.numericText())
                .padding(.top, 5)
            Text(event.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Island.primary.opacity(0.88))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 1)

            if running {
                ProgressLine(fraction: now.timeIntervalSince(event.start) / max(1, event.end.timeIntervalSince(event.start)),
                             tint: tint)
                    .padding(.top, 9)
            }
            if !event.meetingLinks.isEmpty, running || soon {
                // Кнопки не обрезаются: в узкой колонке вторая ссылка и зеркало ужимаются до иконок.
                ViewThatFits(in: .horizontal) {
                    actions(named: 2, mirror: true)
                    actions(named: 1, mirror: true)
                    actions(named: 1, mirror: false)
                }
                .padding(.top, 10)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Island.card(tint))
        .overlay(alignment: .topTrailing) {
            if closable {
                CloseButton(help: running ? L("Встреча завершилась — убрать", "Meeting ended — hide it")
                                          : L("Скрыть эту встречу", "Hide this meeting")) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                        if LocalMeetings.isLocal(event) {
                            LocalMeetings.shared.finish(event)
                        } else {
                            DismissedMeetings.shared.dismiss(event)
                        }
                    }
                }
                .padding(5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous))
        .onTapGesture(perform: onOpen)
    }

    private var closable: Bool {
        let now = Date()
        return (event.start <= now && event.end > now) || event.start.timeIntervalSince(now) <= MeetingActivity.leadWindow
    }

    private func actions(named: Int, mirror: Bool) -> some View {
        HStack(spacing: 6) {
            MeetingButtons(event: event, limit: 3, named: named)
            if mirror, AppSettings.shared.mirrorTab {
                Button { IslandNav.shared.show(.mirror) } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Island.primary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Island.fillStrong))
                }
                .buttonStyle(PressableStyle())
                .help(L("Проверить камеру", "Check your camera"))
            }
        }
        .fixedSize()
    }

    private var tint: Color {
        event.color.map { Color(cgColor: $0) } ?? .white.opacity(0.5)
    }

    private func relative(now: Date, running: Bool) -> String {
        if running { return Fmt.left(event.end.timeIntervalSince(now)).capitalizedFirst }
        let seconds = event.start.timeIntervalSince(now)
        if seconds < 60 { return L("Начинается", "Starting now") }
        return L("Через ", "In ") + Fmt.duration(Int((seconds / 60).rounded(.up)))
    }
}

struct ProgressLine: View {
    var fraction: Double
    var tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Island.fillStrong)
                Capsule().fill(tint).frame(width: max(3, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
    }
}

struct EventRow: View {
    let event: AgendaEvent
    var onOpen: () -> Void
    @State private var hover = false
    /// Снимки для README не должны ловить настоящий курсор.
    private static let snapshotting = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT"] != nil

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(event.color.map { Color(cgColor: $0) } ?? .white.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(Fmt.time(event.start))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Island.tertiary)
                .frame(minWidth: 38, alignment: .leading)
                .fixedSize()
            Text(event.title)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Island.primary.opacity(0.9))
                .lineLimit(1)
            Spacer(minLength: 0)
            if event.isVideoCall {
                Image(systemName: "video")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Island.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? Island.fill : .clear))
        .contentShape(Rectangle())
        .onHover { value in
            guard !Self.snapshotting else { return }
            withAnimation(.easeOut(duration: 0.12)) { hover = value }
        }
        .onTapGesture(perform: onOpen)
    }
}

struct AllDayChips: View {
    let events: [AgendaEvent]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(events.prefix(2)) { event in
                HStack(spacing: 5) {
                    Circle()
                        .fill(event.color.map { Color(cgColor: $0) } ?? .white.opacity(0.4))
                        .frame(width: 5, height: 5)
                    Text(event.title).lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Island.secondary)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(Island.fill))
            }
            if events.count > 2 {
                Text("+\(events.count - 2)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.tertiary)
            }
        }
    }
}

/// Сегодня встреч нет: только «сейчас» — время, день недели, дата — и кнопка «Календарь»,
/// которая открывает ближайшие события по дням. Будущие встречи сами не лезут в глаза.
struct QuietDayView: View {
    var onCalendar: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Fmt.time(context.date))
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(Self.day(context.date))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Island.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(action: onCalendar) {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                        Text(L("Календарь", "Calendar")).font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Island.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(Island.fillStrong))
                    .fixedSize()
                }
                .buttonStyle(PressableStyle())
                .help(L("Ближайшие события", "Upcoming events"))
            }
            .padding(.horizontal, 2)
        }
    }

    /// «Суббота, 28 ноября» / «Saturday, November 28».
    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = AppSettings.shared.locale
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f.string(from: date).capitalizedFirst
    }
}

/// Ближайшие события на неделю, по дням: «Сегодня», «Завтра», «Понедельник, 30 ноября».
struct AgendaView: View {
    var onOpen: (AgendaEvent) -> Void
    var onBack: () -> Void
    @ObservedObject private var calendar = CalendarService.shared

    private var days: [(day: Date, events: [AgendaEvent])] {
        let now = Date()
        let cal = Calendar.current
        let upcoming = calendar.events.filter {
            $0.end > now && !$0.declined && !calendar.isMeetingDismissed($0)
                && $0.start < cal.startOfDay(for: now).addingTimeInterval(7 * 86400)
        }
        let grouped = Dictionary(grouping: upcoming) { cal.startOfDay(for: max($0.start, now)) }
        return grouped.keys.sorted().map { day in
            (day, grouped[day]!.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                Text(L("Ближайшие события", "Upcoming"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.tertiary)
            }
            .padding(.horizontal, 2)

            let days = self.days
            if days.isEmpty {
                Text(L("На неделю вперёд ничего нет", "Nothing in the next 7 days"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 2)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(days, id: \.day) { group in
                            Text(title(group.day))
                                .font(.system(size: 11, weight: .bold))
                                .kerning(0.4)
                                .foregroundStyle(Island.tertiary)
                                .padding(.top, 8)
                                .padding(.horizontal, 2)
                            ForEach(group.events) { event in
                                if event.isAllDay {
                                    AllDayChips(events: [event]).padding(.vertical, 2)
                                } else {
                                    EventRow(event: event) { onOpen(event) }
                                        .padding(.horizontal, -6)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 230)
            }
        }
    }

    private func title(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return L("СЕГОДНЯ", "TODAY") }
        if cal.isDateInTomorrow(day) { return L("ЗАВТРА", "TOMORROW") }
        return QuietDayView.day(day).uppercased()
    }
}

struct CalendarAccessView: View {
    @ObservedObject private var calendar = CalendarService.shared

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 20))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Нет доступа к календарю", "No calendar access"))
                    .font(.system(size: 14, weight: .semibold))
                Text(calendar.statusLine)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            } label: {
                Text(L("Открыть", "Open"))
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Capsule().fill(Island.fillStrong))
            }
            .buttonStyle(PressableStyle())
        }
        .padding(12)
        .background(Island.card())
    }
}

// MARK: - Детали события

struct EventDetailView: View {
    let event: AgendaEvent
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onClose) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text(L("Назад", "Back")).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Island.secondary)
                }
                .buttonStyle(PressableStyle())
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(event.color.map { Color(cgColor: $0) } ?? .gray).frame(width: 6, height: 6)
                    Text(event.calendarTitle).lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Island.tertiary)
            }

            Text(event.title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)

            Text(timeLine)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Island.secondary)

            if let location = event.location, event.meetingURL?.absoluteString != location {
                Label(location, systemImage: "mappin")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
            }

            if let notes = event.notes {
                Text(notes)
                    .font(.system(size: 11))
                    .foregroundStyle(Island.tertiary)
                    .lineLimit(3)
            }

            // Кнопки не обрезаются: если не влезают ссылки — прячем их, главное остаётся целиком.
            ViewThatFits(in: .horizontal) {
                actionRow(meetings: 3, extraLinks: 2)
                actionRow(meetings: 3, extraLinks: 1)
                actionRow(meetings: 3, extraLinks: 0)
                actionRow(meetings: 3, extraLinks: 0, iconCalendar: true)
                actionRow(meetings: 2, extraLinks: 0, iconCalendar: true)
                actionRow(meetings: 1, extraLinks: 0, iconCalendar: true)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(Island.card(event.color.map { Color(cgColor: $0) }))
    }

    private func actionRow(meetings: Int, extraLinks: Int, iconCalendar: Bool = false) -> some View {
        HStack(spacing: 6) {
            MeetingButtons(event: event, limit: meetings)
            if LocalMeetings.isLocal(event) {
                localActions(iconOnly: iconCalendar)
            } else {
            Button { CalendarService.shared.openInCalendar(event) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "calendar").font(.system(size: 10, weight: .semibold))
                    if !iconCalendar {
                        Text(L("Календарь", "Calendar")).font(.system(size: 12, weight: .semibold))
                    }
                }
                .padding(.horizontal, iconCalendar ? 8 : 11)
                .frame(minWidth: 26)
                .frame(height: 26)
                .background(Capsule().fill(Island.fillStrong))
                .fixedSize()
            }
            .buttonStyle(PressableStyle())
            }
            ForEach(Array(event.links.filter { !MeetingLinks.isMeeting($0) }.prefix(extraLinks)), id: \.absoluteString) { url in
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "link").font(.system(size: 9, weight: .bold))
                        Text(host(url)).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Island.secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(Island.fill))
                    .fixedSize()
                }
                .buttonStyle(PressableStyle())
            }
            Spacer(minLength: 0)
        }
    }

    /// Встреча вне календаря: продлить, закончить, удалить.
    @ViewBuilder
    private func localActions(iconOnly: Bool) -> some View {
        let running = event.start <= Date() && event.end > Date()
        if running {
            Pill("+15 " + L("мин", "min")) { LocalMeetings.shared.extend(event, minutes: 15) }
        }
        Button {
            if running { LocalMeetings.shared.finish(event) } else { LocalMeetings.shared.remove(event) }
            onClose()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: running ? "checkmark" : "trash").font(.system(size: 10, weight: .semibold))
                if !iconOnly {
                    Text(running ? L("Закончилась", "It's over") : L("Удалить", "Delete")).font(.system(size: 12, weight: .semibold))
                }
            }
            .padding(.horizontal, iconOnly ? 8 : 11)
            .frame(minWidth: 26)
            .frame(height: 26)
            .background(Capsule().fill(Island.fillStrong))
            .fixedSize()
        }
        .buttonStyle(PressableStyle())
    }

    private var timeLine: String {
        if event.isAllDay { return L("Весь день", "All day") }
        var line = "\(Fmt.time(event.start))–\(Fmt.time(event.end))"
        let now = Date()
        if event.start <= now, event.end > now {
            line += " · " + Fmt.left(event.end.timeIntervalSince(now))
        } else if event.start > now {
            line += " · " + Fmt.until(event.start.timeIntervalSince(now))
        }
        return line
    }

    private func host(_ url: URL) -> String {
        var host = url.host?.lowercased() ?? url.absoluteString
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
}

// MARK: - Player column

struct PlayerColumn: View {
    @ObservedObject private var media = MediaService.shared
    @ObservedObject private var browserTabs = BrowserTabs.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var hoverSource = false

    var body: some View {
        if let now = media.nowPlaying {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    artwork(now)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(now.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle(now))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Island.secondary)
                            .lineLimit(1)
                    }
                    .padding(.trailing, 16)
                    Spacer(minLength: 0)
                }
                // Клик по обложке и названию — открыть, где это играет (приложение или вкладку).
                .contentShape(Rectangle())
                .onTapGesture { MediaSource.reveal(now) }
                .onHover { value in withAnimation(.easeOut(duration: 0.15)) { hoverSource = value } }
                .help(MediaSource.appName(of: now).map { L("Открыть в \($0)", "Open in \($0)") } ?? "")

                Spacer(minLength: 0)

                if !media.controllable || media.ignoredCommand || media.redirectedPlay {
                    // Сайт не переключает трек по команде извне, или это не тот плеер, которым
                    // macOS даёт управлять, — честно говорим и даём выход.
                    Button { MediaSource.reveal(now) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: media.controllable ? "info.circle.fill" : "waveform")
                                .font(.system(size: 11, weight: .semibold))
                            Text(media.controllable ? ignoredText(now) : sourceText(now))
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer(minLength: 4)
                            Text(L("Открыть", "Open"))
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Island.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Island.fillStrong))
                    }
                    .buttonStyle(PressableStyle())
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else if let browser = tabsHintBrowser(now) {
                    tabsHint(browser)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        progress(now)
                    }
                }

                HStack(spacing: 22) {
                    control("backward.fill", size: 14, dimmed: media.skipUnsupported) { media.previousTrack() }
                    control(now.playing ? "pause.fill" : "play.fill", size: 20) { media.togglePlayPause() }
                        .contentTransition(.symbolEffect(.replace))
                    control("forward.fill", size: 14, dimmed: media.skipUnsupported) { media.nextTrack() }
                }
                .help(media.skipUnsupported
                      ? L("Этот плеер не переключает треки извне — стрелки откроют вкладку", "This player can't skip from outside — arrows open the tab")
                      : "")
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.2), value: media.ignoredCommand)
            .animation(.easeOut(duration: 0.2), value: media.redirectedPlay)
            .animation(.easeOut(duration: 0.2), value: media.source)
            .background(
                ZStack {
                    // Обложка, размытая в фон карточки — плеер окрашен в цвет музыки.
                    if let art = now.artwork {
                        LinearGradient(colors: Self.washColors(art), startPoint: .topLeading, endPoint: .bottomTrailing)
                            .opacity(0.5)
                    }
                    LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous))
            )
            .background(Island.card())
            .overlay(alignment: .topTrailing) {
                Button { media.hideCurrent() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Island.tertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(PressableStyle())
                .help(L("Скрыть плеер", "Hide player"))
                .padding(6)
            }
        }
    }

    /// Два усреднённых цвета обложки (верх-лево и низ-право) — фон карточки в цвет музыки.
    @MainActor private static var washCache: (key: ObjectIdentifier, colors: [Color])?
    @MainActor static func washColors(_ art: NSImage) -> [Color] {
        if let cached = washCache, cached.key == ObjectIdentifier(art) { return cached.colors }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        art.draw(in: NSRect(x: 0, y: 0, width: 2, height: 2), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let colors = [(0, 0), (1, 1)].map { x, y in
            Color(nsColor: rep.colorAt(x: x, y: y) ?? .darkGray)
        }
        washCache = (ObjectIdentifier(art), colors)
        return colors
    }

    private func artwork(_ now: NowPlaying) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Island.fillStrong)
            .frame(width: 56, height: 56)
            .overlay {
                if let art = now.artwork {
                    Image(nsImage: art).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Island.tertiary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                // Наведение подсказывает, что обложка кликабельна: «открыть источник».
                if hoverSource {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.black.opacity(0.45))
                        .overlay(
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                        )
                        .transition(.opacity)
                }
            }
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
    }

    private func subtitle(_ now: NowPlaying) -> String {
        let parts = [now.artist, now.album].filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: now.bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? now.bundleID
    }

    private func progress(_ now: NowPlaying) -> some View {
        let elapsed = min(now.duration > 0 ? now.duration : .greatestFiniteMagnitude,
                          now.elapsed + (now.playing ? Date().timeIntervalSince(now.receivedAt) : 0))
        let fraction = now.duration > 0 ? elapsed / now.duration : 0
        return VStack(spacing: 4) {
            ProgressLine(fraction: fraction, tint: .white.opacity(0.9))
            HStack {
                Text(clock(elapsed))
                Spacer()
                Text(now.duration > 0 ? "−" + clock(max(0, now.duration - elapsed)) : "")
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Island.tertiary)
        }
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—:—" }
        let total = Int(seconds.rounded())
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func ignoredText(_ now: NowPlaying) -> String {
        if media.redirectedPlay {
            return L("Браузер включил другую вкладку — открыл нужную", "The browser played another tab — opened this one")
        }
        let app = MediaSource.appName(of: now)
        let isBrowser = MediaSource.chromium.contains(MediaSource.owner(of: now))
            || MediaSource.safari.contains(MediaSource.owner(of: now))
        if isBrowser { return L("Сайт не переключает отсюда", "This site ignores skip") }
        return app.map { L("\($0) не переключает отсюда", "\($0) ignores skip") } ?? L("Плеер не переключает отсюда", "The player ignores skip")
    }

    /// Играет браузер, а вкладки острову не видны: одна строка с кнопкой «Включить» (закрывается ×).
    private func tabsHintBrowser(_ now: NowPlaying) -> String? {
        guard !settings.mediaTabsHintDismissed else { return nil }
        let owner = MediaSource.owner(of: now)
        guard BrowserTabs.supports(owner) else { return nil }
        switch browserTabs.access[owner] {
        case .needsPermission, .javaScriptOff, .automationDenied: return owner
        default: return nil
        }
    }

    private func tabsHint(_ browser: String) -> some View {
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            .map { $0.replacingOccurrences(of: " Browser", with: "").replacingOccurrences(of: "Google ", with: "")
                .replacingOccurrences(of: "Microsoft ", with: "") } ?? ""
        return HStack(spacing: 6) {
            Button { Task { await BrowserTabs.shared.enable(browser) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: 10, weight: .semibold))
                    Text(L("Вкладки \(name)", "\(name) tabs"))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Text(L("Включить", "Turn On"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Island.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            Button { settings.mediaTabsHintDismissed = true } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help(L("Не показывать — включить можно в настройках, раздел «Музыка»", "Don't show — you can turn it on in Settings → Media"))
        }
        .foregroundStyle(Island.secondary)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 26)
        .background(Capsule().fill(Island.fillStrong))
        .help(L("Чтобы остров различал вкладки YouTube, Яндекс Музыки и др. и управлял нужной",
                "So the island can tell YouTube, Yandex Music and other tabs apart and control the right one"))
    }

    /// Подпись для трека, который играет не в плеере, выбранном macOS: кнопки откроют источник.
    private func sourceText(_ now: NowPlaying) -> String {
        if media.source == .otherTab { return L("Играет в другой вкладке", "Playing in another tab") }
        return MediaSource.appName(of: now).map { L("Играет в \($0)", "Playing in \($0)") }
            ?? L("Играет в другом приложении", "Playing in another app")
    }

    private func control(_ symbol: String, size: CGFloat, dimmed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(dimmed ? Island.tertiary.opacity(0.6) : Island.primary)
                .frame(width: 34, height: 26)
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - System tab

struct SystemTabView: View {
    @ObservedObject private var stats = SystemStats.shared

    var body: some View {
        HStack(spacing: 8) {
            gauge(L("Процессор", "CPU"), value: "\(Int((stats.cpuLoad * 100).rounded()))%",
                  fraction: stats.cpuLoad, tint: .green)
            gauge(L("Память", "Memory"), value: String(format: "%.0f/%.0f", stats.memUsedGB, stats.memTotalGB) + L(" ГБ", " GB"),
                  fraction: stats.memTotalGB > 0 ? stats.memUsedGB / stats.memTotalGB : 0, tint: .blue)
            gauge(L("Свободно на диске", "Disk free"), value: String(format: "%.0f", stats.diskFreeGB) + L(" ГБ", " GB"),
                  fraction: stats.diskTotalGB > 0 ? 1 - stats.diskFreeGB / stats.diskTotalGB : nil, tint: .orange)
        }
    }

    private func gauge(_ title: String, value: String, caption: String? = nil, fraction: Double?, tint: Color) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Island.fillStrong, lineWidth: 4)
                if let fraction {
                    Circle()
                        .trim(from: 0, to: min(1, max(0.01, fraction)))
                        .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.6), value: fraction)
                } else {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 40, height: 40)
            VStack(spacing: 1) {
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(caption.map { "\(title) · \($0)" } ?? title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Island.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Island.card())
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
