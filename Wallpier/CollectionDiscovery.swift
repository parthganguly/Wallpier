import Foundation

extension SimilarWorks {
    struct CollectionSuggestion: Equatable {
        let reference: WallpaperReference
        let reason: String
    }

    /// Call off the main thread. Only catalogue evidence shared by distinct works in this
    /// collection can lead to a suggestion. Saved titles, tags and maker names supply no terms.
    static func collectionSuggestions(for exemplars: [WallpaperReference],
                                      excluding: Set<String>) throws -> [CollectionSuggestion] {
        try Task.checkCancellation()
        var identities = Set<String>()
        let supported = exemplars.filter { supports($0) && identities.insert($0.identityKey).inserted }
        guard supported.count >= 2 else { return [] }
        let nga = NGACatalogAdapter().corpus
        try Task.checkCancellation()
        let saam = SAAMCatalogAdapter.bundledCatalogue
        try Task.checkCancellation()
        let saamIDs = Set(supported.filter { $0.provider == .saam }.compactMap { Int($0.wallpaperID) })
        var members: [CollectionRecord] = supported.compactMap { ref in
            guard ref.provider == .nga, let work = nga?.work(id: ref.wallpaperID) else { return nil }
            return .nga(work)
        }
        if !saamIDs.isEmpty, let saam {
            for (index, entry) in saam.records.enumerated() {
                if index.isMultiple(of: 256) { try Task.checkCancellation() }
                if saamIDs.contains(entry.artworkID) { members.append(.saam(entry)) }
            }
        }
        var origins: [CollectionTerm: (member: Int, count: Int)] = [:]
        var objects = Set<String>()
        var makers = Set<String>()
        var informativeMembers = 0
        for (number, member) in members.enumerated() where objects.insert(member.objectKey).inserted {
            try Task.checkCancellation()
            makers.formUnion(makerKeys(member.makerNames))
            let terms = member.terms
            if !terms.isEmpty { informativeMembers += 1 }
            for term in terms {
                origins[term, default: (number, 0)].count += 1
            }
        }
        guard informativeMembers >= 2 else { return [] }
        let index = try collectionIndex.postings(nga: nga, saam: saam)
        let total = (nga?.works.count ?? 0) + (saam?.records.count ?? 0)
        var scores: [Int: CollectionScore] = [:]
        var weights: [CollectionTerm: Double] = [:]
        for term in origins.keys.sorted() {
            guard let origin = origins[term], let rows = index[term], !rows.isEmpty,
                  rows.count <= max(1, total / 20) else { continue }
            let weight = log(Double(total + 1) / Double(rows.count + 1)) * Double(origin.count)
            weights[term] = weight
            for (offset, row) in rows.enumerated() {
                if offset.isMultiple(of: 256) { try Task.checkCancellation() }
                var score = scores[row] ?? CollectionScore(firstMember: origin.member)
                score.weight += weight
                score.multipleMembers = score.multipleMembers || origin.count > 1 || score.firstMember != origin.member
                scores[row] = score
            }
        }
        // Within each museum, the stable row index breaks ties. Between equally strong records
        // prefer the museum with fewer selected results; rights and maker exclusions still apply.
        let ranked = try scores.filter { $0.value.multipleMembers }.sorted {
            try Task.checkCancellation()
            if $0.value.weight != $1.value.weight { return $0.value.weight > $1.value.weight }
            return $0.key < $1.key
        }
        var ngaRows = ranked.filter { $0.key >= 0 }[...]
        var saamRows = ranked.filter { $0.key < 0 }[...]
        var ngaCount = 0
        let excluded = excluding.union(identities)
        var titles = Set<String>()
        var results: [CollectionSuggestion] = []
        while !ngaRows.isEmpty || !saamRows.isEmpty {
            try Task.checkCancellation()
            let ngaWeight = ngaRows.first?.value.weight ?? -.infinity
            let saamWeight = saamRows.first?.value.weight ?? -.infinity
            let takeNGA = ngaWeight > saamWeight || (ngaWeight == saamWeight && ngaCount * 2 < results.count)
            let row = takeNGA ? ngaRows.removeFirst().key : saamRows.removeFirst().key
            let record: CollectionRecord
            if row < 0, let saam { record = .saam(saam.records[~row]) }
            else if row >= 0, let nga { record = .nga(nga.works[row]) }
            else { continue }
            guard !objects.contains(record.objectKey), !excluded.contains(record.identityKey) else { continue }
            let names = makerKeys(record.makerNames)
            guard names.isDisjoint(with: makers), let ref = record.reference,
                  !ref.isBrowseOnly else { continue }
            let title = ref.displayTitle.lowercased()
            guard titles.insert(title).inserted else { continue }
            let evidence = record.terms.filter { weights[$0] != nil }.sorted {
                let a = weights[$0]!, b = weights[$1]!
                return a == b ? $0 < $1 : a > b
            }
            // When two different terms connect two works, name both exemplars even if another
            // term from the first would have a slightly higher score.
            guard let first = evidence.first, let origin = origins[first] else { continue }
            let remainder = evidence.dropFirst()
            let second = origin.count > 1 ? remainder.first : remainder.first {
                guard let next = origins[$0] else { return false }
                return next.count > 1 || next.member != origin.member
            }
            let reason = [first, second].compactMap { $0 }.compactMap { term -> String? in
                guard let source = origins[term] else { return nil }
                let basis = source.count > 1 ? "in \(source.count) collection works" : "from “\(members[source.member].title)”"
                return "\(term.label) · \(term.word) \(basis)"
            }.joined(separator: "\n")
            results.append(CollectionSuggestion(reference: ref, reason: reason))
            if takeNGA { ngaCount += 1 }
            makers.formUnion(names)
            objects.insert(record.objectKey)
            if results.count == 6 { break }
        }
        return results
    }

