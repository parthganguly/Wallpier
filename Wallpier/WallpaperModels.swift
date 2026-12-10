import Foundation

enum ScalingMode: String, Codable, CaseIterable {
    case fill
    case fit
    case center

    var displayName: String {
        switch self {
        case .fill: return "Fill"
        case .fit: return "Fit"
        case .center: return "Center"
        }
    }
}

enum RotationInterval: String, Codable, CaseIterable {
    case off
    case fifteenMinutes
    case oneHour
    case oneDay

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .fifteenMinutes: return "15 minutes"
        case .oneHour: return "1 hour"
        case .oneDay: return "1 day"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .oneDay: return 24 * 60 * 60
        }
    }
}

enum LibrarySource: String, Codable, CaseIterable {
    case discover
    case local
    case favorites
    case collections

    var displayName: String {
        switch self {
        case .discover: return "Discover"
        case .local: return "Local"
        case .favorites: return "Favorites"
        case .collections: return "Collections"
        }
    }
}

enum WallhavenCategory: String, Codable, CaseIterable {
    case all = "111"
    case general = "100"
    case anime = "010"
    case people = "001"

    var displayName: String {
        switch self {
        case .all: return "All Categories"
        case .general: return "General"
        case .anime: return "Anime"
        case .people: return "People"
        }
    }
}

enum WallhavenAspectRatio: String, Codable, CaseIterable {
    case any = ""
    case standard = "16x10"
    case widescreen = "16x9"
    case ultrawide = "21x9"

    var displayName: String {
        switch self {
        case .any: return "Any Ratio"
        case .standard: return "16:10"
        case .widescreen: return "16:9"
        case .ultrawide: return "21:9"
        }
    }
}

enum WallhavenSorting: String, Codable, CaseIterable {
    case relevance
    case dateAdded = "date_added"
    case toplist
    case views
    case favorites

    var displayName: String {
        switch self {
        case .relevance: return "Relevance"
        case .dateAdded: return "Newest"
        case .toplist: return "Top This Month"
        case .views: return "Most Viewed"
        case .favorites: return "Most Favorited"
        }
    }
}

struct WallhavenSearchOptions: Codable, Equatable {
    var query = ""
    var category: WallhavenCategory = .all
    var minimumWidth: Int?
    var minimumHeight: Int?
    var usesDisplayMinimum = true
    var aspectRatio: WallhavenAspectRatio = .any
    var sorting: WallhavenSorting = .relevance

    var minimumResolution: String? {
        guard let minimumWidth, let minimumHeight else { return nil }
        return "\(minimumWidth)x\(minimumHeight)"
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Wallhaven returns nothing for relevance without search text, so that request asks for this month's top list.
    var effectiveSorting: WallhavenSorting { trimmedQuery.isEmpty && sorting == .relevance ? .toplist : sorting }

    /// What results for these options are, in a few words: “forest”, or Top This Month.
    var resultsDescription: String { trimmedQuery.isEmpty ? effectiveSorting.displayName : "“\(trimmedQuery)”" }

    private enum CodingKeys: String, CodingKey {
        case query, category, minimumWidth, minimumHeight, usesDisplayMinimum
        case aspectRatio, sorting
    }

    init(
        query: String = "",
        category: WallhavenCategory = .all,
        minimumWidth: Int? = nil,
        minimumHeight: Int? = nil,
        usesDisplayMinimum: Bool = true,
        aspectRatio: WallhavenAspectRatio = .any,
        sorting: WallhavenSorting = .relevance
    ) {
        self.query = query
        self.category = category
        self.minimumWidth = minimumWidth
        self.minimumHeight = minimumHeight
        self.usesDisplayMinimum = usesDisplayMinimum
        self.aspectRatio = aspectRatio
        self.sorting = sorting
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        query = try container.decodeIfPresent(String.self, forKey: .query) ?? ""
        category = try container.decodeIfPresent(WallhavenCategory.self, forKey: .category) ?? .all
        minimumWidth = try container.decodeIfPresent(Int.self, forKey: .minimumWidth)
        minimumHeight = try container.decodeIfPresent(Int.self, forKey: .minimumHeight)
        usesDisplayMinimum = try container.decodeIfPresent(Bool.self, forKey: .usesDisplayMinimum) ?? true
        aspectRatio = try container.decodeIfPresent(WallhavenAspectRatio.self, forKey: .aspectRatio) ?? .any
        sorting = try container.decodeIfPresent(WallhavenSorting.self, forKey: .sorting) ?? .relevance
    }
}

enum RijksSearchScope: String, Codable, CaseIterable {
    case title
    case maker

