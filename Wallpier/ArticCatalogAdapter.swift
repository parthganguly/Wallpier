import Foundation

/// Art Institute of Chicago collection metadata, as a pinned snapshot bundled with the app.
///
/// The corpus is built offline by `Scripts/build-artic-corpus.py` from the museum's official
/// `api-data` archive at one recorded snapshot (the same rows the documented API serves), filtered to
/// the documented CC0 factual fields and compressed with raw DEFLATE. The program is text-only by
/// design: Wallpier never fetches AIC media — the API and IIIF image endpoints refuse unauthorised
/// clients — so a row carries no image address and `allowsMedia` rejects every URL. The record's
/// verbatim attribution line (`artist_display`, qualifiers intact) is the credit; a creator pivot
/// carries the row's own `artist_id`, and only when the row vouches for it with a matching
/// `artist_titles`. Search, paging and creator filtering run locally; regular use contacts nothing,
/// and no live search is claimed.
struct ArticCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .artic
    /// The official documentation for the program the bundled snapshot was built from.
    let endpoint = URL(string: "https://api.artic.edu/docs/")!
    /// The record page host only. No AIC API, IIIF or media host is ever contacted: the source is text-only.
    let hosts: Set<String> = ["www.artic.edu"]

    /// Dated source label: the pinned snapshot the bundled corpus was built from.
    static let snapshotDescription = "Search the Art Institute of Chicago collection snapshot from 18 Oct 2026."

    /// Decoded once, on first use. A missing or malformed corpus leaves the source empty rather than
    /// inventing rows; the fix is regenerating the resource, not patching over it.
    private static let bundledCorpus: ArticCorpus? = {
        guard let url = Bundle.main.url(forResource: "artic-corpus.json", withExtension: "deflate"),
              let data = try? Data(contentsOf: url),
              let corpus = try? ArticCorpus.decode(data),
              corpus.header.source == "artic" else { return nil }
        return corpus
    }()

    private let injectedCorpus: ArticCorpus?
    var corpus: ArticCorpus? { injectedCorpus ?? Self.bundledCorpus }

    init(corpus: ArticCorpus? = nil) { self.injectedCorpus = corpus }

    /// The museum's own ID-shaped record address, the only page a row may open.
    static func sourcePage(id: Int) -> URL? {
        guard id > 0 else { return nil }
        return URL(string: "https://www.artic.edu/artworks/\(id)")
    }

    /// Builds the reference exactly as the archive reports it, or nil for a row Wallpier cannot
    /// serve faithfully. The never-fetched originals stand at the inert record page, exactly as a
    /// CMA metadata-only row does, so no code path can mistake the source for one with media.
    static func reference(for work: ArticCorpus.Work) -> WallpaperReference? {
        guard let page = sourcePage(id: work.id) else { return nil }
        let credit = DisplayText.clean(work.credit)
        let date = DisplayText.clean(work.date)
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.artic.rawValue, wallpaperID: String(work.id),
            sourcePageURL: page, originalURL: page, previewURL: page, thumbnailURL: page,
            width: 0, height: 0, uploader: work.artistTitle, tags: [], cachedLocalPath: nil,
            title: work.title,
            catalog: CatalogRecord(creator: work.creator, credit: credit.isEmpty ? nil : credit,
                                   browseOnly: true, dateText: date.isEmpty ? nil : date))
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        guard let corpus else { throw RemoteProviderError.invalidData }
        let matches = corpus.matching(options.trimmedQuery, creator: options.creator)
        let size = 20
        let currentPage = max(1, page)
        let lastPage = max(1, (matches.count + size - 1) / size)
        let works = currentPage <= lastPage ? matches.dropFirst((currentPage - 1) * size).prefix(size) : []
        return RemoteSearchPage(wallpapers: works.compactMap(Self.reference(for:)), currentPage: currentPage,
                                lastPage: lastPage, total: matches.count,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let workID = Int(reference.wallpaperID),
              let work = corpus?.work(id: workID), let current = Self.reference(for: work) else {
            throw RemoteProviderError.notOpenAccess
        }
        return current
    }

    /// Text-only: no media exists for this source, so no URL is ever a media rendition.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool { false }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let workID = Int(id), let expected = Self.sourcePage(id: workID) else { return false }
        return CatalogURL.sameResource(expected, url)
    }
}

/// The generated corpus document: a header about the pinned snapshot, then one compact row per work.
/// Short keys keep the bundle small; every field is either the archive's own value or absent.
struct ArticCorpus: Decodable, Equatable {
    struct Counts: Codable, Equatable {
        let rows: Int
        let kept: Int
        let noCreator: Int
        let excludedBy: [String: Int]
    }

