import CryptoKit
import Foundation
import ImageIO
import XCTest
@testable import Wallpier

struct EndlessSkyEntry: Decodable {
    let name: String
    let path: String
    let sha: String
    let size: Int
    let type: String
}

extension WallpierTests {
    static let endlessSkyCommit = "033cc2a1b0f05bc8304971c64733807dd2e6ab7b"

    /// Routes the adapter's three API calls and the raw copyright fetch at a pinned release, with the
    /// trimmed evidence fixtures as the directory listing and the rights file.
    static func endlessSkyRoutes(tag: String = "v0.11.4", commit: String = endlessSkyCommit,
                                 copyright: String? = nil, removing: [String] = [],
                                 shaOverrides: [String: String] = [:])
        -> (adapter: EndlessSkyCatalogAdapter, transport: CatalogTransport, client: EndlessSkyRouteClient) {
        let client = EndlessSkyRouteClient(routes: [
            ("releases/latest", try! JSONSerialization.data(withJSONObject: ["tag_name": tag])),
            ("git/ref/tags/\(tag)", EndlessSkyRouteClient.ref(sha: commit, type: "commit")),
            ("contents/images/scene", EndlessSkyRouteClient.scenesBody(removing: removing, shaOverrides: shaOverrides)),
            ("/copyright", Data((copyright ?? EndlessSkyFixtures.copyright).utf8))
        ])
        let adapter = EndlessSkyCatalogAdapter()
        return (adapter, CatalogTransport(hosts: adapter.hosts, client: client), client)
    }

    // MARK: DEP-5 rights

    func testCatalogEndlessSkyDep5RightsLastMatchAndMakers() throws {
        let stanzas = EndlessSkyCatalogAdapter.rightsStanzas(in: """
        Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
        Upstream-Name: endless-sky-high-dpi

        Files: *
        Copyright: General Maker <general@example.com>
        License: CC-BY-SA-4.0

        Files: images/scene/*
        Copyright: Various
        License: public-domain
         everyone falls back here
         (second line)

        Files:
         images/scene/specific?one*
        Copyright: Specific One (one@example.com)
        License: CC-BY-SA-4.0

        Files: images/scene/derived*
        Copyright: Deriver <d@example.com>
        License: CC-BY-SA-4.0
        Comment: Derived from work by someone (under the same license).

        Files: images/scene/ccby*
        Copyright: ESO Person
        License: CC-BY-4.0

        Files:
         images/scene/github?maker*
        Copyright: GH Person (https://github.com/ghperson)
        License: CC-BY-SA-4.0

        Files: images/scene/multi?line*
        Copyright: Folded Name
         License continues
        License: CC-BY-SA-4.0
        """)

        // A specific stanza overrides the general `images/scene/*` stanza that comes before it; the trailing
        // parenthesised email is stripped and never shown.
        let specific = try XCTUnwrap(EndlessSkyCatalogAdapter.maker(for: "images/scene/specific one@2x.png", in: stanzas))
        XCTAssertEqual(specific.name, "Specific One")
        XCTAssertEqual(specific.creatorID, "endless-sky:specific one")
        XCTAssertNil(specific.artistURL)
        // The last matching stanza wins: the scene-wide stanza (Various, public domain) beats the `*` stanza.
        XCTAssertNil(EndlessSkyCatalogAdapter.maker(for: "images/scene/other thing@2x.png", in: stanzas))
        // A Comment marks a derivation: out of scope even under CC-BY-SA-4.0.
        XCTAssertNil(EndlessSkyCatalogAdapter.maker(for: "images/scene/derived@2x.png", in: stanzas))
        // CC-BY-4.0 is not the narrow rule's license.
        XCTAssertNil(EndlessSkyCatalogAdapter.maker(for: "images/scene/ccby0@2x.jpg", in: stanzas))
        // A trailing GitHub profile becomes the Portfolios-form creator, with that profile as the artist URL.
        let github = try XCTUnwrap(EndlessSkyCatalogAdapter.maker(for: "images/scene/github maker@2x.png", in: stanzas))
        XCTAssertEqual(github.name, "GH Person")
        XCTAssertEqual(github.creatorID, "github.com/ghperson")
        XCTAssertEqual(github.artistURL, URL(string: "https://github.com/ghperson"))
        // Continuation lines fold into the previous field with a single space.
        let folded = try XCTUnwrap(EndlessSkyCatalogAdapter.maker(for: "images/scene/multi line@2x.png", in: stanzas))
        XCTAssertEqual(folded.name, "Folded Name License continues")
        XCTAssertEqual(folded.creatorID, "endless-sky:folded name license continues")
        // The DEP-5 `?` wildcard stands in for spaces, and `*` crosses `/`.
        XCTAssertTrue(EndlessSkyCatalogAdapter.fnmatches("images/scene/specific?one*", path: "images/scene/specific one@2x.png"))
        XCTAssertTrue(EndlessSkyCatalogAdapter.fnmatches("images/scene/*", path: "images/scene/deep/specific one@2x.png"))
    }

