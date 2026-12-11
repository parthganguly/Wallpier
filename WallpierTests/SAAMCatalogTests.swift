import Foundation
import XCTest
@testable import Wallpier

extension WallpierTests {
    // MARK: Published record links

    func testSAAMRecordLinkMustBeTheExactPublishedForm() {
        XCTAssertEqual(SAAMCatalog.recordLinkID("https://americanart.si.edu/collections/search/artwork/?id=10004"), 10004)
        XCTAssertEqual(SAAMCatalog.recordLinkID("https://americanart.si.edu/collections/search/artwork/?id=3432"), 3432)
        XCTAssertNil(SAAMCatalog.recordLinkID(nil))
        for rejected in [
            "http://americanart.si.edu/collections/search/artwork/?id=10004",
            "https://americanart.si.edu.example/collections/search/artwork/?id=10004",
            "https://americanart.si.edu/collections/search/other/?id=10004",
            "https://americanart.si.edu/collections/search/artwork/?id=10004&sort=1",
            "https://americanart.si.edu/collections/search/artwork/?id=0",
            "https://americanart.si.edu/collections/search/artwork/?id=-1",
            "https://americanart.si.edu/collections/search/artwork/?id=12x",
            "https://americanart.si.edu/collections/search/artwork/?id=",
            "https://americanart.si.edu/collections/search/artwork/10004",
        ] {
            XCTAssertNil(SAAMCatalog.recordLinkID(rejected), rejected)
        }
    }

    // MARK: Mapping an EDAN record

    private struct EDANFixture {
        var unitCode = "SAAM"
        var type = "edanmdm"
        var metadataAccess: String? = "CC0"
        var mediaType: String? = "Images"
        var mediaAccess: String? = "CC0"
        var idsID = "SAAM-1967.56.27_1"
        var mediaID: String?
        var jpegLabel = "High-resolution JPEG"
        var jpegURL: String?
        var publishedWidth = 3000
        var publishedHeight = 2510
        var dimensions: String? = "3000x2510"
        var thumbResource = true
        var deliveryThumbnail = true
        var deliveryContent = true
        var recordLink: String? = "https://americanart.si.edu/collections/search/artwork/?id=10004"
        var recordID = "saam_1967.56.27"
        var title: String? = "Village Scene"
        var secondImage = false
        var topics: [String]?
    }

