import Foundation
import XCTest
@testable import Wallpier

extension WallpierTests {
    // MARK: Fixtures, in the exact shape of the observed collection responses
    // (creator ID 3, category 53, X-WP-Total 32, X-WP-TotalPages 3, per page 15).

    /// The splash post's own figure markup, as the site serves it: the title-matched figure first,
    /// then a draft figure with a different caption title and another download label.
    private static let kikiSplashContent = """
        <figure class="wp-block-image size-large"><img decoding="async" src="https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg" alt="" /><figcaption class="wp-element-caption">Kiki Paints Over the Waves | <a href="https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_full.png">Download Fullsize</a>, <a href="https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki.zip">Source file</a></figcaption></figure>
        <figure class="wp-block-image"><img decoding="async" src="https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_WIP1-1024x512.jpg" alt="" /><figcaption class="wp-element-caption">Kiki Paints Over the Waves (2025 Draft) | <a href="https://tysontan.com/wp-content/uploads/electrichearts_20201224A_kiki_a.png">Download Large Size</a></figcaption></figure>
        <p class="wp-block-paragraph">This is the splash art I created for Krita. <a href="https://krita.org/">Krita</a> is a free and open source application.</p>
        """

    private static func tysonPost(id: Int, title: String, slug: String, author: Int = 3, categories: [Int] = [53],
                                  content: String = "") -> [String: Any] {
        ["id": id, "author": author, "title": ["rendered": title],
         "link": "https://tysontan.com/gallery/gallery-mascots/\(slug)/",
         "categories": categories, "modified_gmt": "2026-04-30T03:07:45", "featured_media": id - 1,
         "content": ["rendered": content]]
    }

    /// A decoded record, as the adapter's decoder produces it.
    private static func tysonRecord(id: Int, title: String, slug: String, author: Int = 3,
                                    categories: [Int] = [53], content: String = "") -> TysonTanCatalogAdapter.Post {
        .init(id: id, author: author, title: .init(rendered: title),
              link: "https://tysontan.com/gallery/gallery-mascots/\(slug)/", categories: categories,
              modified_gmt: "2026-04-30T03:07:45", featured_media: id - 1, content: .init(rendered: content))
    }

