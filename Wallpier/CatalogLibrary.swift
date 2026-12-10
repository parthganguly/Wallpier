import CryptoKit
import Foundation
import ImageIO

typealias CatalogPageProgress = @MainActor ([WallpaperReference], Int?) -> Void

struct CatalogCreator: Codable, Equatable, Hashable {
    let id: String
    let name: String
}

struct CatalogRecord: Codable, Equatable, Hashable {
    let creator: CatalogCreator?
    /// The posting account a browse-only row names exactly, kept apart from `creator` so an account is
    /// never presented as the work's maker. Optional, so references saved by older builds still decode.
    let account: CatalogCreator?
    let credit: String?
    let browseOnly: Bool
    /// The source's native image size where it publishes a smaller rendition (Rijksmuseum); nil for every other source.
    let nativeWidth: Int?
    let nativeHeight: Int?
    let rightsStatement: String?
    let dateText: String?
    let gitBlobSHA1: String?
    let originalContentSHA1: String?

    init(creator: CatalogCreator? = nil, account: CatalogCreator? = nil, credit: String? = nil, browseOnly: Bool = false,
         nativeWidth: Int? = nil, nativeHeight: Int? = nil, rightsStatement: String? = nil,
         dateText: String? = nil, gitBlobSHA1: String? = nil, originalContentSHA1: String? = nil) {
        self.creator = creator
        self.account = account
        self.credit = credit
        self.browseOnly = browseOnly
        self.nativeWidth = nativeWidth
        self.nativeHeight = nativeHeight
        self.rightsStatement = rightsStatement
        self.dateText = dateText
        self.gitBlobSHA1 = gitBlobSHA1
        self.originalContentSHA1 = originalContentSHA1
    }

    /// A downloaded image is acceptable when it is the native size, or a never-upscaled rendition within a pixel of the
    /// native proportions. Always true where no native size is recorded.
    func acceptsDecoded(width: Int, height: Int) -> Bool {
        guard let nativeWidth, let nativeHeight else { return true }
        guard nativeWidth > 0, nativeHeight > 0, width > 0, height > 0, width <= nativeWidth, height <= nativeHeight else { return false }
        let expected = nativeWidth >= nativeHeight ? Double(width) * Double(nativeHeight) / Double(nativeWidth)
                                                   : Double(height) * Double(nativeWidth) / Double(nativeHeight)
        return abs((nativeWidth >= nativeHeight ? Double(height) : Double(width)) - expected) <= 1
    }
}

struct CatalogSearchOptions: Equatable {
    let query: String
    let creator: CatalogCreator?
    /// The posting account a search is pinned to (Flickr's account feed, Weasyl's gallery route);
    /// never set together with a creator search.
    let account: CatalogCreator?

    let rijksScope: RijksSearchScope
    let inaturalistLicense: INaturalistLicenseScope

    init(query: String, creator: CatalogCreator? = nil, account: CatalogCreator? = nil,
         rijksScope: RijksSearchScope = .title, inaturalistLicense: INaturalistLicenseScope = .cc0) {
        self.rijksScope = rijksScope
        self.inaturalistLicense = inaturalistLicense
        self.query = query
        self.creator = creator
        self.account = account
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
}

protocol CatalogAdapter {
    var id: RemoteProviderID { get }
    var endpoint: URL { get }
    var hosts: Set<String> { get }
    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool
    func allowsPage(_ url: URL, id: String) -> Bool
    /// A reviewed digest the downloaded original must match; nil for sources that don't pin bytes.
    func expectedSHA256(for id: String) -> String?
    /// Extra checks on the transferred bytes and response before an original is accepted; throws to reject.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws
    /// A published MD5 and exact length the downloaded file must match (the LoC manifest); nil for sources without one.
    func expectedMD5(for id: String) -> String?
    func expectedByteCount(for id: String) -> Int64?
    /// True when a download must match the pinned MD5 and length, and fails closed while none is known.
    var pinsDownloads: Bool { get }
    /// Text shown when the delivered file is smaller than the record's own dimensions; nil keeps the generic text.
    func servedReducedImageMessage(for id: String) -> String?
}

extension CatalogAdapter {
    func expectedSHA256(for id: String) -> String? { nil }
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {}
    func expectedMD5(for id: String) -> String? { nil }
    func expectedByteCount(for id: String) -> Int64? { nil }
    var pinsDownloads: Bool { false }
    func servedReducedImageMessage(for id: String) -> String? { nil }
}

enum CatalogURL {
    static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil && url.user == nil && url.password == nil
            && url.port == nil && url.fragment == nil
    }

