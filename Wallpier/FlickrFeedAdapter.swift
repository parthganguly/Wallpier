import Foundation

/// Flickr's public, unkeyed tagged recent-upload Atom feeds, exactly as documented at
/// https://www.flickr.com/services/feeds/ — `photos_public.gne` filtered to a fixed tag. This is only
/// what the feed itself lists (its current sample of recent tagged uploads): never a global search,
/// never galleries. Rows are text-only source cards — no artwork, thumbnail, avatar or enclosure is
/// ever fetched from any host, so nothing here can be set as a wallpaper.
struct FlickrFeedAdapter: CatalogAdapter {
    let id: RemoteProviderID = .flickr
    let endpoint = URL(string: FlickrFeedAdapter.serviceURL)!
    let hosts: Set<String> = ["www.flickr.com"]

    /// The notice Flickr's terms of use require applications to place prominently.
    static let attributionNotice = "This product uses the Flickr API but is not endorsed or certified by SmugMug, Inc."
    /// Flickr's terms allow at most 30 user photos displayed per page; the feeds themselves list 20.
    static let maximumPhotosPerPage = 30
    /// Every feed document is refused above this size before parsing, and the parser re-refuses it.
    static let maximumFeedBytes: Int64 = 1_000_000
    /// The reload window: a feed's parsed sample lives in memory at most 24 hours — Flickr's own terms
    /// ask that stored Flickr information be dropped within a day — and is never persisted or polled.
    static let reloadWindow: TimeInterval = 24 * 60 * 60

    /// The two documented feeds this provider reads, in page order. Each feed is one page of results;
    /// there is no pagination beyond them and no other tag is ever requested.
    private static let feeds = ["digitalart", "illustration"]
    /// The photo page's exact shape, bound to the feed's own `tag:flickr.com,2005:/photo/<id>` identity.
    private static let photoIDPrefix = "tag:flickr.com,2005:/photo/"
    private static let serviceURL = "https://www.flickr.com/services/feeds/photos_public.gne"

