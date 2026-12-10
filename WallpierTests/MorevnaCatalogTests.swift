import Foundation
import ImageIO
import XCTest
@testable import Wallpier

extension WallpierTests {
    private static let morevnaUploads = "https://morevnaproject.org/wp-content/uploads/2024/03/"
    private static let morevnaBackgroundIDs = ["bar-burning-1", "bar-burning-2", "laboratory", "ruins-of-a-scientific-research-institute-0"]
    private static let morevnaArtworkIDs = ["inner-light", "truth", "morevna-evening", "two-souls"]
    private static let morevnaPostIDs = ["sorry", "eleanora", "lubov-in-love", "cold-autumn"]
    private static let morevnaIDs = morevnaBackgroundIDs + morevnaArtworkIDs + morevnaPostIDs

    /// A real PNG, so a stand-in manifest can pin its true length and digest without any network.
    private static func morevnaPNG(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let png = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return png as Data
    }

    /// A pinned stand-in for the first reviewed work, built from `data`.
    private static func morevnaPinned(_ data: Data, file: URL, width: Int = 64, height: Int = 32) throws -> MorevnaCatalogAdapter.Work {
        try data.write(to: file)
        let reviewed = MorevnaCatalogAdapter.reviewed[0]
        return MorevnaCatalogAdapter.Work(slug: reviewed.slug, title: reviewed.title, file: reviewed.file, width: width, height: height,
                                          bytes: Int64(data.count), sha256: try WallpaperHistoryStore.sha256(of: file))
    }

