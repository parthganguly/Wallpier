import Foundation
import ImageIO
import XCTest
@testable import Wallpier

extension WallpierTests {
    private static let blenderMedia = "https://download.blender.org/demo-files/archives/textures/backgrounds/"
    private static let blenderPages = "https://download.blender.org/archive/textures/backgrounds/"
    private static let spaceport = "backgrounds_tos_spaceport"
    private static let controlCenter = "backgrounds_tos_behind_control_center"
    private static let blenderSettable = [
        "backgrounds_tos_spaceport", "backgrounds_tos_behind_control_center", "backgrounds_cosmos_jungle_wakingup",
        "backgrounds_bbb_intro_render_hills", "backgrounds_bbb_hills_02", "backgrounds_bbb_hills"
    ]

    private static func blenderReference(_ id: String) throws -> WallpaperReference {
        try XCTUnwrap(BlenderArchiveCatalogAdapter.reference(for: id), id)
    }

    /// A valid grayscale PNG of exactly the pinned pixel size, padded after its end marker to the pinned byte count,
    /// so only the digest can tell it from the reviewed file.
    private static func blenderLookalike(for id: String) throws -> Data {
        let pinned = try XCTUnwrap(BlenderArchiveCatalogAdapter.verified[id])
        let context = try XCTUnwrap(CGContext(data: nil, width: pinned.width, height: pinned.height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let png = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var data = png as Data
        XCTAssertLessThan(Int64(data.count), pinned.bytes)
        data.append(Data(count: Int(pinned.bytes) - data.count))
        return data
    }

    func testBlenderArchivePinsTheDatedCompleteCategoryWithPublisherCreditOnly() throws {
        let records = BlenderArchiveCatalogAdapter.records
        XCTAssertEqual(records.count, 23)
        XCTAssertEqual(Set(records).count, 23)
        XCTAssertEqual(records[3], Self.spaceport, "the publisher's listing order is kept")
        XCTAssertEqual(BlenderArchiveCatalogAdapter.snapshotDate, "2026-12-03")
        for id in records {
            let reference = try Self.blenderReference(id)
            XCTAssertEqual(reference.sourcePageURL.absoluteString, Self.blenderPages + id + "/")
            XCTAssertEqual(reference.licenseDescription, "CC0 1.0")
            XCTAssertEqual(reference.licenseURL?.absoluteString, "https://creativecommons.org/publicdomain/zero/1.0/")
            XCTAssertEqual(reference.catalog?.credit, "Blender Institute Archive")
            // No maker is ever claimed: no creator, uploader or pivot, and the credit is the publisher.
            XCTAssertNil(reference.catalog?.creator)
            XCTAssertNil(reference.catalog?.account)
            XCTAssertNil(reference.uploader)
            XCTAssertNil(reference.displayCredit)
            XCTAssertEqual(reference.exportCredit, "Blender Institute Archive")
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference))
        }
        XCTAssertEqual(BlenderArchiveCatalogAdapter.title(for: Self.spaceport), "Backgrounds tos spaceport")
        XCTAssertNil(BlenderArchiveCatalogAdapter.reference(for: "backgrounds_unlisted"))
        // Every pin is a complete SHA-256 and sits inside the library's own original limits.
        for (id, pinned) in BlenderArchiveCatalogAdapter.verified {
            XCTAssertTrue(records.contains(id))
            XCTAssertEqual(pinned.sha256.count, 64)
            XCTAssertTrue(pinned.sha256.allSatisfy { "0123456789abcdef".contains($0) }, id)
            XCTAssertLessThanOrEqual(pinned.bytes, CatalogLibrary.maximumOriginalBytes)
            XCTAssertLessThanOrEqual(pinned.width * pinned.height, CatalogLibrary.maximumImagePixels)
        }
    }

