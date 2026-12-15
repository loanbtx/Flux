import SwiftUI
import WebKit

/// État de l'app : le fil natif (onglets, compte), la vue web du lecteur, le mode
/// du lecteur, l'orientation, et les gestes qui font passer le lecteur d'un état à l'autre.
@MainActor
final class AppModel: ObservableObject {
    static let home = URL(string: "https://m.youtube.com/")!

    enum PlayerMode { case closed, expanded, mini }

    @Published private(set) var playerMode: PlayerMode = .closed { didSet { chromeChanged(); updateCompact() } }
    @Published private(set) var isLandscape = false { didSet { chromeChanged() } }

    /// Geste en cours, en points :
    /// - lecteur déplié : distance tirée vers le bas (vers le mini-lecteur) ;
    /// - mini-lecteur : distance poussée vers le haut (vers le lecteur déplié).
    @Published var drag: CGFloat = 0 { didSet { updateCompact() } }
    /// Mini-lecteur tiré vers le bas pour le fermer.
    @Published var miniDismiss: CGFloat = 0
    /// Voile noir posé pendant une rotation, le temps que la page se remette en place.
    @Published private(set) var veil = false

    /// Prévient le contrôleur racine qu'il faut relire le style de la barre d'état.
    var onChromeChange: (() -> Void)?

    let player: WKWebView
    /// Conteneur de la vue web du lecteur : c'est lui qui porte le geste « tirer vers le bas ».
    let playerContainer = UIView()
    let playerModel = PlayerModel()

    // Fil natif. Objets séparés : les écrans du fil n'observent pas l'état du lecteur,
    // qui change à chaque image pendant un geste.
    let router = Router()
    let session = SessionModel()
    let actions = FluxActions()

    /// Vidéo en cours, connue avant que la page du lecteur soit chargée : sa vignette
    /// remplit le lecteur pendant le chargement, son titre s'affiche dans le mini-lecteur.
    @Published private(set) var nowPlaying: YT.Video?
    private let placeholder = UIImageView()
    private var placeholderTask: Task<Void, Never>?

    private let playerController: WebController
    private var playerPan: PlayerPan?
    /// Un panneau de YouTube (commentaires, Mix…) couvre la page du lecteur.
    var playerPanelOpen = false
    private var rulesReady = false
    private var pendingVideo: URL?
    private var veilTask: Task<Void, Never>?