    private static func morevnaResponse(_ work: MorevnaCatalogAdapter.Work, type: String) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: MorevnaCatalogAdapter.originalURL(for: work), statusCode: 200, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": type]))
    }

    func testMorevnaPinsTheFourVerifiedOriginalsWithRetainedArtistAndLicence() throws {
        let works = MorevnaCatalogAdapter.reviewed.filter { $0.creator == MorevnaCatalogAdapter.creator }
        XCTAssertEqual(works.map(\.id), Self.morevnaBackgroundIDs, "previous background order")
        XCTAssertEqual(works.map { [$0.width, $0.height] }, [[7550, 3072], [6474, 4005], [4698, 2638], [2950, 1623]])
        XCTAssertEqual(works.map(\.bytes), [6_112_900, 7_894_442, 3_667_745, 1_618_606])
        XCTAssertEqual(works.map(\.file), ["2024/03/bar-hq.png", "2024/03/bar-top.png", "2024/03/lab.png", "2024/03/134-fon-0.png"])
        for work in works {
            let reference = MorevnaCatalogAdapter.reference(for: work)
            XCTAssertEqual(reference.sourcePageURL.absoluteString, "https://morevnaproject.org/artwork/\(work.id)/")
            XCTAssertEqual(reference.uploader, "Nikolai Mamashev")
            XCTAssertEqual(reference.catalog?.creator, CatalogCreator(id: "nikolai-mamashev", name: "Nikolai Mamashev"))
            XCTAssertEqual(reference.catalog?.credit, "Nikolai Mamashev · Morevna Project")
            XCTAssertEqual(reference.licenseDescription, "CC BY 4.0")
            XCTAssertEqual(reference.licenseURL?.absoluteString, "https://creativecommons.org/licenses/by/4.0/")
            XCTAssertEqual([reference.width, reference.height], [work.width, work.height])
            XCTAssertNotNil(CatalogLibrary.licensePage(for: reference))
            // Inside the library's own original limits, so a verified file is never refused for size.
            XCTAssertEqual(work.sha256?.count, 64)
            XCTAssertTrue(CatalogLibrary.canUse(reference))
            XCTAssertLessThanOrEqual(work.bytes, CatalogLibrary.maximumOriginalBytes)
            XCTAssertLessThanOrEqual(work.width * work.height, CatalogLibrary.maximumImagePixels)
        }
        XCTAssertEqual(MorevnaCatalogAdapter.originalURL(for: works[0]).absoluteString, Self.morevnaUploads + "bar-hq.png")
        // The castle PNGs (small renditions) and the uncredited Ruined City entries are never part of the manifest.
        for excluded in ["morevnas-castle-day", "morevnas-castle-night", "r", "ruined-city"] {
            XCTAssertNil(MorevnaCatalogAdapter().entry(excluded), excluded)
        }
        XCTAssertEqual(MorevnaCatalogAdapter().hosts, ["morevnaproject.org"])
    }

    func testMorevnaIllustrationsHaveSeparateCreatorAndPinnedRasterTypes() throws {
        let adapter = MorevnaCatalogAdapter()
        let illustrations = adapter.works.filter { $0.creator == MorevnaCatalogAdapter.illustrator }
        XCTAssertEqual(illustrations.map(\.id), Self.morevnaArtworkIDs + Self.morevnaPostIDs)
        XCTAssertEqual(illustrations.map(\.mimeType), ["image/png", "image/png", "image/png", "image/jpeg", "image/png", "image/png", "image/png", "image/png"])
        for work in illustrations {
            let ref = MorevnaCatalogAdapter.reference(for: work)
            let spelling = work.creditedPost == nil ? "Mayzhegisheva" : "Majzhegisheva"
            XCTAssertEqual(ref.catalog?.credit, "Anastasia \(spelling) · Morevna Project")
            XCTAssertEqual(ref.licenseDescription, "CC BY 4.0")
            XCTAssertTrue(CatalogLibrary.canUse(ref))
            XCTAssertEqual(work.thumbnail?.mimeType, work.mimeType)
            XCTAssertEqual(work.preview?.mimeType, work.mimeType)
            XCTAssertFalse(adapter.allowsMedia(ref.originalURL, id: work.id, original: false))
        }
        let twoSouls = try XCTUnwrap(adapter.entry("two-souls"))
        let refs = MorevnaCatalogAdapter.reference(for: twoSouls)
        let original = MorevnaCatalogAdapter.originalURL(for: twoSouls)
        let exactPage = """
            <a href="https://morevnaproject.org/artist/anastasia-mayzhegisheva/">Anastasia Mayzhegisheva</a>
            <a href="\(original.absoluteString)">Image</a>
            """
        XCTAssertTrue(MorevnaCatalogAdapter.pageConfirms(exactPage, work: twoSouls))
        XCTAssertFalse(MorevnaCatalogAdapter.pageConfirms(exactPage.replacingOccurrences(of: "anastasia-mayzhegisheva",
                                                                                        with: "nikolai-mamashev"), work: twoSouls))
        XCTAssertNotEqual(refs.originalURL, refs.thumbnailURL)
        let sorry = try XCTUnwrap(adapter.entry("sorry"))
        let source = try XCTUnwrap(sorry.creditedPost)
        XCTAssertEqual(source.absoluteString, "https://morevnaproject.org/2017/07/19/new-artwork-sorry/")
        XCTAssertTrue(adapter.allowsPage(source, id: sorry.id))
        XCTAssertFalse(adapter.allowsPage(source, id: "eleanora"))
        let post = """
            <a href="\(MorevnaCatalogAdapter.originalURL(for: sorry).absoluteString)">Image</a>
            <p>Artwork by Anastasia Majzhegisheva (Morevna Project).</p>
            <p>License: Creative Commons Attribution 4.0.</p>
            """
        XCTAssertTrue(MorevnaCatalogAdapter.pageConfirms(post, work: sorry))
        XCTAssertFalse(MorevnaCatalogAdapter.pageConfirms(post.replacingOccurrences(of: "4.0", with: "3.0"), work: sorry))
        XCTAssertFalse(MorevnaCatalogAdapter.pageConfirms(post, work: try XCTUnwrap(adapter.entry("eleanora"))))
        // Each later post is its own exact page, with no inferred character tags.
        for (id, post) in [("lubov-in-love", "2017/08/30/new-artwork-lubov-love"), ("cold-autumn", "2016/11/20/cold-autumn")] {
            let work = try XCTUnwrap(adapter.entry(id))
            XCTAssertEqual(work.creditedPost?.absoluteString, "https://morevnaproject.org/\(post)/")
            XCTAssertEqual(work.creator, MorevnaCatalogAdapter.illustrator)
            XCTAssertEqual(work.tags, ["artworks", "anime", "illustration"])
            XCTAssertTrue(adapter.allowsPage(try XCTUnwrap(work.creditedPost), id: id))
            XCTAssertFalse(adapter.allowsPage(source, id: id))
            XCTAssertTrue(adapter.allowsMedia(try XCTUnwrap(work.thumbnail).url, id: id, original: false))
            XCTAssertTrue(adapter.allowsMedia(try XCTUnwrap(work.preview).url, id: id, original: false))
            XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(work.preview).url, id: id, original: true))
            let html = """
                <a href="\(MorevnaCatalogAdapter.originalURL(for: work).absoluteString)">Image</a>
                <p>Artwork by Anastasia Majzhegisheva (Morevna Project).</p>
                <p>License: Creative Commons Attribution 4.0.</p>
                """
            XCTAssertTrue(MorevnaCatalogAdapter.pageConfirms(html, work: work))
            XCTAssertFalse(MorevnaCatalogAdapter.pageConfirms(html, work: sorry))
        }
    }

    func testMorevnaFailsClosedWhileADigestIsPending() {
        let reviewed = MorevnaCatalogAdapter.reviewed[0]
        let pending = MorevnaCatalogAdapter.Work(slug: reviewed.slug, title: reviewed.title, file: reviewed.file,
                                                width: reviewed.width, height: reviewed.height, bytes: reviewed.bytes, sha256: nil)
        let adapter = MorevnaCatalogAdapter(works: [pending])
        let reference = MorevnaCatalogAdapter.reference(for: pending)
        XCTAssertEqual(reference.catalog?.browseOnly, true)
        XCTAssertEqual(reference.originalURL, reference.sourcePageURL)
        XCTAssertFalse(adapter.allowsMedia(MorevnaCatalogAdapter.originalURL(for: pending), id: pending.id, original: true))
        XCTAssertNil(adapter.expectedSHA256(for: pending.id))
        XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: pending.id))
    }

    func testMorevnaPinnedWorkAcceptsOnlyItsExactBytesAddressAndType() throws {
        let png = try Self.morevnaPNG(width: 64, height: 32)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let work = try Self.morevnaPinned(png, file: file)
        let adapter = MorevnaCatalogAdapter(works: [work])
        let reference = MorevnaCatalogAdapter.reference(for: work)
        XCTAssertEqual(reference.catalog?.browseOnly, false)
        XCTAssertEqual(reference.originalURL, MorevnaCatalogAdapter.originalURL(for: work))
        XCTAssertEqual(adapter.expectedSHA256(for: work.id), work.sha256)
        XCTAssertFalse(adapter.pinsDownloads, "this source pins by SHA-256, not by a manifest")
        XCTAssertEqual(CatalogLibrary.originalSize(file)?.width, 64)

        // Exact address only, and never as a preview.
        let original = Self.morevnaUploads + "bar-hq.png"
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        XCTAssertTrue(adapter.allowsMedia(try url(original), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: work.id, original: false), "the original is never a preview")
        XCTAssertFalse(adapter.allowsMedia(try url(original + "?x=1"), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "#x"), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "https", with: "http")), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "2024/03", with: "2023/04")), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "morevnaproject.org", with: "example.org")),
                                           id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(Self.morevnaUploads + "bar-top.png"), id: work.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: "laboratory", original: true))
        XCTAssertFalse(adapter.allowsPage(try url("https://morevnaproject.org/artwork/bar-burning-1"), id: work.id), "trailing slash is exact")
        XCTAssertFalse(adapter.allowsPage(try url("https://morevnaproject.org/artwork/laboratory/"), id: work.id))

        // The exact length and type pass; a wrong type or length does not.
        XCTAssertNoThrow(try adapter.validateDownload(file, response: Self.morevnaResponse(work, type: "image/png"), for: reference))
        for type in ["image/jpeg", "text/html", "application/octet-stream"] {
            XCTAssertThrowsError(try adapter.validateDownload(file, response: Self.morevnaResponse(work, type: type), for: reference), type) {
                XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
            }
        }
        let shorter = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: shorter) }
        try png.dropLast().write(to: shorter)
        XCTAssertThrowsError(try adapter.validateDownload(shorter, response: Self.morevnaResponse(work, type: "image/png"), for: reference)) {
            XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
        }
        // Same size, same type, different bytes: only the digest tells them apart.
        var altered = png
        altered[altered.count / 2] ^= 0xFF
        let lookalike = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: lookalike) }
        try altered.write(to: lookalike)
        XCTAssertNotEqual(try WallpaperHistoryStore.sha256(of: lookalike), adapter.expectedSHA256(for: work.id))
    }

    func testMorevnaSearchIsLocalAndRefreshRequiresTheWorksOwnPage() async throws {
        let client = MorevnaFixtureClient(body: Data())
        let transport = CatalogTransport(hosts: ["morevnaproject.org"], client: client)
        let adapter = MorevnaCatalogAdapter()
        let all = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), Self.morevnaIDs)
        XCTAssertEqual(all.total, Self.morevnaIDs.count)
        XCTAssertFalse(all.hasMorePages)
        let lab = try await adapter.search(CatalogSearchOptions(query: "laborat"), page: 1, transport: transport)
        XCTAssertEqual(lab.wallpapers.map(\.wallpaperID), ["laboratory"])
        let second = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
        XCTAssertTrue(second.wallpapers.isEmpty)
        let own = try await adapter.search(CatalogSearchOptions(query: "", creator: MorevnaCatalogAdapter.creator), page: 1, transport: transport)
        XCTAssertEqual(own.total, 4)
        let illustrations = try await adapter.search(
            CatalogSearchOptions(query: "marya morevna", creator: MorevnaCatalogAdapter.illustrator), page: 1, transport: transport)
        XCTAssertEqual(illustrations.wallpapers.map(\.wallpaperID), Self.morevnaArtworkIDs)
        let other = try await adapter.search(
            CatalogSearchOptions(query: "", creator: CatalogCreator(id: "david-revoy", name: "David Revoy")), page: 1, transport: transport)
        XCTAssertTrue(other.wallpapers.isEmpty, "a pivot to another creator shows nothing")
        XCTAssertEqual(client.requests, [], "search reads the local snapshot only")

        let work = MorevnaCatalogAdapter.reviewed[2]
        let reference = MorevnaCatalogAdapter.reference(for: work)
        let page = """
            <a href="https://morevnaproject.org/artist/nikolai-mamashev/">Nikolai Mamashev</a>
            <a href="\(MorevnaCatalogAdapter.originalURL(for: work).absoluteString)">lab</a>
            """
        let confirmed = try await adapter.refresh(
            reference, transport: CatalogTransport(hosts: ["morevnaproject.org"], client: MorevnaFixtureClient(body: Data(page.utf8))))
        XCTAssertEqual(confirmed, reference)
        for changed in [page.replacingOccurrences(of: "lab.png", with: "lab-2.png"),
                        page.replacingOccurrences(of: "Nikolai Mamashev", with: "Someone Else")
                            .replacingOccurrences(of: "nikolai-mamashev", with: "someone-else")] {
            do {
                _ = try await adapter.refresh(
                    reference, transport: CatalogTransport(hosts: ["morevnaproject.org"], client: MorevnaFixtureClient(body: Data(changed.utf8))))
                XCTFail("a page that no longer states the pinned facts must not refresh")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .notOpenAccess)
            }
        }
        do {
            _ = try await adapter.refresh(
                reference, transport: CatalogTransport(hosts: ["morevnaproject.org"], client: MorevnaFixtureClient(body: Data(), status: 404)))
            XCTFail("a retired page must not refresh")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .notOpenAccess)
        }
        let unknown = WallpaperReference(
            providerIdentifier: reference.providerIdentifier, wallpaperID: "castle", sourcePageURL: reference.sourcePageURL,
            originalURL: reference.originalURL, previewURL: reference.previewURL, thumbnailURL: reference.thumbnailURL,
            width: 1024, height: 577, uploader: nil, tags: [], cachedLocalPath: nil, title: "Castle", catalog: reference.catalog)
        do {
            _ = try await adapter.refresh(unknown, transport: transport)
            XCTFail("a work outside the manifest is ineligible")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible)
        }
    }

    func testMorevnaRoutesOnlyPinnedRenditionsToTheThumbnailProvider() async throws {
        let client = MorevnaFixtureClient(body: Data())
        let library = CatalogLibrary(client: client)
        let thumbnails = RemoteThumbnailProvider(memoryOnly: true)
        let rows = try await library.search(.morevna, query: CatalogSearchOptions(query: ""), page: 1).wallpapers
        XCTAssertEqual(rows.map(\.wallpaperID), Self.morevnaIDs)
        for (row, work) in zip(rows, MorevnaCatalogAdapter.reviewed) {
            let small = try XCTUnwrap(row.galleryThumbnailURL(large: false))
            let large = try XCTUnwrap(row.galleryThumbnailURL(large: true))
            XCTAssertEqual(small, work.thumbnail?.url)
            XCTAssertEqual(large, work.preview?.url)
            XCTAssertEqual(row.remotePreview?.fidelity, .lowResolution)
            XCTAssertTrue(thumbnails.canLoad(small))
            XCTAssertTrue(thumbnails.canLoad(large))
            XCTAssertFalse(thumbnails.canLoad(row.originalURL))
            XCTAssertFalse(thumbnails.canLoad(try XCTUnwrap(URL(string: small.absoluteString + "?unreviewed=1"))))
            XCTAssertFalse(MorevnaCatalogAdapter().allowsMedia(small, id: "other-work", original: false))
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: row))
        }
        XCTAssertEqual(client.requests, [])
    }

}

