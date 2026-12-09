import AppKit

/// A deliberately small, bounded catalogue discovery tool.
/// Technique and historical lenses read exact words in the museums’ medium, date, and
/// classification fields; the bounded visual lens compares coarse tone and framing only
/// across thumbnails already cached in memory, never downloading extra images.
enum SimilarWorks {
    /// Distinguishes the evidentiary basis of each discovery candidate.
    enum CandidateKind: Equatable, Hashable {
        case technique
        case historical
        case visual
        case publishedDetails

        var badgeTitle: String {
            switch self {
            case .technique: return "Technique"
            case .historical: return "Experimental · Historical"
            case .visual: return "Visual · Bounded"
            case .publishedDetails: return "Published Details"
            }
        }

        var accessibilitySummary: String {
            switch self {
            case .technique: return "Catalogue-wide technique match from published museum medium"
            case .historical: return "Experimental catalogue-wide historical match from published museum date"
            case .visual: return "Bounded visual match from current-session encountered thumbnails"
            case .publishedDetails: return "Related by published artwork details"
            }
        }
    }

    enum Lens: Int, CaseIterable, Equatable, Hashable {
        case sharedMedium
        case sameDecade
        case boundedVisual
        case publishedDetails

        var kind: CandidateKind {
            switch self {
            case .sharedMedium: return .technique
            case .sameDecade: return .historical
            case .boundedVisual: return .visual
            case .publishedDetails: return .publishedDetails
            }
        }

        var isExperimental: Bool { self == .sameDecade }

        var title: String {
            switch self {
            case .sharedMedium: return "Shared Medium"
            case .sameDecade: return "Same Decade"
            case .boundedVisual: return "Visual"
            case .publishedDetails: return "Published Details"
            }
        }

        var methodDescription: String {
            switch self {
            case .sharedMedium:
                return "Catalogue-wide metadata · Exact printmaking terms in NGA & SAAM medium records."
            case .sameDecade:
                return "Historical context · Experimental · Shared decades from NGA and Smithsonian catalogue records."
            case .publishedDetails:
                return "Published creators, characters and categories in reviewed contemporary artwork."
            case .boundedVisual:
                return "Current-session thumbnails only · Coarse tone & framing across up to \(SimilarWorks.maximumVisualCandidates) encountered thumbnails; no extra downloads."
            }
        }

        var loadingMessage: String {
            switch self {
            case .sharedMedium: return "Looking for matching printmaking techniques…"
            case .sameDecade: return "Looking for works from the same decade…"
            case .boundedVisual: return "Comparing current-session thumbnails…"
            case .publishedDetails: return "Looking for shared published details…"
            }
        }

        var emptyMessage: String {
            switch self {
            case .sharedMedium: return "No matching printmaking technique was found in the two museum catalogues."
            case .sameDecade: return "No matching decade was found in the two museum catalogues."
            case .publishedDetails: return "No matching details were found in the reviewed contemporary works."
            case .boundedVisual: return "No visual matches in this session’s encountered thumbnails yet. Browse works in NGA or SAAM first—this lens never downloads extra images."
            }
        }
    }

    /// Hard upper bound on how many explicitly available cached thumbnails are ever compared visually.
    static let maximumVisualCandidates = 24
    /// Maximum follow hops from the starting work (2 hops = 3 works total, preventing endless engagement).
    static let maximumFollowSteps = 2

    /// Comparison and display both use an already decoded thumbnail, without requesting media.
    static func cachedThumbnail(for reference: WallpaperReference, in thumbnails: RemoteThumbnailProvider) -> NSImage? {
        for large in [false, true] {
            if let url = reference.galleryThumbnailURL(large: large), let image = thumbnails.cachedImage(for: url) {
                return image
            }
        }
        return nil
    }

    struct VisualMatch: Equatable {
        let traits: [String]
        let inspectedCount: Int
    }

    /// Coarse, deterministic 8×8 sRGB signature computed solely from an already-available image.
    struct VisualSignature: Equatable {
        let averageLuminance: Double
        let luminanceContrast: Double
        let averageSaturation: Double
        let warmth: Double
        let aspectRatio: Double

        init?(image: NSImage, width: Int, height: Int) {
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            self.init(cgImage: cgImage, width: width, height: height)
        }

        init?(cgImage: CGImage, width: Int, height: Int) {
            let side = 8
            let bytesPerRow = side * 4
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return nil }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

            let pixels = data.assumingMemoryBound(to: UInt8.self)
            let count = side * side
            var luminances: [Double] = []
            luminances.reserveCapacity(count)
            var sumLum = 0.0
            var sumSat = 0.0
            var sumWarmth = 0.0

            for idx in 0..<count {
                let offset = idx * 4
                let a = Double(pixels[offset + 3]) / 255.0
                let r: Double
                let g: Double
                let b: Double
                if a > 0.001 {
                    r = min(1.0, (Double(pixels[offset]) / 255.0) / a)
                    g = min(1.0, (Double(pixels[offset + 1]) / 255.0) / a)
                    b = min(1.0, (Double(pixels[offset + 2]) / 255.0) / a)
                } else {
                    r = 0; g = 0; b = 0
                }
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                luminances.append(lum)
                sumLum += lum
                sumSat += max(r, max(g, b)) - min(r, min(g, b))
                sumWarmth += (r - b)
            }

            let meanLum = sumLum / Double(count)
            let variance = luminances.reduce(0.0) { $0 + ($1 - meanLum) * ($1 - meanLum) } / Double(count)
            let effectiveWidth = width > 0 ? Double(width) : Double(max(1, cgImage.width))
            let effectiveHeight = height > 0 ? Double(height) : Double(max(1, cgImage.height))

            self.averageLuminance = meanLum
            self.luminanceContrast = sqrt(variance)
            self.averageSaturation = sumSat / Double(count)
            self.warmth = sumWarmth / Double(count)
            self.aspectRatio = effectiveWidth / effectiveHeight
        }

