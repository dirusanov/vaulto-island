import AppKit
import CoreAudio
import Foundation

// Сообщения из мессенджеров в острове — общий слой для всех источников.
//
// Источник (Mattermost, потом Slack, Telegram…) только подключается к своему сервису и отдаёт
// сюда `ChatMessage`: «пришло», «прочитано», «удалено». Всё остальное общее и живёт здесь:
// баннер в раскрытом острове, счётчик непрочитанных, когда раскрывать остров и когда молчать.
//
// Новый мессенджер = case в `MessageSource` + класс, реализующий `MessengerProvider`,
// + регистрация в `MessageCenter.registerAll()` и секция в настройках «Сообщения».

/// Откуда сообщение.
enum MessageSource: String, CaseIterable {
    case mattermost

    var name: String {
        switch self {
        case .mattermost: return "Mattermost"
        }
    }

    /// Bundle id десктоп-приложения: его иконка в баннере, а пока оно на переднем плане — молчим.
    var appBundleID: String {
        switch self {
        case .mattermost: return "Mattermost.Desktop"
        }
    }

    /// Иконка установленного приложения мессенджера — чужие логотипы в репозиторий не кладём.
    @MainActor var appIcon: NSImage? {
        if let cached = Self.icons[self] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons[self] = icon
        return icon
    }

    @MainActor private static var icons: [MessageSource: NSImage] = [:]
}

struct ChatMessage: Identifiable, Equatable {
    /// Кому адресовано: от этого зависит цвет значка и показывать ли баннер.
    enum Kind: String {
        /// Личная переписка.
        case direct
        /// @упоминание в канале или группе.
        case mention
        /// Групповой чат без упоминания.
        case group
        /// Обычное сообщение в канале — только синий значок, без баннера и раскрытия.
        case channel

        /// Лично вам — красный значок.
        var urgent: Bool { self == .direct || self == .mention }
        /// Баннер и раскрытие острова.
        var announced: Bool { self != .channel }
    }

    let source: MessageSource
    /// Id сообщения в мессенджере.
    let postID: String
    /// Переписка (канал, чат): прочитали её — баннер и значок уходят.
    let conversationID: String
    var sender: String
    /// Название канала или группы; nil — личная переписка.
    let channel: String?
    let text: String
    let kind: Kind
    let date: Date
    var avatar: NSImage?

    var id: String { source.rawValue + ":" + postID }
    var mention: Bool { kind == .mention }

    static func == (lhs: ChatMessage, rhs: ChatMessage) -> Bool {
        lhs.id == rhs.id && lhs.sender == rhs.sender && (lhs.avatar == nil) == (rhs.avatar == nil)
    }
}

/// Значок у выреза: красный — лично вам, синий — остальное.
struct MessageBadge: Equatable {
    /// Чья иконка в крыле: мессенджер самого старого непрочитанного этого цвета.
    let source: MessageSource
    let urgent: Bool
    let count: Int
    /// Самое старое непрочитанное этого цвета — «сколько ждёт ответа».
    let since: Date
}

/// То, что общий слой просит у мессенджера.
@MainActor
protocol MessengerProvider: AnyObject {
    var source: MessageSource { get }
    /// Статус «Не беспокоить» в самом мессенджере — тогда остров не раскрывается.
    var doNotDisturb: Bool { get }
    /// Применить настройки: подключиться, переподключиться или отключиться.
    func restart()
    /// Открыть сообщение в приложении мессенджера или в браузере.
    func open(_ message: ChatMessage)
    /// Открыть сам мессенджер (приложение, иначе веб-версию).
    func openApp()
}

@MainActor
final class MessageCenter: ObservableObject {
    static let shared = MessageCenter()

    /// Непрочитанное в одной переписке.
    struct Unread: Equatable {
        var urgent = 0
        var other = 0
        /// Сколько из них с баннером (всё, кроме обычных сообщений в канале).
        var announced = 0
        var firstUrgent: Date?
        var firstOther: Date?
    }

