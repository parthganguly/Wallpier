import Foundation
import ImageIO
import XCTest
@testable import Wallpier

extension WallpierTests {
    private static let revoyMedia = "https://www.peppercarrot.com/0_sources/0ther/framasoft/"
    private static let revoyViewer = "https://www.peppercarrot.com/en/viewer/framasoft__"
    private static let revoyNotice = "https://www.davidrevoy.com/article1178/license-update-ai-derivation-prohibited-on-all-my-art-lore-stories-and-comics"
    private static let revoyAnniversary = "2024-11-19_01_20-ans_by-David-Revoy"
    private static let revoySepia = "2025-04-15_Sepia-vector_by-David-Revoy"

    private static func revoyWork(_ id: String) throws -> RevoyFramasoftCatalogAdapter.Work {
        try XCTUnwrap(RevoyFramasoftCatalogAdapter.work(id), id)
    }

    private static func revoyReference(_ id: String) throws -> WallpaperReference {
        RevoyFramasoftCatalogAdapter.reference(for: try revoyWork(id))
    }

    /// The work's own viewer page in the publisher's real layout (indentation, line breaks and all).
    private static func revoyPage(_ work: RevoyFramasoftCatalogAdapter.Work) -> String {
        let id = work.id
        return """
        <div id="viewer">
        <div class="viewimagecontainer">
          <a href="\(revoyMedia)hi-res/\(id).jpg">
            <img title="\(work.title) by David Revoy" src="\(revoyMedia)low-res/\(id).jpg"/>  </a>
          <div class="ViewFooterInfo">
        <a href="\(revoyViewer)\(id).html">"\(work.title)"</a> by David Revoy, <a href="https://framasoft.org">framasoft.org</a>
        − <a href="https://creativecommons.org/licenses/by/4.0/deed.en">CC-BY 4.0</a> − <a href="\(revoyNotice)">AI derivation prohibited</a><br/>
          </div>
          <div class="ViewFooterLinks">
          Created on: \(work.date) −   <a href="\(revoyMedia)hi-res/\(id).jpg">
          Download the high resolution picture, \(work.width)x\(work.height)px,6.92MB  </a> −
          <a href="\(revoyMedia)zip/\(id).zip">
          Download the source file (zip),99.03MB  </a>
          </div>
          </div>
          </div>
        """
    }