    struct Work: Equatable {
        let id: Int
        let title: String
        let date: String?
        /// The attribution line exactly as the record reports it, qualifiers intact.
        let artistDisplay: String?
        let artistTitle: String?
        /// The row's own `artist_id`, present only when the row vouches for it; never invented.
        let artistID: Int?
        let medium: String?
        let type: String?
        let origin: String?
        let referenceNumber: String?

        var credit: String? { artistDisplay ?? artistTitle }

        var creator: CatalogCreator? {
            guard let artistID, artistID > 0, let artistTitle, !artistTitle.isEmpty else { return nil }
            if let artistDisplay {
                let lines = artistDisplay.split(whereSeparator: \.isNewline)
                guard let first = lines.first?.trimmingCharacters(in: .whitespaces),
                      first == artistTitle || (first.hasPrefix(artistTitle + " (") && first.hasSuffix(")")),
                      !lines.dropFirst().contains(where: Self.hasQualifiedAttribution) else { return nil }
            }
            return CatalogCreator(id: String(artistID), name: artistTitle)
        }

        private static func hasQualifiedAttribution(_ line: Substring) -> Bool {
            let words = line.trimmingCharacters(in: .whitespaces).lowercased()
            return ["after ", "attributed to ", "circle of ", "follower of ", "workshop of ", "school of ",
                    "style of ", "studio of ", "copy after ", "probably "].contains { words.hasPrefix($0) }
        }
    }

    struct Header: Equatable {
        let source: String
        let archiveSHA256: String
        let snapshotDate: String
        let generatedAt: String
        let counts: Counts
    }

    let header: Header
    let works: [Work]
    private let index: [Int: Work]
    private let searchText: [String]

    func work(id: Int) -> Work? { index[id] }

    func matching(_ query: String, creator: CatalogCreator?) -> [Work] {
        if query.isEmpty, creator == nil { return works }
        let needle = Self.fold(query)
        let artistID = creator.flatMap { Int($0.id) }
        return works.indices.compactMap { offset in
            let work = works[offset]
            if creator != nil, work.artistID != artistID || work.creator == nil { return nil }
            return needle.isEmpty || searchText[offset].contains(needle) ? work : nil
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    init(header: Header, works: [Work]) {
        self.header = header
        self.works = works.sorted { lhs, rhs in
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order != .orderedSame ? order == .orderedAscending : lhs.id < rhs.id
        }
        index = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        searchText = self.works.map { work in
            let fields = [work.title, work.date, work.artistDisplay, work.artistTitle,
                          work.medium, work.type, work.origin, work.referenceNumber]
            return Self.fold(fields.compactMap { $0 }.joined(separator: "\u{0}"))
        }
    }

    static func decode(_ compressed: Data) throws -> ArticCorpus {
        // Raw DEFLATE, as written by `zlib.compressobj(…, wbits=-15)`; verified interoperable.
        let json = try (compressed as NSData).decompressed(using: .zlib) as Data
        return try JSONDecoder().decode(ArticCorpus.self, from: json)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let header = Header(
            source: try container.decode(String.self, forKey: .source),
            archiveSHA256: try container.decode(String.self, forKey: .archiveSHA256),
            snapshotDate: try container.decode(String.self, forKey: .snapshotDate),
            generatedAt: try container.decode(String.self, forKey: .generatedAt),
            counts: try container.decode(Counts.self, forKey: .counts))
        self.init(header: header, works: try container.decode([Work].self, forKey: .rows))
    }

    private enum CodingKeys: String, CodingKey {
        case source, archiveSHA256, snapshotDate, generatedAt, counts, rows
    }
}

extension ArticCorpus.Work: Decodable {
    private enum CodingKeys: String, CodingKey { case i, t, d, a, n, v, m, y, o, r }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .i)
        title = try container.decode(String.self, forKey: .t)
        date = try container.decodeIfPresent(String.self, forKey: .d)
        artistDisplay = try container.decodeIfPresent(String.self, forKey: .a)
        artistTitle = try container.decodeIfPresent(String.self, forKey: .n)
        artistID = try container.decodeIfPresent(Int.self, forKey: .v)
        medium = try container.decodeIfPresent(String.self, forKey: .m)
        type = try container.decodeIfPresent(String.self, forKey: .y)
        origin = try container.decodeIfPresent(String.self, forKey: .o)
        referenceNumber = try container.decodeIfPresent(String.self, forKey: .r)
    }
}
