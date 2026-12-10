import Foundation

/// One list drives both the sidebar groups and the View > Discover Sources menu, so they cannot drift.
/// At stack merge, add a new native provider by appending it to its group here (plus its symbol below).
enum SourceNavigation {
    struct Group {
        let title: String
        let providers: [RemoteProviderID]
    }

    static let groups: [Group] = [
        Group(title: "Museums & Archives", providers: [.cma, .met, .wellcome, .rijksmuseum, .locFreeToUse, .nga, .saam, .artic]),
        Group(title: "Photography & Space", providers: [.openverse, .inaturalist, .nasa]),
        Group(title: "Artist Communities", providers: [.weasyl, .flickr, .tysonTan, .revoyFramasoft]),
        Group(title: "Wallpapers & Digital", providers: [.wallhaven, .plasma, .pepper, .portfolios, .opengameart, .endlessSky, .blenderArchive, .zeroAD, .morevna, .wesnoth])
    ]

    /// Browser-only sites: opened in the user's browser, never fetched by Wallpier.
    struct Website {
        let name: String
        let url: URL
    }

    struct WebsiteGroup {
        let title: String
        let sites: [Website]
    }

    private static func site(_ name: String, _ address: String) -> Website {
        Website(name: name, url: URL(string: address)!)
    }

    static let websiteGroups: [WebsiteGroup] = [
        WebsiteGroup(title: "Community", sites: [
            site("Pixiv", "https://www.pixiv.net/"), site("Cara", "https://cara.app/"),
            site("DeviantArt", "https://www.deviantart.com/"), site("ArtStation", "https://www.artstation.com/"),
            site("Behance", "https://www.behance.net/"), site("Newgrounds Art", "https://www.newgrounds.com/art"),
            site("Sheezy", "https://sheezy.art/"), site("Itaku", "https://itaku.ee/"),
            site("Weasyl", "https://www.weasyl.com/"),
            // A pinboard, not a gallery with downloads: browsing only, never imported from.
            site("Pinterest", "https://www.pinterest.com/"),
            // Official root per the Artfol terms of service URL (artfol.app), not www.
            site("Artfol", "https://artfol.app/"), site("Flickr Explore", "https://www.flickr.com/explore")
        ]),
        WebsiteGroup(title: "Specialist", sites: [
            site("The Rookies", "https://www.therookies.co/"), site("ART street", "https://medibang.com/"),
            site("VGen", "https://vgen.co/"), site("Lospec Gallery", "https://lospec.com/gallery"),
            site("Pixel Joint", "https://pixeljoint.com/"), site("Tyson Tan", "https://tysontan.com/"),
            site("Wallpaper Abyss", "https://wall.alphacoders.com/")
        ]),
        WebsiteGroup(title: "Institutions", sites: [
            site("Art Institute of Chicago", "https://www.artic.edu/collection"),
            site("Smithsonian American Art Museum", "https://americanart.si.edu/art"),
            site("National Gallery of Art", "https://www.nga.gov/artworks"),
        ])
    ]
}

/// Truthful description of what a native Discover source shows inside Wallpier.
enum SourceCapability: Equatable {
    /// Eligible high-resolution images are previewed and set in Wallpier.
    case nativeImages
    /// Combines settable in-app images with browse-only official source links.
    case mixedImagesAndLinks
    /// Text-only catalogue or feed; records open on their official source site.
    case textCatalogLinks

    var badgeText: String {
        switch self {
        case .nativeImages: return "In-app images"
        case .mixedImagesAndLinks: return "Images & links"
        case .textCatalogLinks: return "Text catalog"
        }
    }

    var footerGuidance: String {
        switch self {
        case .nativeImages:
            return "Preview and set artwork in Wallpier."
        case .mixedImagesAndLinks:
            return "Preview artworks or open official source links."
        case .textCatalogLinks:
            return "Open records on the official site."
        }
    }

