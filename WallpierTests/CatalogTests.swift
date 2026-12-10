import AppKit
import Foundation
import ImageIO
import XCTest
import zlib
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

    // An ineligible object, a repeated ID, eligible objects and a vanished record.
    private func metServer(base: Int, eligibleCount: Int = 2, order: (() -> [Int])? = nil) -> CatalogRouteClient {
        CatalogRouteClient { url in
            let body: [String: Any]
            if url.lastPathComponent == "search" {
                let ids = order?() ?? [base, base + 1] + Array((base + 1)...(base + eligibleCount + 1))
                body = ["total": 45, "objectIDs": ids]
            } else if let id = Int(url.lastPathComponent), id <= base + eligibleCount {
                body = ["objectID": id, "isPublicDomain": id != base, "title": "Title \(id)",
                        "primaryImage": "https://images.metmuseum.org/CRDImages/ep/original/\(id).jpg",
                        "primaryImageSmall": "https://images.metmuseum.org/CRDImages/ep/web-large/\(id).jpg",
                        "objectURL": "https://www.metmuseum.org/art/collection/search/\(id)"]
            } else { return (404, Data(), "application/json") }
            return (200, try! JSONSerialization.data(withJSONObject: body), "application/json")
        }
    }

    @MainActor
    func testMetPublishesVerifiedOrderedBatchesBeforePageCompletion() async throws {
        let base = 91000001
        let server = metServer(base: base, eligibleCount: 6)
        server.delay = 10_000_000
        let library = CatalogLibrary(client: server)
        var batches: [[String]] = []
        let ids = (1...6).map { String(base + $0) }
        let page = try await library.search(.met, query: CatalogSearchOptions(query: ""), page: 1) { prefix, total in
            batches.append(prefix.map(\.wallpaperID))
            XCTAssertEqual(total, 45)
            XCTAssertLessThan(prefix.count, ids.count)
        }
        XCTAssertEqual(batches, [1, 3, 5].map { Array(ids.prefix($0)) })
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID), ids)
        XCTAssertEqual(page.currentPage, 1)
        XCTAssertEqual(page.lastPage, 3)
        XCTAssertEqual(page.hiddenCount, 2)
        XCTAssertEqual(server.requests.count, 9)
        XCTAssertEqual(server.peak, 2)
    }

    @MainActor
    func testMetInterruptedFirstPageResumesWithoutLosingOrDuplicatingSelection() async throws {
        let base = 92000001
        var ordering = (0...5).map { base + $0 }
        let server = metServer(base: base, eligibleCount: 5) { ordering }
        // Let three ordered cards through before navigation cancels the remaining details.
        server.beforeReply = { url in
            if url.lastPathComponent == String(base + 4) { try await Task.sleep(nanoseconds: 30_000_000_000) }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "WallpierTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let thumbnails = RecordingThumbnails(memoryOnly: true)
        let (controller, window) = makeCaptureController(root: root, size: NSSize(width: 900, height: 600),
                                                        appearance: .aqua, catalogLibrary: CatalogLibrary(client: server),
                                                        thumbnails: thumbnails, defaults: defaults) { _ in }
        defer { controller.searchTask?.cancel(); window.close() }
        controller.showDiscover(provider: .met)
        let task = try XCTUnwrap(controller.searchTask)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while controller.remoteResults.count < 3, ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), (1...3).map { String(base + $0) })
        XCTAssertEqual(controller.previewTitleLabel.stringValue, "Title \(base + 1)")
        controller.nextWallpaper(nil)
        let selection = try XCTUnwrap(controller.state.selectedRemoteIdentity)
        XCTAssertEqual(selection, try XCTUnwrap(controller.remoteResults.dropFirst().first).identityKey)
        controller.showDiscover(provider: .wallhaven)
        await task.value
        XCTAssertTrue(controller.remoteResults.allSatisfy { $0.provider == .wallhaven })

        server.beforeReply = nil
        // A resumed query can move the selected work to another position and replace its prefix.
        ordering = [base + 5, base + 1, base + 3, base + 2, base + 4]
        controller.showDiscover(provider: .met)
        await controller.searchTask?.value
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), ordering.map(String.init))
        XCTAssertEqual(controller.state.selectedRemoteIdentity, selection)
        XCTAssertEqual(server.requests.filter { $0.lastPathComponent == "search" }.count, 2)
        XCTAssertTrue(controller.loadMoreButton.isEnabled)
    }

    @MainActor
    func testMetFirstPageRetryClearsRecoveredErrorAndKeepsSelection() async throws {
        let base = 93000001
        let server = metServer(base: base)
        server.beforeReply = { url in
            if url.lastPathComponent == String(base + 2) { throw URLError(.networkConnectionLost) }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "WallpierTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (controller, window) = makeCaptureController(root: root, size: NSSize(width: 900, height: 600),
                                                        appearance: .aqua, catalogLibrary: CatalogLibrary(client: server),
                                                        thumbnails: RecordingThumbnails(memoryOnly: true),
                                                        defaults: defaults) { _ in }
        defer { controller.searchTask?.cancel(); window.close() }
        controller.showDiscover(provider: .met)
        await controller.searchTask?.value
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), [String(base + 1)])
        let identity = try XCTUnwrap(controller.state.selectedRemoteIdentity)
        let failure = controller.statusLabel.stringValue
        XCTAssertFalse(failure.isEmpty)
        XCTAssertTrue(controller.loadMoreButton.isEnabled)

        server.beforeReply = nil
        controller.loadMoreResults(nil)
        await controller.searchTask?.value
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), [String(base + 1), String(base + 2)])
        XCTAssertEqual(controller.state.selectedRemoteIdentity, identity)
        XCTAssertNotEqual(controller.statusLabel.stringValue, failure)
        XCTAssertTrue(controller.loadMoreButton.isEnabled)
        XCTAssertLessThanOrEqual(server.peak, 2)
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

    func testCatalogWellcomeAdmitsCCBYOnlyWithExactLicenceAndPublisherCredit() throws {
        let deed = "https://creativecommons.org/licenses/by/4.0/"
        func record(license: String = "cc-by", url: String? = "https://creativecommons.org/licenses/by/4.0/", credit: String? = "Wellcome Collection", status: String = "open",
                    role: String? = nil, location: String = "https://iiif.wellcomecollection.org/image/V0026440ER/info.json")
            throws -> WellcomeCatalogAdapter.ImageRecord {
            var licenseFields: [String: Any] = ["id": license]
            if let url { licenseFields["url"] = url }
            var locationFields: [String: Any] = ["url": location, "locationType": ["id": "iiif-image"], "license": licenseFields,
                                                 "accessConditions": [["status": ["id": status]]]]
            if let credit { locationFields["credit"] = credit }
            var contributors: [[String: Any]] = []
            if let role { contributors = [["agent": ["id": "usqyr9ur", "label": "J. Thomson"], "roles": [["label": role]]]] }
            let fields: [String: Any] = ["id": "x6f4u54f", "locations": [locationFields],
                                         "source": ["id": "h5e3bnr6", "title": "Tharp Mountain Girdlestone. Photograph.", "contributors": contributors]]
            return try JSONDecoder().decode(WellcomeCatalogAdapter.ImageRecord.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        func reference(_ record: WellcomeCatalogAdapter.ImageRecord) -> WallpaperReference? {
            WellcomeCatalogAdapter.reference(from: record, width: 1251, height: 1682)
        }

        // Admitted: exact ID + 4.0 deed + the publisher's own credit, with the creator only from an explicit role.
        let plain = try XCTUnwrap(reference(try record()))
        XCTAssertEqual([plain.license, plain.licenseVersion, plain.licenseURL?.absoluteString], ["cc-by", "4.0", deed])
        XCTAssertEqual(plain.licenseDescription, "CC BY 4.0")
        XCTAssertEqual(plain.catalog?.credit, "Wellcome Collection")
        XCTAssertNil(plain.catalog?.creator)
        XCTAssertEqual(plain.title, "Tharp Mountain Girdlestone. Photograph.")
        let named = try XCTUnwrap(reference(try record(credit: "  Wellcome\n Collection ", role: "Photographer")))
        XCTAssertEqual(named.catalog?.credit, "J. Thomson · Wellcome Collection")
        XCTAssertEqual(named.catalog?.creator?.name, "J. Thomson")
        XCTAssertNil(try XCTUnwrap(reference(try record(role: "Bookseller"))).catalog?.creator)
        XCTAssertNotNil(reference(try record(url: "http://creativecommons.org/licenses/by/4.0")))

        // Not admitted: no credit, a different licence or version, an unstated deed, closed access, a foreign image host,
        // or a credit too long to show whole. The PDM/CC0 fallback credit must not leak into CC BY.
        let longCredit = String(repeating: "Wellcome Collection ", count: 15)
        let denied = [try record(credit: nil), try record(credit: "   "), try record(url: nil),
                      try record(url: "https://creativecommons.org/licenses/by/3.0/"),
                      try record(url: "https://creativecommons.org/licenses/by-nc/4.0/"),
                      try record(url: "https://example.com/licenses/by/4.0/"),
                      try record(url: "https://creativecommons.org/licenses/%62y/4.0/"), try record(credit: "Unattributed"),
                      try record(license: "cc-by-nc"), try record(license: "cc-by-sa"), try record(status: "restricted"),
                      try record(location: "https://example.com/image/V0026440ER/info.json"), try record(credit: longCredit)]
        for candidate in denied { XCTAssertNil(reference(candidate)) }
        XCTAssertNil(WellcomeCatalogAdapter.eligibleLocation(try record(credit: nil)))

        // PDM and CC0 keep their semantics: no version-4 licence, and the collection fallback when no credit is given.
        let pdm = try XCTUnwrap(reference(try record(license: "pdm", url: nil, credit: nil)))
        XCTAssertEqual([pdm.license, pdm.licenseVersion, pdm.catalog?.credit], ["pdm", "1.0", "Wellcome Collection"])
        XCTAssertEqual(try XCTUnwrap(reference(try record(license: "cc-0", url: nil))).licenseURL?.absoluteString,
                       "https://creativecommons.org/publicdomain/zero/1.0/")

        // The exact CC BY grant permits the original route, with distinct bounded gallery renditions.
        XCTAssertFalse(named.isBrowseOnly)
        XCTAssertNotNil(named.galleryThumbnailURL(large: false))
        XCTAssertNil(named.useRestriction)
        XCTAssertNil(named.exportRestriction)
        XCTAssertEqual(named.originalURL.absoluteString, "https://iiif.wellcomecollection.org/image/V0026440ER/full/full/0/default.jpg")
        let adapter = WellcomeCatalogAdapter()
        XCTAssertTrue(adapter.allowsMedia(named.originalURL, id: named.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(named.originalURL, id: named.wallpaperID, original: false))
        XCTAssertFalse(adapter.allowsMedia(try XCTUnwrap(named.sourcePageURL), id: named.wallpaperID, original: true))
        XCTAssertEqual(CatalogLibrary.licensePage(for: named)?.absoluteString, deed)
        XCTAssertNotNil(CatalogLibrary.sourcePage(for: named))
        XCTAssertEqual(named.exportCredit, "J. Thomson · Wellcome Collection")
        let restored = try JSONDecoder().decode(WallpaperReference.self, from: JSONEncoder().encode(named))
        XCTAssertEqual(restored, named)
        XCTAssertNil(restored.exportRestriction)
        XCTAssertEqual(restored.imageAttribution, named.imageAttribution)
        XCTAssertFalse(pdm.requiresPortableCredit)
        XCTAssertNil(pdm.imageAttribution)

        // The source may correct its own credit, but a new page, IIIF asset or grant requires a new selection.
        let corrected = try XCTUnwrap(reference(try record(credit: "Wellcome Collection · Updated credit")))
        XCTAssertTrue(corrected.allowsAttributedRefresh(from: restored))
        let otherImage = try XCTUnwrap(reference(try record(location: "https://iiif.wellcomecollection.org/image/Other/info.json")))
        XCTAssertFalse(otherImage.allowsAttributedRefresh(from: restored))
        XCTAssertFalse(pdm.allowsAttributedRefresh(from: restored))
        var damaged = restored
        damaged.licenseURL = URL(string: "https://creativecommons.org/licenses/by/3.0/")
        XCTAssertNil(damaged.imageAttribution)
        XCTAssertNotNil(damaged.exportRestriction)
        damaged = restored
        damaged.catalog = CatalogRecord(credit: nil)
        XCTAssertNil(damaged.imageAttribution, "A stored uploader cannot replace the publisher's credit")
        XCTAssertNotNil(damaged.useRestriction)
        XCTAssertFalse(corrected.allowsAttributedRefresh(from: damaged))
        damaged = restored
        damaged.license = "cc0"
        XCTAssertNotNil(damaged.useRestriction, "A changed code alone cannot remove the attribution obligation")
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
        let jpl = NASACatalogAdapter.DataRecord(center: "JPL", nasa_id: "PIA01481", title: "Jupiter System Montage", media_type: "image",
                                                photographer: nil, secondary_creator: "NASA/JPL",
                                                description: "Jupiter System Montage", keywords: ["Jupiter", "Voyager"])
        XCTAssertNil(NASACatalogAdapter.credit(for: jpl), "The general rule never admits JPL; only the reviewed list does")
    }

    func testCatalogNASAReviewsOfficialStaffCreditAgainstJohnsonPhotoFamily() {
        func record(_ id: String, photographer: String? = "NASA/James Blair",
                    secondary: String? = nil, description: String = "Official Orion engineering photography.") -> NASACatalogAdapter.DataRecord {
            NASACatalogAdapter.DataRecord(center: "KSC", nasa_id: id, title: "Orion", media_type: "image",
                                          photographer: photographer, secondary_creator: secondary,
                                          description: description, keywords: nil)
        }
        let ids = ["JSC-20160921-PH_JNB01_0001", "JSC-20160921-PH_JNB01_0002", "JSC-20160921-PH_JNB01_0003",
                   "JSC-20160921-PH_JNB01_0004", "JSC-20160920-PH_JNB01_0001", "JSC-20160920-PH_JNB01_0002",
                   "JSC-20160920-PH_JNB01_0003"]
        for id in ids { XCTAssertEqual(NASACatalogAdapter.credit(for: record(id)), "NASA/James Blair") }
        XCTAssertEqual(NASACatalogAdapter.credit(for: record(ids[0], secondary: "NASA/James Blair",
                                                             description: "Photo credit: NASA/James Blair.")), "NASA/James Blair")
        XCTAssertNil(NASACatalogAdapter.credit(for: record("JSC-20160921-PH_OTHER01_0001")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(ids[0], secondary: "NASA/KSC")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(ids[0], description: "Image courtesy of another agency.")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(ids[0], description: "Credit: NASA/ESA.")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record(ids[0], photographer: nil, secondary: "NASA/James Blair")))
        XCTAssertNil(NASACatalogAdapter.credit(for: record("KSC-20241107-PH-KLS01_0011", photographer: "NASA/Kim Shiflett")))
    }

    // The two reviewed JPL works (PIA01481, PIA01369), built from the essentials of the captured NASA records.
    private static func jplItem(_ id: String = "PIA01481", title: String = "Jupiter System Montage", size: (Int, Int)? = (2081, 1654),
                                original: String = "orig.jpg",
                                previews: [(String, String)] = [("medium", "alternate"), ("small", "alternate"), ("thumb", "preview")],
                                data edit: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var record: [String: Any] = ["nasa_id": id, "media_type": "image", "center": "JPL", "title": title, "description": title,
                                     "description_508": title, "keywords": ["Jupiter", "Voyager"], "secondary_creator": "NASA/JPL"]
        edit(&record)
        let base = "https://images-assets.nasa.gov/image/\(id)/\(id)~"
        var links: [[String: Any]] = previews.map { ["rel": $0.1, "render": "image", "href": base + $0.0 + ".jpg", "width": 640, "height": 508] }
        var canonical: [String: Any] = ["rel": "canonical", "render": "image", "href": base + original]
        if let size { canonical["width"] = size.0; canonical["height"] = size.1 }
        links.append(canonical)
        return ["data": [record], "links": links]
    }

    private static func jplReply(_ items: [[String: Any]]) -> CatalogRouteClient.Reply {
        let collection: [String: Any] = ["items": items, "metadata": ["total_hits": 1]]
        return (200, try! JSONSerialization.data(withJSONObject: ["collection": collection]), "application/json")
    }

    private static let jplVoyager = (id: "PIA01369", title: "Jupiter from Voyager 2")

    func testCatalogNASAReviewedJPLWorksPassOnlyTheirExactGate() async throws {
        let montage = Self.jplItem()
        let voyager = Self.jplItem(Self.jplVoyager.id, title: Self.jplVoyager.title, size: (916, 901),
                                   previews: [("small", "alternate"), ("thumb", "preview")])
        let library = CatalogLibrary(client: CatalogRouteClient { _ in Self.jplReply([montage, voyager]) })
        let found = try await library.search(.nasa, query: .init(query: "jupiter"), page: 1)
        XCTAssertEqual(found.wallpapers.map(\.wallpaperID), ["PIA01481", "PIA01369"])
        XCTAssertEqual(found.hiddenCount, 0)

        let first = try XCTUnwrap(found.wallpapers.first), second = try XCTUnwrap(found.wallpapers.last)
        XCTAssertEqual(first.originalURL.absoluteString, "https://images-assets.nasa.gov/image/PIA01481/PIA01481~orig.jpg")
        XCTAssertEqual(first.previewURL.lastPathComponent, "PIA01481~medium.jpg")
        XCTAssertEqual(first.thumbnailURL.lastPathComponent, "PIA01481~thumb.jpg")
        XCTAssertEqual(second.previewURL.lastPathComponent, "PIA01369~small.jpg", "No medium: the same item's small JPEG")
        XCTAssertEqual([first.width, first.height, second.width, second.height], [2081, 1654, 916, 901])
        XCTAssertEqual(first.sourcePageURL.absoluteString, "https://images.nasa.gov/details/PIA01481")
        XCTAssertEqual(first.providerIdentifier, "nasa")
        XCTAssertEqual(first.catalog?.credit, "NASA/JPL · NASA, JPL and Caltech do not endorse Wallpier · NASA Image and Video Library")
        XCTAssertEqual(first.exportCredit, "NASA/JPL")
        XCTAssertEqual(first.licenseDescription, "JPL Image Use Policy")
        XCTAssertEqual(CatalogLibrary.licensePage(for: first), NASACatalogAdapter.jplImagePolicy)
        XCTAssertEqual(CatalogLibrary.sourcePage(for: first), first.sourcePageURL)
        XCTAssertNil(first.useRestriction)
        let notice = try XCTUnwrap(first.nasaRightsNotice)
        for part in ["JPL Image Use Policy", "https://www.jpl.nasa.gov/jpl-image-use-policy/", "NASA media guidelines",
                     NASACatalogAdapter.rightsGuidance.absoluteString, "NASA, JPL and Caltech do not endorse Wallpier or this use."] {
            XCTAssertTrue(notice.contains(part), part)
        }
        XCTAssertFalse(notice.lowercased().contains("public domain"))
        XCTAssertEqual(NASACatalogAdapter().expectedSHA256(for: "PIA01481"), "6b81d32ef3898fb66bf0bc0269a59e416d8f576222f993a836fe085903353be4")
        XCTAssertEqual(NASACatalogAdapter().expectedSHA256(for: "PIA01369"), "9d3ec27e313cf574f8079e495bfe235106dd9ab0b2dbf3b7a35e95a42eec2abd")
        XCTAssertNil(NASACatalogAdapter().expectedSHA256(for: "PIA01518"))

        // An ordinary NASA record keeps its usual line, and only the two IDs get the JPL media paths.
        let adapter = NASACatalogAdapter()
        XCTAssertFalse(adapter.allowsMedia(URL(string: "https://images-assets.nasa.gov/image/PIA01481/PIA01481~large.jpg")!, id: "PIA01481", original: false))
        XCTAssertFalse(adapter.allowsMedia(URL(string: "https://images-assets.nasa.gov/image/PIA01481/PIA01481~orig.png")!, id: "PIA01481", original: true))
        XCTAssertFalse(adapter.allowsMedia(URL(string: "https://images-assets.nasa.gov/image/PIA01369/PIA01481~medium.jpg")!, id: "PIA01481", original: false))
        XCTAssertTrue(adapter.allowsMedia(URL(string: "https://images-assets.nasa.gov/image/as11-40-5903/as11-40-5903~large.jpg")!, id: "as11-40-5903", original: false))
    }

    func testCatalogNASAReviewedJPLRejectsEveryDrift() async throws {
        func isHidden(_ item: [String: Any]) async throws -> Bool {
            let page = try await CatalogLibrary(client: CatalogRouteClient { _ in Self.jplReply([item]) })
                .search(.nasa, query: .init(query: "jupiter"), page: 1)
            XCTAssertEqual(page.wallpapers.count + page.hiddenCount, 1)
            return page.wallpapers.isEmpty
        }
        func with(_ item: [String: Any], _ edit: (inout [String: Any]) -> Void) -> [String: Any] {
            var copy = item
            var data = (copy["data"] as! [[String: Any]])
            edit(&data[0]); copy["data"] = data
            return copy
        }
        let good = Self.jplItem()
        let goodIsHidden = try await isHidden(good)
        XCTAssertFalse(goodIsHidden)
        var twoRecords = good; twoRecords["data"] = (good["data"] as! [[String: Any]]) + (good["data"] as! [[String: Any]])
        var twoOriginals = good; twoOriginals["links"] = (good["links"] as! [[String: Any]]) + [(good["links"] as! [[String: Any]]).last!]
        let drifted: [(String, [String: Any])] = [
            ("NASA/JPL-Caltech credit", with(good) { $0["secondary_creator"] = "NASA/JPL-Caltech" }),
            ("mixed credit", with(good) { $0["secondary_creator"] = "NASA/JPL/Someone" }),
            ("no secondary creator", with(good) { $0["secondary_creator"] = nil }),
            ("photographer", with(good) { $0["photographer"] = "NASA" }),
            ("blank photographer", with(good) { $0["photographer"] = "" }),
            ("other center", with(good) { $0["center"] = "GSFC" }),
            ("title drift", with(good) { $0["title"] = "Jupiter system montage" }),
            ("third-party description", with(good) { $0["description"] = "Jupiter. Credit: Jane Doe" }),
            ("courtesy description", with(good) { $0["description"] = "Courtesy of an archive" }),
            ("different ID, same record", Self.jplItem("PIA09999")),
            ("different ID, other work's title", Self.jplItem("PIA01369")),
            ("two records", twoRecords),
            ("two originals", twoOriginals),
            ("wrong width", Self.jplItem(size: (2080, 1654))),
            ("wrong height", Self.jplItem(size: (2081, 1653))),
            ("missing dimensions", Self.jplItem(size: nil)),
            ("jpeg extension", Self.jplItem(original: "orig.jpeg")),
            ("png original", Self.jplItem(original: "orig.png")),
            ("large-only preview", Self.jplItem(previews: [("large", "preview")])),
            ("no preview", Self.jplItem(previews: []))
        ]
        for (name, item) in drifted {
            let itemIsHidden = try await isHidden(item)
            XCTAssertTrue(itemIsHidden, "\(name) must be hidden")
        }
    }

    func testCatalogNASAReviewedJPLRefreshRevalidatesRecordAndManifest() async throws {
        let id = "PIA01481", original = "http://images-assets.nasa.gov/image/\(id)/\(id)~orig.jpg"
        func library(record: [String: Any]? = nil, manifest: [String]) -> CatalogLibrary {
            let record = record ?? Self.jplItem()
            return CatalogLibrary(client: CatalogRouteClient { url in
                if url.path.hasPrefix("/asset/") {
                    let body = ["collection": ["items": manifest.map { ["href": $0] }]]
                    return (200, try! JSONSerialization.data(withJSONObject: body), "application/json")
                }
                return Self.jplReply([record])
            })
        }
        let listed = try await library(manifest: [original]).search(.nasa, query: .init(query: "jupiter"), page: 1)
        let saved = try XCTUnwrap(listed.wallpapers.first)
        let fresh = try await library(manifest: [original]).checkedReference(for: saved)
        XCTAssertEqual(fresh.identityKey, saved.identityKey)
        XCTAssertEqual(fresh.catalog?.credit, saved.catalog?.credit)

        var drifted = Self.jplItem()
        var data = drifted["data"] as! [[String: Any]]
        data[0]["secondary_creator"] = "NASA/JPL-Caltech"; drifted["data"] = data
        let refusals: [(String, CatalogLibrary)] = [
            ("not in manifest", library(manifest: ["https://images-assets.nasa.gov/image/\(id)/\(id)~thumb.jpg"])),
            ("empty manifest", library(manifest: [])),
            ("other host in manifest", library(manifest: ["https://example.org/image/\(id)/\(id)~orig.jpg"])),
            ("drifted record", library(record: drifted, manifest: [original])),
            ("other ID returned", library(record: Self.jplItem("PIA09999"), manifest: [original]))
        ]
        for (name, source) in refusals {
            do { _ = try await source.checkedReference(for: saved); XCTFail("\(name) must remove the work") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible, name) }
        }
    }

    func testCatalogNASAOriginalUsesTheManifestExtensionSpellingWithoutChangingMediaIdentity() async throws {
        let id = "JSC-20160921-PH_JNB01_0003"
        let root = "https://images-assets.nasa.gov/image/\(id)/\(id)~"
        let item = Self.jplItem(id, title: "Orion's Neutral Buoyancy Lab (NBL) Activities", size: (3000, 2155)) {
            $0["center"] = "KSC"
            $0["photographer"] = "NASA/James Blair"
            $0["secondary_creator"] = nil
        }
        func library(_ listed: [String]) -> CatalogLibrary {
            CatalogLibrary(client: CatalogRouteClient { url in
                if url.path.hasPrefix("/asset/") {
                    let body = ["collection": ["items": listed.map { ["href": $0] }]]
                    return (200, try! JSONSerialization.data(withJSONObject: body), "application/json")
                }
                return Self.jplReply([item])
            })
        }
        let source = library([root + "orig.JPG"])
        let results = try await source.search(.nasa, query: .init(query: "Orion"), page: 1)
        let saved = try XCTUnwrap(results.wallpapers.first)
        XCTAssertEqual(saved.originalURL.absoluteString, root + "orig.jpg")
        let ready = try await source.checkedReference(for: saved)
        XCTAssertEqual(ready.originalURL.absoluteString, root + "orig.JPG")
        XCTAssertEqual(ready.exportCredit, "NASA/James Blair")
        XCTAssertEqual(ready.identityKey, saved.identityKey)
        XCTAssertEqual(ready.thumbnailURL, saved.thumbnailURL)
        for rejected in [[root + "orig.PNG"], [root + "thumb.JPG"], [root + "orig.JPG", root + "orig.Jpg"]] {
            do {
                _ = try await library(rejected).checkedReference(for: saved)
                XCTFail("Different or ambiguous media must not be substituted")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible)
            }
        }
    }

    func testCatalogNASAReviewedJPLDownloadMustMatchThePinnedBytes() async throws {
        let listed = try await CatalogLibrary(client: CatalogRouteClient { _ in Self.jplReply([Self.jplItem()]) })
            .search(.nasa, query: .init(query: "jupiter"), page: 1)
        let saved = try XCTUnwrap(listed.wallpapers.first)
        // A valid JPEG of exactly the reviewed 2081 × 1654, but not the reviewed bytes.
        let lookalike = try rijksJPEG(2081, 1654)
        let client = CatalogRouteClient { _ in (200, lookalike, "image/jpeg") }
        do { _ = try await CatalogLibrary(client: client).downloadOriginal(for: saved); XCTFail("changed bytes must be rejected") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .mediaRejected) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try lookalike.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(file, reference: saved), "The cache also requires the pinned bytes")
    }

    private static func nasaPage(_ ids: [String], total: Int = 80) -> CatalogRouteClient.Reply {
        let items = ids.map { id -> [String: Any] in
            var record = ["nasa_id": id, "media_type": "image", "center": "JSC"]
            if id != "uncredited" { record["photographer"] = "NASA" }
            if id == "shared" { record["secondary_creator"] = "NASA/GSFC/Arizona State University" }
            let base = "https://images-assets.nasa.gov/image/\(id)/\(id)~"
            var links = [["rel": "preview", "render": "image", "href": base + (id == "preview-webp" ? "thumb.webp" : "thumb.jpg")]]
            if id != "no-original" {
                links.append(["rel": "canonical", "render": "image", "href": base + (id == "tiff" ? "orig.tif" : "orig.jpg")])
            }
            return ["data": [record], "links": links]
        }
        let collection: [String: Any] = ["items": items, "metadata": ["total_hits": total]]
        return (200, try! JSONSerialization.data(withJSONObject: ["collection": collection]), "application/json")
    }

    func testCatalogNASAAdvancesOnlyAfterFilteredPageAndExplainsExclusions() async throws {
        let server = CatalogRouteClient { url in
            if url.query?.hasSuffix("&page=1") == true { return Self.nasaPage(["uncredited", "shared", "tiff", "preview-webp", "no-original"]) }
            return Self.nasaPage(["art002e004438", "art002e004438"])
        }
        let library = CatalogLibrary(client: server)
        let result = try await library.search(.nasa, query: .init(query: ""), page: 1)
        XCTAssertEqual(server.requests.map(\.query), [1, 2].map { "q=Earth%20horizon&media_type=image&center=JSC&page_size=20&page=\($0)" })
        XCTAssertEqual(result.wallpapers.map(\.wallpaperID), ["art002e004438"])
        XCTAssertEqual(result.hiddenCount, 6)
        XCTAssertEqual(result.hiddenSummary, "NASA images hidden · 1 without confirmed NASA credit · 1 with other or mixed credits · 1 with unsupported original formats · 1 with unsupported preview formats · 1 without a verified original · 1 repeated")
        XCTAssertEqual(result.currentPage, 2)
        XCTAssertEqual(result.lastPage, 4)
        let next = try await library.search(.nasa, query: .init(query: "moon"), page: 3)
        XCTAssertEqual(next.currentPage, 3)
        XCTAssertEqual(server.requests.count, 3)
        XCTAssertEqual(server.requests.last?.query, "q=moon&media_type=image&page_size=20&page=3")
    }

    @MainActor
    func testCatalogNASAFederatedLoadMoreResumesAfterLastInspectedPage() async throws {
        let server = CatalogRouteClient { url in
            if url.query?.hasSuffix("&page=3") == true { return Self.nasaPage(["art002e004438"], total: 60) }
            return Self.nasaPage(["uncredited"])
        }
        let engine = FederatedArtworkSearch(library: CatalogLibrary(client: server))
        let initial = expectation(description: "Two filtered pages"), more = expectation(description: "Next unread page")
        var settled = 0
        engine.start(query: "moon", sources: [.init(provider: .nasa, query: "moon")]) { snapshot in
            guard !snapshot.isSearching else { return }
            settled += 1
            XCTAssertEqual(snapshot.sources.first?.hiddenCount, 2)
            if settled == 1 {
                XCTAssertTrue(snapshot.results.isEmpty)
                XCTAssertEqual(snapshot.sources.first?.hasMore, true)
                initial.fulfill()
            } else {
                XCTAssertEqual(snapshot.results.map(\.wallpaperID), ["art002e004438"])
                XCTAssertEqual(snapshot.sources.first?.hasMore, false)
                more.fulfill()
            }
        }
        await fulfillment(of: [initial], timeout: 3)
        XCTAssertEqual(server.requests.count, 2)
        engine.loadMore(.nasa)
        await fulfillment(of: [more], timeout: 3)
        XCTAssertEqual(server.requests.count, 3)
    }

    func testCatalogNASACapsEmptyPagesAndPropagatesErrors() async throws {
        let server = CatalogRouteClient { url in
            if url.query?.hasSuffix("&page=2") == true { return (503, Data(), "application/json") }
            if url.query?.hasSuffix("&page=4") == true { return (200, Data("bad JSON".utf8), "application/json") }
            if url.query?.hasSuffix("&page=5") == true { return Self.nasaPage([]) }
            return Self.nasaPage(["shared"], total: 5000)
        }
        let library = CatalogLibrary(client: server)
        let options = CatalogSearchOptions(query: "moon")
        for (page, expected) in [(1, RemoteProviderError.httpStatus(503)), (3, .invalidData)] {
            do { _ = try await library.search(.nasa, query: options, page: page); XCTFail("Expected a search error") }
            catch { XCTAssertEqual(error as? RemoteProviderError, expected) }
        }
        for page in [5, 100] {
            let result = try await library.search(.nasa, query: options, page: page)
            XCTAssertEqual(result.currentPage, page)
            XCTAssertFalse(result.hasMorePages)
        }
        XCTAssertEqual(server.requests.count, 6)
        server.beforeReply = { _ in throw CancellationError() }
        do { _ = try await library.search(.nasa, query: options, page: 1); XCTFail("Expected cancellation") }
        catch is CancellationError {}
        XCTAssertEqual(server.requests.count, 7)
    }

    func testCatalogDigitalMediaUsesReviewedFilesAndPinnedUpstream() throws {
        let pepper = PepperCatalogAdapter()
        let base = "https://www.peppercarrot.com/0_sources/0ther/wallpapers/hi-res/"
        let artwork = "2023-03-30_Concept-art-for-a-fictive-video-game-Save-Point_by-David-Revoy"
        let exact = try XCTUnwrap(URL(string: base + artwork + ".jpg"))
        XCTAssertTrue(pepper.allowsMedia(exact, id: artwork, original: true))
        XCTAssertFalse(pepper.allowsMedia(exact, id: artwork, original: false))
        let reviewed = "2026-11-04_Cepper-and-Parrot_by-David-Revoy"
        let reviewedOriginal = try XCTUnwrap(URL(string: base + reviewed + ".jpg"))
        XCTAssertTrue(pepper.allowsMedia(reviewedOriginal, id: reviewed, original: true))
        XCTAssertFalse(pepper.allowsMedia(reviewedOriginal, id: artwork, original: true))
        let other = "2016-12-04_User-manual_by-David-Revoy"
        XCTAssertFalse(pepper.allowsMedia(try XCTUnwrap(URL(string: base + other + ".jpg")), id: other, original: true))
        let lowBase = base.replacingOccurrences(of: "hi-res", with: "low-res")
        let page = "https://www.peppercarrot.com/en/viewer/wallpapers-src__"
        for added in ["2021-12-15_Episode-36-The-temple-of-Ah", "2019-07-20_Episode-30-page-1", "2022-05-31_Episode-37-page-1",
                      "2020-08-07_Episode-27-page-1", "2019-04-25_Episode-29-page-1", "2017-04-24_Merci",
                      "2016-12-04_Shichimi-and-Yuzu"].map({ $0 + "_by-David-Revoy" }) {
            XCTAssertTrue(pepper.allowsMedia(try XCTUnwrap(URL(string: base + added + ".jpg")), id: added, original: true))
            XCTAssertTrue(pepper.allowsMedia(try XCTUnwrap(URL(string: lowBase + added + ".jpg")), id: added, original: false))
            XCTAssertFalse(pepper.allowsMedia(try XCTUnwrap(URL(string: lowBase + added + ".jpg")), id: added, original: true))
            XCTAssertFalse(pepper.allowsMedia(try XCTUnwrap(URL(string: base + added + ".jpg")), id: reviewed, original: true))
            XCTAssertTrue(pepper.allowsPage(try XCTUnwrap(URL(string: page + added + ".html")), id: added))
        }
        // Neighbouring files from the same publisher folders stay outside the reviewed set.
        for neighbour in ["2021-12-15_Episode-36-The-temple-of-Ah-dark_by-David-Revoy", "2019-07-20_Episode-30-page-2_by-David-Revoy",
                          "2021-12-15_Episode-36-The-temple-of-Ah", "2019-07-20_Episode-30-page-1_by-Someone",
                          "2022-05-31_Episode-37-page-2_by-David-Revoy", "2017-04-24_Merci-dark_by-David-Revoy"] {
            XCTAssertFalse(pepper.allowsMedia(try XCTUnwrap(URL(string: base + neighbour + ".jpg")), id: neighbour, original: true), neighbour)
            XCTAssertFalse(pepper.allowsPage(try XCTUnwrap(URL(string: page + neighbour + ".html")), id: neighbour), neighbour)
        }
        let plasma = PlasmaCatalogAdapter()
        let root = "https://raw.githubusercontent.com/KDE/plasma-workspace-wallpapers/"
        let suffix = "/PastelHills/contents/images/3200x2000.jpg"
        let pinned = root + PlasmaCatalogAdapter.snapshotRevision + suffix
        XCTAssertTrue(plasma.allowsMedia(try XCTUnwrap(URL(string: pinned)), id: "PastelHills", original: true))
        XCTAssertFalse(plasma.allowsMedia(try XCTUnwrap(URL(string: root + "master" + suffix)), id: "PastelHills", original: true))
        XCTAssertFalse(plasma.allowsMedia(try XCTUnwrap(URL(string: pinned + "?unexpected=1")), id: "PastelHills", original: true))
        XCTAssertFalse(plasma.allowsMedia(try XCTUnwrap(URL(string: root + "333c72796f9d9306f51bfb16088ad4e986e76e45" + suffix)), id: "PastelHills", original: true))
    }

    @MainActor
    func testKDEEmptySavedFilterOffersFullCatalogue() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (controller, window) = makeCaptureController(root: root, size: NSSize(width: 1120, height: 720),
                                                        appearance: .aqua) { state in
            state.catalogQueries[RemoteProviderID.plasma.rawValue] = "what?"
        }
        defer { window.close() }
        controller.showDiscover(provider: .plasma)
        await controller.searchTask?.value
        XCTAssertEqual(controller.emptyStateView.title, "No Matching KDE Wallpapers")
        XCTAssertEqual(controller.emptyStateView.actionButton.title, "Browse KDE Plasma")
        XCTAssertEqual(controller.state.catalogQueries[RemoteProviderID.plasma.rawValue], "what?")
        controller.emptyStateView.actionButton.performClick(nil)
        await controller.searchTask?.value
        XCTAssertEqual(controller.remoteResults.count, 20)
        XCTAssertTrue(controller.emptyStateView.isHidden)
        XCTAssertEqual(controller.state.catalogQueries[RemoteProviderID.plasma.rawValue], "")
    }

    @MainActor
    func testNASAEmptySearchCanBrowseDefaultOrLoadMore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let network = CatalogRouteClient { url in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            return query == NASACatalogAdapter.defaultQuery ? Self.nasaPage(["art002e004438"]) : Self.nasaPage(["shared"])
        }
        let (controller, window) = makeCaptureController(root: root, size: NSSize(width: 1120, height: 720), appearance: .aqua,
                                                        catalogLibrary: CatalogLibrary(client: network)) { state in
            state.catalogQueries[RemoteProviderID.nasa.rawValue] = "jupiter"
        }
        defer { window.close() }
        controller.showDiscover(provider: .nasa)
        await controller.searchTask?.value
        XCTAssertEqual(controller.emptyStateView.title, "No Eligible NASA Images Yet")
        XCTAssertEqual(controller.emptyStateView.actionButton.title, "Browse NASA Images")
        XCTAssertFalse(controller.loadMoreButton.isHidden)
        XCTAssertEqual(network.requests.count, 2)
        controller.emptyStateView.actionButton.performClick(nil)
        await controller.searchTask?.value
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), ["art002e004438"])
        XCTAssertEqual(network.requests.count, 3)
        XCTAssertTrue(controller.emptyStateView.isHidden)
    }

    func testCatalogPlasmaUsesVerifiedArchiveWithoutFetchingMaster() async throws {
        let client = CatalogRouteClient { _ in (503, Data(), "application/json") }
        let library = CatalogLibrary(client: client)
        let adapter = PlasmaCatalogAdapter()
        let options = CatalogSearchOptions(query: "")
        let first = try await library.search(.plasma, query: options, page: 1)
        let second = try await library.search(.plasma, query: options, page: 2)
        let works = first.wallpapers + second.wallpapers
        XCTAssertEqual(first.total, 27)
        XCTAssertEqual(first.wallpapers.count, 20)
        XCTAssertEqual(second.wallpapers.count, 7)
        XCTAssertEqual(Set(works.map(\.identityKey)).count, 27)
        XCTAssertTrue(works.allSatisfy(CatalogLibrary.canUse))
        XCTAssertTrue(works.allSatisfy { $0.displayCredit?.isEmpty == false && $0.originalURL.path.contains(PlasmaCatalogAdapter.snapshotRevision) })

        let pastel = try XCTUnwrap(works.first { $0.wallpaperID == "PastelHills" })
        XCTAssertEqual(pastel.catalog?.credit, "Lionel")
        XCTAssertEqual(pastel.licenseDescription, "LGPL 3.0")
        XCTAssertEqual(pastel.exportRestriction, .exportRightsUnverified)
        XCTAssertEqual(adapter.expectedByteCount(for: pastel.wallpaperID), 298_654)
        XCTAssertEqual(adapter.expectedSHA256(for: pastel.wallpaperID), "8a5f3dc3ddc75687b5cc83833acb1ec9ce0b03d6529b2dace584707485447506")
        let alias = "d3cce90f346c195853314572f5ca2d2026423975"
        func legacyURL(_ url: URL) throws -> URL {
            try XCTUnwrap(URL(string: url.absoluteString.replacingOccurrences(of: PlasmaCatalogAdapter.snapshotRevision, with: alias)))
        }
        let previous = try WallpaperReference(providerIdentifier: pastel.providerIdentifier, wallpaperID: pastel.wallpaperID,
            sourcePageURL: legacyURL(pastel.sourcePageURL), originalURL: legacyURL(pastel.originalURL),
            previewURL: legacyURL(pastel.previewURL), thumbnailURL: legacyURL(pastel.thumbnailURL),
            width: pastel.width, height: pastel.height, uploader: pastel.uploader, tags: pastel.tags, cachedLocalPath: nil,
            title: pastel.title, license: pastel.license, licenseVersion: pastel.licenseVersion, licenseURL: pastel.licenseURL,
            catalog: pastel.catalog)
        let checked = try await library.checkedReference(for: previous)
        XCTAssertEqual(checked, pastel)
        XCTAssertEqual(PlasmaCatalogAdapter.reviewedPreview(for: previous.previewURL)?.url, pastel.previewURL)
        let wrongPage = try XCTUnwrap(URL(string: previous.sourcePageURL.absoluteString.replacingOccurrences(of: alias, with: String(repeating: "a", count: 40))))
        XCTAssertFalse(adapter.allowsPage(wrongPage, id: pastel.wallpaperID))
        let altered = try XCTUnwrap(URL(string: pastel.previewURL.absoluteString + "?modified=1"))
        XCTAssertFalse(RemoteThumbnailProvider(memoryOnly: true).canLoad(altered))
        let mismatched = try XCTUnwrap(works.first { $0.wallpaperID == "Canopee" })
        XCTAssertEqual(mismatched.remotePreview?.fidelity, .croppedThumbnail)
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testCatalogPlasmaRejectsChangedOriginalAndThumbnailPayloads() async throws {
        let originalClient = CatalogRouteClient { _ in (503, Data(), "application/json") }
        let library = CatalogLibrary(client: originalClient)
        let list = try await library.search(.plasma, query: .init(query: "Pastel Hills"), page: 1)
        let work = try XCTUnwrap(list.wallpapers.first)
        let size = 298_654
        func jpeg(width: Int, height: Int) -> Data {
            var bytes = Self.imageData(width: width, height: height, type: "public.jpeg")
            precondition(bytes.count < size)
            bytes.append(Data(count: size - bytes.count))
            return bytes
        }
        let wrongBytes = jpeg(width: 3_200, height: 2_000)
        let wrongDimensions = jpeg(width: 640, height: 400)
        for (data, mime) in [(Data(wrongBytes.dropLast()), "image/jpeg"), (wrongBytes, "application/octet-stream"),
                             (wrongDimensions, "image/jpeg"), (wrongBytes, "image/jpeg")] {
            let client = CatalogRouteClient { _ in (200, data, mime) }
            do {
                _ = try await CatalogLibrary(client: client).downloadOriginal(for: work)
                XCTFail("Changed Plasma original passed its pins")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
                XCTAssertEqual(client.requests, [work.originalURL])
            }
        }

        let png = Self.imageData(width: 20, height: 10)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try png.write(to: file)
        let hash = try WallpaperHistoryStore.sha256(of: file)
        let good = PlasmaCatalogAdapter.Rendition(filename: "screenshot.png", width: 20, height: 10, bytes: Int64(png.count), sha256: hash)
        let otherSize = PlasmaCatalogAdapter.Rendition(filename: "screenshot.png", width: 10, height: 20, bytes: good.bytes, sha256: hash)
        let otherHash = PlasmaCatalogAdapter.Rendition(filename: "screenshot.png", width: 20, height: 10, bytes: good.bytes, sha256: String(repeating: "0", count: 64))
        let url = work.previewURL
        let goodTransport = CatalogTransport(hosts: [PlasmaCatalogAdapter.mediaHost], client: CatalogRouteClient { _ in (200, png, "image/png") })
        let image = try await RemoteThumbnailProvider.loadPlasmaThumbnail(url: url, pin: good, size: 20, transport: goodTransport)
        XCTAssertNotNil(image)
        for (data, mime, pin) in [(Data(png.dropLast()), "image/png", good), (png, "image/jpeg", good),
                                  (png, "image/png", otherSize), (png, "image/png", otherHash)] {
            let transport = CatalogTransport(hosts: [PlasmaCatalogAdapter.mediaHost], client: CatalogRouteClient { _ in (200, data, mime) })
            do {
                _ = try await RemoteThumbnailProvider.loadPlasmaThumbnail(url: url, pin: pin, size: 20, transport: transport)
                XCTFail("Changed Plasma preview passed its pins")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
            }
        }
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

    private func naturalistVerifiedServer(deny: Bool = false, hold: Bool = false) throws -> CatalogRouteClient {
        func base(_ id: Int) -> String { "https://inaturalist-open-data.s3.amazonaws.com/photos/\(id + 100)" }
        let rows: [[String: Any]] = (1...5).map { id in
            ["id": id, "taxon": ["name": "Kingfisher"], "photos": [[
                "id": id + 100, "license_code": "cc-by", "hidden": false,
                "url": base(id) + "/square.jpg", "attribution": "(c) Wildlife Photographer, some rights reserved (CC BY)",
                "original_dimensions": ["width": 1920, "height": 1080]
            ]]]
        }
        let indexed = try JSONSerialization.data(withJSONObject: ["page": 1, "total_results": 55, "results": rows])
        let records = try (1...4).map { id -> Data in
            let photo: [String: Any] = [
                "id": id + 100, "width": 1920, "height": 1080, "license_code": "CC-BY",
                "license_url": "https://creativecommons.org/licenses/by/\(id == 2 ? "3.0" : "4.0")/",
                "attribution": "(c) Wildlife Photographer, some rights reserved (CC BY), uploaded by Observer",
                "square_url": base(id) + "/square.jpg", "medium_url": base(id == 3 ? 4 : id) + "/medium.jpg",
                "large_url": base(id) + "/large.jpg", "hidden": id == 4
            ]
            return try JSONSerialization.data(withJSONObject: ["id": id, "observation_photos": [["photo": photo]]])
        }
        let client = CatalogRouteClient { url in
            if url.host == "api.inaturalist.org" { return (200, indexed, "application/json") }
            guard !deny else { return (403, Data(), "application/json") }
            guard let id = Int(url.deletingPathExtension().lastPathComponent), records.indices.contains(id - 1) else {
                return (404, Data(), "application/json")
            }
            return (200, records[id - 1], "application/json")
        }
        if hold {
            client.beforeReply = { url in
                if url.host == "www.inaturalist.org" { try await Task.sleep(nanoseconds: 10_000_000_000) }
            }
        }
        return client
    }

    func testCatalogInaturalistVerifiesExactPerPhotoDeedAndBoundsRequests() async throws {
        let adapter = INaturalistCatalogAdapter(sharesThrottle: false)
        let client = try naturalistVerifiedServer()
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        let page = try await adapter.search(CatalogSearchOptions(query: "kingfisher", inaturalistLicense: .verifiedCCBY),
                                            page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 5)
        XCTAssertEqual(client.peak, 1)
        XCTAssertTrue(client.requests[0].query?.contains("photo_license=cc-by") == true)
        XCTAssertTrue(client.requests[0].query?.contains("per_page=4") == true)
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID), ["1-101"])
        XCTAssertEqual(page.total, 55)
        let item = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(item.imageAttribution?.deed, ImageAttribution.ccBy4Deed)
        XCTAssertEqual(item.imageAttribution?.credit, "(c) Wildlife Photographer, some rights reserved (CC BY)")
        XCTAssertEqual(item.displayCreator, "Wildlife Photographer")
        XCTAssertNil(item.useRestriction)
        XCTAssertTrue(item.requiresManualOriginal)
        let restored = try JSONDecoder().decode(WallpaperReference.self, from: JSONEncoder().encode(item))
        let refreshed = try await adapter.refresh(restored, transport: transport)
        XCTAssertTrue(refreshed.allowsAttributedRefresh(from: restored))
    }

    func testCatalogInaturalistStopsOnDeniedPublisherAndCancelsRemainingChecks() async throws {
        let options = CatalogSearchOptions(query: "kingfisher", inaturalistLicense: .verifiedCCBY)
        let deniedAdapter = INaturalistCatalogAdapter(sharesThrottle: false)
        let deniedClient = try naturalistVerifiedServer(deny: true)
        let deniedTransport = CatalogTransport(hosts: deniedAdapter.hosts, client: deniedClient)
        for _ in 0..<2 {
            do {
                _ = try await deniedAdapter.search(options, page: 1, transport: deniedTransport)
                XCTFail("A denied publisher response cannot qualify a photo")
            } catch { XCTAssertEqual(error as? RemoteProviderError, .httpStatus(403)) }
        }
        XCTAssertEqual(deniedClient.requests.filter { $0.host == "www.inaturalist.org" }.count, 1)

        let cancelAdapter = INaturalistCatalogAdapter(sharesThrottle: false)
        let heldClient = try naturalistVerifiedServer(hold: true)
        let heldTransport = CatalogTransport(hosts: cancelAdapter.hosts, client: heldClient)
        let search = Task { try await cancelAdapter.search(options, page: 1, transport: heldTransport) }
        defer { search.cancel() }
        for _ in 0..<120 where heldClient.requests.count < 2 {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(heldClient.requests.count, 2)
        search.cancel()
        do {
            _ = try await search.value
            XCTFail("Cancelled publisher verification delivered results")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(heldClient.requests.count, 2)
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
        XCTAssertEqual(records.filter { !$0.browseOnly }.count, 10)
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
        XCTAssertEqual(adapter.hosts, ["tysontan.com", "www.offirmo.net", "raw.githubusercontent.com", "naikomy.art", "files.silverwing.one"])
    }

    func testCatalogPortfoliosNaikomyDemoIsNeverAnAutomaticTile() async throws {
        let adapter = PortfolioCatalogAdapter()
        let record = try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "dragon-cave" })
        let original = try XCTUnwrap(URL(string: record.original))
        let demo = try XCTUnwrap(URL(string: record.thumbnail))
        // The grant: exact CC BY-SA 4.0 original, artist credit, the artist's own page, and the native pins.
        XCTAssertEqual(record.artist, "Sabra Naikomy")
        XCTAssertEqual(record.credit, "© 2023 Sabra Naikomy")
        XCTAssertEqual([record.width, record.height, Int(record.bytes)], [4096, 3072, 13_589_041])
        XCTAssertEqual(record.sha256, "06060abfa1a7b73b4d83ad8a334216ca1ac4869080b33253e2362cfae203bd72")
        let pin = try XCTUnwrap(record.explicitPreview)
        XCTAssertEqual([pin.width, pin.height, Int(pin.bytes)], [1500, 1125, 2_682_830])
        XCTAssertEqual(pin.sha256, "c2d36abf6deb73a8cddad8519bf49b0bed8a59de52b430082c952aa067caf77a")
        let reference = PortfolioCatalogAdapter.reference(for: record)
        XCTAssertEqual(reference.licenseDescription, "CC BY-SA 4.0")
        XCTAssertNil(reference.useRestriction)
        XCTAssertFalse(reference.isBrowseOnly)
        XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference))

        // The original is the only media the policy allows; the demo is no tile, no large preview and no original.
        XCTAssertTrue(adapter.allowsMedia(original, id: record.id, original: true))
        XCTAssertFalse(adapter.allowsMedia(demo, id: record.id, original: false))
        XCTAssertFalse(adapter.allowsMedia(original, id: record.id, original: false))
        XCTAssertFalse(adapter.allowsMedia(demo, id: record.id, original: true))
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        XCTAssertNil(reference.remotePreview)
        // A deliberate preview request can still find the exact pin, and only for exactly that address.
        XCTAssertEqual(PortfolioCatalogAdapter.explicitPreview(forMedia: demo), pin)
        XCTAssertNil(PortfolioCatalogAdapter.explicitPreview(forMedia: original))
        XCTAssertNil(PortfolioCatalogAdapter.explicitPreview(forMedia: try XCTUnwrap(URL(string: demo.absoluteString + "?x=1"))))
        // Records without a heavy preview keep their tiles.
        let waves = PortfolioCatalogAdapter.reference(for: try XCTUnwrap(PortfolioCatalogAdapter.records.first { $0.id == "waves" }))
        XCTAssertNotNil(waves.galleryThumbnailURL(large: false))

        // Pages and local search.
        XCTAssertTrue(adapter.allowsPage(try XCTUnwrap(URL(string: record.page)), id: record.id))
        XCTAssertTrue(adapter.allowsPage(try XCTUnwrap(URL(string: record.artistURL)), id: record.id))
        let library = CatalogLibrary(client: CatalogFixtureClient())
        let found = try await library.search(.portfolios, query: CatalogSearchOptions(query: "magic cave"), page: 1)
        XCTAssertEqual(found.wallpapers.map(\.wallpaperID), ["dragon-cave"])
        let creator = try XCTUnwrap(found.wallpapers.first?.catalog?.creator)
        let byNaikomy = try await library.search(.portfolios, query: CatalogSearchOptions(query: "", creator: creator), page: 1)
        XCTAssertEqual(byNaikomy.wallpapers.map(\.wallpaperID), ["dragon-cave", "dragon-tower-landscape_day",
                                                                 "dragon-tower-landscape_night", "dragon-tower-solarscale_1",
                                                                 "dragon-tower-solarscale_2"])
    }

    func testCatalogPortfoliosTowerUsesExactLogoFreePublisherRenditions() throws {
        let records = PortfolioCatalogAdapter.records.filter { $0.id.hasPrefix("dragon-tower-") }
        XCTAssertEqual(records.count, 4)
        let thumbnails = RemoteThumbnailProvider(memoryOnly: true)
        for record in records {
            let reference = PortfolioCatalogAdapter.reference(for: record)
            let thumbnail = try XCTUnwrap(reference.galleryThumbnailURL(large: false))
            let pin = try XCTUnwrap(PortfolioCatalogAdapter.automaticPreview(forMedia: thumbnail))
            XCTAssertEqual([reference.width, reference.height], [4096, 3072])
            XCTAssertEqual([pin.width, pin.height], [640, 480])
            XCTAssertLessThan(pin.bytes, 600_000)
            XCTAssertTrue(reference.originalURL.path.hasSuffix("/no_logo/4096x3072.png"))
            XCTAssertTrue(thumbnails.canLoad(thumbnail))
            XCTAssertFalse(thumbnails.canLoad(reference.originalURL))
            XCTAssertNil(PortfolioCatalogAdapter.explicitPreview(forMedia: thumbnail))
            XCTAssertEqual(reference.licenseDescription, "CC BY-SA 4.0")
            XCTAssertEqual(reference.catalog?.credit, "© 2026 Sabra Naikomy · A Dragon and the Tower")
            XCTAssertTrue(CatalogLibrary.canUse(reference))
        }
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
        XCTAssertNil(PlasmaCatalogAdapter().expectedSHA256(for: "unreviewed"))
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
        XCTAssertEqual(Array(RemoteProviderID.allCases.prefix(10)).map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa", "portfolios"])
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

    func testCatalogFlickrAccountFeedShowsOnlyTheExactAccountAsPostingCards() async throws {
        // In the shape of the reviewed receipt for `photos_public.gne?id=193589205@N06&tags=digitalart,illustration&tagmode=any&format=atom`.
        let feed = flickrFeed(tag: "digitalart", entries: [
            flickrEntry(id: 5_568_065_5187),
            flickrEntry(id: 5_568_065_5188, slug: "loanaibarramazari", title: "Salt &amp; Pepper", author: "Loana Ibarra", nsid: "39251582@N03"),
            flickrEntry(id: 5_568_065_5189, nsid: nil),
        ])
        let account = CatalogCreator(id: "193589205@N06", name: "Cha Moonglow")
        let adapter = FlickrFeedAdapter()
        let client = CountingClient(body: Data(feed.utf8))
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)

        let page = try await adapter.search(CatalogSearchOptions(query: "", account: account), page: 1, transport: transport)
        // One fetched response is the whole sample: one page, no pagination, no invented total.
        XCTAssertEqual(page.currentPage, 1)
        XCTAssertEqual(page.lastPage, 1)
        XCTAssertFalse(page.hasMorePages)
        XCTAssertEqual(page.total, page.wallpapers.count)
        do {
            _ = try await adapter.search(CatalogSearchOptions(query: "", account: account), page: 2, transport: transport)
            XCTFail("an account feed has no second page")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        XCTAssertEqual(client.requests.count, 1, "the refused second page never reaches the network")
        // The request is the documented account feed, pinned to the exact NSID.
        XCTAssertEqual(client.requests.first?.absoluteString,
                       "https://www.flickr.com/services/feeds/photos_public.gne?id=193589205@N06&tags=digitalart,illustration&tagmode=any&format=atom")
        // A returned account mismatch is refused, never shown.
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID), ["55680655187"])
        XCTAssertEqual(page.hiddenCount, 2, "the other account's entry and the unbound one stay hidden")
        let reference = try XCTUnwrap(page.wallpapers.first)
        XCTAssertEqual(reference.providerIdentifier, "flickr")
        XCTAssertEqual(reference.sourcePageURL.absoluteString, "https://www.flickr.com/photos/193589205@N06/55680655187/")
        // The exact account identity travels with the row, in the account role — never as the artist.
        XCTAssertEqual(reference.catalog?.account, CatalogCreator(id: "193589205@N06", name: "Cha Moonglow ✧ Moon Dust ☾ Owner"))
        XCTAssertNil(reference.catalog?.creator)
        XCTAssertNil(reference.displayCreator)
        XCTAssertNil(reference.displayCredit)
        XCTAssertNil(reference.exportCredit)
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        // The card names the account sample, and never a tag feed.
        let card = try XCTUnwrap(reference.flickrCardText)
        XCTAssertTrue(card.contains("Uploaded by Cha Moonglow ✧ Moon Dust ☾ Owner"))
        XCTAssertTrue(card.contains("Recent uploads from this account’s feed"))
        XCTAssertFalse(card.lowercased().contains("tagged"))
        XCTAssertTrue(card.contains("View on Flickr ↗"))
        XCTAssertTrue(card.contains(FlickrFeedAdapter.attributionNotice))
        // Text-only: no media is ever requested, and the exact page is the only link allowed.
        XCTAssertFalse(adapter.allowsMedia(reference.sourcePageURL, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(reference.sourcePageURL, id: reference.wallpaperID, original: false))
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: reference.wallpaperID))
        // Refresh re-derives the row from a fresh fetch of the same account feed, still the exact account.
        let refreshed = try await adapter.refresh(reference, transport: CatalogTransport(hosts: adapter.hosts, client: CountingClient(body: Data(feed.utf8))))
        XCTAssertEqual(refreshed, reference)
    }

    func testCatalogFlickrAccountDeniesUnsafeIdentifiersAndKeepsTheOldTextFeeds() async throws {
        let adapter = FlickrFeedAdapter()
        let client = CountingClient(body: Data(flickrFeed(tag: "digitalart", entries: [flickrEntry(id: 5_568_065_5187)]).utf8))
        let transport = CatalogTransport(hosts: adapter.hosts, client: client)
        for unsafe in ["", "   ", "193589205", "@N06", "193589205@", "a@b@c", "1 9@N06", "<script>@", "193589205@N0́",
                       "193589205@N06 ", String(repeating: "9", count: 33) + "@N06", "193589205@" + String(repeating: "N", count: 17)] {
            do {
                _ = try await adapter.search(CatalogSearchOptions(query: "", account: CatalogCreator(id: unsafe, name: "x")),
                                             page: 1, transport: transport)
                XCTFail("an unsafe account identity must be denied: \(unsafe)")
            } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        }
        XCTAssertEqual(client.requests.count, 0, "an unsafe identity never reaches the network")
        // The old tagged text feeds behave exactly as before: two pages, tag-labeled cards, no third page.
        let first = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(first.lastPage, 2)
        XCTAssertEqual(first.wallpapers.first?.tags, ["digitalart"])
        XCTAssertEqual(first.wallpapers.first?.catalog?.creator?.id, "193589205@N06")
        XCTAssertTrue(try XCTUnwrap(first.wallpapers.first?.flickrCardText).contains("Recent uploads tagged digitalart"))
        do {
            _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 3, transport: transport)
            XCTFail("a third page cannot exist")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
    }

    /// The account role is optional, so references saved by older builds still decode.
    func testCatalogRecordAccountRoleDecodesOldSavedData() throws {
        let old = try JSONDecoder().decode(CatalogRecord.self,
                                           from: Data(#"{"creator":{"id":"2103429","name":"Maker"},"browseOnly":true}"#.utf8))
        XCTAssertNil(old.account)
        XCTAssertEqual(old.creator?.id, "2103429")
        let account = CatalogRecord(account: CatalogCreator(id: "scardonia", name: "Scardonia"), browseOnly: true)
        let round = try JSONDecoder().decode(CatalogRecord.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(round.account, CatalogCreator(id: "scardonia", name: "Scardonia"))
        XCTAssertNil(round.creator)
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

    @MainActor
    func testArtworkMediumFallbackRequiresBothFieldsAndPreservesLiteralPages() async throws {
        let query = "Venice watercolor"
        let split = try XCTUnwrap(FederatedArtworkSearch.ngaMediumFallback(for: query))
        XCTAssertEqual(FederatedArtworkSearch.ngaMediumFallback(for: "watercolor Venice"), split)
        XCTAssertNil(FederatedArtworkSearch.ngaMediumFallback(for: "Venice watercolor oil"))
        XCTAssertNil(FederatedArtworkSearch.ngaMediumFallback(for: "watercolor"))
        let rows = [ngaWork("b", title: "Boats at Venice", medium: "watercolor on paper", width: 4, height: 2),
                    ngaWork("a", title: "An Evening in Venice", medium: "watercolor", width: 4, height: 2),
                    ngaWork("c", title: "Venice Canal", medium: "oil", width: 4, height: 2),
                    ngaWork("d", title: "A Canal", medium: "watercolor", width: 4, height: 2)]
        let corpus = try ngaCorpus(works: rows)
        XCTAssertEqual(try corpus.page(query: query, creatorID: nil, number: 1, size: 1).total, 0)
        let first = try corpus.page(query: query, creatorID: nil, number: 1, size: 1, mediumFallback: split)
        XCTAssertTrue(first.usedMediumFallback)
        XCTAssertEqual(first.total, 2)
        XCTAssertEqual(first.works.map(\.id), ["a"])
        XCTAssertEqual(try corpus.page(query: query, creatorID: nil, number: 2, size: 1, mediumFallback: split).works.map(\.id), ["b"])
        let withLiteral = try ngaCorpus(works: rows + [ngaWork("late", title: "Venice Watercolor", width: 4, height: 2)])
        XCTAssertEqual(try withLiteral.page(query: query, creatorID: nil, number: 1, size: 1, mediumFallback: split).works.map(\.id), ["late"])
        XCTAssertEqual(try withLiteral.page(query: query, creatorID: nil, number: 2, size: 1, mediumFallback: split).works.count, 0)
        let literalPage = try await NGACatalogAdapter(corpus: withLiteral).search(CatalogSearchOptions(query: query),
                                                                               page: 1, mediumFallback: split)
        XCTAssertNil(literalPage.appliedInterpretation)
        let falseMedia = try ngaCorpus(works: [
            ngaWork("pink", title: "Venice", medium: "pink chalk", width: 4, height: 2),
            ngaWork("toile", title: "Venice", medium: "toile", width: 4, height: 2),
            ngaWork("ink", title: "Venice", medium: "pen-and-ink", width: 4, height: 2)
        ])
        for (medium, expected) in [("ink", ["ink"]), ("oil", [])] {
            let qualified = NGACorpus.MediumQuery(medium: medium, phrase: "Venice")
            XCTAssertEqual(try falseMedia.page(query: "Venice " + medium, creatorID: nil, number: 1, size: 20,
                                               mediumFallback: qualified).works.map(\.id), expected)
        }
        let named = try ngaCorpus(works: [
            ngaWork("maker", title: "A Convent", attribution: "After Master of the Small Landscapes",
                    medium: "etching", width: 4, height: 2, artists: [["12", "Master of the Small Landscapes"]])
        ])
        for (phrase, count) in [("landscape", 0), ("Master of the Small Landscapes", 1)] {
            let split = NGACorpus.MediumQuery(medium: "etching", phrase: phrase)
            XCTAssertEqual(try named.page(query: phrase + " etching", creatorID: nil, number: 1, size: 20,
                                          mediumFallback: split).total, count)
        }
        let engine = FederatedArtworkSearch { _, options, page, _ in
            try await NGACatalogAdapter(corpus: corpus).search(options, page: page, mediumFallback: split)
        }
        let settled = expectation(description: "Qualified rows report exactly how they matched")
        engine.start(query: query, sources: [.init(provider: .nga, query: query)]) { snapshot in
            if !snapshot.isSearching {
                XCTAssertEqual(snapshot.sources.first?.appliedInterpretation, "“Venice” · medium watercolor")
                XCTAssertEqual(snapshot.sources.first?.query, query)
                settled.fulfill()
            }
        }
        await fulfillment(of: [settled], timeout: 3)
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

    func testCatalogNGABundledRowsMatchTypedJSONDecode() throws {
        // An independent Codable reader for the generator's wire document. Compare every field of
        // every work so a faster loader cannot change a credit, rendition address or artist order.
        struct Row: Decodable {
            let i, th: String
            let o, w, h: Int
            let t, d, a, m, c: String?
            let k: [[String]]?
        }
        struct Document: Decodable {
            let header: NGACorpus.Header
            let rows: [Row]
            private enum CodingKeys: String, CodingKey { case rows }

            init(from decoder: Decoder) throws {
                header = try NGACorpus.Header(from: decoder)
                let container = try decoder.container(keyedBy: CodingKeys.self)
                rows = try container.decode([Row].self, forKey: .rows)
            }
        }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "nga-corpus.json", withExtension: "deflate"))
        let compressed = try Data(contentsOf: url)
        let expected = try JSONDecoder().decode(Document.self, from: (compressed as NSData).decompressed(using: .zlib) as Data)
        let actual = try XCTUnwrap(NGACatalogAdapter().corpus)
        XCTAssertEqual(actual.header, expected.header)
        XCTAssertEqual(actual.works.count, expected.rows.count)
        for (row, work) in zip(expected.rows, actual.works) {
            let artists = (row.k ?? []).compactMap { pair in
                pair.count == 2 ? NGACorpus.Artist(id: pair[0], name: pair[1]) : nil
            }
            let reference = NGACorpus.Work(id: row.i, objectID: row.o, title: row.t, date: row.d,
                                           attribution: row.a, medium: row.m, classification: row.c,
                                           width: row.w, height: row.h, thumbnail: row.th, artists: artists)
            guard work == reference else { return XCTFail("NGA snapshot fields differ for \(row.i)") }
        }
    }

    func testCatalogNGADecodeRejectsMistypedPublishedFields() throws {
        var row = ngaWork("test", width: 2, height: 1)
        row["t"] = NSNull()
        row["k"] = [[], ["alone"], ["2", "Maker"]]
        let valid = try XCTUnwrap(ngaCorpus(works: [row]).works.first)
        XCTAssertNil(valid.title)
        XCTAssertEqual(valid.artists, [NGACorpus.Artist(id: "2", name: "Maker")])

        let invalid: [(String, Any)] = [
            ("i", 2), ("o", true), ("w", 1.5), ("h", "2"), ("th", NSNull()),
            ("t", false), ("d", 1950), ("a", ["Maker"]), ("c", [:]), ("m", 0), ("k", [["2", 42]])
        ]
        for (key, value) in invalid {
            var broken = row
            broken[key] = value
            XCTAssertThrowsError(try ngaCorpus(works: [broken]), "mistyped field \(key)")
        }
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

    func testCatalogNGACancelledRequestsStopFilteringAndOrdering() async throws {
        let rows = (1...25).map { ngaWork(String($0), title: "Study \($0)", width: 500, height: 700) }
        let corpus = try ngaCorpus(works: rows)
        let adapter = NGACatalogAdapter(corpus: corpus)
        let transport = CatalogTransport(hosts: [], client: CatalogFixtureClient())

        func expectCancellation(_ work: @escaping () async throws -> Void, line: UInt = #line) async {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await work()
            }
            switch await task.result {
            case .success: XCTFail("Expected the superseded search to stop", line: line)
            case .failure(let error): XCTAssertTrue(error is CancellationError, "\(error)", line: line)
            }
        }

        await expectCancellation {
            _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        }
        // Enter each scan directly, as when the task is cancelled after the adapter starts.
        for query in ["no matching title", ""] {
            await expectCancellation { _ = try corpus.page(query: query, creatorID: nil, number: 1, size: 20) }
        }

        let current = try await adapter.search(CatalogSearchOptions(query: "study"), page: 2, transport: transport)
        XCTAssertEqual(current.total, 25)
        XCTAssertEqual(current.wallpapers.map(\.wallpaperID), ["21", "22", "23", "24", "25"])
    }

    func testCatalogNGAPagesMatchFullOrderingAndPreserveArtistMembership() async throws {
        // Descending natural titles repeatedly replace the early-page cutoff. Ties exercise both
        // the UUID tiebreaker and the source order when two injected rows have the same title/UUID.
        let works = (0..<125).reversed().map { n in
            ngaWork(String(format: "%04d", n / 2), objectID: n + 1,
                    title: n < 4 ? nil : "Étude \(n / 4)", medium: n.isMultiple(of: 3) ? "oil" : nil,
                    width: 500, height: 700, thumbnail: n == 10 ? "https://example.org/invalid" : nil,
                    artists: n.isMultiple(of: 2) ? [["1", "First"], ["2", "Second"], ["2", "Second"]] : [])
        }
        let corpus = try ngaCorpus(works: works)
        let adapter = NGACatalogAdapter(corpus: corpus)
        let transport = CatalogTransport(hosts: [], client: CatalogFixtureClient())
        XCTAssertEqual(corpus.work(id: "0000")?.objectID, 2)

        for (query, artist) in [("", nil), ("etude", nil), ("", "2"), ("oil", "2"), ("Second", "2"), ("", "missing")] {
            let expected = corpus.works.filter { work in
                let fields = [work.title, work.medium].compactMap { $0 } + work.artists.map(\.name)
                return (artist == nil || work.artists.contains { $0.id == artist })
                    && (query.isEmpty || fields.contains { $0.localizedStandardContains(query) })
            }.sorted {
                let order = ($0.title ?? "").localizedStandardCompare($1.title ?? "")
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
            let options = CatalogSearchOptions(query: query, creator: artist.map { CatalogCreator(id: $0, name: "unused") })
            let last = max(1, (expected.count + 19) / 20)
            for page in Array(1...last) + [Int.max] {
                let actual = try await adapter.search(options, page: page, transport: transport)
                let slice = page <= last ? expected.dropFirst((page - 1) * 20).prefix(20) : []
                XCTAssertEqual(actual.wallpapers, slice.compactMap(NGACatalogAdapter.reference(for:)))
                XCTAssertEqual(actual.total, expected.count)
                XCTAssertEqual(actual.currentPage, page)
                XCTAssertEqual(actual.lastPage, last)
            }
        }
    }

    func testCatalogNGAMakerSearchStartsAtAWordAndIgnoresPunctuation() throws {
        func row(_ id: String, _ title: String, _ attribution: String, _ artists: [[String]]) -> [String: Any] {
            ngaWork(id, title: title, attribution: attribution, width: 4, height: 2, artists: artists)
        }
        let corpus = try ngaCorpus(works: [
            row("composed", "First plate", "각", []),
            row("decomposed", "Second plate", "\u{1100}\u{1161}\u{11A8}", []),
            row("monet", "Water Lilies", "Claude Monet", [["1", "Claude Monet"]]),
            row("simonet", "Plate 3", "Jean-Baptiste Blaise Simonet after Jean-Michel Moreau",
                [["2", "Jean-Baptiste Blaise Simonet"], ["3", "Jean-Michel Moreau"]]),
            row("moneta", "Plate 4", "Antonello della Moneta", [["4", "Antonello della Moneta"]]),
            row("lautrec", "Divan Japonais", "Henri de Toulouse-Lautrec", [["5", "Henri de Toulouse-Lautrec"]]),
            row("turner", "Plate 5", "Harriet Gunn after E.J. Turner", [["6", "Harriet Gunn"], ["7", "E.J. Turner"]]),
            row("manet", "Olympia", "Édouard Manet", [["8", "Édouard Manet"]]),
            row("both", "Pair", "Gunn and Moreau", [["6", "Harriet Gunn"], ["3", "Jean-Michel Moreau"]]),
            ngaWork("title", title: "After Monet's Garden", width: 4, height: 2, artists: [["9", "Anon"]])
        ])
        func ids(_ query: String, creator: String? = nil) throws -> Set<String> {
            Set(try corpus.page(query: query, creatorID: creator, number: 1, size: 20).works.map(\.id))
        }
        // The original literal folded matcher distinguishes these two Hangul spellings.
        XCTAssertEqual(try ids("각"), ["composed"])
        XCTAssertEqual(try ids("\u{1100}\u{1161}\u{11A8}"), ["decomposed"])
        // A word of a name starts a match; the middle of another name is a different person.
        XCTAssertEqual(try ids("Monet"), ["monet", "moneta", "title"])
        XCTAssertEqual(try ids("monet"), try ids("MONET"))
        XCTAssertEqual(try ids("Claude Monet"), ["monet"])
        // A partial word keeps matching as it is typed, with or without the accent.
        XCTAssertEqual(try ids("Mon"), ["monet", "moneta", "title"])
        XCTAssertEqual(try ids("Edouard Man"), ["manet"])
        XCTAssertEqual(try ids("Édouard Manet"), ["manet"])
        // Hyphens, periods and spacing in the record or in the query do not decide a match.
        XCTAssertEqual(try ids("Toulouse Lautrec"), ["lautrec"])
        XCTAssertEqual(try ids("Toulouse-Lautrec"), ["lautrec"])
        XCTAssertEqual(try ids("Jean Baptiste Blaise"), ["simonet"])
        XCTAssertEqual(try ids("E. J. Turner"), ["turner"])
        XCTAssertEqual(try ids("e.j. turner"), ["turner"])
        // Two makers never join into one name.
        XCTAssertEqual(try ids("Moreau Harriet"), [])
        XCTAssertEqual(try ids("Gunn and Moreau"), ["both"])
        // Other fields stay a literal substring search, and a query with no word falls back to the literal test.
        XCTAssertEqual(try ids("ater Lil"), ["monet"])
        XCTAssertTrue(try ids(".").contains("turner"))
        // Creator pivots still follow every relationship the record states, and still narrow a text search.
        XCTAssertEqual(try ids("", creator: "6"), ["turner", "both"])
        XCTAssertEqual(try ids("Moreau", creator: "6"), ["both"])
        XCTAssertEqual(try ids("Monet", creator: "2"), [])
    }

    func testCatalogNGABundledMakerSearchKeepsWholeNamesAndRemovesInfixCollisions() throws {
        let corpus = try XCTUnwrap(NGACatalogAdapter().corpus)
        func works(_ query: String) throws -> [NGACorpus.Work] {
            try corpus.page(query: query, creatorID: nil, number: 1, size: corpus.works.count).works
        }
        let monet = try works("Monet")
        XCTAssertFalse(monet.isEmpty)
        for work in monet {
            // Every hit has the word in a description field or at the start of a maker word, never inside another one.
            let makers = ([work.attribution].compactMap { $0 } + work.artists.map(\.name))
            let inFields = [work.title, work.medium, work.classification, work.date].compactMap { $0 }
            XCTAssertTrue(makers.contains { $0.range(of: "\\bmonet", options: [.regularExpression, .caseInsensitive]) != nil }
                          || inFields.contains { $0.localizedStandardContains("Monet") }, work.id)
        }
        let unhyphenated = try works("Toulouse Lautrec")
        let hyphenated = try works("Toulouse-Lautrec")
        // Two Charles Maurin prints match the hyphenated phrase literally in their titles.
        // The remaining ordered works must match for either spelling.
        let maurinPrints: Set<String> = ["168c4f1d-2ceb-47f8-b610-75a4eebc9165",
                                         "e566c07e-558f-4ac0-b4a1-46aa8b49bb6a"]
        let literalTitleMatches = hyphenated.filter { maurinPrints.contains($0.id) }
        XCTAssertEqual(Set(literalTitleMatches.map(\.id)), maurinPrints)
        XCTAssertTrue(literalTitleMatches.allSatisfy {
            $0.title == "Henri de Toulouse-Lautrec" && $0.attribution == "Charles Maurin"
        })
        XCTAssertEqual(unhyphenated.map(\.id), hyphenated.filter { !maurinPrints.contains($0.id) }.map(\.id))
        XCTAssertFalse(unhyphenated.isEmpty)
        XCTAssertEqual(try works("Édouard Manet").map(\.id), try works("Edouard Manet").map(\.id))
        // A work with an exact creator ID is still found by that creator's complete published name.
        let cassatt = try works("Mary Cassatt")
        let pivot = try corpus.page(query: "", creatorID: "1107", number: 1, size: corpus.works.count).works
        XCTAssertFalse(pivot.isEmpty)
        XCTAssertTrue(Set(pivot.map(\.id)).isSubset(of: Set(cassatt.map(\.id))))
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

    // MARK: Art Institute of Chicago

    /// One compact row, exactly as `Scripts/build-artic-corpus.py` writes it.
    private func articRow(_ id: Int, title: String? = nil, date: String? = nil, artistDisplay: String? = nil,
                          artistTitle: String? = nil, artistID: Int? = nil, medium: String? = nil,
                          type: String? = nil, origin: String? = nil, referenceNumber: String? = nil) -> [String: Any] {
        var row: [String: Any] = ["i": id, "t": title ?? "Study \(id)"]
        for (key, value) in [("d", date), ("a", artistDisplay), ("n", artistTitle), ("m", medium),
                             ("y", type), ("o", origin), ("r", referenceNumber)] {
            if let value { row[key] = value }
        }
        if let artistID { row["v"] = artistID }
        return row
    }

    private func articFixture(rows: [[String: Any]], editPayload: (inout Data) -> Void = { _ in }) throws -> Data {
        let header = try JSONSerialization.data(withJSONObject: [
            "source": "artic",
            "archiveSHA256": "632d9b8796015c577ca54120a5466a8cd916ad24ff522b2650a9ef29573f7892",
            "snapshotDate": "2026-10-18", "generatedAt": "2026-11-30T00:00:00Z",
            "counts": ["rows": rows.count, "kept": rows.count, "noCreator": 0, "excludedBy": [String: Int]()],
        ] as [String: Any])
        func word(_ n: Int) -> Data {
            withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) }
        }
        var strings = [Data()], records = Data()
        for row in rows.sorted(by: { ($0["i"] as! Int) < ($1["i"] as! Int) }) {
            records.append(word(row["i"] as! Int))
            records.append(word(row["v"] as? Int ?? 0))
            for key in ["t", "d", "a", "n", "m", "y", "o", "r"] {
                guard let value = row[key] as? String else { records.append(word(0)); continue }
                let bytes = Data(value.utf8)
                if !strings.contains(bytes) { strings.append(bytes) }
                records.append(word(try XCTUnwrap(strings.firstIndex(of: bytes))))
            }
        }
        var payload = word(header.count) + word(strings.count) + word(rows.count) + header
        for string in strings { payload.append(word(string.count)); payload.append(string) }
        payload.append(records)
        editPayload(&payload)
        var length = compressBound(UInt(payload.count))
        var encoded = Data(count: Int(length))
        let status = encoded.withUnsafeMutableBytes { output in
            payload.withUnsafeBytes { input in
                compress2(output.bindMemory(to: UInt8.self).baseAddress, &length,
                          input.bindMemory(to: UInt8.self).baseAddress, UInt(input.count), Z_BEST_SPEED)
            }
        }
        XCTAssertEqual(status, Z_OK)
        return Data("AIC1".utf8) + word(payload.count) + encoded.prefix(Int(length))
    }

    private func articCorpus(rows: [[String: Any]]) throws -> ArticCorpus {
        try ArticCorpus.decode(articFixture(rows: rows))
    }

    func testCatalogArticCompactResourceBoundsAndLocaleFolding() throws {
        let rows = [articRow(9, title: "IŞIK", medium: "Ｃａｆｅ\u{301}"), articRow(12, title: "A\u{0}B"),
                    articRow(21, title: "a가")]
        let valid = try articFixture(rows: rows)
        for identifier in ["en_US", "tr_TR", "lt_LT"] {
            let locale = Locale(identifier: identifier)
            let corpus = try ArticCorpus.decode(valid, locale: locale)
            for query in ["ışık", "isik", "cafe", "K\u{0}café", "a\u{0}b", "가"] {
                let fold: (String) -> String = {
                    $0.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
                }
                let expected = rows.filter { row in
                    fold(["t", "d", "a", "n", "m", "y", "o", "r"].compactMap { row[$0] as? String }
                        .joined(separator: "\u{0}")).contains(fold(query))
                }
                XCTAssertEqual(corpus.matchingOffsets(query, creator: nil).map { corpus.works[$0].id }, expected.compactMap { $0["i"] as? Int })
            }
        }
        var tooLarge = valid
        tooLarge.replaceSubrange(4..<8, with: [255, 255, 255, 255])
        var wrongChecksum = valid
        wrongChecksum[wrongChecksum.count - 1] ^= 1
        let invalidIndex = try articFixture(rows: rows) { $0.replaceSubrange(($0.count - 4)..<$0.count, with: [255, 255, 255, 255]) }
        let missingWord = try articFixture(rows: rows) { $0.removeLast() }
        let duplicateID = try articFixture(rows: [articRow(1), articRow(1)])
        for invalid in [tooLarge, wrongChecksum, valid.dropLast(), valid + Data([0]), invalidIndex, missingWord, duplicateID] {
            XCTAssertThrowsError(try ArticCorpus.decode(invalid))
        }
    }

    func testCatalogArticCorpusDecodeShowsThePinnedSnapshot() throws {
        let corpus = try articCorpus(rows: [
            articRow(26627, title: "A Sunday on La Grande Jatte — 1884", date: "1884/86",
                     artistDisplay: "Georges Seurat\nFrench, 1859-1891", artistTitle: "Georges Seurat",
                     artistID: 27732, medium: "Oil on canvas", type: "Painting", origin: "France",
                     referenceNumber: "1926.224")
        ])
        XCTAssertEqual(corpus.header.source, "artic")
        XCTAssertEqual(corpus.header.archiveSHA256, "632d9b8796015c577ca54120a5466a8cd916ad24ff522b2650a9ef29573f7892")
        XCTAssertEqual(corpus.header.snapshotDate, "2026-10-18")
        let work = try XCTUnwrap(corpus.work(id: 26627))
        XCTAssertEqual(work.title, "A Sunday on La Grande Jatte — 1884")
        XCTAssertEqual(work.date, "1884/86")
        XCTAssertEqual(work.artistDisplay, "Georges Seurat\nFrench, 1859-1891")
        XCTAssertEqual(work.artistTitle, "Georges Seurat")
        XCTAssertEqual(work.artistID, 27732)
        XCTAssertEqual([work.medium, work.type, work.origin, work.referenceNumber],
                       ["Oil on canvas", "Painting", "France", "1926.224"])
        XCTAssertEqual(work.credit, "Georges Seurat\nFrench, 1859-1891")

        // A row with only the mandatory keys decodes with every optional field absent, never empty fiction.
        let minimal = try articCorpus(rows: [articRow(9)])
        let bare = try XCTUnwrap(minimal.works.first)
        XCTAssertNil(bare.date); XCTAssertNil(bare.artistDisplay); XCTAssertNil(bare.artistTitle)
        XCTAssertNil(bare.artistID); XCTAssertNil(bare.medium); XCTAssertNil(bare.type)
        XCTAssertNil(bare.origin); XCTAssertNil(bare.referenceNumber)
        XCTAssertNil(minimal.work(id: 8))
        XCTAssertEqual(bare.credit, nil)

        // Corrupt bytes are an error, never a silently empty corpus.
        XCTAssertThrowsError(try ArticCorpus.decode(Data("not deflate".utf8)))
    }

    func testCatalogArticSearchPagingAndCreatorPivot() async throws {
        let rows = (1...25).map { index -> [String: Any] in
            articRow(index, title: index == 7 ? "Butte aux Cailles" : "Study \(index)",
                     date: "1890", artistDisplay: index % 2 == 1 ? "Félix Buhot\nFrench, 1847-1898" : "Mary Cassatt",
                     artistTitle: index % 2 == 1 ? "Félix Buhot" : "Mary Cassatt",
                     artistID: index % 2 == 1 ? 24 : 31, medium: index == 7 ? "Etching on laid paper" : nil,
                     type: index == 7 ? "Print" : nil)
        }
        let adapter = ArticCatalogAdapter(corpus: try articCorpus(rows: rows))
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

        // The catalogue keeps the archive's stable artwork ID order across pages.
        XCTAssertEqual(first.wallpapers.map(\.wallpaperID), (1...20).map(String.init))
        XCTAssertEqual(first.wallpapers.first?.catalog?.creator?.id, "24")

        // Search matches the title, maker, medium and type; the creator pivot uses the row's own artist id.
        do {
            let actual = try await search("aux Cailles", page: 1).wallpapers.map(\.wallpaperID)
            XCTAssertEqual(actual, ["7"])
        }
        do {
            let actual = try await search("Cassatt", page: 1).total
            XCTAssertEqual(actual, 12)
        }
        do {
            let actual = try await search("Etching", page: 1).total
            XCTAssertEqual(actual, 1)
        }
        do {
            let actual = try await search("print", page: 1).total
            XCTAssertEqual(actual, 1)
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

    func testCatalogArticUnreviewedWorkLinksOnlyToOfficialRecord() async throws {
        let corpus = try articCorpus(rows: [
            articRow(26627, title: "A Sunday on La Grande Jatte — 1884", date: "1884/86",
                     artistDisplay: "Georges Seurat\nFrench, 1859-1891", artistTitle: "Georges Seurat",
                     artistID: 27732),
            // A qualified, multiple attribution keeps its verbatim text but never gains a pivot id.
            articRow(100, title: "Etching after van Dyck",
                     artistDisplay: "Robert van Voerst (Flemish, 1597-1636/37)\nafter Anthony van Dyck (Flemish, 1599-1641)",
                     artistTitle: "Robert van Voerst", artistID: 27558)
        ])
        let adapter = ArticCatalogAdapter(corpus: corpus)
        let work = try XCTUnwrap(corpus.work(id: 26627))
        let reference = try XCTUnwrap(ArticCatalogAdapter.reference(for: work))
        let page = try XCTUnwrap(URL(string: "https://www.artic.edu/artworks/26627"))
        XCTAssertEqual(reference.sourcePageURL, page)
        XCTAssertEqual(CatalogLibrary.sourcePage(for: reference), page)
        XCTAssertNil(CatalogLibrary.licensePage(for: reference))
        XCTAssertNil(reference.licenseDescription)
        XCTAssertEqual(reference.catalog?.creator, CatalogCreator(id: "27732", name: "Georges Seurat"))
        XCTAssertEqual(reference.catalog?.browseOnly, true)
        XCTAssertEqual(reference.catalog?.dateText, "1884/86")

        // The card's lines: the record's title, its verbatim attribution with qualifiers, and its date.
        XCTAssertEqual(reference.displayTitle, "A Sunday on La Grande Jatte — 1884")
        XCTAssertTrue(reference.catalog?.credit?.contains("French, 1859-1891") ?? false)
        let qualified = try XCTUnwrap(ArticCatalogAdapter.reference(for: XCTUnwrap(corpus.work(id: 100))))
        XCTAssertTrue(qualified.catalog?.credit?.contains("after Anthony van Dyck") ?? false)
        XCTAssertNil(qualified.catalog?.creator)

        // Text-only: no URL whatsoever is a media rendition, whatever it claims to be.
        let iiif = try XCTUnwrap(URL(string: "https://www.artic.edu/iiif/2/e85b4d55-a3c0-1dd2-4b8c-05f5e2ad5eb3/full/843,/0/default.jpg"))
        XCTAssertFalse(adapter.allowsMedia(page, id: "26627", original: true))
        XCTAssertFalse(adapter.allowsMedia(page, id: "26627", original: false))
        XCTAssertFalse(adapter.allowsMedia(iiif, id: "26627", original: true))
        XCTAssertFalse(adapter.allowsMedia(iiif, id: "26627", original: false))
        XCTAssertFalse(adapter.allowsMedia(iiif, id: "100", original: true))
        XCTAssertNil(reference.galleryThumbnailURL(large: false))
        XCTAssertNil(reference.galleryThumbnailURL(large: true))
        XCTAssertNil(reference.remotePreview)
        XCTAssertFalse(CatalogLibrary.canUse(reference))
        XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly)
        XCTAssertTrue(reference.isBrowseOnly)
        XCTAssertEqual(adapter.hosts, ["www.artic.edu", "upload.wikimedia.org"])
        XCTAssertNil(adapter.expectedSHA256(for: "26627"))

        // Only the record's own exact official page opens; another id's page never does.
        XCTAssertTrue(adapter.allowsPage(page, id: "26627"))
        XCTAssertFalse(adapter.allowsPage(ArticCatalogAdapter().endpoint, id: "26627"))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: "https://www.artic.edu/artworks/100")), id: "26627"))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: "https://www.artic.edu/artworks/26627/")) , id: "26627"))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: "http://www.artic.edu/artworks/26627")), id: "26627"))
        XCTAssertFalse(adapter.allowsPage(page, id: "notanumber"))

        // Refresh hands back the pinned record under the same identity; an unknown id is not open access.
        let refreshed = try await adapter.refresh(reference, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient()))
        XCTAssertEqual(refreshed.identityKey, reference.identityKey)
        XCTAssertEqual(refreshed.catalog, reference.catalog)
        let unknown = WallpaperReference(providerIdentifier: "artic", wallpaperID: "9", sourcePageURL: reference.sourcePageURL,
                                         originalURL: reference.originalURL, previewURL: reference.previewURL,
                                         thumbnailURL: reference.thumbnailURL, width: 0, height: 0, uploader: nil,
                                         tags: [], cachedLocalPath: nil, title: "Ghost",
                                         catalog: CatalogRecord(credit: nil, browseOnly: true))
        do { _ = try await adapter.refresh(unknown, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient())); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .notOpenAccess) }
        do { _ = try await CatalogLibrary(client: CatalogFixtureClient()).checkedReference(for: reference); XCTFail("expected a refusal") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogBrowseOnly) }
    }

    /// The bundled snapshot must decode and read as the generator wrote it; a broken resource is a
    /// broken build, not an empty source.
    func testCatalogArticBundledSnapshotHasSixReviewedReproductions() async throws {
        let adapter = ArticCatalogAdapter()
        let corpus = try XCTUnwrap(adapter.corpus, "the bundled AIC snapshot must decode; regenerate Wallpier/Resources/artic-corpus.bin.zlib")
        XCTAssertEqual(corpus.header.source, "artic")
        XCTAssertEqual(corpus.header.snapshotDate, "2026-10-18")
        XCTAssertEqual(corpus.header.archiveSHA256, "632d9b8796015c577ca54120a5466a8cd916ad24ff522b2650a9ef29573f7892")
        XCTAssertEqual(corpus.header.counts.kept, 139_751)
        XCTAssertEqual(corpus.works.count, corpus.header.counts.kept)
        XCTAssertEqual(Set(corpus.works.map(\.id)).count, corpus.works.count, "rows are unique by id")
        XCTAssertTrue(corpus.works.allSatisfy { $0.id > 0 && !$0.title.isEmpty })
        let seurat = try XCTUnwrap(corpus.work(id: 27992))
        XCTAssertEqual(seurat.title, "A Sunday on La Grande Jatte — 1884")
        XCTAssertEqual(seurat.creator, CatalogCreator(id: "40810", name: "Georges Seurat"))

        // Every row that carries a pivot id also carries a maker title: the generator only ever
        // copies `artist_id` as recorded, and only when `artist_title` matches it.
        for work in corpus.works.prefix(500) where work.artistID != nil {
            XCTAssertFalse(work.artistTitle?.isEmpty ?? true)
        }

        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: CatalogTransport(hosts: [], client: CatalogFixtureClient()))
        XCTAssertEqual(page.wallpapers.count, 20)
        let illustrated = page.wallpapers.prefix(while: { !$0.isBrowseOnly })
        XCTAssertEqual(illustrated.count, 6)
        XCTAssertEqual(Set(illustrated.map(\.wallpaperID)), Set(ArticCatalogAdapter.reproductions.keys))
        XCTAssertTrue(page.wallpapers.dropFirst(6).allSatisfy { $0.useRestriction == .catalogBrowseOnly })
        XCTAssertTrue(page.wallpapers.allSatisfy { $0.provider == .artic })
        let cliff = try XCTUnwrap(illustrated.first { $0.wallpaperID == "14620" })
        XCTAssertEqual(cliff.displayTitle, "Cliff Walk at Pourville")
        XCTAssertEqual(cliff.catalog?.creator?.name, "Claude Monet")
        XCTAssertEqual(cliff.width, 2807)
        XCTAssertEqual(cliff.height, 2251)
        XCTAssertEqual(cliff.licenseDescription, "Public Domain Mark 1.0")
        XCTAssertTrue(try XCTUnwrap(cliff.catalog?.credit).contains("Wikimedia Commons"))
        XCTAssertEqual(adapter.expectedSHA256(for: cliff.wallpaperID), "f2953408154b2d8d39b4da88a4492463b3a987b21f7cf7ea00a9346b407982c7")
        XCTAssertTrue(CatalogLibrary.canUse(cliff))
        XCTAssertFalse(adapter.allowsMedia(cliff.thumbnailURL, id: cliff.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(cliff.originalURL, id: "16571", original: true))
        XCTAssertFalse(adapter.allowsMedia(cliff.originalURL, id: "014620", original: true))
        let changed = try XCTUnwrap(URL(string: cliff.originalURL.absoluteString + "?different=1"))
        XCTAssertFalse(adapter.allowsMedia(changed, id: cliff.wallpaperID, original: true))
        let wrongAccession = try articCorpus(rows: [articRow(14620, title: cliff.displayTitle, referenceNumber: "other")])
        XCTAssertTrue(try XCTUnwrap(ArticCatalogAdapter.reference(for: XCTUnwrap(wrongAccession.work(id: 14620)))).isBrowseOnly)
        XCTAssertTrue(page.wallpapers.allSatisfy { $0.sourcePageURL.absoluteString.hasPrefix("https://www.artic.edu/artworks/") })
        XCTAssertEqual(cliff.galleryThumbnailURL(large: true), cliff.thumbnailURL)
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

// MARK: Rijksmuseum fixtures

private let rijksCreatorA = "https://id.rijksmuseum.nl/2103429"
private let rijksCreatorB = "https://id.rijksmuseum.nl/2100001"

private func rijksRecord(_ number: String, micrio: String? = nil, creator: String = rijksCreatorA,
                         edit: ((inout [String: Any]) -> Void)? = nil) -> [String: Any] {
    let service = "https://iiif.micr.io/\(micrio ?? "M\(number)")"
    let web: [String: Any] = ["id": service + "/full/max/0/default.jpg", "http://rdfs.org/sioc/services#has_service": ["id": service]]
    let label = "http://www.w3.org/2004/02/skos/core#prefLabel"
    var record: [String: Any] = [
        "id": "https://id.rijksmuseum.nl/\(number)#aggregation",
        "aggregatedCHO": ["id": "https://id.rijksmuseum.nl/\(number)", "title": ["nl": "Titel \(number)"],
                          "creator": [["id": creator, label: [["@language": "nl", "@value": "Maker \(creator.suffix(4))"]]]]],
        "edmRights": RijksCatalogAdapter.pdm,
        "dataProvider": ["id": RijksCatalogAdapter.institution, label: [["@language": "en", "@value": "Rijksmuseum Amsterdam"]]],
        "isShownAt": ["id": "https://www.rijksmuseum.nl/nl/collectie/object/SK-A-\(number)--abc123"],
        "isShownBy": web, "object": web
    ]
    edit?(&record)
    return record
}

private func rijksDecode(_ record: [String: Any]) throws -> RijksCatalogAdapter.Record {
    try JSONDecoder().decode(RijksCatalogAdapter.Record.self, from: JSONSerialization.data(withJSONObject: record))
}

private func rijksJPEG(_ width: Int, _ height: Int, type: String = "public.jpeg") throws -> Data {
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    let data = NSMutableData()
    let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return data as Data
}

private final class CatalogRouteClient: NetworkClient, @unchecked Sendable {
    typealias Reply = (status: Int, body: Data, mime: String)
    private let handler: (URL) -> Reply
    private let lock = NSLock()
    private var urls: [URL] = []
    private var active = 0
    private var highWater = 0
    var delay: UInt64 = 0
    var beforeReply: ((URL) async throws -> Void)?

    init(_ handler: @escaping (URL) -> Reply) { self.handler = handler }

    var requests: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
    var peak: Int { lock.lock(); defer { lock.unlock() }; return highWater }
    private func enter(_ url: URL) { lock.lock(); urls.append(url); active += 1; highWater = max(highWater, active); lock.unlock() }
    private func leave() { lock.lock(); active -= 1; lock.unlock() }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        enter(url)
        defer { leave() }
        try await beforeReply?(url)
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        let reply = handler(url)
        return (reply.body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                                          headerFields: ["Content-Type": reply.mime])))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}