    var displayName: String { self == .title ? "Title" : "Maker" }
}

/// The remote sources Discover can search. Raw values are the persisted `providerIdentifier`s.
enum RemoteProviderID: String, Codable, CaseIterable {
    case wallhaven
    case openverse
    case cma
    case plasma, pepper, met, wellcome, inaturalist, nasa
    case portfolios
    case opengameart
    case rijksmuseum
    case locFreeToUse
    case endlessSky
    case nga
    case saam
    case weasyl
    case flickr
    /// The author's own WordPress gallery feed, read from his site's documented REST collection.
    case tysonTan
    case artic
    /// The Blender Institute Archive's CC0 Backgrounds texture category, from its own public pages.
    case blenderArchive
    /// David Revoy's Framasoft illustrations (126 of the gallery's 127 works), from his own Pepper&Carrot gallery.
    case revoyFramasoft
    /// 0 A.D.'s official screenshot gallery (CC BY-SA 3.0, credit Wildfire Games), from its own public pages.
    case zeroAD
    case morevna
    case wesnoth

    var isCatalog: Bool {
        switch self {
        case .wallhaven, .openverse, .cma: return false
        default: return true
        }
    }

    /// These services count publisher or index matches before Wallpier checks individual works.
    var hasUpstreamSearchTotal: Bool {
        switch self {
        case .wallhaven, .openverse, .cma, .met, .wellcome, .inaturalist, .nasa, .rijksmuseum: return true
        default: return false
        }
    }

    var filtersPublishedCatalog: Bool { self == .plasma || self == .pepper || self == .portfolios || self == .opengameart || self == .saam }

    var displayName: String {
        switch self {
        case .wallhaven: return "Wallhaven"
        case .openverse: return "Openverse"
        case .cma: return "Cleveland Museum of Art"
        case .plasma: return "KDE Plasma"
        case .pepper: return "Pepper&Carrot"
        case .met: return "The Met"
        case .wellcome: return "Wellcome Collection"
        case .inaturalist: return "iNaturalist"
        case .nasa: return "NASA Images"
        case .flickr: return "Flickr"
        case .saam: return "Smithsonian American Art"
        case .artic: return "Art Institute of Chicago"
        case .blenderArchive: return "Blender Archive"
        case .revoyFramasoft: return "David Revoy · Framasoft"
        case .zeroAD: return "0 A.D. Screenshots"
        case .morevna: return "Morevna Project"
        case .wesnoth: return "Battle for Wesnoth"
        case .portfolios: return "Artist Portfolios"
        case .opengameart: return "OpenGameArt"
        case .rijksmuseum: return "Rijksmuseum"
        case .locFreeToUse: return "LoC Free to Use and Reuse"
        case .endlessSky: return "Endless Sky"
        case .nga: return "National Gallery of Art"
        case .weasyl: return "Weasyl"
        case .tysonTan: return "Tyson Tan (钛山)"
        }
    }
}

/// Openverse searches wide, large, non-mature Commons JPEGs. Attributed works also require Commons verification.
enum OpenverseLicenseFilter: String, Codable, CaseIterable {
    case cc0AndPublicDomain = "cc0,pdm"
    case cc0 = "cc0"
    case publicDomainMark = "pdm"
    case verifiedCCBY = "by"

    var displayName: String {
        switch self {
        case .cc0AndPublicDomain: return "CC0 & Public Domain"
        case .cc0: return "CC0 Only"
        case .publicDomainMark: return "Public Domain Mark Only"
        case .verifiedCCBY: return "CC BY 4.0 (Verified)"
        }
    }
}

struct OpenverseSearchOptions: Codable, Equatable {
    var query = ""
    var license: OpenverseLicenseFilter = .cc0AndPublicDomain

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var resultsDescription: String { trimmedQuery.isEmpty ? "Commons Images" : "“\(trimmedQuery)”" }

    private enum CodingKeys: String, CodingKey { case query, license }

