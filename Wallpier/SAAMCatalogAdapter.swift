import Foundation

// The Smithsonian American Art Museum's published catalogue, as a catalog adapter over the bundled snapshot.
//
// Search never touches the network: it filters the dated snapshot the generator verified and the app ships.
// A work is offered only when the record itself states every right: CC0 metadata, an `Images` medium that is
// CC0 in its own right, the museum's exact published high-resolution JPEG (`ids.si.edu/ids/download?id=<idsId>.jpg`,
// with its own published pixel size), and a paired thumbnail route. The saved file comes from the canonical
// open-access mirror of that same published asset — `smithsonian-open-access.s3-us-west-2.amazonaws.com/media/saam/<idsId>.jpg`,
// no redirects, `image/jpeg`, the exact published dimensions — which independent receipts confirm is the very
// bytes the IDS download serves. It is the published JPEG, never the DAMS master, and the UI names it that way.
// Small images come from the official delivery service at its documented maximum sizes (640 and 1280).
struct SAAMCatalogAdapter: CatalogAdapter {
    static let mirrorHost = "smithsonian-open-access.s3-us-west-2.amazonaws.com"
    static let idsHost = "ids.si.edu"
    static let pageHost = "americanart.si.edu"
    static let pageSize = 60
    static let sourceName = "Smithsonian American Art Museum"
    static let licenseURL = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!

    /// The bundled, dated snapshot this adapter serves; nil only if the resource is missing from the build.
    private let injectedCatalogue: SAAMCatalog.Catalogue?
    var catalogue: SAAMCatalog.Catalogue? { injectedCatalogue ?? Self.bundledCatalogue }
    private let injectedIndex: [Int: SAAMCatalog.Entry]?
    private var byArtworkID: [Int: SAAMCatalog.Entry] { injectedIndex ?? Self.publishedIndex }
    private static let publishedIndex = index(records: bundledCatalogue?.records ?? [])

    private static func index(records: [SAAMCatalog.Entry]) -> [Int: SAAMCatalog.Entry] {
        Dictionary(records.map { ($0.artworkID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Loads the catalogue bundled with the app; pass an explicit one in tests.
    init(bundle: SAAMCatalog.Catalogue? = nil) {
        injectedCatalogue = bundle
        injectedIndex = bundle.map { Self.index(records: $0.records) }
    }

    static let bundledCatalogue: SAAMCatalog.Catalogue? = {
        guard let url = Bundle.main.url(forResource: "SAAMCatalog", withExtension: "jsonz"),
              let payload = try? Data(contentsOf: url) else { return nil }
        return try? SAAMCatalog.decodeBundle(payload)
    }()

    var id: RemoteProviderID { .saam }
    var endpoint: URL { URL(string: "https://americanart.si.edu/collections")! }
    var hosts: Set<String> { [Self.mirrorHost, Self.idsHost] }

    // MARK: Search (local, over the bundled dated snapshot)

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        guard var entries = catalogue?.records else { throw RemoteProviderError.invalidData }
        var hidden = 0
        if let creator = options.creator {
            let name = DisplayText.clean(creator.name)
            entries = entries.filter { entry in entry.makers.contains { DisplayText.clean($0) == name } }
            hidden = max(0, (catalogue?.records.count ?? 0) - entries.count)
        }
        let tokens = options.trimmedQuery.split(separator: " ").map { SAAMCatalog.SearchWord(String($0)) }
        if !tokens.isEmpty {
            // Whole-word title/maker/type matches first, then works whose published subject headings supply a
            // word, then bare fragments — each group in the museum's own artwork-ID order, as before.
            var groups: [[SAAMCatalog.Entry]] = [[], [], []]
            for entry in entries { if let rank = entry.rank(tokens) { groups[rank].append(entry) } }
            entries = Array(groups.joined())
        }
        let total = entries.count
        let lastPage = total == 0 ? 1 : (total + Self.pageSize - 1) / Self.pageSize
        let current = max(1, min(page, lastPage))
        let slice = entries.dropFirst((current - 1) * Self.pageSize).prefix(Self.pageSize)
        let wallpapers = slice.compactMap(Self.reference(for:))
        return RemoteSearchPage(wallpapers: wallpapers, currentPage: current, lastPage: lastPage, total: total,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                                hiddenCount: hidden)
    }

    // MARK: Refresh (the snapshot is the record; nothing to refetch)

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == RemoteProviderID.saam.rawValue,
              let entry = Self.entry(for: reference.wallpaperID, in: byArtworkID),
              let fresh = Self.reference(for: entry) else {
            throw RemoteProviderError.unsupportedProvider
        }
        return fresh
    }

    // MARK: URL policy

    /// The original slot is exactly the canonical mirror path of that record's published JPEG — no query, no
    /// fragment; the preview slots are exactly the official delivery-service URLs at the documented maxima.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard CatalogURL.isHTTPS(url), let entry = Self.entry(for: id, in: byArtworkID) else { return false }
        if original {
            return Self.canSave(entry) && url.host?.lowercased() == Self.mirrorHost && url.query == nil
                && url.path == "/media/saam/\(entry.idsID).jpg"
        }
        guard url.host?.lowercased() == Self.idsHost, url.path == "/ids/deliveryService",
              let maximum = Self.deliveryMaximum(url, idsID: entry.idsID) else { return false }
        return [SAAMCatalog.smallThumbnail, SAAMCatalog.largeThumbnail].contains(maximum)
    }

    /// The maximum a delivery-service URL asks for, and only when its `id=` is that record's own idsId.
    static func deliveryMaximum(_ url: URL, idsID: String) -> Int? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.query == "id=\(idsID)&max=\(SAAMCatalog.smallThumbnail)"
                  || components.query == "id=\(idsID)&max=\(SAAMCatalog.largeThumbnail)" else { return nil }
        let items = components.queryItems ?? []
        let maximum = items.first { $0.name == "max" }?.value
        return maximum.flatMap(Int.init)
    }

