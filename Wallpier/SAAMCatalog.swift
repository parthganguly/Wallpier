import Foundation
import CryptoKit
import Compression

// The Smithsonian American Art Museum's published Open Access catalogue, as a dated, offline snapshot.
//
// The catalogue is generated once from the museum's own EDAN metadata dump — the unit-scoped SAAM shards of
// `smithsonian-open-access.s3-us-west-2.amazonaws.com/metadata/edan/saam/` — and shipped with the app. Nothing
// here talks to the network: the generator (`Scripts/GenerateSAAMCatalog.swift`, shared with this file) verifies
// every shard's SHA-256 against the recorded evidence snapshot before a single record is read, and the app only
// ever searches the dated bundle that verification produced.
//
// A record enters the bundle only when every published right it needs is present in the record itself:
// metadata CC0, the image medium of type `Images` CC0 in its own right, an exact published high-resolution
// JPEG resource whose `?id=` is the record's own `idsId`, and a paired thumbnail route. The size kept is the
// published JPEG's own pixel size — never the DAMS master's `media.width`/`height`, which are often larger
// and are not what the museum publishes for download.

/// Verification, filtering and (de)compression for the SAAM catalogue. Shared by the app and the generator
/// script, which compiles this same file: `swift Scripts/GenerateSAAMCatalog.swift Wallpier/SAAMCatalog.swift …`
enum SAAMCatalog {
    /// The exact origin of the SAAM unit's EDAN metadata shards (and of nothing else).
    static let originPrefix = "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/metadata/edan/saam/"
    static let indexURL = originPrefix + "index.txt"
    /// The published record link, exactly as `descriptiveNonRepeating.record_link` spells it.
    static let recordLinkBase = "https://americanart.si.edu/collections/search/artwork/?id="
    /// The canonical public mirror of the published assets (no redirects, `image/jpeg`, the published size).
    static let mirrorBase = "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/media/saam/"
    /// The official IDS image service; documented thumbnail sizes (sirismm.si.edu/siris/ImageDisplay.htm).
    static let deliveryService = "https://ids.si.edu/ids/deliveryService"
    static let smallThumbnail = 640
    static let largeThumbnail = 1280
    static let formatVersion = 1
    /// A decompressed bundle is bounded so a corrupt file can't ask for unbounded memory.
    static let maximumBundleBytes = 64_000_000

    enum SAAMCatalogError: Error, LocalizedError {
        case missingFile(String)
        case malformedJSON(String)
        case invalidSnapshot(String)
        case invalidShard(String)
        case compressionFailed

        var errorDescription: String? {
            switch self {
            case .missingFile(let path): return "Required snapshot file is missing: \(path)"
            case .malformedJSON(let detail): return "Snapshot contains malformed JSON: \(detail)"
            case .invalidSnapshot(let detail): return "Snapshot does not match the verified SAAM evidence: \(detail)"
            case .invalidShard(let detail): return "Shard verification failed: \(detail)"
            case .compressionFailed: return "The catalogue bundle could not be compressed."
            }
        }
    }

    // MARK: - Bundle model

    /// One published artwork: only the public fields search and credit need.
    struct Entry: Codable, Equatable {
        /// The positive integer in the published record link — the artwork's own ID at americanart.si.edu.
        var artworkID: Int
        /// The museum's record ID, e.g. `saam_1967.56.27`.
        var recordID: String
        /// The published IDS media ID, e.g. `SAAM-1967.56.27_1`.
        var idsID: String
        var title: String
        /// The published "Artist" lines, verbatim.
        var makers: [String]
        /// The published credit line, verbatim.
        var credit: String?
        /// The published free-text date, e.g. `ca. 1860s`.
        var date: String?
        /// The published indexed date spans, e.g. `1930s`.
        var decades: [String]
        /// The published type(s), e.g. `Painting`.
        var types: [String]
        /// The published medium, e.g. `oil on canvas`.
        var medium: String?
        /// The published high-resolution JPEG's own pixel size — never the DAMS master's.
        var width: Int
        var height: Int
        /// The museum's own published subject headings (`indexedStructured.topic`), verbatim and in source order,
        /// e.g. `Rivers`, `Boats and boating`. Absent (nil) when the record publishes none, so older bundles decode.
        var topics: [String]? = nil