    /// Последнее сообщение — баннер в раскрытом острове.
    @Published private(set) var latest: ChatMessage?
    /// «источник:переписка» → непрочитанное. Только с момента подключения: старые непрочитанные
    /// мессенджер не пересылает.
    @Published private(set) var unread: [String: Unread] = [:]

    /// Последнее непрочитанное сообщение каждой переписки, новые сверху — список в раскрытом острове.
    /// Только в памяти: не больше `recentLimit` переписок, текст уже обрезан источником.
    @Published private(set) var recent: [ChatMessage] = []
    static let recentLimit = 10

    /// Пришло новое с баннером — контроллер острова решает: раскрыть или подпрыгнуть.
    var onMessage: ((ChatMessage) -> Void)?

    private var providers: [MessageSource: MessengerProvider] = [:]
    private var clearTask: Task<Void, Never>?

    /// Сколько ещё сообщений с баннером, кроме того, что в баннере.
    var unreadBesidesLatest: Int {
        let announced = unread.values.reduce(0) { $0 + $1.announced }
        return max(0, announced - (latest == nil ? 0 : 1))
    }

    /// Значок у выреза по настройке: красный важнее синего.
    func badge(_ mode: AppSettings.MessageBadgeMode) -> MessageBadge? {
        Self.badge(from: unread, mode: mode)
    }

    static func badge(from unread: [String: Unread], mode: AppSettings.MessageBadgeMode) -> MessageBadge? {
        guard mode != .off else { return nil }
        func source(of key: String) -> MessageSource {
            MessageSource(rawValue: String(key.prefix { $0 != ":" })) ?? .mattermost
        }
        let urgent = unread.values.reduce(0) { $0 + $1.urgent }
        if urgent > 0, let oldest = unread.filter({ $0.value.firstUrgent != nil })
            .min(by: { $0.value.firstUrgent! < $1.value.firstUrgent! }) {
            return MessageBadge(source: source(of: oldest.key), urgent: true, count: urgent, since: oldest.value.firstUrgent!)
        }
        guard mode == .all else { return nil }
        let other = unread.values.reduce(0) { $0 + $1.other }
        guard other > 0, let oldest = unread.filter({ $0.value.firstOther != nil })
            .min(by: { $0.value.firstOther! < $1.value.firstOther! }) else { return nil }
        return MessageBadge(source: source(of: oldest.key), urgent: false, count: other, since: oldest.value.firstOther!)
    }

    func registerAll() {
        register(MattermostService.shared)
    }

    func register(_ provider: MessengerProvider) {
        providers[provider.source] = provider
    }

    func startAll() {
        providers.values.forEach { $0.restart() }
    }

    func provider(for source: MessageSource) -> MessengerProvider? { providers[source] }

    // MARK: - From providers

    func deliver(_ message: ChatMessage) {
        var entry = unread[key(message.source, message.conversationID)] ?? Unread()
        if message.kind.urgent {
            entry.urgent += 1
            if entry.firstUrgent == nil { entry.firstUrgent = message.date }
        } else {
            entry.other += 1
            if entry.firstOther == nil { entry.firstOther = message.date }
        }
        if message.kind.announced { entry.announced += 1 }
        unread[key(message.source, message.conversationID)] = entry
        recent.removeAll { $0.source == message.source && $0.conversationID == message.conversationID }
        recent.insert(message, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
        log("messages: \(message.source.rawValue) \(message.kind.rawValue), unread \(unread.count) conversations")

        guard message.kind.announced else { return }
        latest = message
        onMessage?(message)
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            // Баннер держится, пока переписку не прочитали (в любом клиенте), но не дольше 30 мин:
            // вернулся к компьютеру — видно, кто писал. Значок остаётся до прочтения.
            try? await Task.sleep(for: .seconds(30 * 60))
            guard !Task.isCancelled else { return }
            self?.latest = nil
        }
    }