    var searchKeywords: String {
        switch self {
        case .nativeImages: return "native images wallpapers in-app"
        case .mixedImagesAndLinks: return "images links mixed browse"
        case .textCatalogLinks: return "text catalog links browse only"
        }
    }
}

enum SourceNavigatorScope: Int, CaseIterable {
    case all = 0
    case inApp = 1
    case websites = 2

    var title: String {
        switch self {
        case .all: return "All"
        case .inApp: return "In-App"
        case .websites: return "Websites"
        }
    }
}

enum SourceNavigatorDestination: Equatable, Hashable {
    case sidebar(SidebarItem)
    case website(name: String, url: URL)
}

struct SourceNavigatorCollectionSummary: Equatable {
    let id: UUID
    let name: String
    let count: Int
    let isRotating: Bool
}

struct SourceNavigatorSnapshot: Equatable {
    let favoritesCount: Int
    let folderTitle: String
    let folderCount: Int?
    let isFolderRotating: Bool
    let collections: [SourceNavigatorCollectionSummary]
    let currentSelection: SidebarItem?
}

struct SourceNavigatorEntry: Equatable {
    let destination: SourceNavigatorDestination
    let title: String
    let groupTitle: String
    let symbolName: String
    let detail: String
    let footerGuidance: String
    let isSelected: Bool
    let isRotating: Bool
    let isExternal: Bool
    let keywords: String

