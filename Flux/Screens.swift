import SwiftUI
import WebKit

// MARK: - Accueil

struct HomeScreen: View {
    @StateObject private var model = FeedModel(.browse("FEwhat_to_watch"))
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var session: SessionModel

    var body: some View {
        FeedList(model: model, scrollToTop: router.scrollToTop[.home] ?? 0,
                 emptyTitle: "Pas encore de recommandations",
                 emptyAction: session.signedIn == false ? AnyView(SignInButton().frame(maxWidth: 260)) : nil)
            .navigationTitle("Accueil")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.select(.you) } label: { AccountBadge(size: 30) }
                        .accessibilityLabel("Vous")
                }
            }
            .task(id: session.generation) { await model.loadIfNeeded(generation: session.generation) }
    }
}

// MARK: - Abonnements

struct SubscriptionsScreen: View {
    @StateObject private var model = FeedModel(.browse("FEsubscriptions"))
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var session: SessionModel

    var body: some View {
        Group {
            if session.signedIn == false {
                SignInPrompt(message: "Connecte-toi pour retrouver les vidéos de tes abonnements.")
            } else {
                FeedList(model: model, scrollToTop: router.scrollToTop[.subscriptions] ?? 0,
                         emptyTitle: "Aucune vidéo récente")
                    .task(id: session.generation) { await model.loadIfNeeded(generation: session.generation) }
            }
        }
        .navigationTitle("Abonnements")
    }
}

// MARK: - Recherche