    private struct CollectionScore {
        let firstMember: Int
        var weight = 0.0
        var multipleMembers = false
    }

    private static let collectionIndex = CollectionPostings()
}

/// A small controlled vocabulary permits published subject/place and material matches without
/// treating an arbitrary word in a person's name as a subject. Inflections are explicit.
private struct CollectionTerm: Hashable, Comparable {
    let isMedium: Bool
    let word: String
    var label: String { isMedium ? "Medium" : "Title" }
    static func < (a: Self, b: Self) -> Bool {
        a.isMedium == b.isMedium ? a.word < b.word : !a.isMedium
    }

    static let titles = vocabulary("""
        marsh:marshes marshland:marshlands hay meadow:meadows shore:shores coast:coasts beach:beaches
        river:rivers stream:streams lake:lakes pond:ponds waterfall:waterfalls canal:canals harbor:harbors:harbour:harbours
        bridge:bridges tower:towers church:churches cathedral:cathedrals market:markets mill:mills garden:gardens
        mountain:mountains forest:forests tree:trees orchard:orchards farm:farms barn:barns harvest:harvests harvesting
        berry:berries picker:pickers cattle sheep flock:flocks horse:horses bird:birds flower:flowers
        ship:ships boat:boats sailboat:sailboats fishing fish fisherman:fishermen
        quilt:quilts quilting textile:textiles pattern:patterns star:stars embroidery
        vase:vases bowl:bowls cup:cups basket:baskets porcelain
        portrait:portraits silhouette:silhouettes nude:nudes dancer:dancers musician:musicians
        venice:venezia paris london rome:roma amsterdam florence:firenze japan:japanese egypt:egyptian
        winter autumn spring summer snow storm:storms moonlight sunset:sunsets night
        """)
    static let media = vocabulary("""
        aquatint:aquatints drypoint:drypoints etching:etchings engraving:engravings woodcut:woodcuts
        linocut:linocuts lithograph:lithographs:lithography screenprint:screenprints:serigraph:serigraphs
        mezzotint:mezzotints monotype:monotypes cyanotype:cyanotypes daguerreotype:daguerreotypes
        platinum palladium albumen gelatin silver collotype:collotypes photogravure:photogravures
        gouache pastel:pastels chalk tempera encaustic fresco:frescoes casein
        porcelain enamel:enamels biscuit stoneware earthenware terracotta bronze marble alabaster
        tapestry:tapestries textile:textiles linen cotton silk wool embroidery quilting appliqué:applique
        lacquer gilding gold silverpoint
        """)

