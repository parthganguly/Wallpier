import Foundation

/// Weasyl: text and source lines only, from the site's documented keyless routes.
///
/// Wallpier contacts exactly two endpoints, `GET /api/submissions/frontpage` and
/// `GET /api/users/<owner_login>/gallery` (https://projects.weasyl.com/weasylapi/), with no
/// authentication, and keeps each submission's title, uploader account and a verified link to its own
/// page (https://www.weasyl.com/policy/tos). It never decodes the response's `media` object, never
/// requests a picture, and never keeps a feed on disk: an in-memory copy lives for minutes so one
/// browsing session doesn't refetch it. Submissions are shown only when they are visual,
/// general-audience, and carry an exact numeric ID whose verified link names the same ID. Weasyl
/// reports an uploader account, not a verified maker, so Wallpier shows "Uploaded by" and never a
/// creator credit; the gallery route's rows additionally carry the exact account identity they
/// verified against, as a posting account — never as an artist.
struct WeasylCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .weasyl
    /// The site's own human-browsable front page, opened when "View at source" acts on no selection.
    let endpoint = URL(string: "https://www.weasyl.com/frontpage")!
    let hosts: Set<String> = ["www.weasyl.com"]

    static let frontpage = URL(string: "https://www.weasyl.com/api/submissions/frontpage")!
    /// The documented feed was captured at about 80 KB for 100 submissions; the bound leaves headroom
    /// without ever admitting an unbounded body.
    static let maximumFeedBytes: Int64 = 1_000_000
    /// The server's own sample is one frontpage; a larger response is truncated to this bound.
    static let maximumFeedRecords = 200
    static let maximumTagsPerSubmission = 12
    static let maximumTagLength = 40
    static let maximumLoginLength = 60
    static let maximumLinkLength = 200

    private let cache: WeasylFeedCache
    private let galleryCache: WeasylGalleryCache

    init(cache: WeasylFeedCache = WeasylFeedCache(), galleryCache: WeasylGalleryCache = WeasylGalleryCache()) {
        self.cache = cache
        self.galleryCache = galleryCache
    }

    // MARK: Searching the bounded feed

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        // Each route is one bounded, recent sample: there is exactly one page, fetched only on request.
        guard page == 1 else { throw RemoteProviderError.invalidData }
        if let account = options.account {
            let sample = try await gallerySample(for: account.id, transport: transport, cachePolicy: .allowCache)
            let references = sample.submissions.filter { Self.matches(options.trimmedQuery, $0) }
                .map { Self.accountReference(for: $0, account: account) }
            return RemoteSearchPage(
                wallpapers: references, currentPage: 1, lastPage: 1, total: references.count,
                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                hiddenCount: sample.totalRecords - sample.submissions.count)
        }
        let feed = try await self.feed(transport: transport)
        let matches = feed.submissions.filter { Self.matches(options.trimmedQuery, $0) }.map(Self.reference)
        return RemoteSearchPage(
            wallpapers: matches, currentPage: 1, lastPage: 1, total: matches.count,
            rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
            hiddenCount: feed.totalRecords - feed.submissions.count
        )
    }

    /// Revalidates a shown submission against a fresh fetch: same exact numeric ID, still eligible,
    /// and still the same uploader account. Anything else is reported, never patched.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue,
              let submissionID = Int(reference.wallpaperID), submissionID > 0 else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        if let account = reference.catalog?.account {
            let sample = try await gallerySample(for: account.id, transport: transport, cachePolicy: .alwaysFetch)
            guard let match = sample.submissions.first(where: { $0.id == submissionID }) else {
                throw RemoteProviderError.catalogOriginalIneligible
            }
            return Self.accountReference(for: match, account: account)
        }
        let feed = try await self.feed(transport: transport, cachePolicy: .alwaysFetch)
        guard let match = feed.submissions.first(where: { $0.id == submissionID }),
              match.ownerLogin == reference.uploader else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return Self.reference(for: match)
    }

    /// The always-visible scope line: says plainly that no pictures appear here and where the artwork is.
    static let scopeNotice = "Text only, no images: titles, uploaders and links. Open a result to see the artwork on Weasyl."

    // MARK: Text catalogue card

    /// The browse-only card's lines: title, the uploading account, the sample the row came from where
    /// it is an account gallery, the site, and the direct source URL. No creator line: Weasyl
    /// identifies an account, not a verified maker.
    static func cardText(for reference: WallpaperReference) -> String? {
        guard reference.provider == .weasyl else { return nil }
        let uploadedBy = reference.uploader.map { DisplayText.clean($0) }.flatMap { $0.isEmpty ? nil : "Uploaded by \($0)" }
        let link = DisplayText.clean(reference.sourcePageURL.absoluteString, limit: maximumLinkLength)
        var lines = [reference.displayTitle, uploadedBy]
        if reference.catalog?.account != nil {
            lines.append("Recent posts from this account’s gallery")
        }
        lines.append("View on Weasyl ↗")
        lines.append(link)
        return lines.compactMap { $0 }.joined(separator: "\n")
    }

    /// A local filter over the returned feed only: title, the uploading account or its login, and the
    /// submission's own text tags. Nothing here asks the site for anything.
    static func matches(_ query: String, _ submission: WeasylSubmission) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return ([submission.title ?? "", submission.owner ?? "", submission.ownerLogin] + submission.tags)
            .contains { $0.localizedStandardContains(trimmed) }
    }

    // MARK: The feed

    private enum CachePolicy { case allowCache, alwaysFetch }

    private func feed(transport: CatalogTransport, cachePolicy: CachePolicy = .allowCache) async throws -> WeasylFeedCache.Feed {
        if cachePolicy == .allowCache, let cached = await cache.current() { return cached }
        try await cache.throwIfRefused()
        // A lenient wrapper hides one malformed submission without hiding the feed.
        let entries = try await refusalAware {
            try await transport.json([WeasylFeedRecord.Lenient].self, from: Self.frontpage, maximumBytes: Self.maximumFeedBytes)
        }
        let records = entries.prefix(Self.maximumFeedRecords).compactMap(\.value)
        let feed = WeasylFeedCache.Feed(totalRecords: records.count, submissions: records.compactMap(Self.eligible))
        await cache.store(feed)
        return feed
    }

    /// One bounded account gallery fetch: `GET /api/users/<owner_login>/gallery`, the site's
    /// documented keyless route. The response's `submissions` run through the same visual/general/
    /// ID/link checks as the frontpage, and then only records whose own `owner_login` names exactly
    /// this account are shown — a returned mismatch is refused, never displayed. The site's own page
    /// cursors (`nextid`, `backid`) are never used: one fetched response is the whole sample.
    private func gallerySample(for login: String, transport: CatalogTransport, cachePolicy: CachePolicy) async throws -> WeasylGalleryCache.Sample {
        guard let slug = Self.exactLogin(login), let url = Self.galleryURL(login: slug) else {
            throw RemoteProviderError.invalidData
        }
        if cachePolicy == .allowCache, let cached = await galleryCache.current(for: slug) { return cached }
        try await cache.throwIfRefused()
        let response = try await refusalAware {
            try await transport.json(WeasylGalleryResponse.self, from: url, maximumBytes: Self.maximumFeedBytes)
        }
        let records = response.submissions.prefix(Self.maximumFeedRecords).compactMap(\.value)
        let mine = records.compactMap(Self.eligible).filter { $0.ownerLogin == slug }
        let sample = WeasylGalleryCache.Sample(totalRecords: records.count, submissions: mine)
        await galleryCache.store(sample, for: slug)
        return sample
    }

    /// Hold a refusal from either documented route so switching sources does not repeat a blocked request.
    private func refusalAware<T>(_ request: () async throws -> T) async throws -> T {
        do { return try await request() }
        catch RemoteProviderError.httpStatus(403) {
            await cache.noteRefusal()
            throw WeasylAccessError.refused
        }
    }

    /// The gallery route's URL for an already-validated login; the slug's strict bounds are what make
    /// plain interpolation safe.
    static func galleryURL(login: String) -> URL? {
        guard let slug = exactLogin(login) else { return nil }
        return URL(string: "https://www.weasyl.com/api/users/\(slug)/gallery")
    }

    /// The one account-slug form a request may be built from, denied before any request: 1–60
    /// lowercase ASCII letters, digits, hyphens or underscores, starting alphanumeric. Anything else —
    /// mixed case, spaces, `..`, `/`, `@`, `%`, non-ASCII — is refused.
    static func exactLogin(_ value: String) -> String? {
        guard !value.isEmpty, value.count <= maximumLoginLength else { return nil }
        guard value.allSatisfy({ character in
            character.isASCII && (character.isLowercase || character.isWholeNumber || character == "-" || character == "_")
        }), let first = value.first, first != "-", first != "_" else { return nil }
        return value
    }

    /// The response shape as documented and observed; `media` is deliberately absent, so no picture
    /// address ever reaches Wallpier's memory from this source.
    struct WeasylFeedRecord: Decodable, Equatable {
        let type: String?
        let subtype: String?
        let rating: String?
        let submitid: Int?
        let title: String?
        let owner: String?
        let ownerLogin: String?
        let tags: [String?]?
        let link: String?

        private enum CodingKeys: String, CodingKey {
            case type, subtype, rating, submitid, title, owner, tags, link
            case ownerLogin = "owner_login"
        }

        struct Lenient: Decodable {
            let value: WeasylFeedRecord?
            init(from decoder: Decoder) throws { value = try? WeasylFeedRecord(from: decoder) }
        }
    }

    /// The one gallery response supplies the sample through its submissions field.
    struct WeasylGalleryResponse: Decodable {
        let submissions: [WeasylFeedRecord.Lenient]
    }

    /// A submission whose reported identity and links all verified locally.
    struct WeasylSubmission: Equatable {
        let id: Int
        let title: String?
        let owner: String?
        /// The account that uploaded the work — never presented as its creator.
        let ownerLogin: String
        let tags: [String]
        let link: URL
    }

    /// Only visual, general-audience submissions with an exact positive numeric ID whose verified
    /// link names that same ID on the site's own host; nil otherwise.
    static func eligible(_ record: WeasylFeedRecord) -> WeasylSubmission? {
        guard record.type == "submission", record.subtype == "visual", record.rating == "general",
              let id = record.submitid, id > 0,
              let login = record.ownerLogin?.trimmingCharacters(in: .whitespacesAndNewlines),
              !login.isEmpty, login.count <= maximumLoginLength,
              let raw = record.link, raw.count <= maximumLinkLength,
              let link = submissionLink(raw, id: id) else { return nil }
        let tags = (record.tags ?? []).prefix(maximumTagsPerSubmission).compactMap { tag -> String? in
            guard let trimmed = tag?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty, trimmed.count <= maximumTagLength else { return nil }
            return trimmed
        }
        return WeasylSubmission(id: id, title: record.title, owner: record.owner, ownerLogin: login, tags: tags, link: link)
    }

    /// `https://www.weasyl.com/submission/<id>` with an optional single slug, verified to name the
    /// same ID the record reports. A link is never trusted on its own.
    static func submissionLink(_ raw: String, id: Int) -> URL? {
        guard raw.count <= maximumLinkLength, let url = URL(string: raw),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              url.host?.lowercased() == "www.weasyl.com",
              url.query == nil, url.fragment == nil else { return nil }
        let parts = url.pathComponents   // ["/", "submission", "<id>"(, "<slug>")]
        guard parts.count == 3 || parts.count == 4, parts[1] == "submission",
              let linkedID = Int(parts[2]), linkedID == id, linkedID > 0 else { return nil }
        return url
    }

    static func reference(for submission: WeasylSubmission) -> WallpaperReference {
        // Text-only: there is no media address to keep, so every URL in the reference is the
        // submission's own verified page, and the card requests no image at all.
        WallpaperReference(
            providerIdentifier: RemoteProviderID.weasyl.rawValue, wallpaperID: String(submission.id),
            sourcePageURL: submission.link, originalURL: submission.link,
            previewURL: submission.link, thumbnailURL: submission.link,
            width: 0, height: 0, uploader: submission.ownerLogin, tags: submission.tags, cachedLocalPath: nil,
            title: submission.title,
            catalog: CatalogRecord(creator: nil, credit: nil, browseOnly: true)
        )
    }

    /// An account gallery's row: the same text-only card, with the exact account in `record`'s
    /// `account` role — the record's own `owner_login`, which the account filter has already proven
    /// equals the requested slug — and still no creator. The account posted the work; Wallpier never
    /// claims the account made it.
    static func accountReference(for submission: WeasylSubmission, account: CatalogCreator) -> WallpaperReference {
        var reference = reference(for: submission)
        reference.catalog = CatalogRecord(account: CatalogCreator(id: submission.ownerLogin, name: submission.owner ?? account.name),
                                          browseOnly: true)
        return reference
    }

    // MARK: CatalogAdapter's media and page rules

    /// No media is ever allowed from this source: the frontpage's pictures are not used at all.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool { false }

    /// Only the verified submission page itself, naming the exact ID of the shown work.
    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let linkedID = Int(id), linkedID > 0 else { return false }
        return Self.submissionLink(url.absoluteString, id: linkedID) == url
    }
}

