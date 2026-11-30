import Foundation

/// OpenGameArt: a small, rolling sample read only from the two RSS feeds the site advertises. It is not a search
/// of the site; the query filters the cached sample. Each item's description is entity-escaped Drupal HTML that
/// is read as inert data (never displayed, never loaded in a web view) and is gated field by field:
/// - exactly one CC0 license, one `image/png` or `image/jpeg` file, and a recognised structure → native original;
/// - any other recognised license, archive, audio-adjacent or multi-file item → opens on its OpenGameArt page;
/// - missing license, unknown license host, audio art types, unknown ids or links → not shown.
/// Content the page marks as withheld (anything outside the known field blocks) is source-only and fetches no media.
/// The uploader account is never presented as the artist.
enum OpenGameArtFeed: CaseIterable {
    case latest, popular

    var url: URL {
        switch self {
        case .latest: return URL(string: "https://opengameart.org/latest/rss.xml")!
        case .popular: return URL(string: "https://opengameart.org/popular-this-week.xml")!
        }
    }
}

struct OpenGameArtFile: Equatable {
    let href: URL
    let mime: String
    let length: Int64
}

struct OpenGameArtItem: Equatable {
    struct License: Equatable { let name: String; let url: URL }

    let nodeID: String
    let title: String
    let page: URL
    let uploader: String
    let artType: String
    let tags: [String]
    let licenses: [License]
    /// True when the page carries content outside the known field blocks or has no Files field.
    let withheld: Bool
    /// One entry per Files field item; nil where the anchor wasn't an exact, typed https file.
    let files: [OpenGameArtFile?]
    let previews: [OpenGameArtFile?]

    static let cc0 = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
    static let maximumPreviewBytes: Int64 = 5 * 1_024 * 1_024
    private static let imageTypes: Set<String> = ["image/png", "image/jpeg"]

    var isCC0: Bool { licenses.count == 1 && licenses[0].url == Self.cc0 }

    /// The single raw PNG/JPEG this item offers, or nil. Dimensions have no minimum; the size cap is the app's.
    var native: OpenGameArtFile? {
        guard isCC0, !withheld, files.count == 1, let file = files[0], Self.imageTypes.contains(file.mime),
              (1...CatalogLibrary.maximumOriginalBytes).contains(file.length) else { return nil }
        return file
    }

    /// A still PNG/JPEG preview (GIFs are skipped); a small native file stands in when none is published.
    var previewFile: OpenGameArtFile? {
        guard isCC0, !withheld else { return nil }
        let usable = { (file: OpenGameArtFile?) -> OpenGameArtFile? in
            guard let file, Self.imageTypes.contains(file.mime), file.length <= Self.maximumPreviewBytes else { return nil }
            return file
        }
        return previews.lazy.compactMap(usable).first ?? usable(native)
    }

    var licenseLabel: String { licenses.count == 1 ? licenses[0].name : "Multiple licenses" }
}

enum OpenGameArtParser {
    private struct Raw {
        var title = "", link = "", guid = "", creator = "", description = ""
    }

    private static let maximumItems = 50
    private static let maximumDescription = 300_000

