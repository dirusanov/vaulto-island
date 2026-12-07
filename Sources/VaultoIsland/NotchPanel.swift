import AppKit
import Combine
import SwiftUI

// Архитектура как у boring.notch:
// окно фиксированного размера висит у выреза и НИКОГДА не меняет frame.
// Остров — SwiftUI-вью внутри, его размер и форма анимируются пружиной целиком
// на стороне SwiftUI. Поэтому нет рывков «окно прыгнуло, а контент ещё едет».
// Клики мимо острова проходят насквозь: пока курсор вне острова, окно ignoresMouseEvents.

final class IslandPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true
    }

    /// Клавиатура нужна только форме таймера/встречи. Панель не активирует приложение,
    /// поэтому окно, в котором вы работали, остаётся активным.
    var acceptsKeyboard = false
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
}

/// Форма острова: сверху «ушки», переходящие в меню-бар, снизу скругление.
struct IslandShape: Shape {
    var topCornerRadius: CGFloat = 6
    var bottomCornerRadius: CGFloat = 14

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let top = rect.minY
        let bottom = rect.maxY
        let tr = topCornerRadius
        let br = min(bottomCornerRadius, (rect.height - tr) / 2, (rect.width - 2 * tr) / 2)

        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addQuadCurve(to: CGPoint(x: rect.minX + tr, y: top + tr),
                          control: CGPoint(x: rect.minX + tr, y: top))
        path.addLine(to: CGPoint(x: rect.minX + tr, y: bottom - br))
        path.addQuadCurve(to: CGPoint(x: rect.minX + tr + br, y: bottom),
                          control: CGPoint(x: rect.minX + tr, y: bottom))
        path.addLine(to: CGPoint(x: rect.maxX - tr - br, y: bottom))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - tr, y: bottom - br),
                          control: CGPoint(x: rect.maxX - tr, y: bottom))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: top + tr))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: top),
                          control: CGPoint(x: rect.maxX - tr, y: top))
        path.closeSubpath()
        return path
    }
}

/// Состояние острова.
@MainActor
final class IslandState: ObservableObject {
    @Published var expanded = false
    /// Курсор над свёрнутым островом — лёгкое «набухание», как в boring.notch.
    @Published var hovering = false
    /// Размер физического выреза: в свёрнутом виде остров ровно такой (+ крылья).
    @Published var notchSize: CGSize = CGSize(width: 200, height: 32)
    @Published var playing = false
    /// Встреча в крыльях (важнее музыки).
    @Published var meeting: MeetingActivity?
    /// Диктовка из Vaulto Note — важнее всего: человек говорит прямо сейчас.
    @Published var dictation: DictationActivity?
    /// Таймер в крыльях: важнее музыки; встреча из календаря важнее таймера, но не звонящего.
    @Published var timer: TimerWing?
    /// Непрочитанные сообщения: значок в крыльях (или точкой по краю, если крылья заняты).
    @Published var messageBadge: MessageBadge?
    /// Рядом со значком — сколько прошло (шире правое крыло).
    @Published var messageElapsed = true
    /// Меняется при смене стадии встречи — остров коротко «подпрыгивает».
    @Published var bump = 0

    /// Реальный прямоугольник острова в координатах окна (сверху-вниз), его сообщает SwiftUI.
    /// Нужен только для hit-test курсора; на окно не влияет.
    var islandRectInWindow: CGRect = .zero

    // Без перелёта: раскрылся — и остановился, не «садится» обратно.
    static let openSpring = Animation.spring(response: 0.4, dampingFraction: 0.92)
    static let closeSpring = Animation.spring(response: 0.45, dampingFraction: 1.0)

    static let traceRect = ProcessInfo.processInfo.environment["ISLAND_TRACE_RECT"] != nil
    static let showNotch = ProcessInfo.processInfo.environment["ISLAND_SHOW_NOTCH"] != nil
    static let snapshotMode = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT_COMPACT"] != nil

    static func spring(_ opening: Bool) -> Animation { opening ? openSpring : closeSpring }

