import Foundation

// NASA Image and Video Library, as a catalog adapter.
//
// Only positively attributable NASA imagery is shown. A record passes when either
//   1. its `photographer` is exactly NASA or a NASA center (e.g. "NASA", "NASA/JSC"), or
//   2. it is a coded Apollo archive record: center JSC, an Apollo frame ID (`as<mission>-<roll>-<frame>`), the
//      "APOLLO PROJECT" archive keyword, and no creator fields at all, or
//   3. the recorded staff photographer and the matching reviewed Johnson photo ID family agree.
// (A third, separate route: the two reviewed JPL Voyager works in `reviewedJPL`, below.)
// In both cases any `secondary_creator` must itself be NASA or a NASA center, a named third party, a ©, a
// "courtesy of" or a non-NASA "Credit:" line anywhere in the description rejects the record, and the original must be
// the exact `~orig` image on the assets host. On refresh the record is fetched again by `nasa_id` and the exact
// original URL must appear in the item's asset manifest (old http manifest entries are normalized to https on the
// documented assets host only, before comparison).

struct NASACatalogAdapter: CatalogAdapter {
    static let apiHost = "images-api.nasa.gov"
    static let assetHost = "images-assets.nasa.gov"
    static let pageHost = "images.nasa.gov"
    static let pageSize = 20
    static let maximumPages = 100
    static let defaultQuery = "Earth horizon"
    static let defaultCenter = "JSC"
    static let rightsGuidance = URL(string: "https://www.nasa.gov/nasa-brand-center/images-and-media/")!

    static let centerNames: Set<String> = [
        "ARC", "AFRC", "GRC", "GSFC", "HQ", "JSC", "KSC", "LARC", "MSFC", "SSC",
        "AMES RESEARCH CENTER", "ARMSTRONG FLIGHT RESEARCH CENTER", "GLENN RESEARCH CENTER", "GODDARD SPACE FLIGHT CENTER",
        "JOHNSON SPACE CENTER", "KENNEDY SPACE CENTER", "LANGLEY RESEARCH CENTER",
        "MARSHALL SPACE FLIGHT CENTER", "STENNIS SPACE CENTER"
    ]

    // Two Voyager works credited exactly "NASA/JPL" (no photographer), approved one by one under JPL's Image Use
    // Policy (not public domain). They never pass `credit(for:)`; this list is the only way a JPL record is shown,
    // and any drift in the record, the original or the downloaded bytes removes the work. The SHA-256 is of the
    // NASA library's own JPEG (publisher bytes plus EXIF/IPTC/XMP), kept unmodified.
    struct ReviewedJPLWork {
        let title: String, width: Int, height: Int, sha256: String
    }
    static let reviewedJPL: [String: ReviewedJPLWork] = [
        "PIA01481": ReviewedJPLWork(title: "Jupiter System Montage", width: 2081, height: 1654,
                                    sha256: "6b81d32ef3898fb66bf0bc0269a59e416d8f576222f993a836fe085903353be4"),
        "PIA01369": ReviewedJPLWork(title: "Jupiter from Voyager 2", width: 916, height: 901,
                                    sha256: "9d3ec27e313cf574f8079e495bfe235106dd9ab0b2dbf3b7a35e95a42eec2abd")
    ]
    static let reviewedJPLCredit = "NASA/JPL"
    static let jplImagePolicy = URL(string: "https://www.jpl.nasa.gov/jpl-image-use-policy/")!
    static let jplNonEndorsement = "NASA, JPL and Caltech do not endorse Wallpier"

    var id: RemoteProviderID { .nasa }
    var endpoint: URL { URL(string: "https://images.nasa.gov")! }
    var hosts: Set<String> { [Self.apiHost, Self.assetHost] }

    func expectedSHA256(for id: String) -> String? { Self.reviewedJPL[id]?.sha256 }

    // MARK: Typed records

