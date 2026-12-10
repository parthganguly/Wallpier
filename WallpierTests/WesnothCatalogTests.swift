import Foundation
import XCTest
@testable import Wallpier

extension WallpierTests {
    private static let wesnothCommit = "d865cd6aba70022767c904b427e95e40f51883e1"
    private static let wesnothRaw = "https://raw.githubusercontent.com/wesnoth/wesnoth/\(wesnothCommit)/data/core/images/story/"
    private static let wesnothIDs = ["landscape-castle", "landscape-hills-01", "landscape-mountains-01",
                                     "landscape-bridge", "landscape-coast", "landscape-hills-02",
                                     "landscape-mountains-03", "landscape-plain"]

    /// A stand-in for the first reviewed work with the given file's real length, so validation runs without the network.
    private static func wesnothStandIn(_ data: Data) -> WesnothCatalogAdapter.Work {
        let real = WesnothCatalogAdapter.reviewed[0]
        return WesnothCatalogAdapter.Work(id: real.id, file: real.file, title: real.title, creator: real.creator, width: real.width,
                                          height: real.height, bytes: Int64(data.count), blobSHA1: real.blobSHA1, sha256: real.sha256)
    }

    private static func wesnothJPEG(_ body: [UInt8] = Array(repeating: 0, count: 64)) -> Data {
        Data([0xFF, 0xD8, 0xFF] + body + [0xFF, 0xD9])
    }

