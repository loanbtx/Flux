import SwiftUI
import WebKit

/// État de l'app : les deux vues web (le fil et le lecteur), le mode du lecteur,
/// l'orientation, et les gestes qui font passer le lecteur d'un état à l'autre.
@MainActor
final class AppModel: ObservableObject {
    static let home = URL(string: "https://m.youtube.com/")!

    enum PlayerMode { case closed, expanded, mini }

    @Published private(set) var playerMode: PlayerMode = .closed { didSet { chromeChanged() } }
    @Published private(set) var isLandscape = false { didSet { chromeChanged() } }
    @Published private(set) var topColor: Color = .white
    @Published private(set) var topIsDark = false { didSet { chromeChanged() } }

    /// Geste en cours, en points :
    /// - lecteur déplié : distance tirée vers le bas (vers le mini-lecteur) ;
    /// - mini-lecteur : distance poussée vers le haut (vers le lecteur déplié).
    @Published var drag: CGFloat = 0
    /// Mini-lecteur tiré vers le bas pour le fermer.
    @Published var miniDismiss: CGFloat = 0
    /// Voile noir posé pendant une rotation, le temps que la page se remette en place.
    @Published private(set) var veil = false

    /// Prévient le contrôleur racine qu'il faut relire le style de la barre d'état.
    var onChromeChange: (() -> Void)?

    let browser: WKWebView
    let player: WKWebView
    /// Conteneur de la vue web du lecteur : c'est lui qui porte le geste « tirer vers le bas ».
    let playerContainer = UIView()
    let playerModel = PlayerModel()

    private let browserController: WebController
    private let playerController: WebController
    private var playerPan: PlayerPan?
    private var rulesReady = false
    private var pendingVideo: URL?
    private var veilTask: Task<Void, Never>?

    /// Ressort commun à toutes les transitions du lecteur.
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)

    init() {
        browserController = WebController(role: .browser)
        playerController = WebController(role: .player)
        browser = Self.makeWebView(controller: browserController)
        player = Self.makeWebView(controller: playerController)
        browser.scrollView.backgroundColor = .white
        // La vue du lecteur est placée à la main : pas de marges automatiques d'iOS.
        player.scrollView.contentInsetAdjustmentBehavior = .never
        player.backgroundColor = .black
        player.isOpaque = true
        playerModel.webView = player
        player.frame = playerContainer.bounds
        player.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerContainer.addSubview(player)
        browserController.app = self
        playerController.app = self

        let refresh = UIRefreshControl()
        refresh.tintColor = .gray
        refresh.addTarget(browserController, action: #selector(WebController.pullToRefresh(_:)), for: .valueChanged)
        browser.scrollView.refreshControl = refresh

        playerPan = PlayerPan(webView: player, host: playerContainer, app: self)
        OrientationController.onExitRequested = { [weak self] in self?.exitFullscreen() }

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
        // La page garde le thème clair de YouTube, quel que soit le thème de l'iPhone.
        webView.overrideUserInterfaceStyle = .light
        #if DEBUG
        webView.isInspectable = true
        #endif
        controller.webView = webView
        return webView
    }

    // MARK: Barre d'état et barre d'accueil

    var isFullscreen: Bool { isLandscape && playerMode == .expanded }
    var statusBarHidden: Bool { isLandscape }
    /// Texte blanc dans la barre d'état : au-dessus du lecteur déplié (fond noir)
    /// ou d'un haut de page sombre.
    var lightStatusBar: Bool { playerMode == .expanded || topIsDark }

    private func chromeChanged() { onChromeChange?() }

    func setTopColor(red: Double, green: Double, blue: Double) {
        topColor = Color(red: red, green: green, blue: blue)
        let luminance = 0.299 * red + 0.587 * green + 0.114 * blue
        let dark = luminance < 0.5
        if dark != topIsDark { topIsDark = dark }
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

    func expand() {
        guard playerMode != .closed else { return }
        setMode(.expanded)
    }

    func minimize() {
        guard playerMode != .closed else { return }
        if OrientationController.isForced { OrientationController.force(landscape: false) }
        setMode(.mini)
    }

    func closePlayer() {
        if OrientationController.isForced { OrientationController.force(landscape: false) }
        player.evaluateJavaScript("window.__flux && window.__flux.pauseAll()")
        setMode(.closed)
        // On vide la page une fois le lecteur sorti de l'écran.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.playerMode == .closed else { return }
            self.player.load(URLRequest(url: URL(string: "about:blank")!))
        }
    }

    private func setMode(_ mode: PlayerMode) {
        withAnimation(Self.spring) {
            playerMode = mode
            drag = 0
            miniDismiss = 0
        }
        applyFill()
    }

    // MARK: Gestes

    /// Le lecteur déplié se tire vers le bas seulement en portrait.
    var canDragPlayer: Bool { playerMode == .expanded && !isLandscape }

    /// Fin du geste sur le lecteur déplié : au-delà d'un tiers du chemin
    /// (ou lancé assez vite), il se range en mini-lecteur.
    func endPlayerDrag(translation: CGFloat, velocity: CGFloat) {
        if translation > 140 || (translation > 30 && velocity > 700) {
            minimize()
        } else {
            withAnimation(Self.spring) { drag = 0 }
        }
    }

    /// Fin du geste sur le mini-lecteur : vers le haut = déplier, vers le bas = fermer.
    func endMiniDrag(translation: CGFloat, predicted: CGFloat) {
        if !isLandscape && (translation < -80 || predicted < -220) {
            expand()
        } else if translation > 50 || predicted > 160 {
            closePlayer()
        } else {
            withAnimation(Self.spring) { drag = 0; miniDismiss = 0 }
        }
    }

    // MARK: Orientation / plein écran

    func setLandscape(_ value: Bool) {
        guard value != isLandscape else { return }
        isLandscape = value
        browserController.setFill(false)
        if playerMode == .expanded { showVeil() }
        drag = 0
        applyFill()
    }

    func exitFullscreen() {
        guard isLandscape || OrientationController.isForced else { return }
        OrientationController.force(landscape: false)
    }

    /// La vidéo remplit toute la vue du lecteur en plein écran, et en mini-lecteur
    /// quand l'iPhone est à l'horizontale.
    private func applyFill() {
        playerController.setFill(isLandscape && playerMode != .closed)
    }

    /// Appelé quand l'écran change de taille : la page du lecteur recalcule sa mise en page.
    func containerDidResize() {
        player.evaluateJavaScript("window.__flux && window.__flux.relayout()")
    }

    /// Noir pendant la rotation, puis fondu une fois la page remise en place.
    private func showVeil() {
        veilTask?.cancel()
        veil = true
        veilTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.veil = false }
        }
    }

    func handleFullscreenRequest(_ request: Any) {
        let wantLandscape = (request as? Bool) ?? !isLandscape
        if wantLandscape && playerMode != .expanded { setMode(.expanded) }
        if wantLandscape != isLandscape || OrientationController.isForced {
            OrientationController.force(landscape: wantLandscape)
        }
    }

    // MARK: Arrière-plan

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

