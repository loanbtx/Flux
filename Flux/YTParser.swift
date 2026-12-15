import Foundation

/// Lecture des réponses JSON de l'API interne de YouTube.
///
/// Plutôt que de suivre un chemin précis dans la réponse (qui change souvent), on la
/// parcourt entièrement, dans l'ordre, et on reconnaît chaque type d'élément connu
/// (vidéo, Short, chaîne…). Les blocs publicitaires sont ignorés sans y entrer.
/// Si YouTube ajoute un nouveau format d'élément, c'est ici qu'il faut l'ajouter.
enum YTParser {
    typealias JSON = [String: Any]

    // MARK: Fil, recherche, chaîne

    static func page(_ root: JSON) -> YT.Page {
        var page = YT.Page()
        if let ctx = root["responseContext"] as? JSON {
            page.visitorData = ctx["visitorData"] as? String
            if let web = ctx["mainAppWebResponseContext"] as? JSON {
                page.loggedOut = web["loggedOut"] as? Bool
            }
        }
        var collector = Collector()
        // Seules les parties « contenu » de la réponse : pas l'en-tête, ni les panneaux.
        for key in ["contents", "continuationContents", "onResponseReceivedActions",
                    "onResponseReceivedCommands", "onResponseReceivedEndpoints"] {
            if let value = root[key] { collector.walk(value) }
        }
        collector.flushShorts()
        page.items = dedupe(collector.items)
        page.continuation = collector.continuation
        if page.items.isEmpty { page.emptyMessage = collector.message }
        return page
    }

