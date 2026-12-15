import SwiftUI
import WebKit

/// Affiche une vue existante (vue web ou conteneur, créés une seule fois par AppModel).
struct WebViewHost: UIViewRepresentable {
    let view: UIView
    init(webView: WKWebView) { view = webView }
    init(view: UIView) { self.view = view }
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ view: UIView, context: Context) {}
}

// MARK: - Délégué de chaque vue web

@MainActor
final class WebController: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Role: String { case browser, player }

    let role: Role
    weak var webView: WKWebView?
    weak var app: AppModel?
    private var fill = false

    init(role: Role) { self.role = role }

    func setFill(_ value: Bool) {
        fill = value
        applyFill()
    }

    private func applyFill() {
        let forced = OrientationController.isForced
        webView?.evaluateJavaScript("window.__flux && window.__flux.setLandscape(\(fill), \(forced));")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let app else { return }
        if let line = body["log"] as? String {
            NSLog("[Flux] %@ %@", role.rawValue, line)
            #if DEBUG
            DebugConsole.appendLog("\(role.rawValue) \(line)")
            #endif
        } else if let request = body["fullscreen"] {
            if role == .player { app.handleFullscreenRequest(request) }
        } else if body["minimize"] != nil {
            app.minimize()
        } else if let href = body["openVideo"] as? String, let url = URL(string: href) {
            app.openVideo(url)
        } else if let href = body["openInBrowser"] as? String, let url = URL(string: href) {
            app.route(url)
        } else if let open = body["panel"] as? Bool {
            if role == .player { app.playerPanelOpen = open }
        } else if let type = body["media"] as? String {
            if role == .player { app.mediaEvent(type, ad: body["ad"] as? Bool ?? false) }
        }
    }

    /// « rgb(15, 15, 15) » ou « rgba(…) » → (rouge, vert, bleu) entre 0 et 1
    static func parseCSSColor(_ css: String) -> (Double, Double, Double)? {
        let numbers = css
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .compactMap(Double.init)
        guard numbers.count >= 3 else { return nil }
        return (numbers[0] / 255, numbers[1] / 255, numbers[2] / 255)
    }

    /// YouTube, Google (connexion, consentement) et leurs CDN restent dans l'app ;
    /// les autres liens s'ouvrent dans Safari.
    private func isInternal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        let internalHosts = ["youtube.com", "youtu.be", "google.com", "google.fr",
                             "gstatic.com", "googleusercontent.com", "ggpht.com", "ytimg.com"]
        return internalHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private func isYouTubePage(_ url: URL) -> Bool {
        ["youtube.com", "m.youtube.com", "www.youtube.com"].contains(url.host?.lowercased() ?? "")
    }

    private func isWatch(_ url: URL) -> Bool {
        (isYouTubePage(url) && url.path.hasPrefix("/watch")) || url.host?.lowercased() == "youtu.be"
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow); return
        }
        // Bloque les tentatives de rediriger vers l'app YouTube ou l'App Store.
        if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "blob" {
            decisionHandler(.cancel); return
        }
        let mainFrame = action.targetFrame?.isMainFrame ?? true
        if mainFrame {
            // Une vidéo ouverte depuis le fil part dans le lecteur.
            if role == .browser && isWatch(url) {
                app?.openVideo(url)
                decisionHandler(.cancel); return
            }
            // Une chaîne, une recherche… ouverte depuis le lecteur part dans le fil.
            if role == .player && isYouTubePage(url) && !isWatch(url) {
                app?.route(url)
                decisionHandler(.cancel); return
            }
        }
        if action.navigationType == .linkActivated, mainFrame, !isInternal(url) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyFill()
        // La page connaît la version exacte du site : le client natif s'aligne dessus.
        guard role == .player else { return }
        app?.reapplyCompact()
        webView.evaluateJavaScript(
            "window.ytcfg ? JSON.stringify([ytcfg.get('INNERTUBE_CLIENT_VERSION'), ytcfg.get('VISITOR_DATA')]) : null"
        ) { result, _ in
            guard let json = result as? String,
                  let pair = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String?] else { return }
            Task { await YouTubeAPI.shared.update(clientVersion: pair.first ?? nil, visitorData: pair.count > 1 ? pair[1] : nil) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSLog("[Flux] %@ didFail %@", role.rawValue, String(describing: error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        NSLog("[Flux] %@ didFailProvisional %@", role.rawValue, String(describing: error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // Liens target="_blank" : on reste dans l'app.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if isWatch(url) { app?.openVideo(url) }
            else if isInternal(url) { app?.route(url) }
            else { UIApplication.shared.open(url) }
        }
        return nil
    }
}

// MARK: - Blocage réseau des domaines publicitaires

enum ContentBlocker {
    private static let rules = """
    [
      {"trigger": {"url-filter": "doubleclick\\\\.net"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "googlesyndication\\\\.com"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "googleadservices\\\\.com"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "youtube\\\\.com/pagead/"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "youtube\\\\.com/api/stats/ads"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "youtube\\\\.com/ptracking"}, "action": {"type": "block"}}
    ]
    """

    static func install(on controllers: [WKUserContentController], completion: @escaping () -> Void) {
        #if DEBUG
        // Contre-épreuve de test : `defaults write com.perso.flux FluxNoNetBlock -bool YES`
        if UserDefaults.standard.bool(forKey: "FluxNoNetBlock") {
            NSLog("[Flux] Blocage réseau désactivé (test)")
            completion()
            return
        }
        #endif
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "flux-ads",
            encodedContentRuleList: rules
        ) { list, error in
            if let list { controllers.forEach { $0.add(list) } }
            if let error { print("[Flux] Règles de blocage non compilées : \(error)") }
            completion()
        }
    }
}

// MARK: - Rotation forcée (bouton plein écran)

/// Fait tourner l'interface en paysage à la demande, même avec le verrouillage
/// de rotation de l'iPhone activé.
///
/// En sortant du plein écran alors que l'iPhone est encore tenu à l'horizontale,
/// l'interface reste en portrait jusqu'à ce que l'iPhone soit redressé : sinon elle
/// rebasculerait aussitôt en paysage.
/// En plein écran forcé, tourner l'iPhone à l'horizontale puis le redresser quitte le
/// plein écran, comme dans l'app YouTube.
@MainActor
enum OrientationController {
    /// Orientations autorisées, lues par AppDelegate.
    static var allowed: UIInterfaceOrientationMask = .allButUpsideDown
    private(set) static var isForced = false
    /// Demande à l'app de quitter le plein écran (iPhone redressé).
    static var onExitRequested: (@MainActor () -> Void)?

    private static var observer: NSObjectProtocol?
    private static var sawLandscape = false
    private static var releaseTask: Task<Void, Never>?

    static func force(landscape: Bool) {
        guard let scene = windowScene else { return }
        startObserving()
        releaseTask?.cancel()
        isForced = landscape
        sawLandscape = UIDevice.current.orientation.isLandscape
        apply(landscape ? .landscape : .portrait, in: scene)
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscape : .portrait)) { error in
            NSLog("[Flux] Rotation refusée : %@", String(describing: error))
        }
        // Revenu en portrait avec l'iPhone déjà droit (ou à plat) : rotation libre.
        if !landscape && !UIDevice.current.orientation.isLandscape {
            releaseTask = Task {
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled, !isForced else { return }
                apply(.allButUpsideDown, in: scene)
            }
        }
    }

    private static var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private static func apply(_ mask: UIInterfaceOrientationMask, in scene: UIWindowScene) {
        allowed = mask
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    private static func startObserving() {
        guard observer == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        observer = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { deviceRotated() }
        }
    }

    private static func deviceRotated() {
        let orientation = UIDevice.current.orientation
        if isForced {
            if orientation.isLandscape { sawLandscape = true }
            else if orientation == .portrait && sawLandscape { onExitRequested?() }
        } else if allowed == .portrait, !orientation.isLandscape, orientation != .unknown,
                  let scene = windowScene {
            apply(.allButUpsideDown, in: scene)
        }
    }
}