    private static func vocabulary(_ groups: String) -> [String: String] {
        var result: [String: String] = [:]
        for group in groups.split(whereSeparator: { $0.isWhitespace }) {
            let words = group.split(separator: ":")
            for word in words { result[String(word)] = String(words[0]) }
        }
        return result
    }

    static func extract(title: String?, medium: String?) -> Set<Self> {
        var terms = Set<Self>()
        func read(_ text: String?, dictionary: [String: String], medium: Bool) {
            guard let text else { return }
            for token in text.lowercased().split(whereSeparator: { !$0.isLetter }) {
                if let word = dictionary[String(token)] { terms.insert(Self(isMedium: medium, word: word)) }
            }
        }
        read(title, dictionary: titles, medium: false)
        read(medium, dictionary: media, medium: true)
        return terms
    }
}

private enum CollectionRecord {
    case nga(NGACorpus.Work)
    case saam(SAAMCatalog.Entry)

    var title: String {
        switch self {
        case .nga(let w): return DisplayText.title(w.title)
        case .saam(let w): return DisplayText.title(w.title)
        }
    }
    var terms: Set<CollectionTerm> {
        switch self {
        case .nga(let w): return CollectionTerm.extract(title: w.title, medium: w.medium)
        case .saam(let w): return CollectionTerm.extract(title: w.title, medium: w.medium)
        }
    }
    var objectKey: String {
        switch self {
        case .nga(let w): return "nga:\(w.objectID)"
        case .saam(let w): return "saam:\(w.artworkID)"
        }
    }
    var identityKey: String {
        switch self {
        case .nga(let w): return "nga:\(w.id)"
        case .saam(let w): return "saam:\(w.artworkID)"
        }
    }
    var makerNames: [String] {
        switch self {
        case .nga(let w): return w.artists.map(\.name)
        case .saam(let w): return w.makers
        }
    }
    var reference: WallpaperReference? {
        switch self {
        case .nga(let w): return NGACatalogAdapter.reference(for: w)
        case .saam(let w): return SAAMCatalogAdapter.reference(for: w)
        }
    }
}

/// Postings refer to rows of the two already shared, immutable provider catalogues.
private final class CollectionPostings {
    typealias Table = [CollectionTerm: [Int]]
    private let condition = NSCondition()
    private var building = false
    private var cached: Table?

    func postings(nga: NGACorpus?, saam: SAAMCatalog.Catalogue?) throws -> Table {
        condition.lock()
        while building && !Task.isCancelled {
            _ = condition.wait(until: Date(timeIntervalSinceNow: 0.05))
        }
        if Task.isCancelled {
            condition.unlock()
            throw CancellationError()
        }
        if let cached {
            condition.unlock()
            return cached
        }
        building = true
        condition.unlock()

        var result: Table = [:]
        defer {
            condition.lock()
            building = false
            condition.broadcast()
            condition.unlock()
        }
        for (index, work) in (nga?.works ?? []).enumerated() {
            if index.isMultiple(of: 128) { try Task.checkCancellation() }
            for term in CollectionRecord.nga(work).terms { result[term, default: []].append(index) }
        }
        for (index, work) in (saam?.records ?? []).enumerated() {
            if index.isMultiple(of: 128) { try Task.checkCancellation() }
            for term in CollectionRecord.saam(work).terms { result[term, default: []].append(~index) }
        }
        try Task.checkCancellation()
        condition.lock()
        cached = result
        condition.unlock()
        return result
    }
}
