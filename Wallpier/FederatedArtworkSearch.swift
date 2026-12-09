import Foundation

/// A user-initiated search over a small set of existing adapters. Metadata only; the gallery
/// decides which visible thumbnails to request. A session owns no transport, cache or index.
@MainActor
final class FederatedArtworkSearch {
    struct Route: Equatable {
        let provider: RemoteProviderID
        let query: String
    }

    enum Theme: String, CaseIterable {
        case fantasy = "Fantasy landscapes"
        case space = "Space exploration"
        case architecture = "Gothic architecture"
        case landscape = "Landscape"
        case japaneseLandscape = "Japanese landscapes"
        case animation = "Animation"

        /// These are editorial starting points. Expose each literal provider query in the UI.
        var routes: [Route] {
            switch self {
            case .fantasy: return [.init(provider: .portfolios, query: "dragon"), .init(provider: .wesnoth, query: "landscape"), .init(provider: .morevna, query: "background")]
            case .space: return [.init(provider: .portfolios, query: "Sagittarius"), .init(provider: .nasa, query: "space exploration"), .init(provider: .nga, query: "moon")]
            case .architecture: return [.init(provider: .saam, query: "cathedral"), .init(provider: .met, query: "Gothic architecture"), .init(provider: .nga, query: "Gothic")]
            case .japaneseLandscape: return [.init(provider: .saam, query: "Mt. Fuji"), .init(provider: .nga, query: "Hiroshige")]
            case .landscape: return [.init(provider: .wesnoth, query: "landscape"), .init(provider: .nga, query: "landscape"), .init(provider: .saam, query: "landscape")]
            case .animation: return [.init(provider: .morevna, query: "anime"), .init(provider: .portfolios, query: "animation"), .init(provider: .saam, query: "animation")]
            }
        }
    }

    enum Filter { case all, usableOnly }

    enum Status: Equatable {
        case queued, loading, ready, failed(String), cooldown(until: Date)
    }

    struct SourceState: Equatable {
        let provider: RemoteProviderID
        let query: String
        let status: Status
        let acceptedCount: Int
        let hiddenCount: Int
        let hasMore: Bool
        let appliedInterpretation: String?
    }

    struct Snapshot: Equatable {
        let query: String
        let results: [WallpaperReference]
        let sources: [SourceState]
        var isSearching: Bool { sources.contains { $0.status == .queued || $0.status == .loading } }
    }

    enum Facet: String, Equatable {
        case subject, artist, geography, medium, style
    }

    struct Interpretation: Equatable {
        let facets: [Facet]
        let routes: [Route]
    }

    /// The picker and the session share this allowlist. Ordering is stable for keyboard navigation.
    static let supportedProviders: [RemoteProviderID] = [
        .portfolios, .morevna, .wesnoth, .revoyFramasoft, .zeroAD,
        .nga, .saam, .met, .nasa
    ]

    /// Only small, in-code manifests participate in routing. Opening a large museum snapshot just
    /// to choose sources would charge the first query for sources it might never search.
    private struct Shelf {
        let provider: RemoteProviderID
        let artists: [String]
        let terms: [String]
    }

    private static let shelves: [Shelf] = [
        Shelf(provider: .portfolios, artists: PortfolioCatalogAdapter.records.map(\.artist),
              terms: PortfolioCatalogAdapter.records.map(\.title)),
        Shelf(provider: .morevna, artists: MorevnaCatalogAdapter.reviewed.map(\.creator.name),
              terms: MorevnaCatalogAdapter.reviewed.flatMap { [$0.title] + $0.tags } + ["Morevna Project"]),
        Shelf(provider: .wesnoth, artists: WesnothCatalogAdapter.reviewed.map(\.creator.name),
              terms: WesnothCatalogAdapter.reviewed.map(\.title) + WesnothCatalogAdapter.tags + [WesnothCatalogAdapter.project]),
        Shelf(provider: .revoyFramasoft, artists: [RevoyFramasoftCatalogAdapter.artist],
              terms: RevoyFramasoftCatalogAdapter.works.map(\.title) + ["Framasoft", "illustration"]),
        Shelf(provider: .zeroAD, artists: [], terms: ZeroADCatalogAdapter.shots.map(\.title) + ["screenshot", "0 A.D."])
    ]