    func testBlenderArchiveMediaCapabilityIsTruthfulPerRecord() async throws {
        let library = CatalogLibrary(client: BlenderFixtureClient(body: Data()))
        let rows = try await library.search(.blenderArchive, query: CatalogSearchOptions(query: ""), page: 1).wallpapers
        XCTAssertEqual(rows.filter { !$0.isBrowseOnly }.map(\.wallpaperID), Self.blenderSettable)

        let settable = try Self.blenderReference(Self.spaceport)
        XCTAssertNil(settable.useRestriction)
        XCTAssertEqual(settable.originalURL.absoluteString, Self.blenderMedia + "\(Self.spaceport)/\(Self.spaceport)-color.png")
        XCTAssertEqual(settable.previewURL.absoluteString, Self.blenderMedia + "\(Self.spaceport)/\(Self.spaceport)-color-l.jpg")
        XCTAssertNotEqual(settable.previewURL, settable.originalURL)
        XCTAssertEqual([settable.width, settable.height], [5616, 3744])
        XCTAssertNotNil(settable.galleryThumbnailURL(large: true))
        let control = try Self.blenderReference(Self.controlCenter)
        XCTAssertNil(control.useRestriction)
        XCTAssertEqual([control.width, control.height], [1884, 1226])

        // A verified panorama keeps its exact dimensions and remains available to Fit and other scaling modes.
        let panorama = try Self.blenderReference("backgrounds_bbb_hills")
        XCTAssertNil(panorama.useRestriction)
        XCTAssertEqual([panorama.width, panorama.height], [10_000, 204])
        // Everything else is unverified: no size is claimed.
        let unverified = BlenderArchiveCatalogAdapter.records.filter { BlenderArchiveCatalogAdapter.verified[$0] == nil }
        XCTAssertEqual(unverified.count, 17)
        for id in unverified {
            let reference = try Self.blenderReference(id)
            XCTAssertEqual([reference.width, reference.height], [0, 0], id)
            XCTAssertTrue(reference.isBrowseOnly, id)
        }
        let thumbnails = RemoteThumbnailProvider(memoryOnly: true)
        XCTAssertEqual(rows.filter { $0.galleryThumbnailURL(large: false) != nil }.count, 22)
        XCTAssertEqual(BlenderArchiveCatalogAdapter.galleryPreviews.count, 16)
        for id in unverified {
            let reference = try Self.blenderReference(id)
            XCTAssertEqual(reference.originalURL, reference.sourcePageURL, id)
            XCTAssertEqual(reference.exportRestriction, .catalogBrowseOnly, id)
            XCTAssertNil(reference.remotePreview, id)
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference), id)
            if id == "backgrounds_bbb_grasshills" {
                XCTAssertNil(reference.galleryThumbnailURL(large: false))
                XCTAssertNil(reference.galleryThumbnailURL(large: true))
                continue
            }
            let file = id == "backgrounds_caminandes_mountains_midground" ? "picture/\(id)-m.jpg" : "\(id)-color-m.jpg"
            let url = try XCTUnwrap(URL(string: Self.blenderMedia + "\(id)/" + file))
            XCTAssertEqual(reference.galleryThumbnailURL(large: false), url)
            XCTAssertEqual(reference.galleryThumbnailURL(large: true), url)
            XCTAssertTrue(thumbnails.canLoad(url))
            let pin = try XCTUnwrap(BlenderArchiveCatalogAdapter.galleryPin(for: url))
            XCTAssertEqual(pin.width, 320)
            XCTAssertGreaterThanOrEqual(pin.height, 64)
            XCTAssertEqual(pin.sha256.count, 64)
            XCTAssertGreaterThan(pin.bytes, 0)
        }
        for id in Self.blenderSettable {
            let reference = try Self.blenderReference(id)
            XCTAssertTrue(thumbnails.canLoad(reference.previewURL))
            XCTAssertNil(BlenderArchiveCatalogAdapter.galleryURL(for: id))
            XCTAssertNotNil(reference.remotePreview)
        }
    }

    func testBlenderGalleryRejectsUnreviewedBytesAndAddresses() async throws {
        let adapter = BlenderArchiveCatalogAdapter()
        let reference = try Self.blenderReference("backgrounds_sintel_ending_sky")
        let url = reference.thumbnailURL
        let pin = try XCTUnwrap(BlenderArchiveCatalogAdapter.galleryPin(for: url))
        XCTAssertEqual(pin.bytes, 2567)
        XCTAssertFalse(adapter.allowsMedia(url, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(url, id: "backgrounds_sintel_night_sky", original: false))
        let thumbnails = RemoteThumbnailProvider(memoryOnly: true)
        for suffix in ["?x=1", "#x", "/extra"] {
            let changed = try XCTUnwrap(URL(string: url.absoluteString + suffix))
            XCTAssertFalse(thumbnails.canLoad(changed))
            XCTAssertFalse(adapter.allowsMedia(changed, id: reference.wallpaperID, original: false))
        }
        var forged = reference
        forged.catalog = CatalogRecord(browseOnly: false)
        XCTAssertEqual(forged.useRestriction, .catalogBrowseOnly)
        let bad = Data(repeating: 1, count: Int(pin.bytes))
        for (body, type) in [(bad, "image/jpeg"), (Data(bad.dropLast()), "image/jpeg"), (bad, "text/html")] {
            let client = BlenderFixtureClient(body: body, headers: ["Content-Type": type])
            let transport = CatalogTransport(hosts: adapter.hosts, client: client)
            do {
                _ = try await RemoteThumbnailProvider.loadBlenderThumbnail(url: url, size: 320, transport: transport)
                XCTFail("Rejected Blender preview reached the gallery")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
            }
            XCTAssertEqual(client.requests, [url])
            XCTAssertTrue(client.deliveredFiles.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    func testBlenderArchiveAllowsOnlyItsExactPinnedMediaAndPages() throws {
        let adapter = BlenderArchiveCatalogAdapter()
        XCTAssertEqual(adapter.hosts, ["download.blender.org"])
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        let original = Self.blenderMedia + "\(Self.spaceport)/\(Self.spaceport)-color.png"
        let preview = Self.blenderMedia + "\(Self.spaceport)/\(Self.spaceport)-color-l.jpg"
        XCTAssertTrue(adapter.allowsMedia(try url(original), id: Self.spaceport, original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(preview), id: Self.spaceport, original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(preview), id: Self.spaceport, original: true), "a preview is never the original")
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: Self.spaceport, original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "?x=1"), id: Self.spaceport, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original + "#x"), id: Self.spaceport, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "https", with: "http")),
                                           id: Self.spaceport, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "/demo-files/", with: "/archive/")),
                                           id: Self.spaceport, original: true))
        XCTAssertFalse(adapter.allowsMedia(try url(original.replacingOccurrences(of: "download.blender.org", with: "example.org")),
                                           id: Self.spaceport, original: true))
        // The other settable record's files belong to it alone.
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: Self.controlCenter, original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(Self.blenderMedia + "\(Self.controlCenter)/\(Self.controlCenter)-color.png"),
                                          id: Self.controlCenter, original: true))
        // The small JPEG does not authorize a PNG or a larger JPEG.
        for id in ["backgrounds_tos_spaceport_04", "backgrounds_caminandes_mountains_midground"] {
            XCTAssertFalse(adapter.allowsMedia(BlenderArchiveCatalogAdapter.originalURL(for: id), id: id, original: true), id)
            XCTAssertFalse(adapter.allowsMedia(BlenderArchiveCatalogAdapter.previewURL(for: id), id: id, original: false), id)
        }
        XCTAssertEqual(BlenderArchiveCatalogAdapter.previewURL(for: "backgrounds_caminandes_mountains_midground").absoluteString,
                       Self.blenderMedia + "backgrounds_caminandes_mountains_midground/picture/backgrounds_caminandes_mountains_midground-l.jpg")
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: "backgrounds_unlisted", original: true))
        XCTAssertTrue(adapter.allowsPage(try url(Self.blenderPages + Self.spaceport + "/"), id: Self.spaceport))
        XCTAssertFalse(adapter.allowsPage(try url(Self.blenderPages + Self.spaceport), id: Self.spaceport))
        XCTAssertFalse(adapter.allowsPage(try url(Self.blenderPages + "backgrounds_tos_spaceport_04/"), id: Self.spaceport))
        XCTAssertFalse(adapter.allowsPage(try url(Self.blenderPages), id: Self.spaceport))
    }

    func testBlenderArchiveSHAPinRejectsChangedBytesOnDownloadAndCacheReuse() async throws {
        let pinned = try XCTUnwrap(BlenderArchiveCatalogAdapter.verified[Self.controlCenter])
        let adapter = BlenderArchiveCatalogAdapter()
        XCTAssertEqual(adapter.expectedSHA256(for: Self.controlCenter), pinned.sha256)
        XCTAssertEqual(adapter.expectedSHA256(for: Self.spaceport),
                       "689dfd344ffab3b49d8b9774eddff650de0e377dd155c15e8e643dd8463b1eec")
        XCTAssertNil(adapter.expectedSHA256(for: "backgrounds_tos_spaceport_04"))
        XCTAssertFalse(adapter.pinsDownloads, "this source pins by SHA-256, not by a manifest")

        // Right type, right pixel size and right length, but not the reviewed bytes.
        let reference = try Self.blenderReference(Self.controlCenter)
        let lookalike = try Self.blenderLookalike(for: Self.controlCenter)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try lookalike.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(CatalogLibrary.originalSize(file)?.width, pinned.width, "the lookalike decodes at the pinned size")
        XCTAssertNotEqual(try WallpaperHistoryStore.sha256(of: file), pinned.sha256)
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(file, reference: reference), "a cached file must carry the pinned digest")

        let client = BlenderFixtureClient(body: lookalike, headers: ["Content-Type": "image/png"])
        do {
            _ = try await CatalogLibrary(client: client).downloadOriginal(for: reference)
            XCTFail("changed bytes must be rejected")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
        }
        XCTAssertEqual(client.requests.map(\.absoluteString), [Self.blenderMedia + "\(Self.controlCenter)/\(Self.controlCenter)-color.png"],
                       "only the pinned original is requested")
        XCTAssertEqual(client.deliveredFiles.filter { FileManager.default.fileExists(atPath: $0.path) }, [],
                       "a rejected download leaves no temporary file")

        // The same body under another type or length fails before the digest is even read.
        for headers in [["Content-Type": "image/jpeg"], ["Content-Type": "text/html"]] {
            do {
                _ = try await CatalogLibrary(client: BlenderFixtureClient(body: lookalike, headers: headers)).downloadOriginal(for: reference)
                XCTFail("a wrong type must be rejected")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
            }
        }
        do {
            _ = try await CatalogLibrary(client: BlenderFixtureClient(body: Data(lookalike.dropLast()), headers: ["Content-Type": "image/png"]))
                .downloadOriginal(for: reference)
            XCTFail("a wrong length must be rejected")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .mediaRejected)
        }
    }

    func testBlenderArchiveSearchAndRefreshNeverTouchTheNetworkAndTextOnlyNeverDownloads() async throws {
        let client = BlenderFixtureClient(body: Data())
        let library = CatalogLibrary(client: client)
        let all = try await library.search(.blenderArchive, query: CatalogSearchOptions(query: ""), page: 1)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), BlenderArchiveCatalogAdapter.records)
        XCTAssertEqual(all.total, 23)
        XCTAssertFalse(all.hasMorePages)
        let sintel = try await library.search(.blenderArchive, query: CatalogSearchOptions(query: "sintel"), page: 1)
        XCTAssertEqual(sintel.wallpapers.count, 4)
        let second = try await library.search(.blenderArchive, query: CatalogSearchOptions(query: ""), page: 2)
        XCTAssertTrue(second.wallpapers.isEmpty)
        let pivot = try await library.search(.blenderArchive, query: CatalogSearchOptions(
            query: "", creator: CatalogCreator(id: "1", name: "Andy Goralczyk")), page: 1)
        XCTAssertTrue(pivot.wallpapers.isEmpty)

        // Refresh returns the pinned record, and a retired record is ineligible.
        let reference = try Self.blenderReference(Self.spaceport)
        let checked = try await library.checkedReference(for: reference)
        XCTAssertEqual(checked, reference)
        let retired = WallpaperReference(
            providerIdentifier: reference.providerIdentifier, wallpaperID: "backgrounds_retired",
            sourcePageURL: reference.sourcePageURL, originalURL: reference.originalURL, previewURL: reference.previewURL,
            thumbnailURL: reference.thumbnailURL, width: reference.width, height: reference.height, uploader: nil, tags: [],
            cachedLocalPath: nil, title: "Retired", license: "cc0", licenseVersion: "1.0", licenseURL: reference.licenseURL,
            catalog: reference.catalog)
        XCTAssertEqual(retired.useRestriction, .catalogBrowseOnly, "a saved row outside the snapshot cannot be used")
        do {
            _ = try await BlenderArchiveCatalogAdapter().refresh(
                retired, transport: CatalogTransport(hosts: ["download.blender.org"], client: client))
            XCTFail("a record outside the snapshot is ineligible")
        } catch {
            XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible)
        }

        // Gallery-only and link-only rows both refuse original requests.
        for id in ["backgrounds_tos_spaceport_04", "backgrounds_bbb_grasshills"] {
            let textOnly = try Self.blenderReference(id)
            do { _ = try await library.checkedReference(for: textOnly); XCTFail("\(id) is browse only") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .catalogBrowseOnly) }
            do { _ = try await library.downloadOriginal(for: textOnly); XCTFail("\(id) must not download") }
            catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        }
        XCTAssertEqual(client.requests, [], "search, refresh and ineligible original requests stay local")
    }

    func testBlenderArchiveJoinsTheSourcesWithoutDisturbingPersistentState() throws {
        XCTAssertEqual(Array(RemoteProviderID.allCases.prefix(10)).map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa",
                        "portfolios"])
        XCTAssertTrue(RemoteProviderID.allCases.contains(.blenderArchive), "the new case only appends")
        XCTAssertEqual(RemoteProviderID.allCases.firstIndex(of: .blenderArchive), RemoteProviderID.allCases.firstIndex(of: .artic).map { $0 + 1 })
        XCTAssertEqual(RemoteProviderID.blenderArchive.rawValue, "blenderArchive")
        XCTAssertTrue(RemoteProviderID.blenderArchive.isCatalog)
        XCTAssertFalse(RemoteProviderID.blenderArchive.filtersPublishedCatalog)
        XCTAssertEqual(CatalogLibrary.endpoint(for: .blenderArchive)?.absoluteString, Self.blenderPages)
        XCTAssertTrue(SourceNavigation.groups.flatMap(\.providers).contains(.blenderArchive))

        // A favorite of each kind survives a state round trip unchanged, with its cache path and restrictions.
        var settable = try Self.blenderReference(Self.spaceport)
        settable.cachedLocalPath = "/tmp/blender-spaceport.png"
        let textOnly = try Self.blenderReference("backgrounds_bbb_grasshills")
        var state = WallpaperState()
        state.favorites = [settable, textOnly]
        state.discoverProvider = .blenderArchive
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.favorites, [settable, textOnly])
        XCTAssertEqual(decoded.discoverProvider, .blenderArchive)
        XCTAssertEqual(decoded.favorites.map(\.identityKey), ["blenderArchive:backgrounds_tos_spaceport", "blenderArchive:backgrounds_bbb_grasshills"])
        XCTAssertEqual(decoded.favorites.map(\.isBrowseOnly), [false, true])
        XCTAssertNil(decoded.favorites[0].useRestriction)
        XCTAssertEqual(decoded.favorites[1].useRestriction, .catalogBrowseOnly)
    }
}

/// Serves one body for every request and remembers each requested URL and delivered file.
private final class BlenderFixtureClient: NetworkClient, @unchecked Sendable {
    let body: Data
    let headers: [String: String]
    private let lock = NSLock()
    private var seen: [URL] = []
    private var delivered: [URL] = []

    init(body: Data, headers: [String: String] = ["Content-Type": "text/html"]) {
        self.body = body
        self.headers = headers
    }

    var requests: [URL] { lock.withLock { seen } }
    var deliveredFiles: [URL] { lock.withLock { delivered } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        lock.withLock { seen.append(url) }
        return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        lock.withLock { delivered.append(file) }
        return (file, response)
    }
}