    /// A trimmed but faithful copy of the verified evidence record `astra/si-selected.json`
    /// (SAAM 1967.56.27, "Village Scene"), with a knob for each published right the mapping insists on.
    private func edanRecord(_ fixture: EDANFixture = EDANFixture()) throws -> String {
        var resources: [[String: Any]] = [
            ["label": fixture.jpegLabel, "url": fixture.jpegURL ?? "https://ids.si.edu/ids/download?id=\(fixture.idsID).jpg",
             "width": fixture.publishedWidth, "height": fixture.publishedHeight,
             "dimensions": fixture.dimensions as Any? ?? NSNull()],
            ["label": "Screen Image", "url": "https://ids.si.edu/ids/download?id=\(fixture.idsID)_screen"],
        ]
        if fixture.thumbResource {
            resources.append(["label": "Thumbnail Image",
                              "url": "https://ids.si.edu/ids/download?id=\(fixture.idsID)_thumb"])
        }
        var media: [String: Any] = [
            "id": fixture.mediaID ?? "media:\(fixture.idsID)", "type": fixture.mediaType as Any? ?? NSNull(),
            "idsId": fixture.idsID, "usage": ["access": fixture.mediaAccess as Any? ?? NSNull()],
            "width": 7360, "height": 6158,   // the DAMS master's size: bigger, and never the published one
            "resources": resources,
        ]
        if fixture.deliveryThumbnail { media["thumbnail"] = "https://ids.si.edu/ids/deliveryService?id=\(fixture.idsID)" }
        if fixture.deliveryContent { media["content"] = "https://ids.si.edu/ids/deliveryService?id=\(fixture.idsID)" }
        var mediaList = [media]
        if fixture.secondImage {
            let other = "SAAM-1967.56.27_2"
            mediaList.append([
                "id": "media:\(other)", "type": "Images", "idsId": other, "usage": ["access": "CC0"],
                "width": 4000, "height": 3000,
                "resources": [["label": "High-resolution JPEG", "url": "https://ids.si.edu/ids/download?id=\(other).jpg",
                               "width": 4000, "height": 3000, "dimensions": "4000x3000"]],
                "content": "https://ids.si.edu/ids/deliveryService?id=\(other)",
            ])
        }
        var descriptive: [String: Any] = [
            "title": ["label": "Title", "content": fixture.title as Any? ?? NSNull()],
            "record_ID": fixture.recordID, "unit_code": "SAAM", "record_link": fixture.recordLink as Any? ?? NSNull(),
            "online_media": ["media": mediaList, "mediaCount": mediaList.count],
        ]
        if let metadataAccess = fixture.metadataAccess { descriptive["metadata_usage"] = ["access": metadataAccess] }
        var indexed: [String: Any] = ["date": ["1930s", "1860s"], "name": ["Hart, George Overbury \"Pop\""],
                                      "object_type": ["Paintings"], "online_media_type": ["Images"]]
        if let topics = fixture.topics { indexed["topic"] = topics }
        let record: [String: Any] = [
            "id": "ld1-1643381040022-1", "unitCode": fixture.unitCode, "type": fixture.type,
            "content": [
                "freetext": [
                    "date": [["label": "Date", "content": "n.d."]],
                    "name": [["label": "Artist", "content": "George Overbury \"Pop\" Hart, born Cairo, IL 1868-died New York City 1933"],
                             ["label": "Sitter", "content": "Someone Else"]],
                    "creditLine": [["label": "Credit Line", "content": "Smithsonian American Art Museum, Gift of Emil J. Arnold"]],
                    "identifier": [["label": "Object number", "content": "1967.56.27"]],
                    "objectType": [["label": "Type", "content": "Painting"]],
                    "objectRights": [["label": "Restrictions & Rights", "content": "CC0"]],
                    "physicalDescription": [["label": "Medium", "content": "oil on canvas"],
                                            ["label": "Dimensions", "content": "30 x 35 7/8 in. (76.1 x 91.2 cm)"]],
                ],
                "indexedStructured": indexed,
                "descriptiveNonRepeating": descriptive,
            ],
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
    }

    private func saamEntry(_ json: String) -> SAAMCatalog.Entry? {
        guard let record = try? JSONDecoder().decode(SAAMCatalog.EDANRecord.self, from: Data(json.utf8)) else {
            return nil
        }
        return SAAMCatalog.entry(from: record).entry
    }

    func testSAAMEntryKeepsThePublishedJPEGSizeAndTheExactCredit() throws {
        let entry = try XCTUnwrap(saamEntry(try edanRecord()))
        XCTAssertEqual(entry.artworkID, 10004)
        XCTAssertEqual(entry.recordID, "saam_1967.56.27")
        XCTAssertEqual(entry.idsID, "SAAM-1967.56.27_1")
        XCTAssertEqual(entry.title, "Village Scene")
        XCTAssertEqual(entry.makers, ["George Overbury \"Pop\" Hart, born Cairo, IL 1868-died New York City 1933"])
        XCTAssertEqual(entry.credit, "Smithsonian American Art Museum, Gift of Emil J. Arnold")
        XCTAssertEqual(entry.date, "n.d.")
        XCTAssertEqual(entry.decades, ["1930s", "1860s"])
        XCTAssertEqual(entry.types, ["Painting", "Paintings"])
        XCTAssertEqual(entry.medium, "oil on canvas")
        // The published JPEG's own size — never the DAMS master's 7360×6158.
        XCTAssertEqual(entry.width, 3000)
        XCTAssertEqual(entry.height, 2510)
    }

    func testSAAMEntryKeepsThePublishedSubjectHeadingsWithoutChangingQualification() throws {
        let plain = try XCTUnwrap(saamEntry(try edanRecord()))
        XCTAssertNil(plain.topics)
        var withTopics = try XCTUnwrap(saamEntry(try edanRecord(
            EDANFixture(topics: [" Rivers ", "Boats and boating", "Rivers", "  "]))))
        // Verbatim, trimmed, de-duplicated, in source order — and nothing else about the record changes.
        XCTAssertEqual(withTopics.topics, ["Rivers", "Boats and boating"])
        withTopics.topics = nil
        XCTAssertEqual(withTopics, plain)
        // A heading never stands in for a missing right.
        XCTAssertNil(saamEntry(try edanRecord(EDANFixture(metadataAccess: "In Copyright", topics: ["Rivers"]))))
        XCTAssertNil(saamEntry(try edanRecord(EDANFixture(mediaAccess: "Not CC0", topics: ["Rivers"]))))
        // Old bundles (no `t`) still decode, and an entry without headings writes none.
        let json = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("\"t\""))
        XCTAssertEqual(try JSONDecoder().decode(SAAMCatalog.Entry.self, from: json), plain)
        let kept = try XCTUnwrap(saamEntry(try edanRecord(EDANFixture(topics: ["Rivers"]))))
        XCTAssertEqual(try JSONDecoder().decode(SAAMCatalog.Entry.self, from: JSONEncoder().encode(kept)), kept)
    }

