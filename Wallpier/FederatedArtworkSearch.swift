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
    }

    struct Snapshot: Equatable {
        let query: String
        let results: [WallpaperReference]
        let sources: [SourceState]
        var isSearching: Bool { sources.contains { $0.status == .queued || $0.status == .loading } }
    }

    /// Literal searches select providers, but pass the original trimmed text to every adapter.
    static func routes(for query: String) -> [Route] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let words = Set(term.lowercased().split(whereSeparator: { !$0.isLetter }))
        let providers: [RemoteProviderID]
        if !words.isDisjoint(with: ["space", "nebula", "galaxy", "moon", "lunar", "astronaut"]) {
            providers = [.portfolios, .nasa, .saam]
        } else if !words.isDisjoint(with: ["gothic", "architecture", "cathedral", "woodcut", "etching"]) {
            providers = [.saam, .met, .nga]
        } else if !words.isDisjoint(with: ["fantasy", "game", "castle"]) {
            providers = [.portfolios, .wesnoth, .morevna]
        } else if !words.isDisjoint(with: ["morevna", "anime", "animation", "background"]) {
            providers = [.morevna, .portfolios, .saam]
        } else {
            providers = [.portfolios, .saam, .nga]
        }
        return providers.map { Route(provider: $0, query: term) }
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
        var attempt = UUID()
        var task: Task<Void, Never>?
        init(_ route: Route) { self.route = route }
        var state: SourceState {
            SourceState(provider: route.provider, query: route.query, status: status, acceptedCount: count,
                        hiddenCount: upstreamHidden + filteredCount,
                        hasMore: status == .ready && (!pending.isEmpty || nextPage != nil))
        }
    }

    private static let supported: Set<RemoteProviderID> = [.portfolios, .wesnoth, .morevna, .nga, .saam, .met, .nasa]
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
            try await library.search(provider, query: options, page: page, onOrderedProgress: progress)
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
                guard Self.supported.contains(route.provider), !text.isEmpty, used.insert(route.provider).inserted else { continue }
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
                    s.nextPage = result.currentPage == page && result.hasMorePages ? page + 1 : nil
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
