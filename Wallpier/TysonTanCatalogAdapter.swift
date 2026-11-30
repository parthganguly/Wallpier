import Foundation

// Tyson Tan's open-source mascot gallery (tysontan.com), as a catalog adapter over the site's own
// documented WordPress REST collection — never the HTML site or any private route.
//
// The only requests ever issued are pages of the observed collection query,
// `wp-json/wp/v2/posts?categories=53&per_page=15&page=N&_fields=…`, and the page count comes from the
// response's `X-WP-TotalPages` header, never a constant here. Search text runs locally over that
// freshly fetched corpus; a query never reaches the API. A record is shown only when the collection
// itself reports the verified author (3, "Tyson Tan (钛山)") and the verified mascots category (53);
// anything else is counted as hidden.
//
// Rights: the site states its content is the author's, CC BY-SA unless otherwise noted. A record
// carries media only through the author's own caption-bound grant: a figure whose caption repeats the
// post's exact title and whose "Download Fullsize" anchor is a directly linked raster on his host
// under /wp-content/uploads/. The preview is that same figure's own rendition, and only when it is a
// different file than the original, so a grid thumbnail is never a full-size download. Captions with
// a different title (drafts, comparisons), another label, third-party material, or a missing exact
// raster leave the record text-only: its exact metadata and clickable source page, and no image
// request at all. No work, page count or URL is hardcoded beyond that verified scope; the works come
// from the live collection each search.

struct TysonTanCatalogAdapter: CatalogAdapter {
    static let apiHost = "tysontan.com"
    /// The author the site's own user record reports: `/wp-json/wp/v2/users/3` is "Tyson Tan (钛山)".
    static let authorID = 3
    /// The verified mascots gallery category the collection is read from.
    static let categoryID = 53
    /// The observed page size; the request URL keeps this exact shape.
    static let perPage = 15
    /// A safety bound on a runaway page header; the collection's own header says how many pages exist.
    static let maximumPages = 100
    static let uploadsPath = "/wp-content/uploads/"
    /// The label the author's own captions give the full-size figure.
    static let fullsizeLabel = "Download Fullsize"
    /// Raster types an accepted link may point at. The `.zip` source bundles never qualify.
    static let rasterExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    private static let bySA = "https://creativecommons.org/licenses/by-sa/4.0/"
    /// The site-wide statement: the author's content is CC BY-SA unless otherwise noted.
    static let licenseName = "CC BY-SA"
    static let creator = CatalogCreator(id: "3", name: "Tyson Tan (钛山)")

    var id: RemoteProviderID { .tysonTan }
    var endpoint: URL { URL(string: "https://tysontan.com/")! }
    var hosts: Set<String> { [Self.apiHost] }

    // MARK: Typed records

    struct RenderedField: Decodable { let rendered: String? }

    /// One post of the collection, decoded from exactly the fields the request asks for.
    struct Post: Decodable {
        let id: Int?
        let author: Int?
        let title: RenderedField?
        let link: String?
        let categories: [Int]?
        let modified_gmt: String?
        let featured_media: Int?
        let content: RenderedField?
    }

    /// The author's own grant for one figure: the full-size raster and its rendition.
    struct FullsizeFigure: Equatable {
        let original: URL
        let preview: URL
    }

    // MARK: The one observed request

