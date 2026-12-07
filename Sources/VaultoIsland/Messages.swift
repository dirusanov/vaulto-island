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
    let source: MessageSource
    /// Id сообщения в мессенджере.
    let postID: String
    /// Переписка (канал, чат): прочитали её — баннер уходит.
    let conversationID: String
    var sender: String
    /// Название канала или группы; nil — личная переписка.
    let channel: String?
    let text: String
    /// Упоминание в канале (а не личное сообщение).
    let mention: Bool
    let date: Date
    var avatar: NSImage?

    var id: String { source.rawValue + ":" + postID }

    static func == (lhs: ChatMessage, rhs: ChatMessage) -> Bool {
        lhs.id == rhs.id && lhs.sender == rhs.sender && (lhs.avatar == nil) == (rhs.avatar == nil)
    }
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
}

@MainActor
final class MessageCenter: ObservableObject {
    static let shared = MessageCenter()

    /// Последнее сообщение — баннер в раскрытом острове.
    @Published private(set) var latest: ChatMessage?
    /// Непрочитанные адресованные сообщения: «источник:переписка» → сколько.
    @Published private(set) var unread: [String: Int] = [:]

    /// Пришло новое — контроллер острова решает: раскрыть или подпрыгнуть.
    var onMessage: ((ChatMessage) -> Void)?

    private var providers: [MessageSource: MessengerProvider] = [:]
    private var clearTask: Task<Void, Never>?

    var unreadTotal: Int { unread.values.reduce(0, +) }
    /// Сколько ещё непрочитанных, кроме того, что в баннере.
    var unreadBesidesLatest: Int { max(0, unreadTotal - (latest == nil ? 0 : 1)) }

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
        unread[key(message.source, message.conversationID), default: 0] += 1
        log("messages: \(message.source.rawValue) \(message.channel == nil ? "direct" : message.mention ? "mention" : "group"), unread \(unreadTotal)")
        latest = message
        onMessage?(message)
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            // Баннер держится, пока переписку не прочитали (в любом клиенте), но не дольше 30 мин:
            // вернулся к компьютеру — видно, кто писал.
            try? await Task.sleep(for: .seconds(30 * 60))
            guard !Task.isCancelled else { return }
            self?.latest = nil
        }
    }

    /// Догрузились имя или аватар отправителя.
    func update(_ message: ChatMessage) {
        if latest?.id == message.id { latest = message }
    }

    func markRead(_ source: MessageSource, conversation: String) {
        guard unread[key(source, conversation)] != nil || latest?.conversationID == conversation else { return }
        unread[key(source, conversation)] = nil
        log("messages: \(source.rawValue) conversation read, unread \(unreadTotal)")
        if latest?.source == source, latest?.conversationID == conversation { dismiss() }
    }

    func removed(_ source: MessageSource, postID: String) {
        guard let latest, latest.source == source, latest.postID == postID else { return }
        if let count = unread[key(source, latest.conversationID)], count > 1 {
            unread[key(source, latest.conversationID)] = count - 1
        } else {
            unread[key(source, latest.conversationID)] = nil
        }
        dismiss()
    }

    /// Источник отключился или вышел из аккаунта — его сообщения больше не показываем.
    func clear(_ source: MessageSource) {
        unread = unread.filter { !$0.key.hasPrefix(source.rawValue + ":") }
        if latest?.source == source { dismiss() }
    }

    // MARK: - From the UI

    func open(_ message: ChatMessage) {
        provider(for: message.source)?.open(message)
        markRead(message.source, conversation: message.conversationID)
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
    /// для снимков и проверки раскрытия. `ISLAND_DEMO_MESSAGES_TEXT` — свой текст.
    func loadDemo(after delay: Double = 2) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            unread["mattermost:demo-2"] = 2
            deliver(ChatMessage(
                source: .mattermost, postID: "demo", conversationID: "demo",
                sender: L("Анна Смирнова", "Anna Smith"), channel: nil,
                text: ProcessInfo.processInfo.environment["ISLAND_DEMO_MESSAGES_TEXT"]
                    ?? L("Глянешь макет до созвона? Скинула ссылку в тред", "Can you check the mockup before the call? Link is in the thread"),
                mention: false, date: Date(), avatar: nil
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
        return screenLocked || microphoneInUse || frontmostIsFullScreen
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