        static func compare(seed: Self, candidate: Self, orientation: String) -> (distance: Double, traits: [String])? {
            let lumDiff = abs(seed.averageLuminance - candidate.averageLuminance)
            let contrastDiff = abs(seed.luminanceContrast - candidate.luminanceContrast)
            let satDiff = abs(seed.averageSaturation - candidate.averageSaturation)
            let warmthDiff = abs(seed.warmth - candidate.warmth)
            let aspectDiff = abs(log(max(0.1, seed.aspectRatio) / max(0.1, candidate.aspectRatio)))
            let distance = lumDiff * 1.4 + contrastDiff * 1.0 + satDiff * 0.9 + warmthDiff * 0.7 + min(aspectDiff, 1.0) * 0.5
            guard distance <= 0.75 else { return nil }

            var traits: [String] = []
            if lumDiff <= 0.14 { traits.append("Similar tonal key") }
            if satDiff <= 0.12 && seed.averageSaturation <= 0.12 && candidate.averageSaturation <= 0.12 {
                traits.append("Monochrome / muted")
            } else if warmthDiff <= 0.14 && abs(seed.warmth) > 0.06 {
                traits.append(seed.warmth > 0 ? "Warm palette" : "Cool palette")
            }
            if aspectDiff <= 0.22 {
                traits.append("\(orientation.prefix(1).uppercased() + orientation.dropFirst()) framing")
            }
            if traits.isEmpty { traits.append("Coarse tone & framing") }
            return (distance, traits)
        }
    }

    struct Decade: Hashable, Comparable {
        let startYear: Int

        var label: String { "\(startYear)s" }

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.startYear < rhs.startYear }

        /// Parses a single indexed decade token such as `"1930s"`.
        init?(label: String) {
            var year = 0
            var digits = 0
            var sawS = false
            for byte in label.utf8 {
                if sawS { return nil }
                if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
                    guard digits < 4 else { return nil }
                    year = year * 10 + Int(byte - UInt8(ascii: "0"))
                    digits += 1
                } else if digits == 4, byte == UInt8(ascii: "s") || byte == UInt8(ascii: "S") {
                    sawS = true
                } else {
                    return nil
                }
            }
            guard sawS, (1200...2090).contains(year), year.isMultiple(of: 10) else { return nil }
            self.startYear = year
        }

        init(startYear: Int) {
            self.startYear = startYear
        }

        /// Uses the museum’s indexed decade spans when present and tight (1–2 adjacent decades),
        /// falling back to the free-text date only when no indexed decades exist.
        static func inRecord(decades: [String], date: String?, lookingFor: [Self] = []) -> [Self] {
            if !decades.isEmpty {
                var parsed: [Self] = []
                parsed.reserveCapacity(min(decades.count, 3))
                for raw in decades {
                    guard let decade = Self(label: raw) else { continue }
                    if !parsed.contains(decade) { parsed.append(decade) }
                    if parsed.count > 2 { return [] }
                }
                guard !parsed.isEmpty else { return inDate(date, lookingFor: lookingFor) }
                parsed.sort()
                if parsed.count == 2, parsed[1].startYear - parsed[0].startYear != 10 { return [] }
                return lookingFor.isEmpty ? parsed : lookingFor.filter(parsed.contains)
            }
            return inDate(date, lookingFor: lookingFor)
        }

        /// Extracts 1–2 adjacent decades from a published museum date string, rejecting
        /// wide spans (> 15 years) and unbounded qualifiers such as `"before 1900"` or `"17th century"`.
        static func inDate(_ date: String?, lookingFor: [Self] = []) -> [Self] {
            guard let date, !date.isEmpty else { return [] }
            let utf8 = date.utf8
            var index = utf8.startIndex
            var minYear = Int.max
            var maxYear = Int.min
            var lastFourDigitYear: Int?
            var count = 0

            while index < utf8.endIndex {
                let byte = utf8[index]
                if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
                    let runStart = index
                    var value = 0
                    var length = 0
                    while index < utf8.endIndex {
                        let b = utf8[index]
                        guard b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") else { break }
                        if length < 5 { value = value * 10 + Int(b - UInt8(ascii: "0")) }
                        length += 1
                        index = utf8.index(after: index)
                    }
                    if length == 4, (1200...2099).contains(value) {
                        if index < utf8.endIndex,
                           (utf8[index] == UInt8(ascii: "s") || utf8[index] == UInt8(ascii: "S")),
                           !value.isMultiple(of: 10) {
                            continue
                        }
                        minYear = min(minYear, value)
                        maxYear = max(maxYear, value)
                        lastFourDigitYear = value
                        count += 1
                    } else if length == 2, let base = lastFourDigitYear,
                              isRangeSeparator(before: runStart, in: utf8) {
                        let century = (base / 100) * 100
                        let baseTwoDigit = base % 100
                        if value > baseTwoDigit {
                            let expanded = century + value
                            if (1200...2099).contains(expanded) {
                                maxYear = max(maxYear, expanded)
                                count += 1
                            }
                        } else if value < baseTwoDigit {
                            let expanded = century + 100 + value
                            if expanded - base <= 15, (1200...2099).contains(expanded) {
                                maxYear = max(maxYear, expanded)
                                count += 1
                            }
                        }
                    }
                } else {
                    index = utf8.index(after: index)
                }
            }

            guard count > 0, maxYear - minYear <= 15 else { return [] }
            let first = Self(startYear: (minYear / 10) * 10)
            let last = Self(startYear: (maxYear / 10) * 10)
            guard last.startYear - first.startYear <= 10 else { return [] }
            let resolved = first == last ? [first] : [first, last]
            if !lookingFor.isEmpty {
                let matched = lookingFor.filter(resolved.contains)
                guard !matched.isEmpty, !hasUnboundedQualifier(date) else { return [] }
                return matched
            }
            guard !hasUnboundedQualifier(date) else { return [] }
            return resolved
        }

        private static func isRangeSeparator(before index: String.UTF8View.Index, in utf8: String.UTF8View) -> Bool {
            guard index > utf8.startIndex else { return false }
            let prev = utf8.index(before: index)
            let b = utf8[prev]
            if b == UInt8(ascii: "-") || b == UInt8(ascii: "/") { return true }
            if (b == 0x93 || b == 0x94), prev > utf8.startIndex {
                let prev2 = utf8.index(before: prev)
                if utf8[prev2] == 0x80, prev2 > utf8.startIndex {
                    let prev3 = utf8.index(before: prev2)
                    return utf8[prev3] == 0xE2
                }
            }
            return false
        }

        private static func hasUnboundedQualifier(_ date: String) -> Bool {
            let words = date.lowercased().split { !$0.isLetter }
            let unbounded: Set<Substring> = ["before", "after", "prior", "earlier", "later", "century", "centuries"]
            return words.contains { unbounded.contains($0) }
        }
    }

    enum ArtForm: String, Hashable {
        case print = "Print"
        case painting = "Painting"
        case drawing = "Drawing"
        case photograph = "Photograph"
        case sculpture = "Sculpture"

        static func inLabels(_ labels: [String]) -> Self? {
            for raw in labels {
                let lowered = raw.lowercased()
                if lowered.contains("photograph") || lowered.contains("photoprint") { return .photograph }
                if lowered.contains("print") { return .print }
                if lowered.contains("painting") { return .painting }
                if lowered.contains("drawing") { return .drawing }
                if lowered.contains("sculpture") { return .sculpture }
            }
            return nil
        }
    }

    enum Technique: String, CaseIterable {
        case woodcut = "Woodcut"
        case woodEngraving = "Wood engraving"
        case linocut = "Linocut"
        case lithograph = "Lithograph"
        case etching = "Etching"
        case engraving = "Engraving"
        case drypoint = "Drypoint"
        case aquatint = "Aquatint"
        case screenprint = "Screenprint"
        case mezzotint = "Mezzotint"

        private var possibleRoots: [String] {
            switch self {
            case .woodcut, .woodEngraving: return ["wood"]
            case .linocut: return ["linocut"]
            case .lithograph: return ["lithogra"]
            case .etching: return ["etch"]
            case .engraving: return ["engrav"]
            case .drypoint: return ["drypoint"]
            case .aquatint: return ["aquatint"]
            case .screenprint: return ["screen", "serigraph"]
            case .mezzotint: return ["mezzotint"]
            }
        }

        static func inMedium(_ medium: String?, lookingFor: [Self] = allCases) -> [Self] {
            guard let medium else { return [] }
            let lowered = medium.lowercased()
            guard lookingFor.contains(where: { $0.possibleRoots.contains(where: lowered.contains) }) else { return [] }
            let words = lowered.split { !$0.isLetter }
            let tokens = Set(words)
            func has(_ terms: String...) -> Bool { terms.contains { tokens.contains(Substring($0)) } }
            func pair(_ first: String, _ second: String) -> Bool {
                zip(words, words.dropFirst()).contains { $0 == first && $1 == second }
            }
            let woodEngraving = pair("wood", "engraving") || pair("wood", "engravings")
            var result: Set<Self> = []
            if has("woodcut", "woodcuts") || pair("wood", "cut") { result.insert(.woodcut) }
            if woodEngraving { result.insert(.woodEngraving) }
            if has("linocut", "linocuts") { result.insert(.linocut) }
            if has("lithograph", "lithographs", "lithography") { result.insert(.lithograph) }
            if has("etching", "etchings", "etched") { result.insert(.etching) }
            if !woodEngraving && has("engraving", "engravings", "engraved") { result.insert(.engraving) }
            if has("drypoint") { result.insert(.drypoint) }
            if has("aquatint", "aquatints") { result.insert(.aquatint) }
            if has("screenprint", "screenprints", "serigraph", "serigraphs") || pair("screen", "print") { result.insert(.screenprint) }
            if has("mezzotint", "mezzotints") { result.insert(.mezzotint) }
            return lookingFor.filter(result.contains)
        }
    }

    struct Suggestion: Equatable {
        let reference: WallpaperReference
        let sharedTechniques: [Technique]
        let sharedDecades: [Decade]
        let sharedArtForm: ArtForm?
        let visualMatch: VisualMatch?
        let contemporary: ContemporarySuggestion?

        init(reference: WallpaperReference, sharedTechniques: [Technique],
             sharedDecades: [Decade] = [], sharedArtForm: ArtForm? = nil,
             visualMatch: VisualMatch? = nil, contemporary: ContemporarySuggestion? = nil) {
            self.reference = reference
            self.sharedTechniques = sharedTechniques
            self.sharedDecades = sharedDecades
            self.sharedArtForm = sharedArtForm
            self.visualMatch = visualMatch
            self.contemporary = contemporary
        }

        var candidateKind: CandidateKind {
            if contemporary != nil { return .publishedDetails }
            if !sharedTechniques.isEmpty { return .technique }
            if visualMatch != nil { return .visual }
            return .historical
        }

        var reason: String {
            if let contemporary { return contemporary.reason }
            if !sharedTechniques.isEmpty {
                return "Shared medium · " + sharedTechniques.map(\.rawValue).joined(separator: ", ")
            }
            if !sharedDecades.isEmpty {
                var parts = ["Same decade", sharedDecades.map(\.label).joined(separator: ", ")]
                if let sharedArtForm { parts.append(sharedArtForm.rawValue) }
                return parts.joined(separator: " · ")
            }
            if let visualMatch {
                return "Session thumbnails · " + visualMatch.traits.joined(separator: ", ")
            }
            return ""
        }
    }

    private struct SeedRecord {
        let medium: String?
        let makers: Set<String>
        let decades: [Decade]
        let artForm: ArtForm?
    }

    private struct Match {
        let suggestion: Suggestion
        let makers: Set<String>
        let workKey: String
        let visualDistance: Double
    }

    static func supports(_ reference: WallpaperReference) -> Bool {
        reference.provider == .nga || reference.provider == .saam
    }

    static func supportsExploration(_ reference: WallpaperReference) -> Bool {
        supports(reference) || supportsContemporary(reference)
    }

    static func initialLens(for reference: WallpaperReference) -> Lens {
        supportsContemporary(reference) ? .publishedDetails : .sharedMedium
    }

    private static func seedRecord(for seed: WallpaperReference) -> SeedRecord? {
        switch seed.provider {
        case .nga:
            guard let work = NGACatalogAdapter().corpus?.work(id: seed.wallpaperID) else { return nil }
            let labels = work.classification.map { [$0] } ?? []
            return SeedRecord(medium: work.medium,
                              makers: makerKeys(work.artists.map(\.name)),
                              decades: Decade.inDate(work.date),
                              artForm: ArtForm.inLabels(labels))
        case .saam:
            guard let id = Int(seed.wallpaperID),
                  let work = SAAMCatalogAdapter.bundledCatalogue?.records.first(where: { $0.artworkID == id }) else { return nil }
            return SeedRecord(medium: work.medium,
                              makers: makerKeys(work.makers),
                              decades: Decade.inRecord(decades: work.decades, date: work.date),
                              artForm: ArtForm.inLabels(work.types))
        default:
            return nil
        }
    }

    static func techniques(for seed: WallpaperReference) -> [Technique] {
        guard supports(seed), let record = seedRecord(for: seed) else { return [] }
        return Technique.inMedium(record.medium)
    }

    static func decades(for seed: WallpaperReference) -> [Decade] {
        guard supports(seed), let record = seedRecord(for: seed) else { return [] }
        return record.decades
    }

    /// Different collection first, then available for saving, match strength (most shared
    /// techniques, matching art form and shared decades, or bounded cached-thumbnail distance),
    /// landscape orientation and stable record identity. Distinct makers and works get at most
    /// one row each. The original catalogue reference carries all rights.
    static func suggestions(for seed: WallpaperReference) throws -> [Suggestion] {
        try suggestions(for: seed, lens: .sharedMedium)
    }

    static func suggestions(for seed: WallpaperReference, lens: Lens) throws -> [Suggestion] {
        try suggestions(for: seed, lens: lens, excluding: [], visualImage: nil)
    }

    static func suggestions(for seed: WallpaperReference, lens: Lens,
                            excluding: Set<String> = [],
                            visualImage: ((WallpaperReference) -> NSImage?)? = nil) throws -> [Suggestion] {
        if lens == .publishedDetails {
            return try contemporarySuggestions(for: [seed], excluding: excluding).map {
                Suggestion(reference: $0.reference, sharedTechniques: [], contemporary: $0)
            }
        }
        guard supports(seed) else { return [] }
        try Task.checkCancellation()
        guard let seedRecord = seedRecord(for: seed), !seedRecord.makers.isEmpty else { return [] }
        let seedMakers = seedRecord.makers
        let seedTechniques: [Technique]
        let seedDecades: [Decade]
        let seedVisual: VisualSignature?
        switch lens {
        case .publishedDetails: return []
        case .sharedMedium:
            seedTechniques = Technique.inMedium(seedRecord.medium)
            guard !seedTechniques.isEmpty else { return [] }
            seedDecades = []
            seedVisual = nil
        case .sameDecade:
            seedDecades = seedRecord.decades
            guard !seedDecades.isEmpty else { return [] }
            seedTechniques = []
            seedVisual = nil
        case .boundedVisual:
            guard let image = visualImage?(seed),
                  let signature = VisualSignature(image: image, width: seed.width, height: seed.height) else { return [] }
            seedTechniques = []
            seedDecades = []
            seedVisual = signature
        }
        let seedArtForm = seedRecord.artForm
        let seedPage = seed.sourcePageURL
        var matches: [Match] = []
        var visualInspected = 0

        func consider(medium: String?, decades: [String], date: String?, artFormLabels: @autoclosure () -> [String],
                      makers: @autoclosure () -> [String], reference: @autoclosure () -> WallpaperReference?) {
            let suggestion: Suggestion
            let names: Set<String>
            var visualDistance = 0.0
            switch lens {
            case .publishedDetails: return
            case .sharedMedium:
                let shared = Technique.inMedium(medium, lookingFor: seedTechniques)
                guard !shared.isEmpty else { return }
                names = makerKeys(makers())
                guard !names.isEmpty, names.isDisjoint(with: seedMakers), let ref = reference(),
                      ref.identityKey != seed.identityKey, !excluding.contains(ref.identityKey),
                      ref.sourcePageURL != seedPage else { return }
                suggestion = Suggestion(reference: ref, sharedTechniques: shared)
            case .sameDecade:
                let shared = Decade.inRecord(decades: decades, date: date, lookingFor: seedDecades)
                guard !shared.isEmpty else { return }
                names = makerKeys(makers())
                guard !names.isEmpty, names.isDisjoint(with: seedMakers), let ref = reference(),
                      ref.identityKey != seed.identityKey, !excluding.contains(ref.identityKey),
                      ref.sourcePageURL != seedPage else { return }
                let form = seedArtForm.flatMap { ArtForm.inLabels(artFormLabels()) == $0 ? $0 : nil }
                suggestion = Suggestion(reference: ref, sharedTechniques: [], sharedDecades: shared, sharedArtForm: form)
            case .boundedVisual:
                guard visualInspected < maximumVisualCandidates, let seedVisual, let visualImage,
                      let ref = reference(), !ref.isBrowseOnly, CatalogLibrary.canUse(ref),
                      ref.width > 0, ref.height > 0,
                      ref.identityKey != seed.identityKey, !excluding.contains(ref.identityKey),
                      ref.sourcePageURL != seedPage else { return }
                guard let candidateImage = visualImage(ref) else { return }
                names = makerKeys(makers())
                guard !names.isEmpty, names.isDisjoint(with: seedMakers) else { return }
                visualInspected += 1
                guard let candidateSig = VisualSignature(image: candidateImage, width: ref.width, height: ref.height),
                      let compared = VisualSignature.compare(seed: seedVisual, candidate: candidateSig, orientation: ref.orientation) else { return }
                visualDistance = compared.distance
                suggestion = Suggestion(reference: ref, sharedTechniques: [],
                                        visualMatch: VisualMatch(traits: compared.traits, inspectedCount: visualInspected))
            }
            let title = key(suggestion.reference.displayTitle)
            // The providers may hold different impressions of the same work.
            let workKey = title + "\u{0}" + names.sorted().joined(separator: "\u{0}")
            matches.append(Match(suggestion: suggestion, makers: names, workKey: workKey, visualDistance: visualDistance))
        }
        var result: [Suggestion] = []
        var pages: Set<URL> = [seedPage]
        var workKeys: Set<String> = []
        var makers = seedMakers
        // Every work from the other museum outranks same-museum works. Only scan
        // the seed’s museum when the other collection cannot fill the shortlist.
        let otherMuseum: RemoteProviderID = seed.provider == .nga ? .saam : .nga
        for provider in [otherMuseum, seed.provider] {
            try Task.checkCancellation()
            if provider == .nga, let nga = NGACatalogAdapter().corpus {
                for (index, work) in nga.works.enumerated() {
                    if index.isMultiple(of: 256) { try Task.checkCancellation() }
                    if lens == .boundedVisual, visualInspected >= maximumVisualCandidates { break }
                    consider(medium: work.medium, decades: [], date: work.date,
                             artFormLabels: work.classification.map { [$0] } ?? [],
                             makers: work.artists.map(\.name), reference: NGACatalogAdapter.reference(for: work))
                }
            }
            try Task.checkCancellation()
            if provider == .saam, let saam = SAAMCatalogAdapter.bundledCatalogue {
                for (index, work) in saam.records.enumerated() {
                    if index.isMultiple(of: 256) { try Task.checkCancellation() }
                    if lens == .boundedVisual, visualInspected >= maximumVisualCandidates { break }
                    consider(medium: work.medium, decades: work.decades, date: work.date,
                             artFormLabels: work.types,
                             makers: work.makers, reference: SAAMCatalogAdapter.reference(for: work))
                }
            }
            try Task.checkCancellation()
            matches.sort { first, second in
                let a = first.suggestion, b = second.suggestion
                if a.reference.isBrowseOnly != b.reference.isBrowseOnly { return !a.reference.isBrowseOnly }
                switch lens {
                case .publishedDetails: break
                case .sharedMedium:
                    if a.sharedTechniques.count != b.sharedTechniques.count { return a.sharedTechniques.count > b.sharedTechniques.count }
                case .sameDecade:
                    let aForm = a.sharedArtForm != nil, bForm = b.sharedArtForm != nil
                    if aForm != bForm { return aForm }
                    if a.sharedDecades.count != b.sharedDecades.count { return a.sharedDecades.count > b.sharedDecades.count }
                case .boundedVisual:
                    if abs(first.visualDistance - second.visualDistance) > 0.0001 {
                        return first.visualDistance < second.visualDistance
                    }
                }
                let aWide = a.reference.width > a.reference.height, bWide = b.reference.width > b.reference.height
                if aWide != bWide { return aWide }
                return a.reference.identityKey < b.reference.identityKey
            }
            for match in matches {
                let ref = match.suggestion.reference
                guard !pages.contains(ref.sourcePageURL), !workKeys.contains(match.workKey),
                      makers.isDisjoint(with: match.makers) else { continue }
                pages.insert(ref.sourcePageURL)
                workKeys.insert(match.workKey)
                makers.formUnion(match.makers)
                result.append(match.suggestion)
                if result.count == 6 { break }
            }
            if result.count == 6 { break }
            if lens == .boundedVisual, visualInspected >= maximumVisualCandidates { break }
            matches.removeAll(keepingCapacity: true)
        }
        return result
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// Smithsonian maker lines can append a biography. The match uses the name
    /// before that suffix, while the gallery keeps the complete published credit.
    static func makerKeys(_ names: [String]) -> Set<String> {
        Set(names.compactMap { name in
            let end = [", born ", ", died ", ", active ", ", ca. "].compactMap {
                name.range(of: $0, options: .caseInsensitive)?.lowerBound
            }.min() ?? name.endIndex
            let normalized = key(String(name[..<end]))
            let unidentified = ["unidentified", "unknown", "anonymous"].contains {
                normalized == $0 || normalized.hasPrefix($0 + " ")
            }
            return normalized.isEmpty || unidentified ? nil : normalized
        })
    }
}

