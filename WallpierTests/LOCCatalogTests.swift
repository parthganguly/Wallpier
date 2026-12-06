import CryptoKit
import Foundation
import ImageIO
import XCTest
@testable import Wallpier

/// Library of Congress Free to Use and Reuse dataset: fixtures only, no network. Every store here is injected and
/// memory-only or in a private temporary directory, never the user's Application Support.
extension WallpierTests {
    func testLOCCorpusJoinsValidatesAndGatesDownloads() async throws {
        let fixture = try LOCFixture()
        let corpus = try LOCCorpus.build(metadata: fixture.metadata, manifest: fixture.manifest)
        // The bad object_key row and the record with no manifest row are dropped; the rest join on Id == item_id.
        XCTAssertEqual(Set(corpus.records.map(\.id)),
                       ["2016832837_1", "2000000001_1", "2000000002_1", "2000000003_1", "2000000004_1", "2000000005_1", "2000000006_1"])
        XCTAssertEqual(corpus.asOf, "2021-09-04")
        // Only explicit public domain, Index == the manifest file, the approved type: no-known-restrictions never downloads.
        XCTAssertEqual(Set(corpus.records.filter(\.isDownloadEligible).map(\.id)), ["2000000001_1", "2000000005_1"])
        let sample = try XCTUnwrap(corpus.byID["2016832837_1"])
        XCTAssertEqual(sample.rights, .noKnownRestrictions)
        XCTAssertTrue(sample.isPreviewable)
        XCTAssertEqual(sample.statement, "No known restrictions on publication.", "the generic advisory is not the item's statement")
        let reference = LOCCatalogAdapter.reference(for: sample)
        XCTAssertTrue(reference.catalog?.browseOnly == true)
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        XCTAssertEqual(corpus.byID["2000000002_1"]?.hasMatchingIndex, false)
        XCTAssertEqual(corpus.byID["2000000003_1"]?.rights, .unstated)
        XCTAssertEqual(corpus.byID["2000000004_1"]?.rights, .restricted)
        XCTAssertEqual(corpus.byID["2000000006_1"]?.isStillImage, false)
        for id in ["2000000003_1", "2000000004_1"] { XCTAssertEqual(corpus.byID[id]?.isPreviewable, false) }
        let eligible = LOCCatalogAdapter.reference(for: try XCTUnwrap(corpus.byID["2000000001_1"]))
        XCTAssertNil(eligible.useRestriction)
        XCTAssertNil(eligible.licenseURL, "an item's rights statement is not a license")
        XCTAssertTrue(eligible.licenseDescription?.contains("not a license") == true)
        XCTAssertEqual(eligible.width, 0, "pixel size is unknown until the file is inspected")
        XCTAssertThrowsError(try LOCCorpus.build(metadata: Data("[]".utf8), manifest: fixture.manifest))
        XCTAssertThrowsError(try LOCCorpus.build(metadata: Data("not json".utf8), manifest: fixture.manifest))
    }

