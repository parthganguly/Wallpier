import Foundation

// Nikolai Mamashev's four high-resolution backgrounds from the Morevna Project's own gallery
// (morevnaproject.org/anime/gallery/backgrounds/), as one dated, pinned snapshot.
//
// The gallery grants CC BY 4.0. These four item pages name the artist and link the original.
// The publisher supplies uncropped 600 and 1,024 pixel PNG renditions for browsing. The exact
// original and rendition URLs, lengths, dimensions, and SHA-256 digests were verified on 2026-12-07.

struct MorevnaCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .morevna
    let endpoint = URL(string: "https://morevnaproject.org/anime/gallery/backgrounds/")!
    static let host = "morevnaproject.org"
    let hosts: Set<String> = [MorevnaCatalogAdapter.host]

    static let snapshotDate = "2026-12-07"
    static let artist = "Nikolai Mamashev"
    static let creator = CatalogCreator(id: "nikolai-mamashev", name: artist)
    static let credit = "\(artist) · Morevna Project"
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let grantPage = URL(string: "https://morevnaproject.org/anime/gallery/")!
    static let snapshotDescription = "Searches Wallpier’s pinned \(snapshotDate) snapshot of four Morevna Project backgrounds by \(artist)"
    private static let uploads = "https://morevnaproject.org/wp-content/uploads/2024/03/"

    /// One reviewed work: its page slug, title, original file and the live-verified PNG facts.
    struct Work: Equatable {
        let slug: String
        let title: String
        let file: String
        let width: Int
        let height: Int
        let bytes: Int64
        /// Lowercase hex SHA-256 of the complete original. nil until a full live download has pinned it (development only).
        let sha256: String?
        var thumbnail: Rendition? = nil
        var preview: Rendition? = nil

        var id: String { slug }
        var isPinned: Bool { Self.isDigest(sha256) }
        static func isDigest(_ text: String?) -> Bool {
            guard let text else { return false }
            return text.count == 64 && text.allSatisfy { "0123456789abcdef".contains($0) }
        }
    }

    struct Rendition: Equatable {
        let file: String
        let bytes: Int64
        let sha256: String

        var url: URL { URL(string: uploads + file)! }
    }

    static func rendition(for url: URL) -> Rendition? {
        guard url.host?.lowercased() == host else { return nil }
        return reviewed.lazy.flatMap { [$0.thumbnail, $0.preview].compactMap { $0 } }
            .first { $0.url.absoluteString == url.absoluteString }
    }

    /// The manifest this adapter serves: the reviewed one, or a test's own pinned stand-in.
    let works: [Work]

    init(works: [Work] = MorevnaCatalogAdapter.reviewed) { self.works = works }

    /// In the publisher's order (Biker Bar 1 and 2, Laboratory, Ruins of a Scientific Institute).
    static let reviewed: [Work] = [
        Work(slug: "bar-burning-1", title: "Biker Bar (burning)-1", file: "bar-hq.png",
             width: 7550, height: 3072, bytes: 6_112_900, sha256: "5ac228161ce36ddc4846858f80d3186db5fd37ae4ba779ef31460391bc5c5c4e",
             thumbnail: Rendition(file: "bar-hq-600x244.png", bytes: 153_114,
                                  sha256: "c4bb76df0f3d8e89e42df7ff17c292fe6877f1a63d7c186e16ca785b8e22dff2"),
             preview: Rendition(file: "bar-hq-1024x417.png", bytes: 335_299,
                                  sha256: "48c6f60e5b0d90c1867db45a486cbf6fd372e44d8f33a93514b3aea0259cb877")),
        Work(slug: "bar-burning-2", title: "Biker Bar (burning)-2", file: "bar-top.png",
             width: 6474, height: 4005, bytes: 7_894_442, sha256: "b839894efad80ff4f5442fac0d85ee650da79a9922357ac374ea7a3ff0d73fb2",
             thumbnail: Rendition(file: "bar-top-600x371.png", bytes: 177_877,
                                  sha256: "d90de1481cb201526d00214c15e6e2d3364b82361840cb69f16f027490df1f3f"),
             preview: Rendition(file: "bar-top-1024x633.png", bytes: 414_436,
                                  sha256: "0b235d198f400d9e5c2fd4ea825347844665f2aea01b30ed149e888fbe7b5196")),
        Work(slug: "laboratory", title: "Laboratory", file: "lab.png",
             width: 4698, height: 2638, bytes: 3_667_745, sha256: "54e68303a3283dcbb235846af2e2e6ea16e0cf2ab411350294374f3e418428c5",
             thumbnail: Rendition(file: "lab-600x337.png", bytes: 165_534,
                                  sha256: "beac359a810295e95caf4b76e894e3c46a4400e858921a28a050f761fe984efe"),
             preview: Rendition(file: "lab-1024x575.png", bytes: 364_825,
                                  sha256: "38d6d166fda0ae53ea4e361fe3787ae7a710e02732f2bf35f2067d323a0faf10")),
        Work(slug: "ruins-of-a-scientific-research-institute-0", title: "Ruins of a Scientific Institute (0)", file: "134-fon-0.png",
             width: 2950, height: 1623, bytes: 1_618_606, sha256: "13b934d5c31e4ff6aaef2957dc489e5fd3649d6ac14205b592d7bfbcada53354",
             thumbnail: Rendition(file: "134-fon-0-600x330.png", bytes: 59_028,
                                  sha256: "76bee1d80c2d4d0b031f6e15298454eeca31718918c2f6c539c4ec8e85bd8fad"),
             preview: Rendition(file: "134-fon-0-1024x563.png", bytes: 136_696,
                                  sha256: "980c1fe630537bc75686e6f12dcb8fb3ee5a12413342ae336bff2da23704386d"))
    ]

    func entry(_ id: String) -> Work? { works.first { $0.id == id } }

    // MARK: Exact addresses

    static func sourcePage(for id: String) -> URL { URL(string: "https://morevnaproject.org/artwork/\(id)/")! }

    static func originalURL(for work: Work) -> URL { URL(string: uploads + work.file)! }

    static func reference(for work: Work) -> WallpaperReference {
        let page = sourcePage(for: work.id)
        let pinned = work.isPinned
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.morevna.rawValue, wallpaperID: work.id,
            sourcePageURL: page, originalURL: pinned ? originalURL(for: work) : page,
            previewURL: pinned ? work.preview?.url ?? page : page, thumbnailURL: pinned ? work.thumbnail?.url ?? page : page,
            width: work.width, height: work.height, uploader: artist, tags: ["background", "anime", "illustration"],
            cachedLocalPath: nil, title: work.title, license: "CC BY", licenseVersion: "4.0", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: creator, credit: credit, browseOnly: !pinned))
    }

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        // A creator pivot shows these works only for their one creator.
        let wanted = options.creator == nil || options.creator == Self.creator
        let matches = !wanted ? [] : works.map(Self.reference(for:)).filter { item in
            query.isEmpty || ([item.displayTitle, Self.artist, "Morevna Project"] + item.tags).contains { $0.localizedStandardContains(query) }
        }
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record, but only while the work's own page still credits the artist and links the exact original.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let work = entry(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let page: Data
        do {
            page = try await transport.bytes(from: Self.sourcePage(for: work.id), maximumBytes: 512_000, accept: "text/html", revalidate: true)
        } catch RemoteProviderError.httpStatus(404) {
            throw RemoteProviderError.notOpenAccess
        }
        guard let html = String(data: page, encoding: .utf8), Self.pageConfirms(html, work: work) else {
            throw RemoteProviderError.notOpenAccess
        }
        return Self.reference(for: work)
    }

    /// The page still names the artist (linked to his publisher page) and links this work's exact original.
    static func pageConfirms(_ html: String, work: Work) -> Bool {
        html.contains("href=\"\(originalURL(for: work).absoluteString)\"")
            && html.contains("href=\"https://morevnaproject.org/artist/nikolai-mamashev/\"")
            && html.contains(artist)
    }

    // MARK: Policy

    /// A work can only use its own exact original and rendered variants.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let work = entry(id), work.isPinned else { return false }
        if original { return url.absoluteString == Self.originalURL(for: work).absoluteString }
        return [work.thumbnail, work.preview].compactMap { $0 }.contains { $0.url.absoluteString == url.absoluteString }
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        entry(id) != nil && url.absoluteString == Self.sourcePage(for: id).absoluteString
    }

    func expectedSHA256(for id: String) -> String? {
        guard let work = entry(id), work.isPinned else { return nil }
        return work.sha256
    }

    func expectedByteCount(for id: String) -> Int64? { entry(id)?.bytes }

    /// The pinned file's exact length and type, on top of the library's SHA-256, decode and dimension checks.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let work = entry(reference.wallpaperID), work.isPinned, size == work.bytes,
              response.mimeType?.lowercased() == "image/png" else { throw RemoteProviderError.mediaRejected }
    }
}