    init(query: String = "", license: OpenverseLicenseFilter = .cc0AndPublicDomain) {
        self.query = query
        self.license = license
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        query = (try? container.decodeIfPresent(String.self, forKey: .query)) ?? ""
        license = (try? container.decodeIfPresent(OpenverseLicenseFilter.self, forKey: .license)) ?? .cc0AndPublicDomain
    }
}

struct WallpaperReference: Codable, Equatable, Hashable, Identifiable {
    let providerIdentifier: String
    let wallpaperID: String
    let sourcePageURL: URL
    let originalURL: URL
    let previewURL: URL
    let thumbnailURL: URL
    var width: Int
    var height: Int
    var uploader: String?
    var tags: [String]
    var cachedLocalPath: String?
    /// Wallhaven's `thumbs.original`: small, but in the original's proportions. Absent from older saved references.
    var uncroppedPreviewURL: URL? = nil
    // Openverse attribution, exactly as the index reported it. Absent for Wallhaven and older saved references.
    var title: String? = nil
    /// The underlying source Openverse indexed the work from, e.g. `wikimedia`.
    var sourceName: String? = nil
    /// Reported license code (`cc0` or `pdm`); never substituted when missing.
    var license: String? = nil
    var licenseVersion: String? = nil
    var licenseURL: URL? = nil
    /// The Cleveland Museum of Art's record, as reported. Absent for every other provider and older saved references.
    var cma: CMARecord? = nil
    var catalog: CatalogRecord? = nil

    var id: String { identityKey }
    var identityKey: String { "\(providerIdentifier):\(wallpaperID)" }
    var resolution: String { "\(width)×\(height)" }

    var orientation: String { width == height ? "square" : width > height ? "landscape" : "portrait" }

    /// nil for a provider this build doesn't support: such references are never routed to another provider.
    var provider: RemoteProviderID? { RemoteProviderID(rawValue: providerIdentifier) }
    var providerName: String { provider?.displayName ?? providerIdentifier }
    /// Display-only: Openverse and CMA text is decoded and cleaned each time it is shown, so references saved by
    /// older builds read correctly. The stored `title` stays as the source reported it.
    var displayTitle: String {
        switch provider {
        case .openverse?: return title.map(DisplayText.title) ?? wallpaperID
        case .cma?: return DisplayText.title(title)
        case .wallhaven?, nil: return title ?? wallpaperID
        default: return DisplayText.title(title)
        }
    }
    /// Who made the work, as shown: nil when none was reported. Wallhaven's uploader is shown as reported.
    var displayCreator: String? {
        switch provider {
        case .openverse?: return uploader.map(DisplayText.creator)
        case .cma?: return cmaCreditName
        // Weasyl's frontpage names the uploading account, not a verified maker: no creator is claimed.
        case .weasyl?: return nil
        // Flickr's feed credits an uploader; without a verified maker the name is never one.
        case .flickr?: return nil
        case .wallhaven?, nil: return uploader
        default: return uploader.map(DisplayText.creator)
        }
    }
    /// Credit phrase for captions: “by Name”, except a credit that already carries its own qualifier
    /// (“after Charles Le Brun”) is shown as reported, never as “by after …”.
    var displayCredit: String? {
        guard let creator = displayCreator else { return nil }
        if provider == .cma { return creator }
        if provider == .opengameart { return "uploaded by \(creator)" }   // The account that posted it, not a verified artist.
        let lowered = creator.lowercased()
        let qualifiers = ["after ", "attributed to ", "circle of ", "follower of ", "workshop of ", "school of ", "manner of ",
                          "studio of ", "style of ", "copy after ", "imitator of ", "probably "]
        if provider != .wallhaven, qualifiers.contains(where: { lowered.hasPrefix($0) }) { return creator }
        return "by \(creator)"
    }
    /// Where the work comes from: Wallhaven itself, or the source Openverse indexed it from.
    var sourceDisplayName: String {
        guard provider == .openverse else { return providerName }
        return sourceName.map { OpenverseURLPolicy.sourceNames[$0] ?? $0 } ?? "the original source"
    }
    /// For Openverse: the reported license code, version and URL agree with a known canonical public-domain deed.
    /// Anything else is browse-only until the original source is reviewed; nothing is filled in.
    var licenseIsConsistent: Bool {
        provider == .openverse && OpenverseURLPolicy.isCanonicalLicenseURL(licenseURL, license: license, version: licenseVersion)
            && (license != "cc-by" || OpenverseURLPolicy.hasCommonsAttribution(self))
    }
    var useRestriction: RemoteProviderError? {
        switch provider {
        case .openverse?:
            if OpenverseURLPolicy.isThumbnailOnly(originalURL, source: sourceName) { return .originalUnavailable }
            return licenseIsConsistent && (!requiresPortableCredit || imageAttribution != nil) ? nil : .licenseNeedsReview
        case .wallhaven?: return nil
        case .cma?: return cmaUseRestriction
        case nil: return .unsupportedProvider
        default: return CatalogLibrary.canUse(self) ? nil : .catalogBrowseOnly
        }
    }