    private static func wesnothResponse(_ work: WesnothCatalogAdapter.Work, type: String) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: work.mediaURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type]))
    }

    private static func wesnothFile(_ data: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        return file
    }

    func testWesnothPinsThreeCommitAnchoredJPEGsWithCreditsAndGPL() throws {
        let works = WesnothCatalogAdapter.reviewed
        XCTAssertEqual(works.map(\.id), Self.wesnothIDs)
        XCTAssertEqual(works.map { [$0.width, $0.height] },
                       [[1300, 970], [1280, 960], [1280, 960], [1300, 970], [1280, 960], [1280, 960],
                        [1280, 960], [1300, 970]])
        XCTAssertEqual(works.map(\.bytes), [377_987, 221_387, 199_276, 268_573, 222_232, 236_762, 161_635, 231_792])
        XCTAssertEqual(works.map(\.blobSHA1), ["632111782c635e573e6bce5862103e2e9eabb521", "35b7137173e7183c36a6161d9a5389b90ba85529",
                                               "cad1348d613db976255d85d9d494bbbcebb14c81", "2bce5c1f962e7e97fc762f8d60b2653577f34479",
                                               "3a6d221870707d7176b939fcdf645fed75add792", "db2c5ed1a1d0ff0727ce364c6d93403ec3868f19",
                                               "5372af03ddc91f4e0e9877d3588dbbddf34d87cf", "350c0efb422d7c416e8f40cc7afd9aea66ebda0a"])
        XCTAssertEqual(works.map(\.sha256).suffix(5), ["8343320e99c338ae89a35d71b975039b91c7e4bdf7fe51f3689b9a898ed0c153",
                                                       "2ac2c0657ade6d26299f60434a8d7c18ff7bc4531c89e7bfbebf017176e4bf7c",
                                                       "a868d3988bc00d9e418058e86e5a038153cf9eff5fa80863332a1647f1725be2",
                                                       "53f43ae61e753ccfd100c5c3f0ff5462798076613d6f030bfb8d5923f148f8b2",
                                                       "325a40d4d1c7645176db660f5f3bbfc6dc8d72f2be1815bc200df98858e66ea8"])
        XCTAssertEqual(works.map { $0.sha256.count }, Array(repeating: 64, count: 8))
        XCTAssertEqual(works.map(\.creator.name), ["Kathrin Polikeit (Kitty)", "Emilien Rotival (LordBob)", "Emilien Rotival (LordBob)",
                                                   "Kathrin Polikeit (Kitty)", "Emilien Rotival (LordBob)", "Emilien Rotival (LordBob)",
                                                   "Emilien Rotival (LordBob)", "Kathrin Polikeit (Kitty)"])
        XCTAssertEqual(works.map(\.title).suffix(2), ["Mountains Landscape 3", "Plain Landscape"])
        for work in works {
            let reference = WesnothCatalogAdapter.reference(for: work)
            XCTAssertEqual(reference.originalURL.absoluteString, Self.wesnothRaw + work.file)
            XCTAssertEqual(reference.previewURL, reference.originalURL)
            XCTAssertEqual(reference.thumbnailURL, reference.originalURL)
            XCTAssertEqual(reference.sourcePageURL.absoluteString,
                           "https://github.com/wesnoth/wesnoth/blob/\(Self.wesnothCommit)/data/core/images/story/\(work.file)")
            XCTAssertEqual([reference.width, reference.height], [work.width, work.height])
            XCTAssertEqual(reference.catalog?.gitBlobSHA1, work.blobSHA1)
            XCTAssertEqual(reference.catalog?.creator, work.creator)
            XCTAssertEqual(reference.catalog?.credit, "\(work.creator.name) · Battle for Wesnoth (GPL-2.0-or-later)")
            XCTAssertEqual(reference.catalog?.browseOnly, false)
            XCTAssertEqual(reference.uploader, work.creator.name)
            XCTAssertEqual(reference.licenseDescription, "GPL 2.0 or later")
            XCTAssertEqual(reference.licenseURL?.absoluteString, "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html")
            XCTAssertNotNil(CatalogLibrary.licensePage(for: reference))
            XCTAssertTrue(CatalogLibrary.canUse(reference))
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference))
            XCTAssertLessThanOrEqual(work.bytes, CatalogLibrary.maximumOriginalBytes)
        }
        XCTAssertEqual(WesnothCatalogAdapter().hosts, ["raw.githubusercontent.com"])
        XCTAssertNil(WesnothCatalogAdapter().entry("landscape-hills-03"), "only the eight approved files")
    }

    func testWesnothSearchAndRefreshNeverTouchTheNetwork() async throws {
        let client = WesnothFixtureClient()
        let transport = CatalogTransport(hosts: [WesnothCatalogAdapter.host], client: client)
        let adapter = WesnothCatalogAdapter()
        let all = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), Self.wesnothIDs)
        XCTAssertEqual(all.total, 8)
        XCTAssertFalse(all.hasMorePages)
        let mountains = try await adapter.search(CatalogSearchOptions(query: "mountain"), page: 1, transport: transport)
        XCTAssertEqual(mountains.wallpapers.map(\.wallpaperID), ["landscape-mountains-01", "landscape-mountains-03"])
        let byName = try await adapter.search(CatalogSearchOptions(query: "polikeit"), page: 1, transport: transport)
        XCTAssertEqual(byName.wallpapers.map(\.wallpaperID), ["landscape-castle", "landscape-bridge", "landscape-plain"])
        let coast = try await adapter.search(CatalogSearchOptions(query: "coast"), page: 1, transport: transport)
        XCTAssertEqual(coast.wallpapers.map(\.wallpaperID), ["landscape-coast"])
        let second = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
        XCTAssertTrue(second.wallpapers.isEmpty)

        let rotival = try await adapter.search(CatalogSearchOptions(query: "", creator: WesnothCatalogAdapter.rotival), page: 1, transport: transport)
        XCTAssertEqual(rotival.wallpapers.map(\.wallpaperID),
                       ["landscape-hills-01", "landscape-mountains-01", "landscape-coast", "landscape-hills-02", "landscape-mountains-03"])
        let polikeit = try await adapter.search(CatalogSearchOptions(query: "", creator: WesnothCatalogAdapter.polikeit), page: 1, transport: transport)
        XCTAssertEqual(polikeit.wallpapers.map(\.wallpaperID), ["landscape-castle", "landscape-bridge", "landscape-plain"])
        for unknown in [CatalogCreator(id: "wesnoth:emilien-rotival", name: "Someone Else"),
                        CatalogCreator(id: "david-revoy", name: "David Revoy")] {
            let none = try await adapter.search(CatalogSearchOptions(query: "", creator: unknown), page: 1, transport: transport)
            XCTAssertTrue(none.wallpapers.isEmpty, "only the exact known artist matches")
        }

        // A stale saved record is replaced by the pinned one; a stranger is ineligible.
        let work = WesnothCatalogAdapter.reviewed[1]
        let pinned = WesnothCatalogAdapter.reference(for: work)
        var stale = pinned
        stale.catalog = CatalogRecord(creator: work.creator, credit: "x", gitBlobSHA1: "0000000000000000000000000000000000000000")
        let refreshed = try await adapter.refresh(stale, transport: transport)
        XCTAssertEqual(refreshed, pinned)
        for stranger in [WallpaperReference(providerIdentifier: pinned.providerIdentifier, wallpaperID: "landscape-hills-03",
                                            sourcePageURL: pinned.sourcePageURL, originalURL: pinned.originalURL,
                                            previewURL: pinned.previewURL, thumbnailURL: pinned.thumbnailURL, width: 1280, height: 960,
                                            uploader: nil, tags: [], cachedLocalPath: nil),
                         WallpaperReference(providerIdentifier: "morevna", wallpaperID: work.id,
                                            sourcePageURL: pinned.sourcePageURL, originalURL: pinned.originalURL,
                                            previewURL: pinned.previewURL, thumbnailURL: pinned.thumbnailURL, width: 1280, height: 960,
                                            uploader: nil, tags: [], cachedLocalPath: nil)] {
            do {
                _ = try await adapter.refresh(stranger, transport: transport)
                XCTFail("a record outside the manifest is ineligible")
            } catch {
                XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible)
            }
        }
        XCTAssertEqual(client.requestCount, 0)
    }

    func testWesnothRoutesOnlyTheExactPinnedAddressForOriginalAndThumbnail() throws {
        let adapter = WesnothCatalogAdapter()
        let work = WesnothCatalogAdapter.reviewed[1]
        let exact = Self.wesnothRaw + work.file
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        for original in [true, false] {
            XCTAssertTrue(adapter.allowsMedia(try url(exact), id: work.id, original: original), "the same JPEG is approved for both")
            XCTAssertFalse(adapter.allowsMedia(try url(exact + "?x=1"), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact + "#x"), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact.replacingOccurrences(of: "https", with: "http")), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact.replacingOccurrences(of: Self.wesnothCommit, with: "master")), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact.replacingOccurrences(of: ".jpg", with: ".webp")), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact.replacingOccurrences(of: "raw.githubusercontent.com", with: "example.org")),
                                               id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(Self.wesnothRaw + "landscape-castle.jpg"), id: work.id, original: original))
            XCTAssertFalse(adapter.allowsMedia(try url(exact), id: "landscape-castle", original: original))
        }
        let page = work.pageURL.absoluteString
        XCTAssertTrue(adapter.allowsPage(work.pageURL, id: work.id))
        XCTAssertFalse(adapter.allowsPage(try url(page + "?plain=1"), id: work.id))
        XCTAssertFalse(adapter.allowsPage(try url(page.replacingOccurrences(of: Self.wesnothCommit, with: "master")), id: work.id))
        XCTAssertFalse(adapter.allowsPage(work.pageURL, id: "landscape-castle"))

        // The typed lookup Sol's thumbnail routing uses answers for exactly the eight pinned addresses.
        for reviewed in WesnothCatalogAdapter.reviewed {
            XCTAssertEqual(WesnothCatalogAdapter.reviewedWork(forMedia: reviewed.mediaURL), reviewed)
        }
        for other in [exact + "?x=1", exact.replacingOccurrences(of: Self.wesnothCommit, with: "master"),
                      exact.replacingOccurrences(of: "https", with: "http"), Self.wesnothRaw + "landscape-hills-03.jpg"] {
            XCTAssertNil(WesnothCatalogAdapter.reviewedWork(forMedia: try url(other)), other)
        }
        // The library's thumbnail routing (once Wesnoth is registered) draws the same compact file for small and large tiles.
        let reference = WesnothCatalogAdapter.reference(for: work)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: false), work.mediaURL)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: true), work.mediaURL)
        XCTAssertEqual(adapter.expectedSHA256(for: work.id), work.sha256)
        XCTAssertEqual(adapter.expectedByteCount(for: work.id), work.bytes)
        XCTAssertNil(adapter.expectedSHA256(for: "landscape-hills-03"))
        // A new work's address is never accepted for another, and each still allows only its own.
        for added in WesnothCatalogAdapter.reviewed.suffix(5) {
            XCTAssertTrue(adapter.allowsMedia(added.mediaURL, id: added.id, original: true))
            XCTAssertFalse(adapter.allowsMedia(added.mediaURL, id: work.id, original: true))
            XCTAssertFalse(adapter.allowsMedia(work.mediaURL, id: added.id, original: false))
            XCTAssertTrue(adapter.allowsPage(added.pageURL, id: added.id))
            XCTAssertEqual(adapter.expectedByteCount(for: added.id), added.bytes)
        }
    }

    func testWesnothValidatesTypeLengthBlobAndJPEGMarkersFromDisk() throws {
        let jpeg = Self.wesnothJPEG()
        let work = Self.wesnothStandIn(jpeg)
        let adapter = WesnothCatalogAdapter(works: [work])
        let reference = WesnothCatalogAdapter.reference(for: work)
        let file = try Self.wesnothFile(jpeg)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNoThrow(try adapter.validateDownload(file, response: Self.wesnothResponse(work, type: "image/jpeg"), for: reference))

        func rejects(_ file: URL, _ type: String, _ record: WallpaperReference, _ label: String) throws {
            XCTAssertThrowsError(try adapter.validateDownload(file, response: Self.wesnothResponse(work, type: type), for: record), label) {
                XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected, label)
            }
        }
        for type in ["image/webp", "image/png", "text/html", "application/octet-stream"] {
            try rejects(file, type, reference, type)
        }
        // Wrong length, with the markers intact.
        let longer = try Self.wesnothFile(Self.wesnothJPEG(Array(repeating: 0, count: 65)))
        defer { try? FileManager.default.removeItem(at: longer) }
        try rejects(longer, "image/jpeg", reference, "longer")
        // Right length, but no start marker or no end marker.
        var noStart = jpeg
        noStart[0] = 0x00
        var noEnd = jpeg
        noEnd[noEnd.count - 1] = 0x00
        for (label, data) in [("no SOI", noStart), ("no EOI", noEnd)] {
            let bad = try Self.wesnothFile(data)
            defer { try? FileManager.default.removeItem(at: bad) }
            XCTAssertEqual(data.count, jpeg.count)
            try rejects(bad, "image/jpeg", reference, label)
        }
        // A record carrying some other blob is not this work.
        var foreign = reference
        foreign.catalog = CatalogRecord(creator: work.creator, credit: reference.catalog?.credit,
                                        gitBlobSHA1: "0000000000000000000000000000000000000000")
        try rejects(file, "image/jpeg", foreign, "foreign blob")
        XCTAssertFalse(WesnothCatalogAdapter.hasJPEGMarkers(URL(fileURLWithPath: "/nonexistent/wesnoth.jpg")))
        let tiny = try Self.wesnothFile(Data([0xFF, 0xD8, 0xFF, 0xD9]))
        defer { try? FileManager.default.removeItem(at: tiny) }
        XCTAssertFalse(WesnothCatalogAdapter.hasJPEGMarkers(tiny), "markers must not overlap")
    }
}

/// Counts every request so a test can prove none was made.
private final class WesnothFixtureClient: NetworkClient, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var requestCount: Int { lock.withLock { count } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { count += 1 }
        let url = try XCTUnwrap(request.url)
        return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}