    /// Exactly the published record link of that artwork: same host, same path, `?id=` and nothing else.
    func allowsPage(_ url: URL, id: String) -> Bool {
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == Self.pageHost,
              let artworkID = Int(id), artworkID > 0, byArtworkID[artworkID] != nil,
              SAAMCatalog.recordLinkID(url.absoluteString) == artworkID else { return false }
        return url.absoluteString == SAAMCatalog.recordLinkBase + id
    }

    // MARK: Mapping

    static func entry(for id: String, in table: [Int: SAAMCatalog.Entry]) -> SAAMCatalog.Entry? {
        guard let artworkID = Int(id), artworkID > 0 else { return nil }
        return table[artworkID]
    }

    static func publishedEntry(for id: String) -> SAAMCatalog.Entry? {
        entry(for: id, in: publishedIndex)
    }

    private static func canSave(_ entry: SAAMCatalog.Entry) -> Bool {
        entry.width > 0 && entry.height > 0 && entry.width <= CatalogLibrary.maximumImagePixels / entry.height
    }

    /// nil unless the entry carries everything the published-credit and download rules need.
    static func reference(for entry: SAAMCatalog.Entry) -> WallpaperReference? {
        guard entry.artworkID > 0, !entry.idsID.isEmpty, entry.width > 0, entry.height > 0,
              let page = SAAMCatalog.recordLink(entry.artworkID),
              let original = SAAMCatalog.mirrorURL(entry.idsID),
              let preview = SAAMCatalog.deliveryURL(entry.idsID, maximum: SAAMCatalog.largeThumbnail),
              let thumbnail = SAAMCatalog.deliveryURL(entry.idsID, maximum: SAAMCatalog.smallThumbnail) else { return nil }
        let maker = entry.makers.first
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.saam.rawValue, wallpaperID: String(entry.artworkID),
            sourcePageURL: page, originalURL: original, previewURL: preview, thumbnailURL: thumbnail,
            width: entry.width, height: entry.height, uploader: maker, tags: entry.types, cachedLocalPath: nil,
            title: entry.title, sourceName: sourceName, license: "cc0", licenseVersion: "1.0", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: nil, credit: entry.credit, browseOnly: !canSave(entry)))
    }
}
