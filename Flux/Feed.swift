import SwiftUI

// MARK: - Chargement d'un fil

/// Un fil de vidéos : chargement, suite au défilement, actualisation.
@MainActor
final class FeedModel: ObservableObject {
    enum Source: Equatable {
        case browse(String, params: String? = nil)
        case search(String)
    }
    enum Phase: Equatable { case idle, loading, loaded, failed(String) }

    @Published private(set) var items: [YT.Item] = []
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var loadingMore = false
    @Published private(set) var emptyMessage: String?

    let source: Source
    private var continuation: String?

    #if DEBUG
    /// Nombre d'éléments par fil, lu par la commande de test `state`.
    static var debugCounts: [String: Int] = [:]
    private var debugKey: String {
        switch source {
        case .browse(let id, let params): return id + (params == nil ? "" : "+tab")
        case .search(let q): return "search:" + q
        }
    }
    #endif
    private var loadedGeneration = -1

    init(_ source: Source) { self.source = source }

    var canLoadMore: Bool { continuation != nil }

    /// Premier chargement (ou rechargement après une connexion).
    func loadIfNeeded(generation: Int = 0) async {
        guard phase == .idle || loadedGeneration != generation else { return }
        loadedGeneration = generation
        await reload()
    }

    func reload() async {
        if items.isEmpty { phase = .loading }
        do {
            let page: YT.Page
            switch source {
            case .browse(let id, let params): page = try await YouTubeAPI.shared.browse(id, params: params)
            case .search(let q): page = try await YouTubeAPI.shared.search(q)
            }
            withAnimation(.easeOut(duration: 0.2)) {
                items = page.items
                phase = .loaded
            }
            #if DEBUG
            Self.debugCounts[debugKey] = items.count
            #endif
            emptyMessage = page.emptyMessage
            continuation = page.continuation
            prefetch(page.items)
            // Fil d'accueil trop court (YouTube en envoie parfois 5) : on enchaîne.
            if items.count < 8 { await loadMore() }
        } catch {
            if items.isEmpty { phase = .failed(error.localizedDescription) }
        }
    }

    /// Première page déjà reçue par ailleurs (page de chaîne : en-tête + vidéos d'un coup).
    func seed(_ page: YT.Page) {
        items = page.items
        #if DEBUG
        Self.debugCounts[debugKey] = items.count
        #endif
        continuation = page.continuation
        emptyMessage = page.emptyMessage
        phase = .loaded
        loadedGeneration = 0
        prefetch(page.items)
    }

    func fail(_ message: String) {
        if items.isEmpty { phase = .failed(message) }
    }

    func loadMore() async {
        guard let token = continuation, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let endpoint: String
        if case .search = source { endpoint = "search" } else { endpoint = "browse" }
        guard let page = try? await YouTubeAPI.shared.continuation(token, endpoint: endpoint) else { return }
        let known = Set(items.map(\.id))
        items.append(contentsOf: page.items.filter { !known.contains($0.id) })
        #if DEBUG
        Self.debugCounts[debugKey] = items.count
        #endif
        continuation = page.continuation
        prefetch(page.items)
    }

    /// Le fil approche de la fin : on charge la suite avant d'y arriver.
    func itemAppeared(_ item: YT.Item) {
        guard continuation != nil, !loadingMore,
              let index = items.lastIndex(where: { $0.id == item.id }),
              index >= items.count - 5 else { return }
        Task { await loadMore() }
    }

    private func prefetch(_ items: [YT.Item]) {
        var urls: [URL] = []
        for item in items.prefix(8) {
            if case .video(let v) = item {
                if let t = v.thumbnail { urls.append(t) }
                if let a = v.avatar { urls.append(a) }
            }
        }
        ImageLoader.shared.prefetch(urls)
    }
}

// MARK: - Liste