    var isBrowseOnly: Bool { isCMABrowseOnly || (provider?.isCatalog == true && blocksUse) }

    var blocksUse: Bool { useRestriction != nil }

    /// Reconstruct Openverse thumbnail addresses from validated data, including for previously saved references.
    /// A CMA thumbnail is only the record's web rendition, and only while it still passes the CMA media policy.
    func galleryThumbnailURL(large: Bool) -> URL? {
        switch provider {
        case .wallhaven?: return large ? previewURL : thumbnailURL
        case .openverse?:
            guard let id = UUID(uuidString: wallpaperID) else { return nil }
            if sourceName == OpenverseURLPolicy.discoverySource,
               let thumbnail = OpenverseURLPolicy.commonsThumbnail(for: originalURL) { return thumbnail }
            return OpenverseEndpoint.thumbnailURL(id: id)
        case .cma?:
            guard let kind = cmaKind, kind != .metadataOnly, cma?.isCC0 == true,
                  CMAURLPolicy.isAllowedMediaURL(thumbnailURL, rendition: .web) else { return nil }
            return thumbnailURL
        case nil: return nil
        default: return CatalogLibrary.thumbnail(for: self, large: large)
        }
    }
    /// “CC0 1.0” or “Public Domain Mark 1.0”, as reported; nil when no license was reported.
    var licenseDescription: String? {
        guard let license else { return nil }
        // The record's own rights wording, never relabelled as a license.
        if provider == .locFreeToUse { return license }
        let names = ["cc0": "CC0", "pdm": "Public Domain Mark", "cc-by": "CC BY",
                     "cc-by-sa": "CC BY-SA", "nasa": "NASA media guidelines", "jpl-image-use": "JPL Image Use Policy", "nga open access": "NGA Open Access"]
        let name = names[license.lowercased()] ?? license.uppercased()
        return [name, licenseVersion].compactMap { $0 }.joined(separator: " ")
    }

    /// The remote image the desktop preview draws until an original is cached, and how faithful it is.
    /// `previewURL` (Wallhaven's `thumbs.large`) is a 432×243 centre crop, so it holds the whole picture
    /// only for 16:9 originals (within a pixel of rounding); other shapes need the uncropped thumbnail.
    var remotePreview: (url: URL, fidelity: PreviewFidelity)? {
        // Openverse thumbnails are resized, not cropped: the whole picture, at low resolution.
        // A CMA work that can't be set has no live desktop preview at all.
        if provider == .cma, cmaKind != .settable { return nil }
        if provider == .blenderArchive, isBrowseOnly { return nil }
        if provider == .plasma, let thumbnail = galleryThumbnailURL(large: true),
           let rendition = PlasmaCatalogAdapter.reviewedPreview(for: thumbnail), width > 0,
           abs(Double(height) * Double(rendition.pin.width) / Double(width) - Double(rendition.pin.height)) > 1 {
            return (thumbnail, .croppedThumbnail)
        }
        // The published 0 A.D. and Pepper&Carrot previews can differ from the original's proportions.
        if provider != .wallhaven {
            let fidelity: PreviewFidelity = provider == .zeroAD || provider == .pepper ? .croppedThumbnail : .lowResolution
            return galleryThumbnailURL(large: true).map { ($0, fidelity) }
        }
        guard width > 0, height > 0 else { return (previewURL, .croppedThumbnail) }
        if abs(Double(height) * 432 / Double(width) - 243) <= 1 { return (previewURL, .lowResolution) }
        if let uncroppedPreviewURL { return (uncroppedPreviewURL, .lowResolution) }
        return (previewURL, .croppedThumbnail)
    }
}

/// The complete credit for one image, built from the provider's verified record. Reconstruct it on read
/// so saved collections keep the same schema and a stale or partial record cannot carry permission.
struct ImageAttribution: Equatable {
    static let ccBy4Deed = URL(string: "https://creativecommons.org/licenses/by/4.0/")!

    let title: String
    let credit: String
    let creator: String?
    let source: String
    let providerID: String
    let workID: String
    let page: URL
    let original: URL
    let deed: URL

