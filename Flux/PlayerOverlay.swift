import SwiftUI

/// Commandes du lecteur en plein écran, façon app YouTube :
/// - toucher : affiche / masque les commandes
/// - double-toucher à gauche / à droite : recule / avance de 10 s
/// - balayer vers le bas : quitte le plein écran
/// - barre de lecture large, facile à attraper au doigt
struct PlayerOverlay: View {
    @ObservedObject var model: PlayerModel
    var onExit: () -> Void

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
                panelView(panel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .offset(y: dragDown * 0.4)
        .animation(.easeOut(duration: 0.2), value: controlsVisible)
        .animation(.easeOut(duration: 0.2), value: panel)
        .onAppear { showControls() }
        .onChange(of: model.isPaused) { _, paused in
            if paused { showControls(autoHide: false) } else { scheduleHide() }
        }
        .statusBarHidden(true)
    }

    // MARK: Gestes

    private var gestureLayer: some View {
        GeometryReader { geo in
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { location in
                    let forward = location.x > geo.size.width / 2
                    model.seek(by: forward ? 10 : -10)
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
                        .font(.title)
                    Text("\(flash.seconds) s")
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(width: 130, height: 130)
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
                .init(color: .black.opacity(0.65), location: 0),
                .init(color: .clear, location: 0.3),
                .init(color: .clear, location: 0.6),
                .init(color: .black.opacity(0.75), location: 1)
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
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            iconButton("chevron.down", size: 22, label: "Quitter le plein écran") { onExit() }
            Text(model.title)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 12)
            captionsMenu
            settingsMenu
        }
    }

    private var centerButtons: some View {
        HStack(spacing: 64) {
            iconButton("gobackward.10", size: 30, label: "Reculer de 10 secondes") { model.seek(by: -10); bump() }
            Button {
                model.togglePlay(); bump()
            } label: {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 42))
                    .frame(width: 84, height: 84)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel(model.isPaused ? "Lecture" : "Pause")
            iconButton("goforward.10", size: 30, label: "Avancer de 10 secondes") { model.seek(by: 10); bump() }
            iconButton("forward.end.fill", size: 24, label: "Vidéo suivante") { model.next(); bump() }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            HStack {
                Text("\(PlayerModel.timeLabel(scrubTime ?? model.time)) / \(PlayerModel.timeLabel(model.duration))")
                    .font(.subheadline.monospacedDigit())
                if model.isAd {
                    Text("Pub en cours de saut…")
                        .font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.yellow.opacity(0.85), in: Capsule())
                        .foregroundStyle(.black)
                }
                Spacer()
                iconButton("arrow.down.right.and.arrow.up.left", size: 20, label: "Quitter le plein écran") { onExit() }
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

    // MARK: Réglages (panneau latéral)

    private var captionsMenu: some View {
        iconButton(model.track != nil ? "captions.bubble.fill" : "captions.bubble", size: 22,
                   label: "Sous-titres") { openPanel(.captions) }
            .disabled(model.tracks.isEmpty)
            .opacity(model.tracks.isEmpty ? 0.4 : 1)
    }

    private var settingsMenu: some View {
        iconButton("gearshape", size: 22, label: "Réglages") { openPanel(.settings) }
    }

    private func openPanel(_ p: Panel) {
        hideTask?.cancel()
        withAnimation { panel = p }
    }

    private func closePanel() {
        withAnimation { panel = nil }
        scheduleHide()
    }

    @ViewBuilder
    private func panelView(_ p: Panel) -> some View {
        ZStack(alignment: .trailing) {
            // Toucher en dehors du panneau le ferme.
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { closePanel() }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if p != .settings && p != .captions {
                        Button { withAnimation { panel = .settings } } label: {
                            Image(systemName: "chevron.left").font(.headline)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                    }
                    Text(panelTitle(p)).font(.headline)
                    Spacer()
                    Button { closePanel() } label: {
                        Image(systemName: "xmark").font(.headline)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Fermer")
                }
                .padding(.leading, 16).padding(.trailing, 8)

                Divider().overlay(.white.opacity(0.2))

                ScrollView {
                    VStack(spacing: 0) { panelRows(p) }
                }
            }
            .frame(width: 330)
            .frame(maxHeight: .infinity)
            .background(Color(white: 0.12).opacity(0.97))
            .foregroundStyle(.white)
        }
    }

    private func panelTitle(_ p: Panel) -> String {
        switch p {
        case .settings: "Réglages"
        case .quality: "Qualité"
        case .speed: "Vitesse de lecture"
        case .captions: "Sous-titres"
        }
    }

    @ViewBuilder
    private func panelRows(_ p: Panel) -> some View {
        switch p {
        case .settings:
            if !model.qualities.isEmpty {
                row(icon: "slider.horizontal.3", title: "Qualité",
                    detail: PlayerModel.qualityLabel(model.quality), chevron: true) {
                    withAnimation { panel = .quality }
                }
            }
            row(icon: "speedometer", title: "Vitesse",
                detail: PlayerModel.rateLabel(model.rate), chevron: true) {
                withAnimation { panel = .speed }
            }
            if !model.tracks.isEmpty {
                row(icon: "captions.bubble", title: "Sous-titres",
                    detail: model.tracks.first { $0.code == model.track }?.name ?? "Désactivés",
                    chevron: true) {
                    withAnimation { panel = .captions }
                }
            }
        case .quality:
            ForEach(model.qualities, id: \.self) { q in
                row(title: PlayerModel.qualityLabel(q), checked: q == model.quality) {
                    model.setQuality(q); closePanel()
                }
            }
        case .speed:
            ForEach(model.rates, id: \.self) { r in
                row(title: PlayerModel.rateLabel(r), checked: r == model.rate) {
                    model.setRate(r); closePanel()
                }
            }
        case .captions:
            row(title: "Désactivés", checked: model.track == nil) {
                model.setCaptions(nil); closePanel()
            }
            ForEach(model.tracks) { t in
                row(title: t.name, checked: t.code == model.track) {
                    model.setCaptions(t.code); closePanel()
                }
            }
        }
    }

    private func row(icon: String? = nil, title: String, detail: String? = nil,
                     checked: Bool = false, chevron: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let icon {
                    Image(systemName: icon).frame(width: 24)
                } else {
                    Image(systemName: "checkmark").frame(width: 24).opacity(checked ? 1 : 0)
                }
                Text(title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.white.opacity(0.6)) }
                if chevron { Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.6)) }
            }
            .font(.body)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// Barre de lecture : zone tactile haute (44 pt) pour une fine barre visible.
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
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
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