enum SimilarWorkSaveResult: Equatable {
    case added, alreadyInCollection, unsaved, unavailable
}

@MainActor
final class SimilarWorksViewController: NSViewController {
    static let popoverSize = NSSize(width: 500, height: 460)
    struct TrailStop: Equatable {
        let seed: WallpaperReference
        var lens: SimilarWorks.Lens
        let arrivedVia: String?
        var scrollY: CGFloat = 0
        var lastFollowedIdentityKey: String? = nil
    }

    private struct CollectionChoice {
        let reference: WallpaperReference
        let collectionID: UUID
    }

    private struct CacheKey: Hashable {
        let seedIdentity: String
        let lens: SimilarWorks.Lens
        let excluded: Set<String>
    }

    private enum FocusTarget {
        case initial
        case followedStop
        case restoredStop
    }

    private let content = NSStackView()
    private let headerStack = NSStackView()
    private let header = NSTextField(labelWithString: "More Like This")
    private let trailBar = NSStackView()
    private let backButton = NSButton(title: "← Back", target: nil, action: nil)
    private let returnToStartButton = NSButton(title: "Return to Start", target: nil, action: nil)
    private let trailLabel = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let lensControl = NSSegmentedControl(labels: SimilarWorks.Lens.allCases.filter { $0 != .publishedDetails }.map(\.title),
                                                 trackingMode: .selectOne, target: nil, action: nil)
    private let methodBanner = NSView()
    private let method = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let divider = NSBox()
    private let scroll = NSScrollView()
    private let rows = NSStackView()
    private var trailBarWidthConstraint: NSLayoutConstraint?
    private var statusWidthConstraint: NSLayoutConstraint?

    private(set) var selectedLens: SimilarWorks.Lens = .sharedMedium
    private(set) var trail: [TrailStop] = []
    private var currentSeed: WallpaperReference? { trail.last?.seed }
    private var currentCollections: [WallpaperCollection] = []
    private var currentThumbnails: RemoteThumbnailProvider?
    private var cachedSuggestions: [CacheKey: [SimilarWorks.Suggestion]] = [:]
    private var addedToCollections: [UUID: Set<String>] = [:]
    private var renderedSuggestions: [SimilarWorks.Suggestion] = []
    private var rowFocusableControls: [NSView] = []
    private weak var pendingRestoredFocusControl: NSView?
    private weak var pendingFirstFollowControl: NSView?
    private weak var pendingFirstActionControl: NSView?
    private var followButtonCount = 0
    private var didReceiveInitialShow = false
    private var pendingScrollRestoration: CGFloat?
    private var pendingFocusTarget: FocusTarget?
    private var lensTask: Task<Void, Never>?

    var addToCollection: ((WallpaperReference, UUID) -> SimilarWorkSaveResult)?
    var openSource: ((WallpaperReference) -> Void)?
    /// Optional override for local probes/tests to supply explicitly available thumbnail images without networking.
    var visualImageProvider: ((WallpaperReference) -> NSImage?)?