/// Affiche un fil : grandes cartes (ou lignes compactes), étagères de Shorts,
/// chaînes. À l'horizontale, les vidéos se rangent en grille.
struct FeedList<Header: View>: View {
    @ObservedObject var model: FeedModel
    var style: VideoStyle = .card
    var scrollToTop: Int = 0
    var emptyTitle = "Rien à afficher"
    var emptyAction: AnyView? = nil
    /// Page qui ne contient que des Shorts (onglet d'une chaîne) : grille verticale.
    var shortsGrid = false
    @ViewBuilder var header: () -> Header

    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        let _ = perfHit("FeedList")
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id("top")
                header()
                content
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await model.reload() }
            .onChange(of: scrollToTop) { _, _ in
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("top", anchor: .top) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            SkeletonList(style: style)
        case .failed(let message):
            ContentUnavailableView {
                Label("Impossible de charger", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Réessayer") { Task { await model.reload() } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 60)
        case .loaded where model.items.isEmpty:
            ContentUnavailableView {
                Label(emptyTitle, systemImage: "play.rectangle.on.rectangle")
            } description: {
                Text(model.emptyMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            } actions: {
                if let emptyAction { emptyAction }
            }
            .padding(.top, 60)
        case .loaded:
            LazyVStack(spacing: style == .card ? 22 : 14) {
                ForEach(blocks) { block in
                    blockView(block)
                }
                if model.loadingMore || model.canLoadMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                        .onAppear { Task { await model.loadMore() } }
                }
            }
            .padding(.top, 8)
        }
    }

    /// À l'horizontale (ou sur grand écran), les vidéos passent en grille.
    private var wide: Bool { vSize == .compact || hSize == .regular }

    @ViewBuilder private func blockView(_ block: Block) -> some View {
        switch block.kind {
        case .videos(let videos):
            if wide && style == .card {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 18, alignment: .top)],
                          spacing: 22) {
                    ForEach(videos) { v in
                        VideoCard(video: v).onAppear { model.itemAppeared(.video(v)) }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                ForEach(videos) { v in
                    Group {
                        if style == .card { VideoCard(video: v) } else { VideoRow(video: v) }
                    }
                    .onAppear { model.itemAppeared(.video(v)) }
                }
            }
        case .shorts(let shorts):
            if shortsGrid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                    ForEach(shorts) { ShortTile(short: $0) }
                }
                .padding(.horizontal, 16)
                .onAppear { if let last = model.items.last { model.itemAppeared(last) } }
            } else {
                ShortsShelf(shorts: shorts)
            }
        case .channel(let c):
            ChannelRow(channel: c)
        }
    }

    // Les vidéos qui se suivent forment un bloc (grille à l'horizontale).
    private struct Block: Identifiable {
        enum Kind { case videos([YT.Video]), shorts([YT.Short]), channel(YT.Channel) }
        let id: String
        let kind: Kind
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var run: [YT.Video] = []
        func flush() {
            if let first = run.first { out.append(Block(id: "b-" + first.id, kind: .videos(run))) }
            run = []
        }
        for item in model.items {
            switch item {
            case .video(let v): run.append(v)
            case .shorts(let s): flush(); out.append(Block(id: item.id, kind: .shorts(s)))
            case .channel(let c): flush(); out.append(Block(id: item.id, kind: .channel(c)))
            }
        }
        flush()
        return out
    }
}

extension FeedList where Header == EmptyView {
    init(model: FeedModel, style: VideoStyle = .card, scrollToTop: Int = 0, emptyTitle: String = "Rien à afficher",
         emptyAction: AnyView? = nil) {
        self.init(model: model, style: style, scrollToTop: scrollToTop, emptyTitle: emptyTitle,
                  emptyAction: emptyAction, header: { EmptyView() })
    }
}

enum VideoStyle { case card, row }

// MARK: - Éléments

/// Grande carte : vignette arrondie, avatar, titre, chaîne et vues.
struct VideoCard: View {
    let video: YT.Video
    @Environment(\.fluxActions) private var actions
    @EnvironmentObject private var router: Router

