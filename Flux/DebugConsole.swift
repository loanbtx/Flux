#if DEBUG
import Foundation
import WebKit

/// Outils de test, présents uniquement dans les versions Debug.
///
/// - Mode muet : `defaults write com.perso.flux FluxTestMute -bool YES`
///   (via `xcrun simctl spawn <appareil> defaults write …`) coupe le son de toutes les vidéos.
/// - Console : un fichier `Documents/flux-command.js` déposé dans le conteneur de l'app
///   est exécuté dans la page, puis supprimé ; le résultat part dans les logs `[Flux]`.
enum DebugConsole {
    static func configure(_ controller: WKUserContentController) {
        if UserDefaults.standard.bool(forKey: "FluxTestMute") {
            controller.addUserScript(WKUserScript(
                source: "window.__fluxTestMute = true;",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
            NSLog("[Flux] Mode test muet actif")
        }
    }

    private static var timer: Timer?

    /// Ajoute une ligne à Documents/flux-log.txt (journal des pubs détectées).
    static func appendLog(_ line: String) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("flux-log.txt")
        let stamped = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(stamped.utf8))
            try? handle.close()
        } else {
            try? stamped.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// `target` renvoie la vue web visée : le fil par défaut, le lecteur si le
    /// fichier commence par `//player`.
    /// Un fichier qui commence par `//native ` est une commande pour l'app elle-même
    /// (onglet, recherche, état…), pour les tests de l'interface native.
    static func start(target: @escaping (String) -> WKWebView?,
                      native: @escaping @MainActor (String) async -> String) {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("flux-command.js")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard let js = try? String(contentsOf: file, encoding: .utf8) else { return }
            if js.hasPrefix("//native ") {
                try? FileManager.default.removeItem(at: file)
                let command = String(js.dropFirst("//native ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                Task { @MainActor in
                    let text = await native(command)
                    NSLog("[Flux] commande %@ → %@", command, text)
                    try? text.write(to: file.deletingLastPathComponent().appendingPathComponent("flux-result.txt"),
                                    atomically: true, encoding: .utf8)
                }
                return
            }
            guard let webView = MainActor.assumeIsolated({ target(js.hasPrefix("//player") ? "player" : "browser") })
            else { return }
            try? FileManager.default.removeItem(at: file)
            webView.evaluateJavaScript(js) { result, error in
                let text = "\(result.map { String(describing: $0) } ?? "nil") \(error.map { String(describing: $0) } ?? "")"
                NSLog("[Flux] console → %@", text)
                try? text.write(to: file.deletingLastPathComponent().appendingPathComponent("flux-result.txt"),
                                atomically: true, encoding: .utf8)
            }
        }
    }
}
#endif