    /// Each adapter decides which works it admits and verifies their media and source URLs. The common
    /// record requires the exact, independently reported grant and a credit that can be shown in full.
    fileprivate init?(reference: WallpaperReference, credit: String?) {
        guard reference.license == "cc-by", reference.licenseVersion == "4.0",
              reference.licenseURL?.absoluteString == Self.ccBy4Deed.absoluteString,
              let credit, !credit.isEmpty, credit != "Unattributed", DisplayText.clean(credit) == credit,
              let rawTitle = reference.title else { return nil }
        let title = DisplayText.clean(rawTitle, limit: max(rawTitle.count, DisplayText.defaultLimit))
        guard !title.isEmpty else { return nil }
        self.title = title
        self.credit = credit
        creator = reference.displayCreator.flatMap { credit.contains($0) ? nil : $0 }
        source = reference.sourceDisplayName
        providerID = reference.providerIdentifier
        workID = reference.wallpaperID
        page = reference.sourcePageURL
        original = reference.originalURL
        deed = Self.ccBy4Deed
    }

    var exportFields: [String: String] {
        var fields = ["title": title, "credit": credit, "source": source, "license": "CC BY 4.0",
                      "licenseURL": deed.absoluteString, "sourcePage": page.absoluteString,
                      "originalURL": original.absoluteString, "provider": providerID, "id": workID]
        fields["creator"] = creator
        return fields
    }
}

extension WallpaperReference {
    // This opt-in scope checks the publisher only during explicit browsing and original actions.
    var requiresManualOriginal: Bool { provider == .inaturalist && license == "cc-by" }

    /// Scoped to providers with a per-image grant. An unknown grant here must fail closed before
    /// a saved original is used. Other providers retain their own reviewed access and export rules.
    var requiresPortableCredit: Bool {
        switch provider {
        case .openverse?: return !["cc0", "pdm"].contains(license?.lowercased() ?? "")
        case .wellcome?, .inaturalist?:
            // These adapters have always stored the canonical 1.0 deed on a public-domain row.
            guard let license, license == "cc0" || (provider == .wellcome && license == "pdm"),
                  let deed = OpenverseURLPolicy.canonicalLicenseURLs[license] else { return true }
            return licenseVersion != "1.0" || licenseURL?.absoluteString != deed
        default: return false
        }
    }

    var imageAttribution: ImageAttribution? {
        guard requiresPortableCredit else { return nil }
        switch provider {
        case .openverse?:
            guard OpenverseURLPolicy.hasCommonsAttribution(self) else { return nil }
            return ImageAttribution(reference: self, credit: catalog?.credit)
        case .inaturalist?:
            guard INaturalistCatalogAdapter().hasVerifiedAttribution(self) else { return nil }
            return ImageAttribution(reference: self, credit: catalog?.credit)
        case .wellcome?:
            let adapter = WellcomeCatalogAdapter()
            guard WellcomeCatalogAdapter.isSafeComponent(wallpaperID),
                  adapter.allowsPage(sourcePageURL, id: wallpaperID),
                  adapter.allowsMedia(originalURL, id: wallpaperID, original: true) else { return nil }
            return ImageAttribution(reference: self, credit: catalog?.credit)
        default: return nil
        }
    }

    /// A record can update its credit when refreshed, but it cannot transfer that grant to another
    /// source page or image, or silently shed the required credit during the operation.
    func allowsAttributedRefresh(from saved: WallpaperReference) -> Bool {
        guard saved.requiresPortableCredit || requiresPortableCredit else { return true }
        guard identityKey == saved.identityKey, originalURL.absoluteString == saved.originalURL.absoluteString,
              sourcePageURL.absoluteString == saved.sourcePageURL.absoluteString,
              let current = imageAttribution else { return false }
        return !saved.requiresPortableCredit || saved.imageAttribution?.deed == current.deed
    }
}

extension WallpaperReference {
    var exportRestriction: RemoteProviderError? {
        if let restriction = useRestriction { return restriction }
        guard provider == .plasma else { return nil }
        let openlyLicensed = ["CC BY 4.0", "CC BY-SA 4.0", "CC0 1.0"].contains(licenseDescription ?? "")
        return openlyLicensed ? nil : .exportRightsUnverified
    }