    func testSAAMEntryPairsTheFirstPublishedImageWhenSeveralQualify() throws {
        var fixture = EDANFixture()
        fixture.secondImage = true
        let entry = try XCTUnwrap(saamEntry(try edanRecord(fixture)))
        XCTAssertEqual(entry.idsID, "SAAM-1967.56.27_1")
        XCTAssertEqual(entry.width, 3000)
        XCTAssertEqual(entry.height, 2510)
    }

    func testSAAMThumbnailPairAcceptsEitherTheThumbResourceOrTheDeliveryRoute() throws {
        var deliveryOnly = EDANFixture()
        deliveryOnly.thumbResource = false
        XCTAssertNotNil(saamEntry(try edanRecord(deliveryOnly)))
        var resourceOnly = EDANFixture()
        resourceOnly.deliveryThumbnail = false
        resourceOnly.deliveryContent = false
        XCTAssertNotNil(saamEntry(try edanRecord(resourceOnly)))
        var neither = EDANFixture()
        neither.thumbResource = false
        neither.deliveryThumbnail = false
        neither.deliveryContent = false
        XCTAssertNil(saamEntry(try edanRecord(neither)))
    }

    func testSAAMEntryFailsClosedWithoutEveryPublishedRight() throws {
        func denied(_ change: (inout EDANFixture) -> Void, line: UInt = #line) throws {
            var fixture = EDANFixture()
            change(&fixture)
            XCTAssertNil(saamEntry(try edanRecord(fixture)), "a record without this published right must be left out", line: line)
        }
        try denied { $0.unitCode = "CHNDM" }
        try denied { $0.type = "component" }
        try denied { $0.metadataAccess = "In Copyright" }
        try denied { $0.metadataAccess = nil }
        try denied { $0.mediaType = "Video" }
        try denied { $0.mediaAccess = "CC BY" }
        try denied { $0.mediaAccess = nil }   // per-media explicit CC0, not CC0 metadata alone
        try denied { $0.mediaID = "media:SAAM-9999.99.999_1" }
        try denied { $0.jpegLabel = "Screen Image" }
        try denied { $0.jpegURL = "https://ids.si.edu/ids/download?id=SAAM-1967.56.27_9.jpg" }
        try denied { $0.jpegURL = "http://ids.si.edu/ids/download?id=SAAM-1967.56.27_1.jpg" }
        try denied { $0.jpegURL = "https://ids.si.edu/ids/download?id=SAAM-1967.56.27_1.jpg&foo=1" }
        try denied { $0.publishedWidth = 0 }
        try denied { $0.publishedHeight = -1 }
        try denied { $0.dimensions = "7360x6158" }
        try denied { $0.recordLink = "https://americanart.si.edu/collections/search/artwork/?id=10004&x=1" }
        try denied { $0.recordLink = "https://americanart.si.edu/collections/search/artwork/?id=0" }
        try denied { $0.recordLink = nil }
        try denied { $0.recordID = "" }
        try denied { $0.title = nil }
        // An idsId outside the published SAAM-… shape never reaches a mirror or delivery URL.
        try denied { $0.idsID = "../escape" }
        try denied { $0.idsID = "CHNDM-1967.56.27_1" }
    }

    // MARK: Bundle compression

    func testSAAMBundleCompressionRoundTripsAndFailsClosed() throws {
        let original = Data("{\"records\":[{\"title\":\"Village Scene\"}]}".utf8)
        let compressed = try SAAMCatalog.compress(original)
        XCTAssertEqual(try SAAMCatalog.decompress(compressed), original)
        // The 8-byte big-endian header carries the uncompressed length.
        let expected = withUnsafeBytes(of: UInt64(original.count).bigEndian) { Data($0) }
        XCTAssertEqual(compressed.prefix(8), expected)
        for corrupted in [Data(compressed.prefix(8)),
                          Data([0xFF]) + compressed.dropFirst(),
                          compressed.prefix(6)] {
            XCTAssertThrowsError(try SAAMCatalog.decompress(Data(corrupted)))
        }
    }

    // MARK: The generator, against a synthetic verified snapshot

    private struct FixtureShard {
        var name: String
        var records: [String]
    }

