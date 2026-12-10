import Foundation
import CoreFoundation

/// National Gallery of Art open data, as a pinned snapshot bundled with the app.
///
/// The corpus is built offline by `Scripts/build-nga-corpus.py` from the official opendata archive at
/// one recorded commit, filtered to rows the Gallery's own data marks open access (`openaccess == 1`,
/// primary views only) and compressed with raw DEFLATE. Nothing here claims a right, a size or a page
/// URL that the archive or a receipt does not state: dimensions are the archive's own values, so the
/// delivered download must decode to exactly them before Wallpier presents it as the original, and the
/// source link uses the museum’s published object-ID redirect. Search, paging and creator filtering run locally; regular
/// use never contacts anything but the Gallery's IIIF server, and no live search is claimed.
struct NGACatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .nga
    let endpoint = Self.policyPage
    let hosts: Set<String> = ["api.nga.gov"]

    /// The verified page describing the program; it is also the licence link, as received.
    static let policyPage = URL(string: "https://www.nga.gov/artworks/free-images-and-open-access")!
    static let licenseName = "NGA Open Access"
    /// The known Gallery failure mode: a fair-use reduction served instead of the record's full original.
    static let reducedImageMessage = "The Gallery served a reduced image; Wallpier only uses verified originals."
    static let snapshotDescription = "Search the National Gallery of Art collection snapshot from 27 Nov 2026."

    /// Decoded once, on first use. A missing or malformed corpus leaves the source empty rather than
    /// inventing rows; the fix is regenerating the resource, not patching over it.
    private static let bundledCorpus: NGACorpus? = {
        guard let url = Bundle.main.url(forResource: "nga-corpus.json", withExtension: "deflate"),
              let data = try? Data(contentsOf: url),
              let corpus = try? NGACorpus.decode(data),
              corpus.header.source == "nga" else { return nil }
        return corpus
    }()

    private let injectedCorpus: NGACorpus?
    var corpus: NGACorpus? { injectedCorpus ?? Self.bundledCorpus }

    init(corpus: NGACorpus? = nil) { self.injectedCorpus = corpus }

    /// The museum documents the numeric legacy URL and redirects users to its current artwork page.
    static func sourcePage(objectID: Int) -> URL? {
        guard objectID > 0 else { return nil }
        return URL(string: "https://www.nga.gov/collection/art-object-page.\(objectID).html")
    }

    /// The original is the full IIIF rendition of the record's own image; only ever built for an
    /// archived UUID, so an id absent from the corpus can never authorize a download.
    static func originalAddress(id: String) -> String { "https://api.nga.gov/iiif/\(id)/full/full/0/default.jpg" }

    /// Builds the reference exactly as the archive reports it, or nil for a row Wallpier cannot
    /// serve faithfully (an unparseable or off-host thumbnail is refused, never repaired).
    static func reference(for work: NGACorpus.Work) -> WallpaperReference? {
        guard let original = URL(string: originalAddress(id: work.id)), let page = sourcePage(objectID: work.objectID),
              let thumbnail = URL(string: work.thumbnail),
              CatalogURL.isHTTPS(thumbnail), thumbnail.host?.lowercased() == "api.nga.gov" else { return nil }
        let names = work.artists.map(\.name)
        let uploader = names.isEmpty ? nil : names.joined(separator: ", ")
        // The Gallery's own attribution line is the credit: it carries the maker qualifiers ("Workshop of").
        let credit = work.attribution?.isEmpty == false ? work.attribution : uploader
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.nga.rawValue, wallpaperID: work.id,
            sourcePageURL: page, originalURL: original, previewURL: thumbnail, thumbnailURL: thumbnail,
            width: work.width, height: work.height, uploader: uploader, tags: [], cachedLocalPath: nil,
            title: work.title, license: licenseName, licenseVersion: nil, licenseURL: policyPage,
            catalog: CatalogRecord(creator: work.artists.first.map { CatalogCreator(id: $0.id, name: $0.name) },
                                   credit: credit, browseOnly: false))
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        try await search(options, page: page, mediumFallback: nil)
    }

    func search(_ options: CatalogSearchOptions, page: Int, mediumFallback: NGACorpus.MediumQuery?) async throws -> RemoteSearchPage {
        // A request superseded before its task runs need not initialize the shared snapshot.
        try Task.checkCancellation()
        let currentPage = max(1, page)
        let size = 20
        let result = try corpus?.page(query: options.trimmedQuery, creatorID: options.creator?.id,
                                      number: currentPage, size: size, mediumFallback: mediumFallback)
        let total = result?.total ?? 0
        let wallpapers = result?.works.compactMap(Self.reference(for:)) ?? []
        var page = RemoteSearchPage(wallpapers: wallpapers, currentPage: currentPage,
                                lastPage: max(1, (total + size - 1) / size), total: total,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
        if !wallpapers.isEmpty, result?.usedMediumFallback == true, let mediumFallback {
            page.appliedInterpretation = "“\(mediumFallback.phrase)” · medium \(mediumFallback.medium)"
        }
        return page
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let work = corpus?.work(id: reference.wallpaperID),
              let current = Self.reference(for: work) else { throw RemoteProviderError.notOpenAccess }
        return current
    }

    // Each rule compares the exact canonical string for that id, so a shared host never opens up the rest of it.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let work = corpus?.work(id: id) else { return false }
        return url.absoluteString == (original ? Self.originalAddress(id: id) : work.thumbnail)
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let work = corpus?.work(id: id), let expected = Self.sourcePage(objectID: work.objectID) else { return false }
        return CatalogURL.sameResource(expected, url)
    }

    func servedReducedImageMessage(for id: String) -> String? { Self.reducedImageMessage }
}

