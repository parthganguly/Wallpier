import Darwin
import Foundation

/// Endless Sky: game scene art from the `endless-sky-high-dpi` repository, offered under the repository's own
/// DEP-5 copyright file.
///
/// Rights come from that file alone, evaluated at a pinned commit: a scene is offered only when the last
/// matching stanza licenses it exactly `CC-BY-SA-4.0`, carries no `Comment` (derivations and extra-credit
/// notes are out of scope), and credits a single maker who is not `Various`. Everything else — public domain,
/// CC0, CC-BY-4.0 (ESO), anything with a `Comment` — is hidden and counted, never shown. The repository and
/// its committers are never credited as authors; the maker named in `Copyright` is.
///
/// Every fetch after release resolution uses the 40-hex commit SHA, never the tag: the tag-to-commit binding
/// is only ever proven by the Git ref lookup at resolution time. Each check costs three `api.github.com`
/// calls (unauthenticated quota: 60/h), so the resolved release is cached under the `releases/latest` ETag
/// for at least an hour, and raw fetches are bounded (copyright at 512 KB). The listed scenes are in-game
/// `@2x` renders around 1080 px wide — game scene art, not desktop-resolution originals — so a reference
/// carries no pixel size until the original is downloaded and decoded.
struct EndlessSkyCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .endlessSky
    let endpoint = URL(string: "https://github.com/endless-sky/endless-sky-high-dpi")!
    let hosts: Set<String> = ["api.github.com", "raw.githubusercontent.com"]

    private static let repository = "endless-sky/endless-sky-high-dpi"
    private static let apiRoot = "https://api.github.com/repos/\(repository)"
    private static let rawRoot = "https://raw.githubusercontent.com/\(repository)"
    private static let pageRoot = "https://github.com/\(repository)/blob"
    private static let scenesPath = "images/scene"
    private static let licenseName = "CC BY-SA"
    private static let licenseVersion = "4.0"
    private static let licenseURL = URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!
    /// Unauthenticated GitHub quota is 60/h per host; each check makes three API calls, so one hour is the
    /// floor for re-checking `releases/latest`, which itself is negotiated with an ETag.
    private static let releaseTTL: TimeInterval = 3600
    private static let copyrightMaximumBytes: Int64 = 512 * 1024
    private static let listingMaximumBytes: Int64 = 4 * 1024 * 1024
    private static let fileExtensions: Set<String> = ["png", "jpg", "jpeg"]

    // MARK: Rights

    /// One DEP-5 stanza. `files` holds the glob list of a possibly folded `Files:` field.
    struct RightsStanza: Equatable {
        var files: [String] = []
        var copyright: String?
        var license: String?
        var comment: String?
    }

    /// Who the winning stanza names: the maker Wallpier credits, never the repository or a committer.
    struct Maker: Equatable {
        let name: String
        let creatorID: String
        let artistURL: URL?
    }

    /// Parses DEP-5 stanzas: blank-line separated, `#` comments skipped, continuation lines start with
    /// whitespace and fold into the previous field.
    static func rightsStanzas(in text: String) -> [RightsStanza] {
        var stanzas: [RightsStanza] = []
        var current: RightsStanza?
        var key: String?
        func commit() {
            if let current { stanzas.append(current) }
            current = nil
            key = nil
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { commit(); continue }
            if trimmed.hasPrefix("#") { continue }
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                guard let key, var stanza = current else { continue }
                let folded = " " + trimmed
                switch key {
                case "files": stanza.files.append(contentsOf: trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init))
                case "copyright": stanza.copyright = (stanza.copyright ?? "") + folded
                case "license": stanza.license = (stanza.license ?? "") + folded
                case "comment": stanza.comment = (stanza.comment ?? "") + folded
                default: break
                }
                current = stanza
                continue
            }
            guard let separator = trimmed.firstIndex(of: ":") else { continue }
            let field = trimmed[..<separator].trimmingCharacters(in: .whitespaces)
            guard field.range(of: #"^[A-Za-z][A-Za-z0-9-]*\z"#, options: .regularExpression) != nil else { continue }
            key = field.lowercased()
            let value = String(trimmed[trimmed.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if current == nil { current = RightsStanza() }
            switch key! {
            case "files": current?.files.append(contentsOf: value.split(whereSeparator: { $0.isWhitespace }).map(String.init))
            case "copyright": current?.copyright = value
            case "license": current?.license = value
            case "comment": current?.comment = value
            default: break
            }
        }
        commit()
        return stanzas
    }

    /// DEP-5 glob matching: Darwin `fnmatch(3)` with no `FNM_PATHNAME`, so `*` crosses `/` and `?` stands in
    /// for the spaces in scene filenames.
    static func fnmatches(_ pattern: String, path: String) -> Bool {
        fnmatch(pattern, path, 0) == 0
    }

    /// The last matching stanza wins.
    static func rights(for path: String, in stanzas: [RightsStanza]) -> RightsStanza? {
        var match: RightsStanza?
        for stanza in stanzas where stanza.files.contains(where: { fnmatches($0, path: path) }) {
            match = stanza
        }
        return match
    }

    /// The narrow rule: exactly `CC-BY-SA-4.0`, no `Comment`, one named maker who is not `Various`.
    static func maker(for path: String, in stanzas: [RightsStanza]) -> Maker? {
        guard let rule = rights(for: path, in: stanzas),
              rule.comment == nil,
              rule.license?.trimmingCharacters(in: .whitespaces) == "CC-BY-SA-4.0",
              let copyright = rule.copyright?.trimmingCharacters(in: .whitespaces), !copyright.isEmpty,
              copyright.caseInsensitiveCompare("Various") != .orderedSame else { return nil }
        return maker(named: copyright)
    }

    /// Builds the maker from the stanza's `Copyright` text: a trailing `<email>` or `(email)` is removed —
    /// emails are never displayed — and a trailing GitHub profile becomes the Portfolios-form creator.
    static func maker(named copyright: String) -> Maker? {
        var name = copyright.trimmingCharacters(in: .whitespaces)
        var creatorID: String?
        var artistURL: URL?
        if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
            let inner = name[name.index(after: open)..<name.index(before: name.endIndex)]
                .trimmingCharacters(in: .whitespaces)
            let profile = "https://github.com/"
            if inner.hasPrefix(profile) {
                let user = String(inner.dropFirst(profile.count))
                if !user.isEmpty, !user.contains(where: { $0.isWhitespace }), !user.contains("/") {
                    name = name[..<open].trimmingCharacters(in: .whitespaces)
                    creatorID = "github.com/\(user)"
                    artistURL = URL(string: inner)
                }
            } else if inner.contains("@") {
                name = name[..<open].trimmingCharacters(in: .whitespaces)
            }
        }
        if creatorID == nil, name.hasSuffix(">"), let open = name.lastIndex(of: "<"),
           name[open...].contains("@") {
            name = name[..<open].trimmingCharacters(in: .whitespaces)
        }
        guard !name.isEmpty else { return nil }
        return Maker(name: name, creatorID: creatorID ?? "endless-sky:\(name.lowercased())", artistURL: artistURL)
    }

    // MARK: Listing and resolution

    struct Scene: Equatable {
        let wallpaperID: String
        let blobSHA: String
        let maker: Maker
    }

    private struct ContentsEntry: Decodable {
        let name: String
        let path: String
        let sha: String
        let size: Int
        let type: String
    }

    private struct LatestRelease: Decodable {
        let tagName: String
        enum CodingKeys: String, CodingKey { case tagName = "tag_name" }
    }

    private struct GitRef: Decodable {
        struct Object: Decodable {
            let sha: String
            let type: String
        }

        let object: Object
    }

    struct ResolvedRelease {
        let tag: String
        let commit: String
        let scenes: [Scene]
        let hiddenCount: Int

        func scene(_ wallpaperID: String) -> Scene? { scenes.first { $0.wallpaperID == wallpaperID } }
    }

    static func validTag(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,126}\z"#, options: .regularExpression) != nil
    }

    static func validRevision(_ value: String) -> Bool {
        value.range(of: #"^[a-f0-9]{40}\z"#, options: .regularExpression) != nil && value.contains { $0 != "0" }
    }

    static func validID(_ value: String) -> Bool {
        guard value.range(of: #"^[A-Za-z0-9@._' -]{1,128}\z"#, options: .regularExpression) != nil,
              value != ".", value != ".." else { return false }
        let parts = value.split(separator: ".")
        guard parts.count > 1, let stem = parts.dropLast().last, !stem.isEmpty,
              let suffix = parts.last else { return false }
        return fileExtensions.contains(suffix.lowercased())
    }

    private static func percentEncoded(_ name: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
    }

    static func rawURL(commit: String, wallpaperID: String) -> URL? {
        URL(string: "\(rawRoot)/\(commit)/\(scenesPath)/\(percentEncoded(wallpaperID))")
    }

    static func pageURL(commit: String, wallpaperID: String) -> URL? {
        URL(string: "\(pageRoot)/\(commit)/\(scenesPath)/\(percentEncoded(wallpaperID))")
    }

    /// Resolves `releases/latest` to a commit: a lightweight tag ref points straight at the commit; an
    /// annotated tag is dereferenced exactly once. Anything else fails closed.
    static func commit(for tag: String, using transport: CatalogTransport) async throws -> String {
        var object = try await transport.json(GitRef.self, from: URL(string: "\(apiRoot)/git/ref/tags/\(percentEncoded(tag))")!,
                                              maximumBytes: 65_536, revalidate: true).object
        if object.type == "tag" {
            object = try await transport.json(GitRef.self, from: URL(string: "\(apiRoot)/git/tags/\(object.sha)")!,
                                              maximumBytes: 65_536, revalidate: true).object
        }
        guard object.type == "commit", validRevision(object.sha) else { throw RemoteProviderError.invalidData }
        return object.sha
    }

    /// Lists the scene directory at the commit and evaluates the copyright file for every listed file.
    static func scenes(at commit: String, using transport: CatalogTransport) async throws -> (scenes: [Scene], hiddenCount: Int) {
        let listing = try await transport.json([ContentsEntry].self,
                                               from: CatalogURL.make("\(apiRoot)/contents/\(scenesPath)", [.init(name: "ref", value: commit)]),
                                               maximumBytes: listingMaximumBytes, revalidate: true)
        let rightsData = try await transport.bytes(from: URL(string: "\(rawRoot)/\(commit)/copyright")!,
                                                   maximumBytes: copyrightMaximumBytes, accept: "text/plain", revalidate: true)
        guard let copyright = String(data: rightsData, encoding: .utf8) else { throw RemoteProviderError.invalidData }
        let stanzas = rightsStanzas(in: copyright)
        var scenes: [Scene] = []
        var hidden = 0
        for entry in listing where entry.type == "file" {
            guard entry.path == "\(scenesPath)/\(entry.name)", entry.name.contains("."),
                  fileExtensions.contains(entry.name.split(separator: ".").last!.lowercased()),
                  (1_024...40_000_000).contains(entry.size),
                  validID(entry.name) else { continue }
            guard let maker = maker(for: entry.path, in: stanzas) else {
                hidden += 1
                continue
            }
            scenes.append(Scene(wallpaperID: entry.name, blobSHA: entry.sha, maker: maker))
        }
        return (scenes.sorted { ($0.maker.name, $0.wallpaperID) < ($1.maker.name, $1.wallpaperID) }, hidden)
    }

    /// Resolves the latest release, reusing a previous resolution when `releases/latest` is unchanged (304).
    static func resolve(previous: ResolvedRelease?, etag: String?, using transport: CatalogTransport)
        async throws -> (release: ResolvedRelease, etag: String?) {
        let (data, tag) = try await transport.conditionalBytes(from: URL(string: "\(apiRoot)/releases/latest")!,
                                                               etag: etag, maximumBytes: 65_536)
        guard let data else {
            guard let previous else { throw RemoteProviderError.invalidResponse }
            return (previous, tag ?? etag)
        }
        guard let latest = try? JSONDecoder().decode(LatestRelease.self, from: data), validTag(latest.tagName) else {
            throw RemoteProviderError.invalidData
        }
        let commit = try await commit(for: latest.tagName, using: transport)
        let listed = try await scenes(at: commit, using: transport)
        return (ResolvedRelease(tag: latest.tagName, commit: commit, scenes: listed.scenes, hiddenCount: listed.hiddenCount), tag)
    }

    /// One resolution shared by search and refresh. `releases/latest` is negotiated with its ETag and the
    /// result is kept for at least `releaseTTL`; refresh re-resolves by skipping the TTL only.
    private actor ReleaseCache {
        private var release: ResolvedRelease?
        private var etag: String?
        private var checkedAt = Date.distantPast
        private var loading: Task<(release: ResolvedRelease, etag: String?), Error>?

        func current(using transport: CatalogTransport, force: Bool) async throws -> ResolvedRelease {
            if !force, let release, Date().timeIntervalSince(checkedAt) < EndlessSkyCatalogAdapter.releaseTTL {
                return release
            }
            if let loading { return try await loading.value.0 }
            let task = Task {
                try await EndlessSkyCatalogAdapter.resolve(previous: release, etag: etag, using: transport)
            }
            loading = task
            defer { loading = nil }
            let (resolved, tag) = try await task.value
            release = resolved
            etag = tag
            checkedAt = Date()
            return resolved
        }
    }

    private static let cache = ReleaseCache()

    // MARK: CatalogAdapter

    /// The filename stem, cleaned: scene files are named after the game's own scene identifiers.
    static func title(for wallpaperID: String) -> String {
        DisplayText.title(wallpaperID.split(separator: ".").dropLast().joined(separator: "."))
    }

    private static func reference(_ scene: Scene, commit: String) -> WallpaperReference {
        let original = rawURL(commit: commit, wallpaperID: scene.wallpaperID)!
        let title = Self.title(for: scene.wallpaperID)
        let credit = "\(scene.maker.name) · Endless Sky (CC BY-SA 4.0)"
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.endlessSky.rawValue, wallpaperID: scene.wallpaperID,
            sourcePageURL: pageURL(commit: commit, wallpaperID: scene.wallpaperID)!,
            originalURL: original, previewURL: original, thumbnailURL: original,
            width: 0, height: 0, uploader: scene.maker.name, tags: ["game artwork"], cachedLocalPath: nil,
            title: title, license: licenseName, licenseVersion: licenseVersion, licenseURL: licenseURL,
            catalog: CatalogRecord(
                creator: CatalogCreator(id: scene.maker.creatorID, name: scene.maker.name),
                credit: credit,
                gitBlobSHA1: scene.blobSHA
            )
        )
    }

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let release = try await Self.cache.current(using: transport, force: false)
        let query = options.trimmedQuery
        let matches = release.scenes.filter { scene in
            (options.creator.map { $0.id == scene.maker.creatorID } ?? true)
                && (query.isEmpty || [Self.title(for: scene.wallpaperID), scene.maker.name]
                    .contains { $0.localizedStandardContains(query) })
        }
        let rows = page == 1 ? matches.map { Self.reference($0, commit: release.commit) } : []
        return RemoteSearchPage(wallpapers: rows, currentPage: max(1, page), lastPage: 1, total: matches.count,
                                rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil),
                                hiddenCount: query.isEmpty && page == 1 ? release.hiddenCount : 0)
    }

    /// Re-resolves the latest release (forced) and re-evaluates the rights at the new commit: a file that is
    /// gone or no longer qualifies becomes ineligible; a still-eligible file rolls forward to the new commit
    /// URL and blob SHA under the same identity key.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue else { throw RemoteProviderError.notOpenAccess }
        let release = try await Self.cache.current(using: transport, force: true)
        guard let scene = release.scene(reference.wallpaperID) else { throw RemoteProviderError.notOpenAccess }
        return Self.reference(scene, commit: release.commit)
    }

    /// Structural check in the Plasma style: the exact repository and scene directory, a 40-hex revision
    /// (a tag ref such as `v0.11.4` is rejected), this wallpaper ID as the final path component, and a path
    /// whose percent-encoding decodes to the very path it claims — no traversal, no query, no fragment.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        Self.validID(id) && Self.validRaw(url, id: id)
    }

    private static func validRaw(_ url: URL, id: String) -> Bool {
        guard CatalogURL.isHTTPS(url), let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "raw.githubusercontent.com", components.user == nil, components.password == nil,
              components.port == nil, components.query == nil, components.fragment == nil,
              let decoded = components.percentEncodedPath.removingPercentEncoding, decoded == components.path else {
            return false
        }
        let parts = decoded.components(separatedBy: "/")
        return parts.count == 7 && Array(parts[1...2]) == ["endless-sky", "endless-sky-high-dpi"]
            && validRevision(parts[3]) && parts[4] == "images" && parts[5] == "scene" && parts[6] == id
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.validID(id) && Self.validPage(url, id: id)
    }

    private static func validPage(_ url: URL, id: String) -> Bool {
        guard CatalogURL.isHTTPS(url), let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "github.com", components.user == nil, components.password == nil,
              components.port == nil, components.query == nil, components.fragment == nil,
              let decoded = components.percentEncodedPath.removingPercentEncoding, decoded == components.path else {
            return false
        }
        let parts = decoded.components(separatedBy: "/")
        return parts.count == 8 && Array(parts[1...2]) == ["endless-sky", "endless-sky-high-dpi"]
            && parts[3] == "blob" && validRevision(parts[4]) && parts[5] == "images" && parts[6] == "scene"
            && parts[7] == id
    }
}