extension WallpierTests {
    private static func rijksJSON(_ object: Any) -> CatalogRouteClient.Reply {
        (200, (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), "application/json")
    }

    /// A fake of the Rijksmuseum API: 30 numbers per search page (tokens tok1, tok2, …), 300 in total.
    private func rijksServer(hostileNext: Bool = false, cc0: Set<String> = [], qualified: Set<String> = [],
                             collaborations: Set<String> = []) -> CatalogRouteClient {
        CatalogRouteClient { url in
            if url.host == "data.rijksmuseum.nl", url.path == "/search/collection" {
                var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                let token = components.queryItems?.first { $0.name == "pageToken" }?.value
                let index = token == nil ? 0 : (token == "tok1" ? 1 : 2)
                components.queryItems = components.queryItems?.filter { $0.name != "pageToken" }
                components.queryItems?.append(URLQueryItem(name: "pageToken", value: "tok\(index + 1)"))
                if hostileNext { components.host = "evil.example" }
                let base = components.queryItems?.contains { $0.name == "title" } == true ? 201000001 : 200000001
                let items = (0..<30).map { ["id": "https://id.rijksmuseum.nl/\(base + index * 30 + $0)", "type": "HumanMadeObject"] }
                return Self.rijksJSON(["orderedItems": items, "partOf": ["totalItems": 300], "next": ["id": components.url!.absoluteString]])
            }
            if url.host == "data.rijksmuseum.nl", let number = Int(url.lastPathComponent) {
                let text = String(number)
                let actor = number % 2 == 0 ? rijksCreatorB : rijksCreatorA
                let collaborator = actor == rijksCreatorA ? rijksCreatorB : rijksCreatorA
                if url.query == "_profile=la-framed" {
                    var part: [String: Any] = ["carried_out_by": [["id": actor]]]
                    if collaborations.contains(text) { part["part"] = [["carried_out_by": [["id": collaborator]]]] }
                    if qualified.contains(text) { part = ["assigned_by": [["assigned": [["id": actor]]]]] }
                    let name = "Maker \(actor.suffix(4))" + (qualified.contains(text) ? " (possibly)" : "")
                    return Self.rijksJSON(["id": "https://id.rijksmuseum.nl/\(text)", "produced_by": [
                        "part": [part], "referred_to_by": [["content": name, "language": [["id": "http://vocab.getty.edu/aat/300388277"]]]]
                    ]])
                }
                return Self.rijksJSON(rijksRecord(text, creator: actor) { record in
                    if collaborations.contains(text), var work = record["aggregatedCHO"] as? [String: Any],
                       var makers = work["creator"] as? [[String: Any]] {
                        makers.append(["id": collaborator, "http://www.w3.org/2004/02/skos/core#prefLabel": ["en": "Co-maker"]])
                        work["creator"] = makers
                        record["aggregatedCHO"] = work
                    }
                    if cc0.contains(text) { record["edmRights"] = "http://creativecommons.org/publicdomain/zero/1.0/" }
                })
            }
            return (404, Data(), "text/plain")
        }
    }

