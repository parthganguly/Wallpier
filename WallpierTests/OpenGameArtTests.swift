import Foundation
import XCTest
@testable import Wallpier

private func ogaEscaped(_ html: String) -> String {
    html.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#039;")
}

private func ogaField(_ name: String, _ label: String, _ entries: [String]) -> String {
    let items = entries.enumerated().map { index, entry in
        "<div class=\"field-item \(index % 2 == 0 ? "even" : "odd")\">\(entry)</div>"
    }.joined()
    return "<div class=\"field field-name-field-art-\(name) field-type-file field-label-above\">"
        + "<div class=\"field-label\">\(label):&nbsp;</div><div class=\"field-items\">\(items)</div></div>"
}

private func ogaFile(_ name: String, mime: String = "image/png", length: Int, href: String? = nil) -> String {
    let address = href ?? "https://opengameart.org/sites/default/files/\(name)"
    return "<span class=\"file\"><img class=\"file-icon\" alt=\"\(name)\" title=\"\(mime)\" src=\"/modules/file/icons/x.png\" /> "
        + "<a href=\"\(address)\" type=\"\(mime); length=\(length)\" data-fid=\"1\" "
        + "target=\"_blank\" download=\"\(name)\">\(name)</a> 10 Kb</span>"
}

private func ogaLicense(_ url: String, _ name: String) -> String {
    "<div class='license-icon'><a href='\(url)' target='_blank'>"
        + "<img src='https://opengameart.org/sites/default/files/license_images/x.png' alt='' title=''>"
        + "<div class='license-name'>\(name)</div></a></div>"
}

private let ogaCC0 = ogaLicense("http://creativecommons.org/publicdomain/zero/1.0/", "CC0")

private func ogaItem(_ node: String, slug: String, type: String = "2D Art", tags: [String] = ["pixel"],
                     licenses: [String]? = [ogaCC0], previews: [String] = [], files: [String]?,
                     withheld: Bool = false, guid: String? = nil) -> String {
    var html = withheld
        ? "<div class=\"field-label\">File(s):&nbsp;</div><div style=\"font-style: italic;\">File(s) currently unavalable due to potential licensing issues.</div>"
        : ""
    html += ogaField("type", "Art Type", ["<a href=\"/art-search-advanced?x=1\">\(type)</a>"])
    html += ogaField("tags", "Tags", tags.map { "<a href=\"/art-search-advanced?t=\($0)\">\($0)</a>" })
    if let licenses { html += ogaField("licenses", "License(s)", licenses) }
    if !previews.isEmpty { html += ogaField("preview", "Preview", previews) }
    if let files { html += ogaField("files", "File(s)", files) }
    return "<item><title>Work \(node)</title><link>https://opengameart.org/content/\(slug)</link>"
        + "<description>\(ogaEscaped(html))</description><pubDate>Mon, 23 Nov 2026 12:57:05 +0000</pubDate>"
        + "<dc:creator>uploader-\(node)</dc:creator>"
        + "<guid isPermaLink=\"false\">\(guid ?? "\(node) at https://opengameart.org")</guid></item>"
}

private func ogaFeed(_ items: [String]) -> Data {
    Data(("<?xml version=\"1.0\" encoding=\"utf-8\" ?><rss version=\"2.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\">"
          + "<channel><title>Latest Art</title>" + items.joined() + "</channel></rss>").utf8)
}

private final class OpenGameArtClient: NetworkClient, @unchecked Sendable {
    var feed: Data
    var requests: [URLRequest] = []

    init(feed: Data) { self.feed = feed }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Content-Type": "application/rss+xml; charset=utf-8"]))
        return (feed, response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: url)
        return (url, response)
    }
}

private final class OpenGameArtClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var pauses: [TimeInterval] = []
}

extension WallpierTests {
    private static let ogaPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGP4z8DA0PAfAAgAAn+cRUBOAAAAAElFTkSuQmCC")!

    private func ogaSetup(_ items: [String], refreshInterval: TimeInterval = 6 * 3_600)
        -> (OpenGameArtCatalogAdapter, CatalogTransport, OpenGameArtClient, OpenGameArtClock) {
        let client = OpenGameArtClient(feed: ogaFeed(items))
        let clock = OpenGameArtClock()
        let store = OpenGameArtStore(refreshInterval: refreshInterval, now: { clock.now }, pause: { clock.pauses.append($0) })
        return (OpenGameArtCatalogAdapter(store: store), CatalogTransport(hosts: ["opengameart.org"], client: client), client, clock)
    }

