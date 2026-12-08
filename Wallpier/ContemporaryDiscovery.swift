import Foundation

extension SimilarWorks {
    struct ContemporarySuggestion: Equatable {
        let reference: WallpaperReference
        let reason: String

        func framing(for displayPixelSize: CGSize) -> ContemporaryFraming? {
            ContemporaryFraming(width: reference.width, height: reference.height, display: displayPixelSize)
        }
    }

    /// Estimates for the supplied target display. No image is loaded or scaling setting changed.
    struct ContemporaryFraming: Equatable {
        let proportions: String
        let fitSummary: String
        let fillSummary: String
        let fill: CropProofingMetrics

        fileprivate init?(width: Int, height: Int, display: CGSize) {
            let image = CGSize(width: width, height: height)
            guard let fill = CropProofingMetrics.compute(fullImageSize: image, displayPixelSize: display, scaling: .fill)
            else { return nil }
            self.fill = fill
            let ratio = Double(width) / Double(height)
            proportions = "\(width) × \(height) · " + String(format: "%.2f:1", ratio)
            let across = fill.visibleWidthFraction < fill.visibleHeightFraction
            let visible = min(fill.visibleWidthFraction, fill.visibleHeightFraction)
            guard visible < 1 - 1e-12 else {
                fitSummary = "Fit shows the whole artwork"
                fillSummary = "Fill shows the whole artwork"
                return
            }
            fitSummary = across ? "Fit shows the whole artwork with space above and below"
                                : "Fit shows the whole artwork with space on the sides"
            let perEdge = 50 * (1 - Double(visible))
            let percent = perEdge < 0.05 ? "<0.1%" : String(format: "%.1f%%", perEdge)
            fillSummary = across ? "Centered Fill trims \(percent) from each side"
                                 : "Centered Fill trims \(percent) at the top and \(percent) at the bottom"
        }
    }

    static func supportsContemporary(_ reference: WallpaperReference) -> Bool {
        contemporaryRecord(for: reference) != nil
    }

    /// A single-work query and a collection query share the same bounded catalogue.
    /// A candidate must share at least one published fact with every selected work.
    static func contemporarySuggestions(for exemplars: [WallpaperReference],
                                        excluding: Set<String> = []) throws -> [ContemporarySuggestion] {
        try Task.checkCancellation()
        var seen = Set<String>()
        var common: Set<PublishedFact>?
        for exemplar in exemplars {
            try Task.checkCancellation()
            guard let record = contemporaryRecord(for: exemplar) else { return [] }
            guard seen.insert(exemplar.identityKey).inserted else { continue }
            common = common.map { $0.intersection(record.facts) } ?? record.facts
            if common?.isEmpty == true { return [] }
        }
        guard let common, !common.isEmpty else { return [] }
        let blocked = seen.union(excluding)
        var matches: [(order: Int, suggestion: ContemporarySuggestion, rank: (Int, Int, Int))] = []
        for (order, record) in contemporaryRecords.enumerated() {
            try Task.checkCancellation()
            guard !blocked.contains(record.reference.identityKey) else { continue }
            let shared = record.facts.intersection(common)
            guard !shared.isEmpty else { continue }
            let characters = shared.filter { $0.kind == .character }.sorted { $0.label < $1.label }
            let creators = shared.filter { $0.kind == .creator }.sorted { $0.label < $1.label }
            let categories = shared.filter { $0.kind == .category }.sorted { $0.label < $1.label }
            let reason = (characters + creators + categories).map { "\($0.kind.rawValue) · \($0.label)" }.joined(separator: "\n")
            matches.append((order, ContemporarySuggestion(reference: record.reference, reason: reason),
                            (characters.count, creators.count, categories.count)))
        }
        return matches.sorted { $0.rank == $1.rank ? $0.order < $1.order : $0.rank > $1.rank }
            .prefix(6).map(\.suggestion)
    }

    static func contemporaryCollectionSuggestions(for exemplars: [WallpaperReference],
                                                  excluding: Set<String> = []) throws -> [ContemporarySuggestion] {
        try Task.checkCancellation()
        guard Set(exemplars.map(\.identityKey)).count >= 2 else { return [] }
        return try contemporarySuggestions(for: exemplars, excluding: excluding)
    }

    private struct PublishedFact: Hashable {
        enum Kind: String { case creator = "Creator", category = "Category", character = "Character" }
        let kind: Kind
        let label: String
        var creatorID: String? = nil
    }
    private struct ContemporaryRecord {
        let reference: WallpaperReference
        let facts: Set<PublishedFact>
    }
    private static func contemporaryRecord(for exemplar: WallpaperReference) -> ContemporaryRecord? {
        guard exemplar.provider == .morevna, CatalogLibrary.canUse(exemplar) else { return nil }
        return contemporaryRecords.first { $0.reference.identityKey == exemplar.identityKey }
    }

    /// Each adapter must map its reviewed fields explicitly. Morevna's generic search tags
    /// are absent from this map. Its item pages label the categories and characters separately.
    private static let contemporaryRecords: [ContemporaryRecord] = {
        let factByTag: [String: PublishedFact] = [
            "background": PublishedFact(kind: .category, label: "Backgrounds"),
            "artworks": PublishedFact(kind: .category, label: "Artworks"),
            "Marya Morevna": PublishedFact(kind: .character, label: "Marya Morevna"),
            "Ivan Tsarevich": PublishedFact(kind: .character, label: "Ivan Tsarevich")
        ]
        return MorevnaCatalogAdapter.reviewed.compactMap { work in
            let reference = MorevnaCatalogAdapter.reference(for: work)
            guard work.isPinned, CatalogLibrary.canUse(reference) else { return nil }
            var facts = Set(work.tags.compactMap { factByTag[$0] })
            facts.insert(PublishedFact(kind: .creator, label: work.creator.name, creatorID: work.creator.id))
            return ContemporaryRecord(reference: reference, facts: facts)
        }
    }()
}