    var body: some View {
        let _ = perfHit("VideoCard")
        Button { actions?.play(video) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Thumbnail(video: video, corner: 14)
                HStack(alignment: .top, spacing: 12) {
                    if let avatar = video.avatar {
                        Button { openChannel() } label: {
                            RemoteImage(avatar)
                                .frame(width: 36, height: 36)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(video.channelId == nil)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu { VideoMenu(video: video, openChannel: openChannel) } preview: {
            Thumbnail(video: video, corner: 0).frame(width: 340)
        }
    }

    private var subtitle: String {
        [video.channel, video.meta].compactMap { $0 }.joined(separator: " • ")
    }

    private func openChannel() {
        guard let id = video.channelId else { return }
        router.push(.channel(id: id, title: video.channel))
    }
}

/// Ligne compacte : petite vignette à gauche, texte à droite (pages de chaîne, historique).
struct VideoRow: View {
    let video: YT.Video
    @Environment(\.fluxActions) private var actions
    @EnvironmentObject private var router: Router

    var body: some View {
        Button { actions?.play(video) } label: {
            HStack(alignment: .top, spacing: 12) {
                Thumbnail(video: video, corner: 10)
                    .frame(width: 168)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let channel = video.channel {
                        Text(channel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let meta = video.meta {
                        Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            VideoMenu(video: video) {
                if let id = video.channelId { router.push(.channel(id: id, title: video.channel)) }
            }
        }
    }
}

struct Thumbnail: View {
    let video: YT.Video
    var corner: CGFloat

    var body: some View {
        RemoteImage(video.thumbnail)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if let label = video.duration ?? video.badge {
                    HStack(spacing: 3) {
                        if video.playlistId != nil { Image(systemName: "list.bullet") }
                        if video.isLive { Circle().fill(.red).frame(width: 6, height: 6) }
                        Text(label)
                    }
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .padding(7)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct VideoMenu: View {
    let video: YT.Video
    var openChannel: () -> Void
    @Environment(\.fluxActions) private var actions

    var body: some View {
        Button { actions?.play(video) } label: { Label("Lire", systemImage: "play.fill") }
        if video.channelId != nil {
            Button(action: openChannel) {
                Label("Aller sur la chaîne", systemImage: "person.crop.square")
            }
        }
        ShareLink(item: video.watchURL.absoluteString.replacingOccurrences(of: "m.youtube", with: "www.youtube")) {
            Label("Partager", systemImage: "square.and.arrow.up")
        }
        Button { UIPasteboard.general.string = "https://youtu.be/\(video.id)" } label: {
            Label("Copier le lien", systemImage: "link")
        }
    }
}

/// Étagère horizontale de Shorts.
struct ShortsShelf: View {
    let shorts: [YT.Short]
    @Environment(\.fluxActions) private var actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Shorts", systemImage: "play.rectangle.on.rectangle.fill")
                .font(.headline)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(shorts) { ShortTile(short: $0).frame(width: 140) }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Vignette verticale d'un Short, titre et vues par-dessus.
struct ShortTile: View {
    let short: YT.Short
    @Environment(\.fluxActions) private var actions

    var body: some View {
        Button { actions?.playShort(short) } label: {
            RemoteImage(short.thumbnail)
                .aspectRatio(9 / 16, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(short.title).font(.caption.weight(.semibold)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let views = short.views { Text(views).font(.caption2).opacity(0.85) }
                    }
                    .foregroundStyle(.white)
                    .shadow(radius: 3)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)],
                                               startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

struct ChannelRow: View {
    let channel: YT.Channel
    @EnvironmentObject private var router: Router

    var body: some View {
        Button { router.push(.channel(id: channel.id, title: channel.title)) } label: {
            HStack(spacing: 14) {
                RemoteImage(channel.avatar)
                    .frame(width: 60, height: 60)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title).font(.headline).foregroundStyle(.primary)
                    if let d = channel.detail {
                        Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Retour visuel immédiat au toucher : l'élément s'enfonce légèrement.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// Cartes grises qui pulsent pendant le premier chargement.
struct SkeletonList: View {
    var style: VideoStyle
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 22) {
            ForEach(0..<4, id: \.self) { _ in
                if style == .card {
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .aspectRatio(16 / 9, contentMode: .fit)
                        HStack(alignment: .top, spacing: 12) {
                            Circle().frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 6) {
                                Capsule().frame(height: 12)
                                Capsule().frame(width: 160, height: 10)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .frame(width: 168, height: 94.5)
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule().frame(height: 12)
                            Capsule().frame(width: 100, height: 10)
                        }
                    }
                }
            }
        }
        .foregroundStyle(Color(white: 0.92))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .opacity(pulse ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}
