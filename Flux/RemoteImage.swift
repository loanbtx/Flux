import SwiftUI
import UIKit

/// Images du fil (vignettes, avatars) : cache mémoire + cache disque d'URLSession,
/// décodage hors du fil principal (sinon le défilement saccade), et fondu à l'arrivée.
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()

    private let memory = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private var running: [URL: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 300 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: config)
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(for url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        let task: Task<UIImage?, Never> = lock.withLock {
            if let existing = running[url] { return existing }
            let task = Task.detached(priority: .userInitiated) { [session] () -> UIImage? in
                guard let (data, _) = try? await session.data(from: url),
                      let image = UIImage(data: data) else { return nil }
                // Décodé ici, en arrière-plan, plutôt qu'au premier affichage.
                return await image.byPreparingForDisplay() ?? image
            }
            running[url] = task
            return task
        }
        let image = await task.value
        lock.withLock { running[url] = nil }
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            memory.setObject(image, forKey: url as NSURL, cost: cost)
        }
        return image
    }

    /// Charge à l'avance (vignettes des prochaines vidéos du fil).
    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil {
            Task.detached(priority: .utility) { _ = await self.image(for: url) }
        }
    }
}

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    init(_ url: URL?, contentMode: ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
        // Déjà en cache : affichée tout de suite, sans fondu ni clignotement.
        _image = State(initialValue: url.flatMap { ImageLoader.shared.cached($0) })
    }

    var body: some View {
        // Le fond prend la taille proposée ; l'image s'y ajuste sans jamais l'agrandir.
        Color(white: 0.92)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity.animation(.easeOut(duration: 0.18)))
                }
            }
            .clipped()
        .task(id: url) {
            guard let url else { return }
            if let cached = ImageLoader.shared.cached(url) { image = cached; return }
            let loaded = await ImageLoader.shared.image(for: url)
            if !Task.isCancelled { image = loaded }
        }
    }
}