/// Serves one body and status for every request and remembers each requested URL.
private final class MorevnaFixtureClient: NetworkClient, @unchecked Sendable {
    let body: Data
    let status: Int
    private let lock = NSLock()
    private var seen: [URL] = []

    init(body: Data, status: Int = 200) {
        self.body = body
        self.status = status
    }

    var requests: [URL] { lock.withLock { seen } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        lock.withLock { seen.append(url) }
        return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                    headerFields: ["Content-Type": "text/html"])))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}

extension WallpierTests {
    private func contemporaryRef(_ id: String) throws -> WallpaperReference {
        MorevnaCatalogAdapter.reference(for: try XCTUnwrap(MorevnaCatalogAdapter().entry(id)))
    }

    func testContemporaryRelationsUseOnlyReviewedPublisherFieldsAndGalleryOrder() throws {
        var seed = try contemporaryRef("two-souls")
        seed.title = "Biker Bar"
        seed.tags = ["background", "anime", "Ivan Tsarevich"]
        let results = try SimilarWorks.contemporarySuggestions(for: [seed])
        XCTAssertEqual(results.map(\.reference.wallpaperID), ["inner-light", "truth", "morevna-evening", "sorry", "eleanora", "lubov-in-love"],
                       "seven same-creator Artworks match; the six-result limit leaves out the latest, cold-autumn")
        for (index, result) in results.enumerated() {
            XCTAssertTrue(CatalogLibrary.canUse(result.reference))
            XCTAssertEqual(result.reason.contains("Character · Marya Morevna"), index < 3)
            XCTAssertTrue(result.reason.contains("Category · Artworks"))
            XCTAssertTrue(result.reason.contains("Creator · Anastasia Mayzhegisheva"))
            XCTAssertFalse(result.reason.contains("Ivan Tsarevich"))
            XCTAssertFalse(result.reason.contains("anime"))
        }
        let background = try contemporaryRef("laboratory")
        let backgrounds = try SimilarWorks.contemporarySuggestions(for: [background])
        XCTAssertEqual(backgrounds.map(\.reference.wallpaperID), ["bar-burning-1", "bar-burning-2", "ruins-of-a-scientific-research-institute-0"])
        XCTAssertTrue(backgrounds.allSatisfy { $0.reason == "Creator · Nikolai Mamashev\nCategory · Backgrounds" })
    }

