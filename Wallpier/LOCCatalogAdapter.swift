import CryptoKit
import Foundation

/// Library of Congress, Free to Use and Reuse dataset (data.labs.loc.gov, LC Labs data package).
///
/// Everything comes from two published files: `metadata.json` and `manifest.json`. Nothing is hardcoded and
/// nothing is fetched from loc.gov (whose item pages and IIIF manifests sit behind a bot challenge) or guessed (no
/// TIFF masters). Each image is the dataset's own JPEG, a released derivative scan: it is never presented as the
/// original or master. A record's own Rights statement is shown as the Library published it; it is not a license.
/// Direct download needs explicit public-domain rights in the record, an Index that matches the manifest file, the
/// approved type, and the manifest's exact length and MD5. "No known restrictions" alone only browses and opens
/// the official item for review.
struct LOCRecord: Equatable {
    struct Person: Equatable {
        let name: String
        let role: String?
    }

    enum Rights: Equatable { case publicDomain, noKnownRestrictions, restricted, unstated }

    let id: String
    let lccn: String
    let fileURL: URL
    let pageURL: URL
    let md5: String
    let byteCount: Int64
    let title: String
    let subjects: [String]
    let setName: String?
    let creators: [Person]
    let contributors: [Person]
    let dateText: String?
    let rights: Rights
    /// The record's own rights sentence(s), without the Library's generic "does not own rights" advisory.
    let statement: String?
    let hasMatchingIndex: Bool
    let isStillImage: Bool
    let searchText: String

    /// The manifest file is the one the record features, the type is the approved one, and the rights are explicit.
    var isDownloadEligible: Bool { rights == .publicDomain && hasMatchingIndex && isStillImage }
    /// Only records whose rights say public domain or no known restrictions are shown as images.
    var isPreviewable: Bool { rights == .publicDomain || rights == .noKnownRestrictions }

    var rightsLabel: String {
        switch rights {
        case .publicDomain: return "Public domain per LoC record (not a license)"
        case .noKnownRestrictions: return "No known restrictions per LoC record (not a license)"
        case .restricted: return "Rights advisory in LoC record (not a license)"
        case .unstated: return "No rights statement in LoC record (not a license)"
        }
    }

    /// Only an `artist` creator is called an artist. Every other name keeps the role the record gave it.
    var artistNames: String? {
        let names = creators.filter { $0.role?.lowercased() == "artist" }.map(\.name)
        return names.isEmpty ? nil : names.joined(separator: "; ")
    }

    var credit: String? {
        var groups: [(label: String, names: [String])] = []
        func add(_ label: String, _ name: String) {
            if let index = groups.firstIndex(where: { $0.label == label }) {
                if !groups[index].names.contains(name) { groups[index].names.append(name) }
            } else { groups.append((label, [name])) }
        }
        for person in creators { add(Self.label(person.role, fallback: "Creator (role not stated)"), person.name) }
        let known = Set(creators.map(\.name))
        for person in contributors where !known.contains(person.name) {
            add(Self.label(person.role, fallback: "Contributor (LoC record)"), person.name)
        }
        let lines = groups.map { group -> String in
            let shown = group.names.prefix(3).joined(separator: "; ")
            let more = group.names.count > 3 ? " and \(group.names.count - 3) more" : ""
            return "\(group.label): \(shown)\(more)"
        }
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }

    private static func label(_ role: String?, fallback: String) -> String {
        guard let role = role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty else { return fallback }
        return role.prefix(1).uppercased() + role.dropFirst()
    }
}

/// A validated metadata + manifest pair, joined and indexed once.
final class LOCCorpus {
    let records: [LOCRecord]
    let byID: [String: LOCRecord]
    /// The newest `Last_updated_in_api` day in the metadata (`YYYY-MM-DD`): when the dataset was last refreshed.
    let asOf: String?

    static let dataPrefix = "data.labs.loc.gov/free-to-use/data/"

    private init(records: [LOCRecord], asOf: String?) {
        self.records = records
        self.byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.asOf = asOf
    }

    static func fileURL(for id: String) -> URL? {
        guard isValidID(id) else { return nil }
        return URL(string: "https://\(dataPrefix)\(id).jpg")
    }

