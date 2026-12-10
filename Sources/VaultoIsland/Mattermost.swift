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
    var serverHost: String { server?.host ?? MattermostToken.load().flatMap { Self.normalize($0.server)?.host } ?? "" }

    /// Статус «Не беспокоить» в самом Mattermost.
    private(set) var doNotDisturb = false

    private var me: (id: String, username: String)?
    private var server: URL?
    private var token: String?
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var users: [String: (name: String, avatar: NSImage?)] = [:]
    /// channel id → заглушён ли он у нас.
    private var muted: [String: Bool] = [:]
    private var wakeObserver: NSObjectProtocol?
    private var deactivateObserver: NSObjectProtocol?
    /// Пока горит значок — раз в минуту сверяем непрочитанное с сервером: событие «прочитано»
    /// приходит не всегда (новое сообщение в уже открытом канале, ответы в тредах).
    private var resyncTimer: Timer?
    // Не ждём сеть бесконечно: нет сети — ошибка сразу, цикл переподключится сам.
    private let session = MattermostService.makeSession(waitsForConnectivity: false)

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
        muted = [:]
        let settings = AppSettings.shared
        MattermostToken.dropLegacy()
        server = nil
        token = nil
        let credentials = MattermostToken.load()
        signedIn = credentials != nil
        // Адрес — только из Связки ключей, вместе с сессией (см. MattermostCredentials).
        if let credentials, let server = Self.normalize(credentials.server) {
            self.server = server
            self.token = credentials.token
        }
        // Не настроено или выключено — просто молчим, без тревожных надписей.
        guard settings.mattermostEnabled, credentials != nil, server != nil else { return }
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
        if deactivateObserver == nil {
            // Ушли из Mattermost — скорее всего, прочитали: сразу сверяем список с сервером.
            deactivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
            ) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == MessageSource.mattermost.appBundleID else { return }
                MainActor.assumeIsolated { MattermostService.shared.resyncNow(reason: "left Mattermost") }
            }
        }
        if resyncTimer == nil {
            let timer = Timer(timeInterval: 60, repeats: true) { _ in
                MainActor.assumeIsolated { MattermostService.shared.resyncNow(reason: "periodic") }
            }
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
            resyncTimer = timer
        }
    }

    /// Сверить непрочитанное с сервером, если есть что сверять и мы подключены.
    func resyncNow(reason: String) {
        guard case .connected = status, let me,
              !MessageCenter.shared.conversations(of: .mattermost).isEmpty else { return }
        log("mattermost: resync (\(reason))")
        let id = me.id
        Task { [weak self] in await self?.resyncUnread(userID: id) }
    }

    /// Сохранить новую сессию или токен и подключиться.
    func signIn(server: URL, secret: String) {
        MattermostToken.save(MattermostCredentials(server: server.absoluteString, token: secret))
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
        server = nil
        token = nil
        me = nil
        users = [:]
        muted = [:]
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

    func openApp() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.appBundleID) {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else if let server {
            NSWorkspace.shared.open(server)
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
                token = nil
                me = nil
                users = [:]
                MessageCenter.shared.clear(.mattermost)
                status = .failed(L("Сессия истекла — войдите снова", "Session expired — sign in again"))
                return
            } catch {
                if Task.isCancelled { return }
                status = .failed(Self.describe(error))
                // MattermostError — по имени (noResponse, http(502)…), сетевые — текстом системы.
                let reason = error is MattermostError ? String(describing: error) : error.localizedDescription
                log("mattermost: \(reason); retry in \(Int(backoff)) s")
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
        // Когда сервер шлёт пуши на телефон (online / away / offline) — чтобы было видно, влияет ли статус.
        let pushWhen = ((meJSON["notify_props"] as? [String: Any])?["push_status"] as? String) ?? "?"
        log("mattermost: profile ok, phone push when \(pushWhen)")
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
        // Сервер может не принять сессию из заголовка сокета и молча ждать авторизации внутри
        // соединения — как делают официальные клиенты. Отправляем её всегда: если сессия уже
        // принята, сервер просто ответит OK.
        let challenge: [String: Any] = ["seq": 1, "action": "authentication_challenge", "data": ["token": token ?? ""]]
        if let data = try? JSONSerialization.data(withJSONObject: challenge), let json = String(data: data, encoding: .utf8) {
            try? await socket.send(.string(json))
        }
        log("mattermost: socket open, waiting for the server")

        // Ни одного кадра за 20 с — сервер не отвечает: закрываем и переподключаемся,
        // а не висим в «Подключение…».
        var announced = false
        let watchdog = Task { [weak socket] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            socket?.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }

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

        while !Task.isCancelled {
            let frame: URLSessionWebSocketTask.Message
            do {
                frame = try await socket.receive()
            } catch {
                // Сервер отверг само подключение к сокету (401) — это выход, а не повод повторять.
                if (socket.response as? HTTPURLResponse)?.statusCode == 401 { throw MattermostError.unauthorized }
                if !announced { throw MattermostError.noResponse }
                throw error
            }
            let text: String
            switch frame {
            case .string(let s): text = s
            case .data(let d): text = String(decoding: d, as: UTF8.self)
            @unknown default: continue
            }
            guard let data = text.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            // Ответ на авторизацию: FAIL — сессия не принята.
            if event["seq_reply"] as? Int == 1 {
                let ok = event["status"] as? String == "OK"
                log("mattermost: auth reply \(ok ? "OK" : "FAIL")")
                if !ok { throw MattermostError.unauthorized }
            }
            if !announced {
                // Первый кадр (`hello` или ответ на авторизацию) — сервер принял сессию.
                announced = true
                watchdog.cancel()
                log("mattermost: first frame \((event["event"] as? String) ?? "reply")")
                status = .connected(username: username)
                log("mattermost: connected")
                // Остров — не «активный пользователь»: как мобильный клиент в фоне, говорим серверу,
                // что по этому соединению активности нет. Иначе сервер мог держать статус «в сети»,
                // пока вы отошли от Mac, и не слал пуши на телефон. Сервер ставит «отошёл», только если
                // вы и так давно неактивны, — пока работаете в Mattermost, статус не меняется.
                let inactive: [String: Any] = ["seq": 2, "action": "user_update_active_status",
                                               "data": ["user_is_active": false, "manual": false]]
                if let data = try? JSONSerialization.data(withJSONObject: inactive),
                   let json = String(data: data, encoding: .utf8) {
                    try? await socket.send(.string(json))
                }
                // Пока соединения не было (сон, сеть), переписки могли прочитать на телефоне,
                // а каналы — заглушить: событий об этом мы не получили. Сверяем с сервером.
                muted = [:]
                Task { [weak self] in await self?.resyncUnread(userID: id) }
            }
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
        // Только название события, без содержимого: чтобы было видно, что сервер присылает
        // при чтении (channel_viewed, multiple_channels_viewed, thread_read_changed…).
        if ["channel_viewed", "multiple_channels_viewed", "thread_read_changed", "post_unread",
            "post_deleted", "channel_member_updated", "posted"].contains(name) {
            log("mattermost: event \(name)")
        }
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
        case "thread_read_changed":
            // Прочитали тред (свёрнутые ответы): канал целиком не «просмотрен», поэтому
            // спрашиваем сервер, что осталось непрочитанным.
            if let me { Task { [weak self] in await self?.resyncUnread(userID: me.id) } }
        case "channel_member_updated":
            if let memberString = data["channelMember"] as? String,
               let member = try? JSONSerialization.jsonObject(with: Data(memberString.utf8)) as? [String: Any],
               member["user_id"] as? String == me?.id, let channel = member["channel_id"] as? String {
                let mutedNow = (member["notify_props"] as? [String: Any])?["mark_unread"] as? String == "mention"
                muted[channel] = mutedNow
                if mutedNow { markRead(channel) }
            }
        case "status_change":
            if data["user_id"] as? String == me?.id {
                let status = data["status"] as? String ?? ""
                doNotDisturb = status == "dnd"
                log("mattermost: my status \(status)")
            }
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
        // В групповых чатах сервер кладёт в `mentions` всех участников — там красное только
        // при явном @имени. В каналах `mentions` — настоящие упоминания (в т.ч. @channel/@here).
        let mentioned = group
            ? Self.mentionsUser(post["message"] as? String ?? "", username: me.username)
            : mentions.contains(me.id)
        let kind: ChatMessage.Kind = direct ? .direct : mentioned ? .mention : group ? .group : .channel
        // Канал или чат заглушён в Mattermost («только упоминания») — молчим, как и он.
        if kind != .mention, await isMuted(channelID) { return }
        // Пока ждали ответа, вышли из аккаунта или переподключились — сообщение уже не наше.
        guard !Task.isCancelled, self.me?.id == me.id, signedIn else { return }

        let props = post["props"] as? [String: Any] ?? [:]
        var sender = (props["override_username"] as? String)
            ?? (data["sender_name"] as? String).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
            ?? ""
        var avatar: NSImage?
        if let known = users[senderID] {
            sender = known.name
            avatar = known.avatar
        }

        // Баннеру хватает двух строк, строке списка — одной: длинный текст не держим в памяти
        // (и не гоняем через регулярки). Для обычных сообщений в канале — коротко, только для списка.
        let fileCount = (post["file_ids"] as? [Any])?.count ?? 0
        let limit = kind.announced ? 1000 : 200
        var text = Self.plain(String((post["message"] as? String ?? "").prefix(limit * 2)))
        if text.count > limit { text = String(text.prefix(limit)) + "…" }
        if text.isEmpty, fileCount > 0 { text = L("📎 Файл", "📎 File") }
        let created = (post["create_at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }

        let message = ChatMessage(
            source: .mattermost,
            postID: postID,
            conversationID: channelID,
            sender: sender.isEmpty ? L("Сообщение", "Message") : sender,
            channel: direct ? nil : (data["channel_display_name"] as? String),
            text: text,
            kind: kind,
            // Время сервера, но не из будущего (часы могут расходиться).
            date: min(created ?? Date(), Date()),
            avatar: avatar
        )
        log("mattermost: new \(kind.rawValue) message")
        MessageCenter.shared.deliver(message)

        if users[senderID] == nil, !Task.isCancelled { await loadUser(senderID, for: message) }
    }

    /// Для каждой непрочитанной у нас переписки спрашиваем сервер; прочитана — убираем.
    private func resyncUnread(userID: String) async {
        var cleared = 0
        defer { if cleared > 0 { log("mattermost: resync cleared \(cleared)") } }
        for channel in MessageCenter.shared.conversations(of: .mattermost) {
            // Что было до запроса: если пока ждали ответа, пришло новое — ответ уже устарел.
            let before = MessageCenter.shared.entry(.mattermost, conversation: channel)
            guard channel.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                  let json = try? await api("/api/v4/users/\(userID)/channels/\(channel)/unread") else { continue }
            let messages = json["msg_count"] as? Int ?? 1
            let mentions = json["mention_count"] as? Int ?? 1
            guard messages == 0, mentions == 0,
                  MessageCenter.shared.entry(.mattermost, conversation: channel) == before else { continue }
            markRead(channel)
            cleared += 1
        }
    }

    /// Заглушён ли канал (`mark_unread: mention`). Спрашиваем один раз на канал;
    /// поменяли в Mattermost — придёт `channel_member_updated`.
    private func isMuted(_ channelID: String) async -> Bool {
        if let known = muted[channelID] { return known }
        guard channelID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let json = try? await api("/api/v4/channels/\(channelID)/members/me") else { return false }
        let value = (json["notify_props"] as? [String: Any])?["mark_unread"] as? String == "mention"
        muted[channelID] = value
        return value
    }

    /// Имя и аватар отправителя — один раз на человека, потом из кэша.
    private func loadUser(_ id: String, for message: ChatMessage) async {
        // Id с сервера — в путь API только буквы и цифры.
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let json = try? await api("/api/v4/users/\(id)") else { return }
        let first = json["first_name"] as? String ?? ""
        let last = json["last_name"] as? String ?? ""
        let full = "\(first) \(last)".trimmingCharacters(in: .whitespaces)
        let name = full.isEmpty ? (json["username"] as? String ?? "") : full
        var image: NSImage?
        if let server, let url = URL(string: server.absoluteString + "/api/v4/users/\(id)/image") {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
            // Только картинка и не больше 1 МБ: сервер не должен заставить нас декодировать что угодно.
            if let (data, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode == 200,
               (http.mimeType ?? "").hasPrefix("image/"), data.count <= 1_000_000 {
                image = NSImage(data: data)
            }
        }
        // Кэш отправителей не растёт бесконечно: 200 человек с аватарами по ≤ 1 МБ.
        if users.count >= 200 { users.removeAll() }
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
            let loginSession = makeSession(waitsForConnectivity: false)
            // Сессия с делегатом живёт, пока её не закроешь: один вход — одна утечка без этого.
            defer { loginSession.finishTasksAndInvalidate() }
            let (data, response) = try await loginSession.data(for: request)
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
            return .failed((json["message"] as? String).map { String($0.prefix(200)) } ?? L("Сервер ответил \(http?.statusCode ?? 0)", "Server returned \(http?.statusCode ?? 0)"))
        } catch {
            return .failed(describe(error))
        }
    }

    // MARK: - Helpers

    /// Явное «@имя» в тексте (не часть другого слова и не почта).
    static func mentionsUser(_ text: String, username: String) -> Bool {
        guard !username.isEmpty else { return false }
        let pattern = "(?<![\\w.@])@" + NSRegularExpression.escapedPattern(for: username) + "(?![\\w-])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// «mm.company.ru» → «https://mm.company.ru»; без хвостового слэша.
    /// Только https: по http пароль и сессия шли бы открытым текстом. Исключение — этот же Mac
    /// (localhost), там трафик не выходит в сеть.
    nonisolated static func normalize(_ raw: String) -> URL? {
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
        case MattermostError.noResponse:
            return L("Сервер не отвечает — переподключусь", "The server isn't responding — will reconnect")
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
    /// Сокет открылся, но сервер не прислал ни одного кадра.
    case noResponse
    case http(Int)
    case badResponse
}

/// Personal Access Token в Связке ключей (не в UserDefaults).
/// Сессия (или токен) вместе с адресом сервера — одной записью в Связке ключей.
/// Адрес хранится здесь, а не только в настройках: настройки может переписать любая программа
/// пользователя (`defaults write`), и тогда сессия ушла бы на чужой сервер.
struct MattermostCredentials: Codable, Equatable {
    let server: String
    let token: String
}

enum MattermostToken {
    /// От bundle id: тестовая копия (`com.vaulto.island.qa`) не трогает сессию настоящего острова.
    private static let service = (Bundle.main.bundleIdentifier ?? "com.vaulto.island") + ".mattermost"
    private static let account = "session-v2"
    /// 0.17.0 хранил токен без адреса — такую запись не используем и удаляем: войти заново.
    private static let legacyAccount = "personal-access-token"

    static func load() -> MattermostCredentials? {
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
              let data = item as? Data,
              let credentials = try? JSONDecoder().decode(MattermostCredentials.self, from: data),
              !credentials.token.isEmpty, MattermostService.normalize(credentials.server) != nil else { return nil }
        return credentials
    }

    static func save(_ credentials: MattermostCredentials) {
        delete()
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Vaulto Island — Mattermost",
            kSecValueData as String: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete() {
        for name in [account, legacyAccount] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: name,
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    /// Убрать запись 0.17.0 (токен без адреса), если она осталась.
    static func dropLegacy() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: legacyAccount,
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