    static func make(_ base: String, _ query: [URLQueryItem]) -> URL {
        var components = URLComponents(string: base)!
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    static func sameResource(_ first: URL, _ second: URL) -> Bool {
        isHTTPS(second) && first.absoluteString == second.absoluteString
    }
}

actor CatalogTransport {
    static let userAgent = "Wallpier/0.2"
    private let hosts: Set<String>
    private let client: NetworkClient
    private let userAgent: String
    private var retryAfter: Date?

    init(hosts: Set<String>, client: NetworkClient? = nil, userAgent: String = CatalogTransport.userAgent) {
        self.hosts = hosts
        self.userAgent = userAgent
        self.client = client ?? URLSessionNetworkClient.isolated(allowsRedirect: CatalogURL.sameResource)
    }

    func json<T: Decodable>(_ type: T.Type, from url: URL, maximumBytes: Int64 = 1_500_000,
                            revalidate: Bool = false) async throws -> T {
        let data = try await bytes(from: url, maximumBytes: maximumBytes, revalidate: revalidate)
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw RemoteProviderError.invalidData }
    }

    func bytes(from url: URL, maximumBytes: Int64 = 1_500_000, accept: String = "application/json",
               revalidate: Bool = false) async throws -> Data {
        let (file, _) = try await download(from: url, maximumBytes: maximumBytes, accept: accept, revalidate: revalidate)
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file)
    }

    func conditionalBytes(from url: URL, etag: String?, maximumBytes: Int64 = 1_500_000)
        async throws -> (data: Data?, etag: String?) {
        let (file, response) = try await download(from: url, maximumBytes: maximumBytes,
                                                  accept: "application/json", revalidate: true, etag: etag)
        defer { try? FileManager.default.removeItem(at: file) }
        let receivedTag = response.value(forHTTPHeaderField: "ETag") ?? etag
        return (response.statusCode == 304 ? nil : try Data(contentsOf: file), receivedTag)
    }

    func download(from url: URL, maximumBytes: Int64, accept: String,
                  revalidate: Bool, etag: String? = nil) async throws -> (URL, HTTPURLResponse) {
        try Task.checkCancellation()
        guard CatalogURL.isHTTPS(url), let host = url.host?.lowercased(), hosts.contains(host) else {
            throw RemoteProviderError.untrustedURL
        }
        if let retryAfter, retryAfter > Date() {
            throw RemoteProviderError.rateLimited(retryAfter: retryAfter.timeIntervalSinceNow)
        }
        var request = URLRequest(url: url, cachePolicy: revalidate ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if revalidate { request.setValue("no-cache", forHTTPHeaderField: "Cache-Control") }
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (file, response) = try await client.boundedDownload(for: request, maximumBytes: maximumBytes, maximumRedirects: 0)
        do {
            try Task.checkCancellation()
            guard let finalURL = response.url, CatalogURL.sameResource(url, finalURL) else { throw RemoteProviderError.untrustedURL }
            let githubRateLimit = host == "api.github.com" && response.statusCode == 403
                && (response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
                    || response.value(forHTTPHeaderField: "Retry-After") != nil)
            if response.statusCode == 429 || githubRateLimit {
                let wait = max(1, ProviderThrottle.retryAfter(from: response) ?? 60)
                // Other in-flight responses from this provider may already have set a longer cooldown.
                let now = Date()
                let effectiveWait = max(wait, retryAfter?.timeIntervalSince(now) ?? 0)
                retryAfter = now.addingTimeInterval(effectiveWait)
                throw RemoteProviderError.rateLimited(retryAfter: effectiveWait)
            }
            guard (200...299).contains(response.statusCode) || (response.statusCode == 304 && etag != nil) else {
                throw RemoteProviderError.httpStatus(response.statusCode)
            }
            return (file, response)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

/// Provider-specific search and validation, with one transport per source so throttling stays local to it.
final class CatalogLibrary {
    private static func makeAdapters(sharesPepperCache: Bool = true) -> [RemoteProviderID: any CatalogAdapter] {
        let sources: [any CatalogAdapter] = [
            MetCatalogAdapter(), WellcomeCatalogAdapter(), NASACatalogAdapter(),
            PlasmaCatalogAdapter(), PepperCatalogAdapter(sharesCache: sharesPepperCache), INaturalistCatalogAdapter(), PortfolioCatalogAdapter(),
            OpenGameArtCatalogAdapter(), RijksCatalogAdapter(), LOCCatalogAdapter(), EndlessSkyCatalogAdapter(),
            NGACatalogAdapter(), WeasylCatalogAdapter(), FlickrFeedAdapter(), TysonTanCatalogAdapter(),
            SAAMCatalogAdapter(), ArticCatalogAdapter(), BlenderArchiveCatalogAdapter(),
            RevoyFramasoftCatalogAdapter(), ZeroADCatalogAdapter(), MorevnaCatalogAdapter(), WesnothCatalogAdapter()
        ]
        return Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
    }

    /// Static policy routing (media, page and digest rules), shared by every library.
    private static let adapters = makeAdapters()

    /// This library's own adapters, so a stateful source (Rijksmuseum's cursor chain) never leaks between libraries.
    private let live: [RemoteProviderID: any CatalogAdapter]
    private let transports: [RemoteProviderID: CatalogTransport]
    static let maximumOriginalBytes: Int64 = 40 * 1_024 * 1_024
    static let maximumImagePixels = 54_000_000

    init(client: NetworkClient? = nil) {
        live = Self.makeAdapters(sharesPepperCache: client == nil)
        transports = Self.adapters.mapValues { adapter in
            let userAgent = adapter.id == .artic ? ArticCatalogAdapter.mediaUserAgent : CatalogTransport.userAgent
            return CatalogTransport(hosts: adapter.hosts, client: client, userAgent: userAgent)
        }
    }

    static func endpoint(for provider: RemoteProviderID) -> URL? { adapters[provider]?.endpoint }

    static func supportsOrderedProgress(_ provider: RemoteProviderID) -> Bool {
        provider == .met || provider == .rijksmuseum || provider == .pepper
    }

    func search(_ provider: RemoteProviderID, query: CatalogSearchOptions, page: Int,
                onOrderedProgress: CatalogPageProgress? = nil) async throws -> RemoteSearchPage {
        guard page >= 1, let adapter = live[provider], let transport = transports[provider] else {
            throw RemoteProviderError.unsupportedProvider
        }
        if let onOrderedProgress {
            if let met = adapter as? MetCatalogAdapter {
                return try await met.search(query, page: page, transport: transport, onOrderedProgress: onOrderedProgress)
            }
            if let rijks = adapter as? RijksCatalogAdapter {
                return try await rijks.search(query, page: page, transport: transport, progress: onOrderedProgress)
            }
            if let pepper = adapter as? PepperCatalogAdapter {
                return try await pepper.search(query, page: page, transport: transport, progress: onOrderedProgress)
            }
        }
        return try await adapter.search(query, page: page, transport: transport)
    }

    /// Unified search may try a qualified title/maker and medium when the NGA literal misses.
    /// The source's normal search field continues to use its original phrase matching.
    func searchNGA(_ query: CatalogSearchOptions, page: Int, mediumFallback: NGACorpus.MediumQuery) async throws -> RemoteSearchPage {
        guard page >= 1, let adapter = live[.nga] as? NGACatalogAdapter else { throw RemoteProviderError.unsupportedProvider }
        return try await adapter.search(query, page: page, mediumFallback: mediumFallback)
    }

    func checkedReference(for reference: WallpaperReference) async throws -> WallpaperReference {
        guard let provider = reference.provider, let adapter = live[provider], let transport = transports[provider] else {
            throw RemoteProviderError.unsupportedProvider
        }
        if provider == .portfolios, adapter.expectedSHA256(for: reference.wallpaperID) == nil {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        if let restriction = reference.useRestriction { throw restriction }
        do {
            var current = try await adapter.refresh(reference, transport: transport)
            guard current.identityKey == reference.identityKey, current.useRestriction == nil,
                  current.allowsAttributedRefresh(from: reference) else {
                throw RemoteProviderError.catalogOriginalIneligible
            }
            // A pinned source must have its digest and length in hand before anything is downloaded or reused.
            if adapter.pinsDownloads, adapter.expectedMD5(for: current.wallpaperID) == nil {
                throw RemoteProviderError.catalogOriginalIneligible
            }
            current.cachedLocalPath = current.originalURL == reference.originalURL ? reference.cachedLocalPath : nil
            return current
        } catch RemoteProviderError.notOpenAccess {
            throw RemoteProviderError.catalogOriginalIneligible
        }
    }

    func downloadOriginal(for currentReference: WallpaperReference) async throws -> (file: URL, reference: WallpaperReference) {
        var current = currentReference
        guard let provider = current.provider, let adapter = Self.adapters[provider], let transport = transports[provider],
              Self.canUse(current) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let maximumBytes = provider == .artic || provider == .morevna || provider == .wesnoth || provider == .portfolios || provider == .plasma
            ? adapter.expectedByteCount(for: current.wallpaperID) ?? Self.maximumOriginalBytes
            : Self.maximumOriginalBytes
        let (file, response) = try await transport.download(from: current.originalURL, maximumBytes: maximumBytes,
                                                            accept: "image/jpeg, image/png", revalidate: false)
        do {
            try Task.checkCancellation()
            try adapter.validateDownload(file, response: response, for: current)
            let mime = response.mimeType?.lowercased()
            let genericMIME = mime == "application/octet-stream" || (adapter.pinsDownloads && mime == "binary/octet-stream")
            guard let image = Self.inspect(file), mime == image.mime || genericMIME else { throw RemoteProviderError.mediaRejected }
            // A source with a native size must deliver a JPEG that says so, not a bare octet-stream.
            if current.catalog?.nativeWidth != nil, mime != "image/jpeg" || image.mime != "image/jpeg" {
                throw RemoteProviderError.mediaRejected
            }
            guard Self.matches(image.width, image.height, reference: current) else {
                throw adapter.servedReducedImageMessage(for: current.wallpaperID)
                    .map(RemoteProviderError.servedReducedImage) ?? RemoteProviderError.mediaRejected
            }
            if let pinned = adapter.expectedSHA256(for: current.wallpaperID),
               try WallpaperHistoryStore.sha256(of: file) != pinned { throw RemoteProviderError.mediaRejected }
            // The dataset's own JPEG, of exactly the manifest's length and MD5; anything else is not that file.
            if adapter.pinsDownloads, !(image.mime == "image/jpeg" && Self.matchesManifest(file, adapter: adapter, id: current.wallpaperID)) {
                throw RemoteProviderError.mediaRejected
            }
            if let blob = current.catalog?.gitBlobSHA1, try !Self.hasGitBlobIdentity(blob, size: image.size, file: file) {
                throw RemoteProviderError.mediaRejected
            }
            current.width = image.width
            current.height = image.height
            return (file, current)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    static func originalSize(_ url: URL) -> (width: Int, height: Int)? {
        inspect(url).map { ($0.width, $0.height) }
    }

    static func isFaithfulOriginal(_ url: URL, reference: WallpaperReference) -> Bool {
        guard let image = inspect(url), matches(image.width, image.height, reference: reference) else { return false }
        if let provider = reference.provider, let adapter = adapters[provider], adapter.pinsDownloads {
            return image.mime == "image/jpeg" && matchesManifest(url, adapter: adapter, id: reference.wallpaperID)
        }
        if let blob = reference.catalog?.gitBlobSHA1,
           (try? hasGitBlobIdentity(blob, size: image.size, file: url)) != true { return false }
        if let provider = reference.provider, let pinned = adapters[provider]?.expectedSHA256(for: reference.wallpaperID) {
            return (try? WallpaperHistoryStore.sha256(of: url)) == pinned
        }
        return true
    }

    /// Git object identity for the bytes at `file`: the SHA-1 of `blob <size>\0` + contents, exactly as the
    /// source's own listing reported it at the pinned commit. Bounded streaming, like the SHA-256 pin.
    static func hasGitBlobIdentity(_ gitBlobSHA1: String, size: Int, file: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = Insecure.SHA1()
        digest.update(data: Data("blob \(size)\0".utf8))
        while let chunk = try handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined() == gitBlobSHA1.lowercased()
    }

    static func thumbnail(for reference: WallpaperReference, large: Bool) -> URL? {
        guard let provider = reference.provider, let adapter = adapters[provider], reference.catalog != nil else { return nil }
        let url = large ? reference.previewURL : reference.thumbnailURL
        return adapter.allowsMedia(url, id: reference.wallpaperID, original: false) ? url : nil
    }

    static func sourcePage(for reference: WallpaperReference) -> URL? {
        guard let provider = reference.provider,
              adapters[provider]?.allowsPage(reference.sourcePageURL, id: reference.wallpaperID) == true else { return nil }
        return reference.sourcePageURL
    }

    static func licensePage(for reference: WallpaperReference) -> URL? {
        guard let url = reference.licenseURL, CatalogURL.isHTTPS(url), url.query == nil else { return nil }
        switch url.host?.lowercased() {
        case "creativecommons.org":
            return url.path.hasPrefix("/licenses/") || url.path.hasPrefix("/publicdomain/") ? url : nil
        case "www.gnu.org": return url.path.hasPrefix("/licenses/") ? url : nil
        case "www.nasa.gov": return url.path == "/nasa-brand-center/images-and-media" ? url : nil
        case "www.jpl.nasa.gov": return ["/jpl-image-use-policy", "/jpl-image-use-policy/"].contains(url.path) ? url : nil
        case "www.nga.gov": return url.path == NGACatalogAdapter.policyPage.path ? url : nil
        default: return nil
        }
    }

    static func canUse(_ reference: WallpaperReference) -> Bool {
        guard let provider = reference.provider, let adapter = adapters[provider], reference.catalog?.browseOnly == false,
              reference.license != nil, !reference.requiresPortableCredit || reference.imageAttribution != nil else { return false }
        return adapter.allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true)
    }

    /// The only addresses whose WebP the thumbnail provider may decode: a pinned 0 A.D. screenshot's exact preview.
    static func allowsWebPPreview(_ url: URL) -> Bool { ZeroADCatalogAdapter.isPublishedPreview(url) }

    static func isMediaHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return adapters.values.contains { $0.hosts.contains(host) }
    }

    private static func matchesManifest(_ file: URL, adapter: any CatalogAdapter, id: String) -> Bool {
        guard let md5 = adapter.expectedMD5(for: id), let length = adapter.expectedByteCount(for: id),
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) == length else { return false }
        return (try? LOCCatalogAdapter.md5(of: file)) == md5
    }

    private static func matches(_ width: Int, _ height: Int, reference: WallpaperReference) -> Bool {
        (reference.width == 0 || reference.width == width) && (reference.height == 0 || reference.height == height)
            && (reference.catalog?.acceptsDecoded(width: width, height: height) ?? true)
    }

    private static func inspect(_ url: URL) -> (width: Int, height: Int, mime: String, size: Int)? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= maximumOriginalBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height),
              width * height <= maximumImagePixels else { return nil }
        switch type {
        case "public.jpeg": return (width, height, "image/jpeg", size)
        case "public.png": return (width, height, "image/png", size)
        default: return nil
        }
    }
}