    /// Догрузились имя или аватар отправителя.
    func update(_ message: ChatMessage) {
        if latest?.id == message.id { latest = message }
        if let index = recent.firstIndex(where: { $0.id == message.id }) { recent[index] = message }
    }

    func markRead(_ source: MessageSource, conversation: String) {
        guard unread[key(source, conversation)] != nil || latest?.conversationID == conversation else { return }
        unread[key(source, conversation)] = nil
        recent.removeAll { $0.source == source && $0.conversationID == conversation }
        log("messages: \(source.rawValue) conversation read, unread \(unread.count) conversations")
        if latest?.source == source, latest?.conversationID == conversation { dismiss() }
    }

    func removed(_ source: MessageSource, postID: String) {
        recent.removeAll { $0.source == source && $0.postID == postID }
        guard let latest, latest.source == source, latest.postID == postID else { return }
        let k = key(source, latest.conversationID)
        if var entry = unread[k] {
            if latest.kind.urgent { entry.urgent = max(0, entry.urgent - 1) } else { entry.other = max(0, entry.other - 1) }
            entry.announced = max(0, entry.announced - 1)
            if entry.urgent == 0 { entry.firstUrgent = nil }
            if entry.other == 0 { entry.firstOther = nil }
            unread[k] = entry.urgent + entry.other == 0 ? nil : entry
        }
        dismiss()
    }

    /// Источник отключился или вышел из аккаунта — его сообщения больше не показываем.
    func clear(_ source: MessageSource) {
        unread = unread.filter { !$0.key.hasPrefix(source.rawValue + ":") }
        recent.removeAll { $0.source == source }
        if latest?.source == source { dismiss() }
    }

    // MARK: - From the UI

    func open(_ message: ChatMessage) {
        provider(for: message.source)?.open(message)
        markRead(message.source, conversation: message.conversationID)
    }

    /// Открыть мессенджер из полоски непрочитанного.
    func openApp(_ source: MessageSource) {
        provider(for: source)?.openApp()
    }

    /// Крестик на полоске: убрать значок до новых сообщений. В мессенджере ничего не отмечается.
    func clearAll() {
        log("messages: badge cleared by user")
        unread = [:]
        recent = []
        dismiss()
    }

    /// Строки списка: последние переписки, кроме той, что уже в баннере.
    func previews(excluding banner: ChatMessage?, limit: Int) -> [ChatMessage] {
        Array(recent.filter { $0.id != banner?.id && !($0.source == banner?.source && $0.conversationID == banner?.conversationID) }
            .sorted { $0.date > $1.date }
            .prefix(limit))
    }

    /// Сколько непрочитанных переписок не поместилось в список.
    func moreConversations(shown: Int, banner: ChatMessage?) -> Int {
        max(0, unread.count - shown - (banner == nil ? 0 : 1))
    }

    /// Непрочитанное одной переписки (для сверки с сервером).
    func entry(_ source: MessageSource, conversation: String) -> Unread? {
        unread[key(source, conversation)]
    }

    /// Непрочитанные переписки источника — чтобы после переподключения сверить их с сервером.
    func conversations(of source: MessageSource) -> [String] {
        unread.keys.filter { $0.hasPrefix(source.rawValue + ":") }.map { String($0.dropFirst(source.rawValue.count + 1)) }
    }

    func dismiss() {
        if latest != nil { log("messages: banner dismissed") }
        clearTask?.cancel()
        clearTask = nil
        latest = nil
    }

    /// Остров должен молчать: человек сейчас в этом мессенджере или включил в нём «Не беспокоить».
    func shouldStayQuiet(for message: ChatMessage) -> Bool {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == message.source.appBundleID { return true }
        return provider(for: message.source)?.doNotDisturb ?? false
    }

    private func key(_ source: MessageSource, _ conversation: String) -> String {
        source.rawValue + ":" + conversation
    }

    // MARK: - Demo