    func testLOCSearchStaysInsideTheDatasetAndNeverInventsArtists() async throws {
        let fixture = try LOCFixture()
        let store = LOCCorpusStore(directory: nil)
        let adapter = LOCCatalogAdapter(store: store)
        let transport = CatalogTransport(hosts: adapter.hosts, client: fixture.client)
        func ids(_ query: String, creator: CatalogCreator? = nil) async throws -> [String] {
            try await adapter.search(CatalogSearchOptions(query: query, creator: creator), page: 1, transport: transport)
                .wallpapers.map(\.wallpaperID)
        }
        let all = try await ids("")
        XCTAssertEqual(all.count, 7, "an empty query browses the whole dataset")
        do {
            let actual = try await ids("sports")
            XCTAssertEqual(actual, ["2016832837_1"], "by Set")
        }
        do {
            let actual = try await ids("TENNIS player")
            XCTAssertEqual(actual, ["2016832837_1"], "case-insensitive, tokens ANDed")
        }
        do {
            let actual = try await ids("tennis poster")
            XCTAssertEqual(actual, [])
        }
        do {
            let actual = try await ids("bain news")
            XCTAssertEqual(actual, ["2016832837_1"], "by creator name")
        }
        let exact = CatalogCreator(id: "Bain News Service", name: "Bain News Service")
        do {
            let actual = try await ids("", creator: exact)
            XCTAssertEqual(actual, ["2016832837_1"])
        }
        do {
            let actual = try await ids("", creator: CatalogCreator(id: "Bain", name: "Bain"))
            XCTAssertEqual(actual, [], "exact names only")
        }
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual([page.total, page.lastPage], [7, 1])
        XCTAssertFalse(page.hasMorePages)
        let beyond = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
        XCTAssertTrue(beyond.wallpapers.isEmpty)
        do {
            let actual = try await ids("")
            XCTAssertEqual(actual, all, "a stable order")
        }
        XCTAssertTrue(page.wallpapers.allSatisfy { $0.catalog?.creator == nil }, "no invented stable artist IDs")
        XCTAssertTrue(LOCCatalogAdapter.searchLabel(store: store).contains("within the LoC Free to Use and Reuse dataset"))
        XCTAssertTrue(LOCCatalogAdapter.searchLabel(store: store).contains("2021-09-04"))
        XCTAssertEqual(LOCCatalogAdapter.searchLabel(store: LOCCorpusStore(directory: nil)),
                       "Search within the LoC Free to Use and Reuse dataset")
    }

    @MainActor
    func testLOCCreditsUseExactRolesAndVerbatimDates() throws {
        let fixture = try LOCFixture()
        let corpus = try LOCCorpus.build(metadata: fixture.metadata, manifest: fixture.manifest)
        func reference(_ id: String) throws -> WallpaperReference { LOCCatalogAdapter.reference(for: try XCTUnwrap(corpus.byID[id])) }
        let photographer = try reference("2016832837_1")
        XCTAssertEqual(photographer.catalog?.credit, "Photographer: Bain News Service")
        XCTAssertNil(photographer.uploader, "a photographer is not credited as the artist")
        XCTAssertEqual(photographer.catalog?.dateText, "[19]22 May 31.")
        let artist = try reference("2000000001_1")
        XCTAssertEqual(artist.catalog?.credit, "Artist: Artist, Ann, 1900-1980")
        XCTAssertEqual(artist.uploader, "Artist, Ann, 1900-1980")
        XCTAssertEqual(artist.catalog?.dateText, "1922")
        let unlabeled = try reference("2000000005_1")
        XCTAssertEqual(unlabeled.catalog?.credit, "Creator (role not stated): Press Co. · Contributor (LoC record): Jones, J.")
        XCTAssertNil(unlabeled.uploader)
        XCTAssertEqual(unlabeled.catalog?.dateText, "18??")
        XCTAssertNil(try reference("2000000003_1").catalog?.dateText, "an empty date array is no date")
        for id in corpus.byID.keys {
            let text = try reference(id).catalog.map { "\($0.credit ?? "") \($0.rightsStatement ?? "")" } ?? ""
            XCTAssertFalse(text.lowercased().contains("master"))
        }
        let notice = MainWindowController.locRightsNotice(for: photographer)
        XCTAssertTrue(notice.contains("Dataset JPEG scan (released derivative; not the original)"))
        XCTAssertTrue(notice.contains("“No known restrictions on publication.” (not a license)"))
        XCTAssertEqual(RemoteProviderID.locFreeToUse.displayName, "LoC Free to Use and Reuse")
    }