        enum CodingKeys: String, CodingKey {
            case artworkID = "id"
            case recordID = "rid"
            case idsID = "ids"
            case title
            case makers
            case credit
            case date
            case decades
            case types
            case medium
            case width = "w"
            case height = "h"
            case topics = "t"
        }

        /// Every published string the search covers: title, maker names, types, medium, dates.
        var searchTerms: [String] {
            let dateAndMedium: [String] = [medium, date].compactMap { $0 }
            let fields: [[String]] = [[title], makers, types, dateAndMedium, decades]
            return Array(fields.joined())
        }

        func matches(_ loweredToken: String) -> Bool {
            searchTerms.contains { term in !term.isEmpty && term.localizedCaseInsensitiveContains(loweredToken) }
        }

        /// The weakest match across all query words. Whole direct words rank before subjects and fragments.
        func rank(_ tokens: [SearchWord]) -> Int? {
            let fields = searchTerms
            var worst = 0
            for token in tokens {
                let direct = fields.contains { !$0.isEmpty && $0.localizedCaseInsensitiveContains(token.raw) }
                if let word = token.folded {
                    if direct, fields.contains(where: { SAAMCatalog.hasWord(word, in: $0) }) { continue }
                    // Short connective words must match a direct field.
                    if word.count >= 3, (topics ?? []).contains(where: { SAAMCatalog.hasWord(word, in: $0) }) {
                        worst = max(worst, 1)
                        continue
                    }
                }
                guard direct else { return nil }
                worst = 2
            }
            return worst
        }
    }

    struct SearchWord {
        let raw: String
        let folded: String?

        init(_ raw: String) {
            self.raw = raw
            folded = SAAMCatalog.queryWord(raw)
        }
    }

    /// The dated catalogue: provenance first, then the records, sorted by artwork ID.
    struct Catalogue: Codable, Equatable {
        var format: Int
        var source: String
        var unitCode: String
        var index: String
        var snapshotDate: String
        var shardCount: Int
        var sourceBytes: Int
        var records: [Entry]
    }

    // MARK: - Published URL forms

