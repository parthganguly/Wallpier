import Foundation

// Rijksmuseum, as a catalog adapter.
//
// Search is the documented `data.rijksmuseum.nl/search/collection` API with `imageAvailable=true`; it only returns work
// numbers. Every work shown is then resolved from its own EDM record (`?_profile=edm-framed`) and kept only when the
// record's rights are exactly the Public Domain Mark and its record, page and IIIF image all agree on the same work.
// No image is requested for a record that fails that check. `info.json` is fetched on refresh only, never in search.
// The image is `full/max`: the largest rendition the museum publishes, which can be smaller than the native image, so
// it is labelled "Published Image" and never as the archive original.

struct RijksCatalogAdapter: CatalogAdapter {
    static let dataHost = "data.rijksmuseum.nl"
    static let iiifHost = "iiif.micr.io"
    static let pageHost = "www.rijksmuseum.nl"
    static let displayPageSize = 24
    static let concurrentRecords = 4
    static let thumbnailSize = "!640,640"
    static let previewSize = "!1280,1280"
    static let pdm = "http://creativecommons.org/publicdomain/mark/1.0/"
    static let institution = "https://id.rijksmuseum.nl/2109266"

    var id: RemoteProviderID { .rijksmuseum }
    var endpoint: URL { URL(string: "https://www.rijksmuseum.nl/en/collection")! }
    var hosts: Set<String> { [Self.dataHost, Self.iiifHost] }
    /// Cursor and record state for this library instance only; copies of the adapter share it.
    let chain = RijksPageChain()

    // MARK: Typed records

