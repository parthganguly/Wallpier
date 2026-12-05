import AppKit

/// A deliberately small catalogue search. The labels describe exact words in the
/// museums’ medium fields, not resemblance inferred from images or titles.
enum SimilarWorks {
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
        var reason: String { "Shared medium · " + sharedTechniques.map(\.rawValue).joined(separator: ", ") }
    }

    private struct Match {
        let suggestion: Suggestion
        let makers: Set<String>
        let workKey: String
    }

    static func supports(_ reference: WallpaperReference) -> Bool {
        reference.provider == .nga || reference.provider == .saam
    }

    /// Different collection first, then available for saving, most shared techniques,
    /// landscape orientation and stable record identity. Distinct makers and works
    /// get at most one row each. The original catalogue reference carries all rights.
    static func suggestions(for seed: WallpaperReference) throws -> [Suggestion] {
        guard supports(seed) else { return [] }
        try Task.checkCancellation()
        let seedMedium: String?
        let seedMakers: Set<String>
        switch seed.provider {
        case .nga:
            guard let work = NGACatalogAdapter().corpus?.work(id: seed.wallpaperID) else { return [] }
            seedMedium = work.medium
            seedMakers = makerKeys(work.artists.map(\.name))
        case .saam:
            guard let id = Int(seed.wallpaperID),
                  let work = SAAMCatalogAdapter.bundledCatalogue?.records.first(where: { $0.artworkID == id }) else { return [] }
            seedMedium = work.medium
            seedMakers = makerKeys(work.makers)
        default: return []
        }
        let techniques = Technique.inMedium(seedMedium)
        guard !techniques.isEmpty, !seedMakers.isEmpty else { return [] }
        let seedPage = seed.sourcePageURL
        var matches: [Match] = []

        func consider(medium: String?, makers: @autoclosure () -> [String], reference: @autoclosure () -> WallpaperReference?) {
            let shared = Technique.inMedium(medium, lookingFor: techniques)
            guard !shared.isEmpty else { return }
            let names = makerKeys(makers())
            guard !names.isEmpty, names.isDisjoint(with: seedMakers), let ref = reference(),
                  ref.identityKey != seed.identityKey, ref.sourcePageURL != seedPage else { return }
            let title = key(ref.displayTitle)
            // The providers may hold different impressions of the same print.
            let workKey = title + "\u{0}" + names.sorted().joined(separator: "\u{0}")
            matches.append(Match(suggestion: Suggestion(reference: ref, sharedTechniques: shared), makers: names, workKey: workKey))
        }
        try Task.checkCancellation()
        if let nga = NGACatalogAdapter().corpus {
            for (index, work) in nga.works.enumerated() {
                if index.isMultiple(of: 256) { try Task.checkCancellation() }
                consider(medium: work.medium, makers: work.artists.map(\.name), reference: NGACatalogAdapter.reference(for: work))
            }
        }
        try Task.checkCancellation()
        if let saam = SAAMCatalogAdapter.bundledCatalogue {
            for (index, work) in saam.records.enumerated() {
                if index.isMultiple(of: 256) { try Task.checkCancellation() }
                consider(medium: work.medium, makers: work.makers, reference: SAAMCatalogAdapter.reference(for: work))
            }
        }
        try Task.checkCancellation()
        matches.sort { first, second in
            let a = first.suggestion, b = second.suggestion
            let aOther = a.reference.provider != seed.provider, bOther = b.reference.provider != seed.provider
            if aOther != bOther { return aOther }
            if a.reference.isBrowseOnly != b.reference.isBrowseOnly { return !a.reference.isBrowseOnly }
            if a.sharedTechniques.count != b.sharedTechniques.count { return a.sharedTechniques.count > b.sharedTechniques.count }
            let aWide = a.reference.width > a.reference.height, bWide = b.reference.width > b.reference.height
            if aWide != bWide { return aWide }
            return a.reference.identityKey < b.reference.identityKey
        }
        var result: [Suggestion] = []
        var pages: Set<URL> = [seedPage]
        var workKeys: Set<String> = []
        var makers = seedMakers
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
    private struct CollectionChoice {
        let reference: WallpaperReference
        let collectionID: UUID
    }

    private let header = NSTextField(labelWithString: "More Like This")
    private let subtitle = NSTextField(wrappingLabelWithString: "")
    private let method = NSTextField(wrappingLabelWithString: "Matches printmaking techniques in museum records.")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let rows = NSStackView()
    var addToCollection: ((WallpaperReference, UUID) -> SimilarWorkSaveResult)?
    var openSource: ((WallpaperReference) -> Void)?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 440))
        header.font = .systemFont(ofSize: 17, weight: .semibold)
        header.setAccessibilityLabel("More Like This")
        subtitle.textColor = .secondaryLabelColor
        method.textColor = .secondaryLabelColor
        status.textColor = .secondaryLabelColor
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 12
        let document = SimilarWorksDocumentView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = document
        let content = NSStackView(views: [header, subtitle, method, status, scroll])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -8),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor),
            method.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor)
        ])
    }

    func begin(for seed: WallpaperReference) {
        _ = view
        subtitle.stringValue = seed.displayTitle
        subtitle.toolTip = seed.displayTitle
        for row in rows.arrangedSubviews { rows.removeArrangedSubview(row); row.removeFromSuperview() }
        updateStatus("Looking for matching printmaking techniques…")
    }

    func show(_ suggestions: [SimilarWorks.Suggestion], collections: [WallpaperCollection], thumbnails: RemoteThumbnailProvider) {
        if suggestions.isEmpty {
            updateStatus("No matching printmaking technique was found in the two museum catalogues.")
        } else {
            updateStatus(collections.isEmpty ? "Create a collection in the sidebar to save a suggestion." : "")
        }
        for suggestion in suggestions {
            let ref = suggestion.reference
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyUpOrDown
            image.setAccessibilityElement(false)
            image.widthAnchor.constraint(equalToConstant: 96).isActive = true
            image.heightAnchor.constraint(equalToConstant: 68).isActive = true
            if let url = ref.galleryThumbnailURL(large: false) {
                thumbnails.requestThumbnail(for: url, maximumPixelSize: 240) { [weak image] thumbnail in image?.image = thumbnail }
            }
            let title = NSTextField(wrappingLabelWithString: ref.displayTitle)
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            let attribution = [ref.displayCreator, ref.catalog?.credit, ref.sourceDisplayName]
                .compactMap { $0 }.map { DisplayText.clean($0) }.filter { !$0.isEmpty }
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let credit = NSTextField(wrappingLabelWithString: attribution.joined(separator: " · "))
            let reason = NSTextField(wrappingLabelWithString: suggestion.reason)
            credit.textColor = .secondaryLabelColor
            reason.textColor = .secondaryLabelColor
            credit.font = .systemFont(ofSize: 11)
            reason.font = .systemFont(ofSize: 11, weight: .medium)
            let source = SimilarWorkSourceButton(title: "Open Source", target: self, action: #selector(open(_:)))
            source.bezelStyle = .inline
            source.representedSimilarWork = ref
            source.setAccessibilityLabel("Open \(ref.displayTitle) on \(ref.sourceDisplayName)")
            let actions = NSStackView(views: [source])
            if ref.isBrowseOnly || !CatalogLibrary.canUse(ref) {
                let browse = NSTextField(labelWithString: "Browse only")
                browse.textColor = .secondaryLabelColor
                actions.addArrangedSubview(browse)
            } else if !collections.isEmpty {
                let add = NSPopUpButton(frame: .zero, pullsDown: true)
                add.addItem(withTitle: "Add to Collection")
                add.setAccessibilityLabel("Add \(ref.displayTitle) to Collection")
                add.menu?.autoenablesItems = false
                for collection in collections {
                    let item = NSMenuItem(title: collection.name, action: #selector(SimilarWorksViewController.add(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = CollectionChoice(reference: ref, collectionID: collection.id)
                    let present = collection.wallpapers.contains { $0.identityKey == ref.identityKey }
                    item.state = present ? .on : .off
                    item.isEnabled = !present
                    add.menu?.addItem(item)
                }
                actions.addArrangedSubview(add)
            }
            let text = NSStackView(views: [title, credit, reason, actions])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 3
            let row = NSStackView(views: [image, text])
            row.alignment = .top
            row.spacing = 12
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            for label in [title, credit, reason] { label.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true }
        }
    }

    private func updateStatus(_ text: String) {
        status.stringValue = text
        status.isHidden = text.isEmpty
    }

    @objc private func add(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? CollectionChoice else { return }
        switch addToCollection?(choice.reference, choice.collectionID) ?? .unavailable {
        case .added:
            sender.state = .on
            sender.isEnabled = false
            updateStatus("Added to \(sender.title).")
        case .alreadyInCollection:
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

    @objc private func open(_ sender: SimilarWorkSourceButton) {
        if let reference = sender.representedSimilarWork { openSource?(reference) }
    }
}

private final class SimilarWorkSourceButton: NSButton {
    var representedSimilarWork: WallpaperReference?
}

private final class SimilarWorksDocumentView: NSView {
    override var isFlipped: Bool { true }
}