/// Geste « tirer la vidéo vers le bas » sur le lecteur déplié : le lecteur suit le doigt
/// et rétrécit vers le mini-lecteur. Il ne démarre que sur la vidéo et vers le bas ;
/// le reste de la page défile normalement.
///
/// Il est posé sur un conteneur autour de la vue web, pas sur la vue web elle-même :
/// WebKit retient les gestes posés sur la vue web (ou dedans) le temps que la page traite
/// le toucher, et finit par les annuler. Pas non plus sur la vue racine : il y bloquerait
/// les touchers des boutons SwiftUI.
@MainActor
final class PlayerPan: NSObject, UIGestureRecognizerDelegate {
    private weak var webView: WKWebView?
    private weak var app: AppModel?
    private let pan: UIPanGestureRecognizer

    init(webView: WKWebView, host: UIView, app: AppModel) {
        self.webView = webView
        self.app = app
        pan = UIPanGestureRecognizer()
        super.init()
        pan.addTarget(self, action: #selector(handle(_:)))
        pan.delegate = self
        host.addGestureRecognizer(pan)
    }

    @objc private func handle(_ g: UIPanGestureRecognizer) {
        guard let app else { return }
        let dy = g.translation(in: nil).y
        switch g.state {
        case .changed:
            // Un peu de résistance si on remonte au-dessus du point de départ.
            app.drag = dy >= 0 ? dy : dy / 4
        case .ended:
            app.endPlayerDrag(translation: dy, velocity: g.velocity(in: nil).y)
        case .cancelled, .failed:
            app.endPlayerDrag(translation: 0, velocity: 0)
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pan, let app, app.canDragPlayer, let webView else { return false }
        let v = pan.velocity(in: nil)
        let location = pan.location(in: webView)
        let videoBottom = webView.bounds.width * 9 / 16 + 24
        let onVideo = location.x >= 0 && location.x <= webView.bounds.width
            && location.y >= 0 && location.y < videoBottom
        return onVideo && v.y > 0 && v.y > abs(v.x) * 1.2
    }

    // Les gestes internes de la vue web (touchers transmis à la page) ne bloquent pas celui-ci.
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other !== webView?.scrollView.panGestureRecognizer
    }

    // Le défilement de la page attend que ce geste ait renoncé.
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other === webView?.scrollView.panGestureRecognizer
    }
}
