import Foundation

/// Weasyl: text and source lines only, from the site's documented keyless frontpage feed.
///
/// Wallpier contacts exactly one endpoint, `GET /api/submissions/frontpage`
/// (https://projects.weasyl.com/weasylapi/), with no authentication, and keeps each submission's
/// title, uploader account and a verified link to its own page (https://www.weasyl.com/policy/tos).
/// It never decodes the response's `media` object, never requests a picture, and never keeps the
/// feed on disk: an in-memory copy lives for minutes so one browsing session doesn't refetch it.
/// Submissions are shown only when they are visual, general-audience, and carry an exact numeric
/// ID whose verified link names the same ID. Weasyl's frontpage reports an uploader account, not a
/// verified maker, so Wallpier shows "Uploaded by" and never a creator credit.
///
/// A per-account gallery route (`GET /api/users/<owner_login>/gallery`) is deliberately absent: it
/// is only added once that route's own captured proof has been reviewed.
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

    init(cache: WeasylFeedCache = WeasylFeedCache()) {
        self.cache = cache
    }

    // MARK: Searching the bounded feed

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        // The feed is one bounded, recent sample: there is exactly one page, fetched only on request.
        guard page == 1 else { throw RemoteProviderError.invalidData }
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
        let feed = try await self.feed(transport: transport, cachePolicy: .alwaysFetch)
        guard let match = feed.submissions.first(where: { $0.id == submissionID }),
              match.ownerLogin == reference.uploader else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return Self.reference(for: match)
    }

    // MARK: Text catalogue card

    /// The browse-only card's lines: title, the uploading account, the site, and the direct source URL.
    /// No creator line: the frontpage identifies an account, not a verified maker.
    static func cardText(for reference: WallpaperReference) -> String? {
        guard reference.provider == .weasyl else { return nil }
        let uploadedBy = reference.uploader.map { DisplayText.clean($0) }.flatMap { $0.isEmpty ? nil : "Uploaded by \($0)" }
        let link = DisplayText.clean(reference.sourcePageURL.absoluteString, limit: maximumLinkLength)
        return [reference.displayTitle, uploadedBy, "View on Weasyl ↗", link]
            .compactMap { $0 }.joined(separator: "\n")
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
        // A lenient wrapper hides one malformed submission without hiding the feed.
        let entries = try await transport.json([WeasylFeedRecord.Lenient].self, from: Self.frontpage, maximumBytes: Self.maximumFeedBytes)
        let records = entries.prefix(Self.maximumFeedRecords).compactMap(\.value)
        let feed = WeasylFeedCache.Feed(totalRecords: records.count, submissions: records.compactMap(Self.eligible))
        await cache.store(feed)
        return feed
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

    // MARK: CatalogAdapter's media and page rules

    /// No media is ever allowed from this source: the frontpage's pictures are not used at all.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool { false }

    /// Only the verified submission page itself, naming the exact ID of the shown work.
    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let linkedID = Int(id), linkedID > 0 else { return false }
        return Self.submissionLink(url.absoluteString, id: linkedID) == url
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
    private let lifetime: TimeInterval
    private let now: () -> Date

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