    func testCatalogRijksAcceptsOnlyExactPublicDomainRecord() throws {
        let number = "200100001"
        let accepted = try XCTUnwrap(RijksCatalogAdapter.reference(from: rijksDecode(rijksRecord(number)), number: number))
        XCTAssertEqual(accepted.identityKey, "rijksmuseum:\(number)")
        XCTAssertEqual(accepted.originalURL.absoluteString, "https://iiif.micr.io/M\(number)/full/max/0/default.jpg")
        XCTAssertEqual(accepted.license, "pdm")
        XCTAssertEqual(accepted.licenseURL?.absoluteString, "https://creativecommons.org/publicdomain/mark/1.0/")
        XCTAssertEqual(accepted.title, "Titel \(number)", "Dutch is the fallback title")
        XCTAssertEqual(accepted.catalog?.creator?.id, rijksCreatorA)
        XCTAssertEqual(accepted.publishedImageStatus, "Published Image")
        func rejected(_ name: String, _ edit: @escaping (inout [String: Any]) -> Void) throws {
            XCTAssertNil(RijksCatalogAdapter.reference(from: try rijksDecode(rijksRecord(number, edit: edit)), number: number), name)
        }
        try rejected("CC0") { $0["edmRights"] = "http://creativecommons.org/publicdomain/zero/1.0/" }
        try rejected("https rights") { $0["edmRights"] = "https://creativecommons.org/publicdomain/mark/1.0/" }
        try rejected("other aggregation") { $0["id"] = "https://id.rijksmuseum.nl/200100002#aggregation" }
        try rejected("other work") {
            var work = $0["aggregatedCHO"] as! [String: Any]; work["id"] = "https://id.rijksmuseum.nl/200100002"; $0["aggregatedCHO"] = work
        }
        try rejected("other institution") { $0["dataProvider"] = ["id": "https://id.rijksmuseum.nl/1"] }
        try rejected("shown-by differs from object") {
            var shown = $0["isShownBy"] as! [String: Any]; shown["id"] = "https://iiif.micr.io/M\(number)/full/!1280,1280/0/default.jpg"
            $0["isShownBy"] = shown
        }
        try rejected("service mismatch") {
            var shown = $0["isShownBy"] as! [String: Any]
            shown["http://rdfs.org/sioc/services#has_service"] = ["id": "https://iiif.micr.io/Other"]
            $0["isShownBy"] = shown
        }
        try rejected("foreign host") {
            let web: [String: Any] = ["id": "https://cdn.example/Mx/full/max/0/default.jpg",
                                      "http://rdfs.org/sioc/services#has_service": ["id": "https://cdn.example/Mx"]]
            $0["isShownBy"] = web; $0["object"] = web
        }
        try rejected("source page with query") { $0["isShownAt"] = ["id": "https://www.rijksmuseum.nl/nl/collectie/object/SK-A-1?x=1"] }
        try rejected("source page elsewhere") { $0["isShownAt"] = ["id": "https://id.rijksmuseum.nl/\(number)"] }
        // No creator URI in the museum's own namespace means no creator, never an invented one.
        let anonymous = try rijksDecode(rijksRecord(number, creator: "http://example.org/x"))
        XCTAssertNil(RijksCatalogAdapter.reference(from: anonymous, number: number)?.catalog?.creator)
    }

