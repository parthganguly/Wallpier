import AppKit
import ImageIO
import os.log

class RemoteThumbnailProvider {
    private let cache = NSCache<NSString, NSImage>()
    private let latestByURL = NSCache<NSString, NSImage>()
    private let session: URLSession
    private let decodeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.parth.Wallpier.remote-thumbnails"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private let lock = NSLock()
    private let logger = Logger(subsystem: "com.parth.Wallpier", category: "RemoteThumbnails")
    private var generation = 0
    private var tasks: [String: URLSessionDataTask] = [:]
    private var pinnedTasks: [String: Task<Void, Never>] = [:]
    private lazy var blenderTransport = CatalogTransport(hosts: [BlenderArchiveCatalogAdapter.host])
    private lazy var morevnaTransport = CatalogTransport(hosts: [MorevnaCatalogAdapter.host])
    private lazy var plasmaTransport = CatalogTransport(hosts: [PlasmaCatalogAdapter.mediaHost])
    private lazy var articThumbnailTransport = CatalogTransport(hosts: ["thumb.wikimedia.org"], userAgent: ArticCatalogAdapter.mediaUserAgent)
    private lazy var wesnothTransport = CatalogTransport(hosts: [WesnothCatalogAdapter.host])
    private lazy var portfolioPreviewTransport = CatalogTransport(hosts: ["naikomy.art"])
    private lazy var towerPreviewTransport = CatalogTransport(hosts: ["files.silverwing.one"])
    private var completions: [String: [(NSImage?) -> Void]] = [:]
    // CMA's CDN stalls when many thumbnail tasks run at once, so only its tasks are queued
    // and at most a couple are ever resumed concurrently.
    private struct PendingCMATask {
        let key: String
        let generation: Int
        let priority: Int
    }
    private static let locDataHost = "data.labs.loc.gov"
    private static let cmaConcurrentRequestLimit = 2
    private static let cmaPreviewPixelSize = 1000
    private var pendingCMATasks: [PendingCMATask] = []
    private var activeCMACount = 0
    private let webPDecodeOverride: Bool?