    var currentDepth: Int { max(0, trail.count - 1) }
    var canFollowFurther: Bool { currentDepth < SimilarWorks.maximumFollowSteps }
    var canGoBack: Bool { trail.count > 1 || returnToCollection != nil }
    private var returnToCollection: (() -> Void)?
    var framingDisplayPixelSize: CGSize?
    var creatorForReference: ((WallpaperReference) -> CatalogCreator?)?
    var openCreator: ((WallpaperReference, CatalogCreator) -> Void)?
    private var priorTrailIdentities: Set<String> { Set(trail.dropLast().map(\.seed.identityKey)) }
    private var allTrailIdentities: Set<String> { Set(trail.map(\.seed.identityKey)) }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: Self.popoverSize))
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("More Like This")
        header.font = Theme.serif(16, weight: .semibold)
        header.textColor = Theme.inkPrimary
        header.setAccessibilityLabel("More Like This")

        subtitle.font = .systemFont(ofSize: 12, weight: .medium)
        subtitle.textColor = Theme.inkSecondary
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.allowsExpansionToolTips = true
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerStack.setViews([header, subtitle], in: .leading)
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 2

        backButton.bezelStyle = .inline
        backButton.controlSize = .small
        backButton.font = .systemFont(ofSize: 11, weight: .medium)
        backButton.keyEquivalent = "["
        backButton.keyEquivalentModifierMask = .command
        backButton.target = self
        backButton.action = #selector(goBackClicked(_:))
        backButton.setAccessibilityRole(.button)
        backButton.setAccessibilityTitle("Back to previous work")
        backButton.setAccessibilityLabel("Back to previous work")
        backButton.setContentHuggingPriority(.required, for: .horizontal)
        backButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        returnToStartButton.bezelStyle = .inline
        returnToStartButton.controlSize = .small
        returnToStartButton.font = .systemFont(ofSize: 11, weight: .medium)
        returnToStartButton.target = self
        returnToStartButton.action = #selector(returnToStartClicked(_:))
        returnToStartButton.setAccessibilityRole(.button)
        returnToStartButton.setAccessibilityTitle("Return to starting work")
        returnToStartButton.setAccessibilityLabel("Return to starting work")
        returnToStartButton.setContentHuggingPriority(.required, for: .horizontal)
        returnToStartButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        trailLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        trailLabel.textColor = Theme.inkSecondary
        trailLabel.lineBreakMode = .byTruncatingTail
        trailLabel.allowsExpansionToolTips = true
        trailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        trailBar.setViews([backButton, returnToStartButton, trailLabel], in: .leading)
        trailBar.orientation = .horizontal
        trailBar.alignment = .centerY
        trailBar.spacing = 6
        trailBar.detachesHiddenViews = true
        trailBar.isHidden = true
        trailBar.setAccessibilityRole(.group)

        lensControl.controlSize = .small
        lensControl.segmentDistribution = .fillEqually
        lensControl.selectedSegment = selectedLens == .publishedDetails ? -1 : selectedLens.rawValue
        lensControl.target = self
        lensControl.action = #selector(changeLens(_:))
        lensControl.setAccessibilityLabel("Discovery lens")
        lensControl.setToolTip("Catalogue-wide technique metadata: works sharing a printmaking medium across NGA & SAAM",
                               forSegment: SimilarWorks.Lens.sharedMedium.rawValue)
        lensControl.setToolTip("Catalogue-wide historical metadata (Experimental): works by other artists from the same published decade",
                               forSegment: SimilarWorks.Lens.sameDecade.rawValue)
        lensControl.setToolTip("Current-session thumbnails only: compares coarse tone and framing across up to \(SimilarWorks.maximumVisualCandidates) encountered thumbnails (no extra downloads)",
                               forSegment: SimilarWorks.Lens.boundedVisual.rawValue)

        method.font = .systemFont(ofSize: 11)
        method.textColor = Theme.inkSecondary
        method.translatesAutoresizingMaskIntoConstraints = false
        method.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        methodBanner.wantsLayer = true
        methodBanner.layer?.cornerRadius = 5
        methodBanner.layer?.borderWidth = 1
        methodBanner.addSubview(method)

        status.font = .systemFont(ofSize: 11)
        status.textColor = Theme.inkSecondary

        divider.boxType = .separator

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 6
        let document = SimilarWorksDocumentView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = document

        for arranged in [headerStack, trailBar, lensControl, methodBanner, status, divider, scroll] {
            content.addArrangedSubview(arranged)
        }
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 6
        content.detachesHiddenViews = true
        content.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        view.addSubview(content)
        trailBarWidthConstraint = trailBar.widthAnchor.constraint(equalTo: content.widthAnchor)
        statusWidthConstraint = status.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(lessThanOrEqualToConstant: Self.popoverSize.width),
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            headerStack.widthAnchor.constraint(equalTo: content.widthAnchor),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: headerStack.widthAnchor),
            lensControl.widthAnchor.constraint(equalTo: content.widthAnchor),
            methodBanner.widthAnchor.constraint(equalTo: content.widthAnchor),
            method.topAnchor.constraint(equalTo: methodBanner.topAnchor, constant: 5),
            method.bottomAnchor.constraint(equalTo: methodBanner.bottomAnchor, constant: -5),
            method.leadingAnchor.constraint(equalTo: methodBanner.leadingAnchor, constant: 8),
            method.trailingAnchor.constraint(equalTo: methodBanner.trailingAnchor, constant: -8),
            divider.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -6)
        ])
        setTrailBarHidden(true)
        updateMethodLabel(for: selectedLens)
        updateStatus("")
        rebuildKeyViewLoop()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        rebuildKeyViewLoop()
        if let window = view.window {
            if window.initialFirstResponder == nil, !lensControl.isHidden {
                window.initialFirstResponder = lensControl
            }
            if let target = pendingFocusTarget, !lensControl.isHidden || canGoBack || !rowFocusableControls.isEmpty {
                applyFocus(for: target)
                pendingFocusTarget = nil
            } else if !isFirstResponderInsideView(in: window) {
                applyFocus(for: .initial)
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        lensTask?.cancel()
        lensTask = nil
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.isEmpty, (event.keyCode == 36 || event.keyCode == 76),
           let button = view.window?.firstResponder as? NSButton,
           button.isDescendant(of: view), button.isEnabled, !button.isHidden {
            button.performClick(nil)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if canGoBack {
            goBack()
        } else {
            nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
        }
    }

    func begin(for seed: WallpaperReference, returnToCollection: (() -> Void)? = nil) {
        _ = view
        self.returnToCollection = returnToCollection
        lensTask?.cancel()
        lensTask = nil
        selectedLens = SimilarWorks.initialLens(for: seed)
        lensControl.isHidden = selectedLens == .publishedDetails
        trail = [TrailStop(seed: seed, lens: selectedLens, arrivedVia: nil)]
        currentCollections = []
        currentThumbnails = nil
        cachedSuggestions = [:]
        addedToCollections = [:]
        renderedSuggestions = []
        followButtonCount = 0
        didReceiveInitialShow = false
        pendingScrollRestoration = nil
        pendingFocusTarget = .initial
        updateHeaderForCurrentStop()
        updateMethodLabel(for: selectedLens)
        lensControl.selectedSegment = selectedLens == .publishedDetails ? -1 : selectedLens.rawValue
        clearRows()
        updateStatus(selectedLens.loadingMessage)
    }

    func show(_ suggestions: [SimilarWorks.Suggestion], collections: [WallpaperCollection], thumbnails: RemoteThumbnailProvider) {
        currentCollections = collections
        currentThumbnails = thumbnails
        didReceiveInitialShow = true
        if let rootSeed = trail.first?.seed {
            let rootKey = CacheKey(seedIdentity: rootSeed.identityKey, lens: SimilarWorks.initialLens(for: rootSeed), excluded: [])
            cachedSuggestions[rootKey] = suggestions
        }

        guard let seed = currentSeed else { return }
        updateDecadeToolTip(for: seed)

        let key = CacheKey(seedIdentity: seed.identityKey, lens: selectedLens, excluded: priorTrailIdentities)
        if let cached = cachedSuggestions[key] {
            render(cached, for: selectedLens)
        } else if lensTask == nil {
            loadSuggestions(for: selectedLens)
        }
    }

    func selectLens(_ lens: SimilarWorks.Lens) {
        _ = view
        selectedLens = lens
        if !trail.isEmpty {
            trail[trail.count - 1].lens = lens
            trail[trail.count - 1].scrollY = 0
            trail[trail.count - 1].lastFollowedIdentityKey = nil
        }
        pendingScrollRestoration = nil
        pendingFocusTarget = nil
        let shouldKeepLensFocus = isFirstResponderInsideRows()
        updateMethodLabel(for: lens)
        lensControl.selectedSegment = lens.rawValue
        lensTask?.cancel()
        lensTask = nil
        clearRows()
        if shouldKeepLensFocus {
            view.window?.makeFirstResponder(lensControl)
        }
        if didReceiveInitialShow, let seed = currentSeed {
            let key = CacheKey(seedIdentity: seed.identityKey, lens: lens, excluded: priorTrailIdentities)
            if let cached = cachedSuggestions[key], !(lens == .boundedVisual && cached.isEmpty) {
                render(cached, for: lens)
                return
            }
        }
        loadSuggestions(for: lens)
    }

    /// Follows a suggested artwork one step deeper along a strictly bounded short path.
    func follow(_ suggestion: SimilarWorks.Suggestion) {
        _ = view
        let nextSeed = suggestion.reference
        guard canFollowFurther, SimilarWorks.supportsExploration(nextSeed),
              !allTrailIdentities.contains(nextSeed.identityKey) else { return }
        lensTask?.cancel()
        lensTask = nil
        if !trail.isEmpty {
            trail[trail.count - 1].lens = selectedLens
            trail[trail.count - 1].scrollY = currentScrollY()
            trail[trail.count - 1].lastFollowedIdentityKey = nextSeed.identityKey
        }
        let nextLens = selectedLens
        trail.append(TrailStop(seed: nextSeed, lens: nextLens,
                               arrivedVia: suggestion.reason.isEmpty ? nil : suggestion.reason))
        pendingScrollRestoration = 0
        pendingFocusTarget = .followedStop
        updateHeaderForCurrentStop()
        updateDecadeToolTip(for: nextSeed)
        updateMethodLabel(for: selectedLens)
        lensControl.selectedSegment = selectedLens == .publishedDetails ? -1 : selectedLens.rawValue
        clearRows()
        if let window = view.window {
            window.makeFirstResponder(canGoBack ? backButton : (lensControl.isHidden ? nil : lensControl))
        }
        let key = CacheKey(seedIdentity: nextSeed.identityKey, lens: selectedLens, excluded: priorTrailIdentities)
        if didReceiveInitialShow, let cached = cachedSuggestions[key], !(selectedLens == .boundedVisual && cached.isEmpty) {
            render(cached, for: selectedLens)
        } else {
            loadSuggestions(for: selectedLens)
        }
        let limitSuffix = canFollowFurther ? "" : " Trail limit reached."
        let announcement = "Following \(nextSeed.displayTitle), step \(currentDepth) of \(SimilarWorks.maximumFollowSteps).\(limitSuffix)"
        NSAccessibility.post(element: subtitle, notification: .announcementRequested, userInfo: [.announcement: announcement])
    }

    /// Returns one step back along the discovery path, restoring the previous work and lens.
    func goBack() {
        _ = view
        lensTask?.cancel()
        lensTask = nil
        guard trail.count > 1 else { returnToCollection?(); return }
        trail.removeLast()
        restoreCurrentTrailStop(announcementPrefix: "Returned to")
    }

    /// Returns directly to the starting artwork of the discovery session.
    func returnToStart() {
        _ = view
        guard trail.count > 1, let first = trail.first else { return }
        lensTask?.cancel()
        lensTask = nil
        trail = [first]
        restoreCurrentTrailStop(announcementPrefix: "Returned to starting work")
    }

    private func restoreCurrentTrailStop(announcementPrefix: String) {
        guard let stop = trail.last else { return }
        selectedLens = stop.lens
        pendingScrollRestoration = stop.scrollY
        pendingFocusTarget = .restoredStop
        updateHeaderForCurrentStop()
        updateDecadeToolTip(for: stop.seed)
        updateMethodLabel(for: selectedLens)
        lensControl.selectedSegment = selectedLens == .publishedDetails ? -1 : selectedLens.rawValue
        clearRows()
        if let window = view.window {
            window.makeFirstResponder(canGoBack ? backButton : (lensControl.isHidden ? nil : lensControl))
        }
        let key = CacheKey(seedIdentity: stop.seed.identityKey, lens: selectedLens, excluded: priorTrailIdentities)
        if didReceiveInitialShow, let cached = cachedSuggestions[key], !(selectedLens == .boundedVisual && cached.isEmpty) {
            render(cached, for: selectedLens)
        } else {
            loadSuggestions(for: selectedLens)
        }
        let announcement = "\(announcementPrefix) \(stop.seed.displayTitle), \(selectedLens.title) lens."
        NSAccessibility.post(element: subtitle, notification: .announcementRequested, userInfo: [.announcement: announcement])
    }

    @objc private func changeLens(_ sender: NSSegmentedControl) {
        guard let lens = SimilarWorks.Lens(rawValue: sender.selectedSegment), lens != selectedLens else { return }
        selectLens(lens)
    }

    @objc private func goBackClicked(_ sender: Any?) { goBack() }

    @objc private func returnToStartClicked(_ sender: Any?) { returnToStart() }

    @objc private func followButtonClicked(_ sender: SimilarWorkFollowButton) {
        if let suggestion = sender.representedSuggestion { follow(suggestion) }
    }

    private func updateMethodLabel(for lens: SimilarWorks.Lens) {
        method.stringValue = lens.methodDescription
        switch lens {
        case .sharedMedium, .publishedDetails:
            method.textColor = Theme.inkSecondary
        case .sameDecade:
            method.textColor = Theme.accentText
        case .boundedVisual:
            method.textColor = Theme.inkSecondary
        }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            switch lens {
            case .sharedMedium, .publishedDetails:
                methodBanner.layer?.backgroundColor = Theme.inkPrimary.withAlphaComponent(0.035).cgColor
                methodBanner.layer?.borderColor = Theme.hairlineColor.cgColor
            case .sameDecade:
                methodBanner.layer?.backgroundColor = Theme.accentText.withAlphaComponent(0.07).cgColor
                methodBanner.layer?.borderColor = Theme.accentText.withAlphaComponent(0.28).cgColor
            case .boundedVisual:
                methodBanner.layer?.backgroundColor = Theme.inkSecondary.withAlphaComponent(0.07).cgColor
                methodBanner.layer?.borderColor = Theme.inkSecondary.withAlphaComponent(0.28).cgColor
            }
        }
    }

    private func updateDecadeToolTip(for seed: WallpaperReference) {
        guard selectedLens != .publishedDetails else { return }
        let seedDecades = SimilarWorks.decades(for: seed)
        let decadeTip = seedDecades.isEmpty
            ? "Catalogue-wide historical metadata (Experimental): works by other artists from the same published decade"
            : "Catalogue-wide historical metadata (Experimental): works from the \(seedDecades.map(\.label).joined(separator: " / ")) by other artists"
        lensControl.setToolTip(decadeTip, forSegment: SimilarWorks.Lens.sameDecade.rawValue)
    }

    private func setTrailBarHidden(_ hidden: Bool) {
        if hidden {
            trailBarWidthConstraint?.isActive = false
            trailBar.isHidden = true
        } else {
            trailBar.isHidden = false
            trailBarWidthConstraint?.isActive = true
        }
    }

    private func updateHeaderForCurrentStop() {
        guard let stop = trail.last else {
            subtitle.stringValue = ""
            subtitle.toolTip = nil
            subtitle.setAccessibilityLabel("")
            backButton.isEnabled = false
            returnToStartButton.isEnabled = false
            setTrailBarHidden(true)
            rebuildKeyViewLoop()
            return
        }
        subtitle.stringValue = stop.seed.displayTitle
        subtitle.toolTip = stop.seed.displayTitle
        subtitle.setAccessibilityLabel("Current work: \(stop.seed.displayTitle)")
        backButton.isEnabled = canGoBack
        returnToStartButton.isEnabled = trail.count > 2
        if trail.count <= 1 {
            setTrailBarHidden(returnToCollection == nil)
            if returnToCollection != nil {
                trailLabel.stringValue = "From collection suggestions"
                trailLabel.toolTip = nil
                trailLabel.setAccessibilityLabel(trailLabel.stringValue)
                backButton.toolTip = "Return to collection suggestions (⌘[ or Esc)"
                backButton.setAccessibilityLabel("Back to collection suggestions")
                backButton.setAccessibilityTitle("Back to collection suggestions")
                backButton.setAccessibilityHelp(backButton.toolTip)
                returnToStartButton.isHidden = true
            }
            rebuildKeyViewLoop()
            return
        }
        setTrailBarHidden(false)
        returnToStartButton.isHidden = trail.count <= 2
        let originTitle = trail[0].seed.displayTitle
        let limitNote = canFollowFurther ? "" : " (limit)"
        trailLabel.stringValue = "Step \(currentDepth) of \(SimilarWorks.maximumFollowSteps)\(limitNote) · from “\(originTitle)”"
        let fullPath = trail.map(\.seed.displayTitle).joined(separator: " → ")
        let trailTip = stop.arrivedVia.map { "\(fullPath)\nVia \($0)" } ?? fullPath
        trailLabel.toolTip = trailTip
        let viaSpeech = stop.arrivedVia.map { ", arrived via \($0)" } ?? ""
        let limitSpeech = canFollowFurther ? "" : ", limit reached"
        trailLabel.setAccessibilityLabel("Trail step \(currentDepth) of \(SimilarWorks.maximumFollowSteps)\(limitSpeech), from \(originTitle)\(viaSpeech)")
        if trail.count >= 2 {
            let previousTitle = trail[trail.count - 2].seed.displayTitle
            let backName = "Back to \(previousTitle)"
            backButton.toolTip = "Return to “\(previousTitle)” (⌘[ or Esc)"
            backButton.setAccessibilityTitle(backName)
            backButton.setAccessibilityLabel(backName)
            backButton.setAccessibilityHelp("Return to previous work “\(previousTitle)”")
        }
        let startName = "Return to starting work, \(originTitle)"
        returnToStartButton.toolTip = "Return to starting work “\(originTitle)”"
        returnToStartButton.setAccessibilityTitle(startName)
        returnToStartButton.setAccessibilityLabel(startName)
        returnToStartButton.setAccessibilityHelp("Return directly to starting work “\(originTitle)”")
        rebuildKeyViewLoop()
    }

    private func currentScrollY() -> CGFloat {
        max(0, scroll.contentView.bounds.origin.y)
    }

    private func loadSuggestions(for lens: SimilarWorks.Lens) {
        guard let seed = currentSeed else {
            updateStatus(lens.emptyMessage)
            return
        }
        updateStatus(lens.loadingMessage)
        let excluded = priorTrailIdentities
        let thumbnails = currentThumbnails
        let customVisual = visualImageProvider
        let imageLookup: ((WallpaperReference) -> NSImage?)? = lens == .boundedVisual ? { ref in
            if let custom = customVisual?(ref) { return custom }
            guard let thumbnails else { return nil }
            return SimilarWorks.cachedThumbnail(for: ref, in: thumbnails)
        } : nil

        let scan = Task.detached(priority: .userInitiated) {
            try SimilarWorks.suggestions(for: seed, lens: lens, excluding: excluded, visualImage: imageLookup)
        }
        lensTask = Task { [weak self] in
            let resolved = await withTaskCancellationHandler {
                (try? await scan.value) ?? []
            } onCancel: {
                scan.cancel()
            }
            guard let self, !Task.isCancelled,
                  currentSeed?.identityKey == seed.identityKey,
                  selectedLens == lens,
                  priorTrailIdentities == excluded else { return }
            lensTask = nil
            if !(lens == .boundedVisual && resolved.isEmpty) {
                cachedSuggestions[CacheKey(seedIdentity: seed.identityKey, lens: lens, excluded: excluded)] = resolved
            }
            if didReceiveInitialShow {
                render(resolved, for: lens)
            }
        }
    }

    private func clearRows() {
        renderedSuggestions = []
        rowFocusableControls = []
        pendingRestoredFocusControl = nil
        pendingFirstFollowControl = nil
        pendingFirstActionControl = nil
        followButtonCount = 0
        for row in rows.arrangedSubviews { rows.removeArrangedSubview(row); row.removeFromSuperview() }
        rebuildKeyViewLoop()
    }

    private func render(_ suggestions: [SimilarWorks.Suggestion], for lens: SimilarWorks.Lens) {
        clearRows()
        renderedSuggestions = suggestions
        let desiredScrollY = pendingScrollRestoration ?? 0
        pendingScrollRestoration = nil
        if suggestions.isEmpty {
            let emptyText = canFollowFurther
                ? lens.emptyMessage
                : "\(lens.emptyMessage) End of \(SimilarWorks.maximumFollowSteps)-step trail."
            updateStatus(emptyText)
        } else if !canFollowFurther {
            let saveNote = currentCollections.isEmpty ? " Create a collection in the sidebar to save a work." : ""
            updateStatus("End of \(SimilarWorks.maximumFollowSteps)-step trail. Use Back or Return to Start, or open a source.\(saveNote)")
        } else {
            updateStatus(currentCollections.isEmpty ? "Create a collection in the sidebar to save a suggestion." : "")
        }
        guard let thumbnails = currentThumbnails else {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            if let target = pendingFocusTarget, view.window != nil {
                applyFocus(for: target)
                pendingFocusTarget = nil
            }
            return
        }
        let visited = allTrailIdentities
        let highlightedIdentity = trail.last?.lastFollowedIdentityKey
        var restoredFocusControl: NSView?
        var firstFollowControl: NSView?
        var firstActionControl: NSView?
        for suggestion in suggestions {
            let ref = suggestion.reference
            let isRestoredSelection = ref.identityKey == highlightedIdentity
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            image.setAccessibilityElement(false)
            image.wantsLayer = true
            image.layer?.cornerRadius = 3
            image.layer?.borderWidth = 1
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                image.layer?.borderColor = Theme.hairlineColor.cgColor
            }
            image.widthAnchor.constraint(equalToConstant: 80).isActive = true
            image.heightAnchor.constraint(equalToConstant: 58).isActive = true
            if suggestion.candidateKind == .visual {
                image.image = visualImageProvider?(ref) ?? SimilarWorks.cachedThumbnail(for: ref, in: thumbnails)
            } else if let url = ref.galleryThumbnailURL(large: false) {
                thumbnails.requestThumbnail(for: url, maximumPixelSize: 200) { [weak image] thumbnail in image?.image = thumbnail }
            }
            let title = NSTextField(wrappingLabelWithString: ref.displayTitle)
            title.font = .systemFont(ofSize: 12.5, weight: .semibold)
            title.textColor = Theme.inkPrimary
            title.maximumNumberOfLines = 2
            title.lineBreakMode = .byTruncatingTail
            title.allowsExpansionToolTips = true
            title.toolTip = ref.displayTitle
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let attribution = [ref.displayCreator, ref.catalog?.credit, ref.sourceDisplayName]
                .compactMap { $0 }.map { DisplayText.clean($0) }.filter { !$0.isEmpty }
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let creditText = attribution.joined(separator: " · ")
            let credit = NSTextField(labelWithString: creditText)
            credit.textColor = Theme.inkSecondary
            credit.font = .systemFont(ofSize: 10.5)
            credit.lineBreakMode = .byTruncatingTail
            credit.allowsExpansionToolTips = true
            credit.toolTip = creditText
            credit.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let evidenceRow = makeEvidenceRow(for: suggestion)

            let actions = NSStackView()
            actions.orientation = .horizontal
            actions.alignment = .centerY
            actions.spacing = 5

            var rowFollowButton: NSButton?
            if canFollowFurther, SimilarWorks.supportsExploration(ref), !visited.contains(ref.identityKey) {
                let followButton = SimilarWorkFollowButton(title: "Follow", target: self, action: #selector(followButtonClicked(_:)))
                followButton.setAccessibilityRole(.button)
                followButton.bezelStyle = .inline
                followButton.controlSize = .small
                followButton.font = .systemFont(ofSize: 11, weight: .medium)
                followButton.representedSuggestion = suggestion
                let followHelp = "Explore related works from “\(ref.displayTitle)” (step \(currentDepth + 1) of \(SimilarWorks.maximumFollowSteps))"
                followButton.toolTip = followHelp
                let followName = isRestoredSelection
                    ? "Follow \(ref.displayTitle), previously followed"
                    : "Follow \(ref.displayTitle)"
                followButton.setAccessibilityTitle(followName)
                followButton.setAccessibilityLabel(followName)
                followButton.setAccessibilityHelp(followHelp)
                actions.addArrangedSubview(followButton)
                rowFocusableControls.append(followButton)
                followButtonCount += 1
                rowFollowButton = followButton
                if firstFollowControl == nil { firstFollowControl = followButton }
                if firstActionControl == nil { firstActionControl = followButton }
            }

            if let creator = creatorForReference?(ref), openCreator != nil {
                let creatorButton = SimilarWorkSourceButton(title: "More by Artist", target: self, action: #selector(openCreatorClicked(_:)))
                creatorButton.setAccessibilityRole(.button)
                creatorButton.bezelStyle = .inline
                creatorButton.controlSize = .small
                creatorButton.font = .systemFont(ofSize: 11, weight: .medium)
                creatorButton.representedSimilarWork = ref
                creatorButton.toolTip = "Show works by \(creator.name) at \(ref.sourceDisplayName)"
                creatorButton.setAccessibilityLabel("More by \(creator.name)")
                creatorButton.setAccessibilityHelp(creatorButton.toolTip)
                actions.addArrangedSubview(creatorButton)
                rowFocusableControls.append(creatorButton)
            }

            let source = SimilarWorkSourceButton(title: "Open Source", target: self, action: #selector(open(_:)))
            source.setAccessibilityRole(.link)
            source.bezelStyle = .inline
            source.controlSize = .small
            source.font = .systemFont(ofSize: 11, weight: .medium)
            source.representedSimilarWork = ref
            let sourceName = "Open \(ref.displayTitle) on \(ref.sourceDisplayName)"
            source.toolTip = "Open “\(ref.displayTitle)” on \(ref.sourceDisplayName)"
            source.setAccessibilityTitle(sourceName)
            source.setAccessibilityLabel(sourceName)
            source.setAccessibilityHelp("Open “\(ref.displayTitle)” on \(ref.sourceDisplayName) in your browser")
            actions.addArrangedSubview(source)
            rowFocusableControls.append(source)
            if firstActionControl == nil { firstActionControl = source }

            if isRestoredSelection {
                restoredFocusControl = rowFollowButton ?? source
            }

            if ref.isBrowseOnly || !CatalogLibrary.canUse(ref) {
                let browse = NSTextField(labelWithString: "Browse only")
                browse.font = .systemFont(ofSize: 10.5)
                browse.textColor = Theme.inkSecondary
                actions.addArrangedSubview(browse)
            } else if !currentCollections.isEmpty {
                let add = SimilarWorkAddPopUpButton(frame: .zero, pullsDown: true)
                add.setAccessibilityRole(.popUpButton)
                add.controlSize = .small
                add.font = .systemFont(ofSize: 11, weight: .medium)
                add.addItem(withTitle: "Add to Collection")
                let addName = "Add \(ref.displayTitle) to Collection"
                add.toolTip = "Add “\(ref.displayTitle)” to a collection"
                add.setAccessibilityTitle(addName)
                add.setAccessibilityLabel(addName)
                add.setAccessibilityHelp("Choose a collection to save “\(ref.displayTitle)”")
                add.menu?.autoenablesItems = false
                for collection in currentCollections {
                    let item = NSMenuItem(title: collection.name, action: #selector(SimilarWorksViewController.add(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = CollectionChoice(reference: ref, collectionID: collection.id)
                    let present = collection.wallpapers.contains { $0.identityKey == ref.identityKey }
                        || (addedToCollections[collection.id]?.contains(ref.identityKey) == true)
                    item.state = present ? .on : .off
                    item.isEnabled = !present
                    add.menu?.addItem(item)
                }
                actions.addArrangedSubview(add)
                rowFocusableControls.append(add)
            }
            var details: [NSView] = [title, credit, evidenceRow]
            if let size = framingDisplayPixelSize, let framing = suggestion.contemporary?.framing(for: size) {
                let cue = NSTextField(wrappingLabelWithString: "Display framing · \(framing.fitSummary) · \(framing.fillSummary)")
                cue.font = .systemFont(ofSize: 10.5)
                cue.textColor = Theme.inkSecondary
                details.append(cue)
            }
            let text = NSStackView(views: details + [actions])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 2
            let row = NSStackView(views: [image, text])
            row.alignment = .top
            row.spacing = 10
            row.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
            if isRestoredSelection {
                row.wantsLayer = true
                row.layer?.cornerRadius = 6
                row.layer?.borderWidth = 1
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    row.layer?.backgroundColor = Theme.accentText.withAlphaComponent(0.07).cgColor
                    row.layer?.borderColor = Theme.accentText.withAlphaComponent(0.32).cgColor
                }
            }
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            for subview in details {
                subview.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true
            }
        }
        pendingRestoredFocusControl = restoredFocusControl
        pendingFirstFollowControl = firstFollowControl
        pendingFirstActionControl = firstActionControl
        rebuildKeyViewLoop()
        applyScrollPosition(desiredScrollY)
        if let target = pendingFocusTarget, view.window != nil {
            applyFocus(for: target)
            pendingFocusTarget = nil
        }
    }

    private func rebuildKeyViewLoop() {
        backButton.nextKeyView = nil
        returnToStartButton.nextKeyView = nil
        var controls: [NSView] = []
        if !trailBar.isHidden {
            if backButton.isEnabled, !backButton.isHidden { controls.append(backButton) }
            if returnToStartButton.isEnabled, !returnToStartButton.isHidden { controls.append(returnToStartButton) }
        }
        if !lensControl.isHidden { controls.append(lensControl) }
        controls.append(contentsOf: rowFocusableControls.filter { !$0.isHidden })
        guard !controls.isEmpty else { return }
        for index in controls.indices {
            controls[index].nextKeyView = controls[(index + 1) % controls.count]
        }
    }

    private func applyFocus(for target: FocusTarget) {
        guard let window = view.window else { return }
        let fallback: NSView? = canGoBack ? backButton : (lensControl.isHidden ? nil : lensControl)
        let destination: NSView?
        switch target {
        case .initial:
            destination = lensControl.isHidden ? pendingFirstActionControl ?? fallback : lensControl
        case .followedStop:
            destination = pendingFirstFollowControl ?? pendingFirstActionControl ?? fallback
        case .restoredStop:
            destination = pendingRestoredFocusControl ?? pendingFirstFollowControl ?? pendingFirstActionControl ?? fallback
        }
        window.makeFirstResponder(destination)
        if let destination, destination.isDescendant(of: rows) {
            destination.scrollToVisible(destination.bounds.insetBy(dx: -8, dy: -12))
        }
    }

    private func isFirstResponderInsideView(in window: NSWindow) -> Bool {
        guard let responderView = window.firstResponder as? NSView else { return false }
        return responderView === view || responderView.isDescendant(of: view)
    }

    private func isFirstResponderInsideRows() -> Bool {
        guard let responderView = view.window?.firstResponder as? NSView else { return false }
        return responderView.isDescendant(of: rows)
    }

    private func applyScrollPosition(_ desiredY: CGFloat) {
        if desiredY > 0 {
            view.layoutSubtreeIfNeeded()
            let documentHeight = scroll.documentView?.frame.height ?? 0
            let visibleHeight = scroll.contentView.bounds.height
            let maxY = max(0, documentHeight - visibleHeight)
            let clampedY = min(max(0, desiredY), maxY)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: clampedY))
        } else {
            scroll.contentView.scroll(to: .zero)
        }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func makeEvidenceRow(for suggestion: SimilarWorks.Suggestion) -> NSView {
        let kind = suggestion.candidateKind
        let pillTitle: String
        let textColor: NSColor
        let fillColor: NSColor
        let borderColor: NSColor
        let pillFont: NSFont
        switch kind {
        case .technique:
            pillTitle = "Technique"
            textColor = Theme.inkPrimary
            fillColor = Theme.inkPrimary.withAlphaComponent(0.06)
            borderColor = Theme.hairlineColor
            pillFont = .systemFont(ofSize: 9.5, weight: .semibold)
        case .historical:
            pillTitle = "Historical · Experimental"
            textColor = Theme.accentText
            fillColor = Theme.accentText.withAlphaComponent(0.10)
            borderColor = Theme.accentText.withAlphaComponent(0.32)
            pillFont = .systemFont(ofSize: 9.5, weight: .semibold)
        case .publishedDetails:
            pillTitle = "Published Details"
            textColor = Theme.inkPrimary
            fillColor = Theme.inkPrimary.withAlphaComponent(0.06)
            borderColor = Theme.hairlineColor
            pillFont = .systemFont(ofSize: 9.5, weight: .semibold)
        case .visual:
            pillTitle = "Session Thumbnails"
            textColor = Theme.inkSecondary
            fillColor = Theme.inkSecondary.withAlphaComponent(0.09)
            borderColor = Theme.inkSecondary.withAlphaComponent(0.32)
            pillFont = .monospacedSystemFont(ofSize: 9.5, weight: .medium)
        }

        let badgeLabel = NSTextField(labelWithString: pillTitle)
        badgeLabel.font = pillFont
        badgeLabel.textColor = textColor
        badgeLabel.setAccessibilityElement(false)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let badgePill = NSView()
        badgePill.wantsLayer = true
        badgePill.layer?.cornerRadius = 3
        badgePill.layer?.borderWidth = 1
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            badgePill.layer?.backgroundColor = fillColor.cgColor
            badgePill.layer?.borderColor = borderColor.cgColor
        }
        badgePill.addSubview(badgeLabel)
        badgePill.setContentHuggingPriority(.required, for: .horizontal)
        badgePill.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: badgePill.topAnchor, constant: 1.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgePill.bottomAnchor, constant: -1.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgePill.leadingAnchor, constant: 5),
            badgeLabel.trailingAnchor.constraint(equalTo: badgePill.trailingAnchor, constant: -5)
        ])

        let detailText = conciseEvidenceDetail(for: suggestion)
        let detail = NSTextField(wrappingLabelWithString: detailText)
        detail.font = .systemFont(ofSize: 10.5, weight: .medium)
        detail.textColor = Theme.inkSecondary
        detail.setAccessibilityLabel("\(kind.accessibilitySummary). \(suggestion.reason)")
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [badgePill, detail])
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 6
        return stack
    }

    private func conciseEvidenceDetail(for suggestion: SimilarWorks.Suggestion) -> String {
        if let contemporary = suggestion.contemporary {
            return contemporary.reason.replacingOccurrences(of: "\n", with: " · ")
        }
        if !suggestion.sharedTechniques.isEmpty {
            return suggestion.sharedTechniques.map(\.rawValue).joined(separator: ", ")
        }
        if !suggestion.sharedDecades.isEmpty {
            var parts = [suggestion.sharedDecades.map(\.label).joined(separator: ", ")]
            if let sharedArtForm = suggestion.sharedArtForm { parts.append(sharedArtForm.rawValue) }
            return parts.joined(separator: " · ")
        }
        if let visualMatch = suggestion.visualMatch {
            return visualMatch.traits.joined(separator: ", ")
        }
        return suggestion.reason
    }

    private func updateStatus(_ text: String) {
        status.stringValue = text
        if text.isEmpty {
            statusWidthConstraint?.isActive = false
            status.isHidden = true
        } else {
            status.isHidden = false
            statusWidthConstraint?.isActive = true
        }
    }

    @objc private func add(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? CollectionChoice else { return }
        switch addToCollection?(choice.reference, choice.collectionID) ?? .unavailable {
        case .added:
            addedToCollections[choice.collectionID, default: []].insert(choice.reference.identityKey)
            sender.state = .on
            sender.isEnabled = false
            updateStatus("Added to \(sender.title).")
        case .alreadyInCollection:
            addedToCollections[choice.collectionID, default: []].insert(choice.reference.identityKey)
            sender.state = .on
            sender.isEnabled = false
            updateStatus("Already in \(sender.title).")
        case .unsaved:
            updateStatus("Couldn’t save the change. See the save message in the main window.")
        case .unavailable:
            updateStatus("This work can’t be added to that collection. Check the main window for any save warnings.")
        }
        NSAccessibility.post(element: status, notification: .announcementRequested, userInfo: [.announcement: status.stringValue])
    }

    @objc private func openCreatorClicked(_ sender: SimilarWorkSourceButton) {
        guard let reference = sender.representedSimilarWork, let creator = creatorForReference?(reference) else { return }
        lensTask?.cancel()
        lensTask = nil
        openCreator?(reference, creator)
    }

    @objc private func open(_ sender: SimilarWorkSourceButton) {
        if let reference = sender.representedSimilarWork { openSource?(reference) }
    }

    #if DEBUG
    var currentSeedForTesting: WallpaperReference? { currentSeed }
    var renderedSuggestionsForTesting: [SimilarWorks.Suggestion] { renderedSuggestions }
    var methodTextForTesting: String { method.stringValue }
    var statusTextForTesting: String { status.stringValue }
    var trailSummaryForTesting: String { trailLabel.stringValue }
    var isTrailBarHiddenForTesting: Bool { trailBar.isHidden }
    var isReturnToStartHiddenForTesting: Bool { returnToStartButton.isHidden }
    var followButtonCountForTesting: Int { followButtonCount }
    var restoredSelectionIdentityForTesting: String? { trail.last?.lastFollowedIdentityKey }
    var currentScrollYForTesting: CGFloat { currentScrollY() }
    var activeLensTaskForTesting: Task<Void, Never>? { lensTask }
    #endif
}

