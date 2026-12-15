import Foundation
import WebKit

/// État du lecteur YouTube lu dans la page, et commandes envoyées au lecteur.
@MainActor
final class PlayerModel: ObservableObject {
    struct Track: Identifiable, Hashable, Decodable {
        let code: String
        let name: String
        var id: String { code }
    }

    private struct State: Decodable {
        var ok: Bool
        var onWatch: Bool
        var t: Double?
        var d: Double?
        var paused: Bool?
        var rate: Double?
        var inAd: Bool?
        var title: String?
        var qualities: [String]?
        var quality: String?
        var tracks: [Track]?
        var track: String?
        var rates: [Double]?
    }

    @Published private(set) var hasVideo = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPaused = true
    @Published private(set) var isAd = false
    @Published private(set) var title = ""
    @Published private(set) var qualities: [String] = []
    @Published private(set) var quality = ""
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var track: String?
    @Published private(set) var rates: [Double] = []
    @Published private(set) var rate: Double = 1

    weak var webView: WKWebView?

    /// Nouvelle vidéo demandée : titre connu tout de suite, compteurs remis à zéro.
    func setPlaceholderTitle(_ text: String) {
        title = text
        time = 0
        duration = 0
    }

    /// Relit l'état du lecteur dans la page.
    func refresh() async {
        guard let webView,
              let json = try? await webView.evaluateJavaScript(
                "window.__flux ? window.__flux.playerState() : '{\"ok\":false,\"onWatch\":false}'"
              ) as? String,
              let state = try? JSONDecoder().decode(State.self, from: Data(json.utf8))
        else { return }

        // On ne touche qu'aux valeurs qui changent : chaque écriture redessine l'interface.
        set(\.hasVideo, state.ok && state.onWatch)
        guard state.ok else { return }
        set(\.time, state.t ?? 0)
        set(\.duration, state.d ?? 0)
        set(\.isPaused, state.paused ?? true)
        set(\.isAd, state.inAd ?? false)
        set(\.title, state.title ?? "")
        set(\.qualities, (state.qualities ?? []).filter { $0 != "auto" })
        set(\.quality, state.quality ?? "")
        set(\.tracks, state.tracks ?? [])
        set(\.track, state.track)
        set(\.rates, state.rates ?? [])
        set(\.rate, state.rate ?? 1)
    }

    private func set<V: Equatable>(_ key: ReferenceWritableKeyPath<PlayerModel, V>, _ value: V) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    // MARK: Commandes

    func togglePlay() { send("toggle"); isPaused.toggle() }
    func seek(to t: Double) { send("seekTo", t); time = t }
    func seek(by dt: Double) { send("seekBy", dt); time = max(0, min(time + dt, duration)) }
    func setQuality(_ q: String) { send("quality", q); quality = q }
    func setCaptions(_ code: String?) {
        send("captions", code)
        track = code
        if let code { lastTrack = code }
    }

    /// Dernière langue de sous-titres choisie, reprise par le bouton CC.
    private var lastTrack: String?

    /// Bouton CC : active les sous-titres (dernière langue choisie, sinon celle de
    /// l'iPhone, sinon la première), ou les coupe.
    func toggleCaptions() {
        if track != nil { setCaptions(nil); return }
        let language = Locale.current.language.languageCode?.identifier ?? "fr"
        let pick = tracks.first { $0.code == lastTrack }
            ?? tracks.first { $0.code.hasPrefix(language) }
            ?? tracks.first
        if let pick { setCaptions(pick.code) }
    }
    func setRate(_ r: Double) { send("rate", r); rate = r }
    func next() { send("next") }

    private func send(_ name: String, _ arg: Any? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: [name, arg ?? NSNull()]),
              let args = String(data: data, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.__flux && window.__flux.playerCmd.apply(null, \(args));")
    }

    // MARK: Libellés

    static func qualityLabel(_ q: String) -> String {
        let labels = ["highres": "4320p", "hd2880": "2880p", "hd2160": "2160p (4K)", "hd1440": "1440p",
                      "hd1080": "1080p", "hd720": "720p", "large": "480p", "medium": "360p",
                      "small": "240p", "tiny": "144p", "auto": "Auto"]
        return labels[q] ?? q
    }

    static func rateLabel(_ r: Double) -> String {
        r == 1 ? "Normale" : String(format: "%gx", r)
    }

    static func timeLabel(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}