    /// A language-tagged label in any of the shapes the framed JSON uses; unmatched shapes yield no values.
    struct Text: Decodable {
        private struct Entry: Decodable {
            let language: String?
            let value: String
            private enum CodingKeys: String, CodingKey { case language = "@language", value = "@value" }
        }
        let values: [String: String]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            var found: [String: String] = [:]
            if let list = try? container.decode([Entry].self) {
                for entry in list { if let language = entry.language, found[language] == nil { found[language] = entry.value } }
            } else if let entry = try? container.decode(Entry.self) {
                if let language = entry.language { found[language] = entry.value }
            } else if let map = try? container.decode([String: String].self) {
                found = map
            }
            values = found
        }
        /// English, falling back to Dutch; nil when neither is present and non-empty.
        var best: String? {
            for language in ["en", "nl"] {
                if let text = values[language]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
            }
            return nil
        }
    }

    struct OneOrMany<T: Decodable>: Decodable {
        let items: [T]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let list = try? container.decode([T].self) { items = list }
            else if let one = try? container.decode(T.self) { items = [one] }
            else { items = [] }
        }
    }

    struct Agent: Decodable {
        let id: String?
        let label: Text?
        private enum CodingKeys: String, CodingKey { case id, label = "http://www.w3.org/2004/02/skos/core#prefLabel" }
    }

    struct Service: Decodable { let id: String? }

    struct WebResource: Decodable {
        let id: String?
        let service: OneOrMany<Service>?
        private enum CodingKeys: String, CodingKey { case id, service = "http://rdfs.org/sioc/services#has_service" }
    }

    struct CHO: Decodable {
        let id: String?
        let title: Text?
        let creator: OneOrMany<Agent>?
    }

    struct Record: Decodable {
        let id: String?
        let aggregatedCHO: CHO?
        let edmRights: String?
        let dataProvider: Agent?
        let isShownAt: WebResource?
        let isShownBy: WebResource?
        let object: WebResource?
    }

    private struct LinkedWork: Decodable {
        struct Production: Decodable {
            struct Actor: Decodable { let id: String? }
            struct Credit: Decodable {
                let content: String?
                let language: [Actor]?
            }
            let part: [Production]?
            let carried_out_by: [Actor]?
            let referred_to_by: [Credit]?

            var exactActors: [String] {
                (carried_out_by ?? []).compactMap(\.id) + (part ?? []).flatMap(\.exactActors)
            }

            var credit: String? {
                let statements = referred_to_by ?? []
                for language in ["300388277", "300388256"] {
                    if let value = statements.first(where: { statement in
                        statement.language?.contains { $0.id == "http://vocab.getty.edu/aat/" + language } == true
                    })?.content, !DisplayText.clean(value).isEmpty { return DisplayText.clean(value) }
                }
                return nil
            }
        }

        let id: String?
        let produced_by: Production?
    }

    struct IIIFInfo: Decodable {
        let id: String?
        let width: Int?
        let height: Int?
    }

    struct SearchResponse: Decodable {
        struct Item: Decodable { let id: String?; let type: String? }
        struct Part: Decodable { let totalItems: Int? }
        struct Next: Decodable { let id: String? }
        let orderedItems: [Item]
        let partOf: Part?
        let next: Next?
    }

    /// A resolved work: nil `reference` means the record was read and failed the checks (cached, never refetched).
    struct Resolved {
        let reference: WallpaperReference?
        let creators: Set<String>
        var settled = true  // A transient maker lookup failure can be retried later.
    }

    // MARK: Search

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        try await search(options, page: page, transport: transport, progress: nil)
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport,
                progress: CatalogPageProgress?) async throws -> RemoteSearchPage {
        let parameters = Self.parameters(for: options)
        let key = parameters.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        let first = try await searchPage(0, key: key, parameters: parameters, transport: transport)
        let size = first.pageSize
        let total = first.total
        let start = (page - 1) * Self.displayPageSize
        let end = start + Self.displayPageSize
        guard page >= 1, size > 0 else { throw RemoteProviderError.invalidData }

        var numbers: [String] = []
        if start < total {
            var index = start
            while index < min(end, total) {
                let rijksPage = index / size
                let entries = try await searchPage(rijksPage, key: key, parameters: parameters, transport: transport).entries
                let offset = index - rijksPage * size
                guard offset < entries.count else { break }
                let take = min(entries.count - offset, min(end, total) - index)
                numbers += entries[offset..<(offset + take)]
                index += take
            }
        }
        var published = 0
        let resolved = try await resolve(numbers.filter { !$0.isEmpty }, key: key, transport: transport) { results, completed in
            guard let progress, !Task.isCancelled else { return }
            let prefix = Array(numbers.prefix { $0.isEmpty || completed.contains($0) })
            let items = Self.orderedReferences(prefix, resolved: results, creatorID: options.creator?.id).wallpapers
            guard items.count > published else { return }
            published = items.count
            await MainActor.run { if !Task.isCancelled { progress(items, total) } }
        }
        let (wallpapers, hidden) = Self.orderedReferences(numbers, resolved: resolved, creatorID: options.creator?.id)
        var more = false
        if end < total { more = await chain.canServe(key, page: end / size) }
        var result = RemoteSearchPage(wallpapers: wallpapers, currentPage: page, lastPage: more ? page + 1 : page, total: total,
                                      rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil), hiddenCount: hidden)
        if options.rijksScope == .maker, options.creator == nil, !options.trimmedQuery.isEmpty {
            let unread = Set(numbers.filter { !$0.isEmpty && resolved[$0] == nil }).count
            if unread > 0 {
                result.hiddenSummary = "Couldn’t read \(unread) Rijksmuseum work record\(unread == 1 ? "" : "s") on this page. Search again to retry."
            }
        }
        return result
    }

    private static func orderedReferences(_ numbers: [String], resolved: [String: Resolved], creatorID: String?)
        -> (wallpapers: [WallpaperReference], hidden: Int) {
        var hidden = numbers.filter(\.isEmpty).count
        var wallpapers: [WallpaperReference] = []
        var seen = Set<String>()
        for number in numbers where !number.isEmpty {
            guard let work = resolved[number], let reference = work.reference, seen.insert(number).inserted else { hidden += 1; continue }
            // The provider's name filter is only a lead: the credited creator URI must match exactly.
            if let creatorID, !work.creators.contains(creatorID) { hidden += 1; continue }
            wallpapers.append(reference)
        }
        return (wallpapers, hidden)
    }

    static func parameters(for options: CatalogSearchOptions) -> [(String, String)] {
        var items: [(String, String)] = []
        if let creator = options.creator {
            items.append(("creator", String(creator.name.prefix(200))))
        } else if !options.trimmedQuery.isEmpty {
            let field = options.rijksScope == .maker ? "creator" : "title"
            items.append((field, String(options.trimmedQuery.prefix(200))))
        }
        items.append(("imageAvailable", "true"))
        return items
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func searchURL(_ parameters: [(String, String)], token: String?) -> URL {
        var items = parameters
        if let token { items.append(("pageToken", token)) }
        let query = items.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")" }.joined(separator: "&")
        return URL(string: "https://\(dataHost)/search/collection?\(query)")!
    }

    /// One search page of up to a hundred work numbers ("" marks an item that isn't a usable work, keeping positions).
    private func searchPage(_ index: Int, key: String, parameters: [(String, String)], transport: CatalogTransport)
        async throws -> RijksPageChain.Page {
        if let known = await chain.page(key, index) { return known }
        var token: String?
        if index > 0 {
            // A later page needs the token an earlier page of this same query returned; nothing is walked to find it.
            guard let known = await chain.token(key, page: index) else { throw RemoteProviderError.invalidData }
            token = known
        }
        let response = try await transport.json(SearchResponse.self, from: Self.searchURL(parameters, token: token))
        let entries = response.orderedItems.map { item -> String in
            guard item.type == "HumanMadeObject", let id = item.id, let number = Self.number(fromID: id) else { return "" }
            return number
        }
        var next: String?
        if let link = response.next?.id {
            guard !entries.isEmpty, let valid = Self.validatedToken(link, parameters: parameters, current: token) else {
                throw RemoteProviderError.invalidData
            }
            next = valid
        }
        return try await chain.store(key, page: index, usedToken: token, entries: entries,
                                     total: max(0, response.partOf?.totalItems ?? 0), next: next)
    }

    /// The token of a `next` link, only when the link is exactly our own query plus one new, well-formed `pageToken`.
    static func validatedToken(_ link: String, parameters: [(String, String)], current: String?) -> String? {
        guard let components = URLComponents(string: link), components.scheme == "https", components.host == dataHost,
              components.port == nil, components.user == nil, components.password == nil, components.fragment == nil,
              components.path == "/search/collection", let items = components.queryItems else { return nil }
        let tokens = items.filter { $0.name == "pageToken" }
        guard tokens.count == 1, let token = tokens[0].value, token != current, (1...512).contains(token.count),
              token.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._~-".unicodeScalars.contains($0)) })
        else { return nil }
        let rest = items.filter { $0.name != "pageToken" }
        guard rest.count == parameters.count else { return nil }
        for (name, value) in parameters {
            guard rest.contains(where: { $0.name == name && ($0.value == value || $0.value?.replacingOccurrences(of: "+", with: " ") == value) })
            else { return nil }
        }
        return token
    }

    // MARK: Records

    static func detailURL(_ number: String) -> URL {
        CatalogURL.make("https://\(dataHost)/\(number)", [URLQueryItem(name: "_profile", value: "edm-framed")])
    }

    private static func linkedURL(_ number: String) -> URL {
        CatalogURL.make("https://\(dataHost)/\(number)", [URLQueryItem(name: "_profile", value: "la-framed")])
    }

    /// Resolves each number from its own record, four at a time, caching the outcome for this query.
    private func resolve(_ numbers: [String], key: String, transport: CatalogTransport,
                         progress: ([String: Resolved], Set<String>) async -> Void) async throws -> [String: Resolved] {
        var results: [String: Resolved] = [:]
        var pending: [String] = []
        for number in numbers where results[number] == nil && !pending.contains(number) {
            if let cached = await chain.resolved(key, number) { results[number] = cached } else { pending.append(number) }
        }
        var completed = Set(results.keys)
        if !completed.isEmpty { await progress(results, completed) }
        try await withThrowingTaskGroup(of: (String, Resolved?).self) { group in
            var iterator = pending.makeIterator()
            func launch() {
                guard let number = iterator.next() else { return }
                group.addTask { (number, try await Self.fetchRecord(number, transport: transport)) }
            }
            for _ in 0..<Self.concurrentRecords { launch() }
            while let (number, work) = try await group.next() {
                try Task.checkCancellation()
                if let work {
                    results[number] = work
                    if work.settled { await chain.remember(key, number, work) }
                }
                completed.insert(number)
                launch()
                await progress(results, completed)
            }
        }
        try Task.checkCancellation()
        return results
    }

    /// nil means the fetch failed (hidden for now, retried next time); a Resolved without a reference failed validation.
    private static func fetchRecord(_ number: String, transport: CatalogTransport) async throws -> Resolved? {
        try Task.checkCancellation()
        do {
            let record = try await transport.json(Record.self, from: detailURL(number))
            return try await credited(record, number: number, transport: transport)
        } catch let error as RemoteProviderError {
            if case .rateLimited = error { throw error }
            return nil
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    // MARK: Refresh

    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == RemoteProviderID.rijksmuseum.rawValue, Self.isNumber(reference.wallpaperID),
              let stored = Self.micrioID(of: reference.originalURL) else { throw RemoteProviderError.unsupportedProvider }
        let record = try await transport.json(Record.self, from: Self.detailURL(reference.wallpaperID), revalidate: true)
        guard var fresh = try await Self.credited(record, number: reference.wallpaperID, transport: transport).reference,
              let current = Self.micrioID(of: fresh.originalURL), current == stored else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let service = "https://\(Self.iiifHost)/\(current)"
        let info = try await transport.json(IIIFInfo.self, from: URL(string: service + "/info.json")!, maximumBytes: 64 * 1_024,
                                            revalidate: true)
        guard info.id == service, let width = info.width, let height = info.height,
              (1...1_000_000).contains(width), (1...1_000_000).contains(height) else { throw RemoteProviderError.invalidData }
        // Size is proved by the downloaded file; the native size only tells the file's honest label.
        fresh.width = 0
        fresh.height = 0
        fresh.catalog = CatalogRecord(creator: fresh.catalog?.creator, credit: fresh.catalog?.credit, browseOnly: false,
                                      nativeWidth: width, nativeHeight: height)
        return fresh
    }

    // MARK: URL policy

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == Self.iiifHost, url.query == nil else { return false }
        // /<micrio id>/full/<size>/0/default.jpg
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6, parts[0].isEmpty, Self.isMicrioID(parts[1]), parts[2] == "full", parts[4] == "0",
              parts[5] == "default.jpg" else { return false }
        return original ? parts[3] == "max" : (parts[3] == Self.thumbnailSize || parts[3] == Self.previewSize)
    }

    func allowsPage(_ url: URL, id: String) -> Bool { Self.isPage(url, id: id) }

    static func isPage(_ url: URL, id: String) -> Bool {
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == pageHost, url.query == nil, isNumber(id) else { return false }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0].isEmpty, parts[3] == "object",
              (parts[1] == "nl" && parts[2] == "collectie") || (parts[1] == "en" && parts[2] == "collection"),
              (1...200).contains(parts[4].count),
              parts[4].unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._~-".unicodeScalars.contains($0)) })
        else { return false }
        return true
    }

    static func isNumber(_ value: String) -> Bool {
        (1...12).contains(value.count) && value.unicodeScalars.allSatisfy { ("0"..."9").contains(Character($0)) }
    }

    static func isMicrioID(_ value: String) -> Bool {
        (1...32).contains(value.count) && value.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }

    /// `https://id.rijksmuseum.nl/<n>` -> `<n>`.
    static func number(fromID id: String) -> String? {
        let prefix = "https://id.rijksmuseum.nl/"
        guard id.hasPrefix(prefix) else { return nil }
        let number = String(id.dropFirst(prefix.count))
        return isNumber(number) ? number : nil
    }

    /// The Micrio ID of an exact `…/<m>/full/max/0/default.jpg` original address.
    static func micrioID(of url: URL) -> String? {
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard CatalogURL.isHTTPS(url), url.host?.lowercased() == iiifHost, url.query == nil, parts.count == 6,
              isMicrioID(parts[1]), parts[3] == "max" else { return nil }
        return parts[1]
    }

    // MARK: Mapping

    private static func credited(_ record: Record, number: String, transport: CatalogTransport) async throws -> Resolved {
        guard var work = reference(from: record, number: number) else { return Resolved(reference: nil, creators: []) }
        let institution = record.dataProvider?.label?.best ?? "Rijksmuseum"
        let edmAgents = record.aggregatedCHO?.creator?.items ?? []
        var exact = Set<String>()
        var identity: CatalogCreator?
        var credit = institution
        var settled = true
        if !edmAgents.isEmpty {
            do {
                let linked = try await transport.json(LinkedWork.self, from: linkedURL(number), maximumBytes: 1_500_000)
                if linked.id == "https://id.rijksmuseum.nl/\(number)", let production = linked.produced_by {
                    exact = Set(production.exactActors).intersection(edmAgents.compactMap(\.id))
                    identity = edmAgents.compactMap { agent -> CatalogCreator? in
                        guard let id = agent.id, exact.contains(id), let name = agent.label?.best else { return nil }
                        return CatalogCreator(id: id, name: name)
                    }.first
                    if let display = production.credit ?? identity?.name { credit = "\(display) · \(institution)" }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as RemoteProviderError {
                if case .rateLimited = error { throw error }
                settled = false
            } catch {
                // The image grant is independent. Keep the work and omit a maker claim if the credit cannot be checked.
                settled = false
            }
        }
        work.uploader = identity?.name
        work.catalog = CatalogRecord(creator: identity, credit: credit)
        return Resolved(reference: work, creators: exact, settled: settled)
    }

    /// Every check of the record, exactly; any mismatch yields nil.
    static func reference(from record: Record, number: String) -> WallpaperReference? {
        let work = "https://id.rijksmuseum.nl/\(number)"
        guard isNumber(number), record.id == work + "#aggregation", record.aggregatedCHO?.id == work, record.edmRights == pdm,
              record.dataProvider?.id == institution, let credit = record.dataProvider?.label?.best,
              let pageText = record.isShownAt?.id, let page = URL(string: pageText),
              isPage(page, id: number),
              let service = record.isShownBy?.service?.items.first?.id, let serviceURL = URL(string: service),
              serviceURL.scheme == "https", serviceURL.host == iiifHost, serviceURL.query == nil, serviceURL.fragment == nil,
              serviceURL.port == nil, serviceURL.user == nil,
              serviceURL.pathComponents.count == 2, isMicrioID(serviceURL.pathComponents[1]),
              service == "https://\(iiifHost)/\(serviceURL.pathComponents[1])",
              record.isShownBy?.id == service + "/full/max/0/default.jpg", record.object?.id == service + "/full/max/0/default.jpg",
              record.object?.service?.items.allSatisfy({ $0.id == service }) ?? true,
              let original = URL(string: service + "/full/max/0/default.jpg"),
              let preview = URL(string: service + "/full/\(previewSize)/0/default.jpg"),
              let thumbnail = URL(string: service + "/full/\(thumbnailSize)/0/default.jpg") else { return nil }
        var creator: CatalogCreator?
        for agent in record.aggregatedCHO?.creator?.items ?? [] {
            if let id = agent.id, id.hasPrefix("https://id.rijksmuseum.nl/"), isNumber(String(id.dropFirst(26))),
               let name = agent.label?.best { creator = CatalogCreator(id: id, name: name); break }
        }
        let line = creator.map { "\($0.name) · \(credit)" } ?? credit
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.rijksmuseum.rawValue, wallpaperID: number, sourcePageURL: page,
            originalURL: original, previewURL: preview, thumbnailURL: thumbnail, width: 0, height: 0,
            uploader: creator?.name, tags: [], cachedLocalPath: nil, title: record.aggregatedCHO?.title?.best,
            sourceName: "Rijksmuseum", license: "pdm", licenseVersion: "1.0",
            licenseURL: URL(string: "https://creativecommons.org/publicdomain/mark/1.0/"),
            catalog: CatalogRecord(creator: creator, credit: line, browseOnly: false))
    }
}