    func testOpenGameArtGatesLicenseFilesAndWithheldContent() async throws {
        let png = ogaFile("tiles.png", length: 10_017)
        let shot = ogaFile("shot.png", length: 5_000)
        let by = ogaLicense("https://creativecommons.org/licenses/by/4.0/", "CC-BY 4.0")
        let items = [
            ogaItem("100", slug: "native", previews: [shot], files: [png]),
            ogaItem("101", slug: "zip", files: [ogaFile("a.zip", mime: "application/zip", length: 900)]),
            ogaItem("102", slug: "withheld", previews: [shot], files: [png], withheld: true),
            ogaItem("103", slug: "by", licenses: [by], previews: [shot], files: [png]),
            ogaItem("104", slug: "sfx", type: "Sound Effect", files: [ogaFile("a.zip", mime: "application/zip", length: 900)]),
            ogaItem("105", slug: "nolicense", licenses: nil, files: [png]),
            ogaItem("106", slug: "unknown", licenses: [ogaLicense("https://example.com/license", "Mine")], files: [png]),
            ogaItem("107", slug: "ftp", files: [ogaFile("tiles.png", length: 10_017, href: "ftp://opengameart.org/sites/default/files/tiles.png")]),
            ogaItem("108", slug: "two", files: [png, ogaFile("more.png", length: 10)]),
            ogaItem("109", slug: "gif", previews: [ogaFile("a.gif", mime: "image/gif", length: 100)], files: [png]),
            ogaItem("110", slug: "badguid", files: [png], guid: "110 at https://example.com"),
            ogaItem("111", slug: "multi", licenses: [ogaCC0, ogaLicense("https://creativecommons.org/licenses/by/3.0/", "CC-BY 3.0")], files: [png]),
            ogaItem("112", slug: "huge", files: [ogaFile("big.png", length: 41 * 1_024 * 1_024)]),
            ogaItem("113", slug: "pdf", files: [ogaFile("a.pdf", mime: "application/pdf", length: 100)])
        ]
        let (adapter, transport, client, _) = ogaSetup(items)
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        let byID = Dictionary(uniqueKeysWithValues: page.wallpapers.map { ($0.wallpaperID, $0) })
        XCTAssertEqual(Set(byID.keys), ["100", "101", "102", "103", "107", "108", "109", "111", "112", "113"])

        let native = try XCTUnwrap(byID["100"])
        XCTAssertNil(native.useRestriction)
        XCTAssertEqual(native.originalURL.absoluteString, "https://opengameart.org/sites/default/files/tiles.png")
        XCTAssertEqual(native.licenseDescription, "CC0 1.0")
        XCTAssertEqual(native.exportCredit, "Uploaded by uploader-100 on OpenGameArt")
        XCTAssertEqual(native.displayCredit, "uploaded by uploader-100")
        XCTAssertNil(native.catalog?.creator, "an uploader is never a verified artist")
        XCTAssertEqual(native.galleryThumbnailURL(large: false)?.lastPathComponent, "tiles.png", "use only the licensed attachment")
        XCTAssertEqual(CatalogLibrary.sourcePage(for: native)?.absoluteString, "https://opengameart.org/content/native")

        XCTAssertNil(byID["109"]?.useRestriction, "a GIF preview is skipped; it is no reason to refuse the file")
        XCTAssertEqual(byID["109"]?.galleryThumbnailURL(large: false)?.lastPathComponent, "tiles.png")
        for blocked in ["101", "102", "103", "107", "108", "111", "112", "113"] {
            let reference = try XCTUnwrap(byID[blocked], blocked)
            XCTAssertEqual(reference.useRestriction, .catalogBrowseOnly, blocked)
            XCTAssertEqual(reference.originalURL, reference.sourcePageURL, blocked)
        }
        XCTAssertNil(byID["102"]?.galleryThumbnailURL(large: false), "withheld items fetch no media")
        XCTAssertNil(byID["103"]?.galleryThumbnailURL(large: false), "non-CC0 submissions open on their source page")
        XCTAssertEqual(client.requests.compactMap(\.url).map(\.absoluteString),
                       ["https://opengameart.org/latest/rss.xml", "https://opengameart.org/popular-this-week.xml"])
    }

