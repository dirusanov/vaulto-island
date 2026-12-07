import AppKit
import Foundation
import Security

// Mattermost — источник для общего слоя сообщений (Messages.swift).
//
// Остров держит WebSocket к серверу пользователя (`/api/v4/websocket`) с токеном сессии
// (вход по паролю) или Personal Access Token
// и слушает событие `posted`. Показываем только то, что адресовано человеку: каналы D/G
// и посты, где он в `mentions`. Свои сообщения и системные посты пропускаем.
// Прочитал канал в любом клиенте (`channel_viewed`) — баннер этого канала уходит.
//
// Приватность: соединение только с сервером, который указал человек; токен — в Связке ключей;
// в лог не пишем ни токен, ни текст сообщений.

@MainActor
final class MattermostService: ObservableObject, MessengerProvider {
    static let shared = MattermostService()
    let source = MessageSource.mattermost

    enum Status: Equatable {
        case off
        case connecting
        case connected(username: String)
        case failed(String)
    }

    @Published private(set) var status: Status = .off
    /// В Связке ключей есть сессия или токен. Пропадает, когда сервер их отверг.
    @Published private(set) var signedIn = MattermostToken.load() != nil
    /// Адрес сервера для подписи в настройках: «mm.company.ru».
    var serverHost: String { Self.normalize(AppSettings.shared.mattermostServer)?.host ?? "" }

    /// Статус «Не беспокоить» в самом Mattermost.
    private(set) var doNotDisturb = false

    private var me: (id: String, username: String)?
    private var server: URL?
    private var token: String?
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var users: [String: (name: String, avatar: NSImage?)] = [:]
    private var wakeObserver: NSObjectProtocol?
    private let session = MattermostService.makeSession(waitsForConnectivity: true)

    /// Без кэша и cookies на диске, без перенаправлений (иначе сессия могла бы уйти на чужой адрес),
    /// с понятным User-Agent — в Mattermost «Active Sessions» видно, что это Vaulto Island.
    nonisolated static func makeSession(waitsForConnectivity: Bool) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = waitsForConnectivity
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        config.httpAdditionalHeaders = ["User-Agent": "VaultoIsland/\(version) (Macintosh; Mac OS X)"]
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    // MARK: - Lifecycle