/// Cursor chain and record cache, keyed by query, with every check and write done inside one actor step so concurrent
/// searches can't validate against a token another query (or an evicted one) has replaced. At most four queries are kept.
actor RijksPageChain {
    struct Page { let entries: [String]; let total: Int; let pageSize: Int }

    private struct State {
        var tokens: [Int: String] = [:]
        var pages: [Int: [String]] = [:]
        var total = 0
        var pageSize = 0
        var resolved: [String: RijksCatalogAdapter.Resolved] = [:]
    }

    private var states: [String: State] = [:]
    private var order: [String] = []

    private func touch(_ key: String) {
        guard states[key] == nil else { return }
        states[key] = State()
        order.append(key)
        if order.count > 4 { states[order.removeFirst()] = nil }
    }

    func page(_ key: String, _ index: Int) -> Page? {
        guard let state = states[key], let entries = state.pages[index] else { return nil }
        return Page(entries: entries, total: state.total, pageSize: state.pageSize)
    }

    func token(_ key: String, page index: Int) -> String? { states[key]?.tokens[index] }

    /// Whether the page holding the next item is already known or can be requested with a token this query returned.
    func canServe(_ key: String, page index: Int) -> Bool {
        guard let state = states[key] else { return false }
        return state.pages[index] != nil || state.tokens[index] != nil
    }

    /// Accepts a page only when the token it was fetched with is still exactly this query's token for that page.
    func store(_ key: String, page index: Int, usedToken: String?, entries: [String], total: Int, next: String?) throws -> Page {
        touch(key)
        var state = states[key]!
        guard state.tokens[index] == usedToken else { throw RemoteProviderError.invalidData }
        if let existing = state.pages[index] { return Page(entries: existing, total: state.total, pageSize: state.pageSize) }
        if index == 0 { state.pageSize = max(entries.count, 1); state.total = total }
        else {
            guard entries.count == state.pageSize || (next == nil && entries.count <= state.pageSize) else {
                throw RemoteProviderError.invalidData
            }
        }
        if let next {
            guard entries.count == state.pageSize, state.tokens[index + 1] == nil || state.tokens[index + 1] == next else {
                throw RemoteProviderError.invalidData
            }
            state.tokens[index + 1] = next
        }
        state.pages[index] = entries
        states[key] = state
        return Page(entries: entries, total: state.total, pageSize: state.pageSize)
    }

    func resolved(_ key: String, _ number: String) -> RijksCatalogAdapter.Resolved? { states[key]?.resolved[number] }

    func remember(_ key: String, _ number: String, _ work: RijksCatalogAdapter.Resolved) {
        touch(key)
        states[key]?.resolved[number] = work
    }
}

extension WallpaperReference {
    /// What the image is, as the museum publishes it. `full/max` is a rendition: never called the archive original.
    var publishedImageStatus: String? {
        guard provider == .rijksmuseum else { return nil }
        guard width > 0, height > 0, let nativeWidth = catalog?.nativeWidth, let nativeHeight = catalog?.nativeHeight else {
            return "Published Image"
        }
        if width == nativeWidth, height == nativeHeight { return "Published Image (full size)" }
        return "Published Image — \(width)×\(height) of native \(nativeWidth)×\(nativeHeight) (source-limited)"
    }
}