/// The generated corpus document: a header about the pinned snapshot, then one compact row per work.
/// Short keys keep the bundle small; every field is either the archive's own value or absent.
struct NGACorpus: Equatable {
    struct Counts: Codable, Equatable {
        let rows: Int
        let openaccess: Int
        let qualified: Int
        let noArtist: Int
        let excludedBy: [String: Int]
    }

    struct Artist: Equatable {
        let id: String
        let name: String
    }

    struct MediumQuery: Equatable {
        let medium: String
        let phrase: String

        func matches(_ work: Work) -> Bool {
            guard containsMedium(in: work.medium) || containsMedium(in: work.classification) else { return false }
            // A subject may appear in a historical maker's name ("Master of the Small
            // Landscapes"). A creator qualifies only through the complete published name.
            return work.title?.localizedStandardContains(phrase) == true ||
                work.artists.contains { $0.name.localizedCaseInsensitiveCompare(phrase) == .orderedSame }
        }

        // Catalogue media can have punctuation ("pen-and-ink") and multiple words. Check
        // boundaries on both sides so "ink" in "pink" and "oil" in "toile" cannot qualify.
        private func containsMedium(in field: String?) -> Bool {
            guard let field, !medium.isEmpty else { return false }
            var start = field.startIndex
            while start < field.endIndex,
                  let match = field.range(of: medium, options: [.caseInsensitive, .diacriticInsensitive],
                                          range: start..<field.endIndex) {
                let before = field[..<match.lowerBound].last
                let after = field[match.upperBound...].first
                if before?.isLetter != true && before?.isNumber != true &&
                    after?.isLetter != true && after?.isNumber != true { return true }
                start = match.upperBound
            }
            return false
        }
    }

    struct Work: Equatable {
        let id: String
        /// The museum object the image depicts.
        let objectID: Int
        let title: String?
        let date: String?
        let attribution: String?
        let medium: String?
        let classification: String?
        let width: Int
        let height: Int
        /// The exact `iiifthumburl` from the record; the thumbnail is the archive's own rendition.
        let thumbnail: String
        /// Makers in the record's `displayorder`, as `(constituent id, forward display name)`.
        let artists: [Artist]

        /// Title, medium, classification and date stay a literal substring search.
        fileprivate func matchesDescription(_ query: String) -> Bool {
            title?.localizedStandardContains(query) == true
                || medium?.localizedStandardContains(query) == true
                || classification?.localizedStandardContains(query) == true
                || date?.localizedStandardContains(query) == true
        }

        /// The legacy literal test for the maker fields, used only for a query with no letters or digits.
        fileprivate func matchesMakerLiterally(_ query: String) -> Bool {
            attribution?.localizedStandardContains(query) == true
                || artists.contains { $0.name.localizedStandardContains(query) }
        }
    }

