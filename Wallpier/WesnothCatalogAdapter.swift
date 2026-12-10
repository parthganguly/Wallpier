import Foundation

// Eight Battle for Wesnoth story landscapes, as one pinned snapshot of the project's own repository.
//
// These JPEGs are the last checked-in versions before the official WebP conversion.
// Each image is small enough to use through the same exact, bounded route for browsing
// and for the original. The later EXIF update records the artist and GPL-2.0-or-later.

struct WesnothCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .wesnoth
    let endpoint = URL(string: "https://github.com/wesnoth/wesnoth/tree/\(WesnothCatalogAdapter.commit)/data/core/images/story")!
    static let host = "raw.githubusercontent.com"
    let hosts: Set<String> = [WesnothCatalogAdapter.host]

    static let commit = "d865cd6aba70022767c904b427e95e40f51883e1"
    static let project = "Battle for Wesnoth"
    static let copyrightPage = URL(string: "https://wiki.wesnoth.org/Wesnoth:Copyrights")!
    static let tags = ["game artwork", "landscape"]
    static let licenseURL = URL(string: "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html")!
    static let snapshotDescription = "Searches Wallpier’s pinned snapshot of eight \(project) landscapes"
    private static let storyPath = "data/core/images/story/"

    static let rotival = CatalogCreator(id: "wesnoth:emilien-rotival", name: "Emilien Rotival (LordBob)")
    static let polikeit = CatalogCreator(id: "wesnoth:kathrin-polikeit", name: "Kathrin Polikeit (Kitty)")

    /// One reviewed file: its verified size, pixels and digests at the pinned commit.
    struct Work: Equatable {
        /// The file stem, e.g. `landscape-castle`.
        let id: String
        let file: String
        let title: String
        let creator: CatalogCreator
        let width: Int
        let height: Int
        /// Exact length; also the bound for any transfer of this media.
        let bytes: Int64
        /// Git blob SHA-1 from the repository listing, kept in the record for original validation.
        let blobSHA1: String
        let sha256: String

        /// The one pinned address, used as original, preview and thumbnail.
        var mediaURL: URL {
            URL(string: "https://raw.githubusercontent.com/wesnoth/wesnoth/\(WesnothCatalogAdapter.commit)/\(WesnothCatalogAdapter.storyPath)\(file)")!
        }
        var pageURL: URL {
            URL(string: "https://github.com/wesnoth/wesnoth/blob/\(WesnothCatalogAdapter.commit)/\(WesnothCatalogAdapter.storyPath)\(file)")!
        }
    }

    /// Pinned order: the first three keep their original positions; later additions follow, alphabetical by file.
    static let reviewed: [Work] = [
        Work(id: "landscape-castle", file: "landscape-castle.jpg", title: "Castle Landscape", creator: polikeit,
             width: 1300, height: 970, bytes: 377_987, blobSHA1: "632111782c635e573e6bce5862103e2e9eabb521",
             sha256: "4b0123c6033dec7dce26e6ac83eafa2c59807cf8eaaec57351ee67b175d83f7b"),
        Work(id: "landscape-hills-01", file: "landscape-hills-01.jpg", title: "Hills Landscape", creator: rotival,
             width: 1280, height: 960, bytes: 221_387, blobSHA1: "35b7137173e7183c36a6161d9a5389b90ba85529",
             sha256: "f5edfb8479c66082ff5c3f4473dac5a63c480f13d7b35539b37facc53c316993"),
        Work(id: "landscape-mountains-01", file: "landscape-mountains-01.jpg", title: "Mountains Landscape", creator: rotival,
             width: 1280, height: 960, bytes: 199_276, blobSHA1: "cad1348d613db976255d85d9d494bbbcebb14c81",
             sha256: "8c246e2e08255ff1f634f91fe82dc760e7c56dd7be233cb9966dc752b6ff0d63"),
        Work(id: "landscape-bridge", file: "landscape-bridge.jpg", title: "Bridge Landscape", creator: polikeit,
             width: 1300, height: 970, bytes: 268_573, blobSHA1: "2bce5c1f962e7e97fc762f8d60b2653577f34479",
             sha256: "8343320e99c338ae89a35d71b975039b91c7e4bdf7fe51f3689b9a898ed0c153"),
        Work(id: "landscape-coast", file: "landscape-coast.jpg", title: "Coast Landscape", creator: rotival,
             width: 1280, height: 960, bytes: 222_232, blobSHA1: "3a6d221870707d7176b939fcdf645fed75add792",
             sha256: "2ac2c0657ade6d26299f60434a8d7c18ff7bc4531c89e7bfbebf017176e4bf7c"),
        Work(id: "landscape-hills-02", file: "landscape-hills-02.jpg", title: "Hills Landscape 2", creator: rotival,
             width: 1280, height: 960, bytes: 236_762, blobSHA1: "db2c5ed1a1d0ff0727ce364c6d93403ec3868f19",
             sha256: "a868d3988bc00d9e418058e86e5a038153cf9eff5fa80863332a1647f1725be2"),
        Work(id: "landscape-mountains-03", file: "landscape-mountains-03.jpg", title: "Mountains Landscape 3", creator: rotival,
             width: 1280, height: 960, bytes: 161_635, blobSHA1: "5372af03ddc91f4e0e9877d3588dbbddf34d87cf",
             sha256: "53f43ae61e753ccfd100c5c3f0ff5462798076613d6f030bfb8d5923f148f8b2"),
        Work(id: "landscape-plain", file: "landscape-plain.jpg", title: "Plain Landscape", creator: polikeit,
             width: 1300, height: 970, bytes: 231_792, blobSHA1: "350c0efb422d7c416e8f40cc7afd9aea66ebda0a",
             sha256: "325a40d4d1c7645176db660f5f3bbfc6dc8d72f2be1815bc200df98858e66ea8")
    ]

    /// The manifest this adapter serves: the reviewed one, or a test's own stand-in.
    let works: [Work]

    init(works: [Work] = WesnothCatalogAdapter.reviewed) { self.works = works }

    func entry(_ id: String) -> Work? { works.first { $0.id == id } }

    /// Typed media lookup for routing: the reviewed work whose exact pinned address is `url`, else nil.
    /// Its `bytes` bound any transfer of that address (thumbnail or original).
    static func reviewedWork(forMedia url: URL) -> Work? {
        guard url.host?.lowercased() == host else { return nil }
        return reviewed.first { $0.mediaURL.absoluteString == url.absoluteString }
    }

    static func ownsMediaPath(_ url: URL) -> Bool {
        url.host?.lowercased() == host && url.path.hasPrefix("/wesnoth/wesnoth/")
    }

    static func credit(for work: Work) -> String { "\(work.creator.name) · \(project) (GPL-2.0-or-later)" }

    static func reference(for work: Work) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: RemoteProviderID.wesnoth.rawValue, wallpaperID: work.id,
            sourcePageURL: work.pageURL, originalURL: work.mediaURL, previewURL: work.mediaURL, thumbnailURL: work.mediaURL,
            width: work.width, height: work.height, uploader: work.creator.name, tags: tags,
            cachedLocalPath: nil, title: work.title, license: "GPL", licenseVersion: "2.0 or later", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: work.creator, credit: credit(for: work), gitBlobSHA1: work.blobSHA1))
    }

    // MARK: Search and refresh (no network)

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        let matches = works.filter { work in
            (options.creator.map { $0 == work.creator } ?? true)
                && (query.isEmpty || ([work.title, work.creator.name, Self.project] + Self.tags).contains { $0.localizedStandardContains(query) })
        }.map(Self.reference(for:))
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record for a manifest work. The commit is immutable, so there is nothing to ask the network.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let work = entry(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return Self.reference(for: work)
    }

    // MARK: Policy

    /// Only the work's own pinned address, exactly. Original, preview and thumbnail are the same file by approval.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        entry(id).map { $0.mediaURL.absoluteString == url.absoluteString } ?? false
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        entry(id).map { $0.pageURL.absoluteString == url.absoluteString } ?? false
    }

    func expectedSHA256(for id: String) -> String? { entry(id)?.sha256 }

    func expectedByteCount(for id: String) -> Int64? { entry(id)?.bytes }

    /// Exact JPEG type and length, the record's own Git blob, and JPEG start and end markers read from disk.
    /// The library then checks the SHA-256, the decoded dimensions and the blob hash of the whole file.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let work = entry(reference.wallpaperID), reference.catalog?.gitBlobSHA1 == work.blobSHA1,
              size == work.bytes, response.mimeType?.lowercased() == "image/jpeg",
              Self.hasJPEGMarkers(file) else { throw RemoteProviderError.mediaRejected }
    }

    /// FF D8 FF at the start and FF D9 at the very end, from the first three and last two bytes only.
    static func hasJPEGMarkers(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 3), head == Data([0xFF, 0xD8, 0xFF]),
              let end = try? handle.seekToEnd(), end >= 5,
              (try? handle.seek(toOffset: end - 2)) != nil,
              let tail = try? handle.read(upToCount: 2) else { return false }
        return tail == Data([0xFF, 0xD9])
    }
}