    /// Items that pass, and how many were rejected outright. Throws for a malformed feed.
    static func parse(_ data: Data) throws -> (items: [OpenGameArtItem], rejected: Int) {
        // This format never needs a DTD; refusing one keeps entity tricks out of the picture entirely.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil else {
            throw RemoteProviderError.invalidData
        }
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse(), reader.items.count <= maximumItems else { throw RemoteProviderError.invalidData }
        var seen = Set<String>()
        var items: [OpenGameArtItem] = []
        for raw in reader.items {
            guard let item = item(from: raw) else { continue }
            if seen.insert(item.nodeID).inserted { items.append(item) }
        }
        return (items, reader.items.count - items.count)
    }

    private final class FeedReader: NSObject, XMLParserDelegate {
        var items: [Raw] = []
        private var depth = 0
        private var itemDepth = 0
        private var current: Raw?
        private var field: String?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            depth += 1
            if name == "item" && current == nil { current = Raw(); itemDepth = depth }
            else if current != nil, depth == itemDepth + 1 { field = name; text = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { if field != nil { text += string } }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if field != nil, let string = String(data: data, encoding: .utf8) { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if current != nil, depth == itemDepth, name == "item" {
                if let current { items.append(current) }
                current = nil
                if items.count > 50 { parser.abortParsing() }
            } else if depth == itemDepth + 1, let key = field {
                switch key {
                case "title": current?.title = text
                case "link": current?.link = text
                case "guid": current?.guid = text
                case "dc:creator": current?.creator = text
                case "description": current?.description = text
                default: break
                }
                field = nil
            }
            depth -= 1
        }
    }

    // MARK: Item

    private static func item(from raw: Raw) -> OpenGameArtItem? {
        let parts = raw.guid.components(separatedBy: " at ")
        guard parts.count == 2, parts[1] == "https://opengameart.org", (1...12).contains(parts[0].count),
              parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              let page = pageURL(raw.link), raw.description.utf8.count <= maximumDescription,
              case let uploader = DisplayText.clean(raw.creator), !uploader.isEmpty,
              let fields = fields(in: raw.description),
              !["music", "sound effect"].contains(fields.artType.lowercased()),
              !fields.licenses.isEmpty, fields.licenses.allSatisfy({ $0 != nil }) else { return nil }
        return OpenGameArtItem(
            nodeID: parts[0], title: DisplayText.clean(raw.title), page: page, uploader: uploader,
            artType: fields.artType, tags: fields.tags, licenses: fields.licenses.compactMap { $0 },
            withheld: fields.withheld, files: fields.files, previews: fields.previews)
    }

    static func pageURL(_ string: String) -> URL? {
        let prefix = "https://opengameart.org/content/"
        guard string.hasPrefix(prefix), string.count > prefix.count, string.count <= 300, let url = URL(string: string),
              url.absoluteString == string, CatalogURL.isHTTPS(url), url.query == nil,
              !string.dropFirst(prefix.count).contains("/") else { return nil }
        return url
    }

    /// An exact file URL directly under the site's public files directory: no query, subdirectory or traversal.
    static func fileURL(_ string: String) -> URL? {
        let prefix = "https://opengameart.org/sites/default/files/"
        guard string.hasPrefix(prefix), let url = URL(string: string), url.absoluteString == string,
              CatalogURL.isHTTPS(url), url.query == nil else { return nil }
        let name = string.dropFirst(prefix.count)
        let lowered = name.lowercased()
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._-()%")
        guard (1...200).contains(name.count), !name.hasPrefix("."), !name.contains(".."),
              !lowered.contains("%2f"), !lowered.contains("%5c"), lowered.allSatisfy(allowed.contains) else { return nil }
        return url
    }

    /// Structural check for media URLs saved in a reference: an image file directly under the files directory.
    static func isImageFileURL(_ url: URL) -> Bool {
        fileURL(url.absoluteString) != nil && ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
    }

    // MARK: Description (inert HTML read through XMLDocument)

    private struct Fields {
        var artType = ""
        var tags: [String] = []
        var licenses: [OpenGameArtItem.License?] = []
        var files: [OpenGameArtFile?] = []
        var previews: [OpenGameArtFile?] = []
        var withheld = false
    }

    private static let fieldNames = ["type", "tags", "licenses", "preview", "files"].map { "field-name-field-art-" + $0 }

    private static func fields(in html: String) -> Fields? {
        guard let document = try? XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let body = try? document.nodes(forXPath: "/html/body/*") else { return nil }
        var result = Fields()
        var seen = Set<String>()
        for case let block as XMLElement in body {
            let classes = classTokens(block)
            guard block.name == "div", classes.contains("field"),
                  let name = fieldNames.first(where: classes.contains), seen.insert(name).inserted else {
                result.withheld = true   // Unknown structure, such as the site's own "files unavailable" notice.
                continue
            }
            let entries = descendants(block, "field-item")
            switch name {
            case fieldNames[0]: result.artType = entries.first.flatMap(anchorText) ?? ""
            case fieldNames[1]: result.tags = entries.compactMap(anchorText)
            case fieldNames[2]: result.licenses = entries.map(license)
            case fieldNames[3]: result.previews = entries.map(file)
            default: result.files = entries.map(file)
            }
        }
        if !seen.contains(fieldNames[4]) || result.files.isEmpty { result.withheld = true }
        return result
    }

    private static func classTokens(_ element: XMLElement) -> Set<String> {
        Set((element.attribute(forName: "class")?.stringValue ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static func elements(in element: XMLElement, matching predicate: (XMLElement) -> Bool) -> [XMLElement] {
        var matches: [XMLElement] = []
        for case let child as XMLElement in element.children ?? [] {
            if predicate(child) { matches.append(child) }
            matches += elements(in: child, matching: predicate)
        }
        return matches
    }

    private static func descendants(_ element: XMLElement, _ token: String) -> [XMLElement] {
        elements(in: element) { classTokens($0).contains(token) }
    }

    private static func anchors(_ element: XMLElement) -> [XMLElement] {
        elements(in: element) { $0.name == "a" }
    }

    private static func anchorText(_ entry: XMLElement) -> String? {
        let text = DisplayText.clean(anchors(entry).first?.stringValue)
        return text.isEmpty ? nil : text
    }

    private static func license(_ entry: XMLElement) -> OpenGameArtItem.License? {
        let links = anchors(entry)
        guard links.count == 1, let href = links[0].attribute(forName: "href")?.stringValue,
              var components = URLComponents(string: href), components.user == nil, components.password == nil,
              components.port == nil, components.query == nil, components.fragment == nil,
              ["http", "https"].contains(components.scheme?.lowercased() ?? "") else { return nil }
        let host = components.host?.lowercased() ?? ""
        let known = (host == "creativecommons.org" && (components.path.hasPrefix("/licenses/") || components.path.hasPrefix("/publicdomain/")))
            || (host == "www.gnu.org" && components.path.hasPrefix("/licenses/"))
            || (host == "opengameart.org" && components.path.hasPrefix("/content/"))
        guard known else { return nil }
        components.scheme = "https"
        if host == "creativecommons.org", components.path == "/publicdomain/zero/1.0" { components.path += "/" }
        guard let url = components.url else { return nil }
        let named = descendants(entry, "license-name").first?.stringValue
        let name = DisplayText.clean(named ?? links[0].stringValue)
        return OpenGameArtItem.License(name: name.isEmpty ? "Unnamed license" : name, url: url)
    }

    private static func file(_ entry: XMLElement) -> OpenGameArtFile? {
        let links = anchors(entry)
        guard links.count == 1, let href = links[0].attribute(forName: "href")?.stringValue, let url = fileURL(href),
              let type = links[0].attribute(forName: "type")?.stringValue else { return nil }
        let parts = type.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts[1].hasPrefix("length="), case let digits = parts[1].dropFirst(7),
              !digits.isEmpty, digits.count <= 12, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let length = Int64(digits) else { return nil }
        return OpenGameArtFile(href: url, mime: parts[0].lowercased(), length: length)
    }
}

/// Holds the sample between searches. Each feed is requested at most every six hours, sequentially and at least
/// ten seconds apart (the site's published crawl delay); a failure never loosens that spacing.
final class OpenGameArtStore: @unchecked Sendable {
    static let shared = OpenGameArtStore()

    private let lock = NSLock()
    private let refreshInterval: TimeInterval
    private let spacing: TimeInterval
    private let now: () -> Date
    private let pause: (TimeInterval) async throws -> Void
    private var feeds: [OpenGameArtFeed: [OpenGameArtItem]] = [:]
    private var rejected: [OpenGameArtFeed: Int] = [:]
    private var fetchedAt: [OpenGameArtFeed: Date] = [:]
    private var observed: [String: OpenGameArtItem] = [:]
    private var lastRequest: Date?
    private var loading: Task<Void, Error>?

    init(refreshInterval: TimeInterval = 6 * 3_600, spacing: TimeInterval = 10, now: @escaping () -> Date = Date.init,
         pause: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.refreshInterval = refreshInterval
        self.spacing = spacing
        self.now = now
        self.pause = pause
    }

    private func sync<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    /// The sample as currently listed: newest first, then popular, without duplicates.
    var listing: [OpenGameArtItem] { sync { unlockedListing } }

    private var unlockedListing: [OpenGameArtItem] {
        var seen = Set<String>()
        return OpenGameArtFeed.allCases.flatMap { feeds[$0] ?? [] }.filter { seen.insert($0.nodeID).inserted }
    }

    /// The last observation of a node in a feed currently in the sample.
    func current(_ nodeID: String) -> OpenGameArtItem? { sync { unlockedListing.first { $0.nodeID == nodeID } } }

    /// The most recent observation of a node, even one that has since left the sample.
    func lastObserved(_ nodeID: String) -> OpenGameArtItem? { sync { observed[nodeID] } }

    var lastFetched: Date? { sync { fetchedAt.values.min() } }

    func refreshIfDue(using transport: CatalogTransport) async throws {
        let task = sync { () -> Task<Void, Error> in
            if let loading { return loading }
            let task = Task { try await self.fetchDueFeeds(using: transport) }
            loading = task
            return task
        }
        defer { sync { loading = nil } }
        try await task.value
    }

    private func fetchDueFeeds(using transport: CatalogTransport) async throws {
        var failure: Error?
        for feed in OpenGameArtFeed.allCases {
            let due = sync { fetchedAt[feed].map { now().timeIntervalSince($0) >= refreshInterval } ?? true }
            guard due else { continue }
            do {
                if let last = sync({ lastRequest }), case let wait = spacing - now().timeIntervalSince(last), wait > 0 {
                    try await pause(wait)
                }
                sync { lastRequest = now() }
                let (file, response) = try await transport.download(
                    from: feed.url, maximumBytes: 400_000, accept: "application/rss+xml, application/xml;q=0.8", revalidate: true)
                defer { try? FileManager.default.removeItem(at: file) }
                guard ["application/rss+xml", "application/xml", "text/xml"].contains(response.mimeType?.lowercased() ?? "") else {
                    throw RemoteProviderError.invalidData
                }
                let parsed = try OpenGameArtParser.parse(Data(contentsOf: file))
                sync {
                    feeds[feed] = parsed.items
                    rejected[feed] = parsed.rejected
                    fetchedAt[feed] = now()
                    for item in parsed.items { observed[item.nodeID] = item }   // A newer observation also downgrades.
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
            }
        }
        if let failure, sync({ feeds.isEmpty }) { throw failure }
    }
}

struct OpenGameArtCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .opengameart
    let endpoint = OpenGameArtFeed.latest.url
    let hosts: Set<String> = ["opengameart.org"]
    let store: OpenGameArtStore

    init(store: OpenGameArtStore = .shared) { self.store = store }

    /// Search never queries the site; it filters the cached sample by title, tags, art type and uploader.
    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        try await store.refreshIfDue(using: transport)
        let query = options.trimmedQuery
        let matches = store.listing.filter { item in
            query.isEmpty || ([item.title, item.uploader, item.artType] + item.tags).contains { $0.localizedStandardContains(query) }
        }.map(Self.reference(for:))
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// Revalidation is feed-only: the item must still be listed, and its fresh observation replaces the saved one.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue else { throw RemoteProviderError.notOpenAccess }
        try await store.refreshIfDue(using: transport)
        guard let item = store.current(reference.wallpaperID) else { throw RemoteProviderError.notOpenAccess }
        return Self.reference(for: item)
    }

    static func reference(for item: OpenGameArtItem) -> WallpaperReference {
        let native = item.native
        let preview = item.previewFile?.href ?? item.page
        let isCC0 = item.isCC0
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.opengameart.rawValue, wallpaperID: item.nodeID,
            sourcePageURL: item.page, originalURL: native?.href ?? item.page, previewURL: preview, thumbnailURL: preview,
            width: 0, height: 0, uploader: item.uploader, tags: [item.artType] + item.tags, cachedLocalPath: nil,
            title: item.title, license: isCC0 ? "cc0" : item.licenseLabel, licenseVersion: isCC0 ? "1.0" : nil,
            licenseURL: item.licenses.count == 1 ? item.licenses[0].url : nil,
            catalog: CatalogRecord(creator: nil, credit: "Uploaded by \(item.uploader) on OpenGameArt", browseOnly: native == nil))
    }

    // Saved references are checked structurally; while the item is in the sample they must also equal its observation.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard OpenGameArtParser.isImageFileURL(url) else { return false }
        guard let item = store.lastObserved(id) else { return true }
        return original ? item.native?.href == url : item.previewFile?.href == url
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard OpenGameArtParser.pageURL(url.absoluteString) != nil else { return false }
        return store.lastObserved(id).map { $0.page == url } ?? true
    }

    /// The bytes must be exactly the file the feed described: same node, address, MIME and length.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let item = store.current(reference.wallpaperID), let expected = item.native,
              expected.href == reference.originalURL, size == expected.length,
              response.mimeType?.lowercased() == expected.mime else { throw RemoteProviderError.mediaRejected }
    }

    /// The line shown with results: what the sample is, and that it isn't a site search.
    static func sampleNotice(store: OpenGameArtStore = .shared) -> String {
        let age = store.lastFetched.map { " Updated " + RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()).appending(".") } ?? ""
        return "Search filters the latest and popular OpenGameArt submissions.\(age)"
    }
}
