import Foundation
import ImageIO

enum WallhavenEndpoint {
    private static let baseURL = URL(string: "https://wallhaven.cc/api/v1")!

    static func searchURL(options: WallhavenSearchOptions, page: Int) -> URL {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("search"),
            resolvingAgainstBaseURL: false
        )!
        var items: [URLQueryItem] = []
        let query = options.trimmedQuery
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        items.append(URLQueryItem(name: "categories", value: options.category.rawValue))
        items.append(URLQueryItem(name: "purity", value: "100"))
        let sorting = options.effectiveSorting
        items.append(URLQueryItem(name: "sorting", value: sorting.rawValue))
        items.append(URLQueryItem(name: "order", value: "desc"))
        if sorting == .toplist {
            items.append(URLQueryItem(name: "topRange", value: "1M"))
        }
        if let minimumResolution = options.minimumResolution {
            items.append(URLQueryItem(name: "atleast", value: minimumResolution))
        }
        if options.aspectRatio != .any {
            items.append(URLQueryItem(name: "ratios", value: options.aspectRatio.rawValue))
        }
        items.append(URLQueryItem(name: "page", value: String(max(1, page))))
        components.queryItems = items
        return components.url!
    }

    static func detailsURL(id: String) -> URL {
        baseURL.appendingPathComponent("w").appendingPathComponent(id)
    }
}

