import Foundation
import ImageIO
import XCTest
@testable import Wallpier

extension WallpierTests {
    func testWallhavenExportRechecksExactSFWRenditionAndFile() async throws {
        let id = "9oe8yd"
        let page = try XCTUnwrap(URL(string: "https://wallhaven.cc/w/\(id)"))
        let original = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/9o/wallhaven-\(id).png"))
        let preview = try XCTUnwrap(URL(string: "https://th.wallhaven.cc/lg/9o/\(id).jpg"))
        let snapshot = WallpaperReference(providerIdentifier: "wallhaven", wallpaperID: id, sourcePageURL: page,
                                          originalURL: original, previewURL: preview, thumbnailURL: preview,
                                          width: 2, height: 1, uploader: nil, tags: [], cachedLocalPath: nil)
        let image = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGP4z8DA0PAfAAgAAn+cRUBOAAAAAElFTkSuQmCC"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try image.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        func provider(purity: String = "sfw", path: URL? = nil, mime: String = "image/png", width: Int = 2,
                      pageURL: URL? = nil, finalURL: URL? = nil) throws -> WallhavenProvider {
            let data: [String: Any] = ["id": id, "url": (pageURL ?? page).absoluteString, "path": (path ?? original).absoluteString,
                                       "purity": purity, "file_type": mime, "file_size": image.count,
                                       "dimension_x": width, "dimension_y": 1,
                                       "thumbs": ["large": preview.absoluteString, "small": preview.absoluteString]]
            let payload = try JSONSerialization.data(withJSONObject: ["data": data])
            return WallhavenProvider(client: CatalogFixtureClient(body: payload, finalURL: finalURL))
        }
        let matching = try await provider().checkedExportOriginal(for: snapshot)
        XCTAssertEqual(matching.reference.identityKey, snapshot.identityKey)
        XCTAssertTrue(matching.accepts(file))
        let differentDimensions = try await provider(width: 3).checkedExportOriginal(for: snapshot)
        XCTAssertFalse(differentDimensions.accepts(file))

