import Foundation

// David Revoy's illustrations for Framasoft, from the creator-controlled Pepper&Carrot gallery
// (www.peppercarrot.com/en/artworks/framasoft.html), as a bounded, dated catalogue: the ten works the publisher lists
// for 2024 and 2025 (2024-11-19 ... 2025-04-28). Nothing outside that list, and nothing from the gallery root, is
// ever treated as licensed.
//
// Rights: each work's own viewer page states `"Title" by David Revoy, framasoft.org − CC-BY 4.0 − AI derivation
// prohibited`, linking the canonical CC BY 4.0 deed and the author's licence update. The credit therefore carries the
// author's name, the commissioning site and the AI-derivation notice; Wallpier only displays, sets and saves these
// pictures and never feeds them to any model.
//
// Media: the pinned `hi-res` JPEG is the original, at the exact pixel size the page publishes; the pinned `low-res`
// JPEG is the preview and thumbnail. Search uses this manifest only. Refresh re-reads the work's own page and
// requires every pinned fact (title, credit, licence, notice, date, size, both media addresses) to be unchanged.

struct RevoyFramasoftCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .revoyFramasoft
    let endpoint = URL(string: "https://www.peppercarrot.com/en/artworks/framasoft.html")!
    let hosts: Set<String> = ["www.peppercarrot.com"]

    static let artist = "David Revoy"
    static let creator = CatalogCreator(id: "david-revoy", name: artist)
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let credit = "\(artist) · framasoft.org · AI derivation prohibited"
    static let snapshotDescription = "Searches the ten David Revoy illustrations for Framasoft that Pepper&Carrot lists for 2024 and 2025"
    private static let site = "https://www.peppercarrot.com"
    private static let media = "\(site)/0_sources/0ther/framasoft"
    private static let noticeLink = "https://www.davidrevoy.com/article1178/license-update-ai-derivation-prohibited-on-all-my-art-lore-stories-and-comics"

    /// One reviewed work: the publisher's file stem (without `_by-David-Revoy`), title, creation date and original size.
    struct Work: Equatable {
        let stem: String
        let title: String
        let date: String
        let width: Int
        let height: Int

        var id: String { "\(stem)_by-David-Revoy" }
    }

    /// In the publisher's listing order, newest last; search shows the reverse.
    static let works = [
        Work(stem: "2024-11-19_01_20-ans", title: "01 20 ans", date: "2024-11-19", width: 7880, height: 4412),
        Work(stem: "2024-11-19_02_Coin-Coin-Bilan", title: "02 Coin Coin Bilan", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_03_Framamia-et-Lokas", title: "03 Framamia et Lokas", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_04_Framaspace-et-Paheko", title: "04 Framaspace et Paheko", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_05_Peertube-app", title: "05 Peertube app", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_06_Peertube_7", title: "06 Peertube 7", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_07_Envole", title: "07 Envole", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2025-04-15_Peertube_main", title: "Peertube main", date: "2025-04-15", width: 6160, height: 3465),
        Work(stem: "2025-04-15_Sepia-vector", title: "Sepia vector", date: "2025-04-15", width: 3840, height: 2160),
        Work(stem: "2025-04-28_Peertube_AMA", title: "Peertube AMA", date: "2025-04-28", width: 6160, height: 3465)
    ]

    static func work(_ id: String) -> Work? { works.first { $0.id == id } }

    // MARK: Exact addresses

    static func sourcePage(for id: String) -> URL { URL(string: "\(site)/en/viewer/framasoft__\(id).html")! }

    static func mediaURL(for id: String, original: Bool) -> URL {
        URL(string: "\(media)/\(original ? "hi-res" : "low-res")/\(id).jpg")!
    }

    static func reference(for work: Work) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: RemoteProviderID.revoyFramasoft.rawValue, wallpaperID: work.id,
            sourcePageURL: sourcePage(for: work.id), originalURL: mediaURL(for: work.id, original: true),
            previewURL: mediaURL(for: work.id, original: false), thumbnailURL: mediaURL(for: work.id, original: false),
            width: work.width, height: work.height, uploader: artist, tags: ["illustration", "Framasoft"],
            cachedLocalPath: nil, title: work.title, license: "CC BY", licenseVersion: "4.0", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: creator, credit: credit, dateText: work.date))
    }

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        // A creator pivot shows these works only for their one creator.
        let wanted = options.creator == nil || options.creator == Self.creator
        let matches = !wanted ? [] : Self.works.reversed().map(Self.reference(for:)).filter { item in
            query.isEmpty || ([item.displayTitle, Self.artist, item.catalog?.dateText ?? ""] + item.tags).contains { $0.localizedStandardContains(query) }
        }
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record, but only while the work's own page still states everything the pin relies on.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let work = Self.work(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let page: Data
        do {
            page = try await transport.bytes(from: Self.sourcePage(for: work.id), maximumBytes: 128_000, accept: "text/html", revalidate: true)
        } catch RemoteProviderError.httpStatus(404) {
            throw RemoteProviderError.notOpenAccess
        }
        guard let html = String(data: page, encoding: .utf8), Self.pageConfirms(html, work: work) else {
            throw RemoteProviderError.notOpenAccess
        }
        return Self.reference(for: work)
    }

    /// Every pinned fact, as the page words it. Whitespace is collapsed first, so only the text and addresses matter.
    static func pageConfirms(_ html: String, work: Work) -> Bool {
        let text = html.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let original = mediaURL(for: work.id, original: true).absoluteString
        let preview = mediaURL(for: work.id, original: false).absoluteString
        let expected = [
            "<a href=\"\(original)\"> <img title=\"\(work.title) by \(artist)\" src=\"\(preview)\"/>",
            "<a href=\"\(sourcePage(for: work.id).absoluteString)\">\"\(work.title)\"</a> by \(artist), <a href=\"https://framasoft.org\">framasoft.org</a>"
                + " − <a href=\"\(licenseURL.absoluteString)deed.en\">CC-BY 4.0</a>"
                + " − <a href=\"\(noticeLink)\">AI derivation prohibited</a><br/>",
            "Created on: \(work.date) − <a href=\"\(original)\"> Download the high resolution picture, \(work.width)x\(work.height)px,"
        ]
        return expected.allSatisfy { text.contains($0) }
    }

    // MARK: Policy

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        Self.work(id) != nil && url.absoluteString == Self.mediaURL(for: id, original: original).absoluteString
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.work(id) != nil && url.absoluteString == Self.sourcePage(for: id).absoluteString
    }
}