    private let window: FeedWindow

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        window = FeedWindow(lifetime: Self.reloadWindow, now: now)
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        guard page >= 1, page <= Self.feeds.count else { throw RemoteProviderError.invalidData }
        let tag = Self.feeds[page - 1]
        let parsed = try await Self.sample(tag, transport: transport, window: window)
        // The user's text filters this returned sample locally; Flickr itself is never searched again.
        let lowered = options.trimmedQuery.lowercased()
        let matched = parsed.entries.filter { entry in
            if let creator = options.creator, entry.authorNSID != creator.id { return false }
            return lowered.isEmpty
                || entry.title.lowercased().contains(lowered)
                || entry.authorName.lowercased().contains(lowered)
        }
        let shown = matched.prefix(Self.maximumPhotosPerPage)
        let references = shown.map { self.card(for: $0, tag: tag) }
        return RemoteSearchPage(
            wallpapers: references, currentPage: page, lastPage: Self.feeds.count,
            total: references.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
            hiddenCount: parsed.dropped + matched.count - references.count)
    }

    /// Re-derives a saved card from the feeds' own samples. A photo the feeds no longer list is gone,
    /// never substituted; the call can't fetch or invent media, so nothing else can be offered.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, Int(reference.wallpaperID) != nil else {
            throw RemoteProviderError.notOpenAccess
        }
        for tag in Self.feeds {
            let parsed = try await Self.sample(tag, transport: transport, window: window)
            if let entry = parsed.entries.first(where: { $0.photoID == reference.wallpaperID }) {
                return card(for: entry, tag: tag)
            }
        }
        throw RemoteProviderError.notOpenAccess
    }

    /// Text-only: no artwork, thumbnail, avatar or enclosure is ever requested from any host.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool { false }

    /// Only the exact photo page the feed itself reported for this photo: https, on www.flickr.com,
    /// shaped `/photos/<profile-slug>/<numeric ID>/`, with the ID matching this row.
    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let photo = Int(id), photo > 0, CatalogURL.isHTTPS(url),
              url.host?.lowercased() == "www.flickr.com", url.query == nil else { return false }
        return Self.photoPage(url, photo: photo) != nil
    }

    // MARK: - Parsing the documented Atom sample

    struct Entry: Equatable {
        let title: String
        /// The photo's own page, exactly as the feed's `link rel="alternate"` reported it.
        let photoPage: URL
        let photoID: String
        let authorName: String
        /// The account identity from Flickr's documented `urn:flickr:user` namespace, so the
        /// displayed name is bound to an account rather than standing alone.
        let authorNSID: String
    }

    /// Parses one feed document. Returns the entries that verified, plus how many the source
    /// listed that Wallpier dropped because their identity or links could not be verified.
    /// Everything the feed embeds — HTML content, enclosures, avatars, media elements — is ignored.
    static func parse(_ data: Data) throws -> (entries: [Entry], dropped: Int) {
        guard Int64(data.count) <= maximumFeedBytes else { throw RemoteProviderError.invalidData }
        let parser = FeedParser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.shouldResolveExternalEntities = false
        xml.delegate = parser
        guard xml.parse(), parser.sawFeed else { throw RemoteProviderError.invalidData }
        return (parser.entries, parser.dropped)
    }

    /// The exact page shape a feed entry must report: https on www.flickr.com, no query or fragment,
    /// `/photos/<profile-slug>/<numeric ID>/` with a canonical ID, optionally checked against the
    /// photo ID the entry's `tag:flickr.com,2005:/photo/<id>` identity is bound to.
    private static func photoPage(_ url: URL, photo: Int? = nil) -> (url: URL, id: String)? {
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == "www.flickr.com", url.query == nil else { return nil }
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              path.hasSuffix("/") else { return nil }
        let parts = path.split(separator: "/")
        guard parts.count == 3, parts[0] == "photos" else { return nil }
        let slug = String(parts[1]), identifier = String(parts[2])
        guard !slug.isEmpty, let number = Int(identifier), number > 0, String(number) == identifier,
              photo == nil || photo == number else { return nil }
        return (url, identifier)
    }

    private static func sample(_ tag: String, transport: CatalogTransport, window: FeedWindow) async throws
        -> (entries: [Entry], dropped: Int) {
        if let entries = await window.freshEntries(for: tag) { return (entries, 0) }
        let url = CatalogURL.make(serviceURL, [
            URLQueryItem(name: "tags", value: tag), URLQueryItem(name: "format", value: "atom")
        ])
        let data = try await transport.bytes(from: url, maximumBytes: maximumFeedBytes, accept: "application/atom+xml")
        let parsed = try parse(data)
        await window.store(parsed.entries, for: tag)
        return parsed
    }

    /// The reference a feed entry becomes: the exact reported page as its only address, the uploader
    /// named as a credit, and the account identity kept with the row. No CDN address is ever stored,
    /// so no image can be reconstructed later.
    func card(for entry: Entry, tag: String) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: id.rawValue, wallpaperID: entry.photoID,
            sourcePageURL: entry.photoPage, originalURL: entry.photoPage, previewURL: entry.photoPage,
            thumbnailURL: entry.photoPage, width: 0, height: 0, uploader: entry.authorName, tags: [tag],
            cachedLocalPath: nil, title: entry.title,
            catalog: CatalogRecord(creator: CatalogCreator(id: entry.authorNSID, name: entry.authorName), browseOnly: true))
    }

    /// The reload window itself: in-memory only, at most 24 hours old, dropped as soon as it expires.
    /// Nothing is written to disk and nothing fetches on a timer — a feed is read only when Discover
    /// asks for it and its window has run out.
    private actor FeedWindow {
        private let lifetime: TimeInterval
        private let now: @Sendable () -> Date
        private var samples: [String: (fetchedAt: Date, entries: [Entry])] = [:]

        init(lifetime: TimeInterval, now: @escaping @Sendable () -> Date) {
            self.lifetime = lifetime
            self.now = now
        }

        func freshEntries(for tag: String) -> [Entry]? {
            guard let sample = samples[tag] else { return nil }
            guard now().timeIntervalSince(sample.fetchedAt) < lifetime else {
                samples[tag] = nil
                return nil
            }
            return sample.entries
        }

        func store(_ entries: [Entry], for tag: String) {
            samples[tag] = (now(), entries)
        }
    }

    // MARK: - XMLParser

    /// Records only the few fields a card needs from the documented Atom shape; every other element —
    /// HTML content, `link rel="enclosure"`, `flickr:buddyicon`, media and category elements — is
    /// never recorded at all, so embedded media never reaches a reference or the network.
    private final class FeedParser: NSObject, XMLParserDelegate {
        private static let atom = "http://www.w3.org/2005/Atom"
        private static let flickr = "urn:flickr:user"

        private enum Field { case title, tagID, authorName, authorNSID }

        fileprivate private(set) var entries: [Entry] = []
        fileprivate private(set) var dropped = 0
        fileprivate private(set) var sawFeed = false

        private struct Pending {
            var title: String?
            var tagID: String?
            var authorName: String?
            var authorNSID: String?
            var alternates: [String] = []
        }

        private var pending: Pending?
        private var inAuthor = false
        private var field: (name: String, namespace: String, kind: Field)?
        private var buffer = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            guard field == nil else { return }   // A recorded field has no children worth reading.
            if namespaceURI == Self.atom {
                switch elementName {
                case "feed" where pending == nil && !sawFeed:
                    sawFeed = true
                case "entry" where sawFeed && pending == nil:
                    pending = Pending()
                case "author" where pending != nil:
                    inAuthor = true
                case "title" where pending != nil && !inAuthor && pending?.title == nil:
                    begin("title", .title)
                case "id" where pending != nil && !inAuthor && pending?.tagID == nil:
                    begin("id", .tagID)
                case "name" where inAuthor && pending?.authorName == nil:
                    begin("name", .authorName)
                case "link" where pending != nil:
                    if attributes["rel"] == "alternate", attributes["type"] == "text/html",
                       let href = attributes["href"], !href.isEmpty { pending?.alternates.append(href) }
                default: break
                }
            } else if namespaceURI == Self.flickr, elementName == "nsid",
                      inAuthor, pending?.authorNSID == nil {
                begin("nsid", .authorNSID)
            }
        }

        private func begin(_ name: String, _ kind: Field) {
            field = (name, Self.namespace(of: kind), kind)
            buffer = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard field != nil else { return }
            buffer += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if let open = field, elementName == open.name, namespaceURI == open.namespace {
                let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = text.isEmpty ? nil : text
                switch open.kind {
                case .title: pending?.title = value
                case .tagID: pending?.tagID = value
                case .authorName: pending?.authorName = value
                case .authorNSID: pending?.authorNSID = value
                }
                field = nil
            }
            switch (namespaceURI, elementName) {
            case (Self.atom, "author"): inAuthor = false
            case (Self.atom, "entry"):
                if let pending { finalize(pending) }
                self.pending = nil
            default: break
            }
        }

        private func finalize(_ pending: Pending) {
            guard let title = pending.title, !title.isEmpty,
                  pending.alternates.count == 1,
                  let href = URL(string: pending.alternates[0]),
                  let page = FlickrFeedAdapter.photoPage(href),
                  let tagID = pending.tagID, tagID == FlickrFeedAdapter.photoIDPrefix + page.id,
                  let name = pending.authorName, !name.isEmpty,
                  let nsid = pending.authorNSID, !nsid.isEmpty else {
                dropped += 1
                return
            }
            entries.append(Entry(title: title, photoPage: page.url, photoID: page.id, authorName: name, authorNSID: nsid))
        }

        private static func namespace(of kind: Field) -> String { kind == .authorNSID ? flickr : atom }
    }
}

extension WallpaperReference {
    /// The Flickr row's whole card, shown as source-linked text: the title as the source reported it,
    /// the uploader as a credit (never as the artist), the feed the row came from, the photo page,
    /// and the notice Flickr's terms require. Never blank — a title with nothing displayable still
    /// shows "Untitled" — because the row has no image to fall back to.
    var flickrCardText: String? {
        guard provider == .flickr else { return nil }
        var lines = [DisplayText.title(title)]
        let uploader = DisplayText.clean(uploader)
        if !uploader.isEmpty { lines.append("Uploaded by \(uploader)") }
        if let tag = tags.first, !tag.isEmpty { lines.append("Recent uploads tagged \(tag)") }
        lines.append("View on Flickr ↗")
        lines.append(FlickrFeedAdapter.attributionNotice)
        return lines.joined(separator: "\n")
    }
}