    // MARK: Evidence regression

    /// The trimmed receipts must yield exactly the 11 scenes `endless-sky-scan.json` admits under the narrow
    /// rule — six of them Becca Tommaso's — with everything else (Comment derivations, public domain, CC0,
    /// CC-BY-4.0, `Various`) hidden. The 11-item array lives in the fixture, never in the product.
    func testCatalogEndlessSkyEvidenceRegression() throws {
        let entries = try JSONDecoder().decode([EndlessSkyEntry].self, from: Data(EndlessSkyFixtures.scenesJSON.utf8))
        XCTAssertEqual(entries.count, 37)
        let stanzas = EndlessSkyCatalogAdapter.rightsStanzas(in: EndlessSkyFixtures.copyright)
        var eligible: [String: EndlessSkyCatalogAdapter.Maker] = [:]
        for entry in entries {
            XCTAssertEqual(entry.path, "images/scene/\(entry.name)", entry.name)
            if let maker = EndlessSkyCatalogAdapter.maker(for: entry.path, in: stanzas) {
                eligible[entry.name] = maker
            }
        }
        XCTAssertEqual(Set(eligible.keys), Set(EndlessSkyFixtures.eligiblePaths))
        XCTAssertEqual(eligible.count, 11)
        let tommaso = eligible.filter { $0.value.name == "Becca Tommaso" }
        XCTAssertEqual(Set(tommaso.keys), [
            "asteroid scene@2x.jpg", "builder cloud probe@2x.jpg", "lab scene@2x.png",
            "lab scene2@2x.png", "remnant station@2x.jpg", "ringworld debris@2x.jpg"
        ])
        // Emails are never displayed; GitHub profiles become the Portfolios-form creator.
        XCTAssertEqual(eligible["emeraldswordderelict@2x.png"]?.name, "@Karirawri")
        XCTAssertEqual(eligible["emeraldswordderelict@2x.png"]?.creatorID, "endless-sky:@karirawri")
        XCTAssertEqual(eligible["sagittarius a@2x.png"]?.name, "Maximilian Korber")
        XCTAssertEqual(eligible["sagittarius a@2x.png"]?.creatorID, "github.com/wrzlprnft")
        XCTAssertEqual(eligible["sagittarius a@2x.png"]?.artistURL, URL(string: "https://github.com/wrzlprnft"))
        XCTAssertEqual(eligible["flivver crash@2x.png"]?.creatorID, "github.com/Daeridanii1")
        XCTAssertEqual(eligible["geoscan@2x.jpg"]?.name, "Michael Zahniser")
        XCTAssertEqual(eligible["geoscan@2x.jpg"]?.creatorID, "endless-sky:michael zahniser")
        XCTAssertNil(eligible["geoscan@2x.jpg"]?.artistURL)
        XCTAssertEqual(eligible["incipias message@2x.png"]?.creatorID, "github.com/RisingLeaf")
        // Everything outside the narrow rule stays hidden: 37 listed scenes, 11 eligible, 26 hidden.
        XCTAssertNil(eligible["cave scene@2x.png"], "a Comment marks a derivation: out of scope")
        XCTAssertEqual(entries.count - eligible.count, 26)
    }

    // MARK: Resolution

