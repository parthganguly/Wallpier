import Foundation

enum INaturalistLicenseScope: String, Codable, CaseIterable {
    case cc0
    case verifiedCCBY

    var displayName: String {
        switch self {
        case .cc0: return "CC0 Only"
        case .verifiedCCBY: return "CC BY 4.0 (Verified)"
        }
    }
}

struct INaturalistCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .inaturalist
    let endpoint = URL(string: "https://www.inaturalist.org/observations")!
    let hosts: Set<String> = ["api.inaturalist.org", "inaturalist-open-data.s3.amazonaws.com", "www.inaturalist.org"]

    private static let api = "https://api.inaturalist.org/v2/observations"
    private static let bucket = "https://inaturalist-open-data.s3.amazonaws.com/photos"
    // A field projection also keeps location, observer profiles and identification histories off the wire.
    private static let fields = "id,taxon.name,taxon.preferred_common_name,photos.id,photos.url,photos.license_code,photos.hidden,photos.attribution,photos.original_dimensions.width,photos.original_dimensions.height"
    private static let sharedThrottle = INaturalistThrottle()
    private let throttle: INaturalistThrottle

    init(sharesThrottle: Bool = true) {
        throttle = sharesThrottle ? Self.sharedThrottle : INaturalistThrottle()
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        // The opt-in scope verifies at most one photo per observation on the page the user requests.
        let verified = options.inaturalistLicense == .verifiedCCBY
        let pageSize = verified ? 4 : 20
        guard options.creator == nil, (1...(10_000 / pageSize)).contains(page) else {
            throw RemoteProviderError.invalidData
        }
        var query = [
            URLQueryItem(name: "fields", value: Self.fields),
            URLQueryItem(name: "photo_license", value: verified ? "cc-by" : "cc0"),
            URLQueryItem(name: "photos", value: "true"),
            URLQueryItem(name: "quality_grade", value: "research"),
            URLQueryItem(name: "order_by", value: "votes"),
            URLQueryItem(name: "per_page", value: String(pageSize)),
            URLQueryItem(name: "page", value: String(page))
        ]
        if options.trimmedQuery.isEmpty {
            query.append(URLQueryItem(name: "taxon_id", value: "3")) // Birds
        } else {
            query.append(URLQueryItem(name: "q", value: options.trimmedQuery))
            query.append(URLQueryItem(name: "search_on", value: "names"))
        }
        try await throttle.waitForTurn()
        let response = try await transport.json(ObservationPage.self, from: CatalogURL.make(Self.api, query))
        guard response.page == page, response.total_results >= 0 else { throw RemoteProviderError.invalidData }
        // One eligible photo per observation keeps browsing and pagination in the same units.
        let references: [WallpaperReference]
        if verified {
            var works: [WallpaperReference] = []
            for observation in response.results.prefix(pageSize) {
                guard observation.photos?.contains(where: { Self.verifiedCandidate($0) }) == true else { continue }
                do {
                    let exact = try await publisherObservation(observation.id, transport: transport)
                    if let work = observation.photos?.lazy.compactMap({ verifiedReference(observation, photo: $0, exact: exact) }).first {
                        works.append(work)
                    }
                } catch RemoteProviderError.httpStatus(404) {
                    continue
                }
            }
            references = works
        } else {
            references = response.results.compactMap { observation in
                observation.photos?.lazy.compactMap { self.reference(observation, photo: $0) }.first
            }
        }
        let lastPage = max(1, (min(response.total_results, 10_000) + pageSize - 1) / pageSize)
        return RemoteSearchPage(wallpapers: references, currentPage: page, lastPage: lastPage,
                                total: response.total_results, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                                hiddenCount: response.results.count - references.count)
    }

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let key = PhotoKey(reference.wallpaperID) else {
            throw RemoteProviderError.notOpenAccess
        }
        let query = [URLQueryItem(name: "id", value: String(key.observation)),
                     URLQueryItem(name: "fields", value: Self.fields), URLQueryItem(name: "per_page", value: "1")]
        try await throttle.waitForTurn()
        let result = try await transport.json(ObservationPage.self, from: CatalogURL.make(Self.api, query), revalidate: true)
        guard let observation = result.results.first(where: { $0.id == key.observation }),
              let photo = observation.photos?.first(where: { $0.id == key.photo }) else { throw RemoteProviderError.notOpenAccess }
        if reference.license == "cc-by" {
            guard Self.verifiedCandidate(photo) else { throw RemoteProviderError.notOpenAccess }
            let exact = try await publisherObservation(key.observation, transport: transport)
            guard let current = verifiedReference(observation, photo: photo, exact: exact) else { throw RemoteProviderError.notOpenAccess }
            return current
        }
        guard let refreshed = self.reference(observation, photo: photo) else { throw RemoteProviderError.notOpenAccess }
        return refreshed
    }

    // Unlike the v2 index, the documented legacy read includes a deed for the exact nested photo.
    // Decode only these photo fields. The other public observation fields are not kept.
    private func publisherObservation(_ observationID: Int, transport: CatalogTransport) async throws -> PublisherObservation {
        guard observationID > 0 else { throw RemoteProviderError.notOpenAccess }
        let url = endpoint.appendingPathComponent("\(observationID).json")
        try await throttle.waitForTurn(publisherRecord: true)
        do {
            let record = try await transport.json(PublisherObservation.self, from: url, revalidate: true)
            guard record.id == observationID else { throw RemoteProviderError.notOpenAccess }
            return record
        } catch RemoteProviderError.httpStatus(403) {
            await throttle.denyPublisherRecords()
            throw RemoteProviderError.httpStatus(403)
        } catch RemoteProviderError.httpStatus(let code) where (500...599).contains(code) {
            await throttle.pausePublisherRecords()
            throw RemoteProviderError.httpStatus(code)
        }
    }

    private static func verifiedCandidate(_ photo: Photo) -> Bool {
        photo.id > 0 && photo.hidden == false && photo.license_code == "cc-by"
            && (photo.original_dimensions?.width ?? 0) > 0 && (photo.original_dimensions?.height ?? 0) > 0
    }

    private func verifiedReference(_ observation: Observation, photo: Photo, exact: PublisherObservation) -> WallpaperReference? {
        let entries = exact.observation_photos.filter { $0.photo?.id == photo.id }
        guard observation.id == exact.id, entries.count == 1, let record = entries.first?.photo,
              Self.verifiedCandidate(photo),
              let width = photo.original_dimensions?.width, let height = photo.original_dimensions?.height,
              record.width == width, record.height == height, record.hidden != true,
              record.license_code == "CC-BY", record.license_url == ImageAttribution.ccBy4Deed.absoluteString,
              let square = photo.url.flatMap(URL.init(string:)), let ext = Self.imageExtension(square),
              square.absoluteString == "\(Self.bucket)/\(photo.id)/square.\(ext)",
              let credit = photo.attribution, let artist = Self.photographerName(credit),
              let approved = record.attribution else { return nil }
        let directory = square.deletingLastPathComponent()
        let medium = directory.appendingPathComponent("medium.\(ext)")
        let large = directory.appendingPathComponent("large.\(ext)")
        guard record.square_url == square.absoluteString, record.medium_url == medium.absoluteString,
              record.large_url == large.absoluteString,
              approved == credit || approved.hasPrefix(credit + ", uploaded by ") else { return nil }
        let item = WallpaperReference(
            providerIdentifier: id.rawValue, wallpaperID: "\(observation.id)-\(photo.id)",
            sourcePageURL: endpoint.appendingPathComponent(String(observation.id)),
            originalURL: directory.appendingPathComponent("original.\(ext)"), previewURL: large, thumbnailURL: medium,
            width: width, height: height, uploader: artist, tags: [], cachedLocalPath: nil,
            uncroppedPreviewURL: large,
            title: observation.taxon?.preferred_common_name ?? observation.taxon?.name ?? "Nature observation",
            sourceName: "iNaturalist", license: "cc-by", licenseVersion: "4.0", licenseURL: ImageAttribution.ccBy4Deed,
            catalog: CatalogRecord(credit: credit)
        )
        return item.imageAttribution == nil ? nil : item
    }

    private static func photographerName(_ credit: String) -> String? {
        let prefix = "(c) ", suffix = ", some rights reserved (CC BY)"
        guard credit.hasPrefix(prefix), credit.hasSuffix(suffix), credit.count > prefix.count + suffix.count else { return nil }
        let name = String(credit.dropFirst(prefix.count).dropLast(suffix.count))
        guard name != "Anonymous", DisplayText.clean(name) == name, DisplayText.clean(credit) == credit else { return nil }
        return name
    }

    func hasVerifiedAttribution(_ reference: WallpaperReference) -> Bool {
        guard allowsPage(reference.sourcePageURL, id: reference.wallpaperID),
              allowsMedia(reference.originalURL, id: reference.wallpaperID, original: true),
              let credit = reference.catalog?.credit, let creator = Self.photographerName(credit),
              reference.uploader == creator, reference.width > 0, reference.height > 0,
              let ext = Self.imageExtension(reference.originalURL) else { return false }
        let directory = reference.originalURL.deletingLastPathComponent()
        return reference.previewURL == directory.appendingPathComponent("large.\(ext)")
            && reference.thumbnailURL == directory.appendingPathComponent("medium.\(ext)")
    }

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let key = PhotoKey(id), let ext = Self.imageExtension(url) else { return false }
        let renditions = original ? ["original"] : ["medium", "large"]
        return renditions.contains { url.absoluteString == "\(Self.bucket)/\(key.photo)/\($0).\(ext)" }
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let key = PhotoKey(id) else { return false }
        return url.absoluteString == "\(endpoint.absoluteString)/\(key.observation)"
    }

    private static func imageExtension(_ url: URL) -> String? {
        let ext = url.pathExtension
        return ["jpg", "jpeg", "png"].contains(ext) ? ext : nil
    }

    private func reference(_ observation: Observation, photo: Photo) -> WallpaperReference? {
        guard observation.id > 0, photo.id > 0, photo.hidden == false, photo.license_code == "cc0",
              let credit = photo.attribution?.trimmingCharacters(in: .whitespacesAndNewlines), !credit.isEmpty,
              let raw = photo.url, let square = URL(string: raw), let ext = Self.imageExtension(square),
              raw == "\(Self.bucket)/\(photo.id)/square.\(ext)" else { return nil }
        let directory = square.deletingLastPathComponent()
        let preview = directory.appendingPathComponent("large.\(ext)")
        let dimensions = photo.original_dimensions
        let hasDimensions = (dimensions?.width ?? 0) > 0 && (dimensions?.height ?? 0) > 0
        return WallpaperReference(
            providerIdentifier: id.rawValue, wallpaperID: "\(observation.id)-\(photo.id)",
            sourcePageURL: endpoint.appendingPathComponent(String(observation.id)),
            originalURL: directory.appendingPathComponent("original.\(ext)"), previewURL: preview,
            thumbnailURL: directory.appendingPathComponent("medium.\(ext)"),
            width: hasDimensions ? dimensions?.width ?? 0 : 0, height: hasDimensions ? dimensions?.height ?? 0 : 0,
            uploader: nil, tags: [], cachedLocalPath: nil, uncroppedPreviewURL: preview,
            title: observation.taxon?.preferred_common_name ?? observation.taxon?.name ?? "Nature observation",
            sourceName: "iNaturalist", license: "cc0", licenseVersion: "1.0",
            licenseURL: URL(string: "https://creativecommons.org/publicdomain/zero/1.0/"),
            catalog: CatalogRecord(credit: credit)
        )
    }

    private struct PhotoKey {
        let observation: Int
        let photo: Int

        init?(_ key: String) {
            let parts = key.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, let observation = Int(parts[0]), let photo = Int(parts[1]),
                  observation > 0, photo > 0, key == "\(observation)-\(photo)" else { return nil }
            self.observation = observation
            self.photo = photo
        }
    }

    private struct ObservationPage: Decodable {
        let total_results: Int
        let page: Int
        let results: [Observation]
    }

    private struct Observation: Decodable {
        let id: Int
        let taxon: Taxon?
        let photos: [Photo]?
    }

    private struct Taxon: Decodable {
        let name: String?
        let preferred_common_name: String?
    }

    private struct Photo: Decodable {
        let id: Int
        let url: String?
        let license_code: String?
        let attribution: String?
        let hidden: Bool?
        let original_dimensions: Dimensions?
    }

    private struct PublisherObservation: Decodable {
        struct Entry: Decodable { let photo: PublishedPhoto? }
        let id: Int
        let observation_photos: [Entry]
    }

    private struct PublishedPhoto: Decodable {
        let id: Int
        let width: Int?
        let height: Int?
        let hidden: Bool?
        let license_code: String?
        let license_url: String?
        let attribution: String?
        let square_url: String?
        let medium_url: String?
        let large_url: String?
    }

    private struct Dimensions: Decodable {
        let width: Int?
        let height: Int?
    }
}

private actor INaturalistThrottle {
    private var nextStart: UInt64 = 0
    private var publisherDenied = false
    private var publisherRetryAfter: Date?

    func denyPublisherRecords() { publisherDenied = true }
    func pausePublisherRecords() { publisherRetryAfter = Date().addingTimeInterval(60) }

    func waitForTurn(publisherRecord: Bool = false) async throws {
        while true {
            try Task.checkCancellation()
            if publisherRecord {
                if publisherDenied { throw RemoteProviderError.httpStatus(403) }
                if let publisherRetryAfter, publisherRetryAfter > Date() {
                    throw RemoteProviderError.rateLimited(retryAfter: publisherRetryAfter.timeIntervalSinceNow)
                }
            }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= nextStart {
                nextStart = now + 1_000_000_000
                return
            }
            // Multiple suspended callers may wake together. Recheck under actor isolation.
            try await Task.sleep(nanoseconds: nextStart - now)
        }
    }
}