    func testContemporaryCollectionRequiresTwoEligibleMembersAndExcludesSavedWorks() throws {
        let a = try contemporaryRef("bar-burning-1"), b = try contemporaryRef("laboratory")
        let existing = try contemporaryRef("bar-burning-2")
        let results = try SimilarWorks.contemporaryCollectionSuggestions(for: [b, a, b], excluding: [existing.identityKey])
        XCTAssertEqual(results.map(\.reference.wallpaperID), ["ruins-of-a-scientific-research-institute-0"])
        XCTAssertEqual(try SimilarWorks.contemporaryCollectionSuggestions(for: [a, b], excluding: [existing.identityKey]), results)
        XCTAssertTrue(try SimilarWorks.contemporaryCollectionSuggestions(for: [a, a]).isEmpty)
        XCTAssertTrue(try SimilarWorks.contemporaryCollectionSuggestions(for: [a, contemporaryRef("truth")]).isEmpty)
        var restricted = b
        restricted.catalog = CatalogRecord(credit: b.catalog?.credit, browseOnly: true)
        XCTAssertFalse(SimilarWorks.supportsContemporary(restricted))
        XCTAssertTrue(try SimilarWorks.contemporaryCollectionSuggestions(for: [a, restricted]).isEmpty)
    }

    func testContemporaryFramingUsesOriginalDimensionsAndTargetWithoutChangingRank() throws {
        let seed = try contemporaryRef("laboratory")
        let works = try SimilarWorks.contemporarySuggestions(for: [seed])
        let wide = try XCTUnwrap(works.first { $0.reference.wallpaperID == "bar-burning-1" })
        let tall = try XCTUnwrap(works.first { $0.reference.wallpaperID == "bar-burning-2" })
        let target = CGSize(width: 1920, height: 1080)
        let wideCue = try XCTUnwrap(wide.framing(for: target)), tallCue = try XCTUnwrap(tall.framing(for: target))
        XCTAssertTrue(wideCue.proportions.contains("7550 × 3072"))
        XCTAssertEqual(wideCue.fill.visibleWidthFraction, (1920.0 / 1080) / (7550.0 / 3072), accuracy: 1e-9)
        XCTAssertTrue(wideCue.fitSummary.contains("above and below"))
        XCTAssertTrue(wideCue.fillSummary.contains("13.8%"))
        XCTAssertTrue(tallCue.fitSummary.contains("space on the sides"))
        XCTAssertTrue(tallCue.fill.cropsVertically)
        XCTAssertTrue(tallCue.fillSummary.contains("4.5%"))
        XCTAssertNil(wide.framing(for: .zero))
        XCTAssertNil(wide.framing(for: CGSize(width: CGFloat.infinity, height: 1200)))
        XCTAssertEqual(wide.framing(for: CGSize(width: 7550, height: 3072))?.fillSummary, "Fill shows the whole artwork")
        XCTAssertEqual(works, try SimilarWorks.contemporarySuggestions(for: [seed]))
    }
}