    func testCatalogEndlessSkyResolutionFailsClosed() async throws {
        // A lightweight tag ref points straight at the commit.
        let lightweight = CatalogTransport(
            hosts: EndlessSkyCatalogAdapter().hosts,
            client: EndlessSkyRouteClient(routes: [
                ("git/ref/tags/v0.11.4", EndlessSkyRouteClient.ref(sha: Self.endlessSkyCommit, type: "commit"))
            ]))
        let resolvedLightweight = try await EndlessSkyCatalogAdapter.commit(for: "v0.11.4", using: lightweight)
        XCTAssertEqual(resolvedLightweight, Self.endlessSkyCommit)
        // An annotated tag is dereferenced exactly once.
        let tagObject = "1111111111111111111111111111111111111111"
        let annotated = CatalogTransport(
            hosts: EndlessSkyCatalogAdapter().hosts,
            client: EndlessSkyRouteClient(routes: [
                ("git/ref/tags/v0.12.0", EndlessSkyRouteClient.ref(sha: tagObject, type: "tag")),
                ("git/tags/\(tagObject)", EndlessSkyRouteClient.ref(sha: Self.endlessSkyCommit, type: "commit"))
            ]))
        let resolvedAnnotated = try await EndlessSkyCatalogAdapter.commit(for: "v0.12.0", using: annotated)
        XCTAssertEqual(resolvedAnnotated, Self.endlessSkyCommit)
        // A non-commit object fails closed.
        do {
            _ = try await EndlessSkyCatalogAdapter.commit(
                for: "v0.13.0",
                using: CatalogTransport(hosts: EndlessSkyCatalogAdapter().hosts, client: EndlessSkyRouteClient(routes: [
                    ("git/ref/tags/v0.13.0", EndlessSkyRouteClient.ref(sha: tagObject, type: "blob"))
                ])))
            XCTFail("a blob object must not resolve")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
        // A non-40-hex SHA fails closed.
        do {
            _ = try await EndlessSkyCatalogAdapter.commit(
                for: "v0.14.0",
                using: CatalogTransport(hosts: EndlessSkyCatalogAdapter().hosts, client: EndlessSkyRouteClient(routes: [
                    ("git/ref/tags/v0.14.0", EndlessSkyRouteClient.ref(sha: tagObject, type: "tag")),
                    ("git/tags/\(tagObject)", EndlessSkyRouteClient.ref(sha: "v0.11.4", type: "commit"))
                ])))
            XCTFail("a non-40-hex object must not resolve")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .invalidData) }
    }

    // MARK: URL policy

