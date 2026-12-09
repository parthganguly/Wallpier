import Foundation

// The Blender Institute Archive's Backgrounds texture category (download.blender.org/archive/textures/backgrounds/),
// as one dated, pinned snapshot of its 23 public records, in the publisher's listing order.
//
// Snapshot: taken 2026-12-03 from the category listing, each record's own page, and real downloads of the files
// below. Search and refresh use the local snapshot. Image requests use the published preview and original files.
//
// Rights: the archive's Textures page states that the collection was accumulated during open-movie production from
// the Institute's own resources and community contributions, and that "all textures are licensed as CC-0". That
// covers the whole category, so every row carries CC0 1.0. No record ties a person to the work (the contributor list
// is collection-wide, and "Published by" is a publishing line), so no creator, uploader or pivot is ever claimed:
// the credit is the publisher, "Blender Institute Archive".
//
// Media: only the six verified originals can be used as wallpaper. Separately reviewed JPEGs are gallery-only.
// An unsuitable strip keeps its title and official link.

struct BlenderArchiveCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .blenderArchive
    let endpoint = URL(string: "https://download.blender.org/archive/textures/backgrounds/")!
    static let host = "download.blender.org"
    let hosts: Set<String> = [Self.host]

    static let snapshotDate = "2026-12-03"
    static let credit = "Blender Institute Archive"
    static let licenseURL = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!
    private static let pages = "https://download.blender.org/archive/textures/backgrounds/"
    private static let media = "https://download.blender.org/demo-files/archives/textures/backgrounds/"

    /// The category's 23 records exactly as its listing shows them.
    static let records = [
        "backgrounds_tos_dome_matte_techhead_back", "backgrounds_tos_dome_matte_hugging_01",
        "backgrounds_tos_dome_matte_top", "backgrounds_tos_spaceport", "backgrounds_tos_spaceport_04",
        "backgrounds_tos_spaceport_01", "backgrounds_tos_dome_matte_techhead_bridge_02", "backgrounds_tos_spaceport_02",
        "backgrounds_tos_dome_matte_01", "backgrounds_tos_dome_matte_hugging_02", "backgrounds_tos_behind_control_center",
        "backgrounds_tos_behind_bot_scope", "backgrounds_sintel_sky_scaled_01", "backgrounds_sintel_night_sky",
        "backgrounds_sintel_snow_skydome", "backgrounds_sintel_ending_sky", "backgrounds_cosmos_jungle_wakingup",
        "backgrounds_bbb_intro_render_hills", "backgrounds_bbb_hills_02", "backgrounds_bbb_hills",
        "backgrounds_caminandes_mountains", "backgrounds_caminandes_mountains_midground", "backgrounds_bbb_grasshills"
    ]

    /// A downloaded, decoded rendition: its true length, pixel size and SHA-256.
    struct Verified: Equatable {
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String
    }

    static let verified: [String: Verified] = [
        "backgrounds_tos_spaceport": Verified(
            width: 5616, height: 3744, bytes: 20_095_993,
            sha256: "689dfd344ffab3b49d8b9774eddff650de0e377dd155c15e8e643dd8463b1eec"),
        "backgrounds_tos_behind_control_center": Verified(
            width: 1884, height: 1226, bytes: 4_148_800,
            sha256: "c62f87e320b1e6c749b4441d24abefd80d3406e4e0c16238aa4f6a083b6df256"),
        "backgrounds_cosmos_jungle_wakingup": Verified(
            width: 4000, height: 1270, bytes: 7_053_443,
            sha256: "94e4050dd1cf62548861f708fe8dd42a065be0a04ff301ad50cc060c87ca534b"),
        "backgrounds_bbb_intro_render_hills": Verified(
            width: 2880, height: 552, bytes: 792_995,
            sha256: "8c08d695fc5b253e658935e97d2e075866a84b61c6f3f2a2fbab41dea9d54f30"),
        "backgrounds_bbb_hills_02": Verified(
            width: 10_000, height: 202, bytes: 245_757,
            sha256: "78973efe49ee83da25751fcb1d8c62edc29412bf2496e1b2ce4b56b7a9546461"),
        "backgrounds_bbb_hills": Verified(
            width: 10_000, height: 204, bytes: 1_202_235,
            sha256: "6cee7173195236b5c518769ab4a2c4848cc2f06eef4f1211236ab5e23e766956")
    ]

    /// Reviewed on 2026-12-09 from the archive's category listing. Do not promote these to original pins.
    /// Excludes the 320×16 grass strip and all six records with separately verified originals.
    static let galleryPreviews: [String: Verified] = [
        "backgrounds_caminandes_mountains": Verified(width: 320, height: 64, bytes: 2502,
            sha256: "249c94feb079bb8aafd2a1e119d78792b496c48482487b9484adcd2183aa6ff6"),
        "backgrounds_caminandes_mountains_midground": Verified(width: 320, height: 64, bytes: 2008,
            sha256: "56e5a6b143590fc295dcba9aa9b00fc55ee7f72f8f99cf40fd57e73f7ddfe2c2"),
        "backgrounds_sintel_ending_sky": Verified(width: 320, height: 80, bytes: 2567,
            sha256: "e3d0dbd6f88df6d6c198c831d0cda31493f319a614bda13cad68f53163db3b5e"),
        "backgrounds_sintel_night_sky": Verified(width: 320, height: 80, bytes: 2446,
            sha256: "43f80bfd098a53e366cd61bcf9eebec41d0879b3594066adb0c2966a0045639f"),
        "backgrounds_sintel_sky_scaled_01": Verified(width: 320, height: 150, bytes: 7794,
            sha256: "9fd264af28fc64a17da08e604f1645896682a54faa10d80b768b687dfe06aed5"),
        "backgrounds_sintel_snow_skydome": Verified(width: 320, height: 320, bytes: 10233,
            sha256: "a5657448f9d29de234e3d5315621794a006485d85efc08e2f66defe2d010c810"),
        "backgrounds_tos_behind_bot_scope": Verified(width: 320, height: 213, bytes: 10372,
            sha256: "d81d6271accd8355d8fdceffc85d324dff96321af6f68538381e127218cf64d3"),
        "backgrounds_tos_dome_matte_01": Verified(width: 320, height: 320, bytes: 18708,
            sha256: "2b031ef9ced47d676bbeb78c3083293882615303ac1e5fa25160992f5a48fd55"),
        "backgrounds_tos_dome_matte_hugging_01": Verified(width: 320, height: 202, bytes: 12566,
            sha256: "eb8d90ebf0fb8ea1beb846f85ec6515bb5ca666d8deb22b5e74ef45807842610"),
        "backgrounds_tos_dome_matte_hugging_02": Verified(width: 320, height: 168, bytes: 11114,
            sha256: "bdbf5767d8a7c270f42381ba2fccfa26df5ae8e78f8403e9946e1d4e245e7b83"),
        "backgrounds_tos_dome_matte_techhead_back": Verified(width: 320, height: 144, bytes: 10270,
            sha256: "0480b2aae566dde9a8dbbcbc364ff257c9b479e2c1a2eb7b167d10370bf1fe42"),
        "backgrounds_tos_dome_matte_techhead_bridge_02": Verified(width: 320, height: 202, bytes: 10802,
            sha256: "c52c0c24768608ac9e6b201029bd2b56859ccdd08506a822bc55e004d5b8480f"),
        "backgrounds_tos_dome_matte_top": Verified(width: 320, height: 320, bytes: 10736,
            sha256: "3b075cc4c16023e6322b4781a9ddbe7e2355cbe58a185e557390b764638078b1"),
        "backgrounds_tos_spaceport_01": Verified(width: 320, height: 213, bytes: 8176,
            sha256: "f541c7627d341f9adeec8b88254d06f942ed820686cee771a0fb3e9427e6caaa"),
        "backgrounds_tos_spaceport_02": Verified(width: 320, height: 213, bytes: 8005,
            sha256: "c74eef9a5e0200e1fef1fd38f338d7d3678d358817aa9d918bff268f254468a0"),
        "backgrounds_tos_spaceport_04": Verified(width: 320, height: 213, bytes: 4357,
            sha256: "fa85cdb40153570dee12545fc880dcbd70239f8a76eb8d0c77c96714c5e1deb0")
    ]

    // MARK: Exact addresses

    static func galleryURL(for id: String) -> URL? {
        guard galleryPreviews[id] != nil else { return nil }
        let file = id == "backgrounds_caminandes_mountains_midground" ? "picture/\(id)-m.jpg" : "\(id)-color-m.jpg"
        return URL(string: "\(media)\(id)/\(file)")
    }

    private static let pinsByURL: [String: Verified] = {
        var pins: [String: Verified] = [:]
        for (id, pin) in galleryPreviews {
            if let url = galleryURL(for: id) { pins[url.absoluteString] = pin }
        }
        return pins
    }()

    static func galleryPin(for url: URL) -> Verified? { pinsByURL[url.absoluteString] }

    static let originalBackedPreviews = Set(verified.keys.map { previewURL(for: $0).absoluteString })

    static func sourcePage(for id: String) -> URL { URL(string: "\(pages)\(id)/")! }

    static func originalURL(for id: String) -> URL { URL(string: "\(media)\(id)/\(id)-color.png")! }

    /// The publisher's large JPEG preview exactly as its record page names it (one record keeps it in a picture folder).
    static func previewURL(for id: String) -> URL {
        let file = id == "backgrounds_caminandes_mountains_midground" ? "picture/\(id)-l.jpg" : "\(id)-color-l.jpg"
        return URL(string: "\(media)\(id)/\(file)")!
    }

    /// The publisher's own title for a record: its file name, without underscores.
    static func title(for id: String) -> String {
        let heading = id.replacingOccurrences(of: "_", with: " ")
        return String(heading.prefix(1)).uppercased() + String(heading.dropFirst())
    }

    static func reference(for id: String) -> WallpaperReference? {
        guard records.contains(id) else { return nil }
        let media = verified[id]
        let page = sourcePage(for: id)
        let preview = media != nil ? previewURL(for: id) : galleryURL(for: id) ?? page
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.blenderArchive.rawValue, wallpaperID: id,
            sourcePageURL: page, originalURL: media != nil ? originalURL(for: id) : page,
            previewURL: preview, thumbnailURL: preview,
            width: media?.width ?? 0, height: media?.height ?? 0, uploader: nil, tags: ["background"],
            cachedLocalPath: nil, title: title(for: id), license: "cc0", licenseVersion: "1.0", licenseURL: licenseURL,
            catalog: CatalogRecord(credit: credit, browseOnly: media == nil))
    }

    /// What the snapshot is, for the search field and its help.
    static let snapshotDescription = "Searches Wallpier’s pinned \(snapshotDate) snapshot of the Blender Institute Archive’s CC0 Backgrounds"

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        var matches: [WallpaperReference] = []
        // No record has a creator, so a creator pivot has nothing to show.
        if options.creator == nil {
            matches = Self.records.compactMap(Self.reference(for:)).filter { item in
                query.isEmpty || [item.displayTitle, Self.credit].contains { $0.localizedStandardContains(query) }
            }
        }
        let currentPage = max(1, page)
        return RemoteSearchPage(wallpapers: currentPage == 1 ? matches : [], currentPage: currentPage, lastPage: 1,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record itself: nothing is read from the archive, so nothing can drift under a saved reference.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let current = Self.reference(for: reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return current
    }

    // MARK: Policy

    /// A gallery JPEG can never substitute for the original or for another record's preview.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard Self.verified[id] != nil else {
            return !original && Self.galleryURL(for: id)?.absoluteString == url.absoluteString
        }
        let expected = original ? Self.originalURL(for: id) : Self.previewURL(for: id)
        return url.absoluteString == expected.absoluteString
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.records.contains(id) && url.absoluteString == Self.sourcePage(for: id).absoluteString
    }

    func expectedSHA256(for id: String) -> String? { Self.verified[id]?.sha256 }

    /// The pinned file's exact length and type, on top of the library's SHA-256, decode and dimension checks.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let pinned = Self.verified[reference.wallpaperID], size == pinned.bytes,
              response.mimeType?.lowercased() == "image/png" else { throw RemoteProviderError.mediaRejected }
    }
}
