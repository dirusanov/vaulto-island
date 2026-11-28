import AppKit

/// Сервис видеозвонков: как узнать его ссылку и как её открыть.
/// Мировые сервисы — по шаблонам MeetingBar (github.com/leits/MeetingBar, MIT),
/// российские — по доменам (каталога шаблонов для них нет нигде).
struct MeetingProvider: Sendable {
    enum Native: Sendable { case none, zoom, teams }

    let name: String
    let pattern: String
    var native: Native = .none
    var appBundleIDs: [String] = []
}

enum MeetingLinks {
    /// Порядок важен: сначала конкретные сервисы, общие шаблоны — в конце.
    static let providers: [MeetingProvider] = [
        // Россия
        MeetingProvider(name: "Телемост", pattern: #"https?://telemost\.(?:360\.)?yandex\.(?:ru|com)/[^\s]*"#),
        MeetingProvider(name: "VK Звонки", pattern: #"https?://(?:m\.)?vk\.(?:com|ru)/call/[^\s]*|https?://calls\.vk\.(?:com|ru)/[^\s]*"#),
        MeetingProvider(name: "SaluteJazz", pattern: #"https?://(?:[a-z0-9-]+\.)?(?:salutejazz\.ru|jazz\.sber\.ru)/[^\s]*"#),
        MeetingProvider(name: "Контур.Толк", pattern: #"https?://(?:[a-z0-9-]+\.)?ktalk\.ru/[^\s]*"#),
        MeetingProvider(name: "МТС Линк", pattern: #"https?://(?:[a-z0-9-]+\.)?(?:mts-link\.ru|webinar\.ru)/[^\s]*"#),
        MeetingProvider(name: "TrueConf", pattern: #"https?://(?:[a-z0-9-]+\.)?trueconf\.(?:com|ru)/c/[^\s]*"#),
        MeetingProvider(name: "DION", pattern: #"https?://(?:[a-z0-9-]+\.)?dion\.vc/[^\s]*"#),

        // Мир
        MeetingProvider(name: "Google Meet", pattern: #"https?://meet\.google\.com/(?:_meet/)?[a-z-]+"#),
        MeetingProvider(name: "Zoom", pattern: #"https://(?:[a-zA-Z0-9-.]+)?zoom(?:-x)?\.(?:us|com|com\.cn|de)/(?:my|[a-z]{1,2}|webinar)/[-a-zA-Z0-9()@:%_+.~#?&=/]*"#,
                        native: .zoom, appBundleIDs: ["us.zoom.xos"]),
        MeetingProvider(name: "Zoom", pattern: #"https?://(?:[a-z0-9.]+)?zoomgov\.com/j/[-a-zA-Z0-9()@:%_+.~#?&=/]+"#,
                        native: .zoom, appBundleIDs: ["us.zoom.xos"]),
        MeetingProvider(name: "Teams", pattern: #"https?://(?:(?:gov\.)?teams\.microsoft\.(?:com|us)|teams\.live\.com)/(?:l/meetup-join/[a-zA-Z0-9_%/=\-+.?]+(?:&[^\s]+)?|meet/\d+\?p=[A-Za-z0-9_\-]+(?:&[^\s]+)?)"#,
                        native: .teams, appBundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"]),
        MeetingProvider(name: "Webex", pattern: #"https?://(?:[A-Za-z0-9-]+\.)?webex\.com(?:/[-A-Za-z0-9]+/j\.php\?MTID=[A-Za-z0-9]+(?:&\S*)?|/(?:meet|join)/[A-Za-z0-9\-._@]+(?:\?\S*)?)"#),
        MeetingProvider(name: "Jitsi", pattern: #"https?://meet\.jit\.si/[^\s]*"#),
        MeetingProvider(name: "8x8", pattern: #"https?://8x8\.vc/[^\s]*"#),
        MeetingProvider(name: "Slack", pattern: #"https?://app\.slack\.com/huddle/[A-Za-z0-9./]+"#),
        MeetingProvider(name: "Discord", pattern: #"https?://(?:www\.)?(?:canary\.)?discord(?:app)?\.(?:com|gg)/[^\s]+"#),
        MeetingProvider(name: "FaceTime", pattern: #"https://facetime\.apple\.com/join[^\s]*"#),
        MeetingProvider(name: "Skype", pattern: #"https?://join\.skype\.com/[^\s]*|https?://meet\.lync\.com/[^\s]*"#),
        MeetingProvider(name: "Whereby", pattern: #"https?://whereby\.com/[^\s]*"#),
        MeetingProvider(name: "Proton Meet", pattern: #"https?://meet\.proton\.me/join/[A-Za-z0-9-]+[^\s]*"#),
        MeetingProvider(name: "Chime", pattern: #"https?://(?:[a-z0-9-.]+)?chime\.aws/[0-9]*"#),
        MeetingProvider(name: "RingCentral", pattern: #"https?://(?:[a-z0-9.]+)?ringcentral\.com/[^\s]*"#),
        MeetingProvider(name: "GoTo", pattern: #"https?://(?:[a-z0-9.]+)?(?:gotomeeting|gotowebinar)\.com/[^\s]*|https?://meet\.goto\.com/[^\s]*"#),
        MeetingProvider(name: "BlueJeans", pattern: #"https?://(?:[a-z0-9.]+)?bluejeans\.com/[^\s]*"#),
        MeetingProvider(name: "Lark", pattern: #"https://vc\.(?:larksuite\.com|feishu\.cn)/j/[0-9]+"#),
        MeetingProvider(name: "Tencent Meeting", pattern: #"https?://(?:meeting\.tencent\.com|voovmeeting\.com)/[^\s]*"#),
        MeetingProvider(name: "Zhumu", pattern: #"https://welink\.zhumu\.com/[^\s]+"#),
        MeetingProvider(name: "Gather", pattern: #"https?://app\.gather\.town/app/[^\s]+"#),
        MeetingProvider(name: "Livestorm", pattern: #"https?://app\.livestorm\.co(?:m)?/p/[^\s]+"#),
        MeetingProvider(name: "Demio", pattern: #"https?://event\.demio\.com/[^\s]*"#),
        MeetingProvider(name: "Vonage", pattern: #"https?://meetings\.vonage\.com/[0-9]{9}"#),
        MeetingProvider(name: "Lifesize", pattern: #"https?://call\.lifesizecloud\.com/[^\s]*"#),
        MeetingProvider(name: "TeamViewer", pattern: #"https?://go\.teamviewer\.com/[^\s]*"#),
        MeetingProvider(name: "Join.me", pattern: #"https?://join\.me/[^\s]*"#),
        MeetingProvider(name: "Workplace", pattern: #"https?://(?:[a-z0-9-.]+)?workplace\.com/groupcall/[^\s]+"#),
        MeetingProvider(name: "Zoho", pattern: #"https://cliq\.zoho\.(?:eu|com)/meetings/[^\s]*|https?://meeting\.zoho\.(?:eu|com|in)/[^\s]*"#),
        MeetingProvider(name: "Pumble", pattern: #"https?://meet\.pumble\.com/[a-z-]+"#),
        MeetingProvider(name: "Tuple", pattern: #"https://tuple\.app/c/[^\s]*"#),
        MeetingProvider(name: "Pop", pattern: #"https?://pop\.com/j/[0-9-]+"#),
        MeetingProvider(name: "Around", pattern: #"https?://(?:meet\.)?around\.co/[^\s]*"#),
        MeetingProvider(name: "Cal Video", pattern: #"https?://app\.cal\.com/video/[A-Za-z0-9./]+"#),
        MeetingProvider(name: "Luma", pattern: #"https://lu\.ma/join/[^\s]*"#),
        MeetingProvider(name: "oVice", pattern: #"https://(?:[a-z0-9-.]+)?ovice\.(?:in|com)/[^\s]*"#),
        MeetingProvider(name: "Doxy.me", pattern: #"https://(?:[a-z0-9.]+)?doxy\.me/[^\s]*"#),
        MeetingProvider(name: "LiveKit", pattern: #"https?://meet[a-zA-Z0-9.]*\.livekit\.io/rooms/[a-zA-Z0-9-#]+"#),
        MeetingProvider(name: "StreamYard", pattern: #"https://(?:www\.)?streamyard\.com/(?:guest/)?[a-z0-9]{8,13}[^\s]*"#),
        MeetingProvider(name: "Riverside", pattern: #"https?://riverside\.(?:com|fm)/studio/[^\s]*"#),
        MeetingProvider(name: "Chorus", pattern: #"https?://go\.chorus\.ai/[^\s]+"#),
        MeetingProvider(name: "Gong", pattern: #"https?://(?:[a-z0-9-.]+)?join\.gong\.io/[^\s]+"#),
        MeetingProvider(name: "Blackboard", pattern: #"https?://us\.bbcollab\.com/[^\s]*"#),
        MeetingProvider(name: "Reclaim", pattern: #"https?://reclaim\.ai/z/[A-Za-z0-9./]+"#),
        // Свой сервер Jitsi / Jazz и т. п.: «meet.<домен>/…» — в самом конце.
        MeetingProvider(name: "", pattern: #"https?://(?:meet|jitsi)\.[a-z0-9-]+\.[a-z.]+/[A-Za-z0-9_-]{4,}"#),
    ]

    private static let compiled: [(MeetingProvider, NSRegularExpression)] = providers.compactMap { provider in
        guard let regex = try? NSRegularExpression(pattern: "^(?:" + provider.pattern + ")", options: [.caseInsensitive]) else {
            return nil
        }
        return (provider, regex)
    }

    static func provider(for url: URL) -> MeetingProvider? {
        let text = url.absoluteString
        let range = NSRange(text.startIndex..., in: text)
        return compiled.first { $0.1.firstMatch(in: text, range: range) != nil }?.0
    }

    static func isMeeting(_ url: URL) -> Bool { provider(for: url) != nil }

    /// Обёртки Outlook SafeLinks и Google-редиректа прячут настоящую ссылку в параметре.
    static func unwrap(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return url }
        let key: String?
        if host.hasSuffix("safelinks.protection.outlook.com") {
            key = "url"
        } else if host.hasPrefix("www.google.") || host.hasPrefix("google."), url.path == "/url" {
            key = "q"
        } else {
            key = nil
        }
        guard let key, let inner = items.first(where: { $0.name == key })?.value, let real = URL(string: inner) else { return url }
        return real
    }

    /// Открыть встречу: в приложении сервиса, если оно установлено, иначе в браузере.
    @MainActor static func open(_ url: URL) {
        if let provider = provider(for: url),
           provider.appBundleIDs.contains(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }),
           let native = nativeURL(url, provider.native) {
            log("open meeting in \(provider.name) app: \(native.absoluteString)")
            NSWorkspace.shared.open(native)
            return
        }
        log("open meeting \(url.absoluteString)")
        NSWorkspace.shared.open(url)
    }

    private static func nativeURL(_ url: URL, _ kind: MeetingProvider.Native) -> URL? {
        switch kind {
        case .none:
            return nil
        case .teams:
            let path = url.absoluteString.replacingOccurrences(
                of: #"^https?://[^/]+"#, with: "", options: .regularExpression)
            return URL(string: "msteams:" + path)
        case .zoom:
            // https://us02web.zoom.us/j/123456?pwd=abc → zoommtg://zoom.us/join?action=join&confno=123456&pwd=abc
            let parts = url.path.split(separator: "/")
            guard let index = parts.firstIndex(where: { $0 == "j" || $0 == "w" || $0 == "s" }),
                  index + 1 < parts.count else { return nil }
            var components = URLComponents()
            components.scheme = "zoommtg"
            components.host = "zoom.us"
            components.path = "/join"
            var items = [URLQueryItem(name: "action", value: "join"),
                         URLQueryItem(name: "confno", value: String(parts[index + 1]))]
            if let pwd = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "pwd" })?.value {
                items.append(URLQueryItem(name: "pwd", value: pwd))
            }
            components.queryItems = items
            return components.url
        }
    }
}
