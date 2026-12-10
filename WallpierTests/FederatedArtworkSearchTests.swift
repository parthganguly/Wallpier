import XCTest
@testable import Wallpier

private actor FederatedGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

private actor FederatedCalls {
    private var counts: [RemoteProviderID: Int] = [:]
    func increment(_ provider: RemoteProviderID) -> Int {
        counts[provider, default: 0] += 1
        return counts[provider]!
    }
    func count(_ provider: RemoteProviderID) -> Int { counts[provider, default: 0] }
}

extension WallpierTests {
    private static func federatedPage(_ rows: [WallpaperReference], page: Int = 1, last: Int = 1,
                                      hidden: Int = 0) -> RemoteSearchPage {
        RemoteSearchPage(wallpapers: rows, currentPage: page, lastPage: last, total: rows.count,
                         rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil), hiddenCount: hidden)
    }

    @MainActor
    func testFederatedPublishesEarlyBalancesSourcesAndPreservesBufferedPage() async throws {
        let quick = MorevnaCatalogAdapter.reviewed.map(MorevnaCatalogAdapter.reference(for:))
        let slow = WesnothCatalogAdapter.reviewed.prefix(3).map(WesnothCatalogAdapter.reference(for:))
        let gate = FederatedGate(), calls = FederatedCalls()
        let early = expectation(description: "Quick source visible"), finished = expectation(description: "Both sources settled")
        let engine = FederatedArtworkSearch { provider, _, page, _ in
            _ = await calls.increment(provider)
            if provider == .wesnoth { await gate.wait(); return Self.federatedPage(slow) }
            return Self.federatedPage(quick, page: page)
        }
        var snapshots: [FederatedArtworkSearch.Snapshot] = []
        var sawEarly = false, sawEnd = false
        engine.start(query: "fixture", sources: [.init(provider: .morevna, query: "anime"), .init(provider: .wesnoth, query: "landscape")]) { snap in
            if let last = snapshots.last { XCTAssertEqual(Array(snap.results.prefix(last.results.count)), last.results) }
            snapshots.append(snap)
            if snap.isSearching, !snap.results.isEmpty, !sawEarly { sawEarly = true; early.fulfill() }
            if !snap.isSearching, !sawEnd { sawEnd = true; finished.fulfill() }
        }
        await fulfillment(of: [early], timeout: 3)
        XCTAssertEqual(snapshots.last?.results, Array(quick.prefix(6)))
        await gate.open()
        await fulfillment(of: [finished], timeout: 3)
        let settled = try XCTUnwrap(snapshots.last)
        XCTAssertEqual(settled.sources.map(\.acceptedCount), [6,3])
        XCTAssertEqual(settled.results, Array(quick.prefix(6)) + slow)
        XCTAssertTrue(settled.sources[0].hasMore)
        engine.loadMore(.morevna)
        XCTAssertEqual(snapshots.last?.results.count, quick.count + slow.count)
        XCTAssertEqual(snapshots.last?.sources[0].hasMore, false)
        let requests = await calls.count(.morevna)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testFederatedRetainsFailedPrefixAndRetriesOnlyThrottledSource() async throws {
        let quick = MorevnaCatalogAdapter.reviewed.map(MorevnaCatalogAdapter.reference(for:))
        let slow = WesnothCatalogAdapter.reviewed.map(WesnothCatalogAdapter.reference(for:))
        let calls = FederatedCalls()
        var now = Date(timeIntervalSince1970: 1000)
        let first = expectation(description: "Source has cooldown"), retry = expectation(description: "Retry succeeded")
        let engine = FederatedArtworkSearch(now: { now }) { provider, _, _, progress in
            let attempt = await calls.increment(provider)
            guard provider == .morevna else { return Self.federatedPage(slow) }
            if attempt == 1 {
                await progress?([quick[0]], nil)
                throw RemoteProviderError.rateLimited(retryAfter: 60)
            }
            return Self.federatedPage(quick)
        }
        var latest: FederatedArtworkSearch.Snapshot?
        var sawFirst = false, sawRetry = false
        engine.start(query: "test", sources: [.init(provider: .morevna, query: "anime"), .init(provider: .wesnoth, query: "landscape")]) { snap in
            latest = snap
            if !snap.isSearching, case .cooldown = snap.sources[0].status, !sawFirst {
                sawFirst = true; first.fulfill()
            }
            if !snap.isSearching, snap.sources[0].status == .ready, !sawRetry {
                sawRetry = true; retry.fulfill()
            }
        }
        await fulfillment(of: [first], timeout: 3)
        let prefix = try XCTUnwrap(latest).results
        XCTAssertTrue(prefix.contains(quick[0]))
        engine.retry(.morevna)
        let earlyAttempts = await calls.count(.morevna)
        XCTAssertEqual(earlyAttempts, 1)
        now.addTimeInterval(61)
        engine.retry(.morevna)
        await fulfillment(of: [retry], timeout: 3)
        let rows = try XCTUnwrap(latest).results
        XCTAssertEqual(Array(rows.prefix(prefix.count)), prefix)
        XCTAssertEqual(Set(rows.map(\.identityKey)).count, rows.count)
        let untouched = await calls.count(.wesnoth)
        XCTAssertEqual(untouched, 1)
    }

    @MainActor
    func testFederatedRestartIgnoresLateProgressAndUsesNativeEligibility() async throws {
        let gate = FederatedGate()
        let staleStarted = expectation(description: "Old call started"), staleReturned = expectation(description: "Old call returned")
        let complete = expectation(description: "New query settled")
        let all = PortfolioCatalogAdapter.records.map(PortfolioCatalogAdapter.reference(for:))
        let engine = FederatedArtworkSearch { _, options, _, progress in
            if options.query == "old" {
                staleStarted.fulfill()
                await gate.wait()
                await progress?(all, nil)
                staleReturned.fulfill()
                return Self.federatedPage(all)
            }
            return Self.federatedPage([all[0], all[0], all[2], all[1]], hidden: 3)
        }
        var oldCalls = 0
        engine.start(query: "old", sources: [.init(provider: .portfolios, query: "old")]) { _ in oldCalls += 1 }
        await fulfillment(of: [staleStarted], timeout: 3)
        let atRestart = oldCalls
        var latest: FederatedArtworkSearch.Snapshot?
        engine.start(query: "new", sources: [.init(provider: .portfolios, query: "new")], filter: .usableOnly) { snap in
            latest = snap
            if !snap.isSearching { complete.fulfill() }
        }
        await gate.open()
        await fulfillment(of: [complete, staleReturned], timeout: 3)
        XCTAssertEqual(oldCalls, atRestart)
        XCTAssertEqual(latest?.results, [all[0],all[1]])
        XCTAssertEqual(latest?.sources.first?.hiddenCount, 4)
    }

    @MainActor
    func testFederatedDeduplicatesCorroboratedIdentityAcrossSourcesButKeepsRightsVariants() async throws {
        let seed = MorevnaCatalogAdapter.reference(for: MorevnaCatalogAdapter.reviewed[0])
        func variant(_ id: String) throws -> WallpaperReference {
            let encoded = try JSONEncoder().encode(seed)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            object["providerIdentifier"] = RemoteProviderID.wesnoth.rawValue
            object["wallpaperID"] = id
            return try JSONDecoder().decode(WallpaperReference.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let exact = try variant("same")
        var newCredit = try variant("different-credit")
        newCredit.catalog = CatalogRecord(creator: seed.catalog?.creator, credit: "A different attribution", browseOnly: false)
        var newLicense = try variant("different-license")
        newLicense.licenseVersion = "3.0"
        var noCreator = try variant("unverified-maker")
        noCreator.catalog = CatalogRecord(credit: seed.catalog?.credit)
        var sameTitle = WesnothCatalogAdapter.reference(for: WesnothCatalogAdapter.reviewed[0])
        sameTitle.title = seed.title
        let finish = expectation(description: "All variants considered")
        let variants = [exact, newCredit, newLicense, noCreator, sameTitle]
        let engine = FederatedArtworkSearch { provider, _, _, _ in
            Self.federatedPage(provider == .morevna ? [seed] : variants)
        }
        engine.start(query: "art", sources: [.init(provider: .morevna, query: "art"), .init(provider: .wesnoth, query: "art")]) { snap in
            guard !snap.isSearching else { return }
            let ids = Set(snap.results.map(\.identityKey))
            XCTAssertEqual(ids.intersection([seed.identityKey, exact.identityKey]).count, 1)
            XCTAssertTrue(Set(variants.dropFirst().map(\.identityKey)).isSubset(of: ids))
            XCTAssertEqual(ids.count, 5)
            finish.fulfill()
        }
        await fulfillment(of: [finish], timeout: 3)
    }

    @MainActor
    func testArtworkRoutingRecognizesFacetsAndOnlyNominatesMatchingSpecialists() {
        typealias Search = FederatedArtworkSearch
        XCTAssertEqual(Search.interpret("  David Revoy  ").facets, [.artist])
        XCTAssertEqual(Search.routes(for: "David Revoy").first?.provider, .revoyFramasoft)
        XCTAssertEqual(Search.routes(for: "Kathrin Polikeit").first?.provider, .wesnoth)
        XCTAssertEqual(Search.routes(for: "Laboratory").first?.provider, .morevna)
        XCTAssertEqual(Search.routes(for: "Roman Temple").first?.provider, .zeroAD)
        XCTAssertEqual(Search.interpret("Japanese birds").facets, [.subject, .geography])
        XCTAssertEqual(Search.interpret("Art Nouveau poster").facets, [.medium, .style])
        XCTAssertEqual(Search.interpret("Venice watercolor").facets, [.geography, .medium])
        XCTAssertEqual(Search.interpret("unlisted artist or subject").facets, [.subject])
        XCTAssertEqual(Search.routes(for: "  Ångström unlisted  ").map(\.query), ["Ångström unlisted", "Ångström unlisted"])
        XCTAssertFalse(Search.routes(for: "Roman Temple invented extra words").contains { $0.provider == .zeroAD })
        XCTAssertEqual(Set(Search.supportedProviders).count, Search.supportedProviders.count)
    }

    @MainActor
    func testFederatedLiteralRoutesPreserveTermsAndThemesExposeProviderTerms() {
        let exact = FederatedArtworkSearch.routes(for: "  Gothic architecture  ")
        XCTAssertEqual(exact.map(\.query), Array(repeating: "Gothic architecture", count: 3))
        XCTAssertTrue(exact.contains { $0.provider == .met })
        XCTAssertTrue(FederatedArtworkSearch.routes(for: " ").isEmpty)
        XCTAssertTrue(FederatedArtworkSearch.Theme.space.routes.contains { $0.provider == .portfolios && $0.query == "Sagittarius" })
        XCTAssertTrue(FederatedArtworkSearch.Theme.japaneseLandscape.routes.contains { $0.provider == .nga && !$0.query.isEmpty })
    }
}