    struct SearchResponse: Decodable {
        struct Collection: Decodable {
            struct Metadata: Decodable { let total_hits: Int? }
            let items: [Item]
            let metadata: Metadata?
        }
        let collection: Collection
    }

    struct Item: Decodable {
        let data: [DataRecord]
        let links: [Link]?
    }

    struct DataRecord: Decodable {
        let center: String?
        let nasa_id: String?
        let title: String?
        let media_type: String?
        let photographer: String?
        let secondary_creator: String?
        let description: String?
        let keywords: [String]?
    }

    struct Link: Decodable {
        let href: String?
        let rel: String?
        let render: String?
        let width: Int?
        let height: Int?
    }

    struct AssetManifest: Decodable {
        struct Collection: Decodable {
            struct Entry: Decodable { let href: String? }
            let items: [Entry]
        }
        let collection: Collection
    }

    // MARK: Search

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let requested = max(1, min(page, Self.maximumPages))
        let blank = options.trimmedQuery.isEmpty
        var query = [URLQueryItem(name: "q", value: blank ? Self.defaultQuery : options.trimmedQuery),
                     URLQueryItem(name: "media_type", value: "image")]
        if blank { query.append(URLQueryItem(name: "center", value: Self.defaultCenter)) }
        query.append(URLQueryItem(name: "page_size", value: String(Self.pageSize)))

