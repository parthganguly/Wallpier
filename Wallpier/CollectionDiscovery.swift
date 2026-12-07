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
        let members: [CollectionRecord] = supported.compactMap { ref in
            switch ref.provider {
            case .nga: return (nga?.work(id: ref.wallpaperID)).map(CollectionRecord.nga)
            case .saam: return SAAMCatalogAdapter.publishedEntry(for: ref.wallpaperID).map(CollectionRecord.saam)
            default: return nil
            }
        }
        var origins: [CollectionTerm: (member: Int, count: Int)] = [:]
        var objects = Set<String>()
        var makers = Set<String>()
        var context = CollectionContext()
        var informativeMembers = 0
        for (number, member) in members.enumerated() where objects.insert(member.objectKey).inserted {
            try Task.checkCancellation()
            makers.formUnion(makerKeys(member.makerNames))
            let terms = member.terms
            if !terms.isEmpty {
                informativeMembers += 1
                context.include(member)
            }
            for term in terms {
                origins[term, default: (number, 0)].count += 1
            }
        }
        guard informativeMembers >= 2 else { return [] }
        try Task.checkCancellation()
        let index = collectionPostings
        try Task.checkCancellation()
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
        try Task.checkCancellation()
        var qualified: [(key: Int, value: CollectionScore)] = []
        for (row, var score) in scores where score.multipleMembers {
            if qualified.count.isMultiple(of: 128) { try Task.checkCancellation() }
            let record: CollectionRecord
            if row < 0, let saam { record = .saam(saam.records[~row]) }
            else if row >= 0, let nga { record = .nga(nga.works[row]) }
            else { continue }
            score.weight *= context.multiplier(for: record)
            qualified.append((row, score))
        }
        let ranked = qualified.sorted {
            if $0.value.weight != $1.value.weight { return $0.value.weight > $1.value.weight }
            return $0.key < $1.key
        }
        try Task.checkCancellation()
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
            var reason = [first, second].compactMap { $0 }.compactMap { term -> String? in
                guard let source = origins[term] else { return nil }
                let basis = source.count > 1 ? "in \(source.count) collection works" : "from “\(members[source.member].title)”"
                return "\(term.label) · \(term.word) \(basis)"
            }.joined(separator: "\n")
            if second == nil, let detail = context.detail(for: record) { reason += "\n" + detail }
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

    /// Row offsets into the existing, immutable corpora. The first explicit query builds the
    /// table once on its lookup task. Later queries reuse it, even if that first view closes.
    private static let collectionPostings: [CollectionTerm: [Int]] = {
        var rows: [CollectionTerm: [Int]] = [:]
        var termsByMedium: [String: Set<CollectionTerm>] = [:]
        func add(title: String?, medium: String?, row: Int) {
            for term in CollectionTerm.extract(title: title, medium: nil) {
                rows[term, default: []].append(row)
            }
            guard let medium else { return }
            let mediumTerms: Set<CollectionTerm>
            if let cached = termsByMedium[medium] {
                mediumTerms = cached
            } else {
                mediumTerms = CollectionTerm.extract(title: nil, medium: medium)
                termsByMedium[medium] = mediumTerms
            }
            for term in mediumTerms { rows[term, default: []].append(row) }
        }
        for (offset, work) in (NGACatalogAdapter().corpus?.works ?? []).enumerated() {
            add(title: work.title, medium: work.medium, row: offset)
        }
        for (offset, work) in (SAAMCatalogAdapter.bundledCatalogue?.records ?? []).enumerated() {
            add(title: work.title, medium: work.medium, row: ~offset)
        }
        return rows
    }()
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
        monotype:monotypes cyanotype:cyanotypes daguerreotype:daguerreotypes
        platinum:palladium albumen gelatin collotype:collotypes photogravure:photogravures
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
        for technique in SimilarWorks.Technique.inMedium(medium) {
            terms.insert(Self(isMedium: true, word: technique.rawValue.lowercased()))
        }
        return terms
    }
}

/// Corroboration changes the order of already eligible results. A matching classification,
/// common material, or stray name cannot admit a record to a collection's suggestions.
private struct CollectionContext {
    private var forms: [String: Int] = [:]
    private var primaryMedia: [String: Int] = [:]
    private var phrases = Set<String>()
    private var titleTerms = Set<String>()

