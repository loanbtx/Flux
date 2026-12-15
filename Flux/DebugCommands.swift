#if DEBUG
import Foundation

/// Commandes de test de l'interface native (versions Debug seulement),
/// envoyées par un fichier `Documents/flux-command.js` qui commence par `//native `.
extension AppModel {
    func debugCommand(_ command: String) async -> String {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "state":
            let info: [String: Any] = [
                "tab": router.tab.rawValue,
                "paths": router.paths.mapValues { $0.count }.reduce(into: [String: Int]()) { $0[$1.key.rawValue] = $1.value },
                "player": "\(playerMode)",
                "nowPlaying": nowPlaying?.id ?? "",
                "title": playerModel.title,
                "time": Int(playerModel.time),
                "paused": playerModel.isPaused,
                "signedIn": session.signedIn.map { $0 ? "oui" : "non" } ?? "?",
                "landscape": isLandscape,
                "feeds": FeedModel.debugCounts,
                "sheet": router.webSheet?.url.absoluteString ?? ""
            ]
            let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
            return data.map { String(decoding: $0, as: UTF8.self) } ?? "?"
        case "tab":
            guard let tab = Router.Tab(rawValue: arg) else { return "onglet inconnu" }
            router.select(tab)
            return "ok"
        case "search":
            router.tab = .search
            router.pendingSearch = arg
            return "ok"
        case "play":
            var v = YT.Video(id: arg, title: "Test")
            v.thumbnail = URL(string: "https://i.ytimg.com/vi/\(arg)/hqdefault.jpg")
            play(v)
            return "ok"
        case "channel":
            router.push(.channel(id: arg, title: nil))
            return "ok"
        case "back":
            if !router.paths[router.tab, default: []].isEmpty { router.paths[router.tab]?.removeLast() }
            return "ok"
        case "route":
            guard let url = URL(string: arg) else { return "adresse invalide" }
            route(url)
            return "ok"
        case "raw":
            do {
                let json = try await YouTubeAPI.shared.browseRaw(arg)
                let data = try JSONSerialization.data(withJSONObject: json)
                let path = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("raw.json")
                try data.write(to: path)
                return "écrit \(data.count) octets"
            } catch { return "erreur \(error)" }
        case "minimize": minimize(); return "ok"
        case "expand": expand(); return "ok"
        case "close": closePlayer(); return "ok"
        case "sheet":
            router.webSheet = nil
            return "ok"
        default:
            return "commande inconnue"
        }
    }
}
#endif