    private static func dedupe(_ items: [YT.Item]) -> [YT.Item] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private struct Collector {
        var items: [YT.Item] = []
        var shorts: [YT.Short] = []
        var continuation: String?
        var message: String?

        static let skipped: Set<String> = [
            "adSlotRenderer", "adSlotViewModel", "promotedSparklesWebRenderer", "promotedVideoRenderer",
            "compactPromotedVideoRenderer", "inFeedAdLayoutRenderer", "displayAdRenderer",
            "bannerPromoRenderer", "statementBannerRenderer", "mealbarPromoRenderer",
            "companionAdRenderer", "searchPyvRenderer", "channelFeaturedVideoRenderer",
            "playerOverlayRenderer", "engagementPanels", "frameworkUpdates", "menu", "menuRenderer",
            "header", "topbar", "chipCloudRenderer", "feedFilterChipBarRenderer",
            "searchBarEntryPointViewModel", "commentsEntryPointHeaderRenderer"
        ]

        mutating func walk(_ value: Any) {
            if let array = value as? [Any] {
                for v in array { walk(v) }
                return
            }
            guard let dict = value as? JSON else { return }
            for (key, v) in dict.sortedForWalk() {
                if Self.skipped.contains(key) { continue }
                guard let obj = v as? JSON else { walk(v); continue }
                switch key {
                case "lockupViewModel":
                    if let item = lockup(obj) { add(item) }
                case "videoWithContextRenderer", "compactVideoRenderer", "videoRenderer",
                     "gridVideoRenderer", "playlistVideoRenderer", "playlistPanelVideoRenderer":
                    if let v = classicVideo(obj) { add(.video(v)) }
                case "shortsLockupViewModel":
                    if let s = shortLockup(obj) { shorts.append(s) }
                case "reelItemRenderer":
                    if let s = reelItem(obj) { shorts.append(s) }
                case "compactChannelRenderer", "channelRenderer", "gridChannelRenderer":
                    if let c = channel(obj) { add(.channel(c)) }
                case "compactPlaylistRenderer", "playlistRenderer", "gridPlaylistRenderer",
                     "playlistWithContextRenderer", "compactRadioRenderer", "radioRenderer":
                    if let v = classicPlaylist(obj) { add(.video(v)) }
                case "continuationItemRenderer":
                    if let token = Self.token(obj) { continuation = token }
                case "nextContinuationData":
                    if let token = obj["continuation"] as? String { continuation = token }
                case "messageRenderer", "backgroundPromoRenderer", "feedNudgeRenderer":
                    if message == nil {
                        // Le message de YouTube peut finir par un lien « En savoir plus » : on le retire.
                        let sub = (obj["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]]
                        let subtitle = sub?.first?["text"] as? String
                        message = [text(obj["title"]), text(obj["text"]), text(obj["bodyText"]), subtitle]
                            .compactMap { $0 }.filter { !$0.isEmpty }.first
                    }
                default:
                    walk(obj)
                }
            }
        }

        mutating func add(_ item: YT.Item) {
            flushShorts()
            items.append(item)
        }

        mutating func flushShorts() {
            if !shorts.isEmpty { items.append(.shorts(shorts)); shorts = [] }
        }

        static func token(_ obj: JSON) -> String? {
            find("continuationCommand", in: obj).flatMap { ($0 as? JSON)?["token"] as? String }
                ?? find("nextContinuationData", in: obj).flatMap { ($0 as? JSON)?["continuation"] as? String }
        }
    }

    // MARK: Éléments

    /// Nouveau format (« lockup ») : vidéos, mix et playlists du fil d'accueil.
    static func lockup(_ o: JSON) -> YT.Item? {
        let type = o["contentType"] as? String ?? ""
        let meta = (o["metadata"] as? JSON)?["lockupMetadataViewModel"] as? JSON
        guard let title = text(meta?["title"]), !title.isEmpty else { return nil }
        var parts: [String] = []
        for row in all("metadataParts", in: meta?["metadata"] as Any) {
            for part in (row as? [Any]) ?? [] {
                if let t = text((part as? JSON)?["text"]), !t.isEmpty { parts.append(t) }
            }
        }
        let image = meta?["image"]
        let avatar = bestImage(find("avatarViewModel", in: image as Any))
        let channelId = (find("browseEndpoint", in: image as Any) as? JSON)?["browseId"] as? String
        let content = o["contentImage"] as Any
        let thumb = bestImage(find("thumbnailViewModel", in: content) ?? find("image", in: content))
        let badges = all("thumbnailBadgeViewModel", in: content).compactMap { ($0 as? JSON)?["text"] as? String }
        let watch = find("watchEndpoint", in: o["rendererContext"] as Any) as? JSON
            ?? find("watchEndpoint", in: o) as? JSON
        let contentId = o["contentId"] as? String ?? ""

        if type.hasSuffix("SHORTS") {
            return .shorts([YT.Short(id: contentId, title: title, thumbnail: thumb, views: parts.last)])
        }
        let isPlaylist = type.hasSuffix("PLAYLIST") || type.hasSuffix("ALBUM") || type.hasSuffix("PODCAST")
        guard let videoId = (watch?["videoId"] as? String) ?? (isPlaylist ? nil : contentId),
              !videoId.isEmpty else { return nil }
        let live = badges.contains { $0.localizedCaseInsensitiveContains("direct") || $0 == "LIVE" }
        var v = YT.Video(id: videoId, title: title)
        v.channel = parts.first
        v.channelId = channelId
        v.avatar = avatar
        v.thumbnail = thumb
        v.meta = parts.dropFirst().joined(separator: " • ").nilIfEmpty
        v.isLive = live
        if isPlaylist {
            v.playlistId = (watch?["playlistId"] as? String) ?? contentId
            v.badge = badges.first ?? "Playlist"
        } else if let d = badges.first(where: { $0.contains(":") }) {
            v.duration = d
        } else if live {
            v.badge = "EN DIRECT"
        }
        return .video(v)
    }

    /// Ancien format, toujours utilisé par la recherche, les chaînes et les suggestions.
    static func classicVideo(_ o: JSON) -> YT.Video? {
        guard let id = o["videoId"] as? String,
              let title = text(o["headline"]) ?? text(o["title"]) else { return nil }
        var v = YT.Video(id: id, title: title)
        let byline = o["shortBylineText"] ?? o["longBylineText"] ?? o["ownerText"]
        v.channel = text(byline)
        v.channelId = (find("browseEndpoint", in: byline as Any) as? JSON)?["browseId"] as? String
        v.avatar = bestImage(o["channelThumbnail"]) ?? bestImage(o["channelThumbnailSupportedRenderers"])
        v.thumbnail = bestImage(o["thumbnail"])
        v.duration = text(o["lengthText"])
            ?? all("thumbnailOverlayTimeStatusRenderer", in: o["thumbnailOverlays"] as Any)
                .compactMap { text(($0 as? JSON)?["text"]) }.first(where: { $0.contains(":") })
        let views = text(o["shortViewCountText"]) ?? text(o["viewCountText"])
        let date = text(o["publishedTimeText"])
        let info = text(o["videoInfo"])
        v.meta = info ?? [views, date].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ").nilIfEmpty
        let badgeTexts = all("metadataBadgeRenderer", in: o["badges"] as Any)
            .compactMap { ($0 as? JSON)?["label"] as? String }
        if v.duration == nil, badgeTexts.contains(where: { $0.localizedCaseInsensitiveContains("direct") || $0 == "LIVE" })
            || (o["thumbnailOverlays"].map { "\($0)".contains("LIVE") } ?? false) {
            v.isLive = true
            v.badge = "EN DIRECT"
        }
        if let list = (o["navigationEndpoint"] as? JSON).flatMap({ find("watchEndpoint", in: $0) as? JSON })?["playlistId"] as? String,
           list.hasPrefix("PL") || list.hasPrefix("OL") {
            v.playlistId = list
        }
        return v
    }

    static func classicPlaylist(_ o: JSON) -> YT.Video? {
        guard let title = text(o["title"]),
              let watch = find("watchEndpoint", in: o["navigationEndpoint"] as Any) as? JSON
                ?? find("watchEndpoint", in: o) as? JSON,
              let videoId = watch["videoId"] as? String else { return nil }
        var v = YT.Video(id: videoId, title: title)
        v.playlistId = (o["playlistId"] as? String) ?? (watch["playlistId"] as? String)
        v.channel = text(o["shortBylineText"]) ?? text(o["longBylineText"])
        v.thumbnail = bestImage(o["thumbnail"]) ?? bestImage(o["thumbnails"])
        v.badge = text(o["videoCountShortText"]).map { "\($0) vidéos" } ?? text(o["videoCountText"]) ?? "Playlist"
        return v
    }

    static func shortLockup(_ o: JSON) -> YT.Short? {
        guard let reel = find("reelWatchEndpoint", in: o["onTap"] as Any) as? JSON,
              let id = reel["videoId"] as? String else { return nil }
        let overlay = o["overlayMetadata"] as? JSON
        let below = o["belowThumbnailMetadata"] as? JSON
        // Certains onglets ne donnent le titre que dans le texte d'accessibilité :
        // « titre, 400 mille vues - lire le Short ».
        let spoken = (o["accessibilityText"] as? String).flatMap { t -> String? in
            guard let comma = t.range(of: ", ", options: .backwards) else { return nil }
            return String(t[..<comma.lowerBound])
        }
        let title = text(overlay?["primaryText"]) ?? text(below?["primaryText"]) ?? spoken ?? ""
        let views = text(overlay?["secondaryText"])
            ?? all("metadataParts", in: o).compactMap { ($0 as? [Any])?.first }
                .compactMap { text(($0 as? JSON)?["text"]) }.first
        return YT.Short(id: id, title: title, thumbnail: bestImage(o["thumbnailViewModel"]), views: views)
    }

    static func reelItem(_ o: JSON) -> YT.Short? {
        guard let id = o["videoId"] as? String else { return nil }
        return YT.Short(id: id, title: text(o["headline"]) ?? "",
                        thumbnail: bestImage(o["thumbnail"]), views: text(o["viewCountText"]))
    }

    static func channel(_ o: JSON) -> YT.Channel? {
        guard let id = o["channelId"] as? String,
              let title = text(o["displayName"]) ?? text(o["title"]) else { return nil }
        let details = [text(o["subscriberCountText"]), text(o["videoCountText"])]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return YT.Channel(id: id, title: title, avatar: bestImage(o["thumbnail"]),
                          detail: details.joined(separator: " • ").nilIfEmpty)
    }

    // MARK: En-tête de chaîne

    static func channelHeader(_ root: JSON) -> YT.ChannelHeader? {
        var tabs: [YT.ChannelTab] = []
        for t in all("tabRenderer", in: root["contents"] as Any) {
            guard let t = t as? JSON, let title = t["title"] as? String else { continue }
            let params = ((t["endpoint"] as? JSON)?["browseEndpoint"] as? JSON)?["params"] as? String
            tabs.append(YT.ChannelTab(title: title, params: params, selected: t["selected"] as? Bool ?? false))
        }
        if let h = find("pageHeaderViewModel", in: root["header"] as Any) as? JSON {
            let title = text(find("dynamicTextViewModel", in: h["title"] as Any).flatMap { ($0 as? JSON)?["text"] })
                ?? text(h["title"]) ?? ""
            var lines: [String] = []
            for row in all("metadataRows", in: h["metadata"] as Any).first as? [Any] ?? [] {
                let parts = ((row as? JSON)?["metadataParts"] as? [Any] ?? [])
                    .compactMap { text(($0 as? JSON)?["text"]) }
                if !parts.isEmpty { lines.append(parts.joined(separator: " • ")) }
            }
            return YT.ChannelHeader(
                title: title,
                avatar: bestImage(find("avatarViewModel", in: h["image"] as Any)),
                banner: bestImage(find("imageBannerViewModel", in: h["banner"] as Any)),
                lines: lines, tabs: tabs)
        }
        if let h = find("c4TabbedHeaderRenderer", in: root["header"] as Any) as? JSON {
            let lines = [text(h["channelHandleText"]), text(h["subscriberCountText"]), text(h["videosCountText"])]
                .compactMap { $0 }.filter { !$0.isEmpty }
            return YT.ChannelHeader(title: text(h["title"]) ?? "", avatar: bestImage(h["avatar"]),
                                    banner: bestImage(h["banner"]) ?? bestImage(h["mobileBanner"]),
                                    lines: lines, tabs: tabs)
        }
        if let m = find("channelMetadataRenderer", in: root["metadata"] as Any) as? JSON {
            return YT.ChannelHeader(title: m["title"] as? String ?? "", avatar: bestImage(m["avatar"]),
                                    banner: nil, lines: [], tabs: tabs)
        }
        return nil
    }

    // MARK: Compte, adresses, suggestions

    static func account(_ root: JSON) -> YT.Account? {
        guard let h = find("activeAccountHeaderRenderer", in: root) as? JSON,
              let name = text(h["accountName"]) else { return nil }
        return YT.Account(name: name, handle: text(h["channelHandle"]), photo: bestImage(h["accountPhoto"]))
    }

    static func destination(_ root: JSON) -> YT.Destination {
        let endpoint = root["endpoint"] as Any
        if let w = find("watchEndpoint", in: endpoint) as? JSON, let id = w["videoId"] as? String {
            return .video(id: id, playlistId: w["playlistId"] as? String)
        }
        if let r = find("reelWatchEndpoint", in: endpoint) as? JSON, let id = r["videoId"] as? String {
            return .video(id: id, playlistId: nil)
        }
        if let b = find("browseEndpoint", in: endpoint) as? JSON, let id = b["browseId"] as? String {
            if id.hasPrefix("UC") { return .channel(id: id) }
            if id.hasPrefix("VL") { return .playlist(id: String(id.dropFirst(2))) }
        }
        return .other
    }

    /// Réponse de suggestqueries : `window.google.ac.h(["requête",[["suggestion",0,…],…],…])`
    static func suggestions(_ body: String) -> [String] {
        guard let start = body.firstIndex(of: "("), let end = body.lastIndex(of: ")"), start < end,
              let data = String(body[body.index(after: start)..<end]).data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
              array.count > 1, let list = array[1] as? [Any] else { return [] }
        return list.compactMap { ($0 as? [Any])?.first as? String }
    }

    // MARK: Outils

    /// Texte d'un champ YouTube : `simpleText`, `runs` ou `content`.
    static func text(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        guard let o = value as? JSON else { return nil }
        if let s = o["simpleText"] as? String { return s }
        if let s = o["content"] as? String { return s }
        if let runs = o["runs"] as? [Any] {
            return runs.compactMap { ($0 as? JSON)?["text"] as? String }.joined()
        }
        return nil
    }

    /// La plus grande image trouvée (`thumbnails` ou `sources`), adresse complétée.
    static func bestImage(_ value: Any?) -> URL? {
        guard let value else { return nil }
        var best: (url: String, width: Int)?
        for key in ["thumbnails", "sources"] {
            for list in all(key, in: value) {
                for t in (list as? [Any]) ?? [] {
                    guard let t = t as? JSON, let url = t["url"] as? String else { continue }
                    let w = t["width"] as? Int ?? 0
                    if best == nil || w > best!.width { best = (url, w) }
                }
            }
            if best != nil { break }
        }
        guard var url = best?.url else { return nil }
        if url.hasPrefix("//") { url = "https:" + url }
        return URL(string: url)
    }

    /// Premier objet trouvé sous la clé `key`, en profondeur.
    static func find(_ key: String, in value: Any) -> Any? {
        if let dict = value as? JSON {
            if let v = dict[key] { return v }
            for (_, v) in dict { if let found = find(key, in: v) { return found } }
        } else if let array = value as? [Any] {
            for v in array { if let found = find(key, in: v) { return found } }
        }
        return nil
    }

    /// Tous les objets trouvés sous la clé `key`, en profondeur, dans l'ordre.
    static func all(_ key: String, in value: Any) -> [Any] {
        var out: [Any] = []
        func go(_ v: Any) {
            if let dict = v as? JSON {
                for (k, x) in dict.sortedForWalk() { if k == key { out.append(x) } else { go(x) } }
            } else if let array = v as? [Any] {
                array.forEach(go)
            }
        }
        go(value)
        return out
    }
}

private extension Dictionary where Key == String, Value == Any {
    /// Les dictionnaires n'ont pas d'ordre : on trie les clés pour un parcours stable.
    /// (L'ordre qui compte, celui des éléments du fil, est porté par les tableaux.)
    func sortedForWalk() -> [(String, Any)] {
        sorted { $0.key < $1.key }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