struct SearchScreen: View {
    @EnvironmentObject private var router: Router
    @State private var text = ""
    @State private var suggestions: [String] = []
    @State private var results: FeedModel?
    @State private var recents: [String] = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let results {
                FeedList(model: results, scrollToTop: router.scrollToTop[.search] ?? 0,
                         emptyTitle: "Aucun résultat")
                    .id(ObjectIdentifier(results))
                    .task { await results.loadIfNeeded() }
            } else {
                recentList
            }
        }
        .navigationTitle("Recherche")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Rechercher sur YouTube")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { s in
                Label(s, systemImage: "magnifyingglass")
                    .foregroundStyle(.primary)
                    .searchCompletion(s)
            }
        }
        .onSubmit(of: .search) { run(text) }
        .task(id: text) {
            let q = text.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let list = await YouTubeAPI.shared.suggestions(for: q)
            if !Task.isCancelled { suggestions = Array(list.prefix(10)) }
        }
        .onChange(of: text) { _, value in
            if value.isEmpty { results = nil }
        }
        .onChange(of: router.pendingSearch) { _, query in
            guard let query else { return }
            router.pendingSearch = nil
            text = query
            run(query)
        }
    }

    private var recentList: some View {
        List {
            if recents.isEmpty {
                ContentUnavailableView("Rechercher sur YouTube", systemImage: "magnifyingglass",
                                       description: Text("Vidéos, chaînes, musique…"))
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(recents, id: \.self) { q in
                        Button { text = q; run(q) } label: {
                            Label(q, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                        }
                    }
                    .onDelete { offsets in
                        recents.remove(atOffsets: offsets)
                        UserDefaults.standard.set(recents, forKey: "recentSearches")
                    }
                } header: {
                    HStack {
                        Text("Récentes")
                        Spacer()
                        Button("Effacer") {
                            recents = []
                            UserDefaults.standard.set(recents, forKey: "recentSearches")
                        }
                        .font(.footnote)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    func run(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        recents.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        recents.insert(q, at: 0)
        recents = Array(recents.prefix(20))
        UserDefaults.standard.set(recents, forKey: "recentSearches")
        suggestions = []
        results = FeedModel(.search(q))
    }
}

// MARK: - Vous

struct YouScreen: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var session: SessionModel
    @State private var confirmSignOut = false

    var body: some View {
        List {
            Section {
                if session.signedIn == true {
                    HStack(spacing: 14) {
                        AccountBadge(size: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.account?.name ?? "Connecté").font(.title3.weight(.semibold))
                            if let handle = session.account?.handle {
                                Text(handle).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                } else if session.signedIn == false {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Connecte-toi à YouTube")
                            .font(.title3.weight(.semibold))
                        Text("Pour retrouver tes recommandations, tes abonnements et ton historique.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        SignInButton()
                    }
                    .padding(.vertical, 6)
                }
            }

            if session.signedIn == true {
                Section {
                    link("Historique", icon: "clock.arrow.circlepath", id: "FEhistory")
                    link("À regarder plus tard", icon: "clock", id: "VLWL")
                    link("Vidéos « J'aime »", icon: "hand.thumbsup", id: "VLLL")
                }
            }

            Section {
                Button {
                    router.webSheet = WebSheetRequest(url: URL(string: "https://m.youtube.com/feed/library")!,
                                                      isLogin: false)
                } label: {
                    Label("Bibliothèque sur le site", systemImage: "safari")
                }
                if session.signedIn == true {
                    Button(role: .destructive) { confirmSignOut = true } label: {
                        Label("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
        }
        .navigationTitle("Vous")
        .confirmationDialog("Se déconnecter de YouTube dans Flux ?", isPresented: $confirmSignOut,
                            titleVisibility: .visible) {
            Button("Se déconnecter", role: .destructive) { Task { await session.signOut() } }
        }
        .refreshable { await session.refresh() }
    }

    private func link(_ title: String, icon: String, id: String) -> some View {
        Button { router.push(.browse(title: title, id: id)) } label: {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}

struct AccountBadge: View {
    var size: CGFloat
    @EnvironmentObject private var session: SessionModel

    var body: some View {
        Group {
            if let photo = session.account?.photo {
                RemoteImage(photo).clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct SignInButton: View {
    @EnvironmentObject private var router: Router

    var body: some View {
        Button {
            router.webSheet = WebSheetRequest(
                url: URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&hl=fr"
                         + "&continue=https%3A%2F%2Fm.youtube.com%2F")!,
                isLogin: true)
        } label: {
            Label("Se connecter", systemImage: "person.crop.circle.badge.plus")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
    }
}

struct SignInPrompt: View {
    var message: String
    var body: some View {
        ContentUnavailableView {
            Label("Non connecté", systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(message)
        } actions: {
            SignInButton().frame(maxWidth: 260)
        }
    }
}

// MARK: - Page générique (historique, playlists…)

struct BrowseScreen: View {
    let title: String
    @StateObject private var model: FeedModel

    init(title: String, id: String) {
        self.title = title
        _model = StateObject(wrappedValue: FeedModel(.browse(id)))
    }

    var body: some View {
        FeedList(model: model, style: .row)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.loadIfNeeded() }
    }
}

// MARK: - Chaîne

@MainActor
final class ChannelModel: ObservableObject {
    @Published private(set) var header: YT.ChannelHeader?
    @Published private(set) var failed: String?
    @Published var tab: Tab = .videos
    let id: String
    let videos: FeedModel
    let shorts: FeedModel

    enum Tab: String, CaseIterable { case videos = "Vidéos", shorts = "Shorts" }

    // Ces réglages d'onglet sont les mêmes pour toutes les chaînes.
    static let videosParams = "EgZ2aWRlb3PyBgQKAjoA"
    static let shortsParams = "EgZzaG9ydHPyBgUKA5oBAA%3D%3D"

    init(id: String) {
        self.id = id
        videos = FeedModel(.browse(id, params: Self.videosParams))
        shorts = FeedModel(.browse(id, params: Self.shortsParams))
    }

    func load() async {
        guard header == nil else { return }
        do {
            let raw = try await YouTubeAPI.shared.browseRaw(id, params: Self.videosParams)
            header = YTParser.channelHeader(raw)
            videos.seed(YTParser.page(raw))
        } catch {
            failed = error.localizedDescription
            videos.fail(error.localizedDescription)
        }
    }
}

struct ChannelScreen: View {
    let title: String?
    @StateObject private var model: ChannelModel

    init(id: String, title: String?) {
        self.title = title
        _model = StateObject(wrappedValue: ChannelModel(id: id))
    }

    var body: some View {
        FeedList(model: model.tab == .videos ? model.videos : model.shorts,
                 style: model.tab == .videos ? .row : .card,
                 shortsGrid: model.tab == .shorts) {
            header
        }
        .id(model.tab)
        .navigationTitle(model.header?.title ?? title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .task(id: model.tab) {
            if model.tab == .shorts { await model.shorts.loadIfNeeded() }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            if let banner = model.header?.banner {
                RemoteImage(banner)
                    .aspectRatio(6.2, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
            }
            HStack(spacing: 16) {
                RemoteImage(model.header?.avatar)
                    .frame(width: 76, height: 76)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.header?.title ?? title ?? " ")
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                    ForEach(model.header?.lines ?? [], id: \.self) { line in
                        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)

            Picker("Contenu", selection: $model.tab) {
                ForEach(ChannelModel.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
        }
        .padding(.top, 6)
        .padding(.bottom, 6)
    }
}

// MARK: - Feuille web (connexion, pages non gérées)

/// Page du site dans une feuille : connexion au compte Google, ou page que l'app
/// n'affiche pas elle-même. Les vidéos touchées dedans s'ouvrent dans le lecteur.
struct WebSheet: View {
    let request: WebSheetRequest
    var onVideo: (URL) -> Void
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            WebSheetView(request: request, onVideo: onVideo, onDone: onDone)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(request.isLogin ? "Connexion" : "YouTube")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Terminé", action: onDone)
                    }
                }
        }
    }
}

struct WebSheetView: UIViewRepresentable {
    let request: WebSheetRequest
    var onVideo: (URL) -> Void
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.overrideUserInterfaceStyle = .light
        web.load(URLRequest(url: request.url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: WebSheetView
        private var sawGoogle = false
        init(_ parent: WebSheetView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
                decisionHandler(.allow); return
            }
            // Pas de redirection vers l'app YouTube ou l'App Store.
            guard ["http", "https", "about", "blob"].contains(scheme) else { decisionHandler(.cancel); return }
            let host = url.host?.lowercased() ?? ""
            if host.hasSuffix("google.com") || host.hasSuffix("google.fr") { sawGoogle = true }
            let isVideo = host.hasSuffix("youtube.com") && (url.path.hasPrefix("/watch") || url.path.hasPrefix("/shorts/"))
            if action.targetFrame?.isMainFrame ?? true, isVideo {
                parent.onVideo(url)
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Connexion terminée : Google renvoie vers YouTube.
            if parent.request.isLogin, sawGoogle,
               let host = webView.url?.host?.lowercased(), host.hasSuffix("youtube.com") {
                parent.onDone()
            }
        }
    }
}