    /// Whether ImageIO on this Mac really decodes WebP: one cheap decode of a tiny embedded lossless 1×1 file, run once
    /// on first use (static lets are lazy). No OS-version guess and no look at the type list.
    static let systemDecodesWebP: Bool = {
        guard let data = Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA=="),
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) as String? == "org.webmproject.webp",
              let image = decodeThumbnail(from: source, maximumPixelSize: 1) else { return false }
        return image.width == 1 && image.height == 1
    }()

    /// False for a pinned 0 A.D. WebP preview this Mac cannot decode: no request is made and the caller keeps its placeholder.
    func canLoad(_ url: URL) -> Bool {
        if url.host?.lowercased() == BlenderArchiveCatalogAdapter.host {
            return BlenderArchiveCatalogAdapter.galleryPin(for: url) != nil
                || BlenderArchiveCatalogAdapter.originalBackedPreviews.contains(url.absoluteString)
        }
        if url.host?.lowercased() == "naikomy.art" { return false }
        if url.host?.lowercased() == "files.silverwing.one" {
            return PortfolioCatalogAdapter.automaticPreview(forMedia: url) != nil
        }
        if url.host?.lowercased() == MorevnaCatalogAdapter.host {
            return MorevnaCatalogAdapter.rendition(for: url) != nil
        }
        if PlasmaCatalogAdapter.ownsMediaPath(url) {
            return PlasmaCatalogAdapter.reviewedPreview(for: url) != nil
        }
        if WesnothCatalogAdapter.ownsMediaPath(url) {
            return WesnothCatalogAdapter.reviewedWork(forMedia: url) != nil
        }
        guard CatalogLibrary.allowsWebPPreview(url) else { return true }
        return webPDecodeOverride ?? Self.systemDecodesWebP
    }

    /// `memoryOnly` keeps every cached thumbnail in memory (no disk cache at all), for isolated runs.
    init(memoryOnly: Bool = false, decodesWebP: Bool? = nil) {
        webPDecodeOverride = decodesWebP
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(
            memoryCapacity: 12 * 1_024 * 1_024,
            diskCapacity: memoryOnly ? 0 : 80 * 1_024 * 1_024
        )
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 20
        // Openverse thumbnails must not be redirected off its API host; Wallhaven's keep URLSession's defaults.
        let redirects = RedirectPolicyDelegate { from, to in
            !CatalogLibrary.allowsWebPPreview(from) && Self.allowsThumbnailResponse(from: from, to: to)
        }
        session = URLSession(configuration: configuration, delegate: redirects, delegateQueue: nil)
        cache.countLimit = 100
        cache.totalCostLimit = 32 * 1_024 * 1_024
        latestByURL.countLimit = 24
        latestByURL.totalCostLimit = 8 * 1_024 * 1_024
    }

    deinit {
        session.invalidateAndCancel()
        pinnedTasks.values.forEach { $0.cancel() }
    }

    func reset() {
        lock.lock()
        generation += 1
        let currentTasks = Array(tasks.values)
        let currentPinnedTasks = Array(pinnedTasks.values)
        tasks.removeAll()
        pinnedTasks.removeAll()
        completions.removeAll()
        pendingCMATasks.removeAll()
        activeCMACount = 0
        lock.unlock()
        currentTasks.forEach { $0.cancel() }
        currentPinnedTasks.forEach { $0.cancel() }
        decodeQueue.cancelAllOperations()
        cache.removeAllObjects()
    }

    /// Returns an already-decoded thumbnail from the in-memory cache without starting any network or disk work.
    func cachedImage(for url: URL) -> NSImage? {
        latestByURL.object(forKey: url.absoluteString as NSString)
    }

    func requestThumbnail(
        for url: URL,
        maximumPixelSize: Int = 420,
        completion: @escaping (NSImage?) -> Void
    ) {
        requestThumbnail(for: url, maximumPixelSize: maximumPixelSize, explicitPortfolioPin: nil, completion: completion)
    }

    func requestExplicitPortfolioPreview(for reference: WallpaperReference, maximumPixelSize: Int,
                                         completion: @escaping (NSImage?) -> Void) {
        guard reference.provider == .portfolios, CatalogLibrary.canUse(reference),
              let pin = PortfolioCatalogAdapter.explicitPreview(forMedia: reference.previewURL) else {
            completion(nil)
            return
        }
        requestThumbnail(for: reference.previewURL, maximumPixelSize: maximumPixelSize,
                         explicitPortfolioPin: pin, completion: completion)
    }

    private func requestThumbnail(for url: URL, maximumPixelSize: Int,
                                  explicitPortfolioPin: PortfolioCatalogAdapter.PreviewPin?,
                                  completion: @escaping (NSImage?) -> Void) {
        // A CMA address that isn't a valid media URL (including a saved one) is never requested.
        if CMAURLPolicy.isCMAHost(url), !CMAURLPolicy.isImageHostURL(url) { completion(nil); return }
        if explicitPortfolioPin == nil, !canLoad(url) { completion(nil); return }
        let key = "\(url.absoluteString)#\(maximumPixelSize)" as NSString
        let discoveryKey: NSString? = ["api.nga.gov", SAAMCatalogAdapter.idsHost].contains(url.host?.lowercased())
            ? url.absoluteString as NSString : nil
        if let cached = cache.object(forKey: key) {
            completion(cached)
            return
        }

        lock.lock()
        let requestGeneration = generation
        if completions[key as String] != nil {
            completions[key as String]?.append(completion)
            lock.unlock()
            return
        }
        completions[key as String] = [completion]
        if let pin = explicitPortfolioPin ?? PortfolioCatalogAdapter.automaticPreview(forMedia: url) {
            let transport = explicitPortfolioPin == nil ? towerPreviewTransport : portfolioPreviewTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadPinnedThumbnail(url: url, bytes: pin.bytes, mime: "image/png",
                                                                 size: maximumPixelSize, transport: transport) { file in
                    guard let size = CatalogLibrary.originalSize(file),
                          size.width == pin.width, size.height == pin.height else { return false }
                    return try WallpaperHistoryStore.sha256(of: file) == pin.sha256
                }
                self?.finish(key: key, urlKey: nil, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        if BlenderArchiveCatalogAdapter.galleryPin(for: url) != nil {
            let transport = blenderTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadBlenderThumbnail(url: url, size: maximumPixelSize, transport: transport)
                self?.finish(key: key, urlKey: nil, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        if let rendition = MorevnaCatalogAdapter.rendition(for: url) {
            let transport = morevnaTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadPinnedThumbnail(url: url, bytes: rendition.bytes, mime: rendition.mimeType,
                                                                 size: maximumPixelSize, transport: transport) { file in
                    try WallpaperHistoryStore.sha256(of: file) == rendition.sha256
                }
                self?.finish(key: key, urlKey: nil, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        if let rendition = PlasmaCatalogAdapter.reviewedPreview(for: url) {
            let transport = plasmaTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadPlasmaThumbnail(url: rendition.url, pin: rendition.pin,
                                                                  size: maximumPixelSize, transport: transport)
                self?.finish(key: key, urlKey: nil, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        if let image = ArticCatalogAdapter.thumbnails[url.absoluteString] {
            let transport = articThumbnailTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadPinnedThumbnail(url: url, bytes: image.thumbnailBytes, mime: "image/jpeg",
                                                                 size: maximumPixelSize, transport: transport) { file in
                    try WallpaperHistoryStore.sha256(of: file) == image.thumbnailSHA256
                }
                self?.finish(key: key, urlKey: url.absoluteString as NSString, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        if let work = WesnothCatalogAdapter.reviewedWork(forMedia: url) {
            let transport = wesnothTransport
            pinnedTasks[key as String] = Task { [weak self] in
                let result = try? await Self.loadPinnedThumbnail(url: url, bytes: work.bytes, mime: "image/jpeg",
                                                                 size: maximumPixelSize, transport: transport) { file in
                    guard WesnothCatalogAdapter.hasJPEGMarkers(file),
                          let dimensions = CatalogLibrary.originalSize(file),
                          dimensions.width == work.width, dimensions.height == work.height else { return false }
                    return try CatalogLibrary.hasGitBlobIdentity(work.blobSHA1, size: Int(work.bytes), file: file)
                }
                self?.finish(key: key, urlKey: nil, generation: requestGeneration, result: result)
            }
            lock.unlock()
            return
        }
        lock.unlock()

        let request = Self.thumbnailRequest(for: url)
        // Only CMA tasks go through the bounded queue; other providers keep their old behavior.
        // LoC dataset JPEGs can be several MB each, so they share the same small concurrency cap as CMA.
        let isCMACDN = url.host?.lowercased() == CMAURLPolicy.imageHost || url.host?.lowercased() == Self.locDataHost
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.lock.lock()
            let isCurrent = self.generation == requestGeneration
            var wasActive = false
            if isCurrent { wasActive = self.tasks.removeValue(forKey: key as String) != nil }
            if wasActive && isCMACDN { self.activeCMACount -= 1 }
            self.lock.unlock()
            guard isCurrent else { return }
            if wasActive && isCMACDN { self.startNextCMATasks() }
            guard error == nil,
                  let response = response as? HTTPURLResponse,
                  let data, Self.accepts(response, for: url, byteCount: data.count) else {
                self.finish(key: key, urlKey: discoveryKey, generation: requestGeneration, result: nil)
                return
            }

            self.decodeQueue.addOperation { [weak self] in
                guard let self else { return }
                let result = autoreleasepool {
                    Self.makeThumbnail(data: data, maximumPixelSize: maximumPixelSize, catalog: CatalogLibrary.isMediaHost(url),
                                       webPPreview: CatalogLibrary.allowsWebPPreview(url) ? url : nil)
                }
                if result == nil {
                    self.logger.error("Could not decode remote thumbnail at \(url.absoluteString, privacy: .public)")
                }
                self.finish(key: key, urlKey: discoveryKey, generation: requestGeneration, result: result)
            }
        }

        lock.lock()
        guard generation == requestGeneration else {
            // Reset already cleared the old completions. A new request may now own this key.
            lock.unlock()
            task.cancel()
            return
        }
        tasks[key as String] = task
        if isCMACDN {
            // Queued suspended; a slot must free up before it resumes.
            let priority = maximumPixelSize >= Self.cmaPreviewPixelSize ? 1 : 0
            pendingCMATasks.append(PendingCMATask(key: key as String, generation: requestGeneration, priority: priority))
        } else {
            task.resume()
        }
        lock.unlock()
        if isCMACDN { startNextCMATasks() }
    }

    private static func loadPinnedThumbnail(url: URL, bytes: Int64, mime: String, size: Int,
                                            transport: CatalogTransport,
                                            validate: (URL) throws -> Bool) async throws -> (image: NSImage, cost: Int)? {
        let (file, response) = try await transport.download(from: url, maximumBytes: bytes, accept: mime, revalidate: false)
        defer { try? FileManager.default.removeItem(at: file) }
        guard response.mimeType?.lowercased() == mime,
              let sizeOnDisk = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(sizeOnDisk) == bytes, try validate(file) else { throw RemoteProviderError.mediaRejected }
        try Task.checkCancellation()
        let data = try Data(contentsOf: file)
        return autoreleasepool { makeThumbnail(data: data, maximumPixelSize: size, catalog: true) }
    }

    static func loadBlenderThumbnail(url: URL, size: Int, transport: CatalogTransport) async throws -> (image: NSImage, cost: Int)? {
        guard let pin = BlenderArchiveCatalogAdapter.galleryPin(for: url) else { throw RemoteProviderError.untrustedURL }
        return try await loadPinnedThumbnail(url: url, bytes: pin.bytes, mime: "image/jpeg", size: size, transport: transport) { file in
            guard try WallpaperHistoryStore.sha256(of: file) == pin.sha256,
                  let dimensions = CatalogLibrary.originalSize(file) else { return false }
            return dimensions.width == pin.width && dimensions.height == pin.height
        }
    }

    static func loadPlasmaThumbnail(url: URL, pin: PlasmaCatalogAdapter.Rendition, size: Int,
                                    transport: CatalogTransport) async throws -> (image: NSImage, cost: Int)? {
        try await loadPinnedThumbnail(url: url, bytes: pin.bytes, mime: pin.mime, size: size, transport: transport) { file in
            guard let dimensions = CatalogLibrary.originalSize(file),
                  dimensions.width == pin.width, dimensions.height == pin.height else { return false }
            return try WallpaperHistoryStore.sha256(of: file) == pin.sha256
        }
    }

    /// Resumes queued CMA tasks, highest priority first, while a concurrency slot is free.
    private func startNextCMATasks() {
        lock.lock()
        defer { lock.unlock() }
        while activeCMACount < Self.cmaConcurrentRequestLimit, !pendingCMATasks.isEmpty {
            var next = 0
            for index in 1..<pendingCMATasks.count where pendingCMATasks[index].priority > pendingCMATasks[next].priority {
                next = index
            }
            let pending = pendingCMATasks.remove(at: next)
            guard let task = tasks[pending.key], generation == pending.generation else { continue }
            activeCMACount += 1
            task.resume()
        }
    }

    private func finish(key: NSString, urlKey: NSString?, generation: Int, result: (image: NSImage, cost: Int)?) {
        OperationQueue.main.addOperation { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.generation == generation else { self.lock.unlock(); return }
            self.pinnedTasks.removeValue(forKey: key as String)
            let callbacks = self.completions.removeValue(forKey: key as String) ?? []
            if let result {
                self.cache.setObject(result.image, forKey: key, cost: result.cost)
                if let urlKey { self.latestByURL.setObject(result.image, forKey: urlKey, cost: result.cost) }
            }
            self.lock.unlock()
            callbacks.forEach { $0(result?.image) }
        }
    }

    static let maximumThumbnailBytes = 16 * 1_024 * 1_024

    static func thumbnailRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        // Openverse's thumbnail endpoint returns HTTP 406 for an image-only Accept header.
        let accept = url.host?.lowercased() == OpenverseURLPolicy.apiHost ? "*/*" : "image/*"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if url.host?.lowercased() == OpenverseURLPolicy.commonsThumbnailHost {
            request.setValue("Wallpier/0.2 (https://github.com/parthganguly/Wallpier)", forHTTPHeaderField: "User-Agent")
        } else {
            request.setValue("Wallpier/0.2", forHTTPHeaderField: "User-Agent")
        }
        // CMA's CDN can be slow to first byte; queued tasks stay suspended until a slot frees.
        if url.host?.lowercased() == CMAURLPolicy.imageHost { request.timeoutInterval = 30 }
        return request
    }

    private static func allowsThumbnailResponse(from requested: URL, to target: URL) -> Bool {
        switch requested.host?.lowercased() {
        case OpenverseURLPolicy.apiHost:
            return OpenverseURLPolicy.allowsRedirect(from: requested, to: target)
        case OpenverseURLPolicy.commonsThumbnailHost:
            return OpenverseURLPolicy.isSafeHTTPS(target) && target.host?.lowercased() == OpenverseURLPolicy.commonsThumbnailHost
                && requested.path == target.path
        case CMAURLPolicy.imageHost:
            // CMA thumbnails stay on the same approved path on the museum's CDN over HTTPS.
            return CMAURLPolicy.allowsRedirect(from: requested, to: target)
        default:
            return !CatalogLibrary.isMediaHost(requested) || CatalogURL.sameResource(requested, target)
        }
    }

    static func accepts(_ response: HTTPURLResponse, for requested: URL, byteCount: Int) -> Bool {
        guard (200...299).contains(response.statusCode), (1...maximumThumbnailBytes).contains(byteCount) else { return false }
        if requested.host?.lowercased() == CMAURLPolicy.imageHost,
           !(response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("image/") { return false }
        let mime = response.mimeType?.lowercased() ?? ""
        let datasetImage = requested.host == "data.labs.loc.gov" && mime == "binary/octet-stream"
        // WebP is accepted for exactly one family of addresses (a pinned 0 A.D. preview), and only as image/webp there.
        if let pin = ZeroADCatalogAdapter.previewPin(for: requested) {
            return mime == ZeroADCatalogAdapter.previewMIME && byteCount == pin.bytes
                && response.url?.absoluteString == requested.absoluteString
        }
        if CatalogLibrary.isMediaHost(requested), !datasetImage,
           !["image/jpeg", "image/png", "application/octet-stream"].contains(mime) { return false }
        return response.url.map { allowsThumbnailResponse(from: requested, to: $0) } ?? false
    }

    /// A pinned 0 A.D. preview must be a RIFF/WEBP file that decodes as one
    /// 640×360 WebP frame, and no other type; every other catalog image still must be a single JPEG or PNG.
    static func makeThumbnail(data: Data, maximumPixelSize: Int, catalog: Bool, webPPreview: URL? = nil) -> (image: NSImage, cost: Int)? {
        let webP = webPPreview != nil
        if let webPPreview {
            // Exact pinned length and SHA-256 first: ImageIO never opens bytes that are not the reviewed preview.
            guard ZeroADCatalogAdapter.isPinnedPreviewData(data, for: webPPreview) else { return nil }
            guard data.count >= 12, data.prefix(4) == Data("RIFF".utf8), data.dropFirst(8).prefix(4) == Data("WEBP".utf8) else { return nil }
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        if webP {
            guard CGImageSourceGetCount(source) == 1,
                  CGImageSourceGetType(source) as String? == "org.webmproject.webp",
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  properties[kCGImagePropertyPixelWidth] as? Int == ZeroADCatalogAdapter.previewWidth,
                  properties[kCGImagePropertyPixelHeight] as? Int == ZeroADCatalogAdapter.previewHeight else { return nil }
        } else if catalog {
            guard CGImageSourceGetCount(source) == 1,
                  let type = CGImageSourceGetType(source) as String?, ["public.jpeg", "public.png"].contains(type),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...8192).contains(width), (1...8192).contains(height), width * height <= 20_000_000 else { return nil }
        }
        guard let cgImage = decodeThumbnail(from: source, maximumPixelSize: maximumPixelSize) else { return nil }
        return (NSImage(cgImage: cgImage, size: .zero), cgImage.width * cgImage.height * 4)
    }

    private static func decodeThumbnail(from source: CGImageSource, maximumPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
