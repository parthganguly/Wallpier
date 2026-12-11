import Foundation

struct PepperCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .pepper
    let endpoint = URL(string: "https://www.peppercarrot.com/en/wallpapers/index.html")!
    let hosts: Set<String> = ["www.peppercarrot.com"]

    private static let site = "https://www.peppercarrot.com"
    private static let directory = "/0_sources/0ther/wallpapers"
    private static let artist = "David Revoy"
    private static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    private static let sharedCache = CatalogueCache()
    private let cache: CatalogueCache

    init(sharesCache: Bool = true) {
        cache = sharesCache ? Self.sharedCache : CatalogueCache()
    }

    // Each of these publisher-listed works has its own CC BY 4.0 notice and credits Revoy for the art.
    private static let reviewedFiles = [
        "2026-11-04_Cepper-and-Parrot",
        "2023-04-26_Episode-38-The-Healer-landscape",
        "2023-03-30_Concept-art-for-a-fictive-video-game-Save-Point",
        "2023-01-09_The-after-rain-smell",
        "2022-12-18_Point-of-View",
        "2022-12-07_it-s-decorating-time",
        "2022-12-06_Rain-City",
        "2022-06-30_Asleep",
        "2022-05-31_Episode-37-page-1",
        "2022-02-21_The-market",
        "2021-12-15_Episode-36-The-temple-of-Ah",
        "2021-08-28_The-Treasure",
        "2021-05-19_Spooky-Cute-House",
        "2020-12-21_The-fairy-fir-tree",
        "2020-09-06_Autumn-Run",
        "2020-08-07_Episode-27-page-1",
        "2019-12-09_Unity-tree",
        "2019-07-20_Episode-30-page-1",
        "2019-04-25_Episode-29-page-1",
        "2018-06-03_Komona-sunset",
        "2018-06-03_Komona-sunset-dark",
        "2018-03-30_The-rendezvous",
        "2017-12-13_The-micro-dimension",
        "2017-04-24_Merci",
        "2017-04-10_Only-Komona",
        "2017-04-07_Young-Pepper",
        "2016-12-04_Running-on-Snow",
        "2016-12-04_Snow-Angels",
        "2016-12-04_Shichimi-and-Yuzu"
    ].map { "\($0)_by-David-Revoy" }
    private static let reviewedIDs = Set(reviewedFiles)

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        try await search(options, page: page, transport: transport, progress: nil)
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport,
                progress: CatalogPageProgress?) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        let currentPage = max(1, page)
        func matching(_ wallpapers: [WallpaperReference]) -> [WallpaperReference] {
            guard !query.isEmpty else { return wallpapers }
            return wallpapers.filter { item in
                ([item.displayTitle, Self.artist] + item.tags).contains { $0.localizedStandardContains(query) }
            }
        }
        let updates = await cache.updates(using: transport)
        var publishedCount = 0
        for try await update in updates {
            try Task.checkCancellation()
            switch update {
            case .prefix(let items):
                if currentPage == 1, let progress {
                    let matches = matching(items)
                    guard matches.count > publishedCount else { continue }
                    publishedCount = matches.count
                    await progress(matches, nil)
                }
            case .complete(let catalogue):
                let matches = matching(catalogue.wallpapers)
                return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                        total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                                        hiddenCount: query.isEmpty && currentPage == 1 ? catalogue.hidden : 0)
            }
        }
        try Task.checkCancellation()
        throw RemoteProviderError.invalidData
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        let itemID = reference.wallpaperID
        guard reference.providerIdentifier == id.rawValue, Self.reviewedIDs.contains(itemID),
              try await Self.liveIDs(using: transport, revalidate: true).contains(itemID),
              let current = try await Self.reference(for: itemID, using: transport, revalidate: true) else {
            throw RemoteProviderError.notOpenAccess
        }
        return current
    }

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        Self.reviewedIDs.contains(id) && url.absoluteString == Self.mediaURL(for: id, original: original).absoluteString
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.reviewedIDs.contains(id) && url.absoluteString == Self.sourcePage(for: id).absoluteString
    }

    private static func sourcePage(for id: String) -> URL {
        URL(string: "\(site)/en/viewer/wallpapers-src__\(id).html")!
    }

    private static func mediaURL(for id: String, original: Bool) -> URL {
        URL(string: "\(site)\(directory)/\(original ? "hi-res" : "low-res")/\(id).jpg")!
    }

    private static func html(from url: URL, using transport: CatalogTransport, revalidate: Bool) async throws -> String {
        let data = try await transport.bytes(from: url, maximumBytes: 128_000, accept: "text/html", revalidate: revalidate)
        guard let html = String(data: data, encoding: .utf8) else { throw RemoteProviderError.invalidData }
        return html
    }

    private static func listedIDs(in folder: String, using transport: CatalogTransport, revalidate: Bool) async throws -> Set<String> {
        let path = "\(directory)/\(folder)"
        let listing = try await html(from: URL(string: "\(site)\(path)/")!, using: transport, revalidate: revalidate)
        guard listing.contains("Index of \(path)") else { throw RemoteProviderError.invalidData }
        return Set(reviewedFiles.filter { listing.contains("href=\"\($0).jpg\"") })
    }

    private static func liveIDs(using transport: CatalogTransport, revalidate: Bool) async throws -> Set<String> {
        async let low = listedIDs(in: "low-res", using: transport, revalidate: revalidate)
        async let high = listedIDs(in: "hi-res", using: transport, revalidate: revalidate)
        let (lowIDs, highIDs) = try await (low, high)
        return lowIDs.intersection(highIDs)
    }

    private static func reference(for id: String, using transport: CatalogTransport, revalidate: Bool) async throws -> WallpaperReference? {
        let page = sourcePage(for: id)
        let html: String
        do {
            html = try await Self.html(from: page, using: transport, revalidate: revalidate)
        } catch RemoteProviderError.httpStatus(404) {
            return nil
        }

        let original = mediaURL(for: id, original: true)
        let preview = mediaURL(for: id, original: false)
        guard html.contains("href=\"\(original.absoluteString)\""),
              html.contains("src=\"\(preview.absoluteString)\""),
              html.contains("Attribution to <strong>\(artist)</strong>"),
              let footer = html.range(of: "<div class=\"ViewFooterInfo\">"),
              let footerEnd = html.range(of: "</div>", range: footer.upperBound..<html.endIndex) else { return nil }
        let notice = html[footer.upperBound..<footerEnd.lowerBound]
        let titleLink = "href=\"\(site)/en/viewer/wallpapers__\(id).html\">"
        guard let titleStart = notice.range(of: titleLink),
              let titleEnd = notice.range(of: "</a>", range: titleStart.upperBound..<notice.endIndex),
              let licenseStart = notice.range(of: "<a href=\"\(licenseURL.absoluteString)deed.en\">CC-BY 4.0</a>"),
              titleEnd.upperBound <= licenseStart.lowerBound else { return nil }
        let attribution = DisplayText.clean(String(notice[titleEnd.upperBound..<licenseStart.lowerBound]))
        guard attribution == "by \(artist) −" else { return nil }

        let title = DisplayText.clean(String(notice[titleStart.upperBound..<titleEnd.lowerBound]))
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard !title.isEmpty,
              let size = html.range(of: #"Original size: [0-9]{3,4}x[0-9]{3,4}px"#, options: .regularExpression) else { return nil }
        let dimensions = html[size].dropFirst("Original size: ".count).dropLast(2).split(separator: "x")
        guard let width = Int(dimensions[0]), let height = Int(dimensions[1]),
              width >= 1280, height >= 720, width >= height, width <= 8192, width * height <= 40_000_000 else { return nil }

        let credit = notice.contains("AI derivation prohibited") ? "\(artist) · AI derivation prohibited" : artist
        let tags = id.contains("Save-Point") ? ["fantasy", "game concept art"] : ["fantasy", "illustration"]
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.pepper.rawValue, wallpaperID: id,
            sourcePageURL: page, originalURL: original, previewURL: preview, thumbnailURL: preview,
            width: width, height: height, uploader: artist, tags: tags, cachedLocalPath: nil, title: title,
            license: "CC BY", licenseVersion: "4.0", licenseURL: licenseURL,
            catalog: CatalogRecord(credit: credit)
        )
    }

    private struct Catalogue {
        let wallpapers: [WallpaperReference]
        let hidden: Int

        static func load(using transport: CatalogTransport, progress: ([WallpaperReference]) async -> Void) async throws -> Catalogue {
            let live = try await liveIDs(using: transport, revalidate: false)
            let ids = reviewedFiles.filter(live.contains).sorted(by: >)
            var wallpapers: [WallpaperReference] = []
            for index in stride(from: 0, to: ids.count, by: 4) {
                let batch = try await withThrowingTaskGroup(of: WallpaperReference?.self) { group in
                    for item in ids[index..<min(index + 4, ids.count)] {
                        group.addTask { try await PepperCatalogAdapter.reference(for: item, using: transport, revalidate: false) }
                    }
                    return try await group.reduce(into: [WallpaperReference]()) { items, item in
                        if let item { items.append(item) }
                    }
                }
                try Task.checkCancellation()
                guard !batch.isEmpty else { continue }
                wallpapers.append(contentsOf: batch.sorted { $0.wallpaperID > $1.wallpaperID })
                await progress(wallpapers)
            }
            return Catalogue(wallpapers: wallpapers, hidden: reviewedFiles.count - wallpapers.count)
        }
    }

    private enum CatalogueUpdate {
        case prefix([WallpaperReference])
        case complete(Catalogue)
    }

    private actor CatalogueCache {
        private var lastCatalogue: Catalogue?
        private var checkedAt = Date.distantPast
        private var isLoading = false
        private var latestPrefix: [WallpaperReference] = []
        private var subscribers: [UUID: AsyncThrowingStream<CatalogueUpdate, Error>.Continuation] = [:]

        func updates(using transport: CatalogTransport) -> AsyncThrowingStream<CatalogueUpdate, Error> {
            AsyncThrowingStream { continuation in
                if let lastCatalogue, Date().timeIntervalSince(checkedAt) < 300 {
                    continuation.yield(.complete(lastCatalogue))
                    continuation.finish()
                    return
                }
                let subscriber = UUID()
                subscribers[subscriber] = continuation
                continuation.onTermination = { [weak self] _ in
                    guard let cache = self else { return }
                    Task { await cache.remove(subscriber) }
                }
                if !latestPrefix.isEmpty { continuation.yield(.prefix(latestPrefix)) }
                guard !isLoading else { return }
                isLoading = true
                // As before, searches share a single publisher check and a completed cache even
                // if one window leaves. Cancelled consumers stop receiving updates immediately.
                Task { await load(using: transport) }
            }
        }

        private func remove(_ subscriber: UUID) { subscribers[subscriber] = nil }

        private func load(using transport: CatalogTransport) async {
            do {
                let catalogue = try await Catalogue.load(using: transport) { items in
                    latestPrefix = items
                    for continuation in subscribers.values { continuation.yield(.prefix(items)) }
                }
                lastCatalogue = catalogue
                checkedAt = Date()
                for continuation in subscribers.values {
                    continuation.yield(.complete(catalogue))
                    continuation.finish()
                }
            } catch {
                for continuation in subscribers.values { continuation.finish(throwing: error) }
            }
            subscribers.removeAll()
            latestPrefix.removeAll()
            isLoading = false
        }
    }
}
