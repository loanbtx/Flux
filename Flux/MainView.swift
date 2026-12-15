import SwiftUI

/// Écran principal : le fil en fond, et le lecteur par-dessus.
///
/// Le lecteur a trois états (fermé, déplié, mini) mais une seule mise en page continue,
/// calculée par `PlayerLayout` à partir d'un avancement `p` (1 = déplié, 0 = mini).
/// Pendant un geste, `p` suit le doigt ; au relâchement, un ressort finit le trajet.
///
/// Pour que ce soit fluide, la vue web du lecteur garde toujours la même taille :
/// on la rétrécit seulement à l'affichage (échelle + masque), sans que YouTube ait à
/// recalculer sa page à chaque image.
struct ContentView: View {
    @ObservedObject var app: AppModel
    // Sur iPhone, une hauteur « compacte » veut dire que le téléphone est à l'horizontale.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        // Zone extérieure : lit les marges (barre d'état, barre d'accueil) ;
        // zone intérieure : tout l'écran.
        let _ = perfHit("ContentView")
        GeometryReader { outer in
            let insets = outer.safeAreaInsets
            GeometryReader { geo in
                let layout = PlayerLayout(size: geo.size, insets: insets, landscape: isLandscape,
                                          mode: app.playerMode, drag: app.drag)
                ZStack(alignment: .topLeading) {
                    Color.black
                    feed(layout, insets: insets)
                    // Au repos (lecteur déplié), le fil disparaît sous un voile noir plein écran :
                    // une seule surface à l'écran. Il ne réapparaît, en retrait, que pendant le geste.
                    // (Le voile n'est pas réduit avec le fil, sinon ses bords restent visibles.)
                    Color.black
                        .opacity(app.playerMode == .closed || layout.fullscreen ? 0 : pow(layout.feedRecede, 4))
                        .allowsHitTesting(false)
                    if app.playerMode != .closed {
                        playerLayer(layout, insets: insets)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Color.black
                        .opacity(app.veil ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .onChange(of: geo.size) { _, _ in app.containerDidResize() }
            }
            .ignoresSafeArea()
        }
        .onAppear { app.setLandscape(isLandscape) }
        .onChange(of: isLandscape) { _, value in app.setLandscape(value) }
        // L'app perd la main (centre de contrôle, autre app…) : on note si la vidéo jouait.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            app.setBackground(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            app.setBackground(false)
        }
        // Lecture régulière de l'état du lecteur tant qu'il est ouvert.
        .task(id: "\(app.playerMode)-\(app.isFullscreen)") {
            guard app.playerMode != .closed else { return }
            while !Task.isCancelled {
                await app.playerModel.refresh()
                try? await Task.sleep(for: .milliseconds(app.isFullscreen ? 400 : 1000))
            }
        }
    }

    // MARK: Fil

    /// Le fil (natif) recule (plus petit, plus sombre) quand le lecteur se déplie ;
    /// on aperçoit son bord en haut, sous la barre d'état.
    private func feed(_ layout: PlayerLayout, insets: EdgeInsets) -> some View {
        let recede = app.playerMode == .closed ? 0 : layout.feedRecede
        return ZStack(alignment: .top) {
            Color(uiColor: .systemBackground)
            // Le fil garde ses propres marges (barre d'état, barre d'accueil).
            NativeRoot(router: app.router, session: app.session, actions: app.actions,
                       miniVisible: app.playerMode == .mini)
                // La zone parente ignore les marges de l'écran : on les rend au fil,
                // pour que ses barres passent sous la barre d'état avec leur flou.
                .safeAreaPadding(insets)
            Color.black
                .opacity(0.4 * recede)
                .allowsHitTesting(false)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .scaleEffect(1 - 0.08 * recede, anchor: .top)
        .offset(y: max(0, insets.top - 10) * recede)
        .opacity(layout.fullscreen ? 0 : 1)
        .allowsHitTesting(app.playerMode != .expanded)
    }

    // MARK: Lecteur

    private func playerLayer(_ layout: PlayerLayout, insets: EdgeInsets) -> some View {
        ZStack(alignment: .topLeading) {
            cardBackground(layout)

            if !layout.fullscreen {
                MiniPlayerBar(
                    model: app.playerModel,
                    fallbackTitle: app.nowPlaying?.title ?? "",
                    thumbWidth: layout.thumb.width,
                    onExpand: { app.expand() },
                    onClose: { app.closePlayer() },
                    onDragChanged: miniDragChanged,
                    onDragEnded: { app.endMiniDrag(translation: $0, predicted: $1) }
                )
                .frame(width: layout.bar.width, height: layout.bar.height)
                .offset(x: layout.bar.minX, y: layout.bar.minY)
                .opacity(layout.miniOpacity)
                .allowsHitTesting(app.playerMode == .mini)
            }

            // Découpe faite par Core Animation (hauteur + coins d'un calque) : un masque
            // SwiftUI forçait à redessiner toute la vue web à chaque image du geste.
            ClippedHost(content: app.playerContainer, contentSize: layout.webSize,
                        corner: layout.maskCorner,
                        cover: layout.pageCover, coverTop: layout.videoHeight)
                .frame(width: layout.webSize.width, height: layout.maskHeight)
                .scaleEffect(layout.webScale, anchor: .topLeading)
                .offset(x: layout.webOrigin.x, y: layout.webOrigin.y)
                .allowsHitTesting(app.playerMode == .expanded)

            if layout.fullscreen {
                FullscreenControls(model: app.playerModel, insets: insets,
                                   onExit: { app.exitFullscreen() },
                                   onMinimize: { app.minimize() })
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        // Mini-lecteur tiré vers le bas : il descend et s'efface.
        .offset(y: app.playerMode == .mini ? app.miniDismiss : 0)
        .opacity(app.playerMode == .mini ? 1 - min(app.miniDismiss / 140, 0.8) : 1)
    }

    /// Fond du lecteur : la carte blanche du lecteur déplié se transforme en
    /// barre flottante translucide pour le mini-lecteur.
    private func cardBackground(_ layout: PlayerLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: layout.cardCorner, style: .continuous)
        // La carte reste blanche et opaque pendant presque tout le geste (sinon le fil se voit
        // à travers, mêlé à la page) ; elle ne devient la barre translucide qu'à la fin.
        let solid = layout.cardSolid
        return ZStack {
            if solid < 1 {
                shape.fill(.regularMaterial)
                    .opacity(1 - solid)
            }
            shape.fill(layout.fullscreen ? Color.black : Color.white)
                .opacity(solid)
        }
        // Ombre seulement sur le mini-lecteur posé : pendant le mouvement elle coûte cher.
        .shadow(color: .black.opacity(layout.p < 0.02 ? 0.16 : 0), radius: layout.p < 0.02 ? 14 : 0, y: 6)
        .frame(width: layout.card.width, height: layout.card.height)
        .offset(x: layout.card.minX, y: layout.card.minY)
    }

    private func miniDragChanged(_ dy: CGFloat) {
        if dy < 0 && !isLandscape {
            app.drag = -dy
            app.miniDismiss = 0
        } else {
            app.drag = 0
            app.miniDismiss = max(0, dy)
        }
    }
}

// MARK: - Mise en page du lecteur

/// Toutes les positions du lecteur pour un avancement `p` entre le mini-lecteur (0)
/// et le lecteur déplié (1). En plein écran, la vidéo occupe tout l'écran.
struct PlayerLayout {
    /// Hauteur de la barre d'onglets du fil (au-dessus de la barre d'accueil).
    static let pivotBarHeight: CGFloat = 49
    static let barHeight: CGFloat = 64
    static let barMargin: CGFloat = 8
    static let thumbPadding: CGFloat = 7
    static let cardCorner: CGFloat = 16
    static let barCorner: CGFloat = 18
    static let thumbCorner: CGFloat = 9

    let size: CGSize
    let fullscreen: Bool
    /// 1 = lecteur déplié, 0 = mini-lecteur.
    let p: CGFloat
    /// Barre du mini-lecteur et vignette vidéo à l'intérieur.
    let bar: CGRect
    let thumb: CGRect
    /// Fond du lecteur (carte blanche ↔ barre flottante).
    let card: CGRect
    let cardCorner: CGFloat
    /// Vue web du lecteur : taille réelle, puis position, échelle et masque à l'affichage.
    let webSize: CGSize
    let webOrigin: CGPoint
    let webScale: CGFloat
    /// Hauteur visible de la page et arrondi, en points de la page (avant l'échelle).
    let maskHeight: CGFloat
    let maskCorner: CGFloat

    /// Le contenu du mini-lecteur (titre, boutons) disparaît vite quand on le déplie.
    var miniOpacity: Double { Double(max(0, 1 - p * 2.5)) }
    /// Carte blanche opaque (1) ou barre translucide du mini-lecteur (0) : bascule sur la fin.
    var cardSolid: CGFloat { fullscreen ? 1 : min(1, p * 2.5) }
    /// Hauteur de la vidéo dans la page du lecteur (en points de la page).
    var videoHeight: CGFloat { webSize.width * 9 / 16 }
    /// Voile blanc sur la page sous la vidéo : dès qu'on tire le lecteur, titre et commentaires
    /// s'effacent (sinon on les voit rétrécis dans une colonne, à côté du fil).
    var pageCover: CGFloat { fullscreen ? 0 : min(1, (1 - p) * 6) }
    var feedRecede: CGFloat { fullscreen ? 0 : p }

    init(size: CGSize, insets: EdgeInsets, landscape: Bool, mode: AppModel.PlayerMode, drag: CGFloat) {
        self.size = size
        let width = size.width, height = size.height

        // Mini-lecteur : barre flottante au-dessus de la barre d'onglets de YouTube.
        let side = landscape ? max(insets.leading, insets.trailing) : 0
        let barWidth = min(width - 2 * (Self.barMargin + side), landscape ? 520 : .infinity)
        let barY = height - insets.bottom - Self.pivotBarHeight - Self.barHeight - Self.barMargin
        bar = CGRect(x: (width - barWidth) / 2, y: barY, width: barWidth, height: Self.barHeight)
        let thumbHeight = Self.barHeight - 2 * Self.thumbPadding
        thumb = CGRect(x: bar.minX + Self.thumbPadding, y: bar.minY + Self.thumbPadding,
                       width: thumbHeight * 16 / 9, height: thumbHeight)

        fullscreen = landscape && mode == .expanded
        if fullscreen {
            p = 1
            card = CGRect(origin: .zero, size: size)
            cardCorner = 0
            webSize = size
            webOrigin = .zero
            webScale = 1
            maskHeight = height
            maskCorner = 0
            return
        }

        // Lecteur déplié : collé sous la barre d'état, sans coins arrondis au repos ;
        // les coins apparaissent dès que le geste commence.
        let top = insets.top
        let expanded = CGRect(x: 0, y: top, width: width, height: height - top)
        // À l'horizontale, seul le mini-lecteur existe hors plein écran : la vidéo
        // remplit alors une vue au format 16:9.
        webSize = landscape ? CGSize(width: width, height: width * 9 / 16) : expanded.size

        let travel = max(1, thumb.minY - top)
        switch mode {
        case .expanded: p = clamp(1 - drag / travel)
        case .mini: p = landscape ? 0 : clamp(drag / travel)
        case .closed: p = 0
        }

        let miniScale = thumb.width / webSize.width
        webScale = lerp(miniScale, 1, p)
        webOrigin = CGPoint(x: lerp(thumb.minX, 0, p), y: lerp(thumb.minY, top, p))
        // La page sous la vidéo (déjà voilée de blanc) est entièrement coupée avant que la carte
        // ne devienne la barre translucide (p < 0,4) : il ne reste que la vidéo.
        maskHeight = lerp(webSize.width * 9 / 16, webSize.height, clamp((p - 0.4) / 0.6))
        let restCorner = Self.cardCorner * min(1, (1 - p) * 6)
        maskCorner = lerp(Self.thumbCorner, restCorner, p) / webScale
        card = CGRect(x: lerp(bar.minX, expanded.minX, p),
                      y: lerp(bar.minY, expanded.minY, p),
                      width: lerp(bar.width, expanded.width, p),
                      height: lerp(bar.height, expanded.height, p))
        cardCorner = lerp(Self.barCorner, restCorner, p)
    }
}

/// Affiche une vue UIKit de taille fixe (`contentSize`), coupée par la taille de cet
/// hôte et arrondie : tout est fait par les calques, sans redessin de la vue web.
/// `Animatable` : SwiftUI recalcule l'arrondi à chaque image des animations.
struct ClippedHost: UIViewRepresentable, Animatable {
    let content: UIView
    let contentSize: CGSize
    var corner: CGFloat
    /// Voile blanc posé sur la page sous `coverTop` (0 = invisible, 1 = opaque).
    var cover: CGFloat
    var coverTop: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(corner, cover) }
        set { corner = newValue.first; cover = newValue.second }
    }

    func makeUIView(context: Context) -> UIView {
        let clip = UIView()
        clip.clipsToBounds = true
        clip.layer.cornerCurve = .continuous
        content.autoresizingMask = []
        clip.addSubview(content)
        let veil = UIView()
        veil.backgroundColor = .white
        veil.isUserInteractionEnabled = false
        veil.alpha = 0
        veil.tag = Self.veilTag
        clip.addSubview(veil)
        return clip
    }

    func updateUIView(_ clip: UIView, context: Context) {
        let frame = CGRect(origin: .zero, size: contentSize)
        if content.frame != frame { content.frame = frame }
        if clip.layer.cornerRadius != corner { clip.layer.cornerRadius = corner }
        if let veil = clip.viewWithTag(Self.veilTag) {
            let veilFrame = CGRect(x: 0, y: coverTop, width: contentSize.width,
                                   height: max(0, contentSize.height - coverTop))
            if veil.frame != veilFrame { veil.frame = veilFrame }
            let alpha = min(max(cover, 0), 1)
            if veil.alpha != alpha { veil.alpha = alpha }
            veil.isHidden = alpha <= 0.001
        }
    }

    private static let veilTag = 0xF1A5
}

private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
private func clamp(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }

// MARK: - Mini-lecteur

/// Mini-lecteur flottant : la vidéo (vue web posée par-dessus, à gauche), le titre,
/// le temps, lecture/pause et fermer.
/// Toucher = déplier ; pousser vers le haut = le lecteur suit le doigt et se déplie ;
/// tirer vers le bas = fermer.
struct MiniPlayerBar: View {
    @ObservedObject var model: PlayerModel
    var fallbackTitle: String
    var thumbWidth: CGFloat
    var onExpand: () -> Void
    var onClose: () -> Void
    var onDragChanged: (CGFloat) -> Void
    var onDragEnded: (_ translation: CGFloat, _ predicted: CGFloat) -> Void