        let wrongHost = try XCTUnwrap(URL(string: "https://example.org/full/9o/wallhaven-\(id).png"))
        let wrongPrefix = try XCTUnwrap(URL(string: "https://w.wallhaven.cc/full/aa/wallhaven-\(id).png"))
        let rejected = try [provider(purity: "sketchy"), provider(path: wrongHost), provider(path: wrongPrefix),
                            provider(path: preview), provider(mime: "image/jpeg"), provider(pageURL: wrongHost),
                            provider(finalURL: wrongHost)]
        for service in rejected {
            do {
                _ = try await service.checkedExportOriginal(for: snapshot)
                XCTFail("Unverified Wallhaven records must not authorize export")
            } catch {
                XCTAssertNotNil(error as? LocalizedError)
            }
        }
    }

    func testCatalogMetRejectsBlankImagesAndAmbiguousCreators() throws {
        func record(publicDomain: Bool = true, original: String, creatorID: Int = 161947,
                    displayName: String = "Vincent van Gogh") throws -> MetCatalogAdapter.MetObject {
            let fields: [String: Any] = [
                "objectID": 436535, "isPublicDomain": publicDomain, "primaryImage": original,
                "primaryImageSmall": "https://images.metmuseum.org/CRDImages/ep/web-large/DP-42549-001.jpg",
                "objectURL": "https://www.metmuseum.org/art/collection/search/436535",
                "title": "Wheat Field with Cypresses", "artistDisplayName": displayName,
                "constituents": [["constituentID": creatorID, "name": "Vincent van Gogh", "role": "Artist"]]
            ]
            return try JSONDecoder().decode(MetCatalogAdapter.MetObject.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let original = "https://images.metmuseum.org/CRDImages/ep/original/DP-42549-001.jpg"
        let accepted = try XCTUnwrap(MetCatalogAdapter.reference(from: record(original: original)))
        XCTAssertEqual(accepted.catalog?.creator?.id, "161947")
        XCTAssertNil(MetCatalogAdapter.reference(from: try record(publicDomain: false, original: "")))
        XCTAssertNil(MetCatalogAdapter.reference(from: try record(original: "")))
        XCTAssertNil(MetCatalogAdapter.reference(from: try record(original: original.replacingOccurrences(of: ".org/", with: ".org.example/"))))
        let after = try XCTUnwrap(MetCatalogAdapter.reference(from: record(original: original, displayName: "After Vincent van Gogh")))
        XCTAssertNil(after.catalog?.creator)
        XCTAssertEqual(after.displayCreator, "After Vincent van Gogh")
        let other = try XCTUnwrap(MetCatalogAdapter.reference(from: record(original: original, creatorID: 100)))
        XCTAssertEqual(other.displayCreator, accepted.displayCreator)
        XCTAssertNotEqual(other.catalog?.creator?.id, accepted.catalog?.creator?.id)
    }

    func testCatalogWellcomeUsesImageRightsAndExactContributorRole() throws {
        func record(license: String, status: String, role: String) throws -> WellcomeCatalogAdapter.ImageRecord {
            let fields: [String: Any] = [
                "id": "x6f4u54f",
                "locations": [[
                    "url": "https://iiif.wellcomecollection.org/image/V0026440ER/info.json",
                    "locationType": ["id": "iiif-image"], "license": ["id": license],
                    "accessConditions": [["status": ["id": status]]], "credit": "Wellcome Collection"
                ]],
                "source": ["id": "h5e3bnr6", "title": "Tharp Mountain Girdlestone. Photograph.",
                           "contributors": [["agent": ["id": "usqyr9ur", "label": "J. Thomson"], "roles": [["label": role]]]]]
            ]
            return try JSONDecoder().decode(WellcomeCatalogAdapter.ImageRecord.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let allowed = try record(license: "pdm", status: "open", role: "Photographer")
        XCTAssertEqual(WellcomeCatalogAdapter.reference(from: allowed, width: 1251, height: 1682)?.catalog?.creator?.id, "usqyr9ur")
        let bookseller = try record(license: "pdm", status: "open", role: "Bookseller")
        XCTAssertNil(WellcomeCatalogAdapter.reference(from: bookseller, width: 1251, height: 1682)?.catalog?.creator)
        for denied in [try record(license: "cc-by-nc", status: "open", role: "Photographer"),
                       try record(license: "pdm", status: "restricted", role: "Photographer")] {
            XCTAssertNil(WellcomeCatalogAdapter.reference(from: denied, width: 1251, height: 1682))
        }
    }

    func testCatalogNASARejectsThirdPartyCredits() throws {
        func record(photographer: String? = nil, secondary: String? = nil, description: String? = nil) -> NASACatalogAdapter.DataRecord {
            NASACatalogAdapter.DataRecord(center: "JSC", nasa_id: "as10-27-3890", title: "Earth rises", media_type: "image",
                                          photographer: photographer, secondary_creator: secondary,
                                          description: description, keywords: ["APOLLO PROJECT"])
        }
        XCTAssertEqual(NASACatalogAdapter.credit(for: record()), "NASA/JSC")
        XCTAssertEqual(NASACatalogAdapter.credit(for: record(photographer: "NASA")), "NASA")
        XCTAssertNil(NASACatalogAdapter.credit(for: record(photographer: "NASA", secondary: "NASA/JPL-Caltech/Harvard-Smithsonian CfA")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(photographer: "NASA", description: "Image courtesy of another archive")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(photographer: "NASA", description: "&copy; illustrator")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(photographer: "NASA/JPL")))
    }

    func testCatalogDigitalMediaUsesReviewedFilesAndPinnedUpstream() throws {
        let pepper = PepperCatalogAdapter()
        let base = "https://www.peppercarrot.com/0_sources/0ther/wallpapers/hi-res/"
        let artwork = "2023-03-30_Concept-art-for-a-fictive-video-game-Save-Point_by-David-Revoy"
        let exact = try XCTUnwrap(URL(string: base + artwork + ".jpg"))
        XCTAssertTrue(pepper.allowsMedia(exact, id: artwork, original: true))
        XCTAssertFalse(pepper.allowsMedia(exact, id: artwork, original: false))
        let other = "2026-11-04_Cepper-and-Parrot_by-David-Revoy"
        XCTAssertFalse(pepper.allowsMedia(try XCTUnwrap(URL(string: base + other + ".jpg")), id: other, original: true))
        let plasma = PlasmaCatalogAdapter()
        let root = "https://raw.githubusercontent.com/KDE/plasma-workspace-wallpapers/"
        let suffix = "/PastelHills/contents/images/3200x2000.jpg"
        let pinned = root + "333c72796f9d9306f51bfb16088ad4e986e76e45" + suffix
        XCTAssertTrue(plasma.allowsMedia(try XCTUnwrap(URL(string: pinned)), id: "PastelHills", original: true))
        XCTAssertFalse(plasma.allowsMedia(try XCTUnwrap(URL(string: root + "master" + suffix)), id: "PastelHills", original: true))
        XCTAssertFalse(plasma.allowsMedia(try XCTUnwrap(URL(string: pinned + "?unexpected=1")), id: "PastelHills", original: true))
    }

    func testCatalogInaturalistGatesPhotoLicenseAndKeepsCredit() async throws {
        func observation(_ id: Int, license: String) -> [String: Any] {
            let photo = id + 100
            return ["id": id, "taxon": ["name": "Aves"], "photos": [[
                "id": photo, "license_code": license, "hidden": false,
                "url": "https://inaturalist-open-data.s3.amazonaws.com/photos/\(photo)/square.jpg",
                "attribution": "Photo credit", "original_dimensions": ["width": 1920, "height": 1080]
            ]]]
        }
        let result = ["page": 1, "total_results": 2,
                      "results": [observation(1, license: "cc-by"), observation(2, license: "cc0")]] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: result)
        let client = CatalogFixtureClient(body: data)
        let adapter = INaturalistCatalogAdapter()
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        let page = try await adapter.search(CatalogSearchOptions(query: "birds"), page: 1, transport: transport)
        XCTAssertEqual(page.hiddenCount, 1)
        let reference = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(reference.wallpaperID, "2-102")
        XCTAssertEqual(reference.catalog?.credit, "Photo credit")
        XCTAssertNil(reference.displayCreator)
        XCTAssertTrue(adapter.allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(reference.originalURL, id: "2-101", original: true))
    }

    func testCatalogTransportRetractRedirectAndBackOffOn429() async throws {
        let endpoint = try XCTUnwrap(URL(string: "https://catalog.example/search"))
        let throttled = CatalogFixtureClient(status: 429, headers: ["Retry-After": "8"])
        let transport = CatalogTransport(hosts: ["catalog.example"], client: throttled)
        do {
            _ = try await transport.bytes(from: endpoint)
            XCTFail("Expected provider throttle")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .rateLimited(retryAfter: 8))
        }
        do {
            _ = try await transport.bytes(from: endpoint)
            XCTFail("Expected local throttle")
        } catch RemoteProviderError.rateLimited(let wait) {
            XCTAssertGreaterThan(wait ?? 0, 0)
        }
        let unsafe = try XCTUnwrap(URL(string: "https://catalog.example/other"))
        let redirect = CatalogTransport(hosts: ["catalog.example"], client: CatalogFixtureClient(finalURL: unsafe))
        do {
            _ = try await redirect.bytes(from: endpoint)
            XCTFail("Expected URL policy to reject resource change")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .untrustedURL)
        }
    }

    func testCatalogStatePreservesIndependentQueriesAndBrowseOnlyRights() throws {
        let url = try XCTUnwrap(URL(string: "https://www.metmuseum.org/art/collection/search/436535"))
        let reference = WallpaperReference(providerIdentifier: RemoteProviderID.met.rawValue, wallpaperID: "436535",
                                           sourcePageURL: url, originalURL: url, previewURL: url, thumbnailURL: url,
                                           width: 0, height: 0, uploader: nil, tags: [], cachedLocalPath: nil,
                                           catalog: CatalogRecord(credit: "Published credit", browseOnly: true))
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        var state = WallpaperState()
        state.catalogQueries = ["nasa": "Earth", "met": "Van Gogh"]
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.catalogQueries, state.catalogQueries)
    }

    // MARK: Artist Portfolios

    func testCatalogPortfoliosReviewedRecordsAreSelfConsistent() throws {
        let adapter = PortfolioCatalogAdapter()
        let records = PortfolioCatalogAdapter.records
        XCTAssertEqual(Set(records.map(\.id)).count, records.count)
        XCTAssertEqual(records.filter { !$0.browseOnly }.count, 5)
        for record in records {
            for text in [record.original, record.thumbnail, record.page, record.artistURL, record.licenseURL] {
                let url = try XCTUnwrap(URL(string: text), text)
                XCTAssertTrue(CatalogURL.isHTTPS(url), text)
            }
            XCTAssertTrue(adapter.hosts.contains(try XCTUnwrap(URL(string: record.original)?.host)))
            XCTAssertTrue(adapter.hosts.contains(try XCTUnwrap(URL(string: record.thumbnail)?.host)))
            XCTAssertNotNil(record.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
            XCTAssertFalse(record.creatorID.isEmpty)
            let reference = PortfolioCatalogAdapter.reference(for: record)
            XCTAssertNotNil(CatalogLibrary.licensePage(for: reference), record.id)
            XCTAssertEqual(reference.catalog?.creator?.name, record.artist)
            // Browse-only is exactly what the baseline receipt would refuse: too many pixels, bytes or pixels per side.
            let fits = record.bytes <= CatalogLibrary.maximumOriginalBytes
                && record.width * record.height <= CatalogLibrary.maximumImagePixels
                && max(record.width, record.height) <= 16_384
            XCTAssertEqual(record.browseOnly, !fits, record.id)
            XCTAssertEqual(reference.useRestriction == nil, fits, record.id)
        }
        // The commissioning party is credited but is never the creator.
        let adventurers = try XCTUnwrap(records.first { $0.id == "adventurers" })
        XCTAssertEqual(adventurers.artist, "Albert Weand")
        XCTAssertEqual(adventurers.credit, "Albert Weand · commission and creative input by Offirmo")
        XCTAssertFalse(adventurers.creatorID.lowercased().contains("offirmo"))
        XCTAssertEqual(adventurers.license, "CC BY")
    }

    func testCatalogPortfoliosAllowOnlyExactReviewedURLs() throws {
        let adapter = PortfolioCatalogAdapter()
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        let waves = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "waves" })
        let parasol = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "parasol" })
        let sky = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "sagittarius a@2x" })
        XCTAssertTrue(adapter.allowsMedia(try url(waves.original), id: "waves", original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(waves.thumbnail), id: "waves", original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(waves.thumbnail), id: "waves", original: true))
        // Another record's original, paired with this record's ID.
        XCTAssertFalse(adapter.allowsMedia(try url(parasol.original), id: "waves", original: true))
        // A different file on the same host, a query, a fragment and a different commit on the shared GitHub host.
        XCTAssertFalse(adapter.allowsMedia(try url("https://tysontan.com/wp-content/uploads/other.png"), id: "waves", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(waves.original + "?x=1"), id: "waves", original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(waves.original + "#x"), id: "waves", original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(sky.original), id: sky.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(sky.original.replacingOccurrences(of: "4322c31", with: "0000000")),
                                           id: sky.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url("https://raw.githubusercontent.com/KDE/plasma-workspace-wallpapers/master/a.png"),
                                           id: sky.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(waves.original), id: "unreviewed", original: true))
        // Pages: the work page and the artist's own page for that record, and nothing else.
        XCTAssertTrue(adapter.allowsPage(try url(waves.page), id: "waves"))
        XCTAssertTrue(adapter.allowsPage(try url(waves.artistURL), id: "waves"))
        XCTAssertFalse(adapter.allowsPage(try url(parasol.page), id: "waves"))
        XCTAssertFalse(adapter.allowsPage(try url("https://www.offirmo.net/"), id: "adventurers"))
        XCTAssertEqual(adapter.hosts, ["tysontan.com", "www.offirmo.net", "raw.githubusercontent.com"])
    }

    func testCatalogPortfoliosPivotCreditAndBrowseOnly() async throws {
        let library = CatalogLibrary(client: CatalogFixtureClient())
        let kiki = try await library.search(.portfolios, query: CatalogSearchOptions(query: "Kiki"), page: 1)
        XCTAssertEqual(kiki.wallpapers.map(\.wallpaperID), ["waves", "parasol", "canvas"])
        let tan = try XCTUnwrap(kiki.wallpapers.first?.catalog?.creator)
        let pivot = try await library.search(.portfolios, query: CatalogSearchOptions(query: "", creator: tan), page: 1)
        XCTAssertEqual(pivot.wallpapers.map(\.wallpaperID), ["waves", "parasol", "canvas", "libbie"])
        XCTAssertEqual(pivot.wallpapers.map(\.isBrowseOnly), [false, false, true, true])
        XCTAssertEqual(pivot.wallpapers.last?.useRestriction, .catalogBrowseOnly)
        // Browse-only works keep their source link and thumbnail, and no substitute original.
        let libbie = try XCTUnwrap(pivot.wallpapers.last)
        XCTAssertNotNil(CatalogLibrary.sourcePage(for: libbie))
        XCTAssertNotNil(libbie.galleryThumbnailURL(large: false))
        do { _ = try await library.downloadOriginal(for: libbie); XCTFail("browse-only work must not download") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }

        let fantasy = try await library.search(.portfolios, query: CatalogSearchOptions(query: "Adventurers"), page: 1)
        let weand = try XCTUnwrap(fantasy.wallpapers.first)
        XCTAssertEqual(weand.displayCreator, "Albert Weand")
        XCTAssertEqual(weand.catalog?.credit, "Albert Weand · commission and creative input by Offirmo")
        let creator = try XCTUnwrap(weand.catalog?.creator)
        let byWeand = try await library.search(.portfolios, query: CatalogSearchOptions(query: "", creator: creator), page: 1)
        XCTAssertEqual(byWeand.wallpapers.map(\.wallpaperID), ["adventurers"])
        let byOfferer = try await library.search(
            .portfolios, query: CatalogSearchOptions(query: "", creator: CatalogCreator(id: "Offirmo", name: "Offirmo")), page: 1)
        XCTAssertTrue(byOfferer.wallpapers.isEmpty)
        // Both game scenes are settable and labelled as game artwork with their real size.
        let scenes = try await library.search(.portfolios, query: CatalogSearchOptions(query: "Flivver"), page: 1).wallpapers
        XCTAssertEqual(scenes.first?.tags, ["game artwork"])
        XCTAssertEqual(scenes.first.map { [$0.width, $0.height] }, [1080, 660])
    }

    func testCatalogPortfoliosDigestPinRejectsChangedBytes() async throws {
        // SHA-256 of "abc", the standard test vector.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try WallpaperHistoryStore.sha256(of: file),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertNil(PlasmaCatalogAdapter().expectedSHA256(for: "PastelHills"))
        XCTAssertNil(PortfolioCatalogAdapter().expectedSHA256(for: "unreviewed"))

        // A valid PNG of exactly the reviewed dimensions, but not the reviewed bytes.
        let record = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "adventurers" })
        let context = try XCTUnwrap(CGContext(data: nil, width: record.width, height: record.height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let png = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let client = RecordingDownloadClient(body: png as Data, mime: "image/png")
        let reference = PortfolioCatalogAdapter.reference(for: record)
        try (png as Data).write(to: file)
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(file, reference: reference), "The cache also requires the pinned bytes")
        do {
            _ = try await CatalogLibrary(client: client).downloadOriginal(for: reference)
            XCTFail("changed bytes must be rejected")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
        }
        let delivered = try XCTUnwrap(client.deliveredFile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: delivered.path), "rejected download left a temporary file")
    }

    func testCatalogPortfoliosStateCompatibility() async throws {
        // Existing providers keep their persisted raw values; the new case only appends.
        XCTAssertEqual(RemoteProviderID.allCases.map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa",
                        "portfolios", "nga"])
        let met = try XCTUnwrap(URL(string: "https://www.metmuseum.org/art/collection/search/436535"))
        let existing = WallpaperReference(providerIdentifier: "met", wallpaperID: "436535", sourcePageURL: met, originalURL: met,
                                          previewURL: met, thumbnailURL: met, width: 0, height: 0, uploader: nil, tags: [],
                                          cachedLocalPath: nil, catalog: CatalogRecord(credit: "Published credit", browseOnly: true))
        let portfolio = PortfolioCatalogAdapter.reference(for: try XCTUnwrap(PortfolioCatalogAdapter.records.first))
        var state = WallpaperState()
        state.favorites = [existing, portfolio]
        state.discoverProvider = .portfolios
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.favorites, [existing, portfolio])
        XCTAssertEqual(decoded.discoverProvider, .portfolios)
        XCTAssertEqual(decoded.favorites.first?.isBrowseOnly, true)
        XCTAssertEqual(decoded.favorites.last?.useRestriction, nil)

        // A saved work the reviewed list no longer carries refreshes to ineligible instead of crashing.
        let gone = WallpaperReference(
            providerIdentifier: portfolio.providerIdentifier, wallpaperID: "removed", sourcePageURL: portfolio.sourcePageURL,
            originalURL: portfolio.originalURL, previewURL: portfolio.previewURL, thumbnailURL: portfolio.thumbnailURL,
            width: portfolio.width, height: portfolio.height, uploader: portfolio.uploader, tags: [], cachedLocalPath: nil,
            title: portfolio.title, license: portfolio.license, licenseVersion: portfolio.licenseVersion,
            licenseURL: portfolio.licenseURL, catalog: portfolio.catalog)
        XCTAssertEqual(gone.useRestriction, .catalogBrowseOnly)
        XCTAssertNil(gone.galleryThumbnailURL(large: false))
        do { _ = try await CatalogLibrary(client: CatalogFixtureClient()).checkedReference(for: gone); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        do {
            _ = try await PortfolioCatalogAdapter().refresh(gone, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient()))
            XCTFail("expected a refusal")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
    }

    /// Opt-in and bounded: one real 11 MB download from the publisher. Run with WALLPIER_LIVE_PORTFOLIOS=1; never in CI.
    func testLivePortfoliosAdventurersOriginalMatchesItsPinnedDigest() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WALLPIER_LIVE_PORTFOLIOS"] == "1", "live check is opt-in")
        let record = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "adventurers" })
        let (file, reference) = try await CatalogLibrary().downloadOriginal(for: PortfolioCatalogAdapter.reference(for: record))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual([reference.width, reference.height], [record.width, record.height])
        XCTAssertEqual(try WallpaperHistoryStore.sha256(of: file), record.sha256)
    }

    // MARK: National Gallery of Art

    /// One compact row, exactly as `Scripts/build-nga-corpus.py` writes it.
    private func ngaWork(_ id: String, objectID: Int = 100, title: String? = nil, date: String? = nil,
                         attribution: String? = nil, medium: String? = nil, classification: String? = nil,
                         width: Int, height: Int, thumbnail: String? = nil, artists: [[String]] = []) -> [String: Any] {
        var row: [String: Any] = [
            "i": id, "o": objectID, "w": width, "h": height,
            "th": thumbnail ?? "https://api.nga.gov/iiif/\(id)/full/!200,200/0/default.jpg"
        ]
        for (key, value) in [("t", title), ("d", date), ("a", attribution), ("m", medium), ("c", classification)] {
            if let value { row[key] = value }
        }
        if !artists.isEmpty { row["k"] = artists }
        return row
    }

    /// A corpus in the generator's exact wire format, deflated the way the generator deflates it.
    private func ngaCorpus(works: [[String: Any]]) throws -> NGACorpus {
        let document: [String: Any] = [
            "source": "nga", "commit": "343e6d65fc7d3e8f7ab6465af6e1a93ea30d8f38",
            "commitDate": "2026-11-27T11:00:46Z",
            "archiveSHA256": "3afef93336f45da1d6da7f8ea32e11f29593482aabe5667a95bc12fde31f3ad5",
            "generatedAt": "2026-11-30T00:00:00Z",
            "counts": ["rows": 1, "openaccess": 1, "qualified": works.count, "noArtist": 0, "excludedBy": [String: Int]()],
            "rows": works
        ]
        let json = try JSONSerialization.data(withJSONObject: document)
        return try NGACorpus.decode(try (json as NSData).compressed(using: .zlib) as Data)
    }

    private func ngaReference(_ id: String, title: String? = nil, width: Int = 3365, height: Int = 4332) throws -> WallpaperReference {
        let work = NGACorpus.Work(
            id: id, objectID: 17_387, title: title, date: "c. 1936", attribution: "Yolande Delasser",
            medium: "watercolor on paperboard", classification: "Index of American Design", width: width, height: height,
            thumbnail: "https://api.nga.gov/iiif/\(id)/full/!200,200/0/default.jpg",
            artists: [NGACorpus.Artist(id: "7434", name: "Yolande Delasser")])
        return try XCTUnwrap(NGACatalogAdapter.reference(for: work))
    }

    func testCatalogNGACorpusDecodeShowsThePinnedSnapshot() throws {
        let id = "00007f61-4922-417b-8f27-893ea328206c"
        let corpus = try ngaCorpus(works: [
            ngaWork(id, objectID: 17_387, title: "Gemel Bottle", date: "c. 1936", attribution: "Yolande Delasser",
                    medium: "watercolor, colored pencil, graphite, and heightening on paperboard",
                    classification: "Index of American Design", width: 3365, height: 4332,
                    artists: [["7434", "Yolande Delasser"]])
        ])
        XCTAssertEqual(corpus.header.source, "nga")
        XCTAssertEqual(corpus.header.commit, "343e6d65fc7d3e8f7ab6465af6e1a93ea30d8f38")
        XCTAssertEqual(corpus.header.commitDate, "2026-11-27T11:00:46Z")
        XCTAssertEqual(corpus.header.archiveSHA256,
                       "3afef93336f45da1d6da7f8ea32e11f29593482aabe5667a95bc12fde31f3ad5")
        let work = try XCTUnwrap(corpus.work(id: id))
        XCTAssertEqual([work.width, work.height], [3365, 4332])
        XCTAssertEqual(work.artists.map(\.name), ["Yolande Delasser"])
        XCTAssertEqual(work.artists.map(\.id), ["7434"])

        // A row with only the mandatory keys decodes with every optional field absent, never empty fiction.
        let minimal = try ngaCorpus(works: [ngaWork("00000000-0000-4000-8000-000000000001", width: 2, height: 1)])
        let bare = try XCTUnwrap(minimal.works.first)
        XCTAssertNil(bare.title); XCTAssertNil(bare.date); XCTAssertNil(bare.attribution)
        XCTAssertNil(bare.medium); XCTAssertNil(bare.classification)
        XCTAssertTrue(bare.artists.isEmpty)

        // Corrupt bytes are an error, never a silently empty corpus.
        XCTAssertThrowsError(try NGACorpus.decode(Data("not deflate".utf8)))
    }

    func testCatalogNGASearchPagingAndCreatorFilter() async throws {
        let works = (1...25).map { index -> [String: Any] in
            let id = String(format: "00000000-0000-4000-8000-%012ld", index)
            return ngaWork(id, title: index == 7 ? "Butte aux Cailles" : "Study \(index)", width: 500, height: 700,
                           artists: index % 2 == 1 ? [["24", "Félix Buhot"]] : [["31", "Mary Cassatt"]])
        }
        let adapter = NGACatalogAdapter(corpus: try ngaCorpus(works: works))
        let transport = CatalogTransport(hosts: [], client: CatalogFixtureClient())
        func search(_ query: String, creator: CatalogCreator? = nil, page: Int) async throws -> RemoteSearchPage {
            try await adapter.search(CatalogSearchOptions(query: query, creator: creator), page: page, transport: transport)
        }
        let first = try await search("", page: 1)
        XCTAssertEqual(first.wallpapers.count, 20)
        XCTAssertEqual(first.lastPage, 2)
        XCTAssertEqual(first.total, 25)
        XCTAssertEqual(first.hiddenCount, 0)
        XCTAssertTrue(first.hasMorePages)
        do {
            let actual = try await search("", page: 2).wallpapers.count
            XCTAssertEqual(actual, 5)
        }
        do {
            let actual = try await search("", page: 3).wallpapers.count
            XCTAssertEqual(actual, 0)
        }

        // Titles sort, so paging is deterministic; the titled work lands first.
        XCTAssertEqual(first.wallpapers.first?.displayTitle, "Butte aux Cailles")
        XCTAssertEqual(first.wallpapers.first?.catalog?.creator?.id, "24")

        // Search matches the title or the maker names; the creator pivot uses the constituent ID alone.
        let butte = try await search("aux Cailles", page: 1)
        XCTAssertEqual(butte.wallpapers.map(\.wallpaperID), ["00000000-0000-4000-8000-000000000007"])
        do {
            let actual = try await search("Cassatt", page: 1).total
            XCTAssertEqual(actual, 12)
        }
        do {
            let actual = try await search("", creator: CatalogCreator(id: "24", name: "Félix Buhot"), page: 1).total
            XCTAssertEqual(actual, 13)
        }
        do {
            let actual = try await search("", creator: CatalogCreator(id: "99", name: "Nobody"), page: 1).total
            XCTAssertEqual(actual, 0)
        }
    }

    func testCatalogNGAAllowsOnlyItsOwnExactOfficialMediaURLs() throws {
        let id = "00007f61-4922-417b-8f27-893ea328206c"
        let adapter = NGACatalogAdapter(corpus: try ngaCorpus(works: [ngaWork(id, width: 3365, height: 4332)]))
        let original = try XCTUnwrap(URL(string: "https://api.nga.gov/iiif/\(id)/full/full/0/default.jpg"))
        let thumbnail = try XCTUnwrap(URL(string: "https://api.nga.gov/iiif/\(id)/full/!200,200/0/default.jpg"))
        XCTAssertTrue(adapter.allowsMedia(original, id: id, original: true))
        XCTAssertTrue(adapter.allowsMedia(thumbnail, id: id, original: false))
        // The reduced rendition is never accepted as the original, and the original never as the thumbnail.
        XCTAssertFalse(adapter.allowsMedia(thumbnail, id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(original, id: id, original: false))
        // Another UUID, another size, a query, another host, and another id's URL with this id.
        let other = "00007f61-4922-417b-8f27-893ea328206d"
        XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(URL(string: "https://api.nga.gov/iiif/\(other)/full/full/0/default.jpg")),
                                          id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(URL(string: "https://api.nga.gov/iiif/\(id)/full/200,/0/default.jpg")),
                                          id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(URL(string: original.absoluteString + "?x=1")), id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(URL(string: "https://api.example.gov/iiif/\(id)/full/full/0/default.jpg")),
                                          id: id, original: true))
        XCTAssertFalse(adapter.allowsMedia(original, id: other, original: true))
        XCTAssertEqual(adapter.hosts, ["api.nga.gov"])
        // No bytes are pinned for the Gallery; identity is the record's own native dimensions.
        XCTAssertNil(adapter.expectedSHA256(for: id))
    }

    func testCatalogNGADownloadRequiresTheRecordedNativeDimensions() async throws {
        // The bundled snapshot must decode; a missing or corrupt resource is a broken build, not an empty source.
        let work = try XCTUnwrap(NGACatalogAdapter().corpus?.works.min { $0.width * $0.height < $1.width * $0.height })
        XCTAssertGreaterThan(work.height, 1)
        let reference = try XCTUnwrap(NGACatalogAdapter.reference(for: work))
        XCTAssertNil(reference.useRestriction)
        XCTAssertEqual(reference.license, "NGA Open Access")
        XCTAssertNil(reference.licenseVersion)
        XCTAssertEqual(reference.catalog?.creator?.name, work.artists.first?.name)

        // A download that decodes to exactly the record's native dimensions is accepted as the original.
        let matching = Self.imageData(width: work.width, height: work.height)
        let (_, delivered) = try await CatalogLibrary(client: RecordingDownloadClient(body: matching, mime: "image/png"))
            .downloadOriginal(for: reference)
        XCTAssertEqual([delivered.width, delivered.height], [work.width, work.height])
        let matchingFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try matching.write(to: matchingFile)
        defer { try? FileManager.default.removeItem(at: matchingFile) }
        XCTAssertTrue(CatalogLibrary.isFaithfulOriginal(matchingFile, reference: reference))

        // The Gallery's known failure mode (Sol's sample B): a reduced image. It is rejected with the
        // Gallery's own text, and a smaller file is never a faithful original.
        let reduced = Self.imageData(width: work.width, height: work.height - 1)
        do {
            _ = try await CatalogLibrary(client: RecordingDownloadClient(body: reduced, mime: "image/png"))
                .downloadOriginal(for: reference)
            XCTFail("a reduced image must not be presented as the original")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .servedReducedImage(NGACatalogAdapter.reducedImageMessage))
        }
        let reducedFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try reduced.write(to: reducedFile)
        defer { try? FileManager.default.removeItem(at: reducedFile) }
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(reducedFile, reference: reference))

        // Anything else the record does not describe keeps the generic rejection.
        do {
            _ = try await CatalogLibrary(client: RecordingDownloadClient(body: matching, mime: "text/html"))
                .downloadOriginal(for: reference)
            XCTFail("a mislabelled download must not be used")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
        }
    }

    func testCatalogNGALinksTheExactObjectAndRefreshesThePinnedSnapshot() async throws {
        let id = "00007f61-4922-417b-8f27-893ea328206c"
        let adapter = NGACatalogAdapter(corpus: try ngaCorpus(works: [ngaWork(id, objectID: 17_387, title: "Gemel Bottle",
                                                                                     width: 3365, height: 4332)]))
        let reference = try ngaReference(id, title: "Gemel Bottle")
        let expected = try XCTUnwrap(URL(string: "https://www.nga.gov/collection/art-object-page.17387.html"))
        XCTAssertEqual(reference.sourcePageURL, expected)
        XCTAssertEqual(CatalogLibrary.sourcePage(for: reference), expected)
        XCTAssertEqual(CatalogLibrary.licensePage(for: reference), NGACatalogAdapter.policyPage)
        XCTAssertEqual(reference.licenseDescription, "NGA Open Access")
        XCTAssertTrue(adapter.allowsPage(expected, id: id))
        XCTAssertFalse(adapter.allowsPage(NGACatalogAdapter.policyPage, id: id))
        let other = try XCTUnwrap(NGACatalogAdapter.sourcePage(objectID: 713))
        XCTAssertFalse(adapter.allowsPage(other, id: id))

        // Refresh hands back the pinned record under the same identity; an unknown UUID is not open access.
        let refreshed = try await adapter.refresh(reference, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient()))
        XCTAssertEqual(refreshed.identityKey, reference.identityKey)
        XCTAssertEqual([refreshed.width, refreshed.height], [3365, 4332])
        let ghost = try ngaReference("00000000-0000-4000-8000-000000000000")
        do { _ = try await adapter.refresh(ghost, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient())); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .notOpenAccess) }
        do { _ = try await CatalogLibrary(client: CatalogFixtureClient()).checkedReference(for: ghost); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogBrowseOnly) }
    }
}

/// Serves one body for any request and remembers the temporary file it handed out.
private final class RecordingDownloadClient: NetworkClient, @unchecked Sendable {
    let body: Data
    let mime: String
    private(set) var deliveredFile: URL?

    init(body: Data, mime: String) { self.body = body; self.mime = mime }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (body, try response(for: request))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        deliveredFile = file
        return (file, try response(for: request))
    }

    private func response(for request: URLRequest) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": mime]))
    }
}

private struct CatalogFixtureClient: NetworkClient {
    var body = Data()
    var status = 200
    var headers: [String: String] = [:]
    var finalURL: URL?

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(finalURL ?? request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        return (body, response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}