    // English routing vocabulary. A hint selects suitable catalogues, never an alternate search
    // string or a claim about what the publisher indexed on a particular record.
    private static let media: Set<String> = [
        "acrylic", "aquatint", "ceramic", "charcoal", "drawing", "engraving", "etching", "gouache",
        "illustration", "ink", "lithograph", "lithography", "oil", "painting", "pastel", "photograph",
        "photography", "poster", "print", "sculpture", "textile", "watercolor", "watercolour", "woodblock", "woodcut"
    ]
    private static let styles: Set<String> = [
        "anime", "baroque", "cubism", "cubist", "expressionism", "fantasy", "gothic", "impressionism",
        "impressionist", "modernism", "realism", "renaissance", "rococo", "surrealism", "surrealist"
    ]
    private static let places: Set<String> = [
        "african", "american", "british", "chinese", "dutch", "egyptian", "english", "french",
        "german", "greek", "indian", "italian", "japanese", "korean", "mexican", "persian",
        "peruvian", "spanish", "edo", "fuji", "kyoto", "london", "paris", "rome", "tokyo", "venice"
    ]
    private static let countries: Set<String> = {
        let english = Locale(identifier: "en_US_POSIX")
        return Set(Locale.isoRegionCodes.compactMap { english.localizedString(forRegionCode: $0)?.lowercased() })
    }()
    private static let geographicWords = places.union(countries)
    private static let museumArtists: Set<String> = [
        "cassatt", "cézanne", "degas", "dürer", "gogh", "hiroshige", "hokusai",
        "matisse", "monet", "picasso", "rembrandt", "whistler"
    ]

    static func interpret(_ query: String) -> Interpretation {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return Interpretation(facets: [], routes: []) }
        let text = term.lowercased()
        let words = Set(text.split(whereSeparator: { !$0.isLetter }).map(String.init))
        func has(_ vocabulary: Set<String>) -> Bool { !words.isDisjoint(with: vocabulary) }
        func matches(_ field: String) -> Bool { field.localizedStandardContains(term) }