    func testCatalogRijksRoutesAreExact() throws {
        let adapter = RijksCatalogAdapter()
        XCTAssertEqual(adapter.hosts, ["data.rijksmuseum.nl", "iiif.micr.io"])
        func media(_ text: String, original: Bool) -> Bool { adapter.allowsMedia(URL(string: text)!, id: "1", original: original) }
        XCTAssertTrue(media("https://iiif.micr.io/hodeb/full/max/0/default.jpg", original: true))
        XCTAssertFalse(media("https://iiif.micr.io/hodeb/full/!1280,1280/0/default.jpg", original: true))
        for size in ["!640,640", "!1280,1280"] { XCTAssertTrue(media("https://iiif.micr.io/hodeb/full/\(size)/0/default.jpg", original: false)) }
        XCTAssertFalse(media("https://iiif.micr.io/hodeb/full/max/0/default.jpg", original: false), "full/max is never a preview")
        XCTAssertFalse(media("https://iiif.micr.io/hodeb/full/full/0/default.jpg", original: true))
        XCTAssertFalse(media("https://iiif.micr.io/hodeb/full/max/0/default.jpg?x=1", original: true))
        XCTAssertFalse(media("https://iiif.micr.io/a/b/full/max/0/default.jpg", original: true))
        XCTAssertFalse(media("https://iiif.micr.io/hodeb/info.json", original: true))
        XCTAssertFalse(media("https://other.micr.io/hodeb/full/max/0/default.jpg", original: true))
        XCTAssertFalse(media("http://iiif.micr.io/hodeb/full/max/0/default.jpg", original: true))
        for page in ["https://www.rijksmuseum.nl/nl/collectie/object/SK-C-5--3137deb4",
                     "https://www.rijksmuseum.nl/en/collection/object/The-Night-Watch--3137deb4"] {
            XCTAssertTrue(adapter.allowsPage(URL(string: page)!, id: "200107928"))
        }
        for page in ["https://www.rijksmuseum.nl/nl/collection/object/x", "https://www.rijksmuseum.nl/nl/collectie/object/x?y=1",
                     "https://id.rijksmuseum.nl/200107928", "https://www.rijksmuseum.nl/nl/collectie/object/a/b"] {
            XCTAssertFalse(adapter.allowsPage(URL(string: page)!, id: "200107928"), page)
        }
        XCTAssertFalse(adapter.allowsPage(URL(string: "https://www.rijksmuseum.nl/nl/collectie/object/x")!, id: "../1"))
    }

