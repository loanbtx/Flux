import SwiftUI
import UIKit

/// Commandes du lecteur en plein écran, façon app YouTube :
/// - toucher : affiche / masque les commandes
/// - double-toucher à gauche / à droite : recule / avance de 10 s (les appuis se cumulent)
/// - balayer vers le bas : quitte le plein écran
/// - barre de lecture large, facile à attraper au doigt, avec le temps visé au-dessus
///
/// Disposition :
/// - en haut : réduire (mini-lecteur), titre, vitesse, sous-titres, réglages ;
/// - au centre : −10 s, lecture/pause, +10 s (symétrique, lecture au milieu) ;
/// - en bas : temps, vidéo suivante, quitter le plein écran, barre de lecture.
struct PlayerOverlay: View {
    @ObservedObject var model: PlayerModel
    var onExit: () -> Void
    var onMinimize: () -> Void

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubTime: Double?
    @State private var seekFlash: SeekFlash?
    @State private var dragDown: CGFloat = 0
    @State private var panel: Panel?

    enum Panel { case settings, quality, speed, captions }

    struct SeekFlash: Equatable {
        var forward: Bool
        var seconds: Int
        var id = UUID()
    }

    var body: some View {
        ZStack {
            gestureLayer
            seekFlashView
            if controlsVisible {
                controls
                    .transition(.opacity)
            }
            if let panel {
                panelLayer(panel)
                    .transition(.opacity)
            }
        }
        .offset(y: dragDown * 0.4)
        .animation(.easeOut(duration: 0.2), value: controlsVisible)
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: panel)
        .onAppear { showControls() }
        .onChange(of: model.isPaused) { _, paused in
            if paused { showControls(autoHide: false) } else { scheduleHide() }
        }
    }

    // MARK: Gestes

    private var gestureLayer: some View {
        GeometryReader { geo in
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    let forward = location.x > geo.size.width / 2
                    model.seek(by: forward ? 10 : -10)
                    Haptics.tap()
                    let previous = seekFlash?.forward == forward ? (seekFlash?.seconds ?? 0) : 0
                    seekFlash = SeekFlash(forward: forward, seconds: previous + 10)
                    let flash = seekFlash
                    Task {
                        try? await Task.sleep(for: .milliseconds(900))
                        if seekFlash == flash { withAnimation { seekFlash = nil } }
                    }
                }
                .onTapGesture {
                    if controlsVisible { withAnimation { controlsVisible = false } } else { showControls() }
                }
                .gesture(
                    DragGesture(minimumDistance: 15)
                        .onChanged { value in
                            let dy = value.translation.height
                            if dy > 0, dy > abs(value.translation.width) { dragDown = dy }
                        }
                        .onEnded { value in
                            let isSwipeDown = value.translation.height > 90 &&
                                value.translation.height > abs(value.translation.width)
                            withAnimation(.easeOut(duration: 0.2)) { dragDown = 0 }
                            if isSwipeDown { onExit() }
                        }
                )
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var seekFlashView: some View {
        if let flash = seekFlash {
            GeometryReader { geo in
                VStack(spacing: 6) {
                    Image(systemName: flash.forward ? "forward.fill" : "backward.fill")
                        .font(.title2)
                    Text("\(flash.seconds) s")
                        .font(.headline.monospacedDigit())
                }
                .foregroundStyle(.white)
                .frame(width: 120, height: 120)
                .background(.black.opacity(0.35), in: Circle())
                .position(x: flash.forward ? geo.size.width * 0.8 : geo.size.width * 0.2,
                          y: geo.size.height / 2)
                .allowsHitTesting(false)
            }
            .transition(.opacity)
        }
    }

    // MARK: Commandes

    private var controls: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.6), location: 0),
                .init(color: .clear, location: 0.28),
                .init(color: .clear, location: 0.62),
                .init(color: .black.opacity(0.7), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                centerButtons
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .foregroundStyle(.white)
        .buttonStyle(PressableStyle())
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            iconButton("chevron.down", size: 20, label: "Réduire en mini-lecteur") { onMinimize() }
            Text(model.title)
                .font(.headline)
                .lineLimit(1)
                .padding(.leading, 4)
            Spacer(minLength: 16)
            // Vitesse : accès direct, la valeur actuelle reste visible.
            Button { openPanel(.speed) } label: {
                Text(model.rate == 1 ? "1×" : String(format: "%g×", model.rate))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(.white.opacity(model.rate == 1 ? 0.15 : 0.3), in: Capsule())
                    .frame(minWidth: 52, minHeight: 52)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Vitesse de lecture : \(PlayerModel.rateLabel(model.rate))")
            // Sous-titres : toucher = activer / couper ; appui long = choisir la langue.
            iconButton(model.track != nil ? "captions.bubble.fill" : "captions.bubble", size: 20,
                       label: model.track != nil ? "Couper les sous-titres" : "Activer les sous-titres") {
                model.toggleCaptions(); Haptics.select(); bump()
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in openPanel(.captions) })
            .disabled(model.tracks.isEmpty)
            .opacity(model.tracks.isEmpty ? 0.35 : 1)
            iconButton("gearshape", size: 20, label: "Réglages") { openPanel(.settings) }
        }
    }

    private var centerButtons: some View {
        HStack(spacing: 56) {
            iconButton("gobackward.10", size: 28, label: "Reculer de 10 secondes") {
                model.seek(by: -10); Haptics.tap(); bump()
            }
            Button {
                model.togglePlay(); bump()
            } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 36))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 76, height: 76)
                    .background(.black.opacity(0.35), in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(model.isPaused ? "Lecture" : "Pause")
            iconButton("goforward.10", size: 28, label: "Avancer de 10 secondes") {
                model.seek(by: 10); Haptics.tap(); bump()
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("\(PlayerModel.timeLabel(scrubTime ?? model.time)) / \(PlayerModel.timeLabel(model.duration))")
                    .font(.subheadline.monospacedDigit())
                if model.isAd {
                    Text("Pub en cours de saut…")
                        .font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.yellow.opacity(0.85), in: Capsule())
                        .foregroundStyle(.black)
                        .padding(.leading, 8)
                }
                Spacer()
                iconButton("forward.end.fill", size: 18, label: "Vidéo suivante") { model.next(); bump() }
                iconButton("arrow.down.right.and.arrow.up.left", size: 18, label: "Quitter le plein écran") { onExit() }
            }
            ScrubBar(
                time: scrubTime ?? model.time,
                duration: model.duration,
                onChange: { t in scrubTime = t; showControls(autoHide: false) },
                onCommit: { t in
                    model.seek(to: t)
                    scrubTime = nil
                    scheduleHide()
                }
            )
        }
    }

    // MARK: Réglages (panneau flottant à droite, à portée du pouce)

    private func openPanel(_ p: Panel) {
        hideTask?.cancel()
        Haptics.select()
        panelOpenedFromSettings = false
        withAnimation { panel = p }
    }

    private func closePanel() {
        withAnimation { panel = nil }
        scheduleHide()
    }

    private func panelLayer(_ p: Panel) -> some View {
        ZStack(alignment: .trailing) {
            // Toucher en dehors du panneau le ferme.
            Color.black.opacity(0.3)
                .ignoresSafeArea()
                .onTapGesture { closePanel() }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    if p != .settings && panelOpenedFromSettings {
                        Button { withAnimation { panel = .settings } } label: {
                            Image(systemName: "chevron.left").font(.headline)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Retour")
                    }
                    Text(panelTitle(p))
                        .font(.headline)
                        .padding(.leading, p == .settings ? 8 : 0)
                    Spacer()
                    Button { closePanel() } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.15), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Fermer")
                }
                .padding(.leading, 8).padding(.trailing, 4).padding(.top, 4)

                // Le panneau épouse son contenu, et ne défile que s'il est trop haut.
                ViewThatFits(in: .vertical) {
                    panelList(p)
                    ScrollView { panelList(p) }
                }
            }
            .frame(width: 300)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, .dark)
            .padding(.vertical, 12)
            .padding(.trailing, 12)
            .transition(.move(edge: .trailing))
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private func panelList(_ p: Panel) -> some View {
        VStack(spacing: 0) { panelContent(p) }
            .padding(.bottom, 8)
    }

    /// Le panneau a été ouvert depuis « Réglages » (et non par un raccourci) : il a un retour.
    @State private var panelOpenedFromSettings = false

    private func panelTitle(_ p: Panel) -> String {
        switch p {
        case .settings: "Réglages"
        case .quality: "Qualité"
        case .speed: "Vitesse"
        case .captions: "Sous-titres"
        }
    }

    private func goTo(_ p: Panel) {
        panelOpenedFromSettings = true
        withAnimation { panel = p }
    }

    @ViewBuilder
    private func panelContent(_ p: Panel) -> some View {
        switch p {
        case .settings:
            if !model.qualities.isEmpty {
                row(icon: "slider.horizontal.3", title: "Qualité",
                    detail: PlayerModel.qualityLabel(model.quality), chevron: true) { goTo(.quality) }
            }
            row(icon: "speedometer", title: "Vitesse",
                detail: PlayerModel.rateLabel(model.rate), chevron: true) { goTo(.speed) }
            if !model.tracks.isEmpty {
                row(icon: "captions.bubble", title: "Sous-titres",
                    detail: model.tracks.first { $0.code == model.track }?.name ?? "Désactivés",
                    chevron: true) { goTo(.captions) }
            }
        case .quality:
            ForEach(model.qualities, id: \.self) { q in
                row(title: PlayerModel.qualityLabel(q), checked: q == model.quality) {
                    model.setQuality(q); Haptics.select(); closePanel()
                }
            }
        case .speed:
            speedGrid
        case .captions:
            row(title: "Désactivés", checked: model.track == nil) {
                model.setCaptions(nil); Haptics.select(); closePanel()
            }
            ForEach(model.tracks) { t in
                row(title: t.name, checked: t.code == model.track) {
                    model.setCaptions(t.code); Haptics.select(); closePanel()
                }
            }
        }
    }

    /// Vitesses en grille de pastilles : tout est visible d'un coup, sans faire défiler.
    private var speedGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(model.rates, id: \.self) { r in
                let selected = r == model.rate
                Button {
                    model.setRate(r); Haptics.select(); closePanel()
                } label: {
                    Text(String(format: "%g×", r))
                        .font(.subheadline.weight(selected ? .bold : .regular).monospacedDigit())
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(selected ? Color.white : Color.white.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(selected ? Color.black : Color.white)
                }
                .accessibilityLabel(PlayerModel.rateLabel(r))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func row(icon: String? = nil, title: String, detail: String? = nil,
                     checked: Bool = false, chevron: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).frame(width: 24)
                } else {
                    Image(systemName: "checkmark").font(.subheadline.weight(.bold))
                        .frame(width: 24).opacity(checked ? 1 : 0)
                }
                Text(title).fontWeight(checked ? .semibold : .regular)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .font(.body)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func iconButton(_ name: String, size: CGFloat, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    // MARK: Affichage des commandes

    private func showControls(autoHide: Bool = true) {
        withAnimation { controlsVisible = true }
        if autoHide { scheduleHide() } else { hideTask?.cancel() }
    }

    /// Relance le délai de masquage après une action.
    private func bump() { showControls(autoHide: !model.isPaused) }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled, !model.isPaused, scrubTime == nil, panel == nil {
                withAnimation { controlsVisible = false }
            }
        }
    }
}