actor WallhavenProvider: RemoteWallpaperProvider {
    nonisolated let identifier = "wallhaven"

    private struct SearchCacheEntry {
        let insertedAt: Date
        let page: RemoteSearchPage
    }

    private let client: NetworkClient
    private let decoder = JSONDecoder()
    private let cacheLifetime: TimeInterval
    private var searchCache: [URL: SearchCacheEntry] = [:]
    private var detailCache: [String: WallpaperReference] = [:]
    /// The API and the original-image host limit separately, so each keeps its own backoff.
    private enum Origin { case api, originals }
    private var retryNotBefore: [Origin: Date] = [:]

    init(client: NetworkClient = URLSessionNetworkClient(), cacheLifetime: TimeInterval = 300) {
        self.client = client
        self.cacheLifetime = cacheLifetime
    }

    func search(options: WallhavenSearchOptions, page: Int) async throws -> RemoteSearchPage {
        let url = WallhavenEndpoint.searchURL(options: options, page: page)
        if let cached = searchCache[url], Date().timeIntervalSince(cached.insertedAt) < cacheLifetime {
            return cached.page
        }

        let (data, response) = try await dataWithTransientRetry(for: request(url: url))
        try validate(response)
        let payload: WallhavenSearchResponse
        do {
            payload = try decoder.decode(WallhavenSearchResponse.self, from: data)
        } catch {
            throw RemoteProviderError.invalidData
        }

        let wallpapers = try payload.data.map { try $0.reference(providerIdentifier: identifier) }
        let result = RemoteSearchPage(
            wallpapers: wallpapers,
            currentPage: payload.meta.currentPage,
            lastPage: payload.meta.lastPage,
            total: payload.meta.total,
            rateLimit: Self.rateLimit(from: response)
        )
        searchCache[url] = SearchCacheEntry(insertedAt: Date(), page: result)
        if searchCache.count > 12,
           let oldest = searchCache.min(by: { $0.value.insertedAt < $1.value.insertedAt })?.key {
            searchCache.removeValue(forKey: oldest)
        }
        return result
    }

    func fetchDetails(for reference: WallpaperReference) async throws -> WallpaperReference {
        if var cached = detailCache[reference.identityKey] {
            cached.cachedLocalPath = reference.cachedLocalPath
            return cached
        }

        let (data, response) = try await dataWithTransientRetry(
            for: request(url: WallhavenEndpoint.detailsURL(id: reference.wallpaperID))
        )
        try validate(response)
        let payload: WallhavenDetailResponse
        do {
            payload = try decoder.decode(WallhavenDetailResponse.self, from: data)
        } catch {
            throw RemoteProviderError.invalidData
        }
        var detailed = try payload.data.reference(providerIdentifier: identifier)
        detailed.cachedLocalPath = reference.cachedLocalPath
        detailCache[reference.identityKey] = detailed
        if detailCache.count > 100,
           let key = detailCache.keys.first(where: { $0 != reference.identityKey }) {
            detailCache.removeValue(forKey: key)
        }
        return detailed
    }

    func downloadOriginal(for reference: WallpaperReference) async throws -> URL {
        try checkBackoff(.originals)
        var downloadRequest = request(url: reference.originalURL)
        downloadRequest.setValue("image/*", forHTTPHeaderField: "Accept")
        let (temporaryURL, response) = try await client.download(for: downloadRequest)
        do {
            try validate(response, origin: .originals)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
        guard response.expectedContentLength != 0 else {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw RemoteProviderError.originalUnavailable
        }
        return temporaryURL
    }

    func checkedExportOriginal(for snapshot: WallpaperReference) async throws -> WallhavenExportOriginal {
        let id = snapshot.wallpaperID
        guard snapshot.providerIdentifier == identifier, (6...8).contains(id.utf8.count),
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else {
            throw RemoteProviderError.untrustedURL
        }
        try checkBackoff(.api)
        let url = WallhavenEndpoint.detailsURL(id: id)
        var fresh = request(url: url)
        fresh.cachePolicy = .reloadIgnoringLocalCacheData
        fresh.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (file, response) = try await client.boundedDownload(for: fresh, maximumBytes: 1_000_000, maximumRedirects: 0)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard response.url == url else { throw RemoteProviderError.untrustedURL }
        if response.statusCode == 401 { throw RemoteProviderError.originalUnavailable }
        try validate(response)
        guard let payload = try? decoder.decode(WallhavenDetailResponse.self, from: Data(contentsOf: file)) else {
            throw RemoteProviderError.invalidData
        }
        let listing = payload.data
        guard listing.id == id, listing.url.absoluteString == "https://wallhaven.cc/w/\(id)" else {
            throw RemoteProviderError.untrustedURL
        }
        guard listing.purity == "sfw" else { throw WallhavenExportOriginal.Restricted() }
        guard let format = WallhavenExportOriginal.Format(mime: listing.fileType), let byteCount = listing.fileSize,
              byteCount > 0, (1...16_384).contains(listing.dimensionX), (1...16_384).contains(listing.dimensionY),
              listing.dimensionX * listing.dimensionY <= CatalogLibrary.maximumImagePixels else {
            throw RemoteProviderError.invalidData
        }
        guard byteCount <= WallhavenExportOriginal.maximumBytes else { throw RemoteProviderError.originalTooLarge }
        let fullPath = "https://w.wallhaven.cc/full/\(id.prefix(2))/wallhaven-\(id).\(format.rawValue)"
        guard listing.path.absoluteString == fullPath else { throw RemoteProviderError.untrustedURL }
        var reference = try listing.reference(providerIdentifier: identifier)
        reference.cachedLocalPath = snapshot.originalURL == reference.originalURL ? snapshot.cachedLocalPath : nil
        return WallhavenExportOriginal(reference: reference, format: format, byteCount: byteCount)
    }

    func downloadExportOriginal(_ original: WallhavenExportOriginal) async throws -> URL {
        try checkBackoff(.originals)
        let url = original.reference.originalURL
        var originalRequest = request(url: url)
        originalRequest.setValue(original.format.mime, forHTTPHeaderField: "Accept")
        let (file, response) = try await client.boundedDownload(for: originalRequest, maximumBytes: original.byteCount,
                                                                maximumRedirects: 0)
        do {
            try Task.checkCancellation()
            guard response.url == url else { throw RemoteProviderError.untrustedURL }
            try validate(response, origin: .originals)
            guard response.mimeType?.lowercased() == original.format.mime, original.accepts(file) else {
                throw RemoteProviderError.invalidData
            }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    private func request(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Wallpier/0.2", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func dataWithTransientRetry(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var lastResult: (Data, HTTPURLResponse)?
        for attempt in 0..<2 {
            try Task.checkCancellation()
            try checkBackoff(.api)
            let result = try await client.data(for: request)
            lastResult = result
            if attempt == 0, [502, 503, 504].contains(result.1.statusCode) {
                try await Task.sleep(nanoseconds: 750_000_000)
                continue
            }
            return result
        }
        return lastResult!
    }

    private func validate(_ response: HTTPURLResponse, origin: Origin = .api) throws {
        if response.statusCode == 429 {
            let delay = max(1, ProviderThrottle.retryAfter(from: response) ?? 60)
            retryNotBefore[origin] = Date().addingTimeInterval(delay)
            throw RemoteProviderError.rateLimited(retryAfter: delay)
        }
        let limits = Self.rateLimit(from: response)
        if limits.remaining == 0, let reset = limits.resetDate, reset > Date() {
            retryNotBefore[origin] = reset
        }
        guard (200...299).contains(response.statusCode) else {
            if response.statusCode == 404 {
                throw RemoteProviderError.originalUnavailable
            }
            throw RemoteProviderError.httpStatus(response.statusCode)
        }
    }

    private func checkBackoff(_ origin: Origin) throws {
        if let retryNotBefore = retryNotBefore[origin], retryNotBefore > Date() {
            throw RemoteProviderError.rateLimited(retryAfter: retryNotBefore.timeIntervalSinceNow)
        }
    }

    private static func rateLimit(from response: HTTPURLResponse) -> ProviderRateLimit {
        ProviderRateLimit(
            limit: integerHeader("x-ratelimit-limit", response: response),
            remaining: integerHeader("x-ratelimit-remaining", response: response),
            resetDate: ProviderThrottle.resetDate(from: response)
        )
    }

    private static func integerHeader(_ name: String, response: HTTPURLResponse) -> Int? {
        response.value(forHTTPHeaderField: name).flatMap(Int.init)
    }
}

struct WallhavenExportOriginal {
    static let maximumBytes: Int64 = 40 * 1_024 * 1_024
    let reference: WallpaperReference
    fileprivate let format: Format
    fileprivate let byteCount: Int64

    struct Restricted: LocalizedError {
        var errorDescription: String? { "Only SFW Wallhaven images can be downloaded." }
    }

    fileprivate enum Format: String, Sendable {
        case jpg, png

        init?(mime: String?) {
            switch mime {
            case "image/jpeg": self = .jpg
            case "image/png": self = .png
            default: return nil
            }
        }

        var mime: String { self == .jpg ? "image/jpeg" : "image/png" }
        var type: String { self == .jpg ? "public.jpeg" : "public.png" }
    }

    func accepts(_ file: URL) -> Bool {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, Int64(size) == byteCount,
              let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) == 1,
              (CGImageSourceGetType(source) as String?) == format.type else { return false }
        return OpenverseProvider.isFaithfulOriginal(at: file, for: reference)
    }
}

private struct WallhavenSearchResponse: Decodable {
    let data: [WallhavenListing]
    let meta: Meta

    struct Meta: Decodable {
        let currentPage: Int
        let lastPage: Int
        let perPage: Int
        let total: Int
        let seed: String?

        private enum CodingKeys: String, CodingKey {
            case currentPage = "current_page"
            case lastPage = "last_page"
            case perPage = "per_page"
            case total, seed
        }
    }
}

private struct WallhavenDetailResponse: Decodable {
    let data: WallhavenListing
}

private struct WallhavenListing: Decodable {
    let id: String
    let url: URL
    let path: URL
    let dimensionX: Int
    let dimensionY: Int
    let thumbs: Thumbnails
    let uploader: Uploader?
    let tags: [Tag]?
    let purity: String?
    let fileType: String?
    let fileSize: Int64?

    struct Thumbnails: Decodable {
        let large: URL
        let small: URL
        let original: URL?
    }

    struct Uploader: Decodable {
        let username: String
    }

    struct Tag: Decodable {
        let name: String
    }

    private enum CodingKeys: String, CodingKey {
        case id, url, path, thumbs, uploader, tags, purity
        case dimensionX = "dimension_x"
        case dimensionY = "dimension_y"
        case fileType = "file_type"
        case fileSize = "file_size"
    }

    func reference(providerIdentifier: String) throws -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: providerIdentifier,
            wallpaperID: id,
            sourcePageURL: url,
            originalURL: path,
            previewURL: thumbs.large,
            thumbnailURL: thumbs.small,
            width: dimensionX,
            height: dimensionY,
            uploader: uploader?.username,
            tags: tags?.prefix(8).map(\.name) ?? [],
            cachedLocalPath: nil,
            uncroppedPreviewURL: thumbs.original
        )
    }
}