    private static func tysonBody(_ posts: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: posts)
    }

    private static let tysonPageHeaders = ["X-WP-Total": "32", "X-WP-TotalPages": "3"]

    private static var observedCollectionURLs: [String] {
        [1, 2, 3].map {
            "https://tysontan.com/wp-json/wp/v2/posts?categories=53&per_page=15&page=\($0)"
                + "&_fields=id,author,title,link,categories,modified_gmt,featured_media,content"
        }
    }

    // MARK: Search: observed pages only, page count from headers, local query

    func testCatalogTysonTanSearchUsesObservedPagesAndHeaderPageCount() async throws {
        let client = TysonTanFixtureClient(
            bodies: [1: Self.tysonBody([Self.tysonPost(id: 6384, title: "Kiki Paints Over the Waves",
                                                       slug: "kiki-splash-2026", content: Self.kikiSplashContent)]),
                      2: Self.tysonBody([Self.tysonPost(id: 6297, title: "Xiaoyu the Cyber Rabbit", slug: "xiaoyue-yuescript-2026")]),
                      3: Self.tysonBody([Self.tysonPost(id: 796, title: "Sachi the Spirit Fox", slug: "sachi-2023")])],
            headers: Self.tysonPageHeaders)
        let adapter = TysonTanCatalogAdapter()
        let result = try await adapter.search(CatalogSearchOptions(query: ""), page: 1,
                                              transport: CatalogTransport(hosts: adapter.hosts, client: client))
        // Exactly the observed collection URLs, one per page the header reported, nothing else.
        XCTAssertEqual(client.requestedURLs.map(\.absoluteString), Self.observedCollectionURLs)
        XCTAssertEqual(result.wallpapers.map(\.wallpaperID), ["6384", "6297", "796"])
        XCTAssertEqual([result.currentPage, result.lastPage, result.total], [1, 1, 3])
        XCTAssertEqual(result.hiddenCount, 0)
        XCTAssertEqual(result.rateLimit, ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
        // A second page is never requested: the corpus is served whole.
        let again = try await adapter.search(CatalogSearchOptions(query: ""), page: 2,
                                             transport: CatalogTransport(hosts: adapter.hosts, client: client))
        XCTAssertTrue(again.wallpapers.isEmpty)
        XCTAssertEqual(again.lastPage, 1)
        XCTAssertEqual(client.requestedURLs.count, 3)
    }

    func testCatalogTysonTanPageCountIsNeverAssumedBeyondTheHeader() async throws {
        // Without the header, only the first observed page is requested and shown.
        let client = TysonTanFixtureClient(
            bodies: [1: Self.tysonBody([Self.tysonPost(id: 6384, title: "Kiki Paints Over the Waves",
                                                       slug: "kiki-splash-2026", content: Self.kikiSplashContent)])])
        let adapter = TysonTanCatalogAdapter()
        let result = try await adapter.search(CatalogSearchOptions(query: ""), page: 1,
                                              transport: CatalogTransport(hosts: adapter.hosts, client: client))
        XCTAssertEqual(client.requestedURLs.map(\.absoluteString), [Self.observedCollectionURLs[0]])
        XCTAssertEqual(result.wallpapers.map(\.wallpaperID), ["6384"])
        // A header claiming more pages is walked in order, and an empty page ends the walk.
        let emptySecond = TysonTanFixtureClient(
            bodies: [1: Self.tysonBody([Self.tysonPost(id: 6384, title: "Kiki Paints Over the Waves",
                                                       slug: "kiki-splash-2026", content: Self.kikiSplashContent)]),
                      2: Self.tysonBody([]),
                      3: Self.tysonBody([Self.tysonPost(id: 796, title: "Sachi the Spirit Fox", slug: "sachi-2023")])],
            headers: ["X-WP-TotalPages": "3"])
        let bounded = try await adapter.search(CatalogSearchOptions(query: ""), page: 1,
                                               transport: CatalogTransport(hosts: adapter.hosts, client: emptySecond))
        XCTAssertEqual(emptySecond.requestedURLs.map(\.absoluteString),
                       [Self.observedCollectionURLs[0], Self.observedCollectionURLs[1]])
        XCTAssertTrue(bounded.wallpapers.map(\.wallpaperID).contains("6384"))
        XCTAssertFalse(bounded.wallpapers.map(\.wallpaperID).contains("796"))
    }

    // MARK: Scope and the local query

    func testCatalogTysonTanKeepsVerifiedScopeHidesTheRestAndQueriesLocally() async throws {
        let client = TysonTanFixtureClient(bodies: [1: Self.tysonBody([
            Self.tysonPost(id: 6384, title: "Kiki Paints Over the Waves", slug: "kiki-splash-2026", content: Self.kikiSplashContent),
            Self.tysonPost(id: 6271, title: "Kiki&#8217;s Unplanned Canvas Expansion", slug: "kiki-2024"),
            Self.tysonPost(id: 6297, title: "Xiaoyu the Cyber Rabbit", slug: "xiaoyue-yuescript-2026"),
            Self.tysonPost(id: 999, title: "Someone else's work", slug: "someone", author: 9),
            Self.tysonPost(id: 998, title: "Unsorted work", slug: "unsorted", categories: [1]),
        ])], headers: ["X-WP-Total": "3", "X-WP-TotalPages": "1"])
        let adapter = TysonTanCatalogAdapter()
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)

        // Only verified author 3 in verified category 53; the rest is hidden, never shown.
        let all = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), ["6384", "6271", "6297"])
        XCTAssertEqual(all.hiddenCount, 2)

        // The query filters the fetched corpus locally; each search still costs one walk of pages.
        let before = client.requestedURLs.count
        let kiki = try await adapter.search(CatalogSearchOptions(query: "kiki"), page: 1, transport: transport)
        XCTAssertEqual(kiki.wallpapers.map(\.wallpaperID), ["6384", "6271"])
        XCTAssertEqual(client.requestedURLs.count - before, 1)
        // A typed typographic apostrophe matches a title the source stores with an entity.
        let apostrophe = try await adapter.search(CatalogSearchOptions(query: "Kiki’s Unplanned"), page: 1, transport: transport)
        XCTAssertEqual(apostrophe.wallpapers.map(\.wallpaperID), ["6271"])
        let none = try await adapter.search(CatalogSearchOptions(query: "traditional platform"), page: 1, transport: transport)
        XCTAssertTrue(none.wallpapers.isEmpty)

        // The creator pivot keeps the one verified artist and refuses every other ID.
        let tan = try await adapter.search(CatalogSearchOptions(query: "", creator: TysonTanCatalogAdapter.creator),
                                           page: 1, transport: transport)
        XCTAssertEqual(tan.wallpapers.map(\.wallpaperID), ["6384", "6271", "6297"])
        let other = try await adapter.search(CatalogSearchOptions(query: "", creator: CatalogCreator(id: "9", name: "Someone")),
                                             page: 1, transport: transport)
        XCTAssertTrue(other.wallpapers.isEmpty)
    }

    // MARK: The caption-bound media grant

    func testCatalogTysonTanExactMediaRequiresTheAuthorsOwnCaptionBoundGrant() throws {
        func figure(caption: String, image: String = "https://tysontan.com/wp-content/uploads/a-1024x512.jpg") -> String {
            "<figure><img src=\"\(image)\"/><figcaption>\(caption)</figcaption></figure>"
        }
        // The observed grant: the caption repeats the post title, "Download Fullsize" is a directly
        // linked same-host raster in the uploads path, and the figure carries its own rendition.
        let grant = TysonTanCatalogAdapter.fullsizeFigure(in: Self.kikiSplashContent, title: "Kiki Paints Over the Waves")
        let lateRestriction = String(repeating: "Artist update. ", count: 25) + Self.kikiSplashContent
            + "<p>This image is for display only.</p>"
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: lateRestriction, title: "Kiki Paints Over the Waves"))
        XCTAssertEqual(grant?.original, URL(string: "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_full.png"))
        XCTAssertEqual(grant?.preview, URL(string: "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg"))

        // The draft figure is not a grant for this post: its caption has a different title.
        let draft = "Kiki Paints Over the Waves (2025 Draft) | <a href=\"https://tysontan.com/wp-content/uploads/electrichearts_20201224A_kiki_a.png\">Download Fullsize</a>"
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(
            in: "<figure><img src=\"https://tysontan.com/wp-content/uploads/a-1024x512.jpg\"/><figcaption>\(draft)</figcaption></figure>",
            title: "Kiki Paints Over the Waves"))
        // Another label, another host, the zip bundle, a rendition that is the full-size file itself
        // and a rendition from outside the uploads path each leave the record without a grant.
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: figure(
            caption: "Kiki Paints Over the Waves | <a href=\"https://tysontan.com/wp-content/uploads/kiki.zip\">Download Fullsize</a>"),
            title: "Kiki Paints Over the Waves"))
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: figure(
            caption: "Kiki Paints Over the Waves | <a href=\"https://example.org/wp-content/uploads/kiki.png\">Download Fullsize</a>"),
            title: "Kiki Paints Over the Waves"))
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: figure(
            caption: "Kiki Paints Over the Waves | <a href=\"https://tysontan.com/wp-content/uploads/kiki.png\">Source file</a>"),
            title: "Kiki Paints Over the Waves"))
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: figure(
            caption: "Kiki Paints Over the Waves | <a href=\"https://tysontan.com/wp-content/uploads/kiki.png\">Download Fullsize</a>",
            image: "https://tysontan.com/wp-content/uploads/kiki.png"),
            title: "Kiki Paints Over the Waves"), "the rendition must not be the full-size file itself")
        XCTAssertNil(TysonTanCatalogAdapter.fullsizeFigure(in: figure(
            caption: "Kiki Paints Over the Waves | <a href=\"https://tysontan.com/wp-content/uploads/kiki.png\">Download Fullsize</a>",
            image: "https://tysontan.com/elsewhere/kiki-1024x512.jpg"),
            title: "Kiki Paints Over the Waves"))

        // Entities in the title and the caption decode to the same text.
        XCTAssertEqual(TysonTanCatalogAdapter.figureTitle("Kiki’s Unplanned Canvas Expansion | Download Fullsize"),
                       TysonTanCatalogAdapter.figureTitle("Kiki&#8217;s Unplanned Canvas Expansion | Download Fullsize"))
    }

    func testCatalogTysonTanReferenceCarriesGrantOrTextOnlyMetadata() throws {
        let granted = try XCTUnwrap(TysonTanCatalogAdapter.reference(from: Self.tysonRecord(
            id: 6384, title: "Kiki Paints Over the Waves", slug: "kiki-splash-2026", content: Self.kikiSplashContent)))
        XCTAssertEqual(granted.providerIdentifier, "tysonTan")
        XCTAssertEqual(granted.originalURL.absoluteString,
                       "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_full.png")
        XCTAssertEqual(granted.previewURL.absoluteString,
                       "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg")
        XCTAssertEqual(granted.sourcePageURL.absoluteString, "https://tysontan.com/gallery/gallery-mascots/kiki-splash-2026/")
        XCTAssertEqual(granted.catalog?.creator, TysonTanCatalogAdapter.creator)
        XCTAssertEqual(granted.catalog?.credit, "© Tyson Tan (钛山)")
        XCTAssertEqual(granted.catalog?.browseOnly, false)
        XCTAssertNil(granted.useRestriction)
        XCTAssertFalse(granted.isBrowseOnly)
        XCTAssertEqual(granted.license, "CC BY-SA")
        XCTAssertEqual(granted.licenseVersion, "4.0")
        XCTAssertEqual(granted.uploader, "Tyson Tan (钛山)")
        XCTAssertEqual(granted.tags, ["mascot"])
        XCTAssertNotNil(CatalogLibrary.licensePage(for: granted))
        XCTAssertNotNil(CatalogLibrary.sourcePage(for: granted))
        XCTAssertNotNil(granted.galleryThumbnailURL(large: false))

        // Without the grant: exact metadata and a clickable page, and never an image request.
        let textOnly = try XCTUnwrap(TysonTanCatalogAdapter.reference(from: Self.tysonRecord(
            id: 6297, title: "Xiaoyu the Cyber Rabbit", slug: "xiaoyue-yuescript-2026", content: "<p>A rabbit.</p>")))
        XCTAssertEqual(textOnly.sourcePageURL.absoluteString, "https://tysontan.com/gallery/gallery-mascots/xiaoyue-yuescript-2026/")
        XCTAssertEqual(textOnly.catalog?.browseOnly, true)
        XCTAssertEqual(textOnly.useRestriction, .catalogBrowseOnly)
        XCTAssertTrue(textOnly.isBrowseOnly)
        XCTAssertNil(textOnly.galleryThumbnailURL(large: false), "a text-only row never loads an image")
        let adapter = TysonTanCatalogAdapter()
        XCTAssertFalse(adapter.allowsMedia(textOnly.originalURL, id: textOnly.wallpaperID, original: true))

        // Records outside the verified scope, or without a real page link or title, are hidden.
        XCTAssertNil(TysonTanCatalogAdapter.reference(from: Self.tysonRecord(id: 6297, title: "Xiaoyu", slug: "x", author: 9)))
        XCTAssertNil(TysonTanCatalogAdapter.reference(from: Self.tysonRecord(id: 6297, title: "Xiaoyu", slug: "x", categories: [1])))
        XCTAssertNil(TysonTanCatalogAdapter.reference(from:
            .init(id: 6297, author: 3, title: .init(rendered: "Xiaoyu the Cyber Rabbit"),
                  link: "https://example.org/gallery/gallery-mascots/x/", categories: [53],
                  modified_gmt: nil, featured_media: nil, content: nil)))
        XCTAssertNil(TysonTanCatalogAdapter.reference(from:
            .init(id: 6297, author: 3, title: .init(rendered: ""),
                  link: "https://tysontan.com/gallery/gallery-mascots/x/", categories: [53],
                  modified_gmt: nil, featured_media: nil, content: nil)))
    }

    // MARK: URL policy

    func testCatalogTysonTanURLPolicyAllowsOnlyUploadRastersAndGalleryPages() throws {
        let adapter = TysonTanCatalogAdapter()
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        let original = "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_full.png"
        let preview = "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg"
        XCTAssertTrue(adapter.allowsMedia(try url(original), id: "6384", original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(preview), id: "6384", original: false))
        // Actual file identity comes from the verified record. The structural rule rejects unsafe addresses.
        XCTAssertFalse(adapter.allowsMedia(try url("https://tysontan.com/wp-content/uploads/kiki.zip"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "?x=1"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "#x"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url("https://example.org/wp-content/uploads/kiki_full.png"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url("https://tysontan.com/elsewhere/kiki_full.png"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url("https://tysontan.com/wp-content/uploads/../secret.png"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url("https://tysontan.com/wp-json/wp/v2/media/6383"), id: "6384", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: "unreviewed", original: true))
        // Pages: a work's own gallery page, and nothing else.
        XCTAssertTrue(adapter.allowsPage(try url("https://tysontan.com/gallery/gallery-mascots/kiki-splash-2026/"), id: "6384"))
        XCTAssertFalse(adapter.allowsPage(try url("https://tysontan.com/author/tysontan/"), id: "6384"))
        XCTAssertFalse(adapter.allowsPage(try url("https://tysontan.com/gallery/gallery-mascots/kiki-splash-2026/"), id: "other"))
        XCTAssertFalse(adapter.allowsPage(try url("https://tysontan.com/gallery/gallery-mascots/kiki-splash-2026/?x=1"), id: "6384"))
        XCTAssertFalse(adapter.allowsPage(try url("https://example.com/gallery/gallery-mascots/kiki-splash-2026/"), id: "6384"))
        XCTAssertEqual(adapter.hosts, ["tysontan.com"])
    }

    // MARK: Refresh

    func testCatalogTysonTanRefreshRefetchesTheCollectionAndRefusesGoneRecords() async throws {
        let client = TysonTanFixtureClient(
            bodies: [1: Self.tysonBody([Self.tysonPost(id: 6384, title: "Kiki Paints Over the Waves",
                                                       slug: "kiki-splash-2026", content: Self.kikiSplashContent)])],
            headers: ["X-WP-Total": "1", "X-WP-TotalPages": "1"])
        let adapter = TysonTanCatalogAdapter()
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        let result = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        let reference = try XCTUnwrap(result.wallpapers.first)
        // Fresh rights: the same observed pages, and the same grant re-derived from them.
        let fresh = try await adapter.refresh(reference, transport: transport)
        XCTAssertEqual(client.requestedURLs.map(\.absoluteString),
                       [Self.observedCollectionURLs[0], Self.observedCollectionURLs[0]])
        XCTAssertEqual(fresh.wallpaperID, reference.wallpaperID)
        XCTAssertEqual(fresh.originalURL, reference.originalURL)
        XCTAssertNil(fresh.useRestriction)

        // A saved work the collection no longer carries refreshes to ineligible instead of guessing.
        let gone = WallpaperReference(providerIdentifier: reference.providerIdentifier, wallpaperID: "424242",
                                      sourcePageURL: reference.sourcePageURL, originalURL: reference.originalURL,
                                      previewURL: reference.previewURL, thumbnailURL: reference.thumbnailURL,
                                      width: 0, height: 0, uploader: reference.uploader, tags: [], cachedLocalPath: nil,
                                      title: reference.title, license: reference.license, licenseVersion: reference.licenseVersion,
                                      licenseURL: reference.licenseURL, catalog: reference.catalog)
        do { _ = try await adapter.refresh(gone, transport: transport); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }

        // A malformed identifier refuses before any request is issued.
        let before = client.requestedURLs.count
        let malformed = WallpaperReference(providerIdentifier: reference.providerIdentifier, wallpaperID: "drop-table",
                                           sourcePageURL: reference.sourcePageURL, originalURL: reference.originalURL,
                                           previewURL: reference.previewURL, thumbnailURL: reference.thumbnailURL,
                                           width: 0, height: 0, uploader: reference.uploader, tags: [], cachedLocalPath: nil,
                                           title: reference.title, license: reference.license, licenseVersion: reference.licenseVersion,
                                           licenseURL: reference.licenseURL, catalog: reference.catalog)
        do { _ = try await adapter.refresh(malformed, transport: transport); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        XCTAssertEqual(client.requestedURLs.count, before)
    }

    // MARK: Per-work license (post 4113, Gracie the Pirate Gazelle)

    private static let gracieRelease = "Sharing culture, Gracie is released it under Creative Commons Zero (Public Domain) license, "
        + "you can use her for any purpose without restrictions."
    private static let gracieUploads = "https://tysontan.com/wp-content/uploads/electrichearts_20171204_gazelletracker_gracie"

    private static func gracieContent(license: String, extra: String = "") -> String {
        "<figure><img src=\"\(gracieUploads)-810x1024.jpg\"/><figcaption>Gracie the Pirate Gazelle | "
            + "<a href=\"\(gracieUploads).png\">Download Fullsize</a></figcaption></figure>" + extra + license
    }

    private static func gracie(_ license: String, extra: String = "") throws -> WallpaperReference {
        try XCTUnwrap(TysonTanCatalogAdapter.reference(from: tysonRecord(
            id: 4113, title: "Gracie the Pirate Gazelle", slug: "gracie-2017",
            content: gracieContent(license: license, extra: extra))))
    }

    func testCatalogTysonTanCC0SectionLicensesOnlyThatWork() throws {
        let h = "<h3>Public domain license</h3>"
        let work = try Self.gracie(h + "<p>\(Self.gracieRelease)</p>")
        XCTAssertEqual(work.licenseDescription, "CC0 1.0")
        XCTAssertEqual(work.licenseURL?.absoluteString, "https://creativecommons.org/publicdomain/zero/1.0/")
        XCTAssertEqual(work.originalURL.absoluteString, Self.gracieUploads + ".png")
        XCTAssertEqual(work.thumbnailURL.absoluteString, Self.gracieUploads + "-810x1024.jpg")
        XCTAssertEqual(try Self.gracie(h + "<p>Gracie the Pirate Gazelle is released under CC0.</p>").licenseDescription, "CC0 1.0")
        XCTAssertNotNil(CatalogLibrary.licensePage(for: work))
        XCTAssertEqual(work.catalog?.credit, "Tyson Tan (钛山)", "a waiver carries no copyright marker")
        XCTAssertEqual(work.exportCredit, "Tyson Tan (钛山)")
        XCTAssertEqual(work.displayCredit, "by Tyson Tan (钛山)")
        XCTAssertFalse(work.isBrowseOnly)

        // Incidental CC0 mentions outside the work's own license heading never relabel it.
        let normal = try Self.gracie("", extra: "<p>The reference photo is Creative Commons Zero.</p>")
        XCTAssertEqual(normal.licenseDescription, "CC BY-SA 4.0")
        XCTAssertEqual(normal.catalog?.credit, "© Tyson Tan (钛山)")

        // A mismatched subject, no work subject, conflicts and other licenses fall back to the source link.
        for section in [h + "<p>Bella is released it under Creative Commons Zero (Public Domain) license, you can use her.</p>",
                        h + "<p>Creative Commons Zero (Public Domain) license, you can use her for any purpose.</p>",
                        h + "<p>Gracie is CC0, but the reference photo is not.</p>",
                        h + "<p>Gracie is released it under Creative Commons Zero. Gracie is CC BY-SA.</p>",
                        h + "<p>Gracie is in the public domain.</p>",
                        "<h3>License</h3><p>Gracie is released under Creative Commons Zero.</p>"] {
            let fallback = try Self.gracie(section)
            XCTAssertTrue(fallback.isBrowseOnly, section)
            XCTAssertNil(fallback.license)
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: fallback))
        }
    }

    // MARK: Persistence compatibility

    func testCatalogTysonTanJoinsTheSourcesWithoutDisturbingTheExistingTen() throws {
        // The existing ten keep their persisted raw values and order; the new case only appends.
        XCTAssertEqual(Array(RemoteProviderID.allCases.prefix(10)).map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa",
                        "portfolios"])
        XCTAssertEqual(RemoteProviderID.tysonTan.rawValue, "tysonTan")
        XCTAssertTrue(RemoteProviderID.tysonTan.isCatalog)
        XCTAssertFalse(RemoteProviderID.tysonTan.filtersPublishedCatalog)
        XCTAssertEqual(RemoteProviderID.tysonTan.displayName, "Tyson Tan (钛山)")
        let saved = WallpaperReference(providerIdentifier: "tysonTan", wallpaperID: "6384",
                                       sourcePageURL: URL(string: "https://tysontan.com/gallery/gallery-mascots/kiki-splash-2026/")!,
                                       originalURL: URL(string: "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_full.png")!,
                                       previewURL: URL(string: "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg")!,
                                       thumbnailURL: URL(string: "https://tysontan.com/wp-content/uploads/electrichearts_20250824A_kiki_4K-1024x512.jpg")!,
                                       width: 0, height: 0, uploader: "Tyson Tan (钛山)", tags: ["mascot"], cachedLocalPath: nil,
                                       title: "Kiki Paints Over the Waves", license: "CC BY-SA", licenseVersion: "4.0",
                                       licenseURL: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!,
                                       catalog: CatalogRecord(creator: TysonTanCatalogAdapter.creator, credit: "© Tyson Tan (钛山)",
                                                              browseOnly: false))
        let decoded = try JSONDecoder().decode(WallpaperReference.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded, saved)
        XCTAssertEqual(decoded.identityKey, "tysonTan:6384")
    }
}

/// Serves one body per collection page, with the observed headers, and remembers every requested URL.
private final class TysonTanFixtureClient: NetworkClient, @unchecked Sendable {
    private let lock = NSLock()
    private let bodies: [Int: Data]
    private let headers: [String: String]
    private(set) var requestedURLs: [URL] = []

    init(bodies: [Int: Data], headers: [String: String] = [:]) {
        self.bodies = bodies
        self.headers = headers
    }

    private func respond(for request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        lock.lock()
        requestedURLs.append(url)
        lock.unlock()
        let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "page" })?.value.flatMap(Int.init) ?? 1
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url, statusCode: bodies[page] == nil ? 400 : 200, httpVersion: "HTTP/1.1",
            headerFields: bodies[page] == nil ? ["Content-Type": "application/json; charset=UTF-8"]
                                              : headers.merging(["Content-Type": "application/json; charset=UTF-8"]) { $1 }))
        return (bodies[page] ?? Data(), response)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try respond(for: request)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try respond(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}
