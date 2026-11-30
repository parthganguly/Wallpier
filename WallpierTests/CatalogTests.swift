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
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa", "portfolios", "flickr"])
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

    // MARK: Flickr tagged feeds

    /// A small Atom sample in the exact shape of Flickr's documented public feeds, as captured in the
    /// reviewed receipts for `photos_public.gne?tags=digitalart&format=atom` and `tags=illustration`.
    private func flickrFeed(tag: String, entries: [String]) -> String {
        """
        <?xml version="1.0" encoding="utf-8" standalone="yes"?>
        <feed xmlns="http://www.w3.org/2005/Atom"
              xmlns:dc="http://purl.org/dc/elements/1.1/"
              xmlns:flickr="urn:flickr:user"
              xmlns:media="http://search.yahoo.com/mrss/">
          <title>Recent Uploads tagged \(tag)</title>
          <link rel="self" href="http://www.flickr.com/services/feeds/photos_public.gne?tags=\(tag)&amp;format=atom" />
          <link rel="alternate" type="text/html" href="https://www.flickr.com/photos/tags/\(tag)/"/>
          <id>tag:flickr.com,2005:/photos/public/tagged/all/\(tag)</id>
          <icon>https://combo.staticflickr.com/pw/images/buddyicon.gif</icon>
          <subtitle></subtitle>
          <updated>2026-11-30T10:19:17Z</updated>
          <generator uri="https://www.flickr.com/">Flickr</generator>
          \(entries.joined())
        </feed>
        """
    }

    /// One feed entry with the fields the receipts show, plus the embeds Wallpier must ignore.
    private func flickrEntry(id: Int, slug: String = "193589205@N06", title: String = "Double Trouble",
                             author: String = "Cha Moonglow ✧ Moon Dust ☾ Owner", nsid: String? = "193589205@N06",
                             tagID: String? = nil, alternates: [String]? = nil) -> String {
        let page = alternates?.joined(separator: "\n")
            ?? "<link rel=\"alternate\" type=\"text/html\" href=\"https://www.flickr.com/photos/\(slug)/\(id)/\"/>"
        return """
            <entry>
                <title>\(title)</title>
                \(page)
                <id>\(tagID ?? "tag:flickr.com,2005:/photo/\(id)")</id>
                <published>2026-11-30T10:19:17Z</published>
                <flickr:date_taken>2026-11-30T11:05:18-08:00</flickr:date_taken>
                <content type="html">&lt;p&gt;&lt;img src=&quot;https://live.staticflickr.com/65535/\(id)_d6302ee085_m.jpg&quot; /&gt;&lt;/p&gt;</content>
                <author>
                  <name>\(author)</name>
                  <uri>https://www.flickr.com/people/\(slug)/</uri>
                  \(nsid.map { "<flickr:nsid>\($0)</flickr:nsid>" } ?? "")
                  <flickr:buddyicon>https://farm66.staticflickr.com/65535/buddyicons/\(id).jpg</flickr:buddyicon>
                </author>
                <link rel="enclosure" type="image/jpeg" href="https://live.staticflickr.com/65535/\(id)_d6302ee085_b.jpg" />
                <media:thumbnail url="https://live.staticflickr.com/65535/\(id)_d6302ee085_m.jpg" />
                <category term="digitalart" scheme="https://www.flickr.com/photos/tags/" />
            </entry>
            """
    }

    func testCatalogFlickrFeedSampleParsesTitlePageAuthorAndTagBinding() async throws {
        let feed = flickrFeed(tag: "digitalart", entries: [
            flickrEntry(id: 5_568_065_5187), flickrEntry(id: 5_568_065_5188, slug: "loanaibarramazari",
                                                         title: "Salt &amp; Pepper", author: "Loana Ibarra", nsid: "39251582@N03")
        ])
        let parsed = try FlickrFeedAdapter.parse(Data(feed.utf8))
        XCTAssertEqual(parsed.dropped, 0)
        let entry = try XCTUnwrap(parsed.entries.first)
        XCTAssertEqual(entry.title, "Double Trouble")
        XCTAssertEqual(entry.photoID, "55680655187")
        XCTAssertEqual(entry.photoPage.absoluteString, "https://www.flickr.com/photos/193589205@N06/55680655187/")
        XCTAssertEqual(entry.authorName, "Cha Moonglow ✧ Moon Dust ☾ Owner")
        XCTAssertEqual(entry.authorNSID, "193589205@N06")

        let adapter = FlickrFeedAdapter()
        let client = CountingClient(body: Data(feed.utf8))
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(page.currentPage, 1); XCTAssertEqual(page.lastPage, 2)
        let reference = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(reference.providerIdentifier, "flickr")
        XCTAssertEqual(reference.wallpaperID, "55680655187")
        XCTAssertEqual(reference.sourcePageURL, entry.photoPage)
        XCTAssertEqual(reference.tags, ["digitalart"])
        XCTAssertEqual(reference.catalog?.creator, CatalogCreator(id: "193589205@N06", name: "Cha Moonglow ✧ Moon Dust ☾ Owner"))
        XCTAssertEqual(reference.displayTitle, "Double Trouble")
        XCTAssertEqual(page.wallpapers.last?.displayTitle, "Salt & Pepper")
        // The uploader is a credit, never the artist: no creator is displayed and no "by …" credit is formed.
        XCTAssertNil(reference.displayCreator)
        XCTAssertNil(reference.displayCredit)
        // The card carries the feed's own tag page name, the exact source link, and the required notice.
        let card = try XCTUnwrap(reference.flickrCardText)
        XCTAssertTrue(card.contains("Uploaded by Cha Moonglow ✧ Moon Dust ☾ Owner"))
        XCTAssertTrue(card.contains("Recent uploads tagged digitalart"))
        XCTAssertTrue(card.contains("View on Flickr ↗"))
        XCTAssertTrue(card.contains(FlickrFeedAdapter.attributionNotice))
        // Page 2 is the illustration feed; a third page does not exist.
        let second = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
        XCTAssertEqual(second.wallpapers.first?.tags, ["illustration"])
        do {
            _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 3, transport: transport)
            XCTFail("a third page cannot exist")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
    }

    func testCatalogFlickrRejectsUnverifiedEntriesAndNeverStoresMedia() throws {
        func dropped(_ entry: String) throws -> Bool {
            let feed = flickrFeed(tag: "digitalart", entries: [entry, flickrEntry(id: 42)])
            let parsed = try FlickrFeedAdapter.parse(Data(feed.utf8))
            return parsed.dropped == 1 && parsed.entries.count == 1 && parsed.entries.first?.photoID == "42"
        }
        let page = "https://www.flickr.com/photos/193589205@N06/55680655187/"
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, tagID: "tag:flickr.com,2005:/photo/999")))     // Unbound identity
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: [page.replacingOccurrences(of: "https", with: "http")])))
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: [page.replacingOccurrences(of: "/", with: "", options: [], range: page.range(of: "55680655187/"))])))
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: ["https://www.example.com/photos/193589205@N06/55680655187/"])))
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: [page + "?utm=1"])))
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: ["https://www.flickr.com/photos/193589205@N06/055680655187/"])))
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, alternates: [page, page])))                    // Two claims, none exact
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, author: " ")))                                 // Blank uploader
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, nsid: nil)))                                  // Unbound account
        XCTAssertTrue(try dropped(flickrEntry(id: 5_568_065_5187, title: "  ")))                                // Blank title

        let feed = flickrFeed(tag: "digitalart", entries: [flickrEntry(id: 5_568_065_5187)])
        let adapter = FlickrFeedAdapter()
        let parsed = try FlickrFeedAdapter.parse(Data(feed.utf8))
        let reference = try XCTUnwrap(parsed.entries.first.map { adapter.card(for: $0, tag: "digitalart") })
        for url in [reference.originalURL, reference.previewURL, reference.thumbnailURL] {
            XCTAssertEqual(url, reference.sourcePageURL)                                                     // Only the page is stored
            XCTAssertFalse(url.absoluteString.contains("staticflickr"))
        }
        let enclosure = try XCTUnwrap(URL(string: "https://live.staticflickr.com/65535/55680655187_d6302ee085_b.jpg"))
        XCTAssertFalse(adapter.allowsMedia(enclosure, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(enclosure, id: reference.wallpaperID, original: false))
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        // The exact page the feed reported is the only page allowed.
        XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(reference.sourcePageURL.appendingPathComponent("extra"), id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: page + "?x=1")), id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(reference.sourcePageURL, id: "55680655188"))
    }

    func testCatalogFlickrFiltersSampleLocallyAndCapsThirtyPhotosPerPage() async throws {
        let entries = (1...35).map { flickrEntry(id: 5_568_000_0000 + $0, title: "Photo \($0)", author: "Maker \($0 % 7)", nsid: "\($0 % 7)@N06") }
        let adapter = FlickrFeedAdapter()
        let client = CountingClient(body: Data(flickrFeed(tag: "digitalart", entries: entries).utf8))
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        // Flickr's terms allow at most 30 user photos per page; the rest of the sample stays hidden.
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(page.wallpapers.count, FlickrFeedAdapter.maximumPhotosPerPage)
        XCTAssertEqual(page.hiddenCount, 5)
        XCTAssertEqual(Set(page.wallpapers.map(\.identityKey)).count, page.wallpapers.count)
        XCTAssertEqual(client.requests.count, 1)
        // The user's text filters the already-returned sample on this Mac; Flickr is never asked again.
        let filtered = try await adapter.search(CatalogSearchOptions(query: "photo 3"), page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(filtered.wallpapers.map(\.displayTitle),
                       ["Photo 3", "Photo 30", "Photo 31", "Photo 32", "Photo 33", "Photo 34", "Photo 35"])
        let byMaker = try await adapter.search(CatalogSearchOptions(query: "", creator: CatalogCreator(id: "2@N06", name: "Maker 2")),
                                               page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(byMaker.wallpapers.count, 5)
        XCTAssertTrue(byMaker.wallpapers.allSatisfy { $0.catalog?.creator?.id == "2@N06" })
        let unmatched = try await adapter.search(CatalogSearchOptions(query: "nothing matches this"), page: 1, transport: transport)
        XCTAssertTrue(unmatched.wallpapers.isEmpty)
    }

    func testCatalogFlickrBoundsFeedBytesAndExpiresTheReloadWindow() async throws {
        XCTAssertThrowsError(try FlickrFeedAdapter.parse(Data(count: Int(FlickrFeedAdapter.maximumFeedBytes) + 1)))
        XCTAssertThrowsError(try FlickrFeedAdapter.parse(Data("<html><body>blocked</body></html>".utf8)))
        let feed = Data(flickrFeed(tag: "digitalart", entries: [flickrEntry(id: 42)]).utf8)
        let clock = Clock()
        let adapter = FlickrFeedAdapter(now: { clock.date })
        let client = CountingClient(body: feed)
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        _ = try await adapter.search(CatalogSearchOptions(query: "Photo"), page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 1)                        // The same window serves every filter change.
        clock.date = clock.date.addingTimeInterval(FlickrFeedAdapter.reloadWindow + 1)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 2)                        // Past 24 hours the feed is read again.
        // A fresh instance starts from an empty window: nothing about the feed was persisted anywhere.
        _ = try await FlickrFeedAdapter().search(CatalogSearchOptions(query: ""), page: 1,
                                                 transport: CatalogTransport(hosts: adapter.hosts, client: client))
        XCTAssertEqual(client.requests.count, 3)
    }

    func testCatalogFlickrBrowseOnlyStaysTextOnly() async throws {
        let feed = Data(flickrFeed(tag: "digitalart", entries: [flickrEntry(id: 5_568_065_5187)]).utf8)
        let adapter = FlickrFeedAdapter()
        let client = CountingClient(body: feed)
        let library = CatalogLibrary(client: client)
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: CatalogTransport(hosts: adapter.hosts, client: client))
        let reference = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertTrue(reference.blocksUse)
        XCTAssertNil(reference.remotePreview)
        XCTAssertNil(reference.exportCredit)
        XCTAssertEqual(CatalogLibrary.sourcePage(for: reference), reference.sourcePageURL)
        // Setting or downloading is refused before any additional request can be made.
        let beforeDownload = client.requests.count
        do { _ = try await library.downloadOriginal(for: reference); XCTFail("a text card must never download") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        XCTAssertEqual(client.requests.count, beforeDownload)
        XCTAssertFalse(CatalogLibrary.canUse(reference))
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

/// Serves one Atom body for any request and remembers every URL asked for, so tests can count fetches.
private final class CountingClient: NetworkClient, @unchecked Sendable {
    let body: Data
    private(set) var requests: [URL] = []

    init(body: Data) { self.body = body }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request.url!)
        let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Content-Type": "application/atom+xml; charset=utf-8"]))
        return (body, response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}

/// A clock a test can move forward to exercise the 24-hour reload window.
private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_700_000_000)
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
