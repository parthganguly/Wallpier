import Foundation
import zlib

/// Art Institute of Chicago collection metadata, as a pinned snapshot bundled with the app.
///
/// The corpus is built offline by `Scripts/build-artic-corpus.py` from the museum's official
/// `api-data` archive at one recorded snapshot (the same rows the documented API serves), filtered to
/// the documented CC0 factual fields and stored in a compact, checksummed zlib stream. The program is text-only by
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
        guard let url = Bundle.main.url(forResource: "artic-corpus.bin", withExtension: "zlib"),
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

/// A pinned snapshot with an interned UTF-8 string table and one fixed-width row per artwork.
struct ArticCorpus: Equatable {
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

    struct Header: Decodable, Equatable {
        let source: String
        let archiveSHA256: String
        let snapshotDate: String
        let generatedAt: String
        let counts: Counts
    }

    let header: Header
    let works: [Work]
    private let searchText: [NSString]
    private let locale: Locale

    /// The generated rows are strictly increasing by artwork ID, checked when the bundle is opened.
    func work(id: Int) -> Work? {
        var low = 0, high = works.count
        while low < high {
            let middle = low + (high - low) / 2
            if works[middle].id < id { low = middle + 1 } else { high = middle }
        }
        return low < works.count && works[low].id == id ? works[low] : nil
    }

    func matching(_ query: String, creator: CatalogCreator?) -> [Work] {
        if query.isEmpty, creator == nil { return works }
        let needle = Self.fold(query, locale: locale)
        let pattern = needle as CFString
        let artistID = creator.flatMap { Int($0.id) }
        return works.indices.compactMap { offset in
            let work = works[offset]
            if creator != nil, work.artistID != artistID || work.creator == nil { return nil }
            if needle.isEmpty { return work }
            // Both sides are already folded. Keep the corpus strings and the pattern in Foundation
            // form so a scan does not bridge the same data for each of the 139,751 records.
            let text = searchText[offset] as CFString
            let range = CFRange(location: 0, length: CFStringGetLength(text))
            return CFStringFindWithOptions(text, pattern, range, [], nil) ? work : nil
        }
    }

    private static func fold(_ text: String, locale: Locale) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }

    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var offset = 0

        mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
            guard count <= bytes.count - offset else { throw CocoaError(.coderReadCorrupt) }
            defer { offset += count }
            return UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + count)])
        }

        mutating func word() throws -> Int {
            let word = try take(4).loadUnaligned(as: UInt32.self)
            return Int(UInt32(littleEndian: word))
        }
    }

    static func decode(_ compressed: Data, locale: Locale = .current) throws -> ArticCorpus {
        // Bound allocation before inflation. uncompress2 also checks zlib's checksum and reports
        // the exact input consumed, so truncated, oversized and trailing payloads fail closed.
        guard compressed.count > 8, compressed.count <= 16 * 1024 * 1024,
              compressed.starts(with: "AIC1".utf8) else { throw CocoaError(.coderReadCorrupt) }
        let size = compressed.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        guard size >= 12, size <= 64 * 1024 * 1024 else { throw CocoaError(.coderReadCorrupt) }
        var payload = Data(count: size)
        var written = UInt(size), consumed = UInt(compressed.count - 8)
        let status = payload.withUnsafeMutableBytes { output in
            compressed.withUnsafeBytes { input in
                uncompress2(output.bindMemory(to: UInt8.self).baseAddress, &written,
                            input.bindMemory(to: UInt8.self).baseAddress!.advanced(by: 8), &consumed)
            }
        }
        guard status == Z_OK, written == size, consumed == compressed.count - 8 else { throw CocoaError(.coderReadCorrupt) }
        return try payload.withUnsafeBytes { try ArticCorpus(bytes: $0, locale: locale) }
    }

    private init(bytes: UnsafeRawBufferPointer, locale: Locale) throws {
        self.locale = locale
        var reader = Reader(bytes: bytes)
        let headerSize = try reader.word(), stringCount = try reader.word(), rowCount = try reader.word()
        guard headerSize <= 64 * 1024, stringCount > 0, stringCount <= 1_000_000, rowCount <= 500_000 else {
            throw CocoaError(.coderReadCorrupt)
        }
        header = try JSONDecoder().decode(Header.self, from: Data(try reader.take(headerSize)))
        let recordBytes = rowCount * 40
        guard header.source == "artic", header.counts.kept == rowCount,
              stringCount * 4 + recordBytes <= bytes.count - reader.offset else { throw CocoaError(.coderReadCorrupt) }

        // Normalize each distinct field once, using the same Foundation options and locale as the
        // query. A NUL separates fields in the row key, just as in the original JSON corpus.
        var strings: [String] = [], folded: [String] = []
        strings.reserveCapacity(stringCount); folded.reserveCapacity(stringCount)
        // Most fields (especially accession numbers) are ASCII. Use lowercased() only for
        // bytes that Foundation folds identically in this locale; Turkish I takes Foundation's path.
        var simpleCase = [Bool](repeating: false, count: 256)
        for byte in UInt8(0)..<128 {
            let character = String(UnicodeScalar(byte))
            simpleCase[Int(byte)] = Self.fold(character, locale: locale) == character.lowercased()
        }
        for index in 0..<stringCount {
            let size = try reader.word()
            guard let text = String(bytes: try reader.take(size), encoding: .utf8),
                  (index == 0) == text.isEmpty else { throw CocoaError(.coderReadCorrupt) }
            strings.append(text)
            folded.append(text.utf8.allSatisfy { simpleCase[Int($0)] } ? text.lowercased() : Self.fold(text, locale: locale))
        }

        guard bytes.count - reader.offset == recordBytes else { throw CocoaError(.coderReadCorrupt) }
        var decoded: [Work] = [], keys: [NSString] = []
        decoded.reserveCapacity(rowCount); keys.reserveCapacity(rowCount)
        var previousID = 0
        for _ in 0..<rowCount {
            let row = try reader.take(40)
            func word(_ field: Int) -> Int {
                Int(UInt32(littleEndian: row.loadUnaligned(fromByteOffset: field * 4, as: UInt32.self)))
            }
            let id = word(0), artist = word(1)
            guard id > previousID, word(2) != 0 else { throw CocoaError(.coderReadCorrupt) }
            previousID = id
            var key = ""
            for field in 2..<10 {
                let index = word(field)
                guard index < strings.count else { throw CocoaError(.coderReadCorrupt) }
                if index != 0 {
                    if field != 2 { key.append("\u{0}") }
                    key.append(folded[index])
                }
            }
            func text(_ field: Int) -> String? { word(field) == 0 ? nil : strings[word(field)] }
            decoded.append(Work(id: id, title: strings[word(2)], date: text(3), artistDisplay: text(4),
                                artistTitle: text(5), artistID: artist == 0 ? nil : artist,
                                medium: text(6), type: text(7), origin: text(8), referenceNumber: text(9)))
            keys.append(key as NSString)
        }
        works = decoded
        searchText = keys
    }
}