    func testLOCOnlyTheManifestFileAndTheItemPageAreAllowed() async throws {
        let fixture = try LOCFixture()
        let store = LOCCorpusStore(directory: nil)
        let adapter = LOCCatalogAdapter(store: store)
        XCTAssertEqual(adapter.hosts, ["data.labs.loc.gov"])
        let media = "https://data.labs.loc.gov/free-to-use/data/"
        func url(_ string: String) throws -> URL { try XCTUnwrap(URL(string: string)) }
        // Before the corpus is in memory only the exact file shape passes; the download re-checks everything.
        XCTAssertTrue(adapter.allowsMedia(try url(media + "2016832837_1.jpg"), id: "2016832837_1", original: false))
        for bad in [media + "2016832837_1.tif", media + "2016832837_2.jpg", media + "other_1.jpg", media + "2016832837_1.jpg?x=1",
                    "https://tile.loc.gov/storage-services/service/pnp/2016832837_1.jpg", "https://www.loc.gov/item/2016832837/",
                    "http://data.labs.loc.gov/free-to-use/data/2016832837_1.jpg",
                    "https://data.labs.loc.gov.example/free-to-use/data/2016832837_1.jpg"] {
            XCTAssertFalse(adapter.allowsMedia(try url(bad), id: "2016832837_1", original: false), bad)
        }
        XCTAssertFalse(adapter.allowsMedia(try url(media + "2016832837_1.jpg"), id: "../x", original: false))
        XCTAssertTrue(adapter.allowsPage(try url("https://www.loc.gov/item/2016832837/"), id: "2016832837_1"))
        XCTAssertFalse(adapter.allowsPage(try url("https://www.loc.gov/item/2016832837/manifest.json"), id: "2016832837_1"))
        XCTAssertFalse(adapter.allowsPage(try url("https://www.loc.gov/item/2000000001/"), id: "2016832837_1"))
        XCTAssertFalse(adapter.allowsPage(try url("https://example.org/item/2016832837/"), id: "2016832837_1"))

        let transport = CatalogTransport(hosts: adapter.hosts, client: fixture.client)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        // With the corpus loaded, a record's rights decide: no image for empty or advisory rights, no download unless explicit.
        XCTAssertFalse(adapter.allowsMedia(try url(media + "2000000003_1.jpg"), id: "2000000003_1", original: false))
        XCTAssertTrue(adapter.allowsMedia(try url(media + "2016832837_1.jpg"), id: "2016832837_1", original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(media + "2016832837_1.jpg"), id: "2016832837_1", original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(media + "2000000001_1.jpg"), id: "2000000001_1", original: true))
        XCTAssertEqual(adapter.expectedMD5(for: "2000000001_1"), fixture.imageMD5)
        XCTAssertEqual(adapter.expectedByteCount(for: "2000000001_1"), Int64(fixture.image.count))
        XCTAssertTrue(fixture.client.requested.allSatisfy { $0.host == "data.labs.loc.gov" }, "loc.gov is never fetched")
        XCTAssertEqual(Set(fixture.client.requested.map(\.path)), ["/free-to-use/metadata.json", "/free-to-use/manifest.json"])
    }

    func testLOCPairRequestsOverlapAndPublishTogether() async throws {
        let fixture = try LOCFixture()
        let store = LOCCorpusStore(directory: nil)
        let transport = CatalogTransport(hosts: ["data.labs.loc.gov"], client: fixture.client)
        let bothStarted = expectation(description: "Both publisher files requested before either returns")
        bothStarted.expectedFulfillmentCount = 2
        let gate = LOCResponseGate()
        fixture.client.beforeReply = { _ in
            bothStarted.fulfill()
            await gate.wait()
        }

        async let first = store.corpus(using: transport)
        async let joined = store.corpus(using: transport)
        await fulfillment(of: [bothStarted], timeout: 5)
        XCTAssertNil(store.snapshot)
        await gate.open()
        let (a, b) = try await (first, joined)
        XCTAssertTrue(a === b)
        XCTAssertEqual(a.records.count, 7)
        XCTAssertEqual(fixture.client.requested.count, 2)
    }

    func testLOCOverlappingRateLimitsKeepTheLongestWait() async throws {
        let fixture = try LOCFixture()
        let meta = LOCCorpusStore.metadataURL, manifest = LOCCorpusStore.manifestURL
        fixture.client.retryDelays = [meta: 1, manifest: 60]
        let held = LOCResponseGate()
        let started = expectation(description: "Metadata request admitted")
        fixture.client.beforeReply = { request in
            if request.url == meta {
                started.fulfill()
                await held.wait()
            }
        }
        let transport = CatalogTransport(hosts: ["data.labs.loc.gov"], client: fixture.client)
        func retryDelay(_ url: URL) async throws -> TimeInterval {
            do {
                _ = try await transport.conditionalBytes(from: url, etag: nil)
                XCTFail("Expected a rate limit")
                return 0
            } catch RemoteProviderError.rateLimited(let delay) {
                return try XCTUnwrap(delay)
            }
        }

        async let late = retryDelay(meta)
        await fulfillment(of: [started], timeout: 5)
        let first = try await retryDelay(manifest)
        await held.open()
        let second = try await late
        let retry = try await retryDelay(manifest)
        XCTAssertEqual(first, 60)
        XCTAssertGreaterThan(second, 1, "The late one-second response must report the outstanding longer wait")
        XCTAssertGreaterThan(retry, 1, "A new caller must observe the same cooldown")
        XCTAssertEqual(fixture.client.requested.count, 2)
    }