    func testOpenGameArtFiltersOnlyTheSampleAndHonorsFeedSpacing() async throws {
        let png = ogaFile("tiles.png", length: 10_017)
        let (adapter, transport, client, clock) = ogaSetup([
            ogaItem("100", slug: "one", tags: ["pixel", "dos"], files: [png]),
            ogaItem("101", slug: "two", type: "3D Art", tags: ["castle"], files: [png])
        ])
        let all = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(all.wallpapers.map(\.wallpaperID), ["100", "101"], "both feeds carry the same items; none is duplicated")
        let tagged = try await adapter.search(CatalogSearchOptions(query: "castle"), page: 1, transport: transport)
        XCTAssertEqual(tagged.wallpapers.map(\.wallpaperID), ["101"])
        let uploader = try await adapter.search(CatalogSearchOptions(query: "uploader-100"), page: 1, transport: transport)
        XCTAssertEqual(uploader.wallpapers.map(\.wallpaperID), ["100"])
        XCTAssertEqual(client.requests.count, 2, "filtering never reloads the feeds")
        XCTAssertEqual(clock.pauses, [10], "the second feed waits out the published crawl delay")
        XCTAssertEqual(client.requests.first?.value(forHTTPHeaderField: "User-Agent"), CatalogTransport.userAgent)
        XCTAssertTrue(CatalogTransport.userAgent.hasPrefix("Wallpier/"))

        clock.now.addTimeInterval(5 * 3_600)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 2, "no refresh inside six hours")
        clock.now.addTimeInterval(2 * 3_600)
        _ = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(client.requests.count, 4)
        XCTAssertEqual(clock.pauses, [10, 10])
        XCTAssertTrue(OpenGameArtCatalogAdapter.sampleNotice(store: adapter.store).contains("Search filters the latest and popular"))
    }

    func testOpenGameArtDownloadMustMatchTheObservedFileAndLaterWithholdingDowngrades() async throws {
        let png = Self.ogaPNG
        let item = ogaItem("100", slug: "native", files: [ogaFile("tiles.png", length: png.count)])
        let (adapter, transport, _, _) = ogaSetup([item])
        let result = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        let reference = try XCTUnwrap(result.wallpapers.first)
        let refreshed = try await adapter.refresh(reference, transport: transport)
        XCTAssertEqual(refreshed.originalURL, reference.originalURL)

        func response(_ mime: String) throws -> HTTPURLResponse {
            try XCTUnwrap(HTTPURLResponse(url: reference.originalURL, statusCode: 200, httpVersion: "HTTP/1.1",
                                          headerFields: ["Content-Type": mime]))
        }
        func file(_ data: Data) throws -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try data.write(to: url)
            return url
        }
        let exact = try file(png), longer = try file(png + Data([0])), empty = try file(Data())
        defer { [exact, longer, empty].forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertNoThrow(try adapter.validateDownload(exact, response: response("image/png"), for: reference))
        for (url, mime) in [(longer, "image/png"), (empty, "image/png"), (exact, "image/jpeg"), (exact, "application/zip")] {
            XCTAssertThrowsError(try adapter.validateDownload(url, response: response(mime), for: reference)) {
                XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
            }
        }
        let other = try XCTUnwrap(URL(string: "https://opengameart.org/sites/default/files/other.png"))
        let elsewhere = WallpaperReference(
            providerIdentifier: reference.providerIdentifier, wallpaperID: reference.wallpaperID, sourcePageURL: reference.sourcePageURL,
            originalURL: other, previewURL: reference.previewURL, thumbnailURL: reference.thumbnailURL, width: 0, height: 0,
            uploader: reference.uploader, tags: [], cachedLocalPath: nil, catalog: reference.catalog)
        XCTAssertThrowsError(try adapter.validateDownload(exact, response: response("image/png"), for: elsewhere))

        // A later feed observation that withholds the item downgrades it: the file is no longer accepted.
        let withheld = ogaItem("100", slug: "native", files: [ogaFile("tiles.png", length: png.count)], withheld: true)
        let (downgraded, later, _, clock) = ogaSetup([item], refreshInterval: 60)
        _ = try await downgraded.search(CatalogSearchOptions(query: ""), page: 1, transport: later)
        XCTAssertTrue(downgraded.allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true))
        let changed = OpenGameArtClient(feed: ogaFeed([withheld]))
        let transport2 = CatalogTransport(hosts: ["opengameart.org"], client: changed)
        clock.now.addTimeInterval(120)
        let current = try await downgraded.refresh(reference, transport: transport2)
        XCTAssertEqual(current.useRestriction, .catalogBrowseOnly)
        XCTAssertFalse(downgraded.allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true))
    }

    func testOpenGameArtRejectsDoctypeMalformedFeedsAndOddAddresses() throws {
        XCTAssertThrowsError(try OpenGameArtParser.parse(Data("<?xml version=\"1.0\"?><!DOCTYPE rss [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><rss/>".utf8)))
        XCTAssertThrowsError(try OpenGameArtParser.parse(Data("<rss><channel>".utf8)))
        let base = "https://opengameart.org/sites/default/files/"
        XCTAssertNotNil(OpenGameArtParser.fileURL(base + "dosgametiles.png"))
        for bad in [base + "a/b.png", base + "../x.png", base + "a%2Fb.png", base + "x.png?y=1", base,
                    "http://opengameart.org/sites/default/files/x.png", "https://opengameart.org:8443/sites/default/files/x.png",
                    "https://example.com/sites/default/files/x.png", "https://user@opengameart.org/sites/default/files/x.png"] {
            XCTAssertNil(OpenGameArtParser.fileURL(bad), bad)
        }
        XCTAssertNil(OpenGameArtParser.pageURL("https://opengameart.org/node/1"))
        XCTAssertNil(OpenGameArtParser.pageURL("https://opengameart.org/content/a?b=1"))
        XCTAssertNotNil(OpenGameArtParser.pageURL("https://opengameart.org/content/a-b"))
    }
}