    func testCatalogRijksCursorsAreRebuiltAndHostileLinksRejected() async throws {
        let parameters = [("title", "land scape"), ("imageAvailable", "true")]
        let base = "https://data.rijksmuseum.nl/search/collection?title=land%20scape&imageAvailable=true"
        XCTAssertEqual(RijksCatalogAdapter.validatedToken(base + "&pageToken=abc.D_e~-1", parameters: parameters, current: nil), "abc.D_e~-1")
        XCTAssertEqual(RijksCatalogAdapter.validatedToken("https://data.rijksmuseum.nl/search/collection?imageAvailable=true&title=land+scape&pageToken=t",
                                                          parameters: parameters, current: nil), "t")
        for hostile in [base, base + "&pageToken=a&pageToken=b", base + "&pageToken=a%20b", base + "&pageToken=" + String(repeating: "a", count: 513),
                        base + "&pageToken=same", base + "&extra=1&pageToken=t",
                        "https://evil.example/search/collection?title=land%20scape&imageAvailable=true&pageToken=t",
                        "http://data.rijksmuseum.nl/search/collection?title=land%20scape&imageAvailable=true&pageToken=t",
                        "https://data.rijksmuseum.nl/other?title=land%20scape&imageAvailable=true&pageToken=t",
                        "https://data.rijksmuseum.nl/search/collection?title=other&imageAvailable=true&pageToken=t",
                        "https://data.rijksmuseum.nl:8443/search/collection?title=land%20scape&imageAvailable=true&pageToken=t"] {
            XCTAssertNil(RijksCatalogAdapter.validatedToken(hostile, parameters: parameters, current: "same"), hostile)
        }

        let hostileClient = rijksServer(hostileNext: true)
        do { _ = try await CatalogLibrary(client: hostileClient).search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 1); XCTFail("hostile next") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        XCTAssertFalse(hostileClient.requests.contains { $0.host == "evil.example" })
    }