    /// Запустить или перезапустить по текущим настройкам.
    func restart() {
        stop()
        let settings = AppSettings.shared
        signedIn = MattermostToken.load() != nil
        // Не настроено — просто молчим, без тревожных надписей.
        guard settings.mattermostEnabled,
              let server = Self.normalize(settings.mattermostServer),
              let token = MattermostToken.load(), !token.isEmpty else { return }
        self.server = server
        self.token = token
        status = .connecting
        loop = Task { [weak self] in await self?.run() }
        if wakeObserver == nil {
            // После сна сокет мёртв, а ping заметит это только через полминуты.
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    let service = MattermostService.shared
                    if service.loop != nil { service.socket?.cancel(with: .goingAway, reason: nil) }
                }
            }
        }
    }

    /// Сохранить новую сессию или токен и подключиться.
    func signIn(server: URL, secret: String) {
        MattermostToken.save(secret)
        AppSettings.shared.mattermostServer = server.absoluteString
        AppSettings.shared.mattermostEnabled = true
        restart()
    }

    func signOut() {
        if let server, let token, let url = URL(string: server.absoluteString + "/api/v4/users/logout") {
            // Сессию из входа по паролю закрываем и на сервере; токен так не отзывается — и не надо.
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            session.dataTask(with: request).resume()
        }
        MattermostToken.delete()
        stop()
        token = nil
        me = nil
        users = [:]
        signedIn = false
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        status = .off
        MessageCenter.shared.clear(.mattermost)
    }

    /// Открыть сообщение в приложении Mattermost (если установлено) или в браузере.
    func open(_ message: ChatMessage) {
        // Id приходит с сервера — в ссылку пускаем только буквы и цифры (у Mattermost их 26).
        guard let server, !message.postID.isEmpty,
              message.postID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return }
        let path = server.path + "/_redirect/pl/" + message.postID
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.appBundleID) != nil,
           let host = server.host,
           let deep = URL(string: "mattermost://" + host + (server.port.map { ":\($0)" } ?? "") + path) {
            NSWorkspace.shared.open(deep)
        } else if let web = URL(string: path, relativeTo: server) {
            NSWorkspace.shared.open(web)
        }
    }

    // MARK: - Connection

    private func run() async {
        var backoff: Double = 2
        while !Task.isCancelled {
            do {
                try await connectOnce()
                backoff = 2
            } catch MattermostError.unauthorized {
                // Сессия истекла или отозвана: убираем её, настройки снова покажут вход.
                log("mattermost: unauthorized, signed out")
                MattermostToken.delete()
                signedIn = false
                status = .failed(L("Сессия истекла — войдите снова", "Session expired — sign in again"))
                return
            } catch {
                if Task.isCancelled { return }
                status = .failed(Self.describe(error))
                log("mattermost: \(error.localizedDescription); retry in \(Int(backoff)) s")
            }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(backoff * 2, 60)
            if !Task.isCancelled { status = .connecting }
        }
    }

    private func connectOnce() async throws {
        let meJSON = try await api("/api/v4/users/me")
        guard let id = meJSON["id"] as? String, let username = meJSON["username"] as? String else {
            throw MattermostError.badResponse
        }
        me = (id, username)
        if let statusJSON = try? await api("/api/v4/users/me/status") {
            doNotDisturb = statusJSON["status"] as? String == "dnd"
        }

        guard let server, var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else {
            throw MattermostError.badResponse
        }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        parts.path += "/api/v4/websocket"
        guard let wsURL = parts.url else { throw MattermostError.badResponse }
        var request = URLRequest(url: wsURL)
        request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        self.socket = socket
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }

        let pinger = Task { [weak socket] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let socket, !Task.isCancelled else { return }
                socket.sendPing { error in
                    if error != nil { socket.cancel(with: .goingAway, reason: nil) }
                }
            }
        }
        defer { pinger.cancel() }

        var announced = false
        while !Task.isCancelled {
            let frame = try await socket.receive()
            if !announced {
                // Первый кадр (`hello`) — сервер принял токен.
                announced = true
                status = .connected(username: username)
                log("mattermost: connected")
            }
            let text: String
            switch frame {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            @unknown default: continue
            }
            guard let data = text.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            await handle(event)
        }
    }

    private func api(_ path: String) async throws -> [String: Any] {
        guard let server, let url = URL(string: server.absoluteString + path) else { throw MattermostError.badResponse }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw MattermostError.unauthorized }
        guard (200..<300).contains(code) else { throw MattermostError.http(code) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MattermostError.badResponse
        }
        return json
    }

    // MARK: - Events

    private func handle(_ event: [String: Any]) async {
        let name = event["event"] as? String ?? ""
        let data = event["data"] as? [String: Any] ?? [:]
        switch name {
        case "posted":
            await posted(data)
        case "channel_viewed":
            if let channel = data["channel_id"] as? String { markRead(channel) }
        case "multiple_channels_viewed":
            if let times = data["channel_times"] as? [String: Any] { times.keys.forEach(markRead) }
        case "post_deleted":
            if let postString = data["post"] as? String,
               let post = try? JSONSerialization.jsonObject(with: Data(postString.utf8)) as? [String: Any],
               let id = post["id"] as? String {
                MessageCenter.shared.removed(.mattermost, postID: id)
            }
        case "status_change":
            if data["user_id"] as? String == me?.id { doNotDisturb = data["status"] as? String == "dnd" }
        default:
            break
        }
    }

    private func posted(_ data: [String: Any]) async {
        guard let me,
              let postString = data["post"] as? String,
              let post = try? JSONSerialization.jsonObject(with: Data(postString.utf8)) as? [String: Any],
              let postID = post["id"] as? String,
              let channelID = post["channel_id"] as? String,
              let senderID = post["user_id"] as? String else { return }

        // Ответил сам (с телефона, из браузера) — значит, канал прочитан.
        if senderID == me.id { markRead(channelID); return }
        // Системные посты: «вошёл в канал», «сменил заголовок»…
        if let type = post["type"] as? String, !type.isEmpty { return }

        let channelType = data["channel_type"] as? String ?? ""
        let mentions: [String] = (data["mentions"] as? String)
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] } ?? []
        let direct = channelType == "D"
        let group = channelType == "G"
        let mentioned = mentions.contains(me.id)
        guard direct || group || mentioned else { return }

        let props = post["props"] as? [String: Any] ?? [:]
        var sender = (props["override_username"] as? String)
            ?? (data["sender_name"] as? String).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
            ?? ""
        var avatar: NSImage?
        if let known = users[senderID] {
            sender = known.name
            avatar = known.avatar
        }

        let fileCount = (post["file_ids"] as? [Any])?.count ?? 0
        var text = Self.plain(post["message"] as? String ?? "")
        if text.isEmpty, fileCount > 0 { text = L("📎 Файл", "📎 File") }

        let message = ChatMessage(
            source: .mattermost,
            postID: postID,
            conversationID: channelID,
            sender: sender.isEmpty ? L("Сообщение", "Message") : sender,
            channel: direct ? nil : (data["channel_display_name"] as? String),
            text: text,
            mention: mentioned && !direct,
            date: Date(),
            avatar: avatar
        )
        log("mattermost: new \(direct ? "direct" : group ? "group" : "mention") message")
        MessageCenter.shared.deliver(message)

        if users[senderID] == nil { await loadUser(senderID, for: message) }
    }

    /// Имя и аватар отправителя — один раз на человека, потом из кэша.
    private func loadUser(_ id: String, for message: ChatMessage) async {
        guard let json = try? await api("/api/v4/users/\(id)") else { return }
        let first = json["first_name"] as? String ?? ""
        let last = json["last_name"] as? String ?? ""
        let full = "\(first) \(last)".trimmingCharacters(in: .whitespaces)
        let name = full.isEmpty ? (json["username"] as? String ?? "") : full
        var image: NSImage?
        if let server, let url = URL(string: server.absoluteString + "/api/v4/users/\(id)/image") {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
            if let (data, response) = try? await session.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                image = NSImage(data: data)
            }
        }
        users[id] = (name.isEmpty ? (users[id]?.name ?? "") : name, image)
        var updated = message
        if !name.isEmpty { updated.sender = name }
        updated.avatar = image
        MessageCenter.shared.update(updated)
    }

    private func markRead(_ channelID: String) {
        MessageCenter.shared.markRead(.mattermost, conversation: channelID)
    }

    // MARK: - Login (когда Personal Access Tokens выключены на сервере)

    enum LoginResult {
        case token(String)
        case needsCode
        case failed(String)
    }

    /// Вход логином и паролем: сервер отдаёт токен сессии в заголовке `Token`.
    /// Пароль никуда не сохраняется — только полученная сессия, в Связку ключей.
    static func login(server: URL, login: String, password: String, code: String) async -> LoginResult {
        guard let url = URL(string: server.absoluteString + "/api/v4/users/login") else {
            return .failed(L("Неверный адрес сервера", "Invalid server address"))
        }
        var body: [String: Any] = ["login_id": login, "password": password]
        if !code.isEmpty { body["token"] = code }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await makeSession(waitsForConnectivity: false).data(for: request)
            let http = response as? HTTPURLResponse
            if let http, (200..<300).contains(http.statusCode),
               let token = http.value(forHTTPHeaderField: "Token"), !token.isEmpty {
                return .token(token)
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let errorID = json["id"] as? String ?? ""
            log("mattermost login: HTTP \(http?.statusCode ?? 0) \(errorID)")
            if errorID.contains("mfa") {
                return code.isEmpty ? .needsCode : .failed(L("Код не подошёл", "Wrong code"))
            }
            if errorID.contains("sso") || errorID.contains("auth_service") {
                return .failed(L("Аккаунт входит через SSO — пароль не подойдёт", "This account signs in with SSO — a password won't work"))
            }
            if let code = http?.statusCode, (300..<400).contains(code) {
                return .failed(describe(MattermostError.http(code)))
            }
            if http?.statusCode == 401 {
                return .failed(L("Неверный логин или пароль", "Wrong login or password"))
            }
            return .failed((json["message"] as? String) ?? L("Сервер ответил \(http?.statusCode ?? 0)", "Server returned \(http?.statusCode ?? 0)"))
        } catch {
            return .failed(describe(error))
        }
    }

    // MARK: - Helpers

    /// «mm.company.ru» → «https://mm.company.ru»; без хвостового слэша.
    /// Только https: по http пароль и сессия шли бы открытым текстом. Исключение — этот же Mac
    /// (localhost), там трафик не выходит в сеть.
    static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http": return ["localhost", "127.0.0.1", "::1"].contains(host) ? url : nil
        default: return nil
        }
    }

    /// Markdown Mattermost → одна строка: без звёздочек, ссылок и переносов.
    static func plain(_ markdown: String) -> String {
        var s = markdown
        // [текст](ссылка) → текст
        s = s.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"```[\s\S]*?```"#, with: "‹code›", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_~`>#]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case MattermostError.http(let code) where (300..<400).contains(code):
            return L("Сервер перенаправляет на другой адрес — укажите точный адрес Mattermost",
                     "The server redirects elsewhere — enter the exact Mattermost address")
        case MattermostError.http(let code):
            return L("Сервер ответил \(code)", "Server returned \(code)")
        case MattermostError.badResponse:
            return L("Это не похоже на сервер Mattermost", "This doesn't look like a Mattermost server")
        default:
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain {
                switch ns.code {
                case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                    return L("Сервер не найден", "Server not found")
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                    return L("Нет сети — переподключусь", "Offline — will reconnect")
                case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                    return L("Нужен адрес https://", "An https:// address is required")
                default: break
                }
            }
            return L("Нет соединения — переподключусь", "Disconnected — will reconnect")
        }
    }

    // MARK: - Demo

    #if DEBUG
    /// Только в отладочной сборке (пароль в переменной окружения виден другим процессам).
    /// `ISLAND_MATTERMOST_LOGIN="<сервер>|<логин>|<пароль>"`: тот же вход, что в настройках, без окна —
    /// для проверки с тестовым сервером.
    func debugLogin(_ spec: String) {
        let parts = spec.components(separatedBy: "|")
        guard parts.count == 3, let url = Self.normalize(parts[0]) else { return }
        Task { @MainActor in
            switch await Self.login(server: url, login: parts[1], password: parts[2], code: "") {
            case .token(let secret): signIn(server: url, secret: secret)
            case .needsCode: log("mattermost debug login: needs 2FA code")
            case .failed(let reason): log("mattermost debug login failed: \(reason)")
            }
        }
    }
    #endif

}

enum MattermostError: Error {
    case unauthorized
    case http(Int)
    case badResponse
}

/// Personal Access Token в Связке ключей (не в UserDefaults).
enum MattermostToken {
    /// От bundle id: тестовая копия (`com.vaulto.island.qa`) не трогает сессию настоящего острова.
    private static let service = (Bundle.main.bundleIdentifier ?? "com.vaulto.island") + ".mattermost"
    private static let account = "personal-access-token"

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            // Никаких диалогов «Разрешить доступ к связке ключей?»: читаем при запуске на главном
            // потоке, и диалог заморозил бы остров. Нет доступа — считаем, что не вошли.
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) {
        delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Vaulto Island — Mattermost",
            kSecValueData as String: Data(token.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Перенаправления не выполняем: заголовок с сессией не должен уехать на другой адрес.
/// Настоящему серверу Mattermost API они не нужны.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
