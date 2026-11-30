import Foundation

/// One list drives both the sidebar groups and the View > Discover Sources menu, so they cannot drift.
/// At stack merge, add a new native provider by appending it to its group here (plus its symbol below).
enum SourceNavigation {
    struct Group {
        let title: String
        let providers: [RemoteProviderID]
    }

    static let groups: [Group] = [
        Group(title: "Museums & Archives", providers: [.cma, .met, .wellcome, .rijksmuseum, .locFreeToUse, .nga]),
        Group(title: "Photography & Space", providers: [.openverse, .inaturalist, .nasa]),
        Group(title: "Wallpapers & Digital", providers: [.wallhaven, .plasma, .pepper, .portfolios, .opengameart, .endlessSky])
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
            site("Weasyl", "https://www.weasyl.com/frontpage"), site("Flickr", "https://www.flickr.com/explore"),
            site("Weasyl", "https://www.weasyl.com/"),
            // A pinboard, not a gallery with downloads: browsing only, never imported from.
            site("Pinterest", "https://www.pinterest.com/"),
            // Official root per the Artfol terms of service URL (artfol.app), not www.
            site("Artfol", "https://artfol.app/"), site("Flickr Explore", "https://www.flickr.com/explore")
        ]),
        WebsiteGroup(title: "Specialist", sites: [
            site("The Rookies", "https://www.therookies.co/"), site("ART street", "https://medibang.com/"),
            site("VGen", "https://vgen.co/"), site("Lospec Gallery", "https://lospec.com/gallery"),
            site("Pixel Joint", "https://pixeljoint.com/"), site("Tyson Tan", "https://tysontan.com/gallery/gallery-mascots/"),
            site("Wallpaper Abyss", "https://wall.alphacoders.com/")
        ]),
        WebsiteGroup(title: "Institutions", sites: [
            site("Art Institute of Chicago", "https://www.artic.edu/collection"),
            site("Smithsonian American Art Museum", "https://americanart.si.edu/collections"),
            site("Smithsonian Open Access", "https://www.si.edu/openaccess"),
            site("National Gallery of Art", "https://www.nga.gov/artworks"),
        ])
    ]
}

extension RemoteProviderID {
    var sidebarSymbol: String {
        switch self {
        case .wallhaven: return "globe"
        case .openverse: return "camera"
        case .cma, .met, .rijksmuseum, .nga: return "building.columns"
        case .wellcome, .locFreeToUse: return "books.vertical"
        case .plasma: return "desktopcomputer"
        case .pepper, .opengameart: return "paintbrush"
        case .inaturalist: return "leaf"
        case .nasa, .endlessSky: return "sparkles"
        case .portfolios: return "person.crop.square"
        }
    }
}
