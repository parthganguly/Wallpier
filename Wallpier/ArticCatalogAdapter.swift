import Foundation
import zlib

/// Art Institute of Chicago collection metadata, as a pinned snapshot bundled with the app.
///
/// Search and artist pivots use the museum's bundled factual metadata. Six records also
/// have individually reviewed Commons reproductions. The museum's accession number joins
/// each painting to its file record, where Commons marks the reproduction as public domain.
struct ArticCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .artic
    let endpoint = URL(string: "https://api.artic.edu/docs/")!
    let hosts: Set<String> = ["www.artic.edu", "upload.wikimedia.org"]
    static let mediaUserAgent = "Wallpier/0.2 (https://github.com/parthganguly/Wallpier)"

    struct Reproduction {
        let accession: String
        let path: String
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String
        let thumbnailBytes: Int64
        let thumbnailSHA256: String

        var original: URL { URL(string: "https://upload.wikimedia.org/wikipedia/commons/\(path)")! }
        var thumbnail: URL {
            let filename = path.split(separator: "/").last!
            return URL(string: "https://thumb.wikimedia.org/wikipedia/commons/thumb/\(path)/500px-\(filename)")!
        }
    }

    /// Both URLs and byte digests come from the same reviewed file. The separate museum
    /// record must mark the work as public domain and agree on its accession and creator.
    static let reproductions: [String: Reproduction] = [
        "5848": Reproduction(accession: "1930.500", path: "5/50/Nicolas_Poussin_-_Landscape_with_Saint_John_on_Patmos_-_Google_Art_Project.jpg",
            width: 7001, height: 5197, bytes: 5308397,
            sha256: "de44eff0748bdf3d97e3d4317a6ffaea2df1d912c6906013f8e69f92e32065b1",
            thumbnailBytes: 45840, thumbnailSHA256: "61ed6f3e78f1ea5148da20f2d448b99956d7aa0d4506c28acea2a6370cc03016"),
        "28560": Reproduction(accession: "1926.417", path: "0/0b/Vincent_van_Gogh_-_The_Bedroom_-_Google_Art_Project.jpg",
            width: 7171, height: 5596, bytes: 11347170,
            sha256: "71e22ae06e0472d3748a779211eab8fc8746366626a6601341e5c38b1844d937",
            thumbnailBytes: 81507, thumbnailSHA256: "437b324017a1c4d341420de22f00f7e7560a74a3f7391ce0aeb92f7b98e2110b"),
        "76395": Reproduction(accession: "1990.165", path: "1/15/Odilon_Redon_-_Flower_Clouds_-_Google_Art_Project.jpg",
            width: 7521, height: 6231, bytes: 11274627,
            sha256: "6b903d524fab2abaccb2bde8f6db9d021cdef3ca043ecb5e4725260965eb46a4",
            thumbnailBytes: 68209, thumbnailSHA256: "36e436d23d4923eaa4763737a641059583457277c2763493846a146d286f3e7f"),
        "110761": Reproduction(accession: "1933.1217", path: "7/71/John_Singer_Sargent_-_Venetian_Glass_Workers_-_Google_Art_Project.jpg",
            width: 5590, height: 3650, bytes: 3423165,
            sha256: "65fb2bb644a5efc85bb9dee4fe9da7ec446b6ec447a167b6bb17175a9a6c8037",
            thumbnailBytes: 31618, thumbnailSHA256: "188d72a94b7af39f52b4cffd45f52ae08253badfb5dea21482dca4790bb46bd0"),
        "16571": Reproduction(accession: "1933.1158", path: "f/f2/Claude_Monet_-_Arrival_of_the_Normandy_Train%2C_Gare_Saint-Lazare_-_Google_Art_Project.jpg",
            width: 5890, height: 4418, bytes: 6670935,
            sha256: "49d43e61d3a2afc4c668205cc52fa39e254ddf10b18e2ed1584c842f7ee13944",
            thumbnailBytes: 62067, thumbnailSHA256: "adf2d5a45e90977214962955185fc20d836facf09d61abe4d83155eb721e0af6"),
        "14620": Reproduction(accession: "1933.443", path: "a/a4/Claude_Monet_-_Cliff_Walk_at_Pourville_-_Google_Art_Project.jpg",
            width: 2807, height: 2251, bytes: 3284146,
            sha256: "f2953408154b2d8d39b4da88a4492463b3a987b21f7cf7ea00a9346b407982c7",
            thumbnailBytes: 75122, thumbnailSHA256: "18f37cfee9b42e605de78d5c1629914f1ecc11fac7ea5c8c4e2ca1393e0f9d57")
    ]
    static let thumbnails = Dictionary(uniqueKeysWithValues: reproductions.values.map { ($0.thumbnail.absoluteString, $0) })

    /// Dated source label: the pinned snapshot the bundled corpus was built from.
    static let snapshotDescription = "Search the Art Institute of Chicago collection snapshot from 18 Oct 2026, including six illustrated works."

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

    /// Catalogue records open on the museum website.
    static func sourcePage(id: Int) -> URL? {
        guard id > 0 else { return nil }
        return URL(string: "https://www.artic.edu/artworks/\(id)")
    }

    static func reference(for work: ArticCorpus.Work) -> WallpaperReference? {
        guard let page = sourcePage(id: work.id) else { return nil }
        let credit = DisplayText.clean(work.credit)
        let date = DisplayText.clean(work.date)
        let image = reproduction(for: work)
        let sourceCredit = image == nil ? credit : [credit, "Google Art Project via Wikimedia Commons"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.artic.rawValue, wallpaperID: String(work.id),
            sourcePageURL: page, originalURL: image?.original ?? page, previewURL: image?.thumbnail ?? page,
            thumbnailURL: image?.thumbnail ?? page, width: image?.width ?? 0, height: image?.height ?? 0,
            uploader: work.artistTitle, tags: [], cachedLocalPath: nil, title: work.title,
            license: image == nil ? nil : "pdm", licenseVersion: image == nil ? nil : "1.0",
            licenseURL: image == nil ? nil : URL(string: "https://creativecommons.org/publicdomain/mark/1.0/"),
            catalog: CatalogRecord(creator: work.creator, credit: sourceCredit.isEmpty ? nil : sourceCredit,
                                   browseOnly: image == nil, dateText: date.isEmpty ? nil : date))
    }

    static func reproduction(for work: ArticCorpus.Work) -> Reproduction? {
        guard let image = reproductions[String(work.id)], work.referenceNumber == image.accession else { return nil }
        return image
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        guard let corpus else { throw RemoteProviderError.invalidData }
        let matches = corpus.matchingOffsets(options.trimmedQuery, creator: options.creator)
        let size = 20
        let currentPage = max(1, page)
        let lastPage = max(1, (matches.count + size - 1) / size)
        let works = currentPage <= lastPage ? matches.dropFirst((currentPage - 1) * size).prefix(size) : []
        return RemoteSearchPage(wallpapers: works.compactMap { Self.reference(for: corpus.works[$0]) }, currentPage: currentPage,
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

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let image = Self.reproductions[id] else { return false }
        return CatalogURL.sameResource(original ? image.original : image.thumbnail, url)
    }

    func expectedSHA256(for id: String) -> String? { Self.reproductions[id]?.sha256 }
    func expectedByteCount(for id: String) -> Int64? { Self.reproductions[id]?.bytes }

    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        guard let image = Self.reproductions[reference.wallpaperID], reference.originalURL == image.original,
              response.mimeType?.lowercased() == "image/jpeg",
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == image.bytes else { throw RemoteProviderError.mediaRejected }
        // CatalogLibrary verifies the decoded dimensions and the complete SHA-256.
    }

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
    private let searchOrder: [Int]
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

    func matchingOffsets(_ query: String, creator: CatalogCreator?) -> [Int] {
        if query.isEmpty, creator == nil { return searchOrder }
        let needle = Self.fold(query, locale: locale)
        let artistID = creator.flatMap { Int($0.id) }
        return searchOrder.filter { offset in
            let work = works[offset]
            if creator != nil, work.artistID != artistID || work.creator == nil { return false }
            // Keep the folded haystack in Foundation form. NSString.contains preserves canonical
            // substring matches (including decomposed Hangul) without bridging each row again.
            return needle.isEmpty || searchText[offset].contains(needle)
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
            // Materialize the Foundation string once. A bridged Swift string is slower to search.
            keys.append(NSString(string: key))
        }
        // Present illustrated matches first without changing the ID-sorted storage or copying
        // the full corpus on each page request. Keep catalogue order within both groups.
        var illustrated: [Int] = [], textOnly: [Int] = []
        textOnly.reserveCapacity(decoded.count)
        for offset in decoded.indices {
            if ArticCatalogAdapter.reproduction(for: decoded[offset]) != nil { illustrated.append(offset) }
            else { textOnly.append(offset) }
        }
        searchOrder = illustrated + textOnly
        works = decoded
        searchText = keys
    }
}
