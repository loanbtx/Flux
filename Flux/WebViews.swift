import SwiftUI
import WebKit

/// Les deux vues web de l'app, comme dans l'app YouTube :
/// - le fil (accueil, abonnements, recherche, chaînes…) ;
/// - le lecteur, ouvert par-dessus quand on lance une vidéo, et réductible en mini-lecteur
///   pour continuer à écouter en naviguant dans le fil.
@MainActor
final class AppModel: ObservableObject {
    static let home = URL(string: "https://m.youtube.com/")!

    enum PlayerMode { case closed, expanded, mini }

    @Published private(set) var playerMode: PlayerMode = .closed
    @Published var topColor: Color = .white

    let browser: WKWebView
    let player: WKWebView
    let playerModel = PlayerModel()

    private let browserController: WebController
    private let playerController: WebController
    private var rulesReady = false
    private var pendingVideo: URL?
    private var landscape = false

    init() {
        browserController = WebController(role: .browser)
        playerController = WebController(role: .player)
        browser = Self.makeWebView(controller: browserController)
        player = Self.makeWebView(controller: playerController)
        browser.scrollView.backgroundColor = .white
        // La vue du lecteur est placée à la main : pas de marges automatiques d'iOS.
        player.scrollView.contentInsetAdjustmentBehavior = .never
        player.backgroundColor = .white
        player.isOpaque = true
        playerModel.webView = player
        browserController.app = self
        playerController.app = self

        let refresh = UIRefreshControl()
        refresh.tintColor = .gray
        refresh.addTarget(browserController, action: #selector(WebController.pullToRefresh(_:)), for: .valueChanged)
        browser.scrollView.refreshControl = refresh

        #if DEBUG
        DebugConsole.start { [weak self] target in
            target == "player" ? self?.player : self?.browser
        }
        #endif

        // Les règles de blocage réseau doivent être prêtes avant le premier chargement.
        ContentBlocker.install(on: [browser.configuration.userContentController,
                                    player.configuration.userContentController]) { [weak self] in
            guard let self else { return }
            rulesReady = true
            browser.load(URLRequest(url: Self.home))
            if let url = pendingVideo { pendingVideo = nil; player.load(URLRequest(url: url)) }
        }
    }

    private static func makeWebView(controller: WebController) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Stockage persistant partagé : la connexion Google vaut pour les deux vues.
        config.websiteDataStore = .default()

        let content = config.userContentController
        content.addUserScript(WKUserScript(
            source: "window.__fluxRole = '\(controller.role.rawValue)';",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(
            source: Scripts.injected, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.add(controller, name: "flux")
        #if DEBUG
        DebugConsole.configure(content)
        #endif

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = controller
        webView.uiDelegate = controller
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        #if DEBUG
        webView.isInspectable = true
        #endif
        controller.webView = webView
        return webView
    }

    // MARK: Lecteur

    func openVideo(_ url: URL) {
        NSLog("[Flux] ouvre la vidéo %@", url.absoluteString)
        browser.evaluateJavaScript("window.__flux && window.__flux.pauseAll()")
        if rulesReady { player.load(URLRequest(url: url)) } else { pendingVideo = url }
        setMode(.expanded)
    }

    func openInBrowser(_ url: URL) {
        browser.load(URLRequest(url: url))
        if playerMode == .expanded { minimize() }
    }

    func expand() { setMode(.expanded) }

    func minimize() {
        guard playerMode != .closed else { return }
        if OrientationController.isForced { OrientationController.force(landscape: false) }
        setMode(.mini)
    }

    func closePlayer() {
        if OrientationController.isForced { OrientationController.force(landscape: false) }
        player.evaluateJavaScript("window.__flux && window.__flux.pauseAll()")
        player.load(URLRequest(url: URL(string: "about:blank")!))
        setMode(.closed)
    }

    private func setMode(_ mode: PlayerMode) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { playerMode = mode }
        applyFill()
    }

    // MARK: Orientation / plein écran

    func setLandscape(_ value: Bool) {
        guard value != landscape else { return }
        landscape = value
        browserController.setFill(false)
        applyFill()
    }

    /// La vidéo remplit toute la vue du lecteur en plein écran et en mini-lecteur.
    private func applyFill() {
        playerController.setFill(playerMode == .mini || (playerMode == .expanded && landscape))
    }

    func handleFullscreenRequest(_ request: Any) {
        let wantLandscape = (request as? Bool) ?? !landscape
        if wantLandscape && playerMode != .expanded { setMode(.expanded) }
        if wantLandscape != landscape || OrientationController.isForced {
            OrientationController.force(landscape: wantLandscape)
        }
    }

    private var inBackground = false

    /// Lecture en arrière-plan : iOS met la vidéo en pause quand l'app passe en
    /// arrière-plan ; on mémorise qu'elle jouait, puis on la relance.
    func setBackground(_ value: Bool) {
        guard value != inBackground, playerMode != .closed else { inBackground = value; return }
        inBackground = value
        player.evaluateJavaScript("window.__flux && window.__flux.setBackground(\(value))")
        guard value else { return }
        for delay in [0.5, 1.2, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.inBackground else { return }
                self.player.evaluateJavaScript("window.__flux && window.__flux.resumeIfInterrupted()")
            }
        }
    }
}

/// Affiche une vue web existante (elle est créée une seule fois par AppModel).
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ webView: WKWebView, context: Context) {}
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
            app.openInBrowser(url)
        } else if role == .browser, let css = body["topColor"] as? String,
                  let color = Self.parseCSSColor(css) {
            app.topColor = color
        }
    }

    /// « rgb(15, 15, 15) » ou « rgba(…) » → Color
    static func parseCSSColor(_ css: String) -> Color? {
        let numbers = css
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .compactMap(Double.init)
        guard numbers.count >= 3 else { return nil }
        return Color(red: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255)
    }

    @objc func pullToRefresh(_ sender: UIRefreshControl) {
        webView?.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { sender.endRefreshing() }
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
                app?.openInBrowser(url)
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
            else if isInternal(url) { (role == .browser ? webView : app?.browser)?.load(URLRequest(url: url)) }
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
enum OrientationController {
    /// Orientations autorisées, lues par AppDelegate.
    static var allowed: UIInterfaceOrientationMask = .allButUpsideDown
    private(set) static var isForced = false

    static func force(landscape: Bool) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        isForced = landscape
        let mask: UIInterfaceOrientationMask = landscape ? .landscape : .portrait
        allowed = mask
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            NSLog("[Flux] Rotation refusée : %@", String(describing: error))
        }
        if !landscape {
            // Une fois revenu en portrait, on rend la rotation automatique.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard !isForced else { return }
                allowed = .allButUpsideDown
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}