    /// Case-, diacritic- and width-folded words of `text` joined by single spaces, empty if it has none.
    fileprivate static func words(_ text: String) -> String {
        var result = ""
        var gap = false
        let alphanumerics = CharacterSet.alphanumerics
        for scalar in text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars {
            if alphanumerics.contains(scalar) {
                if gap, !result.isEmpty { result.append(" ") }
                gap = false
                result.unicodeScalars.append(scalar)
            } else {
                gap = true
            }
        }
        return result
    }

    struct Header: Decodable, Equatable {
        let source: String
        let commit: String
        let commitDate: String
        let archiveSHA256: String
        let generatedAt: String
        let counts: Counts
    }

    let header: Header
    let works: [Work]
    private let rowByID: [String: Int]
    private let rowsByArtist: [String: [Int]]
    private let makerKeys: MakerKeys

    /// Each distinct published maker field is folded and searched once. Its rows stay separate from
    /// other fields, so a multiword query cannot span names. The index is built only for text search.
    private final class MakerKeys: Equatable {
        private struct Entry {
            let key: String
            var rows: [Int]
        }

        private let works: [Work]
        private let lock = NSLock()
        private var entries: [Entry]?

        init(_ works: [Work]) { self.works = works }

        private func index() throws -> [Entry] {
            lock.lock()
            defer { lock.unlock() }
            if let entries { return entries }
            var built: [Entry] = []
            var positions: [Data: Int] = [:]
            func add(_ field: String, row: Int) {
                // The matcher uses literal Unicode sequences. Canonically equivalent strings can
                // differ after folding, so share a row list only for byte-identical source fields.
                let spelling = Data(field.utf8)
                if let index = positions[spelling] {
                    if built[index].rows.last != row { built[index].rows.append(row) }
                } else {
                    positions[spelling] = built.count
                    built.append(Entry(key: " " + NGACorpus.words(field), rows: [row]))
                }
            }
            for (row, work) in works.enumerated() {
                try Task.checkCancellation()
                if let attribution = work.attribution { add(attribution, row: row) }
                for artist in work.artists { add(artist.name, row: row) }
            }
            entries = built
            return built
        }

        func matchingRows(_ needle: String) throws -> [Bool] {
            var matches = [Bool](repeating: false, count: works.count)
            for entry in try index() {
                try Task.checkCancellation()
                if entry.key.range(of: needle, options: .literal) != nil {
                    for row in entry.rows { matches[row] = true }
                }
            }
            return matches
        }

        static func == (lhs: MakerKeys, rhs: MakerKeys) -> Bool { lhs.works == rhs.works }
    }

    func work(id: String) -> Work? { rowByID[id].map { works[$0] } }

    init(header: Header, works: [Work]) {
        self.header = header
        self.works = works
        var rowByID: [String: Int] = [:]
        rowByID.reserveCapacity(works.count)
        var rowsByArtist: [String: [Int]] = [:]
        for (row, work) in works.enumerated() {
            if rowByID[work.id] == nil { rowByID[work.id] = row }
            for artist in work.artists where rowsByArtist[artist.id]?.last != row {
                rowsByArtist[artist.id, default: []].append(row)
            }
        }
        self.rowByID = rowByID
        self.rowsByArtist = rowsByArtist
        self.makerKeys = MakerKeys(works)
    }