    /// The author for a saved copy's metadata. Wallhaven's `uploader` is who posted the image, not who made it, so it
    /// is never used; NASA only when the record carries a credit that the NASA adapter itself qualified.
    var exportCredit: String? {
        let credit: String?
        switch provider {
        case .wallhaven?, nil: credit = nil
        case .cma?: credit = cmaCreditName
        case .nasa?:
            let line = catalog?.credit?.components(separatedBy: " · ").first
            credit = line.flatMap {
                NASACatalogAdapter.isNASACredit($0) || NASACatalogAdapter.isReviewedStaffCredit($0, id: wallpaperID)
                    || (hasReviewedJPLAttribution && $0 == NASACatalogAdapter.reviewedJPLCredit) ? $0 : nil
            }
        default: credit = catalog?.credit ?? displayCreator
        }
        guard let credit, !credit.isEmpty, credit != "Unattributed" else { return nil }
        return credit
    }

    private var hasReviewedJPLAttribution: Bool {
        guard provider == .nasa, license == "jpl-image-use", licenseURL == NASACatalogAdapter.jplImagePolicy,
              let work = NASACatalogAdapter.reviewedJPL[wallpaperID] else { return false }
        return width == work.width && height == work.height
            && NASACatalogAdapter().allowsMedia(originalURL, id: wallpaperID, original: true)
    }

    var nasaNonEndorsementNotice: String? {
        guard provider == .nasa else { return nil }
        return hasReviewedJPLAttribution
            ? "\(NASACatalogAdapter.jplNonEndorsement) or this use." : "NASA does not endorse this use."
    }

    /// Exported copies retain the complete publisher guidance for the reviewed JPL works.
    var nasaRightsNotice: String? {
        guard hasReviewedJPLAttribution else { return nasaNonEndorsementNotice }
        return "Used under the JPL Image Use Policy (\(NASACatalogAdapter.jplImagePolicy.absoluteString)) and NASA media guidelines (\(NASACatalogAdapter.rightsGuidance.absoluteString)). \(NASACatalogAdapter.jplNonEndorsement) or this use."
    }
}

/// How faithfully the desktop preview's image represents the original; a better one may replace a
/// worse one for the same wallpaper, never the reverse.
enum PreviewFidelity: Int, Comparable {
    case none, croppedThumbnail, lowResolution, original

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The caption under the preview; nil when the picture is drawn from the original's own pixels.
    var notice: (symbol: String, text: String, help: String)? {
        switch self {
        case .none, .original: return nil
        case .lowResolution:
            return ("photo", "Low-resolution preview; detail may differ.",
                    "The framing follows the original's proportions, but this is a small thumbnail, so sharpness and fine detail can differ. Set Wallpaper downloads and uses the full original.")
        case .croppedThumbnail:
            return ("crop", "Cropped thumbnail; framing is approximate and detail may differ.",
                    "This thumbnail may be cut to a fixed shape, so parts of the wallpaper can be missing here and its framing is not proof of the original’s. Set Wallpaper downloads and uses the full original.")
        }
    }
}

struct WallpaperCollection: Codable, Equatable, Identifiable {
    let id: UUID
    private(set) var name: String
    private(set) var wallpapers: [WallpaperReference]

    init(id: UUID = UUID(), name: String, wallpapers: [WallpaperReference] = []) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.wallpapers = wallpapers
    }

    mutating func rename(to newName: String) {
        name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func add(_ reference: WallpaperReference) {
        guard !wallpapers.contains(where: { $0.identityKey == reference.identityKey }) else { return }
        wallpapers.append(reference)
    }

    mutating func remove(identityKey: String) {
        wallpapers.removeAll { $0.identityKey == identityKey }
    }

    mutating func updateCachedPath(identityKey: String, path: String) {
        for index in wallpapers.indices where wallpapers[index].identityKey == identityKey {
            wallpapers[index].cachedLocalPath = path
        }
    }
}

struct DisplayAssignment: Codable, Equatable {
    let displayID: String
    let displayName: String
    let imagePath: String
    let scaling: ScalingMode
}

struct HistoryEntry: Codable, Equatable {
    let previous: DisplayAssignment
    let replacement: DisplayAssignment
    let timestamp: Date
    // Optional fields keep existing M1/M2 JSON readable without rewriting its assignments.
    var rollbackPath: String? = nil
    var undoUnavailableReason: UndoUnavailableReason? = nil
}

enum UndoUnavailableReason: String, Codable {
    case previousFileUnavailable
    case preservationFailed
    case restoreFileUnavailable
}

struct WallpaperState: Codable, Equatable {
    static let currentVersion = 2
    static let historyLimit = 20