    /// The collection query exactly as observed; the page number is the only thing that varies.
    static func postsURL(page: Int) -> URL {
        var components = URLComponents(string: "https://\(apiHost)/wp-json/wp/v2/posts")!
        components.queryItems = [
            URLQueryItem(name: "categories", value: String(categoryID)),
            URLQueryItem(name: "per_page", value: String(perPage)),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "_fields", value: "id,author,title,link,categories,modified_gmt,featured_media,content"),
        ]
        return components.url!
    }

    /// One collection page. The page count is the provider's own header, never a constant here.
    private func page(_ number: Int, transport: CatalogTransport) async throws -> (posts: [Post], totalPages: Int) {
        let (file, response) = try await transport.download(from: Self.postsURL(page: number), maximumBytes: 4_000_000,
                                                            accept: "application/json", revalidate: false)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let data = try? Data(contentsOf: file), let posts = try? JSONDecoder().decode([Post].self, from: data) else {
            throw RemoteProviderError.invalidData
        }
        let header = response.value(forHTTPHeaderField: "X-WP-TotalPages")
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 1
        return (posts, min(max(header, 1), Self.maximumPages))
    }

    /// Every page the headers report, in order, each fetched fresh.
    private func corpus(_ transport: CatalogTransport) async throws -> [Post] {
        let first = try await page(1, transport: transport)
        var records = first.posts
        var number = 2
        while number <= first.totalPages {
            let next = try await page(number, transport: transport)
            guard !next.posts.isEmpty else { break }
            records += next.posts
            number += 1
        }
        return records
    }

    // MARK: Search

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let requested = max(1, page)
        guard requested == 1 else {
            // The whole corpus is served at once; there is no second page to ask for.
            return RemoteSearchPage(wallpapers: [], currentPage: requested, lastPage: 1, total: 0,
                                    rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
        }
        let records = try await corpus(transport)
        let query = options.trimmedQuery
        var wallpapers: [WallpaperReference] = []
        var hidden = 0
        var seen = Set<String>()
        for post in records {
            guard let reference = Self.reference(from: post), seen.insert(reference.wallpaperID).inserted else {
                hidden += 1
                continue
            }
            // The creator pivot keeps one artist's works; the verified author is the only one there is.
            if let creator = options.creator, creator.id != reference.catalog?.creator?.id { continue }
            if !query.isEmpty, !DisplayText.clean(reference.title).localizedStandardContains(query) { continue }
            wallpapers.append(reference)
        }
        return RemoteSearchPage(wallpapers: wallpapers, currentPage: 1, lastPage: 1, total: wallpapers.count,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil), hiddenCount: hidden)
    }

    // MARK: Refresh

    /// Fresh rights: the record again, from a fresh fetch of the same observed collection pages.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let identifier = Self.identifier(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let records = try await corpus(transport)
        guard let fresh = records.first(where: { $0.id == identifier }).flatMap(Self.reference(from:)),
              fresh.wallpaperID == reference.wallpaperID else { throw RemoteProviderError.catalogOriginalIneligible }
        return fresh
    }

    // MARK: Mapping

    /// A record by the verified author in the verified category, with media only through the author's
    /// own caption-bound grant; without one, the record is text-only.
    static func reference(from post: Post) -> WallpaperReference? {
        guard let identifier = post.id, (1...9_999_999).contains(identifier), post.author == authorID,
              post.categories?.contains(categoryID) == true,
              let rawTitle = post.title?.rendered, !DisplayText.clean(rawTitle).isEmpty,
              let linkText = post.link, let page = URL(string: linkText), isPageURL(page) else { return nil }
        // Unknown full-size dimensions stay 0×0; a rendition's size is never presented as the original's.
        var original = page, preview = page
        var catalog = CatalogRecord(creator: creator, credit: "© Tyson Tan (钛山)", browseOnly: true)
        if let content = post.content?.rendered, let figure = fullsizeFigure(in: content, title: rawTitle) {
            original = figure.original
            preview = figure.preview
            catalog = CatalogRecord(creator: creator, credit: "© Tyson Tan (钛山)", browseOnly: false)
        }
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.tysonTan.rawValue, wallpaperID: String(identifier),
            sourcePageURL: page, originalURL: original, previewURL: preview, thumbnailURL: preview,
            width: 0, height: 0, uploader: creator.name, tags: ["mascot"], cachedLocalPath: nil,
            title: rawTitle, license: catalog.browseOnly ? nil : licenseName,
            licenseVersion: catalog.browseOnly ? nil : "4.0",
            licenseURL: catalog.browseOnly ? nil : URL(string: bySA),
            catalog: catalog)
    }

    static func identifier(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 8, let value = Int(text), (1...9_999_999).contains(value) else { return nil }
        return value
    }

    // MARK: The author's caption-bound grant

    /// The figure whose caption repeats the post's exact title and whose "Download Fullsize" anchor is a
    /// directly linked raster in the uploads path. Everything else — a draft's caption with a different
    /// title, another label, another host, the `.zip` source bundle — is not a grant. The preview is
    /// the same figure's own rendition, and never the original file itself.
    static func fullsizeFigure(in content: String, title: String) -> FullsizeFigure? {
        let text = DisplayText.clean(content).lowercased()
        let restrictions = ["all rights reserved", "do not redistribute", "display only", "non-commercial use"]
        guard !restrictions.contains(where: { text.contains($0) }) else { return nil }
        let wanted = DisplayText.clean(title)
        var search = content.startIndex
        while let open = content.range(of: "<figure", range: search..<content.endIndex) {
            guard let close = content.range(of: "</figure>", range: open.upperBound..<content.endIndex) else { break }
            let block = String(content[open.lowerBound..<close.upperBound])
            if let caption = caption(of: block), figureTitle(caption) == wanted,
               let labeled = labeledLink(in: caption, label: fullsizeLabel).flatMap(mediaURL),
               let preview = firstImage(in: block).flatMap(mediaURL), preview != labeled {
                return FullsizeFigure(original: labeled, preview: preview)
            }
            search = close.upperBound
        }
        return nil
    }

    /// The caption text before its first separator, cleaned for comparison the way all source text is shown.
    static func figureTitle(_ caption: String) -> String {
        DisplayText.clean(caption.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init))
    }

    private static func caption(of block: String) -> String? {
        guard let open = block.range(of: "<figcaption"),
              let start = block[open.upperBound...].firstIndex(of: ">"),
              let close = block.range(of: "</figcaption>", range: start..<block.endIndex) else { return nil }
        return String(block[block.index(after: start)..<close.lowerBound])
    }

    /// The href of the first anchor in the caption whose text is exactly the label.
    static func labeledLink(in caption: String, label: String) -> String? {
        var search = caption.startIndex
        while let open = caption.range(of: "<a ", range: search..<caption.endIndex) {
            guard let close = caption.range(of: "</a>", range: open.upperBound..<caption.endIndex) else { break }
            let anchor = caption[open.upperBound..<close.lowerBound]
            search = close.upperBound
            guard let tagEnd = anchor.firstIndex(of: ">"),
                  let hrefStart = anchor[..<tagEnd].range(of: "href=\"")?.upperBound,
                  let hrefEnd = anchor[hrefStart..<tagEnd].firstIndex(of: "\"") else { continue }
            let text = DisplayText.clean(String(anchor[anchor.index(after: tagEnd)...]))
            if text.compare(label, options: .caseInsensitive) == .orderedSame {
                return String(anchor[hrefStart..<hrefEnd])
            }
        }
        return nil
    }

    /// The first image element's src inside the figure: the author's own rendition of that figure.
    static func firstImage(in block: String) -> String? {
        guard let image = block.range(of: "<img"),
              let source = block.range(of: "src=\"", range: image.upperBound..<block.endIndex),
              let end = block.range(of: "\"", range: source.upperBound..<block.endIndex) else { return nil }
        return String(block[source.upperBound..<end.lowerBound])
    }

    // MARK: URL policy

    /// A directly linked raster on the author's own host, under the one uploads path. A query, a
    /// fragment, a traversal, another host or path, or a non-raster file never qualifies.
    static func mediaURL(_ text: String) -> URL? {
        guard let url = URL(string: text), CatalogURL.isHTTPS(url), url.query == nil,
              url.host?.lowercased() == apiHost,
              let rawPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              let path = rawPath.removingPercentEncoding, path.hasPrefix(uploadsPath), !path.contains(".."),
              rasterExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    static func isPageURL(_ url: URL) -> Bool {
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == apiHost, url.query == nil,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return false }
        return path.hasPrefix("/gallery/gallery-mascots/") && path.hasSuffix("/") && !path.contains("..")
    }

    /// Shape only: references carry URLs extracted from the record's own caption, and refresh derives
    /// them again from a fresh fetch before any download, so a substituted address never loads.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        Self.identifier(id) != nil && Self.mediaURL(url.absoluteString) != nil
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.identifier(id) != nil && Self.isPageURL(url)
    }
}