private final class SimilarWorkFollowButton: NSButton {
    var representedSuggestion: SimilarWorks.Suggestion?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds.insetBy(dx: -8, dy: -12)) }
        return accepted
    }
}

private final class SimilarWorkSourceButton: NSButton {
    var representedSimilarWork: WallpaperReference?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds.insetBy(dx: -8, dy: -12)) }
        return accepted
    }
}

private final class SimilarWorkAddPopUpButton: NSPopUpButton {
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds.insetBy(dx: -8, dy: -12)) }
        return accepted
    }
}

private final class SimilarWorksDocumentView: NSView {
    override var isFlipped: Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
}

// MARK: - Explore This Collection (Cycle VI)

/// Lets the owner pick 2–4 existing collection members as exemplars, explicitly run
/// bounded catalogue retrieval, and independently add individual results to the collection.
@MainActor
final class ExploreCollectionViewController: NSViewController {
    static let popoverSize = NSSize(width: 500, height: 480)
    static let exemplarRange = 2...4
    private static let exemplarPageSize = 32
    private enum Mode { case pickExemplars, loading, results }

    private let content = NSStackView(), headerRow = NSStackView(), footer = NSStackView(), rows = NSStackView()
    private let header = NSTextField(labelWithString: "Explore This Collection")
    private let subtitle = NSTextField(labelWithString: "")
    private let methodBanner = NSView()
    private let methodLabel = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let backButton = NSButton(title: "← Exemplars", target: nil, action: nil)
    private let exploreButton = PrimaryButton(title: "Explore", target: nil, action: nil)
    private let moreExamplesButton = NSButton(title: "Show More Works", target: nil, action: nil)
    private let divider = NSBox(), scroll = NSScrollView()
    private var statusWidthConstraint: NSLayoutConstraint?, footerWidthConstraint: NSLayoutConstraint?