    /// The positive integer of an exact published record link; anything else (other host, extra parameters,
    /// fragments, zero or non-numeric IDs) is not the museum's artwork link.
    static func recordLinkID(_ link: String?) -> Int? {
        guard let link, link.hasPrefix(recordLinkBase) else { return nil }
        let id = link.dropFirst(recordLinkBase.count)
        guard !id.isEmpty, id.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }), let parsed = Int(id), parsed > 0
        else { return nil }
        return parsed
    }

    static func recordLink(_ artworkID: Int) -> URL? {
        guard artworkID > 0 else { return nil }
        return URL(string: recordLinkBase + String(artworkID))
    }

    /// The canonical mirror path of the published JPEG for one IDS media ID.
    static func mirrorURL(_ idsID: String) -> URL? {
        guard isValidIDsID(idsID) else { return nil }
        return URL(string: mirrorBase + idsID + ".jpg")
    }

    /// The official delivery-service thumbnail at a documented maximum size.
    static func deliveryURL(_ idsID: String, maximum: Int) -> URL? {
        guard isValidIDsID(idsID), [smallThumbnail, largeThumbnail].contains(maximum) else { return nil }
        return URL(string: "\(deliveryService)?id=\(idsID)&max=\(maximum)")
    }

    /// `SAAM-…` and safe as one URL path component and file name; no separators, escapes or traversal.
    static func isValidIDsID(_ idsID: String) -> Bool {
        guard idsID.hasPrefix("SAAM-"), idsID.count > "SAAM-".count else { return false }
        return idsID.unicodeScalars.allSatisfy {
            ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z")
                || $0 == "." || $0 == "_" || $0 == "-"
        }
    }

    // MARK: - Whole-word matching

    private static let foldOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func words(_ text: String) -> [String] {
        text.folding(options: foldOptions, locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// A typed word reduced to one folded word, or nil when it is empty or holds several (`o'keeffe`, `1967.56.27`).
    static func queryWord(_ token: String) -> String? {
        let parts = words(token)
        return parts.count == 1 ? parts[0] : nil
    }

    /// True when `text` has a whole word equal to `word` or to its plain plural (`flower` → `Flowers`, `bush` → `Bushes`).
    static func hasWord(_ word: String, in text: String) -> Bool {
        guard text.range(of: word, options: foldOptions) != nil else { return false }
        return words(text).contains { $0 == word || $0 == word + "s" || $0 == word + "es" }
    }

    // MARK: - EDAN record mapping

    /// The pieces of an EDAN `edanmdm` record the mapping reads. Undeclared JSON keys are ignored; a declared
    /// key with an unexpected kind fails the line, so the generator stops instead of silently dropping data.
    struct EDANRecord: Decodable {
        var unitCode: String?
        var type: String?
        var content: Content?

        struct Content: Decodable {
            var freetext: Freetext?
            var indexedStructured: Indexed?
            var descriptiveNonRepeating: Descriptive?
        }

        struct Labeled: Decodable {
            var label: String?
            var content: String?
        }

        struct Freetext: Decodable {
            var date: [Labeled]?
            var name: [Labeled]?
            var creditLine: [Labeled]?
            var objectType: [Labeled]?
            var physicalDescription: [Labeled]?
        }

        struct Indexed: Decodable {
            var date: [String]?
            var objectType: [String]?
            var topic: [String]?

            enum CodingKeys: String, CodingKey {
                case date
                case objectType = "object_type"
                case topic
            }
        }

        struct Descriptive: Decodable {
            var title: Labeled?
            var recordID: String?
            var unitCode: String?
            var recordLink: String?
            var onlineMedia: OnlineMedia?
            var metadataUsage: Usage?

            enum CodingKeys: String, CodingKey {
                case title
                case recordID = "record_ID"
                case unitCode = "unit_code"
                case recordLink = "record_link"
                case onlineMedia = "online_media"
                case metadataUsage = "metadata_usage"
            }

            struct Usage: Decodable {
                var access: String?
            }

            struct OnlineMedia: Decodable {
                var media: [Medium]?
            }

            struct Medium: Decodable {
                var id: String?
                var type: String?
                var idsID: String?
                var usage: Usage?
                var width: Int?
                var height: Int?
                var content: String?
                var thumbnail: String?
                var resources: [Resource]?

                enum CodingKeys: String, CodingKey {
                    case id, type, usage, width, height, content, thumbnail, resources
                    case idsID = "idsId"
                }

                struct Usage: Decodable {
                    var access: String?
                }

                struct Resource: Decodable {
                    var label: String?
                    var url: String?
                    var width: Int?
                    var height: Int?
                    var dimensions: String?
                }
            }
        }
    }

    /// One media entry's published high-resolution JPEG, when the record's own rights make it usable.
    struct PublishedImage {
        var idsID: String
        var width: Int
        var height: Int
    }

    /// The exact published high-resolution JPEG of one media entry: the `?id=` must be the media's own
    /// `idsId`, the dimensions must be the published resource's, and a thumbnail route must be paired.
    static func publishedImage(of media: EDANRecord.Descriptive.Medium) -> PublishedImage? {
        guard media.type == "Images", media.usage?.access == "CC0",
              let idsID = media.idsID, isValidIDsID(idsID), media.id == "media:\(idsID)"
        else { return nil }
        let jpegResources = (media.resources ?? []).filter { $0.label == "High-resolution JPEG" }
        guard jpegResources.count == 1, let jpeg = jpegResources.first,
              jpeg.url == "https://ids.si.edu/ids/download?id=\(idsID).jpg",
              let width = jpeg.width, width > 0, let height = jpeg.height, height > 0 else { return nil }
        if let dimensions = jpeg.dimensions, !dimensions.isEmpty, dimensions != "\(width)x\(height)" { return nil }
        // The published thumbnail pair: the `_thumb` download resource, or the media's own delivery-service
        // route for the same idsId (the field the museum's site loads small images from).
        let hasThumbResource = (media.resources ?? []).contains {
            $0.label == "Thumbnail Image" && $0.url == "https://ids.si.edu/ids/download?id=\(idsID)_thumb"
        }
        let delivery = "\(deliveryService)?id=\(idsID)"
        let hasDeliveryRoute = media.thumbnail == delivery || media.content == delivery
        guard hasThumbResource || hasDeliveryRoute else { return nil }
        return PublishedImage(idsID: idsID, width: width, height: height)
    }

    /// The bundle entry for one EDAN record, or nil with the reason it was left out. Every filter here is a
    /// published right or identifier the museum states in the record; nothing is assumed.
    static func entry(from record: EDANRecord) -> (entry: Entry?, reason: String?) {
        guard record.type == "edanmdm" else { return (nil, "not an edanmdm record") }
        guard record.unitCode == "SAAM" else { return (nil, "unit code is not SAAM") }
        guard let content = record.content else { return (nil, "no content") }
        guard let descriptive = content.descriptiveNonRepeating else { return (nil, "no descriptive metadata") }
        guard descriptive.metadataUsage?.access == "CC0" else { return (nil, "metadata is not CC0") }
        guard descriptive.unitCode == "SAAM" else { return (nil, "record unit is not SAAM") }
        guard let artworkID = recordLinkID(descriptive.recordLink) else { return (nil, "no exact artwork record link") }
        guard let recordID = descriptive.recordID?.trimmingCharacters(in: .whitespacesAndNewlines), !recordID.isEmpty
        else { return (nil, "no record ID") }
        guard let title = descriptive.title?.content?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
        else { return (nil, "no title") }

        let media = descriptive.onlineMedia?.media ?? []
        let published = media.compactMap { publishedImage(of: $0) }
        guard let image = published.first else { return (nil, "no published CC0 high-resolution JPEG") }

        let freetext = content.freetext
        let makers = uniqued((freetext?.name ?? []).filter { $0.label == "Artist" }
            .compactMap { $0.content?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let credit = (freetext?.creditLine ?? []).compactMap { $0.content?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let date = (freetext?.date ?? []).compactMap { $0.content?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let medium = (freetext?.physicalDescription ?? []).filter { $0.label == "Medium" }
            .compactMap { $0.content?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let decades = uniqued((content.indexedStructured?.date ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        let freeTypes = (freetext?.objectType ?? []).compactMap { $0.content?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let indexedTypes = (content.indexedStructured?.objectType ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let types = uniqued(freeTypes + indexedTypes)
        let topics = uniqued((content.indexedStructured?.topic ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })

        let entry = Entry(artworkID: artworkID, recordID: recordID, idsID: image.idsID, title: title,
                          makers: makers, credit: credit, date: date, decades: decades, types: types,
                          medium: medium, width: image.width, height: image.height,
                          topics: topics.isEmpty ? nil : topics)
        return (entry, published.count > 1 ? "kept the first of \(published.count) published images" : nil)
    }

    static func uniqued(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    // MARK: - Snapshot verification and generation

    /// The evidence snapshot: the exact shard list with the exact sizes and digests, as recorded when the
    /// shards were fetched from the museum's own origin.
    struct Snapshot: Decodable {
        var index: String
        var headers: Headers
        var shards: [Shard]

        struct Headers: Decodable {
            var lastModified: String?

            enum CodingKeys: String, CodingKey { case lastModified = "Last-Modified" }
        }

        struct Shard: Decodable {
            var url: String
            var size: Int
            var sha256: String
        }
    }

    /// A verified shard: its recorded digest matched the bytes on disk before anything was parsed.
    struct VerifiedShard {
        var name: String
        var data: Data
    }

    /// Verifies the whole snapshot (exact SAAM origin, distinct and complete shard names, the recorded
    /// `index.txt` listing, every shard's size and SHA-256), then reads every record it contains.
    static func verifySnapshot(in directory: URL) throws -> (snapshot: Snapshot, shards: [VerifiedShard], snapshotDate: String) {
        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        guard let snapshotData = try? Data(contentsOf: snapshotURL) else { throw SAAMCatalogError.missingFile(snapshotURL.path) }
        let snapshot: Snapshot
        do { snapshot = try JSONDecoder().decode(Snapshot.self, from: snapshotData) }
        catch { throw SAAMCatalogError.malformedJSON("snapshot.json — \(error)") }
        guard snapshot.index == indexURL else {
            throw SAAMCatalogError.invalidSnapshot("index is \(snapshot.index), expected \(indexURL)")
        }
        guard let lastModified = snapshot.headers.lastModified, !lastModified.isEmpty else {
            throw SAAMCatalogError.invalidSnapshot("snapshot.json has no Last-Modified header for the index")
        }
        let snapshotDate = try Self.snapshotDate(lastModified)

        guard !snapshot.shards.isEmpty else { throw SAAMCatalogError.invalidSnapshot("no shards recorded") }
        var names: [String] = []
        var seenNames = Set<String>()
        for shard in snapshot.shards {
            guard shard.url.hasPrefix(originPrefix) else {
                throw SAAMCatalogError.invalidSnapshot("shard \(shard.url) is outside the SAAM origin")
            }
            let name = String(shard.url.dropFirst(originPrefix.count))
            guard Self.isValidShardName(name) else {
                throw SAAMCatalogError.invalidSnapshot("shard name \(name) is not a two-digit hex .txt shard")
            }
            guard seenNames.insert(name).inserted else {
                throw SAAMCatalogError.invalidSnapshot("shard name \(name) is listed twice")
            }
            names.append(name)
        }
        // The shard set must be complete: 00, 01, … up to the recorded count, with none missing.
        let indexes = names.compactMap { Int(String($0.dropLast(4)), radix: 16) }
        guard indexes.count == names.count, indexes.sorted() == Array(0..<names.count) else {
            throw SAAMCatalogError.invalidSnapshot("shard names are not the complete sequence 00…\(String(names.count - 1, radix: 16))")
        }

        let indexFileURL = directory.appendingPathComponent("index.txt")
        guard let indexData = try? Data(contentsOf: indexFileURL) else { throw SAAMCatalogError.missingFile(indexFileURL.path) }
        let listed = indexData.split(separator: 0x0A)
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard listed == snapshot.shards.map({ $0.url }) else {
            throw SAAMCatalogError.invalidSnapshot("index.txt does not match the recorded shard list")
        }

        var shards: [VerifiedShard] = []
        for (recorded, name) in zip(snapshot.shards, names) {
            let shardURL = directory.appendingPathComponent("shards").appendingPathComponent(name)
            guard let data = try? Data(contentsOf: shardURL) else { throw SAAMCatalogError.missingFile(shardURL.path) }
            guard data.count == recorded.size else {
                throw SAAMCatalogError.invalidShard("\(name) is \(data.count) bytes, recorded as \(recorded.size)")
            }
            let digest = sha256Hex(data)
            guard digest == recorded.sha256.lowercased() else {
                throw SAAMCatalogError.invalidShard("\(name) SHA-256 is \(digest), recorded as \(recorded.sha256)")
            }
            shards.append(VerifiedShard(name: name, data: data))
        }
        return (snapshot, shards, snapshotDate)
    }

    static func isValidShardName(_ name: String) -> Bool {
        guard name.count == 6, name.hasSuffix(".txt") else { return false }
        let hex = String(name.dropLast(4))
        return hex.unicodeScalars.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }
    }

    /// The generation summary: what the snapshot contained and exactly why anything was left out.
    struct Summary {
        var records = 0
        var entries = 0
        var notEDAN = 0
        var noContent = 0
        var notCC0 = 0
        var noPublishedImage = 0
        var multiImageRecords = 0
        var reasons: [String: Int] = [:]
    }

    /// The full pipeline: verify the snapshot, map every record, sort by artwork ID, encode and compress.
    static func generate(snapshotDirectory: URL) throws -> (bundle: Catalogue, payload: Data, summary: Summary) {
        let (_, shards, snapshotDate) = try verifySnapshot(in: snapshotDirectory)
        var summary = Summary()
        var entries: [Entry] = []
        let decoder = JSONDecoder()
        for shard in shards {
            var lineNumber = 0
            for raw in shard.data.split(separator: 0x0A) {
                lineNumber += 1
                let line = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }
                summary.records += 1
                let record: EDANRecord
                do { record = try decoder.decode(EDANRecord.self, from: Data(line.utf8)) }
                catch {
                    throw SAAMCatalogError.malformedJSON("\(shard.name) line \(lineNumber) — \(error)")
                }
                let (entry, note) = Self.entry(from: record)
                if let entry {
                    summary.entries += 1
                    entries.append(entry)
                    if note != nil { summary.multiImageRecords += 1 }
                } else {
                    let reason = note ?? "unknown"
                    summary.reasons[reason, default: 0] += 1
                    if reason == "not an edanmdm record" { summary.notEDAN += 1 }
                    if reason == "no content" { summary.noContent += 1 }
                    if reason == "metadata is not CC0" { summary.notCC0 += 1 }
                    if reason == "no published CC0 high-resolution JPEG" { summary.noPublishedImage += 1 }
                }
            }
        }
        guard !entries.isEmpty else { throw SAAMCatalogError.invalidSnapshot("no eligible image records") }
        entries.sort { $0.artworkID < $1.artworkID }
        var seenIDs = Set<Int>()
        for entry in entries where !seenIDs.insert(entry.artworkID).inserted {
            throw SAAMCatalogError.invalidSnapshot("two records link to artwork ID \(entry.artworkID)")
        }
        let bundle = Catalogue(format: formatVersion, source: "Smithsonian American Art Museum", unitCode: "SAAM",
                               index: indexURL, snapshotDate: snapshotDate, shardCount: shards.count,
                               sourceBytes: shards.reduce(0) { $0 + $1.data.count }, records: entries)
        let encoded: Data
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do { encoded = try encoder.encode(bundle) }
        catch { throw SAAMCatalogError.malformedJSON("bundle — \(error)") }
        return (bundle, try compress(encoded), summary)
    }

    static func snapshotDate(_ lastModified: String) throws -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "GMT")
        parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = parser.date(from: lastModified) else {
            throw SAAMCatalogError.invalidSnapshot("Last-Modified \(lastModified) is not a parseable date")
        }
        let output = DateFormatter()
        output.locale = Locale(identifier: "en_US_POSIX")
        output.timeZone = TimeZone(identifier: "GMT")
        output.dateFormat = "yyyy-MM-dd"
        return output.string(from: date)
    }

    // MARK: - Bundle (de)compression

    /// zlib with an 8-byte big-endian header carrying the uncompressed length, so decoding is exact.
    static func compress(_ data: Data) throws -> Data {
        var payload = withUnsafeBytes(of: UInt64(data.count).bigEndian) { Data($0) }
        guard !data.isEmpty else { throw SAAMCatalogError.compressionFailed }
        var destination = Data(count: max(data.count, 64))
        let written = destination.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            data.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                compression_encode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { throw SAAMCatalogError.compressionFailed }
        destination.removeSubrange(written...)
        payload.append(destination)
        return payload
    }

    static func decompress(_ payload: Data) throws -> Data {
        guard payload.count > 8 else { throw SAAMCatalogError.compressionFailed }
        let expected = payload.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard expected > 0, expected <= maximumBundleBytes else { throw SAAMCatalogError.compressionFailed }
        var destination = Data(count: Int(expected))
        let written = destination.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int in
            payload.dropFirst(8).withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                                          source.bindMemory(to: UInt8.self).baseAddress!, payload.count - 8,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == Int(expected) else { throw SAAMCatalogError.compressionFailed }
        return destination
    }

    /// The decoded bundle behind a compressed payload.
    static func decodeBundle(_ payload: Data) throws -> Catalogue {
        let data = try decompress(payload)
        do { return try JSONDecoder().decode(Catalogue.self, from: data) }
        catch { throw SAAMCatalogError.malformedJSON("bundle — \(error)") }
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