    struct UnsupportedVersion: LocalizedError {
        let value: Int
        var errorDescription: String? { "This version of Wallpier cannot read state format \(value)." }
    }

    private(set) var version = Self.currentVersion
    /// A local rotation place belongs to this folder: another folder, or this one revisited later,
    /// starts from its first image. A collection's place is unaffected by the browsing folder.
    var folderPath: String? { didSet { if folderPath != oldValue, activeRotationCollectionID == nil { rotationCursor = nil } } }
    var selectedImagePath: String?
    var selectedDisplayID: String?
    /// Fit shows the whole wallpaper, leaving the desktop color around it rather than cropping. Older state files
    /// always saved this value, so a saved Fill can't be told from the old default and is kept as a choice.
    var scalingMode: ScalingMode = .fit
    var rotationInterval: RotationInterval = .off
    var shuffleEnabled = false
    var displayAssignments: [DisplayAssignment] = []
    var history: [HistoryEntry] = []

    var currentSource: LibrarySource = .discover
    var selectedRemoteIdentity: String?
    var wallhavenSearch = WallhavenSearchOptions()
    /// Which remote source Discover shows; each keeps its own search.
    var discoverProvider: RemoteProviderID = .wallhaven
    var openverseSearch = OpenverseSearchOptions()
    var cmaSearch = CMASearchOptions()
    var catalogQueries: [String: String] = [:]
    var rijksSearchScope: RijksSearchScope = .title
    var inaturalistLicenseScope: INaturalistLicenseScope = .cc0
    var favorites: [WallpaperReference] = []
    var collections: [WallpaperCollection] = []
    var selectedCollectionID: UUID?
    /// Rotating from a different source starts that source from the beginning.
    var activeRotationCollectionID: UUID? { didSet { if activeRotationCollectionID != oldValue { rotationCursor = nil } } }
    /// Rotation's own place, independent of browsing: the member it last attempted, as a
    /// collection member's identity or a local file path. Unknown or nil starts from the first member.
    var rotationCursor: String?

    init() {}

    func assignment(for displayID: String) -> DisplayAssignment? {
        displayAssignments.first { $0.displayID == displayID }
    }

    mutating func setAssignment(_ assignment: DisplayAssignment) {
        displayAssignments.removeAll { $0.displayID == assignment.displayID }
        displayAssignments.append(assignment)
    }