    var body: some View {
        let _ = perfHit("MiniPlayerBar")
        HStack(spacing: 0) {
            Color.clear.frame(width: PlayerLayout.thumbPadding + thumbWidth)   // la vidéo est dessinée par-dessus
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title.isEmpty ? (fallbackTitle.isEmpty ? "Chargement…" : fallbackTitle) : model.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if model.duration > 0 {
                    Text("\(PlayerModel.timeLabel(model.time)) / \(PlayerModel.timeLabel(model.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { model.togglePlay() } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 21))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 46, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(model.isPaused ? "Lecture" : "Pause")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 46, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fermer le lecteur")
        }
        .padding(.trailing, 4)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .overlay(alignment: .bottom) {
            // Progression de la vidéo, fine ligne en bas de la barre.
            GeometryReader { geo in
                let fraction = model.duration > 0 ? min(model.time / model.duration, 1) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.12))
                    Capsule().fill(.red).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 2)
            .padding(.horizontal, PlayerLayout.barCorner)
            .padding(.bottom, 1)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onExpand)
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { onDragChanged($0.translation.height) }
                .onEnded { onDragEnded($0.translation.height, $0.predictedEndTranslation.height) }
        )
    }
}

/// Commandes natives du plein écran, affichées dès que la page a une vidéo.
struct FullscreenControls: View {
    @ObservedObject var model: PlayerModel
    var insets: EdgeInsets
    var onExit: () -> Void
    var onMinimize: () -> Void

    var body: some View {
        if model.hasVideo {
            PlayerOverlay(model: model, onExit: onExit, onMinimize: onMinimize)
                // Les commandes évitent la Dynamic Island et la barre d'accueil.
                .safeAreaPadding(EdgeInsets(top: 0, leading: insets.leading,
                                            bottom: insets.bottom, trailing: insets.trailing))
        }
    }
}