        var wallpapers: [WallpaperReference] = []
        var hidden: [Exclusion: Int] = [:]
        var seen = Set<String>()
        var current = requested
        var total = 0
        var last = 0
        // A fully filtered page can precede a usable one. Inspect at most one more, without
        // changing the query or jumping over any matches. Failures still go through normal retry.
        while true {
            try Task.checkCancellation()
            let url = CatalogURL.make("https://\(Self.apiHost)/search", query + [URLQueryItem(name: "page", value: String(current))])
            let response = try await transport.json(SearchResponse.self, from: url)
            try Task.checkCancellation()
            for item in response.collection.items.prefix(Self.pageSize) {
                switch Self.reference(from: item) {
                case .success(let reference):
                    if seen.insert(reference.wallpaperID).inserted { wallpapers.append(reference) }
                    else { hidden[.duplicate, default: 0] += 1 }
                case .failure(let reason): hidden[reason, default: 0] += 1
                }
            }
            total = max(response.collection.metadata?.total_hits ?? wallpapers.count, 0)
            last = total == 0 ? 0 : min((total - 1) / Self.pageSize + 1, Self.maximumPages)
            if response.collection.items.isEmpty { last = min(current, last) }
            guard wallpapers.isEmpty, current == requested, current < last else { break }
            current += 1
        }
        var reasons: [String] = []
        var hiddenCount = 0
        for reason in Exclusion.allCases {
            if let count = hidden[reason] {
                hiddenCount += count
                reasons.append("\(count) \(reason.rawValue)")
            }
        }
        return RemoteSearchPage(wallpapers: wallpapers, currentPage: current, lastPage: last, total: total,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                                hiddenCount: hiddenCount,
                                hiddenSummary: reasons.isEmpty ? nil : "NASA images hidden · " + reasons.joined(separator: " · "))
    }

    // MARK: Refresh

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        let nasaID = reference.wallpaperID
        guard reference.providerIdentifier == RemoteProviderID.nasa.rawValue, Self.isSafeID(nasaID) else {
            throw RemoteProviderError.unsupportedProvider
        }
        // Fresh rights: the record again, by exact ID.
        let lookup = CatalogURL.make("https://\(Self.apiHost)/search",
                                     [URLQueryItem(name: "nasa_id", value: nasaID), URLQueryItem(name: "media_type", value: "image")])
        let response = try await transport.json(SearchResponse.self, from: lookup, revalidate: true)
        guard let item = response.collection.items.first(where: { $0.data.first?.nasa_id == nasaID }),
              case .success(let fresh) = Self.reference(from: item), fresh.wallpaperID == nasaID else { throw RemoteProviderError.notOpenAccess }
        // The exact original must be in the asset manifest.
        let manifestURL = CatalogURL.make("https://\(Self.apiHost)/asset/\(Self.encoded(nasaID))", [])
        let manifest = try await transport.json(AssetManifest.self, from: manifestURL, revalidate: true)
        let listed = manifest.collection.items.compactMap { $0.href.flatMap(Self.normalizedAssetURL) }
        if listed.contains(where: { CatalogURL.sameResource(fresh.originalURL, $0) }) { return fresh }
        // The image search normalizes some extension spellings, while the manifest publishes the actual object key.
        // Accept only that exact manifest entry for the same authorized stem and format. Reviewed JPL pins stay exact.
        let matching = Set(listed.filter {
            allowsMedia($0, id: nasaID, original: true)
                && $0.deletingPathExtension().path == fresh.originalURL.deletingPathExtension().path
                && $0.pathExtension.lowercased() == fresh.originalURL.pathExtension.lowercased()
        })
        guard Self.reviewedJPL[nasaID] == nil, matching.count == 1,
              let manifestOriginal = matching.first,
              case .success(let matched) = Self.reference(from: item, manifestOriginal: manifestOriginal) else {
            throw RemoteProviderError.notOpenAccess
        }
        return matched
    }

    // MARK: URL policy

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard Self.isSafeID(id), CatalogURL.isHTTPS(url), url.host?.lowercased() == Self.assetHost, url.query == nil, url.fragment == nil else { return false }
        let prefix = "/image/\(id)/\(id)~"
        guard url.path.hasPrefix(prefix) else { return false }
        let suffix = String(url.path.dropFirst(prefix.count))
        // A reviewed JPL work: the exact JPEG original and the three documented JPEG previews only.
        if Self.reviewedJPL[id] != nil {
            guard url.absoluteString == "https://\(Self.assetHost)\(prefix)\(suffix)" else { return false }
            return original ? suffix == "orig.jpg" : ["thumb.jpg", "small.jpg", "medium.jpg"].contains(suffix)
        }
        if original {
            return url.deletingPathExtension().path == prefix + "orig"
                && ["jpg", "jpeg", "png"].contains(url.pathExtension.lowercased())
        }
        return ["thumb.jpg", "small.jpg", "medium.jpg", "large.jpg"].contains(suffix)
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        CatalogURL.isHTTPS(url) && url.host?.lowercased() == Self.pageHost && Self.isSafeID(id)
            && url.query == nil && url.path == "/details/\(id)"
    }

    static func isSafeID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 160 && value != "." && value != ".." && !value.contains("..")
            && value.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)) || "-_.".unicodeScalars.contains($0)) }
    }

    private static func encoded(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? id
    }

    /// Absolute HTTPS URL on the documented assets host; an `http` entry on that exact host is upgraded, nothing else.
    static func normalizedAssetURL(_ text: String) -> URL? {
        guard var components = URLComponents(string: text), components.host?.lowercased() == assetHost,
              components.user == nil, components.password == nil, components.port == nil else { return nil }
        guard components.scheme?.lowercased() == "https" || components.scheme?.lowercased() == "http" else { return nil }
        components.scheme = "https"
        return components.url
    }

    // MARK: Rights

    /// "NASA", or "NASA/<center>" / "NASA <center>" where every part is a NASA center code or name.
    static func isNASACredit(_ text: String) -> Bool {
        let upper = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper == "NASA" { return true }
        guard upper.hasPrefix("NASA/") || upper.hasPrefix("NASA ") else { return false }
        let parts = upper.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        return !parts.isEmpty && parts.allSatisfy { centerNames.contains($0) }
    }

    private static func clean(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// NASA identifies Blair as its Johnson staff photographer. The dated JNB photo family binds the credit
    /// to his official NASA assignments, including JSC photos published by Kennedy.
    static func isReviewedStaffCredit(_ credit: String, id: String) -> Bool {
        credit == "NASA/James Blair" && id.range(of: #"^JSC-[0-9]{8}-PH_JNB[0-9]{2}_[0-9]{4}$"#,
                                                   options: .regularExpression) != nil
    }

    /// Copyright/courtesy warnings and unapproved credit lines reject the record.
    static func descriptionIsClean(_ description: String?, reviewedCredit: String? = nil) -> Bool {
        guard let description else { return true }
        let lower = description.lowercased()
        if lower.contains("©") || lower.contains("&copy;") || lower.contains("courtesy") || lower.contains("copyright") { return false }
        var searchRange = description.startIndex..<description.endIndex
        while let found = description.range(of: "credit:", options: .caseInsensitive, range: searchRange) {
            let tail = description[found.upperBound...]
            let end = tail.firstIndex(where: { $0 == "." || $0 == "\n" || $0 == "<" || $0 == ")" }) ?? tail.endIndex
            let line = String(tail[..<end]).trimmingCharacters(in: .whitespaces)
            if !isNASACredit(line), line != reviewedCredit { return false }
            searchRange = found.upperBound..<description.endIndex
        }
        return true
    }

    /// The credit line for a record that positively qualifies, else nil.
    static func credit(for data: DataRecord) -> String? {
        let photographer = clean(data.photographer), secondary = clean(data.secondary_creator)
        let reviewedStaff = photographer.flatMap { isReviewedStaffCredit($0, id: data.nasa_id ?? "") ? $0 : nil }
        guard descriptionIsClean(data.description, reviewedCredit: reviewedStaff) else { return nil }
        if let reviewedStaff { return secondary == nil || secondary == reviewedStaff ? reviewedStaff : nil }
        if let secondary, !isNASACredit(secondary) { return nil }
        if let photographer { return isNASACredit(photographer) ? photographer : nil }
        // Coded Apollo archive record: no creator fields at all.
        guard secondary == nil, data.center?.uppercased() == "JSC", let nasaID = data.nasa_id,
              nasaID.range(of: "^as[0-9]{1,2}-[0-9]{1,3}-[0-9]+$", options: [.regularExpression, .caseInsensitive]) != nil,
              (data.keywords ?? []).contains(where: { $0.trimmingCharacters(in: .whitespaces).uppercased() == "APOLLO PROJECT" })
        else { return nil }
        return "NASA/JSC"
    }

    // MARK: Mapping

    private enum Exclusion: String, Error, CaseIterable {
        case missingCredit = "without confirmed NASA credit"
        case otherCredit = "with other or mixed credits"
        case unsupported = "with unsupported original formats"
        case unsupportedPreview = "with unsupported preview formats"
        case missingOriginal = "without a verified original"
        case invalid = "with incomplete or invalid links or data"
        case duplicate = "repeated"
    }

    private static func reference(from item: Item, manifestOriginal: URL? = nil) -> Result<WallpaperReference, Exclusion> {
        guard let data = item.data.first, data.media_type == "image", let nasaID = data.nasa_id, isSafeID(nasaID) else {
            return .failure(.invalid)
        }
        let adapter = NASACatalogAdapter()
        func find(_ matches: (Link) -> Bool, original: Bool) -> (url: URL, link: Link)? {
            for candidate in item.links ?? [] where matches(candidate) {
                if let text = candidate.href, let url = normalizedAssetURL(text), adapter.allowsMedia(url, id: nasaID, original: original) { return (url, candidate) }
            }
            return nil
        }
        guard let original = find({ $0.rel == "canonical" && $0.render == "image" }, original: true) else {
            for link in item.links ?? [] where link.rel == "canonical" && link.render == "image" {
                guard let url = link.href.flatMap(normalizedAssetURL), url.query == nil, url.fragment == nil,
                      url.deletingPathExtension().path == "/image/\(nasaID)/\(nasaID)~orig",
                      !url.pathExtension.isEmpty else { continue }
                return .failure(.unsupported)
            }
            return .failure(.missingOriginal)
        }
        let reviewed = reviewedJPL[nasaID]
        let creditLine: String
        if let reviewed {
            // Reviewed JPL work: only its own gate, never the general rule. Exact record, one canonical original at the
            // reviewed path and size.
            guard reviewedJPLRecordMatches(item, work: reviewed, id: nasaID) else { return .failure(.otherCredit) }
            guard (item.links ?? []).filter({ $0.rel == "canonical" && $0.render == "image" }).count == 1,
                  original.url.path == "/image/\(nasaID)/\(nasaID)~orig.jpg",
                  original.link.width == reviewed.width, original.link.height == reviewed.height else { return .failure(.invalid) }
            creditLine = reviewedJPLCredit
        } else if let line = credit(for: data) {
            creditLine = line
        } else {
            let other = [data.photographer, data.secondary_creator].compactMap(clean).contains { !isNASACredit($0) }
            return .failure(other || !descriptionIsClean(data.description) ? .otherCredit : .missingCredit)
        }
        guard let thumbnail = find({ $0.rel == "preview" }, original: false) else {
            let renditionPrefix = "/image/\(nasaID)/\(nasaID)~"
            for link in item.links ?? [] where link.rel == "preview" {
                guard let url = link.href.flatMap(normalizedAssetURL), url.query == nil, url.fragment == nil,
                      url.path.hasPrefix(renditionPrefix), !url.pathExtension.isEmpty else { continue }
                let rendition = url.deletingPathExtension().path.dropFirst(renditionPrefix.count)
                if ["thumb", "small", "medium", "large"].contains(rendition) { return .failure(.unsupportedPreview) }
            }
            return .failure(.invalid)
        }
        let preview = find({ $0.href?.contains("~medium.") == true }, original: false)
            ?? find({ $0.href?.contains("~small.") == true }, original: false) ?? thumbnail
        var components = URLComponents()
        components.scheme = "https"; components.host = pageHost; components.path = "/details/\(nasaID)"
        guard let page = components.url, adapter.allowsPage(page, id: nasaID) else { return .failure(.invalid) }
        // Unknown original dimensions stay 0×0; never a rendition's size.
        let width = original.link.width.flatMap { $0 > 0 ? $0 : nil } ?? 0
        let height = original.link.height.flatMap { $0 > 0 ? $0 : nil } ?? 0
        let known = width > 0 && height > 0
        let title = clean(data.title)
        return .success(WallpaperReference(
            providerIdentifier: RemoteProviderID.nasa.rawValue, wallpaperID: nasaID, sourcePageURL: page,
            originalURL: manifestOriginal ?? original.url, previewURL: preview.url, thumbnailURL: thumbnail.url,
            width: known ? width : 0, height: known ? height : 0, uploader: nil, tags: [], cachedLocalPath: nil,
            title: title, sourceName: "NASA Image and Video Library",
            license: reviewed == nil ? "nasa" : "jpl-image-use", licenseURL: reviewed == nil ? rightsGuidance : jplImagePolicy,
            catalog: CatalogRecord(creator: nil,
                                   credit: reviewed == nil ? "\(creditLine) · NASA Image and Video Library"
                                                           : "\(creditLine) · \(jplNonEndorsement) · NASA Image and Video Library",
                                   browseOnly: false)))
    }

    /// One image record that is still exactly the reviewed work: ID, title, JPL center, `NASA/JPL` and no photographer.
    private static func reviewedJPLRecordMatches(_ item: Item, work: ReviewedJPLWork, id: String) -> Bool {
        guard item.data.count == 1, let data = item.data.first else { return false }
        return data.nasa_id == id && data.media_type == "image" && data.title == work.title && data.center == "JPL"
            && data.photographer == nil && data.secondary_creator == reviewedJPLCredit && descriptionIsClean(data.description)
    }
}
