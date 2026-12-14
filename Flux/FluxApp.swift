import SwiftUI
import AVFoundation

/// Point d'entrée de l'app.
///
/// L'app passe par UIKit (et non par `App` de SwiftUI) pour une seule raison :
/// piloter la barre d'état (texte blanc au-dessus du lecteur, noir au-dessus du fil)
/// et la barre d'accueil (masquée en plein écran), ce que SwiftUI ne permet pas.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Le son joue même quand le bouton silencieux de l'iPhone est activé.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // Les fenêtres gardées par l'ancienne version (SwiftUI pur) font planter l'app
        // au démarrage : on les supprime pour repartir sur une fenêtre neuve.
        for session in application.openSessions
        where session.configuration.delegateClass != SceneDelegate.self {
            application.requestSceneSessionDestruction(session, options: nil)
        }
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationController.allowed
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = RootController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

/// Contrôleur racine : affiche l'interface SwiftUI et règle les barres système
/// d'après l'état de l'app.
final class RootController: UIHostingController<ContentView> {
    private let app: AppModel

    init() {
        let app = AppModel()
        self.app = app
        super.init(rootView: ContentView(app: app))
        view.backgroundColor = .black
        app.onChromeChange = { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25) { self.setNeedsStatusBarAppearanceUpdate() }
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
            self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        app.lightStatusBar ? .lightContent : .darkContent
    }
    override var prefersStatusBarHidden: Bool { app.statusBarHidden }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { app.isFullscreen }
    // En plein écran, un premier balayage depuis le bas ne quitte pas l'app par erreur.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        app.isFullscreen ? .bottom : []
    }
}