        var providers: [RemoteProviderID] = []
        func add(_ provider: RemoteProviderID) {
            if providers.count < 3, !providers.contains(provider) { providers.append(provider) }
        }
        // A full literal name, surname, title, or tag in a small publisher catalogue gives it a
        // place ahead of broad catalogues. Match artist tokens as whole words to avoid calling
        // a short fragment in a name an artist query.
        let named = shelves.filter { shelf in
            shelf.artists.contains { artist in
                matches(artist) && !words.isEmpty &&
                    words.isSubset(of: Set(artist.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)))
            }
        }
        for shelf in named { add(shelf.provider) }
        for shelf in shelves where shelf.terms.contains(where: matches) { add(shelf.provider) }

        var facets: [Facet] = []
        var remaining = words
        func note(_ facet: Facet, tokens: Set<String>) {
            guard !tokens.isEmpty else { return }
            facets.append(facet)
            remaining.subtract(tokens)
        }
        let knownArtist = has(museumArtists)
        if !named.isEmpty || knownArtist {
            // For a verified name all the input words belong to that name. A museum surname
            // is a weaker cue; it may be accompanied by a medium or subject.
            note(.artist, tokens: named.isEmpty ? words.intersection(museumArtists) : words)
        }
        let location = countries.contains(text) ? words : words.intersection(geographicWords)
        note(.geography, tokens: location)
        note(.medium, tokens: words.intersection(media))
        var style = words.intersection(styles)
        for phrase in ["art nouveau", "art deco"] where text.range(of: phrase, options: .diacriticInsensitive) != nil {
            style.formUnion(phrase.split(separator: " ").map(String.init))
        }
        note(.style, tokens: style)
        remaining.subtract(["a", "an", "and", "by", "in", "of", "on", "the", "with", "canvas", "paper"])
        // With a known museum surname, a given name alone is not evidence of a subject.
        if facets.isEmpty || (!remaining.isEmpty && !knownArtist) { facets.insert(.subject, at: 0) }

        if has(["space", "nebula", "galaxy", "moon", "lunar", "astronaut", "saturn", "jupiter", "mars"]) { add(.nasa) }
        // Preserve the live Met route for the print and architecture terms it served in Cycle IX.
        if has(["gothic", "architecture", "cathedral", "woodcut", "etching"]) {
            add(.saam)
            add(.met)
        }
        add(.nga)
        add(.saam)
        return Interpretation(facets: facets, routes: providers.map { Route(provider: $0, query: term) })
    }

    static func routes(for query: String) -> [Route] { interpret(query).routes }

    /// Only split a single medium at an edge. The other side stays a phrase, so a free-form
    /// request never becomes a bag of interchangeable keywords.
    static func ngaMediumFallback(for query: String) -> NGACorpus.MediumQuery? {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard (2...5).contains(words.count), words.filter({ media.contains($0.lowercased()) }).count == 1,
              let first = words.first, let last = words.last else { return nil }
        if media.contains(last.lowercased()) {
            return NGACorpus.MediumQuery(medium: String(last), phrase: words.dropLast().joined(separator: " "))
        }
        if media.contains(first.lowercased()) {
            return NGACorpus.MediumQuery(medium: String(first), phrase: words.dropFirst().joined(separator: " "))
        }
        return nil
    }

    typealias Fetch = (RemoteProviderID, CatalogSearchOptions, Int, CatalogPageProgress?) async throws -> RemoteSearchPage

    /// Links alone cannot establish that two publishers describe the same licensed work.
    /// Incomplete attribution, different licenses, and page-only references remain distinct.
    private struct PublishedWork: Hashable {
        let page, original, licensePage, license, creator, credit: String
        let version: String?

        init?(_ ref: WallpaperReference) {
            guard let catalog = ref.catalog, !catalog.browseOnly,
                  let artist = catalog.creator?.name, let credit = catalog.credit,
                  let license = ref.license, let licenseURL = ref.licenseURL,
                  [artist, credit, license].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  CatalogURL.isHTTPS(ref.sourcePageURL), CatalogURL.isHTTPS(ref.originalURL), CatalogURL.isHTTPS(licenseURL),
                  ref.sourcePageURL.absoluteString != ref.originalURL.absoluteString else { return nil }
            page = ref.sourcePageURL.absoluteString
            original = ref.originalURL.absoluteString
            licensePage = licenseURL.absoluteString
            self.license = license
            version = ref.licenseVersion
            creator = artist
            self.credit = credit
        }
    }
    private struct Candidate {
        let reference: WallpaperReference
        let work: PublishedWork?
    }

    private final class Source {
        let route: Route
        var status: Status = .queued
        var page = 1
        var nextPage: Int?
        var count = 0
        var early = 2
        var target = 6
        var pending: ArraySlice<Candidate> = []
        var ids = Set<String>()
        var filteredCount = 0
        var upstreamHidden = 0
        var appliedInterpretation: String?
        var attempt = UUID()
        var task: Task<Void, Never>?
        init(_ route: Route) { self.route = route }
        var state: SourceState {
            SourceState(provider: route.provider, query: route.query, status: status, acceptedCount: count,
                        hiddenCount: upstreamHidden + filteredCount,
                        hasMore: status == .ready && (!pending.isEmpty || nextPage != nil),
                        appliedInterpretation: appliedInterpretation)
        }
    }

    private let fetch: Fetch
    private let now: () -> Date
    private var cooldowns: [RemoteProviderID: Date] = [:]
    private var sources: [Source] = []
    private var results: [WallpaperReference] = []
    private var visibleWorks = Set<PublishedWork>()
    private var running = Set<UUID>()
    private var query = ""
    private var filter = Filter.all
    private var update: ((Snapshot) -> Void)?
    private var generation = UUID()

    convenience init(library: CatalogLibrary) {
        self.init { provider, options, page, progress in
            if provider == .nga, let fallback = Self.ngaMediumFallback(for: options.query) {
                return try await library.searchNGA(options, page: page, mediumFallback: fallback)
            }
            return try await library.search(provider, query: options, page: page, onOrderedProgress: progress)
        }
    }

    init(now: @escaping () -> Date = Date.init, fetch: @escaping Fetch) {
        self.now = now
        self.fetch = fetch
    }

    deinit { for source in sources { source.task?.cancel() } }

    func start(theme: Theme, filter: Filter = .all, onUpdate: @escaping (Snapshot) -> Void) {
        start(query: theme.rawValue, sources: theme.routes, filter: filter, onUpdate: onUpdate)
    }

    func start(query: String, sources requested: [Route]? = nil, filter: Filter = .all,
               onUpdate: @escaping (Snapshot) -> Void) {
        cancel()
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.filter = filter
        self.update = onUpdate
        var used = Set<RemoteProviderID>()
        if !self.query.isEmpty {
            for route in requested ?? Self.routes(for: query) {
                let text = route.query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.supportedProviders.contains(route.provider), !text.isEmpty, used.insert(route.provider).inserted else { continue }
                let source = Source(Route(provider: route.provider, query: text))
                if let until = cooldowns[route.provider], until > now() { source.status = .cooldown(until: until) }
                sources.append(source)
                if sources.count == 3 { break }
            }
        }
        pump()
    }

    func retry(_ provider: RemoteProviderID) {
        guard let s = sources.first(where: { $0.route.provider == provider }) else { return }
        switch s.status {
        case .failed: break
        case .cooldown(let until) where until <= now(): break
        default: return
        }
        s.status = .queued
        pump()
    }

    func loadMore(_ provider: RemoteProviderID) {
        guard let s = sources.first(where: { $0.route.provider == provider }), s.state.hasMore else { return }
        s.target = s.count + 6
        s.early = s.count + 2
        if s.pending.isEmpty, let next = s.nextPage {
            s.page = next
            s.nextPage = nil
            s.status = .queued
        }
        pump()
    }

    func cancel() {
        generation = UUID()
        for s in sources { s.task?.cancel() }
        sources.removeAll()
        results.removeAll()
        visibleWorks.removeAll()
        update = nil
    }

    private func pump() {
        let epoch = generation
        for s in sources where s.status == .queued {
            guard running.count < 2 else { break }
            s.status = .loading
            s.attempt = UUID()
            let attempt = s.attempt, route = s.route, page = s.page, fetch = self.fetch
            running.insert(attempt)
            s.task = Task { [weak self, weak s] in
                // A cancelled decoder or network client can take time to unwind. Keep its slot
                // until it actually returns, even when a replacement search is already queued.
                defer { self?.finished(attempt, epoch: epoch) }
                guard !Task.isCancelled else { return }
                let progress: CatalogPageProgress = { [weak self, weak s] rows, _ in
                    guard let self, let s, self.generation == epoch, s.attempt == attempt, s.status == .loading else { return }
                    if self.accept(rows, for: s) { self.publish() }
                }
                do {
                    let result = try await fetch(route.provider, CatalogSearchOptions(query: route.query), page, progress)
                    guard let self, let s, !Task.isCancelled, self.generation == epoch, s.attempt == attempt else { return }
                    _ = self.accept(result.wallpapers, for: s)
                    s.upstreamHidden += result.hiddenCount
                    if let interpretation = result.appliedInterpretation { s.appliedInterpretation = interpretation }
                    // NASA can consume one additional page when the requested page is fully filtered.
                    let advanced = route.provider == .nasa && result.currentPage == page + 1
                    s.nextPage = (result.currentPage == page || advanced) && result.hasMorePages ? result.currentPage + 1 : nil
                    s.status = .ready
                    s.task = nil
                } catch {
                    guard let self, let s, !Task.isCancelled, self.generation == epoch, s.attempt == attempt else { return }
                    if case RemoteProviderError.rateLimited(let interval) = error {
                        let wait = interval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 60
                        let until = max(self.now().addingTimeInterval(wait), self.cooldowns[route.provider] ?? .distantPast)
                        self.cooldowns[route.provider] = until
                        s.status = .cooldown(until: until)
                    } else { s.status = .failed(error.localizedDescription) }
                    s.task = nil
                }
            }
        }
        publish()
    }

    private func finished(_ attempt: UUID, epoch: UUID) {
        running.remove(attempt)
        if update != nil, generation == epoch || sources.contains(where: { $0.status == .queued }) { pump() }
    }

    private func accept(_ rows: [WallpaperReference], for source: Source) -> Bool {
        var changed = false
        for ref in rows where ref.provider == source.route.provider && source.ids.insert(ref.identityKey).inserted {
            changed = true
            if filter == .usableOnly, !CatalogLibrary.canUse(ref) { source.filteredCount += 1; continue }
            source.pending.append(Candidate(reference: ref, work: PublishedWork(ref)))
        }
        return changed
    }

    private func publish() {
        // Rotate the first tranche between ready buffers. A settled source can immediately
        // supply its remaining rows up to its own quota, even while a sibling is still loading.
        func pruneVisible(_ source: Source) {
            while let work = source.pending.first?.work, visibleWorks.contains(work) { source.pending.removeFirst() }
        }
        func drain(earlyOnly: Bool) {
            var appended: Bool
            repeat {
                appended = false
                for s in sources {
                    pruneVisible(s)
                    let limit = earlyOnly || s.status == .loading || s.status == .queued ? s.early : s.target
                    guard s.count < limit, let candidate = s.pending.popFirst() else { continue }
                    if let work = candidate.work { visibleWorks.insert(work) }
                    results.append(candidate.reference)
                    s.count += 1
                    appended = true
                }
            } while appended
        }
        drain(earlyOnly: true)
        drain(earlyOnly: false)
        update?(Snapshot(query: query, results: results, sources: sources.map(\.state)))
    }
}