    @MainActor func testCatalogRijksPagesSliceCacheAndBoundConcurrency() async throws {
        let client = rijksServer()
        client.delay = 5_000_000
        let library = CatalogLibrary(client: client)
        var prefixes: [[WallpaperReference]] = []
        let first = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 1) { prefix, total in
            if let previous = prefixes.last { XCTAssertTrue(prefix.starts(with: previous)) }
            XCTAssertEqual(total, 300)
            prefixes.append(prefix)
        }
        XCTAssertEqual(first.wallpapers.count, 24)
        XCTAssertLessThan(try XCTUnwrap(prefixes.first).count, first.wallpapers.count)
        XCTAssertEqual(prefixes.last, first.wallpapers)
        XCTAssertEqual(first.total, 300)
        XCTAssertTrue(first.hasMorePages)
        XCTAssertEqual(first.wallpapers.map(\.wallpaperID), (1...24).map { String(200000000 + $0) }, "provider order is kept")
        XCTAssertEqual(client.requests.first?.absoluteString, "https://data.rijksmuseum.nl/search/collection?imageAvailable=true")
        XCTAssertLessThanOrEqual(client.peak, RijksCatalogAdapter.concurrentRecords)
        XCTAssertGreaterThan(client.peak, 1)
        XCTAssertFalse(client.requests.contains { $0.host == "iiif.micr.io" }, "search never touches images or info.json")