    /// `ISLAND_DEMO_MESSAGES=<сек>`: выдуманное сообщение через столько секунд (по умолчанию 2) —
    /// для снимков и проверки раскрытия. `ISLAND_DEMO_MESSAGES_TEXT` — свой текст,
    /// `ISLAND_DEMO_MESSAGES_KIND=direct|mention|group|channel`, `ISLAND_DEMO_MESSAGES_AGO=<мин>`.
    func loadDemo(after delay: Double = 2) {
        let env = ProcessInfo.processInfo.environment
        let kind = env["ISLAND_DEMO_MESSAGES_KIND"].flatMap(ChatMessage.Kind.init) ?? .direct
        let ago = Double(env["ISLAND_DEMO_MESSAGES_AGO"] ?? "") ?? 0
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            let earlier = Date().addingTimeInterval(-ago * 60)
            // Ещё две переписки в каналах — чтобы было видно список непрочитанного.
            for (n, (channel, sender, text, minutes)) in [
                (L("Разработка", "Engineering"), L("Борис", "Bob"), L("Глянь PR до релиза, там миграция", "Can you look at the PR before release? There's a migration"), 26.0),
                (L("Общий", "General"), L("Мария", "Mary"), L("Кто сегодня на обед в 13:00?", "Lunch at 1 pm, anyone?"), 4.0),
            ].enumerated() {
                deliver(ChatMessage(source: .mattermost, postID: "demo-c\(n)", conversationID: "demo-c\(n)",
                                    sender: sender, channel: channel, text: text, kind: .channel,
                                    date: Date().addingTimeInterval(-minutes * 60), avatar: nil))
            }
            deliver(ChatMessage(
                source: .mattermost, postID: "demo", conversationID: "demo",
                sender: L("Анна Смирнова", "Anna Smith"), channel: kind == .direct ? nil : L("Дизайн", "Design"),
                text: env["ISLAND_DEMO_MESSAGES_TEXT"]
                    ?? L("Глянешь макет до созвона? Скинула ссылку в тред", "Can you check the mockup before the call? Link is in the thread"),
                kind: kind, date: earlier, avatar: nil
            ))
        }
    }
}

// MARK: - Privacy

/// Когда чужие глаза могут увидеть экран — сообщения не раскрываем и текст в баннере прячем.
///
/// - экран заблокирован или идёт заставка (остров висит поверх неё: уровень `.screenSaver`);
/// - микрофон занят — скорее всего звонок, а с ним часто и показ экрана (явного API «экран
///   сейчас транслируют» у macOS нет, поэтому ориентируемся на микрофон);
/// - приложение на переднем плане развёрнуто на весь экран — презентация, видео, показ экрана.
@MainActor
final class MessagePrivacy {
    static let shared = MessagePrivacy()

    private(set) var screenLocked = false
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        let pairs: [(String, Bool)] = [
            ("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false),
            ("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false),
        ]
        for (name, locked) in pairs {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MessagePrivacy.shared.screenLocked = locked }
            })
        }
    }

    /// Прятать текст и не раскрывать остров сам.
    var shouldHideContent: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ISLAND_FORCE_PRIVATE"] != nil { return true }
        #endif
        return screenLocked || userAway || displayMirrored || microphoneInUse || frontmostIsFullScreen
    }

    /// 5 минут без мыши и клавиатуры — человек отошёл, а остров могут открыть за него.
    var userAway: Bool {
        guard let anyInput = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > 5 * 60
    }

    /// Экран дублируется (проектор, AirPlay-повтор) — его видят другие.
    var displayMirrored: Bool {
        NSScreen.screens.contains { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsInMirrorSet(id) != 0
        }
    }

    /// Кто-то пишет с микрофона по умолчанию (звонок, запись).
    var microphoneInUse: Bool {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    /// Окно приложения на переднем плане закрывает весь экран. Размеры окон доступны без
    /// разрешения на запись экрана (названия окон не читаем).
    var frontmostIsFullScreen: Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map(\.frame.size)
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { return false }
            return screens.contains { width >= $0.width && height >= $0.height }
        }
    }
}