    mutating func include(_ record: CollectionRecord) {
        if let form = record.form { forms[form, default: 0] += 1 }
        if let medium = record.primaryMedium { primaryMedia[medium, default: 0] += 1 }
        let words = Self.words(record.rawTitle)
        phrases.formUnion(Self.phrases(in: words))
        titleTerms.formUnion(words.compactMap { CollectionTerm.titles[$0] })
    }

    func multiplier(for record: CollectionRecord) -> Double {
        var factor = 1.0
        if let form = record.form, forms[form, default: 0] >= 2 { factor += 0.12 }
        if let medium = record.primaryMedium, primaryMedia[medium, default: 0] >= 2 { factor += 0.22 }
        if let medium = record.medium, medium.contains(";") || medium.contains(" with ") {
            let components = medium.lowercased().components(separatedBy: " with ")
            let main = components[0].prefix(while: { $0 != ";" })
            let mainWords = Set(main.split(whereSeparator: { !$0.isLetter }).map(String.init))
            let allWords = Set(Self.words(medium))
            if primaryMedia.contains(where: { word, count in
                count >= 2 && !mainWords.contains(word) && allWords.contains(word)
            }) { factor -= 0.35 }
        }
        let words = Self.words(record.rawTitle)
        if !phrases.isDisjoint(with: Self.phrases(in: words)) { factor += 0.50 }
        if words.indices.contains(where: { index in
            guard let term = CollectionTerm.titles[words[index]], titleTerms.contains(term) else { return false }
            // An independent subject, a location phrase or a noun followed by its own modifier
            // provides stronger title evidence than a modifier of another noun.
            return words.count == 1
                || (index + 1 < words.count && Self.prepositions.contains(words[index + 1]))
                || (index > 0 && Self.introducers.contains(words[index - 1]))
        }) { factor += 0.18 }
        return factor
    }

    func detail(for record: CollectionRecord) -> String? {
        let overlap = phrases.intersection(Self.phrases(in: Self.words(record.rawTitle)))
        if let phrase = overlap.sorted().first { return "Titles also share “\(phrase)”" }
        if let medium = record.primaryMedium, primaryMedia[medium, default: 0] >= 2 {
            return "Leading medium term · \(medium)"
        }
        if let form = record.form, forms[form, default: 0] >= 2 { return "Shared catalogue classification · \(form)" }
        return nil
    }

    private static let locative: Set<String> = ["at", "beside", "along", "near", "across", "in", "by", "from"]
    private static let introducers = locative.union(["the", "a", "through", "behind"])
    private static let prepositions = locative.union(["of", "with", "on"])
    private static let stop = prepositions.union(["the", "and", "after", "for", "from", "his", "its", "her", "two", "study", "studies", "untitled"])
    private static func words(_ title: String) -> [String] {
        title.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    }
    private static func phrases(in words: [String]) -> Set<String> {
        var phrases = Set<String>()
        for (first, second) in zip(words, words.dropFirst())
        where first.count > 2 && second.count > 2 && !stop.contains(first) && !stop.contains(second) {
            phrases.insert(first + " " + second)
        }
        return phrases
    }
}

private enum CollectionRecord {
    case nga(NGACorpus.Work)
    case saam(SAAMCatalog.Entry)

    var rawTitle: String {
        switch self {
        case .nga(let w): return w.title ?? ""
        case .saam(let w): return w.title
        }
    }
    var form: String? {
        let labels: [String]
        switch self {
        case .nga(let w): labels = w.classification.map { [$0] } ?? []
        case .saam(let w): labels = w.types
        }
        if let form = SimilarWorks.ArtForm.inLabels(labels) { return form.rawValue }
        if labels.contains(where: { $0.hasPrefix("Decorative Art") }) { return "Decorative Art" }
        return labels.first == "Index of American Design" ? labels.first : nil
    }
    var medium: String? {
        switch self {
        case .nga(let w): return w.medium
        case .saam(let w): return w.medium
        }
    }
    var primaryMedium: String? {
        guard let word = medium?.prefix(while: { $0.isLetter }).lowercased(), !word.isEmpty else { return nil }
        return CollectionTerm.media[word] != nil || Self.otherMedia.contains(word) ? word : nil
    }
    private static let otherMedia: Set<String> = ["oil", "watercolor", "watercolour", "charcoal", "pencil", "graphite",
                                                   "ink", "woodcut", "etching", "engraving", "mezzotint", "drypoint", "lithograph"]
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
