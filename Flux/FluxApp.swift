import SwiftUI
import AVFoundation

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationController.allowed
    }
}

@main
struct FluxApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    init() {
        // Le son joue même quand le bouton silencieux de l'iPhone est activé.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    // Sur iPhone, une hauteur « compacte » veut dire que le téléphone est à l'horizontale.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var app = AppModel()
    @State private var dragY: CGFloat = 0

    private var isLandscape: Bool { verticalSizeClass == .compact }
    private var mode: AppModel.PlayerMode { app.playerMode }
    private var fullscreen: Bool { isLandscape && mode == .expanded }

    /// Hauteur de la barre d'onglets de YouTube en bas du fil.
    private let pivotBarHeight: CGFloat = 48
    private let miniHeight: CGFloat = 64

    var body: some View {
        // Zone extérieure : lit les marges (barre d'état, barre d'accueil) ;
        // zone intérieure : tout l'écran.
        GeometryReader { outer in
          let insets = outer.safeAreaInsets
          GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                // Fil
                (isLandscape ? Color.black : app.topColor)
                WebViewHost(webView: app.browser)
                    .padding(.top, isLandscape ? 0 : insets.top)

                if mode != .closed {
                    if mode == .expanded && !fullscreen {
                        Color.white   // bande sous la barre d'état
                            .frame(height: insets.top)
                    }
                    if mode == .mini {
                        MiniPlayerBar(model: app.playerModel,
                                      videoWidth: miniHeight * 16 / 9,
                                      onExpand: { app.expand() },
                                      onClose: { app.closePlayer() })
                            .frame(width: size.width, height: miniHeight)
                            .offset(y: miniY(size, insets))
                            .transition(.opacity)
                    }
                    WebViewHost(webView: app.player)
                        .frame(width: playerFrame(size, insets).width,
                               height: playerFrame(size, insets).height)
                        .clipShape(RoundedRectangle(cornerRadius: mode == .mini ? 6 : 0))
                        .offset(x: playerFrame(size, insets).minX,
                                y: playerFrame(size, insets).minY + (mode == .expanded && !fullscreen ? dragY : 0))
                        .allowsHitTesting(mode == .expanded)

                    if mode == .expanded && !fullscreen {
                        minimizeHandle
                            .offset(x: 8, y: insets.top + 6 + dragY)
                    }
                    if fullscreen && app.playerModel.hasVideo {
                        PlayerOverlay(model: app.playerModel) {
                            OrientationController.force(landscape: false)
                        }
                        // Les commandes évitent la Dynamic Island et la barre d'accueil.
                        .safeAreaPadding(EdgeInsets(top: 0, leading: insets.leading,
                                                    bottom: insets.bottom, trailing: insets.trailing))
                    }
                }
            }
          }
          .ignoresSafeArea()
        }
        .statusBarHidden(isLandscape)
        .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
        .onAppear { app.setLandscape(isLandscape) }
        .onChange(of: isLandscape) { _, value in app.setLandscape(value) }
        // « inactive » arrive avant la coupure du son par iOS : on note l'état dès ce moment.
        .onChange(of: scenePhase) { _, phase in app.setBackground(phase != .active) }
        // Lecture régulière de l'état du lecteur tant qu'il est ouvert.
        .task(id: "\(mode)-\(fullscreen)") {
            guard mode != .closed else { return }
            while !Task.isCancelled {
                await app.playerModel.refresh()
                try? await Task.sleep(for: .milliseconds(fullscreen ? 400 : 1000))
            }
        }
    }

    private func miniY(_ size: CGSize, _ insets: EdgeInsets) -> CGFloat {
        size.height - insets.bottom - pivotBarHeight - miniHeight
    }

    private func playerFrame(_ size: CGSize, _ insets: EdgeInsets) -> CGRect {
        switch mode {
        case .mini:
            return CGRect(x: 0, y: miniY(size, insets), width: miniHeight * 16 / 9, height: miniHeight)
        case .expanded where isLandscape:
            return CGRect(origin: .zero, size: size)
        default:
            return CGRect(x: 0, y: insets.top, width: size.width, height: size.height - insets.top)
        }
    }

    /// Bouton ⌄ en haut à gauche du lecteur déplié (réduit en mini-lecteur),
    /// qu'on peut aussi tirer vers le bas.
    private var minimizeHandle: some View {
        Button { app.minimize() } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.45), in: Circle())
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Réduire le lecteur")
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { v in dragY = max(0, v.translation.height) }
                .onEnded { v in
                    let minimize = v.translation.height > 80
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { dragY = 0 }
                    if minimize { app.minimize() }
                }
        )
    }
}

/// Mini-lecteur en bas de l'écran : la vidéo (vue web placée par-dessus, à gauche),
/// le titre, lecture/pause et fermer. Toucher = déplier ; balayer vers le haut = déplier ;
/// balayer vers le bas = fermer.
struct MiniPlayerBar: View {
    @ObservedObject var model: PlayerModel
    var videoWidth: CGFloat
    var onExpand: () -> Void
    var onClose: () -> Void

    @State private var dragY: CGFloat = 0

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: videoWidth)   // la vidéo est dessinée par-dessus
            Text(model.title.isEmpty ? "Chargement…" : model.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8)
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 22))
                    .frame(width: 48, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(model.isPaused ? "Lecture" : "Pause")
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 48, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fermer le lecteur")
        }
        .foregroundStyle(.primary)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) {
            // Progression de la vidéo
            GeometryReader { geo in
                Rectangle().fill(.red)
                    .frame(width: model.duration > 0 ? geo.size.width * min(model.time / model.duration, 1) : 0,
                           height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onExpand)
        .offset(y: max(dragY, -20))
        .opacity(1 - Double(max(0, dragY)) / 120)
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { v in dragY = v.translation.height }
                .onEnded { v in
                    let dy = v.translation.height
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { dragY = 0 }
                    if dy > 50 { onClose() } else if dy < -30 { onExpand() }
                }
        )
    }
}