    var compactSize: CGSize {
        let wings: CGFloat
        if dictation != nil {
            wings = DictationWing.width * 2
        } else if meeting != nil || timer != nil {
            wings = MeetingWing.width * 2
        } else if playing {
            wings = (IslandWing.width + IslandWing.inset) * 2
        } else if messageBadge != nil {
            wings = MessageWing.width * 2
        } else {
            wings = 0
        }
        // Точка сообщения рядом с занятыми крыльями — своя полоска по краю, симметрично с обеих сторон,
        // чтобы не прилипать к времени встречи или эквалайзеру.
        let edge = messageBadge != nil && wingsBusy ? MessageWing.edge * 2 : 0
        return CGSize(width: notchSize.width + wings + edge, height: notchSize.height)
    }

    /// Крылья заняты чем-то, кроме сообщений.
    var wingsBusy: Bool { dictation != nil || timerInWings != nil || meeting != nil || playing }

    /// Таймер показываем, если нет встречи из календаря — или если он звонит.
    var timerInWings: TimerWing? {
        guard let timer else { return nil }
        return timer.alerting || meeting == nil ? timer : nil
    }

    func setExpanded(_ value: Bool) {
        guard value != expanded else { return }
        log(value ? "expand" : "compact")
        withAnimation(Self.spring(value)) {
            expanded = value
            if value { hovering = false }
        }
    }

    func setHovering(_ value: Bool) {
        guard value != hovering else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hovering = value }
    }
}

struct IslandRootView: View {
    @ObservedObject var state: IslandState
    @ObservedObject private var settings = AppSettings.shared

    private var topRadius: CGFloat { state.expanded ? 19 : 6 }
    private var bottomRadius: CGFloat { state.expanded ? 24 : 14 }

