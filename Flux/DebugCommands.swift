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
                "sheet": router.webSheet?.url.absoluteString ?? "",
                "webFrame": NSCoder.string(for: player.convert(player.bounds, to: nil)),
                "safeTop": player.window?.safeAreaInsets.top ?? -1,
                "drag": Double(drag),
                "panel": playerPanelOpen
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
        case "perf":
            if arg == "reset" { Perf.reset(); return "ok" }
            return Perf.report()
        case "minimize": minimize(); return "ok"
        case "expand": expand(); return "ok"
        case "exitfs": exitFullscreen(); return "ok"
        case "drag":
            // Fige le lecteur au milieu du geste (pour une capture) : « drag 300 », « drag 0 ».
            drag = CGFloat(Double(arg) ?? 0)
            return "ok"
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

#if DEBUG
import QuartzCore

/// Mesures de fluidité (versions Debug) : nombre de recalculs de chaque vue, et images
/// en retard (« saccades ») mesurées par l'écran lui-même. Lu par `//native perf`.
@MainActor
enum Perf {
    static var counts: [String: Int] = [:]
    static let monitor = FrameMonitor()

    static func report() -> String {
        let views = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        return monitor.report() + "\nrecalculs: " + views
    }

    static func reset() {
        counts = [:]
        monitor.reset()
    }
}

@MainActor
final class FrameMonitor: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0
    private var late = 0
    private var worst: CFTimeInterval = 0
    private var total: CFTimeInterval = 0

    func reset() {
        frames = 0; late = 0; worst = 0; total = 0; last = 0
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(step(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    @objc private func step(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard last > 0 else { return }
        let dt = l.timestamp - last
        let expected = l.targetTimestamp - l.timestamp
        frames += 1
        total += dt
        worst = max(worst, dt)
        if dt > max(expected, 1.0 / 120) * 1.5 { late += 1 }
    }

    func report() -> String {
        String(format: "images=%d retard=%d pire=%.1fms moyenne=%.1fms",
               frames, late, worst * 1000, frames > 0 ? total / Double(frames) * 1000 : 0)
    }
}
#endif

/// Compte un recalcul de vue (versions Debug seulement).
@MainActor @inline(__always)
func perfHit(_ name: String) {
    #if DEBUG
    Perf.counts[name, default: 0] += 1
    #endif
}
