import Foundation

// A pinned snapshot of artwork from the Morevna Project’s CC BY 4.0 gallery.
// Each item credits its artist and links a full-size published raster. The gallery supplies
// separate, bounded renditions for browsing while the complete files retain their exact bytes.

struct MorevnaCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .morevna
    let endpoint = URL(string: "https://morevnaproject.org/anime/gallery/")!
    static let host = "morevnaproject.org"
    let hosts: Set<String> = [MorevnaCatalogAdapter.host]

    static let snapshotDate = "2026-12-10"
    static let artist = "Nikolai Mamashev"
    static let creator = CatalogCreator(id: "nikolai-mamashev", name: artist)
    static let illustrator = CatalogCreator(id: "anastasia-mayzhegisheva", name: "Anastasia Mayzhegisheva")
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let grantPage = URL(string: "https://morevnaproject.org/anime/gallery/")!
    static let snapshotDescription = "Searches Wallpier’s reviewed Morevna Project backgrounds and character illustrations"
    private static let uploads = "https://morevnaproject.org/wp-content/uploads/"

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
        var creator = MorevnaCatalogAdapter.creator
        var tags = ["background", "anime", "illustration"]
        var creditedPost: URL? = nil

        var mimeType: String { file.hasSuffix(".png") ? "image/png" : "image/jpeg" }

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
        var mimeType: String { file.hasSuffix(".png") ? "image/png" : "image/jpeg" }
    }

    static func rendition(for url: URL) -> Rendition? {
        guard url.host?.lowercased() == host else { return nil }
        return reviewed.lazy.flatMap { [$0.thumbnail, $0.preview].compactMap { $0 } }
            .first { $0.url.absoluteString == url.absoluteString }
    }

    /// The manifest this adapter serves: the reviewed one, or a test's own pinned stand-in.
    let works: [Work]

    init(works: [Work] = MorevnaCatalogAdapter.reviewed) { self.works = works }

    /// Preserve the original background order and append reviewed character illustration.
    static let reviewed: [Work] = [
        Work(slug: "bar-burning-1", title: "Biker Bar (burning)-1", file: "2024/03/bar-hq.png",
             width: 7550, height: 3072, bytes: 6_112_900, sha256: "5ac228161ce36ddc4846858f80d3186db5fd37ae4ba779ef31460391bc5c5c4e",
             thumbnail: Rendition(file: "2024/03/bar-hq-600x244.png", bytes: 153_114,
                                  sha256: "c4bb76df0f3d8e89e42df7ff17c292fe6877f1a63d7c186e16ca785b8e22dff2"),
             preview: Rendition(file: "2024/03/bar-hq-1024x417.png", bytes: 335_299,
                                  sha256: "48c6f60e5b0d90c1867db45a486cbf6fd372e44d8f33a93514b3aea0259cb877")),
        Work(slug: "bar-burning-2", title: "Biker Bar (burning)-2", file: "2024/03/bar-top.png",
             width: 6474, height: 4005, bytes: 7_894_442, sha256: "b839894efad80ff4f5442fac0d85ee650da79a9922357ac374ea7a3ff0d73fb2",
             thumbnail: Rendition(file: "2024/03/bar-top-600x371.png", bytes: 177_877,
                                  sha256: "d90de1481cb201526d00214c15e6e2d3364b82361840cb69f16f027490df1f3f"),
             preview: Rendition(file: "2024/03/bar-top-1024x633.png", bytes: 414_436,
                                  sha256: "0b235d198f400d9e5c2fd4ea825347844665f2aea01b30ed149e888fbe7b5196")),
        Work(slug: "laboratory", title: "Laboratory", file: "2024/03/lab.png",
             width: 4698, height: 2638, bytes: 3_667_745, sha256: "54e68303a3283dcbb235846af2e2e6ea16e0cf2ab411350294374f3e418428c5",
             thumbnail: Rendition(file: "2024/03/lab-600x337.png", bytes: 165_534,
                                  sha256: "beac359a810295e95caf4b76e894e3c46a4400e858921a28a050f761fe984efe"),
             preview: Rendition(file: "2024/03/lab-1024x575.png", bytes: 364_825,
                                  sha256: "38d6d166fda0ae53ea4e361fe3787ae7a710e02732f2bf35f2067d323a0faf10")),
        Work(slug: "ruins-of-a-scientific-research-institute-0", title: "Ruins of a Scientific Institute (0)", file: "2024/03/134-fon-0.png",
             width: 2950, height: 1623, bytes: 1_618_606, sha256: "13b934d5c31e4ff6aaef2957dc489e5fd3649d6ac14205b592d7bfbcada53354",
             thumbnail: Rendition(file: "2024/03/134-fon-0-600x330.png", bytes: 59_028,
                                  sha256: "76bee1d80c2d4d0b031f6e15298454eeca31718918c2f6c539c4ec8e85bd8fad"),
             preview: Rendition(file: "2024/03/134-fon-0-1024x563.png", bytes: 136_696,
                                  sha256: "980c1fe630537bc75686e6f12dcb8fb3ee5a12413342ae336bff2da23704386d")),
        Work(slug: "inner-light", title: "Inner Light", file: "2018/01/2018-01-05.png",
             width: 2169, height: 1792, bytes: 4_006_964,
             sha256: "781ee670d42f8b527116c99d913f00832d0f8fdebc607d2a084f7cb8fa35c4eb",
             thumbnail: Rendition(file: "2018/01/2018-01-05-300x248.png", bytes: 66_006,
                                  sha256: "36a357537903ca10415cc8734b7caafcf0fb00b0da9c74227246773856e98f1a"),
             preview: Rendition(file: "2018/01/2018-01-05-1024x846.png", bytes: 697_213,
                                  sha256: "0b676c37cf94d45d20664eaa6c11ed39b2d6897c19c120f5bbc2ce7b3324909a"),
             creator: illustrator, tags: ["artworks", "anime", "illustration", "Marya Morevna"]),
        Work(slug: "truth", title: "Truth", file: "2021/05/morevna-05.10.png",
             width: 3000, height: 1515, bytes: 2_488_811,
             sha256: "871427199c9b1d20113dbeafa7042d330563dce2392550a2222c87783b15c5e9",
             thumbnail: Rendition(file: "2021/05/morevna-05.10-300x152.png", bytes: 34_079,
                                  sha256: "2bad052073b59948797822523a0225da8c951a85b98ed4324ffe162bddd7dff2"),
             preview: Rendition(file: "2021/05/morevna-05.10-1024x517.png", bytes: 265_191,
                                  sha256: "6d89bedab8df9095d5af69e55d3f9961bd7e364d88eee529bc3e4fa2546c4243"),
             creator: illustrator, tags: ["artworks", "anime", "illustration", "Marya Morevna"]),
        Work(slug: "morevna-evening", title: "Morevna Evening", file: "2019/01/2019-01-13.png",
             width: 1325, height: 1479, bytes: 834_668,
             sha256: "02be6dc68acde859c9abf1b8db8f42776c4364910994c9b92550d466c166db1f",
             thumbnail: Rendition(file: "2019/01/2019-01-13-269x300.png", bytes: 54_653,
                                  sha256: "df40bc3556fb52039467b5b8663ae148493b0933980c93ff4d554df200bf2f44"),
             preview: Rendition(file: "2019/01/2019-01-13-917x1024.png", bytes: 406_254,
                                  sha256: "b816249908b6e9227f5a9d8775a2cb3e4698eb73c0223bd1b0295294c04e1db3"),
             creator: illustrator, tags: ["artworks", "anime", "illustration", "Marya Morevna"]),
        Work(slug: "two-souls", title: "Two souls", file: "2021/02/02-03-m.jpg",
             width: 2375, height: 2479, bytes: 477_005,
             sha256: "b01bc3f47131fcba266b6bcda01750797275012ede98c9c70d87e6e48f43b4f7",
             thumbnail: Rendition(file: "2021/02/02-03-m-287x300.jpg", bytes: 20_975,
                                  sha256: "e8bec19f06f6da06e0660ce4c73fb8fef5e2f7b5b96eb87fba5d10cdba570ed4"),
             preview: Rendition(file: "2021/02/02-03-m-981x1024.jpg", bytes: 80_332,
                                  sha256: "e1606026db9464c3e40e239bb64b213342ffae6a9edb64f9a3e461d04debdcb3"),
             creator: illustrator, tags: ["artworks", "anime", "illustration", "Marya Morevna", "Ivan Tsarevich"]),
        Work(slug: "sorry", title: "Sorry", file: "2017/07/2017-07-13-1.png",
             width: 3000, height: 2000, bytes: 6_751_347,
             sha256: "e58481de7e609c802a0742c2b08c48557b83bfaf638b2de9e0e2b9e8d63d2192",
             thumbnail: Rendition(file: "2017/07/2017-07-13-1-300x200.png", bytes: 87_502,
                                  sha256: "bbb79e5e75fb3da57d6c1704b38e63f0a4277f90875fd91194ebf031f967394c"),
             preview: Rendition(file: "2017/07/2017-07-13-1-1024x683.png", bytes: 682_417,
                                sha256: "c36d072c65f482212168b47bf5d0dffc15bb38e017f38a318c319fa3a2db631d"),
             creator: illustrator, tags: ["artworks", "anime", "illustration"],
             creditedPost: URL(string: "https://morevnaproject.org/2017/07/19/new-artwork-sorry/")!),
        Work(slug: "eleanora", title: "Eleanora", file: "2018/02/2018-02-03-ele.png",
             width: 1693, height: 1501, bytes: 3_397_350,
             sha256: "9d467eb72c818bf264c9fa8c3eca679bcec5717262214ea911ec5b140916c330",
             thumbnail: Rendition(file: "2018/02/2018-02-03-ele-300x266.png", bytes: 127_327,
                                  sha256: "3a988c16a28926c03a31d5097fef52ba9ceae69a783e524dab20a112823788d1"),
             preview: Rendition(file: "2018/02/2018-02-03-ele-1024x908.png", bytes: 1_100_225,
                                sha256: "0601695ef7c27ab8d4c9167be06304f271a51f41353c4d43990abbab53b3f835"),
             creator: illustrator, tags: ["artworks", "anime", "illustration", "Sister-Priestess"],
             creditedPost: URL(string: "https://morevnaproject.org/2018/02/04/new-artwork-eleanora-2/")!),
        Work(slug: "lubov-in-love", title: "Lubov’ in Love", file: "2017/08/2017-08-23.png",
             width: 2355, height: 2073, bytes: 2_711_299,
             sha256: "42f01100a8d0efc795c4623933fa075c06a94c1aa68c88a897954f10fd195de5",
             thumbnail: Rendition(file: "2017/08/2017-08-23-300x264.png", bytes: 98_451,
                                  sha256: "048ccdd20035caaeb26f36a521eee8b657a70bfe30520474a8ee3f3bd75b745f"),
             preview: Rendition(file: "2017/08/2017-08-23-1024x901.png", bytes: 622_084,
                                sha256: "ddcdfe5f4749f70b371aefcfd64e52de0ea4143e543463cd1ae46eb423afafa1"),
             creator: illustrator, tags: ["artworks", "anime", "illustration"],
             creditedPost: URL(string: "https://morevnaproject.org/2017/08/30/new-artwork-lubov-love/")!),
        Work(slug: "cold-autumn", title: "Cold autumn", file: "2016/11/2016-11-02-mechanic-2.png",
             width: 1100, height: 1567, bytes: 1_686_245,
             sha256: "f26d19bc1e2c05420bccc3efed19e31c6bca0c9c68ccf19da466bea92f36d0ed",
             thumbnail: Rendition(file: "2016/11/2016-11-02-mechanic-2-211x300.png", bytes: 80_088,
                                  sha256: "dce01df434578c820731d0549d9360861990fdbda6d3d6ba5f345a330e67cbfe"),
             preview: Rendition(file: "2016/11/2016-11-02-mechanic-2-768x1094.png", bytes: 790_245,
                                sha256: "b79400e26f999cdee9a58f0b537f5a005831e2a92764f2f918249735095464ad"),
             creator: illustrator, tags: ["artworks", "anime", "illustration"],
             creditedPost: URL(string: "https://morevnaproject.org/2016/11/20/cold-autumn/")!)
    ]

    func entry(_ id: String) -> Work? { works.first { $0.id == id } }

    // MARK: Exact addresses

    static func sourcePage(for work: Work) -> URL {
        work.creditedPost ?? URL(string: "https://morevnaproject.org/artwork/\(work.id)/")!
    }

    static func originalURL(for work: Work) -> URL { URL(string: uploads + work.file)! }

    static func reference(for work: Work) -> WallpaperReference {
        let page = sourcePage(for: work)
        let pinned = work.isPinned
        let creditName = work.creditedPost == nil ? work.creator.name : "Anastasia Majzhegisheva"
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.morevna.rawValue, wallpaperID: work.id,
            sourcePageURL: page, originalURL: pinned ? originalURL(for: work) : page,
            previewURL: pinned ? work.preview?.url ?? page : page, thumbnailURL: pinned ? work.thumbnail?.url ?? page : page,
            width: work.width, height: work.height, uploader: work.creator.name, tags: work.tags,
            cachedLocalPath: nil, title: work.title, license: "CC BY", licenseVersion: "4.0", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: work.creator, credit: "\(creditName) · Morevna Project", browseOnly: !pinned))
    }

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        let matches = works.filter { work in
            guard options.creator == nil || work.creator.id == options.creator?.id else { return false }
            return query.isEmpty || ([work.title, work.creator.name, "Morevna Project"] + work.tags).contains {
                $0.localizedStandardContains(query)
            }
        }.map(Self.reference(for:))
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
            page = try await transport.bytes(from: Self.sourcePage(for: work), maximumBytes: 512_000, accept: "text/html", revalidate: true)
        } catch RemoteProviderError.httpStatus(404) {
            throw RemoteProviderError.notOpenAccess
        }
        guard let html = String(data: page, encoding: .utf8), Self.pageConfirms(html, work: work) else {
            throw RemoteProviderError.notOpenAccess
        }
        return Self.reference(for: work)
    }

    /// The original link and the artist must still be present on the same work's publisher page.
    static func pageConfirms(_ html: String, work: Work) -> Bool {
        guard html.contains("href=\"\(originalURL(for: work).absoluteString)\"") else { return false }
        if work.creditedPost != nil {
            // The older posts use the publisher's alternate spelling and state the deed in the post.
            return html.contains("Artwork by Anastasia Majzhegisheva (Morevna Project).")
                && html.contains("Creative Commons Attribution 4.0")
        }
        return html.contains("href=\"https://morevnaproject.org/artist/\(work.creator.id)/\"")
            && html.contains(work.creator.name)
    }

    // MARK: Policy

    /// A work can only use its own exact original and rendered variants.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let work = entry(id), work.isPinned else { return false }
        if original { return url.absoluteString == Self.originalURL(for: work).absoluteString }
        return [work.thumbnail, work.preview].compactMap { $0 }.contains { $0.url.absoluteString == url.absoluteString }
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let work = entry(id) else { return false }
        return url.absoluteString == Self.sourcePage(for: work).absoluteString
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
              response.mimeType?.lowercased() == work.mimeType else { throw RemoteProviderError.mediaRejected }
    }
}