    func testLOCRightsReusePreservesStatementBytes() throws {
        let fixture = try LOCFixture()
        var rows = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture.metadata) as? [[String: Any]])
        let cases = [("2000000001", "Café."), ("2000000002", "Cafe\u{301}.")]
        for (lccn, text) in cases {
            let index = try XCTUnwrap(rows.firstIndex { ($0["Id"] as? String)?.contains(lccn) == true })
            rows[index]["Rights"] = ["Public domain. " + text]
            rows[index]["Title"] = ["\u{2003}" + text + "\n"]
        }
        let data = try JSONSerialization.data(withJSONObject: rows)
        let corpus = try LOCCorpus.build(metadata: data, manifest: fixture.manifest)
        for (lccn, text) in cases {
            let record = try XCTUnwrap(corpus.byID[lccn + "_1"])
            XCTAssertEqual(Array(record.statement!.utf8), Array(("Public domain. " + text).utf8))
            XCTAssertEqual(Array(record.title.utf8), Array(text.utf8))
        }
    }

    func testLOCStoreKeepsATransactionalPairAndRevalidatesByETag() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try LOCFixture()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let transport = CatalogTransport(hosts: ["data.labs.loc.gov"], client: fixture.client)

        let first = LOCCorpusStore(directory: directory, now: { clock })
        let loaded = try await first.corpus(using: transport)
        XCTAssertEqual(loaded.records.count, 7)
        XCTAssertEqual(fixture.client.requested.count, 2)
        let pairs = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("pair-") }
        XCTAssertEqual(pairs.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("current.json").path))

        // A new launch within four hours reads the saved pair and asks for nothing.
        let second = LOCCorpusStore(directory: directory, now: { clock })
        _ = try await second.corpus(using: transport)
        XCTAssertEqual(fixture.client.requested.count, 2)

        // After four hours both files are revalidated by ETag; two 304s reuse the pair without re-parsing it.
        clock.addTimeInterval(LOCCorpusStore.revalidateInterval + 60)
        let reused = try await second.corpus(using: transport)
        XCTAssertTrue(reused === second.snapshot)
        XCTAssertEqual(fixture.client.requested.count, 4)
        XCTAssertEqual(fixture.client.notModified, 2)

        // New metadata (one file changed, the manifest 304) swaps in atomically: the record loses its explicit rights.
        clock.addTimeInterval(LOCCorpusStore.revalidateInterval + 60)
        fixture.client.metadata = try fixture.metadataReplacing("Public domain.", with: "Rights status not evaluated.")
        fixture.client.metadataTag = "\"m2\""
        let adapter = LOCCatalogAdapter(store: second)
        let saved = LOCCatalogAdapter.reference(for: try XCTUnwrap(loaded.byID["2000000001_1"]))
        XCTAssertNil(saved.useRestriction)
        let refreshed = try await adapter.refresh(saved, transport: transport)
        XCTAssertEqual(refreshed.identityKey, saved.identityKey)
        XCTAssertEqual(refreshed.useRestriction, .catalogBrowseOnly, "changed rights are no longer eligible")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("pair-") }.count, 1)

        // A truncated or invalid body keeps the last good pair, in memory and on disk.
        clock.addTimeInterval(LOCCorpusStore.revalidateInterval + 60)
        let before = try Data(contentsOf: directory.appendingPathComponent("current.json"))
        fixture.client.metadata = Data("[{\"Id\": ".utf8)
        fixture.client.metadataTag = "\"m3\""
        let kept = try await second.corpus(using: transport)
        XCTAssertEqual(kept.byID["2000000001_1"]?.rights, .restricted)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("current.json")), before)
        let relaunch = LOCCorpusStore(directory: directory, now: { clock })
        XCTAssertEqual(relaunch.snapshot?.records.count, nil, "nothing is loaded until it is asked for")
        let relaunched = try await relaunch.corpus(using: CatalogTransport(hosts: [], client: fixture.client))
        XCTAssertEqual(relaunched.records.count, 7)

        // With nothing good to fall back to, a bad pair fails instead of showing half a corpus.
        let empty = LOCCorpusStore(directory: nil)
        do { _ = try await empty.corpus(using: transport); XCTFail("expected invalid data") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        XCTAssertNil(empty.snapshot)

        // The manifest cap is one megabyte.
        fixture.client.manifest = Data(count: Int(LOCCorpusStore.manifestLimit) + 1)
        fixture.client.manifestTag = "\"f9\""
        do { _ = try await LOCCorpusStore(directory: nil).corpus(using: transport); XCTFail("expected originalTooLarge") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .originalTooLarge) }
    }

    func testLOCDefaultCacheNeverOpensTheLiveAppData() throws {
        // Under XCTest there is no disk cache at all unless a test directory is injected explicitly.
        XCTAssertNil(LOCCorpusStore.defaultDirectory())
        XCTAssertNil(LOCCorpusStore.defaultDirectory(environment: [:], underTests: true))
        XCTAssertNil(LOCCorpusStore.defaultDirectory(environment: ["WALLPIER_LOC_CACHE_DIR": ""], underTests: true))
        let injected = LOCCorpusStore.defaultDirectory(environment: ["WALLPIER_LOC_CACHE_DIR": "/tmp/wallpier-loc-test"], underTests: false)
        XCTAssertEqual(injected?.path, "/tmp/wallpier-loc-test")
        // In the app it is its own folder next to, never inside or equal to, the state file's folder.
        let live = try XCTUnwrap(LOCCorpusStore.defaultDirectory(environment: [:], underTests: false))
        XCTAssertEqual(live.lastPathComponent, "LibraryOfCongress")
        XCTAssertNotEqual(live, WallpaperStateStore().stateURL.deletingLastPathComponent())
    }

    func testLOCDownloadRequiresManifestLengthMD5AndAnApprovedJPEG() async throws {
        LOCCorpusStore.shared.reset()
        defer { LOCCorpusStore.shared.reset() }
        let fixture = try LOCFixture()
        let library = CatalogLibrary(client: fixture.client)
        let page = try await library.search(.locFreeToUse, query: CatalogSearchOptions(query: ""), page: 1)
        let eligible = try XCTUnwrap(page.wallpapers.first { $0.wallpaperID == "2000000001_1" })
        let advisory = try XCTUnwrap(page.wallpapers.first { $0.wallpaperID == "2016832837_1" })
        let wrongIndex = try XCTUnwrap(page.wallpapers.first { $0.wallpaperID == "2000000002_1" })
        XCTAssertEqual(page.wallpapers.filter { $0.useRestriction == nil }.count, 2)

        // No known restrictions, or a mismatched Index, can browse but never download.
        for reference in [advisory, wrongIndex] {
            do { _ = try await library.checkedReference(for: reference); XCTFail("expected browse-only") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .catalogBrowseOnly) }
            do { _ = try await library.downloadOriginal(for: reference); XCTFail("expected ineligible") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        }
        XCTAssertNotNil(CatalogLibrary.sourcePage(for: advisory), "the official item can still be opened for review")

        let checked = try await library.checkedReference(for: eligible)
        let (file, downloaded) = try await library.downloadOriginal(for: checked)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual([downloaded.width, downloaded.height], [8, 8], "size comes from the downloaded bytes")
        XCTAssertEqual(try LOCCatalogAdapter.md5(of: file), fixture.imageMD5)
        XCTAssertTrue(CatalogLibrary.isFaithfulOriginal(file, reference: downloaded))

        // Different bytes, even a valid JPEG of the same size, are rejected and leave no temporary file.
        fixture.client.image = try LOCFixture.jpeg(level: 200)
        do { _ = try await library.downloadOriginal(for: checked); XCTFail("changed bytes must be rejected") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .mediaRejected) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(fixture.client.deliveredFile).path))
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try fixture.client.image.write(to: other)
        defer { try? FileManager.default.removeItem(at: other) }
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(other, reference: downloaded), "a cached copy must also match")

        // A redirect off data.labs.loc.gov (tile or www) is untrusted.
        fixture.client.image = try LOCFixture.jpeg(level: 120)
        for target in ["https://tile.loc.gov/2000000001_1.jpg", "https://www.loc.gov/2000000001_1.jpg"] {
            fixture.client.redirect = URL(string: target)
            do { _ = try await library.downloadOriginal(for: checked); XCTFail("expected untrustedURL") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .untrustedURL) }
        }
        fixture.client.redirect = nil

        // A changed manifest record is caught by the refresh before any download.
        fixture.client.manifestTag = "\"f2\""
        fixture.client.manifest = try fixture.manifestWithEligibleMD5(String(repeating: "a", count: 32))
        _ = try await LOCCorpusStore.shared.corpus(using: CatalogTransport(hosts: ["data.labs.loc.gov"], client: fixture.client),
                                                   forceRevalidate: true)
        do { _ = try await library.downloadOriginal(for: checked); XCTFail("stale bytes must be rejected") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .mediaRejected) }
    }

    func testLOCExistingProvidersKeepTheirBehaviour() {
        for provider in RemoteProviderID.allCases where provider != .locFreeToUse {
            XCTAssertNotEqual(provider.displayName, RemoteProviderID.locFreeToUse.displayName)
        }
        // Sources without a manifest never pin: their download path is unchanged.
        XCTAssertFalse(PortfolioCatalogAdapter().pinsDownloads)
        XCTAssertNil(PortfolioCatalogAdapter().expectedMD5(for: "waves"))
        XCTAssertTrue(LOCCatalogAdapter(store: LOCCorpusStore(directory: nil)).pinsDownloads)
    }
}

