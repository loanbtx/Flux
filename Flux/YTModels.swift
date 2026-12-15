import Foundation

/// Données du fil natif, extraites des réponses de l'API interne de YouTube
/// (celle qu'utilise le site mobile).
enum YT {
    struct Video: Identifiable, Hashable, Sendable {
        let id: String              // identifiant de la vidéo
        var title: String
        var channel: String?
        var channelId: String?
        var avatar: URL?
        var thumbnail: URL?
        var duration: String?       // « 4:06 », ou nil pour un direct
        var meta: String?           // « 1,5 M de vues • il y a 2 ans »
        var playlistId: String?     // mix ou playlist : la lecture enchaîne
        var badge: String?          // « Mix », « Playlist », « EN DIRECT »…
        var isLive = false

        var watchURL: URL {
            var c = URLComponents(string: "https://m.youtube.com/watch")!
            c.queryItems = [URLQueryItem(name: "v", value: id)]
            if let playlistId { c.queryItems?.append(URLQueryItem(name: "list", value: playlistId)) }
            return c.url!
        }
    }

    struct Short: Identifiable, Hashable, Sendable {
        let id: String
        var title: String
        var thumbnail: URL?
        var views: String?
    }

    struct Channel: Identifiable, Hashable, Sendable {
        let id: String              // UC…
        var title: String
        var avatar: URL?
        var detail: String?         // abonnés, @pseudo…
    }

    enum Item: Identifiable, Hashable, Sendable {
        case video(Video)
        case shorts([Short])
        case channel(Channel)

        var id: String {
            switch self {
            case .video(let v): return "v-" + v.id + (v.playlistId ?? "")
            case .shorts(let s): return "s-" + (s.first?.id ?? "") + "-\(s.count)"
            case .channel(let c): return "c-" + c.id
            }
        }
    }

    struct Page: Sendable {
        var items: [Item] = []
        var continuation: String?
        /// `true` / `false` si la réponse dit si on est connecté.
        var loggedOut: Bool?
        var visitorData: String?
        /// Message affiché par YouTube quand il n'y a rien (« Connectez-vous… »).
        var emptyMessage: String?
    }

    struct ChannelTab: Hashable, Sendable {
        let title: String
        let params: String?
        let selected: Bool
    }

    struct ChannelHeader: Sendable {
        var title: String
        var avatar: URL?
        var banner: URL?
        var lines: [String]          // « @pseudo », « 40 M d'abonnés • 446 vidéos »
        var tabs: [ChannelTab]
    }

    struct Account: Sendable, Equatable {
        var name: String
        var handle: String?
        var photo: URL?
    }

    enum Destination: Sendable {
        case video(id: String, playlistId: String?)
        case channel(id: String)
        case playlist(id: String)
        case other
    }
}