    private var currentCollection: WallpaperCollection?
    private var activeThumbnails: RemoteThumbnailProvider?
    private var mode: Mode = .pickExemplars
    private var existingIdentities: Set<String> = [], selectedExemplars: Set<String> = []
    private var eligibleExemplars: [WallpaperReference] = []
    private var shownExemplarCount = 0
    private var savedIdentities: Set<String> = [], unavailableIdentities: Set<String> = []
    private var renderedSuggestions: [SimilarWorks.CollectionSuggestion] = []
    private var exemplarCheckboxes: [ExploreWorkButton] = [], addButtons: [String: ExploreWorkButton] = [:]
    private var rowFocusableControls: [NSView] = []
    private var loadGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?

    var loadSuggestions: (([WallpaperReference]) async throws -> [SimilarWorks.CollectionSuggestion])?
    var addToCollection: ((WallpaperReference, UUID) -> SimilarWorkSaveResult)?
    var thumbnailProvider: RemoteThumbnailProvider?
    var openSource: ((WallpaperReference) -> Void)?
    var openSimilarWorks: ((WallpaperReference) -> Void)?

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: Self.popoverSize))
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Explore This Collection")

        header.font = Theme.serif(16, weight: .semibold); header.textColor = Theme.inkPrimary
        styleInlineButton(backButton, action: #selector(backToExemplarsClicked(_:)), axLabel: "Change Exemplars")
        backButton.isHidden = true

        let headerSpacer = NSView(); headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerRow.setViews([header, headerSpacer, backButton], in: .leading)
        headerRow.alignment = .centerY; headerRow.detachesHiddenViews = true

        for label in [subtitle, summaryLabel] {
            label.font = .systemFont(ofSize: label === subtitle ? 12 : 11, weight: .medium)
            label.textColor = Theme.inkSecondary; label.lineBreakMode = .byTruncatingTail
            label.allowsExpansionToolTips = true; label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        methodLabel.font = .systemFont(ofSize: 11); methodLabel.textColor = Theme.inkSecondary
        methodLabel.translatesAutoresizingMaskIntoConstraints = false
        methodLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        methodBanner.wantsLayer = true; methodBanner.layer?.cornerRadius = 5; methodBanner.layer?.borderWidth = 1
        methodBanner.addSubview(methodLabel)

        status.font = .systemFont(ofSize: 11); status.textColor = Theme.inkSecondary
        divider.boxType = .separator

        rows.orientation = .vertical; rows.alignment = .leading; rows.spacing = 6
        let document = SimilarWorksDocumentView()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.documentView = document

        let footerSpacer = NSView(); footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        exploreButton.target = self; exploreButton.action = #selector(exploreClicked(_:)); exploreButton.isEnabled = false
        exploreButton.setAccessibilityRole(.button); exploreButton.setContentHuggingPriority(.required, for: .horizontal)
        styleInlineButton(moreExamplesButton, action: #selector(showMoreExemplars(_:)), axLabel: "Show more works in this collection")
        footer.setViews([summaryLabel, footerSpacer, exploreButton], in: .leading)
        footer.alignment = .centerY; footer.spacing = 8

        for v in [headerRow, subtitle, methodBanner, status, divider, scroll, footer] { content.addArrangedSubview(v) }
        content.orientation = .vertical; content.alignment = .leading; content.spacing = 6; content.detachesHiddenViews = true
        for v in [content, document, rows] { v.translatesAutoresizingMaskIntoConstraints = false }
        document.addSubview(rows); view.addSubview(content)

        statusWidthConstraint = status.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor)
        footerWidthConstraint = footer.widthAnchor.constraint(equalTo: content.widthAnchor)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(lessThanOrEqualToConstant: Self.popoverSize.width),
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            headerRow.widthAnchor.constraint(equalTo: content.widthAnchor),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor),
            methodBanner.widthAnchor.constraint(equalTo: content.widthAnchor),
            methodLabel.topAnchor.constraint(equalTo: methodBanner.topAnchor, constant: 5),
            methodLabel.bottomAnchor.constraint(equalTo: methodBanner.bottomAnchor, constant: -5),
            methodLabel.leadingAnchor.constraint(equalTo: methodBanner.leadingAnchor, constant: 8),
            methodLabel.trailingAnchor.constraint(equalTo: methodBanner.trailingAnchor, constant: -8),
            divider.widthAnchor.constraint(equalTo: content.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -6)
        ])
        updateBannerAppearance(); updateStatus(""); setFooterVisible(true)
    }

    override func viewDidAppear() { super.viewDidAppear(); updateBannerAppearance(); rebuildKeyViewLoop(); focusFirstControl() }
    override func viewWillDisappear() { super.viewWillDisappear(); cancelInFlightQuery() }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty, (event.keyCode == 36 || event.keyCode == 76),
           let button = view.window?.firstResponder as? NSButton, button.isDescendant(of: view), button.isEnabled, !button.isHidden {
            button.performClick(nil); return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if mode != .pickExemplars { showExemplarPicker() }
        else { nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender) }
    }

    func begin(collection: WallpaperCollection) { begin(collection: collection, thumbnails: thumbnailProvider) }

    func begin(collection: WallpaperCollection, thumbnails: RemoteThumbnailProvider?) {
        _ = view
        cancelInFlightQuery()
        currentCollection = collection
        activeThumbnails = thumbnails ?? thumbnailProvider
        existingIdentities = Set(collection.wallpapers.map(\.identityKey))
        selectedExemplars = []; savedIdentities = []; unavailableIdentities = []; renderedSuggestions = []
        var seen: Set<String> = []
        eligibleExemplars = collection.wallpapers.filter { SimilarWorks.supportsExploration($0) && seen.insert($0.identityKey).inserted }
        shownExemplarCount = 0
        let count = collection.wallpapers.count
        subtitle.stringValue = "“\(collection.name)” · \(count == 1 ? "1 work" : "\(count) works")"
        subtitle.toolTip = subtitle.stringValue
        view.setAccessibilityLabel("Explore “\(collection.name)”")
        showExemplarPicker()
    }

    func refreshMembership(in collection: WallpaperCollection) {
        guard currentCollection?.id == collection.id else { return }
        currentCollection = collection
        existingIdentities = Set(collection.wallpapers.map(\.identityKey))
        for suggestion in renderedSuggestions {
            let reference = suggestion.reference
            if let button = addButtons[reference.identityKey] {
                configureAddButton(button, for: reference, collectionName: collection.name)
            }
        }
    }

    private func cancelInFlightQuery() { loadTask?.cancel(); loadTask = nil; loadGeneration &+= 1 }

    private func showExemplarPicker() {
        cancelInFlightQuery()
        mode = .pickExemplars; renderedSuggestions = []; backButton.isHidden = true; setFooterVisible(true)
        methodLabel.stringValue = "Pick 2–4 works. Choose at least two museum works or two works from reviewed contemporary sources."
        clearRows()

        guard currentCollection != nil else { updateStatus("No collection selected."); updateExemplarControls(); return }
        appendExemplarRows(upTo: max(Self.exemplarPageSize, shownExemplarCount))
        let canPick = eligibleExemplars.count >= Self.exemplarRange.lowerBound
        updateStatus(canPick ? "" : "Add two supported works from museums or reviewed contemporary sources to explore this collection.")
        updateExemplarControls(); rebuildKeyViewLoop(); focusFirstControl()
    }

    private func appendExemplarRows(upTo limit: Int) {
        if moreExamplesButton.superview != nil {
            rows.removeArrangedSubview(moreExamplesButton)
            moreExamplesButton.removeFromSuperview()
            rowFocusableControls.removeAll { $0 === moreExamplesButton }
        }
        let canPick = eligibleExemplars.count >= Self.exemplarRange.lowerBound
        shownExemplarCount = min(limit, eligibleExemplars.count)
        for ref in eligibleExemplars[exemplarCheckboxes.count..<shownExemplarCount] {
            let box = ExploreWorkButton(checkboxWithTitle: "", target: self, action: #selector(toggleExemplar(_:)))
            box.representedReference = ref; box.state = selectedExemplars.contains(ref.identityKey) ? .on : .off
            box.isEnabled = canPick; box.setAccessibilityRole(.checkBox)
            let name = "Use \(ref.displayTitle) as exemplar"
            box.setAccessibilityTitle(name); box.setAccessibilityLabel(name)
            box.setContentHuggingPriority(.required, for: .horizontal)

            let image = makeThumbnailView(for: ref, size: NSSize(width: 60, height: 44), generation: loadGeneration, requestsImage: false)
            let title = makeLabel(ref.displayTitle, size: 12, weight: .semibold, color: Theme.inkPrimary, wrapping: true)
            let credit = makeLabel(attributionText(for: ref), size: 10.5)
            let text = NSStackView(views: [title, credit])
            text.orientation = .vertical; text.alignment = .leading; text.spacing = 2

            let row = NSStackView(views: [box, image, text])
            row.alignment = .centerY; row.spacing = 8; row.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            title.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true
            credit.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true
            exemplarCheckboxes.append(box); rowFocusableControls.append(box)
        }

        if shownExemplarCount < eligibleExemplars.count {
            rows.addArrangedSubview(moreExamplesButton)
            rowFocusableControls.append(moreExamplesButton)
        }
    }

    @objc private func showMoreExemplars(_ sender: Any?) {
        let firstNewRow = shownExemplarCount
        appendExemplarRows(upTo: firstNewRow + Self.exemplarPageSize)
        updateExemplarControls()
        rebuildKeyViewLoop()
        if exemplarCheckboxes.indices.contains(firstNewRow), exemplarCheckboxes[firstNewRow].isEnabled {
            view.window?.makeFirstResponder(exemplarCheckboxes[firstNewRow])
        }
    }

    @objc private func toggleExemplar(_ sender: ExploreWorkButton) {
        if let id = sender.representedReference?.identityKey { toggleExemplar(identityKey: id) }
    }

    private func toggleExemplar(identityKey: String) {
        guard mode == .pickExemplars, eligibleExemplars.contains(where: { $0.identityKey == identityKey }) else { return }
        if selectedExemplars.contains(identityKey) { selectedExemplars.remove(identityKey) }
        else if selectedExemplars.count < Self.exemplarRange.upperBound { selectedExemplars.insert(identityKey) }
        updateExemplarControls(); rebuildKeyViewLoop()
    }

    private func updateExemplarControls() {
        let count = selectedExemplars.count, eligible = eligibleExemplars.count >= Self.exemplarRange.lowerBound
        let atMax = count >= Self.exemplarRange.upperBound
        for box in exemplarCheckboxes {
            let picked = box.representedReference.map { selectedExemplars.contains($0.identityKey) } ?? false
            box.state = picked ? .on : .off; box.isEnabled = eligible && (picked || !atMax)
        }
        if !eligible { summaryLabel.stringValue = "Need at least 2 works to explore"; exploreButton.isEnabled = false }
        else if count < Self.exemplarRange.lowerBound {
            summaryLabel.stringValue = "\(count) selected · pick \(Self.exemplarRange.lowerBound - count) more (2–4)"
            exploreButton.isEnabled = false
        } else {
            summaryLabel.stringValue = "\(count) of \(min(Self.exemplarRange.upperBound, eligibleExemplars.count)) exemplars selected"
            exploreButton.isEnabled = true
        }
        exploreButton.setAccessibilityLabel(exploreButton.isEnabled ? "Explore using \(count) exemplars" : "Explore")
    }

    @objc private func exploreClicked(_ sender: Any?) { exploreSelectedExemplars() }

    private func exploreSelectedExemplars() {
        guard let collection = currentCollection else { return }
        let exemplars = collection.wallpapers.filter { selectedExemplars.contains($0.identityKey) }
        guard Self.exemplarRange.contains(exemplars.count) else { return }
        let museumCount = exemplars.filter(SimilarWorks.supports).count
        let contemporaryCount = exemplars.filter(SimilarWorks.supportsContemporary).count
        guard museumCount >= 2 || contemporaryCount >= 2 else {
            updateStatus("Choose two museum works or two reviewed contemporary works.")
            return
        }
        cancelInFlightQuery()
        guard let loader = loadSuggestions else { updateStatus("Collection exploration is unavailable right now."); return }

        mode = .loading; backButton.isHidden = false; setFooterVisible(false); clearRows()
        if museumCount >= 2, contemporaryCount >= 2 {
            methodLabel.stringValue = "Museum catalogue metadata and published contemporary artwork details"
        } else if contemporaryCount >= 2 {
            methodLabel.stringValue = "Published contemporary artwork details · \(contemporaryCount) selected works"
        } else {
            methodLabel.stringValue = "NGA and Smithsonian American Art catalogue metadata · \(museumCount) selected works"
        }
        updateStatus("Looking for related works from \(exemplars.count) exemplars…")
        rebuildKeyViewLoop()
        focusFirstControl()

        let generation = loadGeneration
        loadTask = Task { [weak self] in
            do {
                let raw = try await loader(exemplars)
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.loadTask = nil; self.renderResults(raw, for: collection, exemplarCount: exemplars.count)
            } catch is CancellationError { return } catch {
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.loadTask = nil; self.mode = .results; self.clearRows()
                let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                self.updateStatus(detail.isEmpty ? "Couldn’t load suggestions." : "Couldn’t load suggestions. \(detail)", isError: true)
                self.rebuildKeyViewLoop(); self.focusFirstControl(); self.announce(self.status.stringValue)
            }
        }
    }

    private func renderResults(_ raw: [SimilarWorks.CollectionSuggestion], for collection: WallpaperCollection, exemplarCount: Int) {
        mode = .results; clearRows()
        var seen: Set<String> = []
        let suggestions = raw.filter { seen.insert($0.reference.identityKey).inserted }
        renderedSuggestions = suggestions

        if suggestions.isEmpty {
            updateStatus("No matching works found for these \(exemplarCount) exemplars in the supported catalogues. Try different exemplars.")
            rebuildKeyViewLoop(); focusFirstControl(); announce(status.stringValue); return
        }

        let generation = loadGeneration
        updateStatus("")
        for suggestion in suggestions {
            let ref = suggestion.reference
            let image = makeThumbnailView(for: ref, size: NSSize(width: 72, height: 52), generation: generation)
            let title = makeLabel(ref.displayTitle, size: 12, weight: .semibold, color: Theme.inkPrimary, wrapping: true)
            let credit = makeLabel(attributionText(for: ref), size: 10.5)
            let reasonText = DisplayText.clean(suggestion.reason)
            let reason = makeLabel(reasonText.isEmpty ? "Matches your selected exemplars" : reasonText, size: 10.5, weight: .medium, wrapping: true)
            reason.setAccessibilityLabel("Why suggested: \(reason.stringValue)")

            let actions = NSStackView(); actions.alignment = .centerY; actions.spacing = 6
            if ref.isBrowseOnly || !CatalogLibrary.canUse(ref) {
                actions.addArrangedSubview(makeLabel("Browse only", size: 10.5))
            } else {
                let add = ExploreWorkButton(title: "Add", target: self, action: #selector(addClicked(_:)))
                styleInlineButton(add, action: #selector(addClicked(_:)), axLabel: "Add \(ref.displayTitle) to \(collection.name)")
                add.representedReference = ref; configureAddButton(add, for: ref, collectionName: collection.name)
                actions.addArrangedSubview(add); addButtons[ref.identityKey] = add; rowFocusableControls.append(add)
            }
            if openSimilarWorks != nil, SimilarWorks.supportsExploration(ref) {
                let similar = ExploreWorkButton(title: "More Like This", target: self, action: #selector(openSimilarWorksClicked(_:)))
                styleInlineButton(similar, action: #selector(openSimilarWorksClicked(_:)), axLabel: "More Like This for \(ref.displayTitle)")
                similar.representedReference = ref
                similar.setAccessibilityHelp("Explore related works and return to these collection suggestions")
                actions.addArrangedSubview(similar)
                rowFocusableControls.append(similar)
            }
            if openSource != nil {
                let source = SimilarWorkSourceButton(title: "Open Source", target: self, action: #selector(openSourceClicked(_:)))
                let label = "Open \(ref.displayTitle) on \(ref.sourceDisplayName)"
                styleInlineButton(source, action: #selector(openSourceClicked(_:)), axLabel: label)
                source.representedSimilarWork = ref; source.toolTip = label
                actions.addArrangedSubview(source); rowFocusableControls.append(source)
            }

            let text = NSStackView(views: [title, credit, reason, actions])
            text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
            let row = NSStackView(views: [image, text])
            row.alignment = .top; row.spacing = 10; row.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            for sub in [title, credit, reason] { sub.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true }
        }
        rebuildKeyViewLoop(); focusFirstControl()
    }

    private func configureAddButton(_ button: NSButton, for ref: WallpaperReference, collectionName: String) {
        let id = ref.identityKey
        if savedIdentities.contains(id) {
            button.title = "Added"; button.isEnabled = false; button.setAccessibilityLabel("Added \(ref.displayTitle) to \(collectionName)")
        } else if existingIdentities.contains(id) {
            button.title = "In Collection"; button.isEnabled = false; button.setAccessibilityLabel("\(ref.displayTitle) is already in \(collectionName)")
        } else if unavailableIdentities.contains(id) {
            button.title = "Unavailable"; button.isEnabled = false; button.setAccessibilityLabel("\(ref.displayTitle) is unavailable")
        } else {
            button.title = "Add"; button.isEnabled = true
            button.setAccessibilityTitle("Add \(ref.displayTitle) to \(collectionName)")
            button.setAccessibilityLabel("Add \(ref.displayTitle) to \(collectionName)")
        }
    }

    @objc private func addClicked(_ sender: ExploreWorkButton) { if let ref = sender.representedReference { performAdd(ref) } }
    @objc private func backToExemplarsClicked(_ sender: Any?) { showExemplarPicker() }
    @objc private func openSimilarWorksClicked(_ sender: ExploreWorkButton) {
        if let ref = sender.representedReference { openSimilarWorks?(ref) }
    }
    @objc private func openSourceClicked(_ sender: SimilarWorkSourceButton) { if let ref = sender.representedSimilarWork { openSource?(ref) } }

    private func performAdd(_ ref: WallpaperReference) {
        guard let collection = currentCollection else { return }
        let id = ref.identityKey
        switch addToCollection?(ref, collection.id) ?? .unavailable {
        case .added:
            savedIdentities.insert(id); existingIdentities.insert(id)
            updateStatus("Added “\(ref.displayTitle)” to “\(collection.name)”.")
        case .alreadyInCollection:
            existingIdentities.insert(id); updateStatus("“\(ref.displayTitle)” is already in “\(collection.name)”.")
        case .unsaved:
            updateStatus("Couldn’t save “\(ref.displayTitle)”. See the save message in the main window.", isError: true)
        case .unavailable:
            unavailableIdentities.insert(id)
            updateStatus("“\(ref.displayTitle)” can’t be added to “\(collection.name)”. Check the main window for save warnings.", isError: true)
        }
        if let button = addButtons[id] {
            configureAddButton(button, for: ref, collectionName: collection.name)
            if !button.isEnabled, view.window?.firstResponder === button { focusFirstControl() }
        }
        rebuildKeyViewLoop(); announce(status.stringValue)
    }

    private func clearRows() {
        exemplarCheckboxes = []; addButtons = [:]; rowFocusableControls = []
        for row in rows.arrangedSubviews { rows.removeArrangedSubview(row); row.removeFromSuperview() }
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func styleInlineButton(_ button: NSButton, action: Selector, axLabel: String) {
        button.bezelStyle = .inline; button.controlSize = .small; button.font = .systemFont(ofSize: 11, weight: .medium)
        button.target = self; button.action = action; button.setAccessibilityRole(.button)
        button.setAccessibilityTitle(axLabel); button.setAccessibilityLabel(axLabel)
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                           color: NSColor = Theme.inkSecondary, wrapping: Bool = false) -> NSTextField {
        let label = wrapping ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight); label.textColor = color
        if wrapping { label.maximumNumberOfLines = 2 }
        label.lineBreakMode = .byTruncatingTail; label.allowsExpansionToolTips = true; label.toolTip = text
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    private func makeThumbnailView(for ref: WallpaperReference, size: NSSize, generation: UInt64, requestsImage: Bool = true) -> NSImageView {
        let image = NSImageView()
        image.imageScaling = .scaleProportionallyUpOrDown; image.setAccessibilityElement(false)
        image.wantsLayer = true; image.layer?.cornerRadius = 3; image.layer?.borderWidth = 1
        view.effectiveAppearance.performAsCurrentDrawingAppearance { image.layer?.borderColor = Theme.hairlineColor.cgColor }
        image.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        image.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        if let thumbnails = activeThumbnails {
            if let cached = SimilarWorks.cachedThumbnail(for: ref, in: thumbnails) { image.image = cached }
            else if requestsImage, let url = ref.galleryThumbnailURL(large: false) {
                thumbnails.requestThumbnail(for: url, maximumPixelSize: 200) { [weak self, weak image] thumb in
                    guard let self, self.loadGeneration == generation else { return }
                    image?.image = thumb
                }
            }
        }
        return image
    }

    private func attributionText(for ref: WallpaperReference) -> String {
        [ref.displayCreator, ref.catalog?.credit, ref.sourceDisplayName].compactMap { $0 }
            .map { DisplayText.clean($0) }.filter { !$0.isEmpty }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")
    }

    private func updateBannerAppearance() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            methodBanner.layer?.backgroundColor = Theme.inkPrimary.withAlphaComponent(0.035).cgColor
            methodBanner.layer?.borderColor = Theme.hairlineColor.cgColor
        }
    }

    private func updateStatus(_ text: String, isError: Bool = false) {
        status.stringValue = text; status.textColor = isError ? Theme.statusError : Theme.inkSecondary
        if text.isEmpty { statusWidthConstraint?.isActive = false; status.isHidden = true }
        else { status.isHidden = false; statusWidthConstraint?.isActive = true }
    }

    private func setFooterVisible(_ visible: Bool) {
        if visible { footer.isHidden = false; footerWidthConstraint?.isActive = true }
        else { footerWidthConstraint?.isActive = false; footer.isHidden = true }
    }

    private func announce(_ text: String) {
        guard !text.isEmpty else { return }
        NSAccessibility.post(element: status, notification: .announcementRequested, userInfo: [.announcement: text])
    }

    private func focusableControls() -> [NSView] {
        var controls: [NSView] = []
        if !backButton.isHidden, backButton.isEnabled { controls.append(backButton) }
        controls.append(contentsOf: rowFocusableControls.filter { !$0.isHidden && (($0 as? NSControl)?.isEnabled ?? true) })
        if !footer.isHidden, exploreButton.isEnabled { controls.append(exploreButton) }
        return controls
    }

    private func rebuildKeyViewLoop() {
        backButton.nextKeyView = nil; exploreButton.nextKeyView = nil
        let controls = focusableControls()
        for i in controls.indices { controls[i].nextKeyView = controls[(i + 1) % controls.count] }
    }

    private func focusFirstControl() {
        if let window = view.window, let first = focusableControls().first { window.makeFirstResponder(first) }
    }

    #if DEBUG
    var currentCollectionForTesting: WallpaperCollection? { currentCollection }
    var selectedExemplarIdentityKeysForTesting: Set<String> { selectedExemplars }
    var renderedSuggestionsForTesting: [SimilarWorks.CollectionSuggestion] { renderedSuggestions }
    var statusTextForTesting: String { status.stringValue }
    var isExploreButtonEnabledForTesting: Bool { exploreButton.isEnabled }
    var activeLoadTaskForTesting: Task<Void, Never>? { loadTask }
    func toggleExemplarForTesting(identityKey: String) { toggleExemplar(identityKey: identityKey) }
    func exploreForTesting() { exploreSelectedExemplars() }
    func addSuggestionForTesting(identityKey: String) {
        if let ref = renderedSuggestions.first(where: { $0.reference.identityKey == identityKey })?.reference { performAdd(ref) }
    }
    #endif
}

private final class ExploreWorkButton: NSButton {
    var representedReference: WallpaperReference?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { scrollToVisible(bounds.insetBy(dx: -8, dy: -12)) }
        return accepted
    }
}