/// Bouton qui s'enfonce légèrement sous le doigt.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Retours haptiques.
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
}

/// Barre de lecture : zone tactile haute (44 pt) pour une fine barre visible.
/// Pendant le glissement, la barre grossit et le temps visé s'affiche au-dessus du doigt.
struct ScrubBar: View {
    var time: Double
    var duration: Double
    var onChange: (Double) -> Void
    var onCommit: (Double) -> Void

    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = duration > 0 ? min(max(time / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                    .frame(height: isDragging ? 8 : 4)
                Capsule().fill(.red)
                    .frame(width: width * progress, height: isDragging ? 8 : 4)
                Circle().fill(.red)
                    .frame(width: isDragging ? 22 : 14, height: isDragging ? 22 : 14)
                    .offset(x: width * progress - (isDragging ? 11 : 7))
                if isDragging {
                    Text(PlayerModel.timeLabel(time))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.black.opacity(0.75), in: Capsule())
                        .fixedSize()
                        .position(x: min(max(width * progress, 36), width - 36), y: -18)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging { Haptics.tap() }
                        isDragging = true
                        onChange(fraction(value.location.x, width) * duration)
                    }
                    .onEnded { value in
                        isDragging = false
                        onCommit(fraction(value.location.x, width) * duration)
                    }
            )
            .animation(.easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Position de lecture")
        .accessibilityValue(PlayerModel.timeLabel(time))
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? Double(min(max(x / width, 0), 1)) : 0
    }
}