    static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9.-]+_[0-9]{1,3}\z"#, options: .regularExpression) != nil
    }

    static func lccn(of id: String) -> String? {
        guard isValidID(id), let underscore = id.lastIndex(of: "_") else { return nil }
        return String(id[..<underscore])
    }

    static func pageURL(lccn: String) -> URL? { URL(string: "https://www.loc.gov/item/\(lccn)/") }

    func search(_ options: CatalogSearchOptions) -> [LOCRecord] {
        let tokens = Self.fold(options.trimmedQuery).split(whereSeparator: \.isWhitespace).map(String.init)
        return records.filter { record in
            if let creator = options.creator,
               !(record.creators + record.contributors).contains(where: { $0.name == creator.name }) { return false }
            return tokens.allSatisfy { record.searchText.contains($0) }
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: Parse and join

    private struct Raw: Decodable {
        enum Key: String, CodingKey {
            case id = "Id", title = "Title", otherTitle = "Other_title", subjects = "Subjects", headings = "Subject_headings"
            case set = "Set", creators = "Creators", contributors = "Contributors", date = "Date", dateText = "Date_text"
            case genre = "Genre", medium = "Medium", rights = "Rights", index = "Index", type = "Type_of_resource"
            case updated = "Last_updated_in_api"
        }

        let id: String, title: String, otherTitles: [String], subjects: [String], headings: [String], sets: [String]
        let creators: [LOCRecord.Person], contributors: [LOCRecord.Person]
        let date: [String], dateText: [String], genre: [String], medium: [String], rights: [String]
        let index: Int?, types: [String], updated: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            id = c.texts(.id).first ?? ""
            title = c.texts(.title).first ?? ""
            otherTitles = c.texts(.otherTitle); subjects = c.texts(.subjects); headings = c.texts(.headings)
            sets = c.texts(.set); creators = c.people(.creators); contributors = c.people(.contributors)
            date = c.texts(.date); dateText = c.texts(.dateText); genre = c.texts(.genre); medium = c.texts(.medium)
            rights = c.texts(.rights); types = c.texts(.type); updated = c.texts(.updated).first
            index = (try? c.decode(Int.self, forKey: .index)) ?? c.texts(.index).first.flatMap { Int($0) }
        }
    }

    private struct Lossy: Decodable {
        let value: Raw?
        init(from decoder: Decoder) throws { value = try? Raw(from: decoder) }
    }

    private enum Cell: Decodable {
        case text(String), number(Int64), other
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let text = try? c.decode(String.self) { self = .text(text) }
            else if let number = try? c.decode(Int64.self) { self = .number(number) }
            else { self = .other }
        }
        var text: String? { if case .text(let value) = self { return value } else { return nil } }
        var number: Int64? { if case .number(let value) = self { return value } else { return nil } }
    }

    private struct Manifest: Decodable {
        let cols: [String]
        let rows: [[Cell]]
    }

    private struct File {
        let name: String, md5: String, size: Int64
    }

    /// Joins on `Id == item_id`. A manifest row that fails any check, a record without a row, and a file whose name
    /// isn't `<lccn>_<n>.jpg` for its own record are all dropped. Throws when nothing valid remains.
    static func build(metadata: Data, manifest: Data) throws -> LOCCorpus {
        guard let raw = try? JSONDecoder().decode([Lossy].self, from: metadata),
              let table = try? JSONDecoder().decode(Manifest.self, from: manifest),
              let iName = table.cols.firstIndex(of: "filename"), let iItem = table.cols.firstIndex(of: "item_id"),
              let iMD5 = table.cols.firstIndex(of: "md5"), let iSize = table.cols.firstIndex(of: "size"),
              let iKey = table.cols.firstIndex(of: "object_key") else { throw RemoteProviderError.invalidData }

        var files: [String: File] = [:]
        var duplicated: Set<String> = []
        for row in table.rows where row.count == table.cols.count {
            guard let name = row[iName].text, name.range(of: #"^[A-Za-z0-9._-]+\.jpg\z"#, options: .regularExpression) != nil,
                  let item = row[iItem].text, let md5 = row[iMD5].text?.lowercased(),
                  md5.range(of: #"^[0-9a-f]{32}\z"#, options: .regularExpression) != nil,
                  let size = row[iSize].number, (1...CatalogLibrary.maximumOriginalBytes).contains(size),
                  row[iKey].text == dataPrefix + name else { continue }
            if files[item] != nil { duplicated.insert(item) }
            files[item] = File(name: name, md5: md5, size: size)
        }
        duplicated.forEach { files[$0] = nil }

        var setOrder: [String: Int] = [:]
        var records: [(rank: Int, record: LOCRecord)] = []
        // Compare the original bytes so canonically equivalent but differently spelled statements keep their own text.
        var classified: [[Data]: (LOCRecord.Rights, String?)] = [:]
        var newest: String?
        for entry in raw.compactMap(\.value) {
            guard let file = files[entry.id], let lccn = itemLCCN(entry.id) else { continue }
            let stem = String(file.name.dropLast(4))
            let prefix = lccn + "_"
            guard stem.hasPrefix(prefix), let url = fileURL(for: stem),
                  let fileIndex = Int(stem.dropFirst(prefix.count)),
                  let page = pageURL(lccn: lccn) else { continue }
            let setName = entry.sets.first
            var rank = Int.max
            if let setName {
                if setOrder[setName] == nil { setOrder[setName] = setOrder.count }
                rank = setOrder[setName] ?? Int.max
            }
            if let day = entry.updated.map({ String($0.prefix(10)) }), day.count == 10, day > (newest ?? "") { newest = day }
            let key = entry.rights.map { Data($0.utf8) }
            let kind: LOCRecord.Rights, statement: String?
            if let cached = classified[key] {
                (kind, statement) = cached
            } else {
                (kind, statement) = classify(entry.rights)
                classified[key] = (kind, statement)
            }
            let dateText = (entry.dateText.first ?? entry.date.first).flatMap { $0.isEmpty ? nil : $0 }
            let people = entry.creators + entry.contributors
            let groups: [[String]] = [[entry.title], entry.otherTitles, entry.subjects, entry.headings, entry.sets,
                                      people.map(\.name), entry.date, entry.dateText, entry.genre, entry.medium]
            let haystack = groups.joined().joined(separator: "\n")
            records.append((rank, LOCRecord(
                id: stem, lccn: lccn, fileURL: url, pageURL: page, md5: file.md5, byteCount: file.size,
                title: entry.title, subjects: entry.subjects, setName: setName,
                creators: entry.creators, contributors: entry.contributors, dateText: dateText,
                rights: kind, statement: statement, hasMatchingIndex: entry.index == fileIndex,
                isStillImage: entry.types.count == 1 && entry.types[0].lowercased() == "still image",
                searchText: fold(haystack))))
        }
        guard !records.isEmpty else { throw RemoteProviderError.invalidData }
        // Set order, then Id: the same order every time.
        records.sort { ($0.rank, $0.record.id) < ($1.rank, $1.record.id) }
        return LOCCorpus(records: records.map(\.record), asOf: newest)
    }

    private static func itemLCCN(_ id: String) -> String? {
        guard let range = id.range(of: #"^https?://www\.loc\.gov/item/([A-Za-z0-9.-]+)/\z"#, options: .regularExpression)
        else { return nil }
        return String(id[range].dropLast().split(separator: "/").last ?? "")
    }

    private static let restrictive = try! NSRegularExpression(
        pattern: #"restricted|may be protected|permission (is )?required|not evaluated|undetermined"#)
    private static let negations = ["not ", "outside", "only", "except", "unless", "may ", "possib", "unknown", "uncertain"]

    /// The record's rights, read conservatively. Public domain must be stated outright; anything restrictive wins.
    static func classify(_ entries: [String]) -> (LOCRecord.Rights, String?) {
        let cleaned = entries.map(plain).filter { !$0.isEmpty }
        let statements = cleaned.filter { !$0.lowercased().hasPrefix("the library of congress does not own rights") }
        let all = cleaned.joined(separator: " ").lowercased()
        let statement = statements.isEmpty ? nil : String(statements.joined(separator: " ").prefix(500))
        if restrictive.firstMatch(in: all, range: NSRange(all.startIndex..., in: all)) != nil { return (.restricted, statement) }
        let text = statements.joined(separator: " ").lowercased()
        if text.contains("public domain"), !negations.contains(where: { text.contains($0) }) { return (.publicDomain, statement) }
        if text.contains("no known restrictions") { return (.noKnownRestrictions, statement) }
        return (.unstated, statement)
    }

    private static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

private struct LOCPersonEntry: Decodable {
    let name: String?, role: String?
    enum CodingKeys: String, CodingKey { case name = "Name", role = "Role" }
}

private extension KeyedDecodingContainer {
    private static func trimmedText(_ value: String) -> String? {
        guard let first = value.unicodeScalars.first, let last = value.unicodeScalars.last else { return nil }
        if CharacterSet.whitespacesAndNewlines.contains(first) || CharacterSet.whitespacesAndNewlines.contains(last) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return value
    }

    func texts(_ key: Key) -> [String] {
        if let list = try? decode([String?].self, forKey: key) {
            return list.compactMap { $0.flatMap(Self.trimmedText) }
        }
        if let one = try? decode(String.self, forKey: key) {
            return Self.trimmedText(one).map { [$0] } ?? []
        }
        return []
    }

    func people(_ key: Key) -> [LOCRecord.Person] {
        guard let list = try? decode([LOCPersonEntry?].self, forKey: key) else { return [] }
        return list.compactMap { entry in
            // Names stay exactly as the record gives them (initials keep their periods).
            guard let name = entry?.name?.trimmingCharacters(in: CharacterSet(charactersIn: " ,\n")), !name.isEmpty else { return nil }
            let role = entry?.role?.trimmingCharacters(in: .whitespacesAndNewlines)
            return LOCRecord.Person(name: name, role: role?.isEmpty == false ? role : nil)
        }
    }
}

/// The last good metadata + manifest pair, in memory and (when a directory is given) on disk.
///
/// The pair is written as one directory and switched in by one atomic pointer file, so a crash or a bad download can
/// never leave half a corpus: either both files are the new ones or both are the old ones. The directory is always
/// injected; `defaultDirectory()` never returns the user's live app data when running under tests.
final class LOCCorpusStore {
    static let metadataURL = URL(string: "https://data.labs.loc.gov/free-to-use/metadata.json")!
    static let manifestURL = URL(string: "https://data.labs.loc.gov/free-to-use/manifest.json")!
    static let metadataLimit: Int64 = 16 * 1_024 * 1_024
    static let manifestLimit: Int64 = 1_024 * 1_024
    /// The server's own `max-age` (four hours).
    static let revalidateInterval: TimeInterval = 4 * 3_600

    private struct Pointer: Codable {
        var directory: String
        var metadataETag: String?
        var manifestETag: String?
        var checkedAt: Date
    }

    private let directory: URL?
    private let now: () -> Date
    private let lock = NSLock()
    private var corpus: LOCCorpus?
    private var pointer: Pointer?
    private var memoryPair: (metadata: Data, manifest: Data)?
    private var loading: Task<LOCCorpus, Error>?

    init(directory: URL?, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.now = now
    }

    static let shared = LOCCorpusStore(directory: defaultDirectory())

    /// `WALLPIER_LOC_CACHE_DIR` when set; no disk at all under XCTest; else Application Support.
    static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                                 underTests: Bool = NSClassFromString("XCTestCase") != nil) -> URL? {
        if let path = environment["WALLPIER_LOC_CACHE_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        if underTests { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Wallpier", isDirectory: true)
            .appendingPathComponent("LibraryOfCongress", isDirectory: true)
    }

    /// The corpus already in memory; never touches the network or disk.
    var snapshot: LOCCorpus? { lock.lock(); defer { lock.unlock() }; return corpus }

    /// Test seam: forget everything held in memory.
    func reset() { lock.lock(); corpus = nil; pointer = nil; memoryPair = nil; loading = nil; lock.unlock() }

    func corpus(using transport: CatalogTransport, forceRevalidate: Bool = false) async throws -> LOCCorpus {
        let task = startOrJoin(using: transport, force: forceRevalidate)
        return try await task.value
    }

    private func startOrJoin(using transport: CatalogTransport, force: Bool) -> Task<LOCCorpus, Error> {
        lock.lock(); defer { lock.unlock() }
        if let loading { return loading }
        let task = Task<LOCCorpus, Error> { [self] in
            defer { finishLoading() }
            return try await load(using: transport, force: force)
        }
        loading = task
        return task
    }

    private func finishLoading() { lock.lock(); loading = nil; lock.unlock() }

    private func load(using transport: CatalogTransport, force: Bool) async throws -> LOCCorpus {
        lock.lock()
        var current = corpus, state = pointer
        lock.unlock()
        if current == nil, let disk = readDisk() {
            current = disk.corpus; state = disk.pointer
            lock.lock(); corpus = disk.corpus; pointer = disk.pointer; lock.unlock()
        }
        if let current, let state, !force, now().timeIntervalSince(state.checkedAt) < Self.revalidateInterval { return current }
        do {
            let known = current == nil ? nil : state
            // These bounded publisher requests are independent. Both must succeed before the pair can advance.
            async let metadataRequest = transport.conditionalBytes(from: Self.metadataURL, etag: known?.metadataETag,
                                                            maximumBytes: Self.metadataLimit)
            async let manifestRequest = transport.conditionalBytes(from: Self.manifestURL, etag: known?.manifestETag,
                                                                maximumBytes: Self.manifestLimit)
            let (meta, manifest) = try await (metadataRequest, manifestRequest)
            if meta.data == nil, manifest.data == nil, let current, var state {
                state.checkedAt = now()
                lock.lock(); pointer = state; lock.unlock()
                writePointer(state)
                return current
            }
            guard let metadata = try meta.data ?? committed("metadata.json"),
                  let manifestData = try manifest.data ?? committed("manifest.json") else { throw RemoteProviderError.invalidData }
            let next = try LOCCorpus.build(metadata: metadata, manifest: manifestData)
            let nextPointer = Pointer(directory: "pair-\(UUID().uuidString)", metadataETag: meta.etag,
                                      manifestETag: manifest.etag, checkedAt: now())
            let kept = commit(metadata: metadata, manifest: manifestData, pointer: nextPointer)
            lock.lock(); corpus = next; pointer = kept; lock.unlock()
            return next
        } catch {
            // Never half a corpus: keep the last good pair when there is one.
            if let current { return current }
            throw error
        }
    }

    // MARK: Disk

    private func committed(_ name: String) throws -> Data? {
        lock.lock(); let memory = memoryPair; let state = pointer; lock.unlock()
        if let memory { return name == "metadata.json" ? memory.metadata : memory.manifest }
        guard let directory, let state else { return nil }
        return try Data(contentsOf: directory.appendingPathComponent(state.directory).appendingPathComponent(name))
    }

    /// Writes the pair and switches to it with one atomic pointer file. Returns the pointer now in force.
    private func commit(metadata: Data, manifest: Data, pointer next: Pointer) -> Pointer? {
        guard let directory else {
            lock.lock(); memoryPair = (metadata, manifest); lock.unlock()
            return next
        }
        let fileManager = FileManager.default
        do {
            let pair = directory.appendingPathComponent(next.directory, isDirectory: true)
            try fileManager.createDirectory(at: pair, withIntermediateDirectories: true)
            try metadata.write(to: pair.appendingPathComponent("metadata.json"), options: .atomic)
            try manifest.write(to: pair.appendingPathComponent("manifest.json"), options: .atomic)
            try JSONEncoder().encode(next).write(to: directory.appendingPathComponent("current.json"), options: .atomic)
            // Only the pair just switched to is kept.
            for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
            where name.hasPrefix("pair-") && name != next.directory {
                try? fileManager.removeItem(at: directory.appendingPathComponent(name))
            }
            return next
        } catch {
            // The in-memory corpus is still good; the next launch simply fetches again.
            try? fileManager.removeItem(at: directory.appendingPathComponent(next.directory))
            return nil
        }
    }

    private func writePointer(_ state: Pointer) {
        guard let directory else { return }
        try? JSONEncoder().encode(state).write(to: directory.appendingPathComponent("current.json"), options: .atomic)
    }

    private func readDisk() -> (corpus: LOCCorpus, pointer: Pointer)? {
        guard let directory, let data = try? Data(contentsOf: directory.appendingPathComponent("current.json")),
              let state = try? JSONDecoder().decode(Pointer.self, from: data),
              state.directory.range(of: #"^pair-[0-9A-Fa-f-]{36}\z"#, options: .regularExpression) != nil else { return nil }
        let pair = directory.appendingPathComponent(state.directory, isDirectory: true)
        guard let metadata = try? Data(contentsOf: pair.appendingPathComponent("metadata.json")),
              let manifest = try? Data(contentsOf: pair.appendingPathComponent("manifest.json")),
              Int64(metadata.count) <= Self.metadataLimit, Int64(manifest.count) <= Self.manifestLimit,
              let corpus = try? LOCCorpus.build(metadata: metadata, manifest: manifest) else { return nil }
        return (corpus, state)
    }
}

struct LOCCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .locFreeToUse
    // Opened in the user's browser only; the app never requests loc.gov.
    let endpoint = URL(string: "https://www.loc.gov/free-to-use/")!
    let hosts: Set<String> = ["data.labs.loc.gov"]
    let store: LOCCorpusStore
    static let pageSize = 24
    var pinsDownloads: Bool { true }

    init(store: LOCCorpusStore = .shared) { self.store = store }

    /// The search box wording: always a search within the published dataset, dated once it has loaded.
    static func searchLabel(store: LOCCorpusStore = .shared) -> String {
        guard let day = store.snapshot?.asOf else { return "Search within the LoC Free to Use and Reuse dataset" }
        return "Search within the LoC Free to Use and Reuse dataset (metadata as of \(day))"
    }

    static func reference(for record: LOCRecord) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: RemoteProviderID.locFreeToUse.rawValue, wallpaperID: record.id,
            sourcePageURL: record.pageURL, originalURL: record.fileURL, previewURL: record.fileURL,
            thumbnailURL: record.fileURL, width: 0, height: 0, uploader: record.artistNames,
            tags: Array(record.subjects.prefix(8)), cachedLocalPath: nil, title: record.title,
            license: record.rightsLabel, licenseVersion: nil, licenseURL: nil,
            catalog: CatalogRecord(creator: nil, credit: record.credit, browseOnly: !record.isDownloadEligible,
                                   rightsStatement: record.statement, dateText: record.dateText))
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let corpus = try await store.corpus(using: transport)
        let matches = corpus.search(options)
        let lastPage = max(1, (matches.count + Self.pageSize - 1) / Self.pageSize)
        let rows = page <= lastPage ? matches.dropFirst((page - 1) * Self.pageSize).prefix(Self.pageSize) : []
        return RemoteSearchPage(wallpapers: rows.map(Self.reference(for:)), currentPage: page, lastPage: lastPage,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// Re-reads the (revalidated, at most every four hours) corpus: a record that vanished, or whose rights, Index or
    /// bytes changed, comes back ineligible and `checkedReference` rejects it.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue else { throw RemoteProviderError.catalogOriginalIneligible }
        let corpus = try await store.corpus(using: transport)
        guard let record = corpus.byID[reference.wallpaperID] else { throw RemoteProviderError.catalogOriginalIneligible }
        return Self.reference(for: record)
    }

    /// Only the manifest's own file for this record. Until the corpus is in memory the exact shape is enough: the
    /// download itself always goes through `refresh` and the MD5 pin first.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard let expected = LOCCorpus.fileURL(for: id), CatalogURL.isHTTPS(url), url.absoluteString == expected.absoluteString,
              url.query == nil else { return false }
        guard let record = store.snapshot?.byID[id] else { return true }
        return original ? record.isDownloadEligible : record.isPreviewable
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        guard let lccn = LOCCorpus.lccn(of: id), let page = LOCCorpus.pageURL(lccn: lccn) else { return false }
        return CatalogURL.isHTTPS(url) && url.absoluteString == page.absoluteString
    }

    func expectedMD5(for id: String) -> String? { store.snapshot?.byID[id]?.md5 }
    func expectedByteCount(for id: String) -> Int64? { store.snapshot?.byID[id]?.byteCount }

    static func md5(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = Insecure.MD5()
        while let chunk = try handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
