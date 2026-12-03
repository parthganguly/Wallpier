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
// Media: a row's picture is used only when its original was downloaded and decoded (exact URL, bytes, size and
// SHA-256 below). Other records show their title and official link. Fit, Fill and Center apply to all eligible images.

struct BlenderArchiveCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .blenderArchive
    let endpoint = URL(string: "https://download.blender.org/archive/textures/backgrounds/")!
    let hosts: Set<String> = ["download.blender.org"]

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

    /// A downloaded, decoded original: its true length, pixel size and SHA-256.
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

    // MARK: Exact addresses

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
        // Text-only records use their own page as the fallback address.
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.blenderArchive.rawValue, wallpaperID: id,
            sourcePageURL: page, originalURL: media != nil ? originalURL(for: id) : page,
            previewURL: media != nil ? previewURL(for: id) : page, thumbnailURL: media != nil ? previewURL(for: id) : page,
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

    /// Exact equality with the pinned address, and only for a settable row: text-only rows request no media at all.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard Self.verified[id] != nil else { return false }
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