    var body: some View {
        ZStack(alignment: .top) {
            island
                .keyframeAnimator(initialValue: 1.0, trigger: state.bump) { content, scale in
                    content.scaleEffect(scale, anchor: .top)
                } keyframes: { _ in
                    SpringKeyframe(1.09, duration: 0.18, spring: .snappy)
                    SpringKeyframe(1.0, duration: 0.45, spring: .bouncy)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            // ISLAND_SHOW_NOTCH=1: красная рамка там, где физический вырез. Снимки окна его не видят,
            // а под ним прячется всё, что туда залезло.
            if IslandState.showNotch {
                Rectangle()
                    .fill(.red.opacity(0.35))
                    .frame(width: state.notchSize.width, height: state.notchSize.height)
                    .allowsHitTesting(false)
            }
        }
    }

    private var island: some View {
        ZStack(alignment: .top) {
            if state.expanded {
                IslandExpandedView()
                    .fixedSize()
                    .id(settings.lang)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.88, anchor: .top))
                                .animation(IslandState.openSpring.delay(0.04)),
                            removal: .opacity.animation(.easeOut(duration: 0.12))
                        )
                    )
            } else {
                HStack(spacing: 0) {
                    if let dictation = state.dictation {
                        DictationLeadingWing(activity: dictation)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if let timer = state.timerInWings {
                        TimerLeadingWing(wing: timer)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if let meeting = state.meeting {
                        MeetingLeadingWing(activity: meeting)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if !state.playing, let badge = state.messageBadge {
                        MessageLeadingWing(badge: badge)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else {
                        IslandLeadingView()
                    }
                    Color.clear.frame(width: state.notchSize.width, height: state.notchSize.height)
                    if let dictation = state.dictation {
                        DictationTrailingWing(activity: dictation)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if let timer = state.timerInWings {
                        TimerTrailingWing(wing: timer)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if let meeting = state.meeting {
                        MeetingTrailingWing(activity: meeting)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else if !state.playing, let badge = state.messageBadge {
                        MessageTrailingWing(badge: badge, elapsed: state.messageElapsed)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else {
                        IslandTrailingView()
                    }
                }
                // Наведение — чёлка чуть шире и ниже (а не масштаб всего острова: масштаб
                // потом «отыгрывал» назад уже на раскрытом острове, и тот заметно сжимался).
                .frame(width: state.compactSize.width + (state.hovering ? 10 : 0),
                       height: state.compactSize.height + (state.hovering ? 3 : 0))
                // Крылья заняты музыкой, встречей, таймером или диктовкой — сообщение точкой по краю,
                // в своей полоске (см. compactSize). Привязка к рамке острова, а не к крыльям.
                .overlay(alignment: .trailing) {
                    if let badge = state.messageBadge, state.wingsBusy {
                        MessageEdgeDot(badge: badge)
                            .transition(.opacity.combined(with: .scale(scale: 0.3)))
                    }
                }
                .transition(
                    .asymmetric(
                        insertion: .opacity.animation(.easeIn(duration: 0.2).delay(0.12)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))
                    )
                )
            }
        }
        .padding(.horizontal, topRadius)  // место под «ушки» сверху
        .environment(\.notchWidth, state.notchSize.width)
        .environment(\.notchHeight, state.notchSize.height)
        .background(.black)
        .clipShape(IslandShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius))
        .overlay {
            // Тонкая светлая обводка: остров читается и на тёмных обоях.
            IslandShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                .stroke(.white.opacity(state.expanded ? 0.09 : 0), lineWidth: 1)
        }
        .shadow(color: .black.opacity(state.expanded ? 0.55 : 0), radius: 14, y: 4)
        .background(
            GeometryReader { proxy in
                let rect = proxy.frame(in: .global)
                Color.clear
                    .onAppear { state.islandRectInWindow = rect }
                    .onChange(of: rect) { _, value in
                        state.islandRectInWindow = value
                        if IslandState.traceRect { log("rect \(Int(value.width))x\(Int(value.height))") }
                    }
            }
        )
        .environment(\.colorScheme, .dark)
    }
}

/// Хостинг SwiftUI: первый клик сразу уходит в кнопку, а не «на фокус».
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Владелец окна: ставит панель у выреза, следит за курсором и решает, открыт ли остров.
@MainActor
final class IslandWindowController {
    /// Окно с запасом под самый высокий контент и тень. Размер не меняется никогда.
    static let panelSize = CGSize(width: 680, height: 480)

    let panel = IslandPanel()
    let state = IslandState()
    private var hosting: IslandHostingView<IslandRootView>!
    private var cancellables: Set<AnyCancellable> = []
    private var monitors: [Any] = []
    private var pollTimer: Timer?
    private var peekTask: Task<Void, Never>?
    private var meetingTimer: Timer?
    private var meetingStage: MeetingActivity.Stage?
    /// Встречи, о начале которых уже объявили (id@start).
    private var announcedStarts = Set<String>()
    /// Встреча только что началась — контроллер показывает остров с баннером.
    var onMeetingStarted: ((AgendaEvent) -> Void)?
    private var closeTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?
    private(set) var screen: NSScreen?

    /// Пока true, остров не закрывается от ухода курсора (напоминание о встрече).
    var pinned = false {
        didSet { if !pinned { evaluatePointer() } }
    }

    init() {
        hosting = IslandHostingView(rootView: IslandRootView(state: state))
        hosting.frame = NSRect(origin: .zero, size: Self.panelSize)
        panel.contentView = hosting

        MediaService.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let playing = MediaService.shared.isPlaying && AppSettings.shared.mediaWings
                if playing != self.state.playing {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { self.state.playing = playing }
                }
            }
            .store(in: &cancellables)

        let meetingTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMeeting() }
        }
        meetingTimer.tolerance = 0.3
        RunLoop.main.add(meetingTimer, forMode: .common)
        self.meetingTimer = meetingTimer
        CalendarService.shared.$events
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshMeeting() }
            .store(in: &cancellables)

        // Сообщения: значок по краю. @Published шлёт новое значение до записи, поэтому значок
        // считаем из того, что пришло в подписку, а не из свойств.
        Publishers.CombineLatest3(MessageCenter.shared.$unread,
                                  AppSettings.shared.$messagesBadge,
                                  AppSettings.shared.$messagesElapsed)
            // DispatchQueue, а не RunLoop: пока открыто меню, RunLoop.main держит обновления.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] unread, mode, elapsed in
                guard let self else { return }
                let badge = MessageCenter.badge(from: unread, mode: mode)
                guard badge != self.state.messageBadge || elapsed != self.state.messageElapsed else { return }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                    self.state.messageBadge = badge
                    self.state.messageElapsed = elapsed
                }
            }
            .store(in: &cancellables)

        // Пока на острове личное сообщение — просим систему не показывать окно в записи и трансляции
        // экрана. Новые macOS могут это игнорировать, поэтому главная защита — MessagePrivacy.
        MessageCenter.shared.$latest
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasMessage in self?.panel.sharingType = hasMessage ? .none : .readOnly }
            .store(in: &cancellables)

        // Таймеры: крылья обновляются сразу после нажатия, а не на следующем тике.
        TimerService.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshTimer() }
            .store(in: &cancellables)
        AppSettings.shared.$timerWings
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshTimer() }
            .store(in: &cancellables)
        // Открыта форма — остров не закрывается от ухода курсора и принимает клавиатуру.
        TimerNav.shared.$screen
            .map { if case .composer = $0 { return true } else { return false } }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] composing in self?.setComposing(composing) }
            .store(in: &cancellables)

        DictationService.shared.$activity
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] activity in
                guard let self else { return }
                let started: Bool
                if case .recording = activity, !(self.state.dictation.map { if case .recording = $0 { true } else { false } } ?? false) {
                    started = true
                } else {
                    started = false
                }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { self.state.dictation = activity }
                if started, !self.state.expanded { self.state.bump += 1 }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.relayout() }
            .store(in: &cancellables)

        // Глобальный монитор движения мыши не требует Accessibility; локальный — когда
        // окно принимает события (курсор над островом).
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluatePointer() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.evaluatePointer() }
            return event
        }) { monitors.append(local) }
        // Клик мимо острова, пока открыта форма, — закрыть её (как Esc).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { monitors.append(m) }
        if IslandState.traceRect {
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown]
            if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.traceClick("global") }
            }) { monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] e in
                MainActor.assumeIsolated { self?.traceClick("local") }
                return e
            }) { monitors.append(m) }
        }
        // Страховка к мониторам: сверка позиции курсора. Часто — только пока остров раскрыт.
        schedulePoll(fast: false)
        state.$expanded
            .removeDuplicates()
            .sink { [weak self] expanded in self?.schedulePoll(fast: expanded) }
            .store(in: &cancellables)
    }

    func show(on screen: NSScreen) {
        self.screen = screen
        state.notchSize = Self.notchSize(of: screen)
        state.playing = MediaService.shared.isPlaying && AppSettings.shared.mediaWings
        placePanel()
        panel.orderFrontRegardless()
        log("island ready: notch \(Int(state.notchSize.width))x\(Int(state.notchSize.height))")
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        pollTimer?.invalidate()
        meetingTimer?.invalidate()
        panel.orderOut(nil)
    }

    private func relayout() {
        guard let screen = Self.preferredScreen() else { return }
        self.screen = screen
        state.notchSize = Self.notchSize(of: screen)
        placePanel()
    }

    private func placePanel() {
        guard let screen else { return }
        let size = Self.panelSize
        let frame = NSRect(
            x: (screen.frame.midX - size.width / 2).rounded(),
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
    }

    private func traceClick(_ kind: String) {
        log("click(\(kind)) mouse=\(NSEvent.mouseLocation) island=\(islandScreenRect) ignores=\(panel.ignoresMouseEvents)")
    }

    private func schedulePoll(fast: Bool) {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: fast ? 0.05 : 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluatePointer() }
        }
        timer.tolerance = fast ? 0.02 : 0.1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    // MARK: - Meeting

    /// Раз в секунду: какая встреча в крыльях и на какой она стадии.
    /// Перерисовка острова — только когда сменилась встреча или стадия; цифры тикают сами.
    private func refreshMeeting() {
        let now = Date()
        let activity = CalendarService.shared.meetingActivity(at: now)
        let stage = activity?.stage(at: now)

        if activity != state.meeting {
            log("meeting wings: \(activity.map { "«\($0.event.title)» \(String(describing: $0.stage(at: now)))" } ?? "нет")")
            withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) { state.meeting = activity }
        }
        if let activity, stage == .live || stage == .ending {
            announceStartIfNeeded(activity.event, now: now)
        }
        if stage != meetingStage {
            let previous = meetingStage
            meetingStage = stage
            // Подпрыгнуть при смене стадии (появилась, началась, осталось 5 мин), но не при исчезновении.
            if stage != nil, previous != stage, !state.expanded { state.bump += 1 }
        }
    }

    // MARK: - Timers

    private var timerAlertID: UUID?

    private func refreshTimer() {
        let wing = TimerService.shared.wing
        guard wing != state.timer else { return }
        let wasAlerting = state.timer?.alerting ?? false
        let appeared = state.timer == nil && wing != nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { state.timer = wing }
        if !state.expanded, appeared || (wing?.alerting == true && !wasAlerting) { state.bump += 1 }
    }

    /// Время вышло: звук уже играет (TimerService), остров подпрыгивает или показывается.
    func timerFinished(_ alert: TimerAlert) {
        guard timerAlertID != alert.id else { return }
        timerAlertID = alert.id
        if AppSettings.shared.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        if AppSettings.shared.timerPeek, !alert.nextStarted {
            peek(seconds: 5)
        } else {
            nudge()
        }
    }

    private var previousApp: NSRunningApplication?

    private func setComposing(_ composing: Bool) {
        pinned = composing
        panel.acceptsKeyboard = composing && ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT"] == nil
        if composing {
            previousApp = NSWorkspace.shared.frontmostApplication
            if !state.expanded { state.setExpanded(true) }
            // Снимки в фоне не должны забирать клавиатуру у того, кто сейчас печатает.
            if ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT"] == nil { panel.makeKey() }
        } else {
            // Вернуть клавиатуру окну, в котором работали до формы: панель перестаёт быть
            // ключевой, когда её на миг убирают с экрана, и ключ уходит активному приложению.
            if panel.isKeyWindow {
                panel.orderOut(nil)
                panel.orderFrontRegardless()
                if let app = previousApp, app != NSRunningApplication.current { app.activate() }
            }
            previousApp = nil
        }
    }

    private func clickedOutside() {
        guard TimerNav.shared.composing else { return }
        guard !islandScreenRect.insetBy(dx: -12, dy: -14).contains(NSEvent.mouseLocation) else { return }
        TimerNav.shared.show(.main)
    }

    /// Один раз на встречу, в первую минуту: не при запуске посреди встречи и не для той,
    /// которую человек только что сам начал кнопкой «Встреча».
    private func announceStartIfNeeded(_ event: AgendaEvent, now: Date) {
        let key = DismissedMeetings.key(event)
        guard !announcedStarts.contains(key) else { return }
        announcedStarts.insert(key)
        if announcedStarts.count > 200 { announcedStarts = [key] }
        let sinceStart = now.timeIntervalSince(event.start)
        guard sinceStart >= 0, sinceStart < 60 else { return }
        guard !LocalMeetings.shared.startedByUser(event) else { return }
        log("meeting started: «\(event.title)»")
        onMeetingStarted?(event)
    }

    // MARK: - Pointer

    /// Прямоугольник острова в экранных координатах.
    private var islandScreenRect: NSRect {
        let r = state.islandRectInWindow
        let f = panel.frame
        guard r.width > 1 else {
            let c = state.compactSize
            return NSRect(x: f.midX - c.width / 2, y: f.maxY - c.height, width: c.width, height: c.height)
        }
        return NSRect(x: f.minX + r.minX, y: f.maxY - r.maxY, width: r.width, height: r.height)
    }

    private func evaluatePointer() {
        // Снимки для README: остров не должен раскрываться от настоящего курсора.
        if IslandState.snapshotMode { return }
        let mouse = NSEvent.mouseLocation
        let rect = islandScreenRect
        // Свёрнутый остров ловим чуть шире: по краю экрана и на пару пунктов вокруг.
        // Раскрытый остров прощает промах: запас вокруг, чтобы быстрый жест к кнопке у края не закрывал его.
        let hitRect = state.expanded
            ? rect.insetBy(dx: -12, dy: -14)
            : rect.insetBy(dx: -6, dy: -4)
        let inside = hitRect.contains(mouse) || (mouse.y >= rect.maxY - 1 && mouse.x >= rect.minX && mouse.x <= rect.maxX)

        panel.ignoresMouseEvents = !inside

        if inside {
            // Навели на звонящий таймер — услышали, хватит звонить.
            if TimerSounds.shared.isRinging { TimerSounds.shared.stopRinging() }
            closeTask?.cancel(); closeTask = nil
            // Навели на показанный остров — дальше он живёт по обычным правилам наведения.
            // Но только если курсор на самом острове: раскрываясь, остров мог «задеть» курсор
            // запасом вокруг — тогда показ досчитывает свои секунды и сворачивается сам.
            if peekTask != nil, rect.contains(mouse) { peekTask?.cancel(); peekTask = nil }
            guard !state.expanded else { return }
            state.setHovering(true)
            if openTask == nil {
                openTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(AppSettings.shared.hoverDelay.seconds))
                    guard !Task.isCancelled, let self else { return }
                    self.openTask = nil
                    guard self.islandScreenRect.insetBy(dx: -6, dy: -4).contains(NSEvent.mouseLocation) else { return }
                    if AppSettings.shared.haptics {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    self.state.setExpanded(true)
                }
            }
        } else {
            openTask?.cancel(); openTask = nil
            state.setHovering(false)
            guard state.expanded, !pinned, peekTask == nil, closeTask == nil else { return }
            log("pointer out: mouse=\(mouse) rect=\(rect) local=\(state.islandRectInWindow)")
            closeTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self else { return }
                self.closeTask = nil
                guard !self.pinned else { return }
                self.state.setExpanded(false)
                self.panel.ignoresMouseEvents = true
            }
        }
    }

    /// Напоминание «отсчётом»: остров коротко подпрыгивает, трекпад даёт лёгкий отклик.
    func nudge() {
        guard !state.expanded else { return }
        state.bump += 1
        if AppSettings.shared.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    /// Показать остров на пару секунд и свернуть сам. Курсор над островом — остаётся открытым.
    func peek(seconds: Double) {
        guard !state.expanded else { return }
        state.setExpanded(true)
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.peekTask = nil
            self.setExpanded(false)
        }
    }

    /// Открыть/закрыть программно (напоминание). Закрытие не сработает, пока курсор над островом.
    func setExpanded(_ expanded: Bool) {
        if expanded {
            state.setExpanded(true)
        } else if !islandScreenRect.insetBy(dx: -12, dy: -14).contains(NSEvent.mouseLocation) {
            state.setExpanded(false)
            panel.ignoresMouseEvents = true
        }
    }

    // MARK: - Screen

    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Размер физического выреза, по «вспомогательным» областям меню-бара.
    static func notchSize(of screen: NSScreen) -> CGSize {
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        guard let left = screen.auxiliaryTopLeftArea?.width,
              let right = screen.auxiliaryTopRightArea?.width,
              screen.safeAreaInsets.top > 0
        else {
            // Экран без выреза: маленькая «таблетка» по высоте меню-бара.
            return CGSize(width: 190, height: max(24, menuBar))
        }
        return CGSize(width: screen.frame.width - left - right, height: screen.safeAreaInsets.top)
    }
}