    var accessibilityDescription: String {
        var parts = [title, groupTitle, detail]
        if isRotating { parts.append("used for automatic rotation") }
        if isSelected { parts.append("current source") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

enum SourceNavigatorRow: Equatable {
    case section(String)
    case entry(SourceNavigatorEntry)

    var entry: SourceNavigatorEntry? {
        if case .entry(let value) = self { return value }
        return nil
    }
}

/// Builds and filters the unified Quick Source Navigator list from the single `SourceNavigation` truth.
enum SourceNavigatorModel {
    static let defaultFooterGuidance = "↑↓ to choose · Return to open · Esc to close"
    static let externalWebsiteGuidance = "Opens in your default browser."

    static func rows(for snapshot: SourceNavigatorSnapshot, scope: SourceNavigatorScope, query: String) -> [SourceNavigatorRow] {
        let tokens = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        var result: [SourceNavigatorRow] = []

        func appendSection(_ title: String, entries: [SourceNavigatorEntry]) {
            let matching = tokens.isEmpty ? entries : entries.filter { entry in
                tokens.allSatisfy { token in
                    entry.title.localizedStandardContains(token)
                        || entry.groupTitle.localizedStandardContains(token)
                        || entry.detail.localizedStandardContains(token)
                        || entry.keywords.localizedStandardContains(token)
                }
            }
            guard !matching.isEmpty else { return }
            result.append(.section(title))
            result.append(contentsOf: matching.map(SourceNavigatorRow.entry))
        }

        func wallpaperCount(_ count: Int) -> String {
            count == 1 ? "1 wallpaper" : "\(count.formatted()) wallpapers"
        }

        if scope == .all || scope == .inApp {
            let folderDetail = snapshot.folderCount.map(wallpaperCount) ?? "Local folder"
            let libraryEntries = [
                SourceNavigatorEntry(
                    destination: .sidebar(.favorites),
                    title: "Favorites",
                    groupTitle: "Library",
                    symbolName: "heart",
                    detail: wallpaperCount(snapshot.favoritesCount),
                    footerGuidance: defaultFooterGuidance,
                    isSelected: snapshot.currentSelection == .favorites,
                    isRotating: false,
                    isExternal: false,
                    keywords: "library favorites saved heart"
                ),
                SourceNavigatorEntry(
                    destination: .sidebar(.local),
                    title: snapshot.folderTitle,
                    groupTitle: "Library",
                    symbolName: "folder",
                    detail: folderDetail,
                    footerGuidance: defaultFooterGuidance,
                    isSelected: snapshot.currentSelection == .local,
                    isRotating: snapshot.isFolderRotating,
                    isExternal: false,
                    keywords: "library folder local files"
                )
            ]
            appendSection("Library", entries: libraryEntries)

            let collectionEntries = snapshot.collections.map { collection in
                SourceNavigatorEntry(
                    destination: .sidebar(.collection(collection.id)),
                    title: collection.name,
                    groupTitle: "Collections",
                    symbolName: "rectangle.stack",
                    detail: wallpaperCount(collection.count),
                    footerGuidance: defaultFooterGuidance,
                    isSelected: snapshot.currentSelection == .collection(collection.id),
                    isRotating: collection.isRotating,
                    isExternal: false,
                    keywords: "collection library \(collection.isRotating ? "rotating rotation" : "")"
                )
            }
            appendSection("Collections", entries: collectionEntries)

            for group in SourceNavigation.groups {
                let entries = group.providers.map { provider -> SourceNavigatorEntry in
                    let item = provider.sidebarItem
                    let capability = provider.sourceCapability
                    return SourceNavigatorEntry(
                        destination: .sidebar(item),
                        title: provider.displayName,
                        groupTitle: group.title,
                        symbolName: provider.sidebarSymbol,
                        detail: capability.badgeText,
                        footerGuidance: capability.footerGuidance,
                        isSelected: snapshot.currentSelection == item,
                        isRotating: false,
                        isExternal: false,
                        keywords: "\(provider.rawValue) \(group.title) \(capability.searchKeywords)"
                    )
                }
                appendSection(group.title, entries: entries)
            }
        }

        if scope == .all || scope == .websites {
            for group in SourceNavigation.websiteGroups {
                let entries = group.sites.map { site in
                    SourceNavigatorEntry(
                        destination: .website(name: site.name, url: site.url),
                        title: site.name,
                        groupTitle: group.title,
                        symbolName: "arrow.up.right.square",
                        detail: "Opens in Browser ↗",
                        footerGuidance: externalWebsiteGuidance,
                        isSelected: false,
                        isRotating: false,
                        isExternal: true,
                        keywords: "\(site.url.host ?? "") \(group.title) website external browser web"
                    )
                }
                appendSection("\(group.title) · External Websites", entries: entries)
            }
        }

        return result
    }
}

extension RemoteProviderID {
    var sidebarItem: SidebarItem {
        switch self {
        case .wallhaven: return .discover
        case .openverse: return .openverse
        case .cma: return .cma
        default: return .catalog(self)
        }
    }

    var sourceCapability: SourceCapability {
        switch self {
        case .weasyl, .flickr:
            return .textCatalogLinks
        case .artic, .cma, .locFreeToUse, .tysonTan, .portfolios, .opengameart, .blenderArchive, .wellcome:
            return .mixedImagesAndLinks
        case .wallhaven, .openverse, .met, .rijksmuseum, .nga, .saam,
             .inaturalist, .nasa, .plasma, .pepper, .revoyFramasoft, .endlessSky, .zeroAD, .morevna, .wesnoth:
            return .nativeImages
        }
    }

    var sidebarSymbol: String {
        switch self {
        case .wallhaven: return "globe"
        case .openverse: return "camera"
        case .cma, .met, .rijksmuseum, .nga, .saam, .artic: return "building.columns"
        case .wellcome, .locFreeToUse: return "books.vertical"
        case .plasma: return "desktopcomputer"
        case .tysonTan: return "person.crop.square"
        case .flickr: return "camera"
        case .weasyl: return "paintpalette"
        case .endlessSky: return "sparkles"
        case .pepper, .opengameart, .revoyFramasoft: return "paintbrush"
        case .blenderArchive, .morevna: return "film"
        case .zeroAD, .wesnoth: return "gamecontroller"
        case .inaturalist: return "leaf"
        case .nasa: return "sparkles"
        case .portfolios: return "person.crop.square"
        }
    }
}
