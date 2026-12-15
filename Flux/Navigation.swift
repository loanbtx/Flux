import SwiftUI
import WebKit

/// Onglets et piles de navigation du fil natif.
@MainActor
final class Router: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case home, subscriptions, search, you
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: "Accueil"
            case .subscriptions: "Abonnements"
            case .search: "Recherche"
            case .you: "Vous"
            }
        }
        var icon: String {
            switch self {
            case .home: "house"
            case .subscriptions: "play.square.stack"
            case .search: "magnifyingglass"
            case .you: "person.crop.circle"
            }
        }
    }

    enum Route: Hashable {
        case channel(id: String, title: String?)
        case browse(title: String, id: String)
    }

    @Published var tab: Tab = .home
    @Published var paths: [Tab: [Route]] = [:]
    /// Incrémenté quand on touche l'onglet déjà ouvert : remonte en haut de la liste.
    @Published private(set) var scrollToTop: [Tab: Int] = [:]
    /// Recherche demandée depuis ailleurs (tests, liens) : l'écran Recherche la lance.
    @Published var pendingSearch: String?
    /// Page web ouverte en feuille (connexion, page que l'app ne sait pas afficher).
    @Published var webSheet: WebSheetRequest?

    func select(_ t: Tab) {
        if t == tab {
            if paths[t, default: []].isEmpty {
                scrollToTop[t, default: 0] += 1
            } else {
                paths[t] = []
            }
        } else {
            tab = t
        }
    }

    func push(_ route: Route) {
        paths[tab, default: []].append(route)
    }

    func path(for t: Tab) -> Binding<[Route]> {
        Binding(get: { self.paths[t, default: []] }, set: { self.paths[t] = $0 })
    }
}

struct WebSheetRequest: Identifiable {
    let id = UUID()
    let url: URL
    let isLogin: Bool
}

/// État du compte YouTube (connecté ou non, nom et photo).
@MainActor
final class SessionModel: ObservableObject {
    @Published private(set) var signedIn: Bool?
    @Published private(set) var account: YT.Account?
    /// Incrémenté après une connexion ou une déconnexion : les fils se rechargent.
    @Published private(set) var generation = 0

    func refresh() async {
        await YouTubeAPI.shared.forgetCookies()
        let signed = await YouTubeAPI.shared.isSignedIn()
        let account = signed ? await YouTubeAPI.shared.account() : nil
        if signed != signedIn || account != self.account {
            let changed = signedIn != nil && signed != signedIn
            signedIn = signed
            self.account = account
            if changed { generation += 1 }
        }
    }

    /// Déconnexion : on efface les cookies Google et YouTube des vues web.
    func signOut() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let targets = records.filter { r in
            ["youtube.com", "google.com", "google.fr"].contains { r.displayName.hasSuffix($0) }
        }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: targets)
        await refresh()
        generation += 1
    }
}

/// Actions disponibles partout dans le fil, sans observer l'état du lecteur
/// (sinon chaque image d'un geste redessinerait tout le fil).
@MainActor
final class FluxActions {
    var play: (YT.Video) -> Void = { _ in }
    var playShort: (YT.Short) -> Void = { _ in }
    /// Adresse YouTube quelconque (vidéo, chaîne…) : l'app choisit où l'ouvrir.
    var openURL: (URL) -> Void = { _ in }
}

private struct FluxActionsKey: EnvironmentKey {
    static let defaultValue: FluxActions? = nil
}

extension EnvironmentValues {
    var fluxActions: FluxActions? {
        get { self[FluxActionsKey.self] }
        set { self[FluxActionsKey.self] = newValue }
    }
}
