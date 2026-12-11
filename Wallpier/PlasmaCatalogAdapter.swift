import Foundation

/// KDE's last reviewed JPEG/PNG snapshot before its repository moved to JPEG XL.
struct PlasmaCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .plasma
    let endpoint = URL(string: "https://github.com/KDE/plasma-workspace-wallpapers")!
    let hosts: Set<String> = [Self.mediaHost]

    static let mediaHost = "raw.githubusercontent.com"
    private static let repository = "KDE/plasma-workspace-wallpapers"
    static let snapshotRevision = "b9f8e1df00204fb51463e44388fe6bf0a5618584"
    // The old adapter put the Git tree SHA in raw URLs. This exact tree is a verified alias
    // for the pinned commit below. A different older tree cannot resolve to different bytes.
    private static let legacyTree = "d3cce90f346c195853314572f5ca2d2026423975"
    private static let rawRoot = "https://\(mediaHost)/\(repository)"
    private static let pageRoot = "https://github.com/\(repository)/tree"

    struct Rendition {
        let filename: String
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String

        var mime: String { filename.hasSuffix(".png") ? "image/png" : "image/jpeg" }
    }

    private struct Work {
        let id: String
        let title: String
        let credit: String
        let license: String
        let preview: Rendition
        let original: Rendition

        func mediaURL(_ original: Bool, revision: String = PlasmaCatalogAdapter.snapshotRevision) -> URL {
            let file = original ? "images/\(self.original.filename)" : preview.filename
            return URL(string: "\(PlasmaCatalogAdapter.rawRoot)/\(revision)/\(id)/contents/\(file)")!
        }

        func sourceURL(revision: String = PlasmaCatalogAdapter.snapshotRevision) -> URL {
            URL(string: "\(PlasmaCatalogAdapter.pageRoot)/\(revision)/\(id)")!
        }

        var reference: WallpaperReference? {
            guard let rights = License(license) else { return nil }
            let thumbnail = mediaURL(false)
            return WallpaperReference(
                providerIdentifier: RemoteProviderID.plasma.rawValue, wallpaperID: id,
                sourcePageURL: sourceURL(), originalURL: mediaURL(true), previewURL: thumbnail, thumbnailURL: thumbnail,
                width: original.width, height: original.height, uploader: credit, tags: [], cachedLocalPath: nil,
                title: title, license: rights.name, licenseVersion: rights.version, licenseURL: rights.url,
                catalog: CatalogRecord(credit: credit)
            )
        }
    }

    private static let catalogue = archive.compactMap(\.reference).sorted {
        $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        try Task.checkCancellation()
        let query = options.trimmedQuery
        let matches = Self.catalogue.filter { item in
            query.isEmpty || [item.title, item.uploader, item.wallpaperID].compactMap { $0 }.contains {
                $0.localizedStandardContains(query)
            }
        }
        let size = 20
        let currentPage = max(1, page)
        let lastPage = max(1, (matches.count + size - 1) / size)
        let rows = currentPage <= lastPage ? Array(matches.dropFirst((currentPage - 1) * size).prefix(size)) : []
        return RemoteSearchPage(wallpapers: rows, currentPage: currentPage, lastPage: lastPage, total: matches.count,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        try Task.checkCancellation()
        guard reference.providerIdentifier == id.rawValue, let work = Self.work(reference.wallpaperID),
              [Self.snapshotRevision, Self.legacyTree].contains(where: { revision in
                  reference.sourcePageURL.absoluteString == work.sourceURL(revision: revision).absoluteString
                      && reference.originalURL.absoluteString == work.mediaURL(true, revision: revision).absoluteString
                      && reference.previewURL.absoluteString == work.mediaURL(false, revision: revision).absoluteString
              }), let checked = work.reference else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return checked
    }

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let work = Self.work(id) else { return false }
        return [Self.snapshotRevision, Self.legacyTree].contains {
            url.absoluteString == work.mediaURL(original, revision: $0).absoluteString
        }
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let work = Self.work(id) else { return false }
        return [Self.snapshotRevision, Self.legacyTree].contains {
            url.absoluteString == work.sourceURL(revision: $0).absoluteString
        }
    }

    static func ownsMediaPath(_ url: URL) -> Bool {
        url.host?.lowercased() == mediaHost && url.path.hasPrefix("/\(repository)/")
    }

    static func reviewedPreview(for url: URL) -> (url: URL, pin: Rendition)? {
        let parts = url.pathComponents
        guard ownsMediaPath(url), parts.count == 7, let work = work(parts[4]) else { return nil }
        let canonical = work.mediaURL(false)
        guard url.absoluteString == canonical.absoluteString
            || url.absoluteString == work.mediaURL(false, revision: legacyTree).absoluteString else { return nil }
        return (canonical, work.preview)
    }

    func expectedSHA256(for id: String) -> String? { Self.work(id)?.original.sha256 }
    func expectedByteCount(for id: String) -> Int64? { Self.work(id)?.original.bytes }

    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        guard let work = Self.work(reference.wallpaperID),
              reference.originalURL.absoluteString == work.mediaURL(true).absoluteString,
              response.mimeType?.lowercased() == work.original.mime,
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == work.original.bytes else {
            throw RemoteProviderError.mediaRejected
        }
    }

    private static func work(_ id: String) -> Work? { archive.first { $0.id == id } }

    // Metadata and byte pins from each package's KPlugin record and actual publisher images.
    // No image bytes are bundled. Do not add a record based on a directory listing alone.
    private static let archive: [Work] = [
        Work(id: "Altai", title: "Altai", credit: "Alesya Khoteeva", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 440, height: 247, bytes: 71_853,
                                  sha256: "c083cc0202b46122cdd25b1c38d8736dd068ccb11abf19ef50fbd5dd2b5868c3"),
             original: Rendition(filename: "5120x2880.png", width: 5120, height: 2880, bytes: 3_723_155,
                                   sha256: "43427a48cb43556a65ba583b3ebc98cfc89419c83723635543ff4c973c488eda")),
        Work(id: "Autumn", title: "Autumn 5.5", credit: "RJ Quiralta", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 34_275,
                                  sha256: "b0e4a8aa55a6eb8df0a2be6de9fc099cdfefcf5e0a854647b340a24d8466eea7"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 744_777,
                                   sha256: "dfded25df13f5c2dfee68cafb23f69c3efb32b8a6931d82ebbe42de9810dd1e4")),
        Work(id: "BytheWater", title: "By the water", credit: "Maciej Wiklo", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 51_517,
                                  sha256: "b0608b1b4b31f64d1a2994ca8d49d8a14ad792dee69808cdb52953b48a034442"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 480_748,
                                   sha256: "cf8947583a16d80b83851420f14a15ebea080e7babb9c7cc4cc08b2bfd1e72b6")),
        Work(id: "Canopee", title: "Canopée", credit: "Ken Vermette", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 88_786,
                                  sha256: "2ff0316bd179b62a5ba2d8ab01a3cbe46fe124957ec06f006d87ddcf80ab4fee"),
             original: Rendition(filename: "3840x2160.png", width: 3840, height: 2160, bytes: 5_920_330,
                                   sha256: "c74a78811f90f56eb5346fb40b34499723fe10091d005948d0b1446a17736f30")),
        Work(id: "Cascade", title: "Cascade", credit: "Ken Vermette", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 76_167,
                                  sha256: "7608cee42c80a14dd60b545c2f782e487fe420b5df7bef6fdfa5e5e426a73778"),
             original: Rendition(filename: "3840x2160.png", width: 3840, height: 2160, bytes: 2_128_862,
                                   sha256: "ca176e561873f3f2c58857f7b0e61c6f6f79add28ad24a4622fa45129551856a")),
        Work(id: "Cluster", title: "Cluster", credit: "Ken Vermette", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 80_846,
                                  sha256: "5e95567c2f1c45d99e19d81e2a12b1042a24265b148d4f528f81e13feec6ae79"),
             original: Rendition(filename: "3840x2160.png", width: 3840, height: 2160, bytes: 3_878_885,
                                   sha256: "d0fddf66e7525117ba6f71a26875baa6ec4f68194c655f21726728620a92f274")),
        Work(id: "ColdRipple", title: "Cold Ripple", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 20_940,
                                  sha256: "f7b0bac8c7a2baa6928fd0d267db05ffb1d88820bf33e4af23f26c847b81386f"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 526_600,
                                   sha256: "05bef6722fc0ed81292cceb3ed026c38d17e510f3c84be7d68610c2b1a723c3f")),
        Work(id: "ColorfulCups", title: "Colorful Cups", credit: "Dmitri Popov", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 91_750,
                                  sha256: "00470da2c90b24c40241cca43639f0d9c2447c2775b1de8b01c5fa41f4a124f3"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 698_472,
                                   sha256: "6e0f3a72feb5a4a9fec191b77e34874c3c69e2d93040deb3f07773e73385023d")),
        Work(id: "DarkestHour", title: "Darkest Hour", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 15_935,
                                  sha256: "65e62a61bf37b31bb8cab228d92c28a2ad244141065a9c72be7b8ae9660dfd7a"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 318_080,
                                   sha256: "8e3703fae3a3c217b1fc2b399b706cd3720584268d071ba153e4809daa55f1ce")),
        Work(id: "Elarun", title: "Elarun", credit: "Nuno Pinheiro", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 18_063,
                                  sha256: "527c72f8831b68e07f4d0ae67ecc6d1e12ffb6cd73600a18886ebc493d0157e2"),
             original: Rendition(filename: "2560x1600.png", width: 2560, height: 1600, bytes: 1_048_284,
                                   sha256: "53d17a4af75286df12578fcb65f2dbf2e8f4dd4de4a0b988a3a70ef16a779f60")),
        Work(id: "EveningGlow", title: "Evening Glow", credit: "Ian Hex", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 25_106,
                                  sha256: "25886bbac2245ac3684915bb12ea40fe42c576386f7a75a72df750b23fc83eca"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 632_699,
                                   sha256: "586682dcb362b9f620068f10138f87d0d3649939aef238adc5807cb951976a7a")),
        Work(id: "FallenLeaf", title: "Fallen Leaf", credit: "Martin Klapetek", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 19_968,
                                  sha256: "19a41bf9dae4aeaba67fc6c3ec5a5522c66d649b5134985e71ff3b22280281d6"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 543_137,
                                   sha256: "95603a6560c7e8d50e0e03b3f4adbe39c5258c72528e74e4ecaea1daf4e499de")),
        Work(id: "Flow", title: "Flow", credit: "Sandra Smukaste", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 225, bytes: 62_456,
                                  sha256: "61a5e72ba49a3c9d784eaff882db1d2c80e2e987baaf0dc13015b87fb53318ec"),
             original: Rendition(filename: "5120x2880.jpg", width: 5120, height: 2880, bytes: 3_907_925,
                                   sha256: "b2f1fbe9ebf772fed224de83ee4159cc3735c633a88cc42f8f45d49ccd12efc3")),
        Work(id: "FlyingKonqui", title: "Flying Konqui", credit: "Timothée Giet", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 31_593,
                                  sha256: "e7602878ae36b556eeb73c2f549287f9d6c6116003498cd60704975e181d6e6a"),
             original: Rendition(filename: "2560x1600.png", width: 2560, height: 1600, bytes: 498_368,
                                   sha256: "eea9699c069e739cdd17dfdd7146f3a2988d16f55093a03dea3452e0e89a3394")),
        Work(id: "Grey", title: "Grey", credit: "Sigi Sagi", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 20_552,
                                  sha256: "08819e87808d50a9214e44b7b71e1d36170bbe5f2b9f3007ca5dc9e562d5711f"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 234_512,
                                   sha256: "88c31d8944b7e6935d1b9a296654c692f0772cb512491713eb30a972a604c0ed")),
        Work(id: "Honeywave", title: "Honeywave", credit: "Ken Vermette", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 440, height: 247, bytes: 123_753,
                                  sha256: "8ffd097d4431e25857f2a409c5de9a4678c7a85566d2abdd2e161b38aea953b2"),
             original: Rendition(filename: "5120x2880.jpg", width: 5120, height: 2880, bytes: 1_614_593,
                                   sha256: "e75adbd953e9b7dc8946223e7f1f2c4a9378496e7597198f65b095356995c7ad")),
        Work(id: "IceCold", title: "Ice Cold", credit: "Santiago Cézar", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 225, bytes: 62_460,
                                  sha256: "bce7de220db5aad6c4bd577a5d361f71f14da78588f56afb5a9e13984f5d2fb0"),
             original: Rendition(filename: "5120x2880.png", width: 5120, height: 2880, bytes: 2_074_968,
                                   sha256: "4afa1ad1b249381c02d80602e005063371f2f18bc46b3b4ef3f37e06ee4ede50")),
        Work(id: "Kite", title: "Kite", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 33_026,
                                  sha256: "3f16685112f5855340a351118e495ddea9b020aeaf7986947b9b3f34474305b3"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 487_350,
                                   sha256: "bdca288ce296a981e80659c021cf707caddc702c0c8d4247e60bd618476d47f8")),
        Work(id: "Kokkini", title: "Kokkini", credit: "Ken Vermette", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 56_631,
                                  sha256: "f0c9db2312b1d4a27fde7dfc6cac181996ed9e983bbcf49d5cc427085edd00ed"),
             original: Rendition(filename: "3840x2160.png", width: 3840, height: 2160, bytes: 3_796_675,
                                   sha256: "685c96addd540da6b51a57887e4dcf53b216e139654528c1b27bb47a359439a4")),
        Work(id: "MilkyWay", title: "Milky Way", credit: "ruvkr", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 225, bytes: 69_754,
                                  sha256: "3a5a77c11c3031a631c37d6c3f4e13a9900be03ec4ca7c528fc786db83acc2fc"),
             original: Rendition(filename: "5120x2880.png", width: 5120, height: 2880, bytes: 2_091_055,
                                   sha256: "184016d87d669dd8a98e6b32c641918762020e3734568a706475d73211b7215a")),
        Work(id: "OneStandsOut", title: "One Stands Out", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 55_755,
                                  sha256: "0ebfdb73c2993efc83a1dca39d7aefc8095ece84fedae1de708655aa2f904714"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 892_075,
                                   sha256: "cb507baf1dafdcae362264f3aba9483ed4be5f6c9fdd770f0ec0920c6d9e80fd")),
        Work(id: "Opal", title: "Opal", credit: "Ken Vermette", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 250, bytes: 90_151,
                                  sha256: "4a4caaf6aa3b2b82aafb58364b15b349f379d45072c186794df37e6c65dcf622"),
             original: Rendition(filename: "3840x2160.png", width: 3840, height: 2160, bytes: 2_781_051,
                                   sha256: "d5f9873fe6398260025c8a55e6a394ffa82258404dbd3c759fed815fc685edc7")),
        Work(id: "PastelHills", title: "Pastel Hills", credit: "Lionel", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 12_431,
                                  sha256: "855cf1b22d4074ba431556e1b56066d80019d82c0a70cf182c0dc47142d5c712"),
             original: Rendition(filename: "3200x2000.jpg", width: 3200, height: 2000, bytes: 298_654,
                                   sha256: "8a5f3dc3ddc75687b5cc83833acb1ec9ce0b03d6529b2dace584707485447506")),
        Work(id: "Path", title: "Path", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 35_428,
                                  sha256: "32fc52980b2454ba65df533c5bbf44b67786efbe8926f1b306504c1a21b2a464"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 910_087,
                                   sha256: "7477457d7f17b736259f1b021864778ad4ba802cf3214e6728181ff29126bba8")),
        Work(id: "Shell", title: "Shell", credit: "Lucas Andrade", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 225, bytes: 100_089,
                                  sha256: "346855d601e83eb5e7f4be1b334ea5953a5ffe72d420ccf01d1d82b49b2c9e0c"),
             original: Rendition(filename: "5120x2880.jpg", width: 5120, height: 2880, bytes: 1_944_799,
                                   sha256: "220d5fe725453dba2329b6733cb7094d8615f2e0bbbb8a150e9f113101c02213")),
        Work(id: "Volna", title: "Volna", credit: "Nikita Babin", license: "CC-BY-SA-4.0",
             preview: Rendition(filename: "screenshot.png", width: 400, height: 225, bytes: 81_635,
                                  sha256: "becf214e8f860b8ca96ee895ee65275fddbd1bb54c25fb60ebe3d1184dc1b440"),
             original: Rendition(filename: "5120x2880.jpg", width: 5120, height: 2880, bytes: 4_628_417,
                                   sha256: "abc30b4fc6f6a83b6156e6b59ac283c067de40af820aafac8ac7c4fd83a9607c")),
        Work(id: "summer_1am", title: "summer 1am", credit: "Risto Saukonpää", license: "LGPLv3",
             preview: Rendition(filename: "screenshot.jpg", width: 400, height: 250, bytes: 17_307,
                                  sha256: "7fbbba96ffbd9e39ed0179dbe505bf28c6b1dbcdb2aaf6b16d3d198ed4580d9c"),
             original: Rendition(filename: "2560x1600.jpg", width: 2560, height: 1600, bytes: 442_791,
                                   sha256: "3c71906b65a3b2b195ae8fbeafa8c00161bcfeafb948e2e7c9d4219c4021f3de"))
    ]

    private struct License {
        let name: String
        let version: String
        let url: URL

        init?(_ source: String) {
            switch source.lowercased() {
            case "cc-by-4.0":
                name = "CC BY"; version = "4.0"; url = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
            case "cc-by-sa-4.0":
                name = "CC BY-SA"; version = "4.0"; url = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!
            case "cc0-1.0":
                name = "CC0"; version = "1.0"; url = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
            case "lgplv3", "lgpl-3.0-only":
                name = "LGPL"; version = "3.0"; url = URL(string: "https://www.gnu.org/licenses/lgpl-3.0.html")!
            case "gplv3", "gpl-3.0-only":
                name = "GPL"; version = "3.0"; url = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!
            default:
                return nil
            }
        }
    }
}