        // Page 2 spans two search pages; the second is requested with the token the first returned, rebuilt by us.
        let second = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 2)
        XCTAssertEqual(second.wallpapers.map(\.wallpaperID), (25...48).map { String(200000000 + $0) })
        XCTAssertTrue(client.requests.contains { $0.absoluteString == "https://data.rijksmuseum.nl/search/collection?imageAvailable=true&pageToken=tok1" })
        let before = client.requests.count
        let again = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 1)
        XCTAssertEqual(again.wallpapers, first.wallpapers)
        XCTAssertEqual(client.requests.count, before, "a page already read is served without refetching any body")

        // A deep jump with no token known for it fails instead of walking earlier pages.
        do { _ = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 8); XCTFail("deep jump") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        // Another library, and another query, share no cursor state.
        do { _ = try await CatalogLibrary(client: client).search(.rijksmuseum, query: CatalogSearchOptions(query: "x"), page: 8); XCTFail("no token") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        let titled = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: " land scape "), page: 1)
        XCTAssertEqual(titled.wallpapers.count, 24)
        XCTAssertTrue(client.requests.contains { $0.absoluteString == "https://data.rijksmuseum.nl/search/collection?title=land%20scape&imageAvailable=true" })

        let task = Task { try await CatalogLibrary(client: client).search(.rijksmuseum, query: CatalogSearchOptions(query: "y"), page: 1) }
        task.cancel()
        do { _ = try await task.value; XCTFail("cancelled") } catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor func testCatalogPepperProgressPreservesVerifiedOrderAndSharesCache() async throws {
        let root = "https://www.peppercarrot.com"
        let directory = "/0_sources/0ther/wallpapers"
        let ids = ["2023-03-30_Concept-art-for-a-fictive-video-game-Save-Point", "2023-01-09_The-after-rain-smell",
                   "2022-12-18_Point-of-View", "2022-12-06_Rain-City", "2022-06-30_Asleep", "2022-02-21_The-market"]
            .map { $0 + "_by-David-Revoy" }
        let client = CatalogRouteClient { url in
            let html: String
            if url.path.hasSuffix("/low-res") || url.path.hasSuffix("/hi-res") {
                html = "Index of \(url.path)\n" + ids.map { "<a href=\"\($0).jpg\">File</a>" }.joined()
            } else {
                let id = String(url.deletingPathExtension().lastPathComponent.dropFirst("wallpapers-src__".count))
                guard ids.contains(id) else { return (404, Data(), "text/plain") }
                let license = id == ids.first ? "CC BY-NC" : "CC-BY 4.0"
                html = """
                <a href="\(root)\(directory)/hi-res/\(id).jpg">Full</a><img src="\(root)\(directory)/low-res/\(id).jpg">
                Attribution to <strong>David Revoy</strong>
                <div class="ViewFooterInfo"><a href="\(root)/en/viewer/wallpapers__\(id).html">Work \(id)</a>by David Revoy − <a href="https://creativecommons.org/licenses/by/4.0/deed.en">\(license)</a></div>
                Original size: 1920x1080px
                """
            }
            return (200, Data(html.utf8), "text/html")
        }
        client.delay = 10_000_000
        let library = CatalogLibrary(client: client)
        async let filtered = library.search(.pepper, query: CatalogSearchOptions(query: "Asleep"), page: 1)
        var prefixes: [[WallpaperReference]] = []
        let all = try await library.search(.pepper, query: CatalogSearchOptions(query: ""), page: 1) { prefix, total in
            if let previous = prefixes.last { XCTAssertTrue(prefix.starts(with: previous)) }
            XCTAssertNil(total)
            XCTAssertTrue(prefix.allSatisfy { $0.catalog?.credit == "David Revoy" && $0.license == "CC BY" })
            XCTAssertTrue(prefix.allSatisfy { $0.remotePreview?.fidelity == .croppedThumbnail },
                          "Publisher previews cannot proof the original's crop")
            prefixes.append(prefix)
        }
        XCTAssertEqual(try XCTUnwrap(prefixes.first).map(\.wallpaperID), Array(ids[1..<4]))
        XCTAssertEqual(prefixes.last, all.wallpapers)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), Array(ids.dropFirst()))
        let match = try await filtered
        XCTAssertEqual(match.wallpapers.map(\.wallpaperID), [ids[4]])
        XCTAssertEqual(client.requests.count, ids.count + 2)
        XCTAssertLessThanOrEqual(client.peak, 4)

        let warm = try await library.search(.pepper, query: CatalogSearchOptions(query: ""), page: 1) { _, _ in
            XCTFail("A complete cached catalogue should arrive as a single final page")
        }
        XCTAssertEqual(warm.wallpapers, all.wallpapers)
        XCTAssertEqual(client.requests.count, ids.count + 2)
    }

    func testCatalogPepperAdmitsOnlyTheTwoAddedWorksWithPublisherDimensions() async throws {
        let root = "https://www.peppercarrot.com"
        let directory = "/0_sources/0ther/wallpapers"
        let size = ["2021-12-15_Episode-36-The-temple-of-Ah": "4200x2625", "2019-07-20_Episode-30-page-1": "2560x1600"]
        let strangers = ["2021-12-15_Episode-36-The-temple-of-Ah-dark", "2019-07-20_Episode-30-page-2", "2016-12-04_User-manual"]
        let listed = (Array(size.keys) + strangers).map { $0 + "_by-David-Revoy" }
        let client = CatalogRouteClient { url in
            if url.path.hasSuffix("/low-res") || url.path.hasSuffix("/hi-res") {
                return (200, Data(("Index of \(url.path)\n" + listed.map { "<a href=\"\($0).jpg\">File</a>" }.joined()).utf8), "text/html")
            }
            let id = String(url.deletingPathExtension().lastPathComponent.dropFirst("wallpapers-src__".count))
            guard listed.contains(id) else { return (404, Data(), "text/plain") }
            let dimensions = size[String(id.dropLast("_by-David-Revoy".count))] ?? "1920x1080"
            let html = """
            <a href="\(root)\(directory)/hi-res/\(id).jpg">Full</a><img src="\(root)\(directory)/low-res/\(id).jpg">
            Attribution to <strong>David Revoy</strong>
            <div class="ViewFooterInfo"><a href="\(root)/en/viewer/wallpapers__\(id).html">Work \(id)</a>by David Revoy − <a href="https://creativecommons.org/licenses/by/4.0/deed.en">CC-BY 4.0</a></div>
            Original size: \(dimensions)px
            """
            return (200, Data(html.utf8), "text/html")
        }
        let library = CatalogLibrary(client: client)
        let page = try await library.search(.pepper, query: CatalogSearchOptions(query: ""), page: 1)
        XCTAssertEqual(page.wallpapers.map(\.wallpaperID),
                       ["2021-12-15_Episode-36-The-temple-of-Ah_by-David-Revoy", "2019-07-20_Episode-30-page-1_by-David-Revoy"])
        XCTAssertEqual(page.wallpapers.map { [$0.width, $0.height] }, [[4200, 2625], [2560, 1600]])
        for item in page.wallpapers {
            XCTAssertEqual(item.originalURL.absoluteString, "\(root)\(directory)/hi-res/\(item.wallpaperID).jpg")
            XCTAssertEqual(item.previewURL.absoluteString, "\(root)\(directory)/low-res/\(item.wallpaperID).jpg")
            XCTAssertEqual(item.catalog?.credit, "David Revoy")
            XCTAssertEqual(item.license, "CC BY")
            XCTAssertEqual(item.remotePreview?.fidelity, .croppedThumbnail, "the 1620x1080 previews cannot prove the original's crop")
        }
        XCTAssertFalse(client.requests.contains { url in strangers.contains { url.absoluteString.contains($0) } },
                       "unreviewed neighbours are never fetched")
    }

    func testCatalogRijksPivotFiltersByExactCreatorURIAndSkipsUnqualifiedImages() async throws {
        let client = rijksServer(cc0: ["200000003"], qualified: ["200000005"])
        let library = CatalogLibrary(client: client)
        let plain = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: ""), page: 1)
        XCTAssertEqual(plain.hiddenCount, 1)
        XCTAssertFalse(plain.wallpapers.map(\.wallpaperID).contains("200000003"), "CC0 is not accepted")
        let qualified = try XCTUnwrap(plain.wallpapers.first { $0.wallpaperID == "200000005" })
        XCTAssertNil(qualified.catalog?.creator)
        XCTAssertTrue(qualified.catalog?.credit?.contains("(possibly)") == true)

        let creator = try XCTUnwrap(plain.wallpapers.first?.catalog?.creator)
        XCTAssertEqual(creator.id, rijksCreatorA)
        // The fake ignores the provider's name filter, as a name collision would: only the exact URI survives.
        let pivot = try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: "", creator: creator), page: 1)
        XCTAssertFalse(pivot.wallpapers.isEmpty)
        XCTAssertTrue(pivot.wallpapers.allSatisfy { $0.catalog?.creator?.id == rijksCreatorA && Int($0.wallpaperID)! % 2 == 1 })
        XCTAssertFalse(pivot.wallpapers.contains { $0.wallpaperID == "200000005" })
        XCTAssertGreaterThan(pivot.hiddenCount, 0)
        XCTAssertTrue(client.requests.contains { $0.query == "creator=Maker%203429&imageAvailable=true" })
        XCTAssertFalse(client.requests.contains { $0.host == "iiif.micr.io" })
    }

    func testCatalogRijksMakerTextKeepsDistinctCreditsAndScopeSpecificPages() async throws {
        let client = rijksServer(cc0: ["200000003"], qualified: ["200000005"], collaborations: ["200000002"])
        let library = CatalogLibrary(client: client)
        let title = CatalogSearchOptions(query: "Maker")
        let maker = CatalogSearchOptions(query: "Maker", rijksScope: .maker)
        XCTAssertNotEqual(title, maker)

        let titles = try await library.search(.rijksmuseum, query: title, page: 1)
        let before = client.requests.count
        let makers = try await library.search(.rijksmuseum, query: maker, page: 1)
        XCTAssertEqual(client.requests.count - before, 48, "one list, 24 EDM records and 23 rights-qualified Linked Art records")
        XCTAssertLessThanOrEqual(client.peak, 4)
        XCTAssertTrue(Set(titles.wallpapers.map(\.wallpaperID)).isDisjoint(with: makers.wallpapers.map(\.wallpaperID)))
        XCTAssertEqual(makers.wallpapers.count, 23)
        XCTAssertEqual(Set(makers.wallpapers.compactMap { $0.catalog?.creator?.id }), [rijksCreatorA, rijksCreatorB])
        let qualified = try XCTUnwrap(makers.wallpapers.first { $0.wallpaperID == "200000005" })
        XCTAssertNil(qualified.catalog?.creator)
        XCTAssertNil(qualified.uploader)
        XCTAssertTrue(qualified.catalog?.credit?.contains("(possibly)") == true)

        let second = try await library.search(.rijksmuseum, query: maker, page: 2)
        XCTAssertEqual(second.wallpapers.map(\.wallpaperID), (25...48).map { String(200000000 + $0) })
        XCTAssertEqual(client.requests.filter { $0.path == "/search/collection" }.compactMap(\.query), [
            "title=Maker&imageAvailable=true", "creator=Maker&imageAvailable=true",
            "creator=Maker&imageAvailable=true&pageToken=tok1"
        ])
        // A same-name pivot may reuse this candidate list, but filters by the verified actor on each work.
        let pivot = CatalogSearchOptions(query: "", creator: CatalogCreator(id: rijksCreatorA, name: "Maker"))
        let warmCount = client.requests.count
        let exact = try await library.search(.rijksmuseum, query: pivot, page: 1)
        XCTAssertEqual(client.requests.count, warmCount)
        XCTAssertTrue(exact.wallpapers.contains { $0.wallpaperID == "200000002" }, "nested co-maker is credited in both records")
        XCTAssertFalse(exact.wallpapers.contains { $0.wallpaperID == "200000004" || $0.wallpaperID == "200000005" })
        XCTAssertFalse(client.requests.contains { $0.host == "iiif.micr.io" })
    }

    func testCatalogRijksMakerSearchDistinguishesEmptyAndUnavailableRecords() async throws {
        let client = CatalogRouteClient { url in
            if url.path == "/search/collection" {
                switch url.query {
                case "creator=Empty&imageAvailable=true":
                    return Self.rijksJSON(["orderedItems": [], "partOf": ["totalItems": 0]])
                case "creator=Unread&imageAvailable=true":
                    return Self.rijksJSON(["orderedItems": [["id": "https://id.rijksmuseum.nl/200000001", "type": "HumanMadeObject"]],
                                           "partOf": ["totalItems": 1]])
                default: break
                }
            }
            return (503, Data(), "text/plain")
        }
        let library = CatalogLibrary(client: client)
        func search(_ text: String) async throws -> RemoteSearchPage {
            try await library.search(.rijksmuseum, query: CatalogSearchOptions(query: text, rijksScope: .maker), page: 1)
        }
        let empty = try await search("Empty")
        XCTAssertEqual(empty.total, 0)
        XCTAssertTrue(empty.wallpapers.isEmpty)
        XCTAssertNil(empty.hiddenSummary)
        let unread = try await search("Unread")
        XCTAssertEqual(unread.total, 1)
        XCTAssertEqual(unread.hiddenCount, 1)
        XCTAssertTrue(unread.hiddenSummary?.contains("Couldn’t read 1 Rijksmuseum work record") == true)
        _ = try await search("Unread")
        XCTAssertEqual(client.requests.filter { $0.query == "_profile=edm-framed" }.count, 2)
        do {
            _ = try await search("Unavailable")
            XCTFail("A failed search list must remain retryable.")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .httpStatus(503))
        }
        XCTAssertFalse(client.requests.contains { $0.query?.hasPrefix("title=") == true })
    }

    @MainActor
    func testCatalogRijksScopeControlDiscardsLateTitleResults() async throws {
        let client = rijksServer()
        let titleStarted = expectation(description: "Title request started")
        var releaseTitle: AsyncStream<Void>.Continuation!
        let release = AsyncStream<Void> { releaseTitle = $0 }
        let titleRelease = Task { for await _ in release { break } }
        defer { releaseTitle.finish() }
        client.beforeReply = { url in
            if url.query == "title=Maker&imageAvailable=true" {
                titleStarted.fulfill()
                await titleRelease.value
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "WallpierTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (controller, window) = makeCaptureController(root: root, size: NSSize(width: 900, height: 600),
                                                        appearance: .aqua, catalogLibrary: CatalogLibrary(client: client),
                                                        thumbnails: RecordingThumbnails(memoryOnly: true),
                                                        defaults: defaults) { state in
            state.catalogQueries[RemoteProviderID.rijksmuseum.rawValue] = "Maker"
        }
        defer { controller.searchTask?.cancel(); window.close() }
        let scopes = controller.rijksScopeControl
        XCTAssertTrue(scopes.isHidden)
        controller.showDiscover(provider: .rijksmuseum)
        let old = try XCTUnwrap(controller.searchTask)
        await fulfillment(of: [titleStarted], timeout: 5)
        XCTAssertFalse(scopes.isHidden)
        XCTAssertEqual(scopes.label(forSegment: scopes.selectedSegment), "Title")
        XCTAssertEqual(scopes.accessibilityLabel(), "Rijksmuseum search scope")
        scopes.selectedSegment = try XCTUnwrap(RijksSearchScope.allCases.firstIndex(of: .maker))
        XCTAssertTrue(scopes.sendAction(scopes.action, to: scopes.target))
        await controller.searchTask?.value
        releaseTitle.finish()
        await old.value
        XCTAssertEqual(controller.remoteResults.map(\.wallpaperID), (1...24).map { String(200000000 + $0) })
        XCTAssertTrue(window.subtitle.contains("Maker “Maker”"))
        XCTAssertEqual(controller.state.rijksSearchScope, .maker)
        XCTAssertEqual(controller.searchField.placeholderString, "Search Rijksmuseum makers")
        XCTAssertEqual(WallpaperStateStore(stateURL: root.appendingPathComponent("state.json")).load().rijksSearchScope, .maker)
        controller.showDiscover(provider: .wallhaven)
        XCTAssertTrue(scopes.isHidden)
        controller.showDiscover(provider: .rijksmuseum)
        XCTAssertEqual(scopes.label(forSegment: scopes.selectedSegment), "Maker")
        XCTAssertEqual(controller.searchField.stringValue, "Maker")
    }

    func testCatalogRijksRefreshRejectsChangedImageAndLabelsTheRendition() async throws {
        let number = "200100001"
        let info = Self.rijksJSON(["id": "https://iiif.micr.io/M\(number)", "width": 40, "height": 30])
        var record = rijksRecord(number)
        func library(image: Data = Data(), mime: String = "image/jpeg", info: CatalogRouteClient.Reply, record: [String: Any]) -> CatalogLibrary {
            CatalogLibrary(client: CatalogRouteClient { url in
                if url.host == "data.rijksmuseum.nl" { return Self.rijksJSON(record) }
                if url.path.hasSuffix("/info.json") { return info }
                if url.path == "/M\(number)/full/max/0/default.jpg" { return (200, image, mime) }
                return (404, Data(), "text/plain")
            })
        }
        let stored = try XCTUnwrap(RijksCatalogAdapter.reference(from: rijksDecode(record), number: number))
        XCTAssertEqual(CatalogLibrary.sourcePage(for: stored), stored.sourcePageURL)
        XCTAssertNotNil(stored.galleryThumbnailURL(large: true)); XCTAssertNotNil(stored.galleryThumbnailURL(large: false))

        func status(_ width: Int, _ height: Int, mime: String = "image/jpeg", type: String = "public.jpeg") async throws -> String? {
            let lib = library(image: try rijksJPEG(width, height, type: type), mime: mime, info: info, record: record)
            let checked = try await lib.checkedReference(for: stored)
            XCTAssertEqual([checked.width, checked.height, checked.catalog?.nativeWidth, checked.catalog?.nativeHeight], [0, 0, 40, 30])
            let downloaded = try await lib.downloadOriginal(for: checked)
            try? FileManager.default.removeItem(at: downloaded.file)
            return downloaded.reference.publishedImageStatus
        }
        let full = try await status(40, 30)
        XCTAssertEqual(full, "Published Image (full size)")
        let smaller = try await status(20, 15)
        XCTAssertEqual(smaller, "Published Image — 20×15 of native 40×30 (source-limited)")
        for (width, height, mime, type) in [(20, 20, "image/jpeg", "public.jpeg"), (41, 31, "image/jpeg", "public.jpeg"),
                                            (40, 30, "application/octet-stream", "public.jpeg"), (40, 30, "image/png", "public.png")] {
            do { _ = try await status(width, height, mime: mime, type: type); XCTFail("\(width)x\(height) \(mime)") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .mediaRejected, "\(width)x\(height) \(mime)") }
        }

        // A different image, changed rights, or an info.json for another image are refused; nothing is swapped in.
        record = rijksRecord(number, micrio: "Changed")
        do { _ = try await library(info: info, record: record).checkedReference(for: stored); XCTFail("changed image") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        record = rijksRecord(number) { $0["edmRights"] = "http://creativecommons.org/publicdomain/zero/1.0/" }
        do { _ = try await library(info: info, record: record).checkedReference(for: stored); XCTFail("rights") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        record = rijksRecord(number)
        do {
            _ = try await library(info: Self.rijksJSON(["id": "https://iiif.micr.io/Other", "width": 40, "height": 30]), record: record)
                .checkedReference(for: stored)
            XCTFail("info id")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
    }

    func testCatalogRijksStateCompatibility() throws {
        let work = try XCTUnwrap(RijksCatalogAdapter.reference(from: rijksDecode(rijksRecord("200100001")), number: "200100001"))
        let decoded = try JSONDecoder().decode(WallpaperReference.self, from: JSONEncoder().encode(work))
        XCTAssertEqual(decoded, work)
        let legacyJSON = #"{"catalogQueries":{"rijksmuseum":"Rembrandt"}}"#
        let legacy = try JSONDecoder().decode(WallpaperState.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacy.rijksSearchScope, .title)
        XCTAssertEqual(legacy.catalogQueries["rijksmuseum"], "Rembrandt")
        let futureJSON = #"{"rijksSearchScope":"unknown","catalogQueries":{"rijksmuseum":"Vermeer"}}"#
        let future = try JSONDecoder().decode(WallpaperState.self, from: Data(futureJSON.utf8))
        XCTAssertEqual(future.rijksSearchScope, .title)
        XCTAssertEqual(future.catalogQueries["rijksmuseum"], "Vermeer")
        // A saved record from any earlier build has no native size.
        let old = try JSONDecoder().decode(CatalogRecord.self, from: Data(#"{"browseOnly":false}"#.utf8))
        XCTAssertNil(old.nativeWidth)
        XCTAssertTrue(old.acceptsDecoded(width: 5, height: 5))
        XCTAssertEqual(RemoteProviderID(rawValue: "rijksmuseum")?.displayName, "Rijksmuseum")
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
