import Foundation

/// Artist Portfolios: a reviewed, in-code list of openly licensed works, each credited to the actual artist.
///
/// A work enters this list only after review of all of: the artist's own page, an explicit per-work license,
/// an exact original URL, and a SHA-256 checked against the baseline receipt. RSS, social posts and store
/// listings can suggest a work for review; they never grant anything. Search never touches the network.
/// A work is browse-only when its rights are clear but the file fails the technical receipt (size limits); a
/// smaller substitute is never presented as the original. If a file changes upstream the digest fails and the
/// work stays unavailable until it is reviewed again; the fix is a code change.
struct PortfolioCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .portfolios
    let endpoint = URL(string: "https://tysontan.com/gallery/")!
    let hosts: Set<String> = ["tysontan.com", "www.offirmo.net", "raw.githubusercontent.com", "naikomy.art", "files.silverwing.one"]

    /// Exact media identity and transfer bound for an audited publisher rendition.
    struct PreviewPin: Equatable {
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String
    }

    struct Record: Equatable {
        let id: String
        let title: String
        let artist: String
        /// Stable creator ID: the artist's own portfolio identity, never a commissioning party.
        let creatorID: String
        let artistURL: String
        /// The full credit line, including any commission or project role.
        let credit: String
        let page: String
        let license: String
        let licenseVersion = "4.0"
        let licenseURL: String
        let original: String
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String
        /// The artist's own preview JPEG, or the (small) original itself where none is published. With
        /// `explicitPreview` set it is a heavy preview that is pinned but never loaded automatically.
        let thumbnail: String
        let tags: [String]
        let browseOnly: Bool
        /// Set when `thumbnail` is a heavy publisher preview: the media policy then refuses it as a tile or
        /// automatic preview, and only a request for exactly this pin may fetch it (see `explicitPreview(forMedia:)`).
        /// Matching dimensions are not evidence that the preview is uncropped, so nothing here claims it.
        var explicitPreview: PreviewPin?
        var thumbnailPin: PreviewPin?
    }

    private static let bySA = "https://creativecommons.org/licenses/by-sa/4.0/"
    private static let by = "https://creativecommons.org/licenses/by/4.0/"
    private static let tan = "© Tyson Tan (钛山)"
    private static let tanWP = "https://tysontan.com/wp-content/uploads/"
    private static let sky = "https://raw.githubusercontent.com/endless-sky/endless-sky-high-dpi/4322c31fd6aeb5fb860d21deed4a3054b4d47ff0/images/scene/"
    private static let skyPage = "https://github.com/endless-sky/endless-sky-high-dpi/blob/4322c31fd6aeb5fb860d21deed4a3054b4d47ff0/images/scene/"

    private static func tanWork(_ id: String, _ title: String, page: String, original: String, width: Int, height: Int,
                                bytes: Int64, sha256: String, thumbnail: String, browseOnly: Bool = false) -> Record {
        Record(id: id, title: title, artist: "Tyson Tan", creatorID: "tysontan.com", artistURL: "https://tysontan.com",
               credit: tan, page: "https://tysontan.com/gallery/\(page)/", license: "CC BY-SA", licenseURL: bySA,
               original: tanWP + original, width: width, height: height, bytes: bytes, sha256: sha256,
               thumbnail: tanWP + thumbnail, tags: ["illustration"], browseOnly: browseOnly)
    }

    private static func gameScene(_ id: String, _ title: String, artist: String, creatorID: String, artistURL: String,
                                  file: String, height: Int, bytes: Int64, sha256: String) -> Record {
        let original = sky + file.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "@", with: "%40")
        return Record(id: id, title: title, artist: artist, creatorID: creatorID, artistURL: artistURL,
                      credit: "\(artist) · Endless Sky", page: skyPage + file.replacingOccurrences(of: " ", with: "%20"),
                      license: "CC BY-SA", licenseURL: bySA, original: original, width: 1080, height: height,
                      bytes: bytes, sha256: sha256, thumbnail: original, tags: ["game artwork"], browseOnly: false)
    }

    private static func towerWallpaper(_ slug: String, _ title: String, bytes: Int64, sha256: String,
                                       thumbnailBytes: Int64, thumbnailSHA: String) -> Record {
        let files = "https://files.silverwing.one/a_dragon_and_the_tower/assets/wallpapers/\(slug)/no_logo/"
        return Record(id: "dragon-tower-\(slug)", title: "\(title) · A Dragon and the Tower",
                      artist: "Sabra Naikomy", creatorID: "naikomy.art", artistURL: "https://naikomy.art/en/",
                      credit: "© 2026 Sabra Naikomy · A Dragon and the Tower",
                      page: "https://silverwing.one/pages/adatt.html", license: "CC BY-SA", licenseURL: bySA,
                      original: files + "4096x3072.png", width: 4096, height: 3072, bytes: bytes, sha256: sha256,
                      thumbnail: files + "640x480.png", tags: ["fantasy", "illustration"], browseOnly: false,
                      thumbnailPin: PreviewPin(width: 640, height: 480, bytes: thumbnailBytes, sha256: thumbnailSHA))
    }

    static let records: [Record] = [
        tanWork("waves", "Kiki Paints Over the Waves", page: "gallery-mascots/kiki-splash-2026",
                original: "electrichearts_20250824A_kiki_full.png", width: 10000, height: 5000, bytes: 10_010_587,
                sha256: "d887a4104d9fa4b233132205488c2d48990a4543212d4ac6ab74f2d1ededf6b9",
                thumbnail: "electrichearts_20250824A_kiki_4K-1024x512.jpg"),
        tanWork("parasol", "Kiki with a Parasol", page: "gallery-mascots/kiki-2021",
                original: "electrichearts_20201224A_kiki_c1.png", width: 10000, height: 5000, bytes: 24_991_166,
                sha256: "5cbbfbdf72854d3503aa16768c4c1cb91c37f152a4e18e0e7f1e90ca42dd9414",
                thumbnail: "electrichearts_20201224A_kiki_c_small-1024x512.jpg"),
        tanWork("canvas", "Kiki’s Unplanned Canvas Expansion (Complete)", page: "gallery-mascots/kiki-2024",
                original: "electric_final_20240506A_kiki_02_complete.png", width: 13500, height: 6750, bytes: 7_517_812,
                sha256: "d9277351fde268e7056e23218e900801482622e6c90bf75e4a97ac8f9227247d",
                thumbnail: "electric_final_20240506A_kiki_02_complete-1-1024x512.jpg", browseOnly: true),
        tanWork("libbie", "Libbie the Spirit Oryx ver.2025", page: "gallery-spirits/libbie-2025",
                original: "said_20251003A_libbie_00B_combined_full.png", width: 16000, height: 8800, bytes: 12_236_415,
                sha256: "4867b4f02d2b1fd01ff29e99e2440b1282c3e84d457154ede32152c6a1962826",
                thumbnail: "said_20251003A_libbie_00A_combined_small-1-1024x563.jpg", browseOnly: true),
        Record(id: "adventurers", title: "Adventurers", artist: "Albert Weand", creatorID: "artstation.com/aweand",
               artistURL: "https://www.artstation.com/aweand", credit: "Albert Weand · commission and creative input by Offirmo",
               page: "https://www.offirmo.net/open-source/adventurers-fantasy-illustration/", license: "CC BY", licenseURL: by,
               original: "https://www.offirmo.net/open-source/adventurers-fantasy-illustration/adventurers.png",
               width: 3840, height: 2160, bytes: 11_562_003,
               sha256: "fc4245eb51f6c6315730688714de24b44bcf6e82f2c30d6fb368938be7536e11",
               thumbnail: "https://www.offirmo.net/open-source/adventurers-fantasy-illustration/open-graph.jpg",
               tags: ["fantasy", "illustration"], browseOnly: false),
        gameScene("sagittarius a@2x", "Sagittarius A", artist: "Maximilian Korber", creatorID: "github.com/wrzlprnft",
                  artistURL: "https://github.com/wrzlprnft", file: "sagittarius a@2x.png", height: 608, bytes: 1_048_045,
                  sha256: "e01acdf700da8e8a72eb34b197db3fcf81c6b811cb9d7c49da3a4582a5bfd9b0"),
        gameScene("flivver crash@2x", "Flivver Crash", artist: "Daeridanii", creatorID: "github.com/Daeridanii1",
                  artistURL: "https://github.com/Daeridanii1", file: "flivver crash@2x.png", height: 660, bytes: 784_101,
                  sha256: "21f6d94a16ca7e46f8f5dd3978f8d9b71e195e0d4dcd03111ad99a83936f62df"),
        // The artist's own "Free stuff" page grants the 4096×3072 PNG under CC BY-SA 4.0 with this exact attribution
        // ("A dragon in the magic cave © 2023 by Sabra Naikomy"). Its only published preview is the 1500×1125,
        // 2.68 MB "demo" PNG, which is never fetched automatically. The original (13.6 MB) is downloaded only on Set/Save.
        Record(id: "dragon-cave", title: "A dragon in the magic cave", artist: "Sabra Naikomy", creatorID: "naikomy.art",
               artistURL: "https://naikomy.art/en/", credit: "© 2023 Sabra Naikomy",
               page: "https://naikomy.art/en/pages/free-stuff", license: "CC BY-SA", licenseURL: bySA,
               original: "https://naikomy.art/static/free_stuff/dragon_in_magic_cave_naikomy_4096x3072_CCBYSA4.png",
               width: 4096, height: 3072, bytes: 13_589_041,
               sha256: "06060abfa1a7b73b4d83ad8a334216ca1ac4869080b33253e2362cfae203bd72",
               thumbnail: "https://naikomy.art/en/static/illustration/dragon_in_magic_cave_naikomy_demo.png",
               tags: ["fantasy", "illustration"], browseOnly: false,
               explicitPreview: PreviewPin(
                   width: 1500, height: 1125, bytes: 2_682_830,
                   sha256: "c2d36abf6deb73a8cddad8519bf49b0bed8a59de52b430082c952aa067caf77a")),
        towerWallpaper("landscape_day", "Landscape Day", bytes: 10_091_708,
                       sha256: "1159652351c0adf79dc5582bf1f70e87dba7f1e510f86f19aefad319955ef90a",
                       thumbnailBytes: 388_615,
                       thumbnailSHA: "d0560ba64d0938d774e606624f2b813408b53cbe2fde1342461f720e6f928bca"),
        towerWallpaper("landscape_night", "Landscape Night", bytes: 12_637_416,
                       sha256: "317eb68e2fa23ab20adaadbef9052f1ade86fb495470263e98e07afcb59e35cc",
                       thumbnailBytes: 417_366,
                       thumbnailSHA: "30ee1e1f4469165080019588122cfe9c57e920b9d47b02c8ff13639e28bf8536"),
        towerWallpaper("solarscale_1", "Solarscale 1", bytes: 18_327_615,
                       sha256: "6fdaf659bbfea3abe6b238782e3a4b9b443abd290af5f5ab140328ea0b0a193d",
                       thumbnailBytes: 514_390,
                       thumbnailSHA: "2c84a600440f0448238f995c2807b2269959069aee210972b9c59d27a818eba4"),
        towerWallpaper("solarscale_2", "Solarscale 2", bytes: 17_385_645,
                       sha256: "7b3c8878abcc378c349332ef93769788e2559f03d760f0946897d4950d2608d4",
                       thumbnailBytes: 581_975,
                       thumbnailSHA: "d5836608992b929201ca4f07d8001eb11638c67e5740b0498b0647f5f332df5e")
    ]

    private static func record(_ id: String) -> Record? { records.first { $0.id == id } }

    /// The pin for a record's heavy publisher preview when `url` is exactly that preview, else nil. Only a deliberate
    /// preview request may use it; the tile and automatic preview paths never reach it (`allowsMedia` refuses it).
    static func explicitPreview(forMedia url: URL) -> PreviewPin? {
        records.first { $0.thumbnail == url.absoluteString }?.explicitPreview
    }

    static func automaticPreview(forMedia url: URL) -> PreviewPin? {
        guard url.host == "files.silverwing.one" else { return nil }
        return records.first { $0.thumbnail == url.absoluteString }?.thumbnailPin
    }

    static func artistURL(for id: String) -> URL? {
        record(id).flatMap { URL(string: $0.artistURL) }
    }

    static func reference(for record: Record) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: RemoteProviderID.portfolios.rawValue, wallpaperID: record.id,
            sourcePageURL: URL(string: record.page)!, originalURL: URL(string: record.original)!,
            previewURL: URL(string: record.thumbnail)!, thumbnailURL: URL(string: record.thumbnail)!,
            width: record.width, height: record.height, uploader: record.artist, tags: record.tags, cachedLocalPath: nil,
            title: record.title, license: record.license, licenseVersion: record.licenseVersion,
            licenseURL: URL(string: record.licenseURL)!,
            catalog: CatalogRecord(creator: CatalogCreator(id: record.creatorID, name: record.artist),
                                   credit: record.credit, browseOnly: record.browseOnly))
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        let matches = Self.records.filter { record in
            (options.creator.map { $0.id == record.creatorID } ?? true)
                && (query.isEmpty || [record.title, record.artist].contains { $0.localizedStandardContains(query) })
        }.map(Self.reference(for:))
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let record = Self.record(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return Self.reference(for: record)
    }

    // Each rule compares the exact reviewed string for that ID, so a shared host never opens up the rest of it.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let record = Self.record(id) else { return false }
        // A heavy preview is never a tile: with a pin set, the only media this policy allows is the original.
        if !original, record.explicitPreview != nil { return false }
        return url.absoluteString == (original ? record.original : record.thumbnail)
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let record = Self.record(id) else { return false }
        return url.absoluteString == record.page || url.absoluteString == record.artistURL
    }

    func expectedSHA256(for id: String) -> String? { Self.record(id)?.sha256 }

    func expectedByteCount(for id: String) -> Int64? {
        guard let record = Self.record(id), record.explicitPreview != nil || record.thumbnailPin != nil else { return nil }
        return record.bytes
    }
}