    private static func revoyJPEG(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testRevoyFramasoftIsTheTenWorkPublisherListedBoundedCatalogue() throws {
        let works = RevoyFramasoftCatalogAdapter.works
        XCTAssertEqual(works.count, 10)
        XCTAssertEqual(Set(works.map(\.id)).count, 10)
        XCTAssertEqual(works.first?.date, "2024-11-19")
        XCTAssertEqual(works.last?.date, "2025-04-28")
        for work in works {
            XCTAssertTrue(work.date.hasPrefix("2024-") || work.date.hasPrefix("2025-"), work.id)
            XCTAssertTrue(work.id.hasPrefix(work.date), "the publisher's file name starts with its creation date")
            XCTAssertTrue(work.id.hasSuffix("_by-David-Revoy"))
            let reference = try Self.revoyReference(work.id)
            XCTAssertEqual(reference.licenseDescription, "CC BY 4.0")
            XCTAssertEqual(reference.licenseURL?.absoluteString, "https://creativecommons.org/licenses/by/4.0/")
            XCTAssertNotNil(CatalogLibrary.licensePage(for: reference))
            XCTAssertEqual(reference.displayCredit, "by David Revoy")
            XCTAssertEqual(reference.catalog?.creator, CatalogCreator(id: "david-revoy", name: "David Revoy"))
            XCTAssertEqual(reference.exportCredit, "David Revoy · framasoft.org · AI derivation prohibited")
            XCTAssertEqual(reference.catalog?.dateText, work.date)
            XCTAssertEqual(reference.sourcePageURL.absoluteString, Self.revoyViewer + work.id + ".html")
            XCTAssertEqual(reference.originalURL.absoluteString, Self.revoyMedia + "hi-res/\(work.id).jpg")
            XCTAssertEqual(reference.previewURL.absoluteString, Self.revoyMedia + "low-res/\(work.id).jpg")
            XCTAssertEqual(reference.thumbnailURL, reference.previewURL)
            XCTAssertNotEqual(reference.originalURL, reference.previewURL)
            XCTAssertNil(reference.useRestriction, work.id)
            XCTAssertFalse(reference.isBrowseOnly)
            XCTAssertNotNil(reference.galleryThumbnailURL(large: false))
            XCTAssertNotNil(reference.galleryThumbnailURL(large: true))
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference))
            // The published high resolution is kept exactly: no cutoff, and inside the library's own limits.
            XCTAssertGreaterThanOrEqual(work.width, 3840)
            XCTAssertLessThanOrEqual(work.width * work.height, CatalogLibrary.maximumImagePixels)
        }
        XCTAssertEqual(try Self.revoyReference(Self.revoyAnniversary).resolution, "7880×4412")
        XCTAssertEqual(try Self.revoyReference(Self.revoySepia).resolution, "3840×2160")
        XCTAssertEqual(try Self.revoyReference("2025-04-28_Peertube_AMA_by-David-Revoy").resolution, "6160×3465")
        XCTAssertNil(RevoyFramasoftCatalogAdapter.work("2023-11-13_banner_by-David-Revoy"), "other years of the gallery are not licensed here")
    }

    func testRevoyFramasoftAllowsOnlyItsExactMediaAndPages() throws {
        let adapter = RevoyFramasoftCatalogAdapter()
        XCTAssertEqual(adapter.hosts, ["www.peppercarrot.com"])
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        let id = Self.revoyAnniversary
        let original = Self.revoyMedia + "hi-res/\(id).jpg"
        let preview = Self.revoyMedia + "low-res/\(id).jpg"
        XCTAssertTrue(adapter.allowsMedia(try url(original), id: id, original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(preview), id: id, original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(preview), id: id, original: true), "a preview is never the original")
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: id, original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "?x=1"), id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "https", with: "http")), id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "www.peppercarrot.com", with: "example.org")), id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "/hi-res/", with: "/zip/").replacingOccurrences(of: ".jpg", with: ".zip")),
                                           id: id, original: true), "the source archive is never an original")
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "framasoft", with: "wallpapers")), id: id, original: true),
                       "the wallpapers gallery's licences are not this catalogue's")
        XCTAssertFalse(adapter.allowsMedia(try url(Self.revoyMedia + "hi-res/\(Self.revoySepia).jpg"), id: id, original: true), "files belong to their own work")
        let other = "2023-11-13_banner_by-David-Revoy"
        XCTAssertFalse(adapter.allowsMedia(try url(Self.revoyMedia + "hi-res/\(other).jpg"), id: other, original: true))
        XCTAssertTrue(adapter.allowsPage(try url(Self.revoyViewer + id + ".html"), id: id))
        XCTAssertFalse(adapter.allowsPage(try url(Self.revoyViewer + Self.revoySepia + ".html"), id: id))
        XCTAssertFalse(adapter.allowsPage(try url("https://www.peppercarrot.com/en/artworks/framasoft.html"), id: id), "the gallery root licenses nothing")
        XCTAssertFalse(adapter.allowsPage(try url(Self.revoyViewer + id + ".html?x=1"), id: id))
    }

    func testRevoySearchIsOfflineNewestFirstAndOnlyForItsOwnCreator() async throws {
        let client = RevoyFixtureClient([:])
        let library = CatalogLibrary(client: client)
        let all = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(query: ""), page: 1)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), RevoyFramasoftCatalogAdapter.works.reversed().map(\.id))
        XCTAssertEqual(all.total, 10)
        XCTAssertFalse(all.hasMorePages)
        XCTAssertEqual(all.wallpapers.first?.wallpaperID, "2025-04-28_Peertube_AMA_by-David-Revoy")
        let peertube = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(query: "peertube"), page: 1)
        XCTAssertEqual(peertube.wallpapers.count, 4)
        let byDate = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(query: "2025-04-15"), page: 1)
        XCTAssertEqual(byDate.wallpapers.map(\.displayTitle), ["Sepia vector", "Peertube main"])
        let second = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(query: ""), page: 2)
        XCTAssertTrue(second.wallpapers.isEmpty)
        let own = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(query: "", creator: RevoyFramasoftCatalogAdapter.creator), page: 1)
        XCTAssertEqual(own.total, 10)
        let stranger = try await library.search(.revoyFramasoft, query: CatalogSearchOptions(
            query: "", creator: CatalogCreator(id: "someone-else", name: "Someone Else")), page: 1)
        XCTAssertTrue(stranger.wallpapers.isEmpty)
        XCTAssertEqual(client.requests, [], "search reads only the pinned manifest")
    }

    func testRevoyRefreshRequiresEveryPinnedFactOnTheWorksOwnPage() async throws {
        for work in RevoyFramasoftCatalogAdapter.works {
            XCTAssertTrue(RevoyFramasoftCatalogAdapter.pageConfirms(Self.revoyPage(work), work: work), work.id)
        }
        let work = try Self.revoyWork(Self.revoyAnniversary)
        let reference = try Self.revoyReference(work.id)
        let page = Self.revoyPage(work)
        let pageURL = Self.revoyViewer + work.id + ".html"

        let client = RevoyFixtureClient([pageURL: .page(page)])
        let checked = try await CatalogLibrary(client: client).checkedReference(for: reference)
        XCTAssertEqual(checked, reference)
        XCTAssertEqual(client.requests.map(\.absoluteString), [pageURL], "only the work's own page is read")

        // Each fact the pin relies on, changed on an otherwise genuine page, makes the work ineligible.
        let changes: [(String, String, String)] = [
            ("licence", "licenses/by/4.0/deed.en\">CC-BY 4.0", "licenses/by-sa/4.0/deed.en\">CC-BY-SA 4.0"),
            ("licence version", "CC-BY 4.0", "CC-BY 3.0"),
            ("AI notice", "AI derivation prohibited", "AI derivation allowed"),
            ("AI notice link", Self.revoyNotice, "https://example.org/notice"),
            ("author", "by David Revoy, <a", "by Someone Else, <a"),
            ("commissioner", "framasoft.org</a>", "example.org</a>"),
            ("title", "\"01 20 ans\"</a>", "\"01 30 ans\"</a>"),
            ("date", "Created on: 2024-11-19", "Created on: 2023-11-19"),
            ("size", "7880x4412px", "7880x4413px"),
            ("original", "<a href=\"\(Self.revoyMedia)hi-res/\(work.id).jpg\">\n    <img", "<a href=\"\(Self.revoyMedia)zip/\(work.id).zip\">\n    <img"),
            ("preview", "src=\"\(Self.revoyMedia)low-res/", "src=\"\(Self.revoyMedia)other/")
        ]
        for (what, old, new) in changes {
            XCTAssertTrue(page.contains(old), "the fixture contains the \(what) text")
            let altered = RevoyFixtureClient([pageURL: .page(page.replacingOccurrences(of: old, with: new))])
            do {
                _ = try await CatalogLibrary(client: altered).checkedReference(for: reference)
                XCTFail("a changed \(what) must make the work ineligible")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible, what)
            }
        }
        // A page of another work, a missing page and a page that is not text all fail closed too.
        let sepia = try Self.revoyWork(Self.revoySepia)
        XCTAssertFalse(RevoyFramasoftCatalogAdapter.pageConfirms(Self.revoyPage(sepia), work: work))
        for response in [RevoyFixtureClient.Response.status(404), .page(Self.revoyPage(sepia)), .bytes(Data([0xFF, 0xFE, 0x00]))] {
            do {
                _ = try await CatalogLibrary(client: RevoyFixtureClient([pageURL: response])).checkedReference(for: reference)
                XCTFail("an unconfirmed page must make the work ineligible")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible)
            }
        }
        // A saved row outside the catalogue (another year of the gallery) cannot be used.
        let retired = WallpaperReference(
            providerIdentifier: reference.providerIdentifier, wallpaperID: "2023-11-13_banner_by-David-Revoy",
            sourcePageURL: reference.sourcePageURL, originalURL: reference.originalURL, previewURL: reference.previewURL,
            thumbnailURL: reference.thumbnailURL, width: reference.width, height: reference.height, uploader: nil, tags: [],
            cachedLocalPath: nil, title: "Banner", license: "CC BY", licenseVersion: "4.0", licenseURL: reference.licenseURL,
            catalog: reference.catalog)
        XCTAssertEqual(retired.useRestriction, .catalogBrowseOnly)
    }

    func testRevoyDownloadAcceptsOnlyTheExactPublishedJPEGSize() async throws {
        let work = try Self.revoyWork(Self.revoySepia)
        let reference = try Self.revoyReference(work.id)
        let mediaURL = Self.revoyMedia + "hi-res/\(work.id).jpg"
        let jpeg = try Self.revoyJPEG(width: work.width, height: work.height)

        let client = RevoyFixtureClient([mediaURL: .bytes(jpeg, type: "image/jpeg")])
        let (file, current) = try await CatalogLibrary(client: client).downloadOriginal(for: reference)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual([current.width, current.height], [3840, 2160])
        XCTAssertEqual(client.requests.map(\.absoluteString), [mediaURL])
        XCTAssertTrue(CatalogLibrary.isFaithfulOriginal(file, reference: reference))

        // A smaller image under the same address is not the published original.
        let small = try Self.revoyJPEG(width: 1920, height: 1080)
        do {
            _ = try await CatalogLibrary(client: RevoyFixtureClient([mediaURL: .bytes(small, type: "image/jpeg")])).downloadOriginal(for: reference)
            XCTFail("a reduced rendition must be rejected")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
        }
        // So is a page, or a body whose type does not match its bytes.
        for response in [RevoyFixtureClient.Response.bytes(jpeg, type: "text/html"), .bytes(jpeg, type: "image/png")] {
            do {
                _ = try await CatalogLibrary(client: RevoyFixtureClient([mediaURL: response])).downloadOriginal(for: reference)
                XCTFail("a wrong type must be rejected")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
            }
        }
    }

    func testRevoyFramasoftJoinsTheSourcesWithoutDisturbingPersistentState() throws {
        XCTAssertEqual(Array(RemoteProviderID.allCases.prefix(10)).map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa", "portfolios"])
        XCTAssertEqual(RemoteProviderID.allCases.last, .revoyFramasoft, "the new case only appends")
        XCTAssertEqual(RemoteProviderID.revoyFramasoft.rawValue, "revoyFramasoft")
        XCTAssertEqual(RemoteProviderID.revoyFramasoft.displayName, "David Revoy · Framasoft")
        XCTAssertTrue(RemoteProviderID.revoyFramasoft.isCatalog)
        XCTAssertEqual(CatalogLibrary.endpoint(for: .revoyFramasoft)?.absoluteString, "https://www.peppercarrot.com/en/artworks/framasoft.html")
        XCTAssertTrue(SourceNavigation.groups.flatMap(\.providers).contains(.revoyFramasoft))
        XCTAssertTrue(SourceNavigation.groups.flatMap(\.providers).contains(.pepper), "the existing Pepper&Carrot wallpapers stay")

        var favorite = try Self.revoyReference(Self.revoyAnniversary)
        favorite.cachedLocalPath = "/tmp/revoy-20-ans.jpg"
        var state = WallpaperState()
        state.favorites = [favorite]
        state.discoverProvider = .revoyFramasoft
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.favorites, [favorite])
        XCTAssertEqual(decoded.discoverProvider, .revoyFramasoft)
        XCTAssertEqual(decoded.favorites.map(\.identityKey), ["revoyFramasoft:" + Self.revoyAnniversary])
        XCTAssertNil(decoded.favorites[0].useRestriction)
    }
}

/// Serves a fixed response per URL and remembers every requested URL; unlisted URLs are 404.
private final class RevoyFixtureClient: NetworkClient, @unchecked Sendable {
    enum Response {
        case page(String)
        case bytes(Data, type: String = "text/html")
        case status(Int)
    }

    private let responses: [String: Response]
    private let lock = NSLock()
    private var seen: [URL] = []

    init(_ responses: [String: Response]) { self.responses = responses }

    var requests: [URL] { lock.withLock { seen } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        lock.withLock { seen.append(url) }
        func reply(_ status: Int, _ type: String, _ body: Data) throws -> (Data, HTTPURLResponse) {
            (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])))
        }
        switch responses[url.absoluteString] {
        case .page(let html)?: return try reply(200, "text/html", Data(html.utf8))
        case .bytes(let body, let type)?: return try reply(200, type, body)
        case .status(let code)?: return try reply(code, "text/html", Data())
        case nil: return try reply(404, "text/html", Data())
        }
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}