    mutating func appendHistory(_ entry: HistoryEntry) {
        history.append(entry)
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

    mutating func popHistory() -> HistoryEntry? {
        history.popLast()
    }

    func isFavorite(_ reference: WallpaperReference) -> Bool {
        favorites.contains { $0.identityKey == reference.identityKey }
    }

    mutating func toggleFavorite(_ reference: WallpaperReference) {
        if isFavorite(reference) {
            favorites.removeAll { $0.identityKey == reference.identityKey }
        } else {
            favorites.append(reference)
        }
    }

    mutating func updateCachedPath(for reference: WallpaperReference, path: String) {
        for index in favorites.indices where favorites[index].identityKey == reference.identityKey {
            favorites[index].cachedLocalPath = path
        }
        for index in collections.indices {
            collections[index].updateCachedPath(identityKey: reference.identityKey, path: path)
        }
    }

    var protectedCachePaths: Set<String> {
        var paths = Set(displayAssignments.map(\.imagePath))
        for entry in history {
            paths.insert(entry.previous.imagePath)
            paths.insert(entry.replacement.imagePath)
            if let rollbackPath = entry.rollbackPath { paths.insert(rollbackPath) }
        }
        paths.formUnion(favorites.compactMap(\.cachedLocalPath))
        for collection in collections {
            paths.formUnion(collection.wallpapers.compactMap(\.cachedLocalPath))
        }
        return paths
    }

    private enum CodingKeys: String, CodingKey {
        case version, folderPath, selectedImagePath, selectedDisplayID
        case scalingMode, rotationInterval, shuffleEnabled, displayAssignments, history
        case currentSource, selectedRemoteIdentity, wallhavenSearch, favorites, collections
        case discoverProvider, openverseSearch, cmaSearch, catalogQueries, rijksSearchScope, inaturalistLicenseScope
        case selectedCollectionID, activeRotationCollectionID, rotationCursor
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = container.contains(.version) ? try container.decode(Int.self, forKey: .version) : 1
        guard (1...Self.currentVersion).contains(storedVersion) else {
            throw UnsupportedVersion(value: storedVersion)
        }
        let decodedFolderPath = try container.decodeIfPresent(String.self, forKey: .folderPath)

        version = Self.currentVersion
        folderPath = decodedFolderPath
        selectedImagePath = try container.decodeIfPresent(String.self, forKey: .selectedImagePath)
        selectedDisplayID = try container.decodeIfPresent(String.self, forKey: .selectedDisplayID)
        scalingMode = try container.decodeIfPresent(ScalingMode.self, forKey: .scalingMode) ?? .fit
        rotationInterval = try container.decodeIfPresent(RotationInterval.self, forKey: .rotationInterval) ?? .off
        shuffleEnabled = try container.decodeIfPresent(Bool.self, forKey: .shuffleEnabled) ?? false
        displayAssignments = try container.decodeIfPresent([DisplayAssignment].self, forKey: .displayAssignments) ?? []
        history = Array((try container.decodeIfPresent([HistoryEntry].self, forKey: .history) ?? []).suffix(Self.historyLimit))
        currentSource = try container.decodeIfPresent(LibrarySource.self, forKey: .currentSource)
            ?? (decodedFolderPath == nil ? .discover : .local)
        selectedRemoteIdentity = try container.decodeIfPresent(String.self, forKey: .selectedRemoteIdentity)
        wallhavenSearch = try container.decodeIfPresent(WallhavenSearchOptions.self, forKey: .wallhavenSearch)
            ?? WallhavenSearchOptions()
        // Absent in state saved before Openverse; an unknown value must never discard the rest of the state.
        discoverProvider = (try? container.decodeIfPresent(RemoteProviderID.self, forKey: .discoverProvider)) ?? .wallhaven
        openverseSearch = (try? container.decodeIfPresent(OpenverseSearchOptions.self, forKey: .openverseSearch)) ?? OpenverseSearchOptions()
        cmaSearch = (try? container.decodeIfPresent(CMASearchOptions.self, forKey: .cmaSearch)) ?? CMASearchOptions()
        catalogQueries = (try? container.decodeIfPresent([String: String].self, forKey: .catalogQueries)) ?? [:]
        rijksSearchScope = (try? container.decode(RijksSearchScope.self, forKey: .rijksSearchScope)) ?? .title
        inaturalistLicenseScope = (try? container.decode(INaturalistLicenseScope.self, forKey: .inaturalistLicenseScope)) ?? .cc0
        favorites = try container.decodeIfPresent([WallpaperReference].self, forKey: .favorites) ?? []
        collections = try container.decodeIfPresent([WallpaperCollection].self, forKey: .collections) ?? []
        selectedCollectionID = try container.decodeIfPresent(UUID.self, forKey: .selectedCollectionID)
        activeRotationCollectionID = try container.decodeIfPresent(UUID.self, forKey: .activeRotationCollectionID)
        rotationCursor = try container.decodeIfPresent(String.self, forKey: .rotationCursor)
    }
}

/// Gallery thumbnails crop every wallpaper to the display's shape, so captions name the shapes that
/// crop noticeably. Ordinary landscape (3:2 to 16:9 and a little wider) needs no word.
enum WallpaperShape {
    static func name(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        let ratio = Double(width) / Double(height)
        if ratio < 0.95 { return "Portrait" }
        if ratio <= 1.05 { return "Square" }
        return ratio >= 2 ? "Ultrawide" : nil
    }

    /// "3840 × 2160", with the shape's name when it has one.
    static func summary(width: Int, height: Int) -> String {
        ["\(width) × \(height)", name(width: width, height: height)].compactMap { $0 }.joined(separator: " · ")
    }
}

enum WallpaperNavigation {
    static func index(after currentIndex: Int?, direction: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let currentIndex, (0..<count).contains(currentIndex) else {
            return direction < 0 ? count - 1 : 0
        }

        let offset = direction < 0 ? -1 : 1
        return (currentIndex + offset + count) % count
    }
}

enum SupportedWallpaperFiles {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif"]

    static func isSupported(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static func images(in folderURL: URL, fileManager: FileManager = .default) throws -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        return try fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        .filter { url in
            guard isSupported(url) else { return false }
            return (try? url.resourceValues(forKeys: Set(keys)).isRegularFile) == true
        }
        .sorted {
            $0.lastPathComponent.compare(
                $1.lastPathComponent,
                options: [.caseInsensitive, .numeric, .diacriticInsensitive],
                locale: Locale.current
            ) == .orderedAscending
        }
    }
}
