import Foundation
import CryptoKit
import WebKit

/// Client de l'API interne de YouTube (« InnerTube »), celle qu'utilise le site mobile.
///
/// - La connexion au compte est celle des vues web : on reprend leurs cookies
///   (stockage WebKit partagé) et on signe chaque requête comme le fait le site
///   (en-tête `SAPISIDHASH`). Se connecter dans une vue web suffit donc.
/// - La version du client et l'identifiant de visiteur sont relus une fois par jour
///   dans la page d'accueil du site, pour rester à jour sans rien coder en dur.
/// - Les réponses sont lues hors du fil principal : l'interface ne se bloque jamais.
actor YouTubeAPI {
    static let shared = YouTubeAPI()

    private static let origin = "https://m.youtube.com"
    private static let fallbackVersion = "2.20261214.00.00"
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.7 Mobile/15E148 Safari/604.1"

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        // Les cookies viennent du stockage des vues web, ajoutés à la main.
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private var clientVersion: String
    private var visitorData: String?
    private var configTask: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        clientVersion = d.string(forKey: "yt.clientVersion") ?? Self.fallbackVersion
        visitorData = d.string(forKey: "yt.visitorData")
    }

    enum APIError: LocalizedError {
        case http(Int)
        case badResponse
        var errorDescription: String? {
            switch self {
            case .http(let code): return "YouTube a répondu \(code)."
            case .badResponse: return "Réponse illisible de YouTube."
            }
        }
    }

    // MARK: Points d'entrée

    func browse(_ browseId: String, params: String? = nil) async throws -> YT.Page {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return YTParser.page(try await post("browse", body))
    }

    func browseRaw(_ browseId: String, params: String? = nil) async throws -> [String: Any] {
        var body: [String: Any] = ["browseId": browseId]
        if let params { body["params"] = params }
        return try await post("browse", body)
    }

    func continuation(_ token: String, endpoint: String = "browse") async throws -> YT.Page {
        YTParser.page(try await post(endpoint, ["continuation": token]))
    }

    func search(_ query: String) async throws -> YT.Page {
        YTParser.page(try await post("search", ["query": query]))
    }

    func account() async -> YT.Account? {
        guard await isSignedIn() else { return nil }
        guard let json = try? await post("account/account_menu", [:]) else { return nil }
        return YTParser.account(json)
    }

    func resolve(_ url: URL) async -> YT.Destination {
        guard let json = try? await post("navigation/resolve_url", ["url": url.absoluteString]) else { return .other }
        return YTParser.destination(json)
    }

    func suggestions(for query: String) async -> [String] {
        var c = URLComponents(string: "https://suggestqueries-clients6.youtube.com/complete/search")!
        c.queryItems = [.init(name: "client", value: "youtube"), .init(name: "hl", value: "fr"),
                        .init(name: "gl", value: "fr"), .init(name: "ds", value: "yt"), .init(name: "q", value: query)]
        guard let url = c.url, let (data, _) = try? await session.data(from: url) else { return [] }
        let body = String(decoding: data, as: UTF8.self)
        return YTParser.suggestions(body)
    }

    /// Connecté si le site a posé son cookie de session Google.
    func isSignedIn() async -> Bool {
        await cookies().contains { $0.name == "SAPISID" || $0.name == "__Secure-3PAPISID" }
    }

    /// Mise à jour par la page du lecteur, qui connaît la version exacte du site.
    func update(clientVersion: String?, visitorData: String?) {
        if let v = clientVersion, !v.isEmpty, v != self.clientVersion {
            self.clientVersion = v
            UserDefaults.standard.set(v, forKey: "yt.clientVersion")
        }
        if let v = visitorData, !v.isEmpty, v != self.visitorData {
            self.visitorData = v
            UserDefaults.standard.set(v, forKey: "yt.visitorData")
        }
    }

    // MARK: Requête

    private func post(_ endpoint: String, _ body: [String: Any]) async throws -> [String: Any] {
        await ensureConfig()
        var client: [String: Any] = [
            "clientName": "MWEB", "clientVersion": clientVersion, "hl": "fr", "gl": "FR",
            "platform": "MOBILE", "clientFormFactor": "SMALL_FORM_FACTOR",
            "userInterfaceTheme": "USER_INTERFACE_THEME_LIGHT", "timeZone": TimeZone.current.identifier
        ]
        if let visitorData { client["visitorData"] = visitorData }
        var payload = body
        payload["context"] = ["client": client, "user": ["lockedSafetyMode": false]]

        var request = URLRequest(url: URL(string: "\(Self.origin)/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.origin, forHTTPHeaderField: "X-Origin")
        request.setValue(Self.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue("2", forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue("fr-FR,fr;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        try await authorize(&request)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            NSLog("[Flux] API %@ → %d", endpoint, http.statusCode)
            throw APIError.http(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.badResponse
        }
        if visitorData == nil,
           let v = (json["responseContext"] as? [String: Any])?["visitorData"] as? String {
            update(clientVersion: nil, visitorData: v)
        }
        return json
    }

    /// Cookies du site + signature `SAPISIDHASH` (comme le site mobile) si on est connecté.
    private func authorize(_ request: inout URLRequest) async throws {
        let jar = await cookies()
        guard !jar.isEmpty else { return }
        request.setValue(jar.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        let time = Int(Date().timeIntervalSince1970)
        func hash(_ cookie: String) -> String? {
            guard let value = jar.first(where: { $0.name == cookie })?.value else { return nil }
            let digest = Insecure.SHA1.hash(data: Data("\(time) \(value) \(Self.origin)".utf8))
            return "\(time)_" + digest.map { String(format: "%02x", $0) }.joined()
        }
        var parts: [String] = []
        if let h = hash("SAPISID") { parts.append("SAPISIDHASH \(h)") }
        if let h = hash("__Secure-1PAPISID") { parts.append("SAPISID1PHASH \(h)") }
        if let h = hash("__Secure-3PAPISID") { parts.append("SAPISID3PHASH \(h)") }
        if !parts.isEmpty {
            request.setValue(parts.joined(separator: " "), forHTTPHeaderField: "Authorization")
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }
    }

    private var cookieCache: (date: Date, cookies: [HTTPCookie])?

    private func cookies() async -> [HTTPCookie] {
        if let cache = cookieCache, Date().timeIntervalSince(cache.date) < 20 { return cache.cookies }
        let all = await MainActor.run { WKWebsiteDataStore.default().httpCookieStore }.allCookies()
        let youtube = all.filter { $0.domain.hasSuffix("youtube.com") }
        cookieCache = (Date(), youtube)
        return youtube
    }

    /// Après une connexion ou une déconnexion.
    func forgetCookies() { cookieCache = nil }

    /// Version du site et identifiant de visiteur, relus dans la page d'accueil
    /// au premier lancement puis une fois par jour.
    private func ensureConfig() async {
        let last = UserDefaults.standard.double(forKey: "yt.configDate")
        let fresh = Date().timeIntervalSince1970 - last < 24 * 3600 && visitorData != nil
        if fresh { return }
        if configTask == nil {
            configTask = Task { await loadConfig() }
        }
        // Premier lancement : on attend (sans identifiant, l'accueil est vide).
        // Sinon, la mise à jour se fait en arrière-plan.
        if visitorData == nil { await configTask?.value }
    }

    private func loadConfig() async {
        var request = URLRequest(url: URL(string: Self.origin + "/")!)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("fr-FR,fr;q=0.9", forHTTPHeaderField: "Accept-Language")
        let jar = await cookies()
        if !jar.isEmpty {
            request.setValue(jar.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        defer { configTask = nil }
        guard let (data, _) = try? await session.data(for: request) else { return }
        let html = String(decoding: data, as: UTF8.self)
        func value(_ key: String) -> String? {
            guard let range = html.range(of: "\"\(key)\":\"") else { return nil }
            let rest = html[range.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            return String(rest[..<end])
        }
        update(clientVersion: value("INNERTUBE_CLIENT_VERSION"), visitorData: value("VISITOR_DATA"))
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "yt.configDate")
        NSLog("[Flux] config YouTube : version %@, visiteur %@", clientVersion, visitorData == nil ? "absent" : "ok")
    }
}