/// Weasyl declined access to one of the documented catalogue routes.
enum WeasylAccessError: Error, Equatable, LocalizedError {
    case refused

    var errorDescription: String? {
        "Weasyl declined access to its catalogue (HTTP 403). Use View at Source to browse the official website, or try the catalogue again later."
    }
}

/// The feed's short, in-memory resting place: one bounded copy, never written to disk, dropped when
/// its lifetime passes so a later request refetches rather than growing old.
actor WeasylFeedCache {
    struct Feed {
        let totalRecords: Int
        let submissions: [WeasylCatalogAdapter.WeasylSubmission]
    }

    static let defaultLifetime: TimeInterval = 180

    private var feed: Feed?
    private var fetchedAt: Date?
    private var refusedAt: Date?
    private let lifetime: TimeInterval
    private let now: () -> Date

    /// Rethrows a recent refusal instead of asking Weasyl again; clears itself after the lifetime.
    func throwIfRefused() throws {
        guard let refusedAt else { return }
        if now().timeIntervalSince(refusedAt) < lifetime { throw WeasylAccessError.refused }
        self.refusedAt = nil
    }

    func noteRefusal() { refusedAt = now() }

    /// `now` is injected so tests can advance time deterministically.
    init(lifetime: TimeInterval = WeasylFeedCache.defaultLifetime, now: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime
        self.now = now
    }

    func current() -> Feed? {
        guard let feed, let fetchedAt, now().timeIntervalSince(fetchedAt) < lifetime, lifetime > 0 else { return nil }
        return feed
    }

    func store(_ feed: Feed) {
        self.feed = feed
        self.fetchedAt = now()
    }

    func clear() {
        feed = nil
        fetchedAt = nil
    }
}

/// An in-memory copy of the most recently opened account gallery.
actor WeasylGalleryCache {
    struct Sample {
        /// How many submission records the one response held, before eligibility or account filtering.
        let totalRecords: Int
        /// The exact account's eligible visual, general-audience submissions.
        let submissions: [WeasylCatalogAdapter.WeasylSubmission]
    }

    static let defaultLifetime: TimeInterval = WeasylFeedCache.defaultLifetime
    private var entry: (login: String, sample: Sample, fetchedAt: Date)?
    private let lifetime: TimeInterval
    private let now: @Sendable () -> Date

    /// `now` is injected so tests can advance time deterministically.
    init(lifetime: TimeInterval = WeasylGalleryCache.defaultLifetime, now: @escaping @Sendable () -> Date = Date.init) {
        self.lifetime = lifetime
        self.now = now
    }

    func current(for login: String) -> Sample? {
        guard let entry, entry.login == login, now().timeIntervalSince(entry.fetchedAt) < lifetime else { return nil }
        return entry.sample
    }

    func store(_ sample: Sample, for login: String) {
        entry = (login, sample, now())
    }
}