// MARK: - Fixture

private actor LOCResponseGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

private final class LOCFixtureClient: NetworkClient, @unchecked Sendable {
    var metadata = Data(), manifest = Data(), image = Data()
    var metadataTag = "\"m1\"", manifestTag = "\"f1\""
    var redirect: URL?
    var beforeReply: ((URLRequest) async -> Void)?
    var retryDelays: [URL: Int] = [:]
    private let lock = NSLock()
    private(set) var requested: [URL] = []
    private(set) var notModified = 0
    private(set) var deliveredFile: URL?

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (file, response) = try await download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        return (try Data(contentsOf: file), response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        await beforeReply?(request)
        return try response(for: request)
    }

    private func response(for request: URLRequest) throws -> (URL, HTTPURLResponse) {
        lock.lock()
        defer { lock.unlock() }
        let url = try XCTUnwrap(request.url)
        requested.append(url)
        var body: Data, tag: String?, mime = "application/json"
        switch url.path {
        case "/free-to-use/metadata.json": body = metadata; tag = metadataTag
        case "/free-to-use/manifest.json": body = manifest; tag = manifestTag
        default: body = image; mime = "binary/octet-stream"
        }
        var status = 200
        if let tag, request.value(forHTTPHeaderField: "If-None-Match") == tag { status = 304; body = Data(); notModified += 1 }
        var headers = ["Content-Type": mime]
        headers["ETag"] = tag
        if let delay = retryDelays[url] {
            status = 429
            headers["Retry-After"] = String(delay)
            body = Data()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        if url.path.hasPrefix("/free-to-use/data/") { deliveredFile = file }
        let response = try XCTUnwrap(HTTPURLResponse(url: redirect ?? url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        return (file, response)
    }
}

private struct LOCFixture {
    let client = LOCFixtureClient()
    let image: Data
    let imageMD5: String
    let metadata: Data
    let manifest: Data

    init() throws {
        image = try Self.jpeg(level: 60)
        imageMD5 = Insecure.MD5.hash(data: image).map { String(format: "%02x", $0) }.joined()
        let advisory = "<p>The Library of Congress does not&nbsp;own rights to material  in its collections. Therefore, it does not "
            + "license or charge permission fees  for use of such material.</p>\n<p>Ultimately, it is the researcher's obligation to "
            + "assess copyright or other use restrictions.</p>\n"
        let records: [[String: Any]] = [
            Self.record("2016832837", "[Tennis player] / Bain News Service", [advisory, "No known restrictions on publication."],
                        creators: [["Name": "Bain News Service", "Role": "photographer"]], set: "Sports",
                        date: "1922", dateText: "[19]22 May 31."),
            Self.record("2000000001", "Eligible poster", [advisory, "Public domain."],
                        creators: [["Name": "Artist, Ann, 1900-1980", "Role": "artist"]], set: "Posters", date: ["1922"]),
            Self.record("2000000002", "Wrong index", ["Public domain."], index: 2, set: "Posters"),
            Self.record("2000000003", "No rights", [], set: "Posters", date: []),
            Self.record("2000000004", "Not evaluated", ["Rights status not evaluated."], set: "Posters"),
            Self.record("2000000005", "Unlabelled names", ["Public domain."], creators: [["Name": "Press Co."]],
                        contributors: [["Name": NSNull()], ["Name": "Jones, J."]], set: "Posters", dateText: "18??"),
            Self.record("2000000006", "A map", ["Public domain."], type: ["Map"], set: "Posters"),
            Self.record("2000000007", "Bad object key", ["Public domain."], set: "Posters"),
            Self.record("2000000008", "No manifest row", ["Public domain."], set: "Posters")
        ]
        metadata = try JSONSerialization.data(withJSONObject: records)
        manifest = try Self.manifestData(imageMD5: imageMD5, size: image.count, eligibleMD5: nil)
        client.metadata = metadata
        client.manifest = manifest
        client.image = image
    }

    func metadataReplacing(_ old: String, with new: String) throws -> Data {
        let text = try XCTUnwrap(String(data: metadata, encoding: .utf8))
        return Data(text.replacingOccurrences(of: old, with: new).utf8)
    }

    func manifestWithEligibleMD5(_ md5: String) throws -> Data {
        try Self.manifestData(imageMD5: imageMD5, size: image.count, eligibleMD5: md5)
    }

    private static func manifestData(imageMD5: String, size: Int, eligibleMD5: String?) throws -> Data {
        let prefix = "data.labs.loc.gov/free-to-use/data/"
        func row(_ lccn: String, md5: String = String(repeating: "0", count: 32), size: Int = 100, key: String? = nil) -> [Any] {
            ["\(lccn)_1.jpg", "http://www.loc.gov/item/\(lccn)/", md5, size, key ?? "\(prefix)\(lccn)_1.jpg"]
        }
        let rows: [[Any]] = [
            row("2016832837"), row("2000000001", md5: eligibleMD5 ?? imageMD5, size: size), row("2000000002"), row("2000000003"),
            row("2000000004"), row("2000000005"), row("2000000006"),
            row("2000000007", key: "tile.loc.gov/storage-services/2000000007_1.jpg")
        ]
        return try JSONSerialization.data(withJSONObject: ["cols": ["filename", "item_id", "md5", "size", "object_key"], "rows": rows])
    }

    private static func record(_ lccn: String, _ title: String, _ rights: [String], creators: [[String: Any]] = [],
                               contributors: [[String: Any]] = [], index: Int = 1, type: [String] = ["Still image"],
                               set: String, date: Any = "1922", dateText: String? = nil) -> [String: Any] {
        var fields: [String: Any] = [
            "Id": "http://www.loc.gov/item/\(lccn)/", "Url": "https://www.loc.gov/item/\(lccn)/", "Title": title,
            "Rights": rights, "Creators": creators, "Contributors": contributors, "Index": index,
            "Type_of_resource": type, "Set": [set], "Date": date,
            "Subjects": lccn == "2016832837" ? ["tennis", "athletes"] : [],
            "Last_updated_in_api": "2021-09-04T13:27:59.583Z"
        ]
        if let dateText { fields["Date_text"] = dateText }
        return fields
    }

    static func jpeg(level: UInt8) throws -> Data {
        let pixels = [UInt8](repeating: level, count: 64)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(width: 8, height: 8, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 8,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