    /// Ressort commun à toutes les transitions du lecteur.
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.86)

    init() {
        playerController = WebController(role: .player)
        player = Self.makeWebView(controller: playerController)
        // La vue du lecteur est placée à la main : pas de marges automatiques d'iOS.
        player.scrollView.contentInsetAdjustmentBehavior = .never
        player.backgroundColor = .black
        player.isOpaque = true
        playerModel.webView = player
        player.frame = playerContainer.bounds
        player.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerContainer.addSubview(player)
        playerController.app = self

        // Vignette posée sur la vidéo pendant le chargement de la page du lecteur.
        placeholder.contentMode = .scaleAspectFill
        placeholder.clipsToBounds = true
        placeholder.backgroundColor = .black
        placeholder.isUserInteractionEnabled = false
        placeholder.alpha = 0
        playerContainer.addSubview(placeholder)

        actions.play = { [weak self] in self?.play($0) }
        actions.playShort = { [weak self] short in
            var v = YT.Video(id: short.id, title: short.title)
            v.thumbnail = short.thumbnail
            self?.play(v)
        }
        actions.openURL = { [weak self] in self?.route($0) }
        Task { await session.refresh() }

        playerPan = PlayerPan(webView: player, host: playerContainer, app: self)
        // Pas de rebond en haut de la page : il ouvrait un trou noir entre la vidéo et la carte.
        // Tirer vers le bas depuis le haut de la page réduit le lecteur (voir PlayerPan).
        player.scrollView.bounces = false
        OrientationController.onExitRequested = { [weak self] in self?.exitFullscreen() }

        #if DEBUG
        DebugConsole.start(target: { [weak self] _ in self?.player },
                           native: { [weak self] command in await self?.debugCommand(command) ?? "pas d'app" })
        #endif

        // Les règles de blocage réseau doivent être prêtes avant le premier chargement.
        ContentBlocker.install(on: [player.configuration.userContentController]) { [weak self] in
            guard let self else { return }
            rulesReady = true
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
    /// Texte blanc dans la barre d'état au-dessus du lecteur déplié (fond noir).
    var lightStatusBar: Bool { playerMode == .expanded }

    private func chromeChanged() { onChromeChange?() }

    /// Lecteur pas entièrement déplié (geste en cours ou mini-lecteur) : la page retire la bande
    /// blanche arrondie du bas de la vidéo, qui sinon resterait sous la vignette.
    /// Un seul appel à la page par changement d'état, pas à chaque image du geste.
    private var compact = false
    private func updateCompact() {
        let value = playerMode != .expanded || drag > 0
        guard value != compact else { return }
        compact = value
        player.evaluateJavaScript("document.documentElement.classList.toggle('flux-compact', \(value))")
    }
    /// Nouvelle page chargée : elle ne connaît pas encore l'état du lecteur.
    func reapplyCompact() {
        player.evaluateJavaScript("document.documentElement.classList.toggle('flux-compact', \(compact))")
    }

    // MARK: Lecteur

    /// Vidéo touchée dans le fil natif.
    func play(_ video: YT.Video) {
        nowPlaying = video
        playerModel.setPlaceholderTitle(video.title)
        showPlaceholder(video.thumbnail)
        openVideo(video.watchURL)
    }

    /// Vidéo ouverte par une adresse (lien dans la page du lecteur, feuille web).
    func openVideo(_ url: URL) {
        NSLog("[Flux] ouvre la vidéo %@", url.absoluteString)
        var url = url
        // Un Short s'ouvre comme une vidéo normale dans le lecteur.
        if url.path.hasPrefix("/shorts/") {
            url = URL(string: "https://m.youtube.com/watch?v=\(url.lastPathComponent)")!
        }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value
        if let id, id != nowPlaying?.id {
            // Ouverte sans passer par le fil : vignette standard de la vidéo.
            nowPlaying = YT.Video(id: id, title: "")
            playerModel.setPlaceholderTitle("")
            showPlaceholder(URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"))
        }
        if rulesReady { player.load(URLRequest(url: url)) } else { pendingVideo = url }
        setMode(.expanded)
    }

    /// Lien vers autre chose qu'une vidéo (chaîne, playlist…), depuis la page du lecteur
    /// ou une feuille web : on demande à YouTube ce que c'est, puis on l'ouvre dans le fil natif.
    func route(_ url: URL) {
        let host = url.host?.lowercased() ?? ""
        if host == "youtu.be" || url.path.hasPrefix("/watch") || url.path.hasPrefix("/shorts/") {
            openVideo(url); return
        }
        Task {
            switch await YouTubeAPI.shared.resolve(url) {
            case .video(let id, let list):
                var v = YT.Video(id: id, title: "")
                v.playlistId = list
                v.thumbnail = URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
                play(v)
            case .channel(let id):
                if playerMode == .expanded { minimize() }
                router.push(.channel(id: id, title: nil))
            case .playlist(let id):
                if playerMode == .expanded { minimize() }
                router.push(.browse(title: "Playlist", id: "VL" + id))
            case .other:
                if playerMode == .expanded { minimize() }
                router.webSheet = WebSheetRequest(url: url, isLogin: false)
            }
        }
    }

    // MARK: Vignette de chargement

    private func showPlaceholder(_ url: URL?) {
        placeholderTask?.cancel()
        layoutPlaceholder()
        placeholder.image = url.flatMap { ImageLoader.shared.cached($0) }
        placeholder.alpha = isLandscape ? 0 : 1
        guard let url else { return }
        placeholderTask = Task { [weak self] in
            if self?.placeholder.image == nil, let image = await ImageLoader.shared.image(for: url) {
                guard !Task.isCancelled else { return }
                self?.placeholder.image = image
            }
            // Filet de sécurité : la vignette ne reste jamais plus de 10 s.
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.hidePlaceholder()
        }
    }

    func hidePlaceholder() {
        guard placeholder.alpha > 0 else { return }
        placeholderTask?.cancel()
        UIView.animate(withDuration: 0.25) { self.placeholder.alpha = 0 }
    }

    /// Même place que la vidéo dans la page : en haut, au format 16:9.
    private func layoutPlaceholder() {
        let width = playerContainer.bounds.width > 0 ? playerContainer.bounds.width
            : (playerContainer.window?.bounds.width ?? UIScreen.main.bounds.width)
        placeholder.frame = CGRect(x: 0, y: 0, width: width, height: width * 9 / 16)
        placeholder.autoresizingMask = [.flexibleWidth]
    }

    /// Événement de la vidéo dans la page (lecture, pause…) : état relu tout de suite.
    func mediaEvent(_ type: String, ad: Bool) {
        if type == "playing" && !ad { hidePlaceholder() }
        Task { await playerModel.refresh() }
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
        nowPlaying = nil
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
        if value { placeholder.alpha = 0 }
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
        let inside = location.x >= 0 && location.x <= webView.bounds.width && location.y >= 0
        let onVideo = inside && location.y < videoBottom
        // Sous la vidéo (titre, carte…) : seulement si la page est tout en haut, sinon on la
        // laisse défiler, et pas quand un panneau de YouTube est ouvert (il se ferme lui-même).
        let scroll = webView.scrollView
        let atTop = scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
        let onPage = inside && atTop && !app.playerPanelOpen
        return (onVideo || onPage) && v.y > 0 && v.y > abs(v.x) * 1.2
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
