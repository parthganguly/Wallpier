import Foundation
import XCTest
@testable import Wallpier

extension WallpierTests {
    // MARK: Fixtures in the documented frontpage shape (observed fields; `media` is present but never decoded)

    private func weasylRecord(_ id: Int, title: String, owner: String, login: String, rating: String = "general",
                              type: String = "submission", subtype: String? = "visual", slug: String? = nil,
                              tags: [String] = ["fanart"], link: String? = nil) -> [String: Any] {
        var record: [String: Any] = [
            "type": type, "submitid": id, "title": title, "rating": rating,
            "owner": owner, "owner_login": login, "tags": tags,
            "posted_at": "2026-11-30T10:23:45Z",
            // The real response's media object is deliberately present: it must be ignored entirely.
            "media": ["thumbnail": ["url": "https://cdn.weasyl.com/~\(login)/weasylcache/\(id).jpg"]]
        ]
        if let subtype { record["subtype"] = subtype }
        record["link"] = link ?? "https://www.weasyl.com/submission/\(id)" + (slug.map { "/\($0)" } ?? "")
        return record
    }

    private func weasylRecord(from json: [String: Any]) throws -> WeasylCatalogAdapter.WeasylFeedRecord {
        try JSONDecoder().decode(WeasylCatalogAdapter.WeasylFeedRecord.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func assertWeasylIneligible(_ json: [String: Any]) throws {
        XCTAssertNil(WeasylCatalogAdapter.eligible(try weasylRecord(from: json)), "record must be ineligible: \(json)")
    }

    private func weasylPayload(_ items: [Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: items)
    }

    /// The gallery route's object shape, exactly as observed in the reviewed receipt for
    /// `GET /api/users/scardonia/gallery`: the site's own page cursors, present but never used.
    private func weasylGalleryPayload(_ items: [Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["backid": NSNull(), "nextid": NSNull(), "submissions": items])
    }

    private func weasylTransport(_ payload: Data, counter: WeasylCallCounter) -> CatalogTransport {
        CatalogTransport(hosts: ["www.weasyl.com"], client: WeasylFixtureClient(payload, counter: counter))
    }

    private func weasylAdapter(_ clock: WeasylMutableClock) -> WeasylCatalogAdapter {
        WeasylCatalogAdapter(cache: WeasylFeedCache(lifetime: 180, now: { clock.now }))
    }

    private func shownWeasylSubmission() throws -> WeasylCatalogAdapter.WeasylSubmission {
        try XCTUnwrap(WeasylCatalogAdapter.eligible(try weasylRecord(from: weasylRecord(
            2634098, title: "LOVIN' THAT BRAND NEW 'E' KEY", owner: "Scardonia", login: "scardonia",
            slug: "lovin-that-brand-new-e-key"))))
    }

    // MARK: Eligibility

    func testWeasylEligibilityAcceptsOnlyVerifiedVisualGeneralSubmissions() throws {
        let accepted = try shownWeasylSubmission()
        XCTAssertEqual(accepted.id, 2634098)
        XCTAssertEqual(accepted.ownerLogin, "scardonia")
        XCTAssertEqual(accepted.owner, "Scardonia", "the display name is kept as reported, never merged with the login")
        XCTAssertEqual(accepted.link.absoluteString, "https://www.weasyl.com/submission/2634098/lovin-that-brand-new-e-key")

        try assertWeasylIneligible(weasylRecord(1, title: "t", owner: "o", login: "l", type: "character"))
        try assertWeasylIneligible(weasylRecord(2, title: "t", owner: "o", login: "l", subtype: "literature"))
        try assertWeasylIneligible(weasylRecord(3, title: "t", owner: "o", login: "l", subtype: nil))
        try assertWeasylIneligible(weasylRecord(4, title: "t", owner: "o", login: "l", rating: "mature"))
        try assertWeasylIneligible(weasylRecord(5, title: "t", owner: "o", login: "l", rating: "adult"))
        try assertWeasylIneligible(weasylRecord(0, title: "t", owner: "o", login: "l"))
        try assertWeasylIneligible(weasylRecord(-1, title: "t", owner: "o", login: "l"))
        try assertWeasylIneligible(weasylRecord(7, title: "t", owner: "o", login: "l", link: "https://www.weasyl.com/submission/999/slug"))
        try assertWeasylIneligible(weasylRecord(8, title: "t", owner: "o", login: "l", link: "https://weasyl.com/submission/8/slug"))
        try assertWeasylIneligible(weasylRecord(9, title: "t", owner: "o", login: "l", link: "http://www.weasyl.com/submission/9/slug"))
        try assertWeasylIneligible(weasylRecord(10, title: "t", owner: "o", login: "l", link: "https://www.weasyl.com/submission/10/slug?x=1"))
        try assertWeasylIneligible(weasylRecord(11, title: "t", owner: "o", login: "l", link: "https://www.weasyl.com/submission/11/slug/extra"))
        try assertWeasylIneligible(weasylRecord(12, title: "t", owner: "o", login: "l", link: "https://cdn.weasyl.com/submission/12"))
        try assertWeasylIneligible(weasylRecord(13, title: "t", owner: "o", login: "     "))
        try assertWeasylIneligible(weasylRecord(14, title: "t", owner: "o", login: String(repeating: "l", count: 61)))
        try assertWeasylIneligible(weasylRecord(15, title: "t", owner: "o", login: "l",
                                                link: "https://www.weasyl.com/submission/15/" + String(repeating: "s", count: 200)))
    }

    func testWeasylSubmissionLinkVerification() throws {
        let withSlug = try XCTUnwrap(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission/2634098/lovin-that-brand-new-e-key", id: 2634098))
        XCTAssertEqual(withSlug.pathComponents, ["/", "submission", "2634098", "lovin-that-brand-new-e-key"])
        XCTAssertNotNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission/2634098", id: 2634098))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission/2634098", id: 1))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission/abc/slug", id: 1))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission//slug", id: 1))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/character/1", id: 1))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://example.com/submission/1", id: 1))
        XCTAssertNil(WeasylCatalogAdapter.submissionLink("https://www.weasyl.com/submission/1#fragment", id: 1))
    }

    // MARK: Search over the bounded feed

    func testWeasylSearchFiltersTheBoundedFeedLocally() async throws {
        let payload = weasylPayload([
            weasylRecord(100, title: "Sage Motivational Words", owner: "Taross", login: "taross", slug: "sage"),
            weasylRecord(101, title: "quiet pond", owner: "Rowkey", login: "rowkey", slug: "pond", tags: ["landscape", "water"]),
            weasylRecord(102, title: "Hidden Draft", owner: "Taross", login: "taross", rating: "mature", slug: "draft"),
            weasylRecord(103, title: "A Character", owner: "Somebody", login: "somebody", type: "character"),
            weasylRecord(104, title: "Desert Wind", owner: "Rowkey", login: "rowkey", slug: "desert", tags: ["desert"]),
            "garbage-entry-that-decodes-as-nothing"
        ])
        let adapter = weasylAdapter(WeasylMutableClock())
        let transport = weasylTransport(payload, counter: WeasylCallCounter())

        let everything = try await adapter.search(CatalogSearchOptions(query: "  "), page: 1, transport: transport)
        XCTAssertEqual(everything.wallpapers.map(\.wallpaperID), ["100", "101", "104"])
        XCTAssertEqual(everything.total, 3)
        XCTAssertEqual(everything.currentPage, 1)
        XCTAssertEqual(everything.lastPage, 1)
        XCTAssertFalse(everything.hasMorePages, "the bounded feed is exactly one page")
        XCTAssertEqual(everything.hiddenCount, 2, "the mature and character records are hidden, not shown")

        func ids(_ query: String) async throws -> [String] {
            try await adapter.search(CatalogSearchOptions(query: query), page: 1, transport: transport).wallpapers.map(\.wallpaperID)
        }
        do {
            let actual = try await ids("pond")
            XCTAssertEqual(actual, ["101"], "title match")
        }
        do {
            let actual = try await ids("TAROSS")
            XCTAssertEqual(actual, ["100"], "login match, case-insensitive")
        }
        do {
            let actual = try await ids("Rowkey")
            XCTAssertEqual(actual, ["101", "104"], "display-name match")
        }
        do {
            let actual = try await ids("desert")
            XCTAssertEqual(actual, ["104"], "tag match")
        }
        let noMatches = try await ids("nonexistent")
        XCTAssertTrue(noMatches.isEmpty, "no match")

        do {
            _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
            XCTFail("the bounded feed has exactly one page")
        } catch let error as RemoteProviderError {
            XCTAssertEqual(error, .invalidData)
        }
    }

    // MARK: Short in-memory cache

    func testWeasylFeedCacheIsShortLivedAndNeverRefetchedWhileFresh() async throws {
        let payload = weasylPayload([weasylRecord(200, title: "one", owner: "o", login: "one-login")])
        let counter = WeasylCallCounter()
        let clock = WeasylMutableClock()
        let adapter = weasylAdapter(clock)
        let transport = weasylTransport(payload, counter: counter)

        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        clock.now = clock.now.addingTimeInterval(179)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(counter.value, 1, "a fresh feed is reused for the cache's whole lifetime")

        clock.now = clock.now.addingTimeInterval(1)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(counter.value, 2, "an expired feed is refetched on the next request, never on a timer")
    }

    // MARK: Browse-only text card

    func testWeasylReferencesAreBrowseOnlyTextCards() throws {
        let reference = WeasylCatalogAdapter.reference(for: try shownWeasylSubmission())
        XCTAssertEqual(reference.provider, .weasyl)
        XCTAssertEqual(reference.identityKey, "weasyl:2634098")
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertFalse(CatalogLibrary.canUse(reference))
        XCTAssertNil(reference.displayCreator, "the uploader account is never presented as a creator")
        XCTAssertNil(reference.displayCredit)
        XCTAssertNil(reference.exportCredit)
        XCTAssertNil(reference.galleryThumbnailURL(large: true), "no image is ever requested for a Weasyl card")
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        XCTAssertNil(reference.remotePreview)
        XCTAssertNil(reference.licenseDescription, "the feed reports no license, and none is invented")

        let card = try XCTUnwrap(WeasylCatalogAdapter.cardText(for: reference))
        XCTAssertTrue(card.contains("LOVIN' THAT BRAND NEW 'E' KEY"))
        XCTAssertTrue(card.contains("Uploaded by scardonia"))
        XCTAssertTrue(card.contains("View on Weasyl ↗"))
        XCTAssertTrue(card.contains("https://www.weasyl.com/submission/2634098/lovin-that-brand-new-e-key"))
        XCTAssertNil(card.split(separator: "\n").first { $0.lowercased().hasPrefix("by ") }, "no “by <name>” creator line")

        let page = reference.sourcePageURL
        let weasyl = WeasylCatalogAdapter()
        XCTAssertFalse(weasyl.allowsMedia(page, id: "2634098", original: false), "no media URL is allowed from Weasyl at all")
        XCTAssertFalse(weasyl.allowsMedia(page, id: "2634098", original: true))
        XCTAssertTrue(weasyl.allowsPage(page, id: "2634098"))
        XCTAssertTrue(weasyl.allowsPage(URL(string: "https://www.weasyl.com/submission/2634098")!, id: "2634098"))
        XCTAssertFalse(weasyl.allowsPage(page, id: "2634097"), "a page must name the exact ID of the work")
        XCTAssertFalse(weasyl.allowsPage(page.appendingPathComponent("x"), id: "2634098"))
        XCTAssertTrue(WeasylCatalogAdapter.scopeNotice.contains("Text only"))
        XCTAssertTrue(WeasylCatalogAdapter.scopeNotice.contains("see the artwork on Weasyl"))
        XCTAssertNil(WeasylCatalogAdapter.cardText(for: WallpaperReference(
            providerIdentifier: "wallhaven", wallpaperID: "9oe8yd", sourcePageURL: page, originalURL: page,
            previewURL: page, thumbnailURL: page, width: 2, height: 1, uploader: nil, tags: [], cachedLocalPath: nil)))
    }

    // MARK: Revalidation

    func testWeasylRefreshRevalidatesExactIdentity() async throws {
        let adapter = weasylAdapter(WeasylMutableClock())
        let shown = WeasylCatalogAdapter.reference(for: try shownWeasylSubmission())

        func refreshed(login: String, id: Int = 2634098) async throws -> WallpaperReference {
            let counter = WeasylCallCounter()
            let feed = id > 0 ? [weasylRecord(id, title: "Same Title", owner: "Scardonia", login: login, slug: "same-title")] : []
            return try await adapter.refresh(shown, transport: weasylTransport(weasylPayload(feed), counter: counter))
        }

        let same = try await refreshed(login: "scardonia")
        XCTAssertEqual(same.identityKey, shown.identityKey)
        XCTAssertEqual(same.uploader, "scardonia")

        do {
            _ = try await refreshed(login: "someone-else")
            XCTFail("a changed uploader account must not pass as the same work")
        } catch let error as RemoteProviderError { XCTAssertEqual(error, .catalogOriginalIneligible) }
        do {
            _ = try await refreshed(login: "scardonia", id: 1)
            XCTFail("a submission gone from the feed must not pass")
        } catch let error as RemoteProviderError { XCTAssertEqual(error, .catalogOriginalIneligible) }
        do {
            _ = try await adapter.refresh(shown, transport: weasylTransport(weasylPayload([]), counter: WeasylCallCounter()))
            XCTFail("an empty feed must not pass")
        } catch let error as RemoteProviderError { XCTAssertEqual(error, .catalogOriginalIneligible) }
        do {
            let foreign = WallpaperReference(providerIdentifier: "wallhaven", wallpaperID: "9oe8yd", sourcePageURL: shown.sourcePageURL,
                                             originalURL: shown.sourcePageURL, previewURL: shown.sourcePageURL, thumbnailURL: shown.sourcePageURL,
                                             width: 0, height: 0, uploader: nil, tags: [], cachedLocalPath: nil)
            _ = try await adapter.refresh(foreign, transport: weasylTransport(weasylPayload([]), counter: WeasylCallCounter()))
            XCTFail("a reference from another provider must not pass")
        } catch let error as RemoteProviderError { XCTAssertEqual(error, .catalogOriginalIneligible) }
    }

    // MARK: The documented account gallery route

    func testWeasylGalleryShowsOnlyTheExactAccountAsTextCardsWithoutMedia() async throws {
        // In the shape of the reviewed receipt for `GET /api/users/scardonia/gallery`: one response
        // holding the account's general visual submissions plus records Wallpier must refuse.
        let payload = weasylGalleryPayload([
            weasylRecord(2634098, title: "LOVIN' THAT BRAND NEW 'E' KEY", owner: "Scardonia", login: "scardonia",
                         slug: "lovin-that-brand-new-e-key"),
            weasylRecord(2633615, title: "Don't Tell the Customers", owner: "Scardonia", login: "scardonia", rating: "mature"),
            weasylRecord(2633442, title: "Foreign Account", owner: "Other Account", login: "other", slug: "foreign"),
        ])
        let account = CatalogCreator(id: "scardonia", name: "Scardonia")
        let counter = WeasylCallCounter()
        let adapter = WeasylCatalogAdapter()
        let transport = weasylTransport(payload, counter: counter)

        let page = try await adapter.search(CatalogSearchOptions(query: "", account: account), page: 1, transport: transport)
        // One fetched response is the whole sample: the site's cursors are never used, no total is invented.
        XCTAssertEqual(page.currentPage, 1)
        XCTAssertEqual(page.lastPage, 1)
        XCTAssertFalse(page.hasMorePages)
        XCTAssertEqual(page.total, page.wallpapers.count)
        do {
            _ = try await adapter.search(CatalogSearchOptions(query: "", account: account), page: 2, transport: transport)
            XCTFail("an account gallery has no second page")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        XCTAssertEqual(counter.value, 1, "the refused second page never reaches the network")
        // The request is the documented gallery route for the exact login.
        XCTAssertEqual(counter.requested.first?.absoluteString, "https://www.weasyl.com/api/users/scardonia/gallery")
        // Only the exact account's eligible visual, general-audience submissions are shown; a returned
        // account mismatch is refused, never displayed.
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID), ["2634098"])
        XCTAssertEqual(page.hiddenCount, 2, "the mature record and the other account's record stay hidden")
        let reference = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(reference.providerIdentifier, "weasyl")
        XCTAssertEqual(reference.sourcePageURL.absoluteString, "https://www.weasyl.com/submission/2634098/lovin-that-brand-new-e-key")
        // The exact account identity travels with the row, in the account role — never as the artist.
        XCTAssertEqual(reference.catalog?.account, CatalogCreator(id: "scardonia", name: "Scardonia"))
        XCTAssertNil(reference.catalog?.creator)
        XCTAssertNil(reference.displayCreator)
        XCTAssertNil(reference.displayCredit)
        XCTAssertNil(reference.exportCredit)
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertFalse(CatalogLibrary.canUse(reference))
        // Text-only: no image is ever requested for an account card.
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        XCTAssertFalse(adapter.allowsMedia(reference.sourcePageURL, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(reference.sourcePageURL, id: reference.wallpaperID, original: false))
        XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: reference.wallpaperID))
        // The card names the account sample, distinct from the frontpage's card.
        let card = try XCTUnwrap(WeasylCatalogAdapter.cardText(for: reference))
        XCTAssertTrue(card.contains("Uploaded by scardonia"))
        XCTAssertTrue(card.contains("Recent posts from this account’s gallery"))
        XCTAssertTrue(card.contains("View on Weasyl ↗"))
        // Refresh re-derives the row from a fresh fetch of the same account gallery, still the exact account.
        let refreshed = try await adapter.refresh(reference, transport: weasylTransport(payload, counter: WeasylCallCounter()))
        XCTAssertEqual(refreshed, reference)
    }

    func testWeasylGalleryDeniesUnsafeLoginsAndKeepsTheFrontpageFeed() async throws {
        let counter = WeasylCallCounter()
        let clock = WeasylMutableClock()
        let adapter = weasylAdapter(clock)
        let transport = weasylTransport(weasylPayload([weasylRecord(1, title: "one", owner: "o", login: "one-login")]), counter: counter)
        for unsafe in ["", "Scardonia", "scardonia ", " ../scardonia", "../scardonia", "scardonia/x", "-lead", "_lead", "sc@rdonia",
                       "scardonia%2F", "scárdonia", String(repeating: "s", count: 61)] {
            do {
                _ = try await adapter.search(CatalogSearchOptions(query: "", account: CatalogCreator(id: unsafe, name: "x")),
                                             page: 1, transport: transport)
                XCTFail("an unsafe account slug must be denied: \(unsafe)")
            } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        }
        XCTAssertEqual(counter.value, 0, "an unsafe login never reaches the network")
        // The frontpage array feed answers exactly as before.
        let frontpage = try await adapter.search(CatalogSearchOptions(query: "one"), page: 1, transport: transport)
        XCTAssertEqual(frontpage.wallpapers.map(\.wallpaperID), ["1"])
        XCTAssertEqual(counter.value, 1)
    }

    // MARK: Anti-abuse refusal (HTTP 403)

    func testWeasylHTTP403IsReportedOnceAndNotRepeatedImplicitly() async throws {
        let counter = WeasylCallCounter()
        let clock = WeasylMutableClock()
        let adapter = weasylAdapter(clock)
        let refusing = CatalogTransport(hosts: ["www.weasyl.com"], client: WeasylFixtureClient(Data("blocked".utf8), counter: counter, status: 403))
        let account = CatalogCreator(id: "scardonia", name: "Scardonia")

        func assertRefused(_ options: CatalogSearchOptions) async {
            do {
                _ = try await adapter.search(options, page: 1, transport: refusing)
                XCTFail("a 403 must not look like an empty result")
            } catch {
                XCTAssertEqual(error as? WeasylAccessError, .refused)
                XCTAssertTrue(error.localizedDescription.contains("HTTP 403"))
                XCTAssertTrue(error.localizedDescription.contains("View at Source"))
            }
        }
        await assertRefused(CatalogSearchOptions(query: ""))
        XCTAssertEqual(counter.value, 1)
        // Switching back to Weasyl (frontpage or gallery) within the lifetime reports it without asking again.
        await assertRefused(CatalogSearchOptions(query: ""))
        await assertRefused(CatalogSearchOptions(query: "", account: account))
        XCTAssertEqual(counter.value, 1, "no implicit repeat request after a refusal")

        // After the short lifetime an explicit retry asks once more, and a healthy answer works normally.
        clock.now = clock.now.addingTimeInterval(180)
        let healthy = weasylTransport(weasylPayload([weasylRecord(300, title: "ok", owner: "o", login: "ok-login")]), counter: counter)
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: healthy)
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID), ["300"])
        XCTAssertEqual(counter.value, 2)

        // Other failures keep their ordinary error and are not treated as a refusal.
        let other = WeasylCatalogAdapter(cache: WeasylFeedCache(lifetime: 180, now: { clock.now }))
        let failing = CatalogTransport(hosts: ["www.weasyl.com"], client: WeasylFixtureClient(Data(), counter: counter, status: 500))
        do { _ = try await other.search(CatalogSearchOptions(query: ""), page: 1, transport: failing); XCTFail() }
        catch { XCTAssertEqual(error as? RemoteProviderError, .httpStatus(500)) }
    }

    // MARK: Registry

    func testWeasylJoinsTheSourceRegistryWithoutDisturbingTheExistingTen() {
        let existing = ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa", "portfolios"]
        XCTAssertTrue(Set(existing).isSubset(of: Set(RemoteProviderID.allCases.map(\.rawValue))))
        XCTAssertTrue(RemoteProviderID.allCases.contains(.weasyl))
        XCTAssertEqual(RemoteProviderID.weasyl.rawValue, "weasyl")
        XCTAssertTrue(RemoteProviderID.weasyl.isCatalog)
        XCTAssertFalse(RemoteProviderID.weasyl.filtersPublishedCatalog)
        XCTAssertEqual(RemoteProviderID.weasyl.displayName, "Weasyl")
        XCTAssertEqual(CatalogLibrary.endpoint(for: .weasyl)?.absoluteString, "https://www.weasyl.com/frontpage")
    }
}

/// Advances time deterministically for the feed cache.
final class WeasylMutableClock {
    private let lock = NSLock()
    private var moment = Date(timeIntervalSinceReferenceDate: 765_432_100)
    var now: Date {
        get { lock.lock(); defer { lock.unlock() }; return moment }
        set { lock.lock(); defer { lock.unlock() }; moment = newValue }
    }
}

/// Counts requests, so a cached feed proves itself by not asking again, and remembers every URL, so
/// a test can prove the request was the documented route.
final class WeasylCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var urls: [URL] = []
    func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
    func record(_ url: URL) { lock.lock(); defer { lock.unlock() }; urls.append(url) }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    var requested: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

/// Serves one fixed response, in place of the network. Nothing here can reach the site.
private struct WeasylFixtureClient: NetworkClient {
    let body: Data
    let counter: WeasylCallCounter
    let status: Int

    init(_ body: Data, counter: WeasylCallCounter, status: Int = 200) {
        self.body = body
        self.counter = counter
        self.status = status
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        counter.increment()
        let url = try XCTUnwrap(request.url)
        counter.record(url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]))
        return (body, response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        return (file, response)
    }
}