    func page(query: String, creatorID: String?, number: Int, size: Int,
              mediumFallback: MediumQuery? = nil) throws -> (works: [Work], total: Int, usedMediumFallback: Bool) {
        let candidates = creatorID.map { rowsByArtist[$0] ?? [] } ?? Array(works.indices)
        // " monet" starts a word; the space also keeps the first word from matching the middle of one.
        let queryWords = Self.words(query)
        let makerNeedle = queryWords.isEmpty ? "" : " " + queryWords
        let makerRows = makerNeedle.isEmpty ? [] : try makerKeys.matchingRows(makerNeedle)
        var alternatives: [Int] = []
        var foundLiteral = false
        let literal = query.isEmpty ? candidates : try candidates.filter { row in
            try Task.checkCancellation()
            let work = works[row]
            if (!makerRows.isEmpty && makerRows[row]) || work.matchesDescription(query) ||
                (makerNeedle.isEmpty && work.matchesMakerLiterally(query)) {
                foundLiteral = true
                return true
            }
            // Keep potential fallback rows only until we find the first literal match anywhere
            // in the catalogue. One pass preserves literal priority across every result page.
            if !foundLiteral, mediumFallback?.matches(works[row]) == true { alternatives.append(row) }
            return false
        }
        let matches = literal.isEmpty ? alternatives : literal
        let total = matches.count
        guard total > 0, number - 1 <= (total - 1) / size else { return ([], total, false) }
        let start = (number - 1) * size
        let end = min(start + size, total)

        // Keep just the first 'end' rows in display order. Later candidates only need one comparison
        // against the cutoff unless they can enter that prefix. Merge those candidates in batches
        // so even a reverse-ordered corpus never shifts an entire page for every qualifying row.
        var prefix = try matches.prefix(end).sorted(by: precedes)
        var cutoff = prefix[end - 1]
        for row in matches.dropFirst(end) where try precedes(row, cutoff) {
            prefix.append(row)
            if prefix.count - end == end {
                try prefix.sort(by: precedes)
                prefix.removeLast(end)
                cutoff = prefix[end - 1]
            }
        }
        if prefix.count > end { try prefix.sort(by: precedes) }
        return (prefix[start..<end].map { works[$0] }, total, literal.isEmpty)
    }

    private func precedes(_ lhs: Int, _ rhs: Int) throws -> Bool {
        try Task.checkCancellation()
        let a = works[lhs], b = works[rhs]
        let order = (a.title ?? "").localizedStandardCompare(b.title ?? "")
        if order != .orderedSame { return order == .orderedAscending }
        if a.id != b.id { return a.id < b.id }
        return lhs < rhs
    }

    static func decode(_ compressed: Data) throws -> NGACorpus {
        // Raw DEFLATE, as written by `zlib.compressobj(…, wbits=-15)`; verified interoperable.
        let json = try (compressed as NSData).decompressed(using: .zlib) as Data
        // Foundation parses the snapshot once. Mapping the compact row dictionaries directly avoids
        // creating a keyed Codable container for each of the 55,000+ works and its artist list.
        guard var metadata = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let rows = metadata.removeValue(forKey: "rows") as? NSArray else { throw CocoaError(.coderReadCorrupt) }
        let headerData = try JSONSerialization.data(withJSONObject: metadata)
        let header = try JSONDecoder().decode(Header.self, from: headerData)
        var works: [Work] = []
        works.reserveCapacity(rows.count)
        for raw in rows {
            works.append(try autoreleasepool {
                guard let row = raw as? NSDictionary else { throw CocoaError(.coderReadCorrupt) }
                return try Work(row: row)
            })
        }
        return NGACorpus(header: header, works: works)
    }
}

private extension NGACorpus.Work {
    init(row: NSDictionary) throws {
        func optionalString(_ key: String) throws -> String? {
            guard let value = row[key] else { return nil }
            if let text = value as? String { return text }
            if value is NSNull { return nil }
            throw CocoaError(.coderReadCorrupt)
        }
        func integer(_ key: String) throws -> Int {
            // NSNumber also represents JSON booleans; integer fields must reject those.
            guard let number = row[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let value = number as? Int else { throw CocoaError(.coderReadCorrupt) }
            return value
        }
        guard let id = row["i"] as? String, let thumbnail = row["th"] as? String else {
            throw CocoaError(.coderReadCorrupt)
        }
        let artists: [NGACorpus.Artist]
        if let value = row["k"], !(value is NSNull) {
            guard let pairs = value as? [[String]] else { throw CocoaError(.coderReadCorrupt) }
            artists = pairs.compactMap { $0.count == 2 ? NGACorpus.Artist(id: $0[0], name: $0[1]) : nil }
        } else {
            artists = []
        }
        try self.init(id: id, objectID: integer("o"), title: optionalString("t"), date: optionalString("d"),
                      attribution: optionalString("a"), medium: optionalString("m"),
                      classification: optionalString("c"), width: integer("w"), height: integer("h"),
                      thumbnail: thumbnail, artists: artists)
    }
}