    @discardableResult
    private func writeSnapshotFixture(shards: [FixtureShard],
                                      lastModified: String = "Mon, 30 Nov 2026 08:23:14 GMT") throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("saam-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("shards"),
                                                withIntermediateDirectories: true)
        var shardEntries: [[String: Any]] = []
        var listed: [String] = []
        for shard in shards {
            let data = Data((shard.records.joined(separator: "\n") + "\n").utf8)
            try data.write(to: directory.appendingPathComponent("shards").appendingPathComponent(shard.name))
            shardEntries.append(["url": SAAMCatalog.originPrefix + shard.name, "size": data.count,
                                 "sha256": SAAMCatalog.sha256Hex(data)])
            listed.append(SAAMCatalog.originPrefix + shard.name)
        }
        let snapshot: [String: Any] = ["index": SAAMCatalog.indexURL,
                                       "headers": ["Last-Modified": lastModified], "shards": shardEntries]
        try JSONSerialization.data(withJSONObject: snapshot).write(to: directory.appendingPathComponent("snapshot.json"))
        try Data((listed.joined(separator: "\n") + "\n").utf8).write(to: directory.appendingPathComponent("index.txt"))
        return directory
    }

    func testSAAMGeneratorVerifiesShardsAndMapsTheCorpusDeterministically() throws {
        let directory = try writeSnapshotFixture(shards: [
            FixtureShard(name: "00.txt", records: [try edanRecord()]),
            FixtureShard(name: "01.txt", records: [
                try edanRecord(EDANFixture(metadataAccess: "In Copyright")),
                try edanRecord(EDANFixture(idsID: "SAAM-1983.83.260_1", publishedWidth: 2656, publishedHeight: 1724,
                                           dimensions: "2656x1724",
                                           recordLink: "https://americanart.si.edu/collections/search/artwork/?id=3432",
                                           recordID: "saam_1983.83.260", title: "Up River from Bacharach, Rhine")),
            ]),
        ])
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try SAAMCatalog.generate(snapshotDirectory: directory)
        XCTAssertEqual(first.bundle.records.count, 2)
        XCTAssertEqual(first.bundle.snapshotDate, "2026-11-30")
        XCTAssertEqual(first.bundle.shardCount, 2)
        XCTAssertEqual(first.bundle.records.map { $0.artworkID }, [3432, 10004])
        XCTAssertEqual(first.summary.records, 3)
        XCTAssertEqual(first.summary.notCC0, 1)
        XCTAssertEqual(first.summary.entries, 2)
        let decoded = try SAAMCatalog.decodeBundle(first.payload)
        XCTAssertEqual(decoded, first.bundle)
        // The run is deterministic: the same snapshot yields byte-identical output.
        let second = try SAAMCatalog.generate(snapshotDirectory: directory)
        XCTAssertEqual(second.payload, first.payload)
    }

    func testSAAMGeneratorFailsClosedOnEveryUnverifiedDetail() throws {
        let goodShards = [
            FixtureShard(name: "00.txt", records: [try edanRecord()]),
            FixtureShard(name: "01.txt", records: ["{\"id\":\"x\",\"unitCode\":\"SAAM\",\"type\":\"edanmdm\"}"]),
        ]
        func tampered(_ change: @escaping (URL) throws -> Void, line: UInt = #line) throws {
            let directory = try writeSnapshotFixture(shards: goodShards)
            defer { try? FileManager.default.removeItem(at: directory) }
            try change(directory)
            XCTAssertThrowsError(try SAAMCatalog.generate(snapshotDirectory: directory),
                                 "the unverified detail must stop the generator", line: line)
        }
        // A shard whose bytes no longer match the recorded digest stops the generator.
        try tampered { directory in
            let path = directory.appendingPathComponent("shards/01.txt")
            let flipped = try Data(contentsOf: path).map { $0 == UInt8(ascii: "{") ? UInt8(ascii: " ") : $0 }
            try Data(flipped).write(to: path)
        }
        // A digest or size recorded for different bytes stops it too.
        try tampered { directory in
            try Self.rewriteSnapshot(at: directory) { shards in shards[0]["sha256"] = String(repeating: "0", count: 64) }
        }
        try tampered { directory in
            try Self.rewriteSnapshot(at: directory) { shards in shards[1]["size"] = (shards[1]["size"] as? Int ?? 0) + 1 }
        }
        // A shard outside the SAAM origin, a repeated name and a gap in the sequence each stop it.
        try tampered { directory in
            try Self.rewriteSnapshot(at: directory) { shards in
                shards[1]["url"] = "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/metadata/edan/chndm/01.txt"
            }
        }
        try tampered { directory in
            try Self.rewriteSnapshot(at: directory) { shards in shards.append(shards[0]) }
        }
        try tampered { directory in
            try Self.rewriteSnapshot(at: directory) { shards in shards[1]["url"] = SAAMCatalog.originPrefix + "02.txt" }
        }
        // A mismatched index.txt listing stops it.
        try tampered { directory in
            try Data("https://example.org/01.txt\n".utf8).write(to: directory.appendingPathComponent("index.txt"))
        }
        // The snapshot date must be parseable, and malformed JSON in a shard stops the generator.
        let badDate = try writeSnapshotFixture(shards: goodShards, lastModified: "not a date")
        defer { try? FileManager.default.removeItem(at: badDate) }
        XCTAssertThrowsError(try SAAMCatalog.generate(snapshotDirectory: badDate))
        let malformed = try writeSnapshotFixture(shards: [
            FixtureShard(name: "00.txt", records: [try edanRecord()]),
            FixtureShard(name: "01.txt", records: ["{not json"]),
        ])
        defer { try? FileManager.default.removeItem(at: malformed) }
        XCTAssertThrowsError(try SAAMCatalog.generate(snapshotDirectory: malformed))
    }

    private static func rewriteSnapshot(at directory: URL, _ change: (inout [[String: Any]]) -> Void) throws {
        let url = directory.appendingPathComponent("snapshot.json")
        var snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var shards = snapshot["shards"] as! [[String: Any]]
        change(&shards)
        snapshot["shards"] = shards
        try JSONSerialization.data(withJSONObject: snapshot).write(to: url)
    }

    // MARK: The bundled snapshot and the adapter

    private var bundled: SAAMCatalog.Catalogue { get throws {
        try XCTUnwrap(SAAMCatalogAdapter.bundledCatalogue, "the verified snapshot bundle must ship with the app")
    } }

    func testSAAMBundledSnapshotMatchesTheVerifiedEvidence() throws {
        let catalogue = try bundled
        XCTAssertEqual(catalogue.unitCode, "SAAM")
        XCTAssertEqual(catalogue.source, "Smithsonian American Art Museum")
        XCTAssertEqual(catalogue.index, SAAMCatalog.indexURL)
        XCTAssertEqual(catalogue.snapshotDate, "2026-11-30")
        XCTAssertEqual(catalogue.shardCount, 256)
        XCTAssertEqual(catalogue.sourceBytes, 52_435_119)
        XCTAssertEqual(catalogue.records.count, 13_013)
        // Distinct collection objects can explicitly share the same digitization of a group.
        var artworkIDs = Set<Int>()
        var mediaDimensions: [String: [Int]] = [:]
        var oversizedArtworkIDs = Set<Int>()
        let adapter = SAAMCatalogAdapter(bundle: catalogue)
        for entry in catalogue.records {
            XCTAssertTrue(entry.artworkID > 0)
            XCTAssertTrue(SAAMCatalog.isValidIDsID(entry.idsID))
            XCTAssertFalse(entry.title.isEmpty)
            if let credit = entry.credit { XCTAssertFalse(credit.isEmpty) }
            XCTAssertTrue((1...16_384).contains(entry.width))
            XCTAssertTrue((1...16_384).contains(entry.height))
            XCTAssertTrue(artworkIDs.insert(entry.artworkID).inserted, "\(entry.artworkID)")
            let dimensions = [entry.width, entry.height]
            XCTAssertEqual(mediaDimensions[entry.idsID, default: dimensions], dimensions, entry.idsID)
            mediaDimensions[entry.idsID] = dimensions
            if entry.width * entry.height > CatalogLibrary.maximumImagePixels {
                oversizedArtworkIDs.insert(entry.artworkID)
                let reference = try XCTUnwrap(SAAMCatalogAdapter.reference(for: entry))
                XCTAssertEqual(reference.catalog?.browseOnly, true)
                XCTAssertFalse(adapter.allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true))
                XCTAssertTrue(adapter.allowsPage(reference.sourcePageURL, id: reference.wallpaperID))
            }
        }
        XCTAssertEqual(oversizedArtworkIDs, [73900, 114097, 121003, 122794])
        // The independently verified examples (sol/smithsonian/analysis.json) are in the bundle, at their
        // published sizes — and Village Scene (astra/si-selected.json) is the exact verified record.
        func entry(_ artworkID: Int) -> SAAMCatalog.Entry? { catalogue.records.first { $0.artworkID == artworkID } }
        let village = try XCTUnwrap(entry(10004))
        XCTAssertEqual(village.idsID, "SAAM-1967.56.27_1")
        XCTAssertEqual(village.width, 3000)
        XCTAssertEqual(village.height, 2510)
        XCTAssertEqual(village.title, "Village Scene")
        XCTAssertEqual(village.credit, "Smithsonian American Art Museum, Gift of Emil J. Arnold")
        let upRiver = try XCTUnwrap(entry(3432))
        XCTAssertEqual(upRiver.idsID, "SAAM-1983.83.260_1")
        XCTAssertEqual(upRiver.width, 2656)
        XCTAssertEqual(upRiver.height, 1724)
        let writingSet = try XCTUnwrap(entry(31131))
        XCTAssertEqual(writingSet.idsID, "SAAM-1929.8.549_1")
        XCTAssertEqual(writingSet.width, 3000)
        XCTAssertEqual(writingSet.height, 1658)
        let hercules = try XCTUnwrap(entry(29826))
        XCTAssertEqual(hercules.idsID, "SAAM-1929.8.244_1")
        XCTAssertEqual(hercules.width, 2359)
        XCTAssertEqual(hercules.height, 3000)
    }

    func testSAAMAdapterSearchesTheBundledSnapshotOnly() async throws {
        let adapter = SAAMCatalogAdapter(bundle: try bundled)
        let transport = CatalogTransport(hosts: adapter.hosts)
        // Title, exact named maker, medium and type, all against the bundled dated snapshot.
        let village = try await adapter.search(CatalogSearchOptions(query: "Village Scene"), page: 1, transport: transport)
        XCTAssertTrue(village.wallpapers.contains { $0.wallpaperID == "10004" })
        let maker = try await adapter.search(
            CatalogSearchOptions(query: "",
                                 creator: CatalogCreator(id: "x",
                                                         name: "George Overbury \"Pop\" Hart, born Cairo, IL 1868-died New York City 1933")),
            page: 1, transport: transport)
        XCTAssertTrue(maker.wallpapers.contains { $0.wallpaperID == "10004" })
        XCTAssertFalse(maker.wallpapers.contains { $0.wallpaperID == "3432" })
        let oils = try await adapter.search(CatalogSearchOptions(query: "Village Scene oil on canvas"), page: 1, transport: transport)
        XCTAssertTrue(oils.wallpapers.contains { $0.wallpaperID == "10004" })
        let paintings = try await adapter.search(CatalogSearchOptions(query: "Village Scene Painting"), page: 1, transport: transport)
        XCTAssertTrue(paintings.wallpapers.contains { $0.wallpaperID == "10004" })
        let decades = try await adapter.search(CatalogSearchOptions(query: "Village Scene 1930s"), page: 1, transport: transport)
        XCTAssertTrue(decades.wallpapers.contains { $0.wallpaperID == "10004" })
        // Paging over the whole bundled snapshot.
        let first = try await adapter.search(CatalogSearchOptions(query: ""), page: 1, transport: transport)
        XCTAssertEqual(first.wallpapers.count, SAAMCatalogAdapter.pageSize)
        XCTAssertEqual(first.total, 13_013)
        XCTAssertEqual(first.lastPage, (13_013 + SAAMCatalogAdapter.pageSize - 1) / SAAMCatalogAdapter.pageSize)
        let last = try await adapter.search(CatalogSearchOptions(query: ""), page: first.lastPage, transport: transport)
        XCTAssertEqual(last.wallpapers.count, 13_013 - (first.lastPage - 1) * SAAMCatalogAdapter.pageSize)
        let beyond = try await adapter.search(CatalogSearchOptions(query: ""), page: first.lastPage + 100, transport: transport)
        XCTAssertEqual(beyond.currentPage, first.lastPage)
        let nothing = try await adapter.search(CatalogSearchOptions(query: "no-such-thing-xyzzy"), page: 1, transport: transport)
        XCTAssertTrue(nothing.wallpapers.isEmpty)
        XCTAssertEqual(nothing.total, 0)
    }

    // MARK: Subject discovery

    private func subjectEntry(_ id: Int, _ title: String, _ topics: [String]?) -> SAAMCatalog.Entry {
        SAAMCatalog.Entry(artworkID: id, recordID: "saam_\(id)", idsID: "SAAM-\(id)_1", title: title, makers: [],
                          credit: nil, date: nil, decades: [], types: [], medium: nil, width: 10, height: 10, topics: topics)
    }

    func testSAAMSubjectHeadingsMatchWholeWordsOnlyAndRankBelowDirectMatches() {
        let oak = subjectEntry(1, "Oak Tree", nil)
        let quiet = subjectEntry(2, "Quiet", ["Trees", "Landscapes"])
        let streetLife = subjectEntry(3, "Street Life", ["Streets"])
        let ponts = subjectEntry(4, "Les Deux Ponts", ["Streets", "Stairs"])
        // A title word is best, a heading word next, a bare fragment last; `tree` is never `Streets`.
        XCTAssertEqual([oak, quiet, streetLife, ponts].map { $0.rank(["tree"].map(SAAMCatalog.SearchWord.init)) }, [0, 1, 2, nil])
        XCTAssertEqual([oak, quiet, streetLife, ponts].map { $0.rank(["street"].map(SAAMCatalog.SearchWord.init)) }, [nil, nil, 0, 1])
        XCTAssertEqual(quiet.rank(["TREE"].map(SAAMCatalog.SearchWord.init)), 1)
        // Plain plurals and the words inside a multi-word heading, nothing less.
        let boats = subjectEntry(5, "River", ["Boats and boating"])
        XCTAssertEqual(boats.rank(["boat"].map(SAAMCatalog.SearchWord.init)), 1)
        XCTAssertEqual(boats.rank(["boating"].map(SAAMCatalog.SearchWord.init)), 1)
        XCTAssertNil(boats.rank(["boa"].map(SAAMCatalog.SearchWord.init)))
        XCTAssertNil(boats.rank(["boating", "tree"].map(SAAMCatalog.SearchWord.init)))
        // Every word must match somewhere: the title supplies one, a heading the other.
        XCTAssertEqual(boats.rank(["river", "boat"].map(SAAMCatalog.SearchWord.init)), 1)
        XCTAssertEqual(boats.rank(["river"].map(SAAMCatalog.SearchWord.init)), 0)
        // Short words and multi-word tokens never reach a heading.
        let mice = subjectEntry(6, "Quiet", ["Of mice", "Bible, N.T."])
        XCTAssertNil(mice.rank(["of"].map(SAAMCatalog.SearchWord.init)))
        XCTAssertNil(mice.rank(["n.t."].map(SAAMCatalog.SearchWord.init)))
        XCTAssertNil(subjectEntry(7, "Quiet", nil).rank(["trees"].map(SAAMCatalog.SearchWord.init)))
    }

    func testSAAMBundledSubjectsAreDiscoverableAfterTheDirectMatches() async throws {
        let catalogue = try bundled
        XCTAssertEqual(catalogue.records.filter { $0.topics != nil }.count, 12_069)
        // The independently measured effect of the museum's own headings on a few ordinary words.
        func total(_ query: String) -> Int {
            let tokens = query.split(separator: " ").map(String.init)
            return catalogue.records.filter { $0.rank(tokens.map(SAAMCatalog.SearchWord.init)) != nil }.count
        }
        XCTAssertEqual(total("landscape"), 3_646)
        XCTAssertEqual(total("river"), 571)
        XCTAssertEqual(total("tree"), 538)
        XCTAssertEqual(total("waterfall"), 81)
        XCTAssertEqual(total("wpxqz777unicorn"), 0)
        // Nothing the title/maker/type/medium/date search found before is lost, and its answers don't grow.
        for query in ["Village Scene", "Childe Hassam", "oil on canvas", "1930s", "river", "tree", "flower"] {
            let tokens = query.split(separator: " ").map(String.init)
            XCTAssertFalse(catalogue.records.contains { entry in
                tokens.allSatisfy { entry.matches($0) } && entry.rank(tokens.map(SAAMCatalog.SearchWord.init)) == nil
            }, query)
        }
        XCTAssertEqual(total("Village Scene"), 6)
        XCTAssertEqual(total("Childe Hassam"), 37)
        // Real discovery: Bierstadt's waterfall has no "waterfall" in its title, maker, type or medium.
        let sierra = try XCTUnwrap(catalogue.records.first { $0.artworkID == 2059 })
        XCTAssertFalse(sierra.matches("waterfall"))
        XCTAssertEqual(sierra.rank(["waterfall"].map(SAAMCatalog.SearchWord.init)), 1)
        // Streets are not trees; a title that merely contains "Street" stays, but last.
        let ponts = try XCTUnwrap(catalogue.records.first { $0.artworkID == 126 })
        XCTAssertTrue(ponts.topics?.contains("Streets") == true)
        XCTAssertNil(ponts.rank(["tree"].map(SAAMCatalog.SearchWord.init)))
        XCTAssertEqual(try XCTUnwrap(catalogue.records.first { $0.artworkID == 1347 }).rank(["tree"].map(SAAMCatalog.SearchWord.init)), 2)
        XCTAssertEqual(try XCTUnwrap(catalogue.records.first { $0.artworkID == 799 }).rank(["tree"].map(SAAMCatalog.SearchWord.init)), 1)

        // The adapter serves exactly that order: direct matches, then heading matches, then fragments, each by artwork ID.
        let adapter = SAAMCatalogAdapter(bundle: catalogue)
        let transport = CatalogTransport(hosts: adapter.hosts)
        let expected = catalogue.records.compactMap { entry in entry.rank(["waterfall"].map(SAAMCatalog.SearchWord.init)).map { ($0, entry.artworkID) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { String($0.1) }
        var served: [String] = []
        for page in 1...2 {
            let result = try await adapter.search(CatalogSearchOptions(query: "waterfall"), page: page, transport: transport)
            XCTAssertEqual(result.total, 81)
            served += result.wallpapers.map { $0.wallpaperID }
        }
        XCTAssertEqual(served, expected)
        XCTAssertEqual(catalogue.records.filter { $0.rank(["waterfall"].map(SAAMCatalog.SearchWord.init)) == 0 }.count, 3)
        XCTAssertEqual(Array(served.prefix(3)), catalogue.records.filter { $0.rank(["waterfall"].map(SAAMCatalog.SearchWord.init)) == 0 }.map { String($0.artworkID) })
        // A named maker still narrows first: only that maker's works whose headings or direct fields match.
        let maker = "George Overbury \"Pop\" Hart, born Cairo, IL 1868-died New York City 1933"
        let narrowed = try await adapter.search(
            CatalogSearchOptions(query: "river", creator: CatalogCreator(id: "x", name: maker)), page: 1, transport: transport)
        XCTAssertEqual(narrowed.total, catalogue.records.filter { $0.makers.contains(maker) && $0.rank(["river"].map(SAAMCatalog.SearchWord.init)) != nil }.count)
        XCTAssertTrue(narrowed.total > 0)
    }

    func testSAAMAdapterAllowlistsExactRoutesOnly() async throws {
        let adapter = SAAMCatalogAdapter(bundle: try bundled)
        let transport = CatalogTransport(hosts: adapter.hosts)
        let village = try XCTUnwrap(adapter.catalogue?.records.first { $0.artworkID == 10004 })
        let reference = try XCTUnwrap(SAAMCatalogAdapter.reference(for: village))
        let idsID = village.idsID
        let mirror = try XCTUnwrap(URL(string: "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/media/saam/\(idsID).jpg"))
        let thumb = try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=\(idsID)&max=640"))
        let large = try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=\(idsID)&max=1280"))
        // The published mirror path is the one direct download; it never masquerades as the DAMS original.
        XCTAssertTrue(adapter.allowsMedia(mirror, id: "10004", original: true))
        XCTAssertFalse(adapter.allowsMedia(mirror, id: "10004", original: false))
        XCTAssertFalse(adapter.allowsMedia(large, id: "10004", original: true))
        XCTAssertFalse(adapter.allowsMedia(thumb, id: "10004", original: true))
        // Thumbnails are exactly the official delivery-service routes at the documented maxima.
        XCTAssertTrue(adapter.allowsMedia(thumb, id: "10004", original: false))
        XCTAssertTrue(adapter.allowsMedia(large, id: "10004", original: false))
        for rejected in [
            try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=\(idsID)&max=2048")),
            try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=\(idsID)&max=640&x=1")),
            try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=\(idsID)")),
            try XCTUnwrap(URL(string: "https://ids.si.edu/ids/deliveryService?id=SAAM-9999.99.999_1&max=640")),
            try XCTUnwrap(URL(string: "https://ids.si.edu/ids/download?id=\(idsID).jpg")),
            try XCTUnwrap(URL(string: "http://ids.si.edu/ids/deliveryService?id=\(idsID)&max=640")),
            try XCTUnwrap(URL(string: "https://example.org/media/saam/\(idsID).jpg")),
            try XCTUnwrap(URL(string: "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/media/chndm/\(idsID).jpg")),
            try XCTUnwrap(URL(string: "https://smithsonian-open-access.s3-us-west-2.amazonaws.com/media/saam/\(idsID).tif")),
        ] {
            XCTAssertFalse(adapter.allowsMedia(rejected, id: "10004", original: true), rejected.absoluteString)
            XCTAssertFalse(adapter.allowsMedia(rejected, id: "10004", original: false), rejected.absoluteString)
        }
        // A mirror path is only ever allowed for its own record's idsId.
        XCTAssertFalse(adapter.allowsMedia(mirror, id: "3432", original: true))
        // The page is exactly the published record link of a work in the corpus.
        let page = try XCTUnwrap(URL(string: "https://americanart.si.edu/collections/search/artwork/?id=10004"))
        XCTAssertTrue(adapter.allowsPage(page, id: "10004"))
        XCTAssertFalse(adapter.allowsPage(page, id: "3432"))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: "https://americanart.si.edu/collections/search/artwork/?id=10004&x=1")), id: "10004"))
        XCTAssertFalse(adapter.allowsPage(try XCTUnwrap(URL(string: "http://americanart.si.edu/collections/search/artwork/?id=10004")), id: "10004"))
        XCTAssertFalse(adapter.allowsPage(page, id: "99999999"))
        XCTAssertFalse(adapter.allowsPage(page, id: "0"))
        // Refresh returns the same published record, and Wallpier's catalog rules accept it end to end.
        let refreshed = try await adapter.refresh(reference, transport: transport)
        XCTAssertEqual(refreshed, reference)
        XCTAssertNil(reference.useRestriction)
        XCTAssertTrue(CatalogLibrary.canUse(reference))
        XCTAssertEqual(CatalogLibrary.sourcePage(for: reference), page)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: false), thumb)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: true), large)
        XCTAssertTrue(CatalogLibrary.isMediaHost(mirror))
        XCTAssertTrue(CatalogLibrary.isMediaHost(thumb))
    }
}
