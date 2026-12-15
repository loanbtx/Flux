import SwiftUI

/// Racine du fil natif : quatre onglets, chacun avec sa pile de navigation
/// (gardées en vie pour retrouver la position de défilement), et la barre d'onglets.
struct NativeRoot: View {
    @ObservedObject var router: Router
    let session: SessionModel
    let actions: FluxActions
    /// Le mini-lecteur flotte au-dessus de la barre : on laisse la place en bas des listes.
    var miniVisible: Bool

    var body: some View {
        let _ = perfHit("NativeRoot")
        ZStack {
            ForEach(Router.Tab.allCases) { tab in
                NavigationStack(path: router.path(for: tab)) {
                    root(tab)
                        .navigationDestination(for: Router.Route.self) { destination($0) }
                }
                .opacity(router.tab == tab ? 1 : 0)
                .allowsHitTesting(router.tab == tab)
                .accessibilityHidden(router.tab != tab)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Color.clear.frame(height: miniVisible ? PlayerLayout.barHeight + PlayerLayout.barMargin : 0)
                TabBar(router: router)
            }
            // Sans animation : animée avec le ressort du lecteur, cette marge faisait recalculer
            // la mise en page des quatre onglets du fil à chaque image (saccade à la réduction).
            .transaction { $0.animation = nil }
        }
        .environmentObject(router)
        .environmentObject(session)
        .environment(\.fluxActions, actions)
        .sheet(item: $router.webSheet) { request in
            WebSheet(request: request,
                     onVideo: { url in
                         router.webSheet = nil
                         actions.openURL(url)
                     },
                     onDone: {
                         router.webSheet = nil
                         Task { await session.refresh() }
                     })
        }
    }

    @ViewBuilder private func root(_ tab: Router.Tab) -> some View {
        switch tab {
        case .home: HomeScreen()
        case .subscriptions: SubscriptionsScreen()
        case .search: SearchScreen()
        case .you: YouScreen()
        }
    }

    @ViewBuilder private func destination(_ route: Router.Route) -> some View {
        switch route {
        case .channel(let id, let title): ChannelScreen(id: id, title: title)
        case .browse(let title, let id): BrowseScreen(title: title, id: id)
        }
    }
}

/// Barre d'onglets façon iOS, sur fond flouté.
struct TabBar: View {
    @ObservedObject var router: Router

    var body: some View {
        let _ = perfHit("TabBar")
        HStack(spacing: 0) {
            ForEach(Router.Tab.allCases) { tab in
                let selected = router.tab == tab
                Button { router.select(tab) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: icon(tab, selected))
                            .font(.system(size: 20, weight: selected ? .semibold : .regular))
                            .frame(height: 24)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: PlayerLayout.pivotBarHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: router.tab)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Divider() }
    }

    private func icon(_ tab: Router.Tab, _ selected: Bool) -> String {
        guard selected else { return tab.icon }
        return tab == .search ? tab.icon : tab.icon + ".fill"
    }
}