    func testCatalogEndlessSkyAllowsMediaAndPage() async throws {
        let (adapter, transport, _) = Self.endlessSkyRoutes()
        let page = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        let reference = try XCTUnwrap(page.wallpapers.first { $0.wallpaperID == "sagittarius a@2x.png" })
        let original = reference.originalURL
        // The Contents API exposes no smaller rendition: the commit-pinned original is also the thumbnail.
        XCTAssertTrue(adapter.allowsMedia(original, id: reference.wallpaperID, original: true))
        XCTAssertTrue(adapter.allowsMedia(original, id: reference.wallpaperID, original: false))
        XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: reference.wallpaperID))

        let text = original.absoluteString
        let commitRange = try XCTUnwrap(text.range(of: #"/[a-f0-9]{40}/"#, options: .regularExpression))
        func media(_ replacement: String, id: String? = nil) -> Bool {
            adapter.allowsMedia(URL(string: text.replacingCharacters(in: commitRange, with: replacement))!,
                                id: id ?? reference.wallpaperID, original: true)
        }
        // A tag ref such as v0.11.4 is never a revision, and no other commit may stand in for the pinned one.
        XCTAssertFalse(media("/v0.11.4/"))
        XCTAssertFalse(media("/0000000000000000000000000000000000000000/"))
        // Another repository on the same host.
        let otherRepo = URL(string: text.replacingOccurrences(of: "endless-sky-high-dpi", with: "endless-sky"))!
        XCTAssertFalse(adapter.allowsMedia(otherRepo, id: reference.wallpaperID, original: true))
        // The same URL under another scene's identity.
        XCTAssertFalse(adapter.allowsMedia(original, id: "flivver crash@2x.png", original: true))
        // A non-scene path.
        let thumbnail = URL(string: text.replacingOccurrences(of: "/images/scene/", with: "/images/thumbnail/"))!
        XCTAssertFalse(adapter.allowsMedia(thumbnail, id: reference.wallpaperID, original: true))
        // Traversal, both encoded and as dot segments in the decoded path.
        let traversal = URL(string: text.replacingOccurrences(
            of: "/images/scene/", with: "/images/scene/..%2Fsagittarius%20a%402x.png"))!
        XCTAssertFalse(adapter.allowsMedia(traversal, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(URL(string: "https://raw.githubusercontent.com/endless-sky/endless-sky-high-dpi/\(Self.endlessSkyCommit)/images/scene/..")!, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(URL(string: "https://raw.githubusercontent.com/endless-sky/endless-sky-high-dpi/\(Self.endlessSkyCommit)/images/scene/%2e%2e/x.png")!, id: reference.wallpaperID, original: true))
        // A query string or a fragment changes the resource.
        XCTAssertFalse(adapter.allowsMedia(URL(string: text + "?x=1")!, id: reference.wallpaperID, original: true))
        XCTAssertFalse(adapter.allowsMedia(URL(string: text + "#x")!, id: reference.wallpaperID, original: true))
        // Pages: only the commit-pinned blob page for this scene, never a tag or another scene.
        let pageText = reference.sourcePageURL.absoluteString
        let pageRange = try XCTUnwrap(pageText.range(of: #"/[a-f0-9]{40}/"#, options: .regularExpression))
        XCTAssertTrue(adapter.allowsPage(URL(string: pageText)!, id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(URL(string: pageText.replacingCharacters(in: pageRange, with: "/v0.11.4/"))!, id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(URL(string: pageText + "?x=1")!, id: reference.wallpaperID))
        XCTAssertFalse(adapter.allowsPage(URL(string: pageText)!, id: "flivver crash@2x.png"))
        XCTAssertFalse(adapter.allowsPage(EndlessSkyCatalogAdapter().endpoint, id: reference.wallpaperID))
        XCTAssertEqual(adapter.hosts, ["api.github.com", "raw.githubusercontent.com"])
        XCTAssertNil(adapter.expectedSHA256(for: reference.wallpaperID), "identity is the Git blob SHA-1, not a SHA-256 pin")
    }

    // MARK: Git blob identity

    func testCatalogEndlessSkyGitBlobIdentity() async throws {
        // The standard vector: `blob 6\0` + "hello\n".
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("hello\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try CatalogLibrary.hasGitBlobIdentity("ce013625030ba8dba906f756967f9e9ca394464a", size: 6, file: file))
        XCTAssertFalse(try CatalogLibrary.hasGitBlobIdentity(
            String("ce013625030ba8dba906f756967f9e9ca394464a".reversed()), size: 6, file: file))

        // A valid 2×1 PNG served at the commit-pinned URL: the reference carries no pixel size, so any
        // decoded size fits, and identity is decided by the Git blob SHA-1 alone.
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let png = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var digest = Insecure.SHA1()
        digest.update(data: Data("blob \(png.count)\0".utf8))
        digest.update(data: png as Data)
        let served = digest.finalize().map { String(format: "%02x", $0) }.joined()

        let id = "sagittarius a@2x.png"
        let original = try XCTUnwrap(EndlessSkyCatalogAdapter.rawURL(commit: Self.endlessSkyCommit, wallpaperID: id))
        let page = try XCTUnwrap(EndlessSkyCatalogAdapter.pageURL(commit: Self.endlessSkyCommit, wallpaperID: id))
        let license = try XCTUnwrap(URL(string: "https://creativecommons.org/licenses/by-sa/4.0/"))
        func reference(blob: String) -> WallpaperReference {
            WallpaperReference(
                providerIdentifier: RemoteProviderID.endlessSky.rawValue, wallpaperID: id,
                sourcePageURL: page, originalURL: original, previewURL: original, thumbnailURL: original,
                width: 0, height: 0, uploader: "Maximilian Korber", tags: ["game artwork"], cachedLocalPath: nil,
                title: "Sagittarius a@2x", license: "CC BY-SA", licenseVersion: "4.0",
                licenseURL: license,
                catalog: CatalogRecord(creator: CatalogCreator(id: "github.com/wrzlprnft", name: "Maximilian Korber"),
                                       credit: "Maximilian Korber · Endless Sky (CC BY-SA 4.0)", gitBlobSHA1: blob))
        }
        let client = EndlessSkyRouteClient(routes: [("sagittarius%20a%402x.png", png as Data)])
        client.mime = "image/png"
        let library = CatalogLibrary(client: client)
        let (delivered, deliveredReference) = try await library.downloadOriginal(for: reference(blob: served))
        defer { try? FileManager.default.removeItem(at: delivered) }
        XCTAssertEqual([deliveredReference.width, deliveredReference.height], [2, 1])
        XCTAssertTrue(CatalogLibrary.isFaithfulOriginal(delivered, reference: reference(blob: served)))
        // The listed blob identity is binding: different bytes at the same URL are media-rejected, and no
        // temporary file is left behind.
        do {
            _ = try await library.downloadOriginal(for: reference(blob: String(repeating: "0", count: 40)))
            XCTFail("bytes that do not match the listed blob identity must be rejected")
        } catch { XCTAssertEqual(error as? RemoteProviderError, .mediaRejected) }
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(delivered, reference: reference(blob: String(repeating: "0", count: 40))))
    }

    // MARK: Roll-forward

    func testCatalogEndlessSkyRollForward() async throws {
        let (adapter, transport, _) = Self.endlessSkyRoutes()
        let basePage = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        let base = try XCTUnwrap(basePage.wallpapers.first { $0.wallpaperID == "sagittarius a@2x.png" })
        var cached = base
        cached.cachedLocalPath = "cached/original.png"

        // The file is gone at the new release: ineligible.
        let removedCommit = String(repeating: "a", count: 40)
        let removed = CatalogLibrary(client: Self.endlessSkyRoutes(tag: "v0.11.5", commit: removedCommit,
                                                                   removing: ["sagittarius a@2x.png"]).client)
        do { _ = try await removed.checkedReference(for: cached); XCTFail("a removed file must not refresh") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }

        // The rule gains a Comment at the new release: ineligible.
        let commentedCommit = String(repeating: "b", count: 40)
        let commented = EndlessSkyFixtures.copyright
            + "\nFiles:\n images/scene/sagittarius?a*\nCopyright: Maximilian Korber\nLicense: CC-BY-SA-4.0\n"
            + "Comment: Derived from works by someone else (under the same license).\n"
        let commentedLibrary = CatalogLibrary(client: Self.endlessSkyRoutes(tag: "v0.11.6", commit: commentedCommit,
                                                                            copyright: commented).client)
        do { _ = try await commentedLibrary.checkedReference(for: cached); XCTFail("a commented rule must not refresh") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }

        // The rule is unchanged at the new release: same identity key, new commit URL, cached file dropped.
        let nextCommit = String(repeating: "c", count: 40)
        let library = CatalogLibrary(client: Self.endlessSkyRoutes(tag: "v0.12.0", commit: nextCommit).client)
        let refreshed = try await library.checkedReference(for: cached)
        XCTAssertEqual(refreshed.identityKey, base.identityKey)
        XCTAssertTrue(refreshed.originalURL.absoluteString.contains(nextCommit))
        XCTAssertFalse(refreshed.originalURL.absoluteString.contains(Self.endlessSkyCommit))
        XCTAssertEqual(refreshed.catalog?.gitBlobSHA1, base.catalog?.gitBlobSHA1)
        XCTAssertNil(refreshed.cachedLocalPath, "a rolled-forward URL never keeps the old commit's cached file")
    }

    // MARK: Search

    func testCatalogEndlessSkySearchAndCreatorFilter() async throws {
        let (adapter, transport, _) = Self.endlessSkyRoutes()
        let empty = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(empty.total, 11)
        XCTAssertEqual(empty.wallpapers.count, 11)
        XCTAssertEqual(empty.hiddenCount, 26)
        XCTAssertEqual(Set(empty.wallpapers.map(\.wallpaperID)), Set(EndlessSkyFixtures.eligiblePaths))
        XCTAssertEqual(empty.lastPage, 1)
        let second = try await adapter.search(CatalogSearchOptions(query: ""), page: 2, transport: transport)
        XCTAssertTrue(second.wallpapers.isEmpty)

        // Title filter on the filename stem, case-insensitively.
        let flivver = try await adapter.search(CatalogSearchOptions(query: "Flivver"), page: 1, transport: transport)
        XCTAssertEqual(flivver.wallpapers.map(\.wallpaperID), ["flivver crash@2x.png"])
        // Creator filter on the creator ID, in the Portfolios form.
        let korber = CatalogCreator(id: "github.com/wrzlprnft", name: "Maximilian Korber")
        let byKorber = try await adapter.search(CatalogSearchOptions(query: "", creator: korber), page: 1, transport: transport)
        XCTAssertEqual(byKorber.wallpapers.map(\.wallpaperID), ["sagittarius a@2x.png"])
        let unknown = try await adapter.search(
            CatalogSearchOptions(query: "", creator: CatalogCreator(id: "endless-sky:nobody", name: "Nobody")),
            page: 1, transport: transport)
        XCTAssertTrue(unknown.wallpapers.isEmpty)
        let tommaso = try await adapter.search(CatalogSearchOptions(query: "Tommaso"), page: 1, transport: transport)
        XCTAssertEqual(tommaso.wallpapers.count, 6)

        // The reference is honest about what it is: game scene art, no claimed desktop resolution.
        let reference = try XCTUnwrap(empty.wallpapers.first { $0.wallpaperID == "sagittarius a@2x.png" })
        XCTAssertEqual(reference.displayTitle, "sagittarius a@2x")
        XCTAssertEqual(reference.displayCreator, "Maximilian Korber")
        XCTAssertEqual(reference.catalog?.credit, "Maximilian Korber · Endless Sky (CC BY-SA 4.0)")
        XCTAssertEqual(reference.tags, ["game artwork"])
        XCTAssertEqual(reference.license, "CC BY-SA")
        XCTAssertEqual(reference.licenseVersion, "4.0")
        XCTAssertEqual([reference.width, reference.height], [0, 0])
        XCTAssertEqual(reference.originalURL.host, "raw.githubusercontent.com")
        XCTAssertNotNil(reference.originalURL.absoluteString.range(of: #"/[a-f0-9]{40}/"#, options: .regularExpression))
        XCTAssertFalse(reference.originalURL.absoluteString.contains("v0.11.4"))
        XCTAssertNotNil(CatalogLibrary.licensePage(for: reference))
        XCTAssertEqual(reference.originalURL, reference.thumbnailURL)
    }
}

/// Serves one body per route substring, for any request, and hands downloads out as temporary files.
final class EndlessSkyRouteClient: NetworkClient, @unchecked Sendable {
    let routes: [(key: String, body: Data)]
    /// The Content-Type every route reports; an image route sets this to the image's own MIME.
    var mime = "application/json"

    init(routes: [(String, Data)]) {
        self.routes = routes.map { (key: $0.0, body: $0.1) }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        for (key, body) in routes where url.absoluteString.contains(key) {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                         headerFields: ["Content-Type": mime]))
            return (body, response)
        }
        throw RemoteProviderError.invalidResponse
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }

    static func ref(sha: String, type: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["ref": "refs/tags/x", "object": ["sha": sha, "type": type]])
    }

    /// The trimmed Contents listing from the receipts, with named scenes removed or re-identified for a scenario.
    static func scenesBody(removing names: [String] = [], shaOverrides: [String: String] = [:]) -> Data {
        var entries = try! JSONSerialization.jsonObject(with: Data(EndlessSkyFixtures.scenesJSON.utf8)) as! [[String: Any]]
        entries.removeAll { names.contains($0["name"] as? String ?? "") }
        for index in entries.indices {
            if let sha = shaOverrides[entries[index]["name"] as? String ?? ""] {
                entries[index]["sha"] = sha
            }
        }
        return try! JSONSerialization.data(withJSONObject: entries)
    }
}
