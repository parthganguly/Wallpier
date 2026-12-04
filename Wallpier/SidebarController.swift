import AppKit

enum SidebarItem: Equatable, Hashable {
    /// `discover` is Wallhaven's Discover; `openverse` is Openverse's; `cma` is the Cleveland Museum of Art's.
    case discover, openverse, cma, local, favorites
    case collection(UUID)
    case catalog(RemoteProviderID)
}

extension NSPasteboard.PasteboardType {
    /// A remote reference's provider-qualified identity key, for drags within Wallpier.
    static let wallpierReference = NSPasteboard.PasteboardType("com.parth.Wallpier.reference")
}

final class SidebarNode: NSObject {
    let item: SidebarItem?
    let title: String
    let symbolName: String?
    let count: Int?
    let isRotating: Bool
    let children: [SidebarNode]
    /// A group header that carries a `+` button (Collections: New Collection).
    var hasAddButton = false

    /// A selectable row.
    init(_ item: SidebarItem, title: String, symbolName: String, count: Int? = nil, isRotating: Bool = false) {
        self.item = item; self.title = title; self.symbolName = symbolName
        self.count = count; self.isRotating = isRotating; children = []
    }

    /// A group header.
    init(group title: String, children: [SidebarNode], hasAddButton: Bool = false) {
        item = nil; self.title = title; symbolName = nil; count = nil; isRotating = false; self.children = children
        self.hasAddButton = hasAddButton
    }
}

final class SidebarOutlineView: NSOutlineView {
    var menuProvider: ((SidebarItem) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = (item(atRow: row) as? SidebarNode)?.item else { return nil }
        return menuProvider?(item)
    }
}

final class SidebarScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    var onUserScroll: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        super.scrollWheel(with: event)
    }
}

/// Source list: Library (Favorites, Folder, Collections) and the Discover sources in three groups.
final class SidebarController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outlineView = SidebarOutlineView()
    let scrollView = SidebarScrollView()
    var onSelect: ((SidebarItem) -> Void)?
    /// The `+` in the Collections header.
    var onAddCollection: (() -> Void)?
    /// Called when wallpapers are dropped on Favorites or a collection; returns whether they were accepted.
    var onDrop: ((SidebarItem, [String]) -> Bool)?
    private var groups: [SidebarNode] = []
    private var isReloading = false
    private var isProgrammaticScroll = false
    /// Armed by initial or explicit navigation when the sidebar hasn't settled its layout/insets yet;
    /// cleared once revealed or as soon as the user scrolls intentionally.
    private var pendingRevealItem: SidebarItem?
    private var lastObservedContentInsetsTop: CGFloat = 0

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Sidebar"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.floatsGroupRows = false
        outlineView.rowSizeStyle = .default
        outlineView.allowsEmptySelection = true
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.registerForDraggedTypes([.wallpierReference])
        outlineView.setAccessibilityLabel("Sources")
        scrollView.documentView = outlineView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onLayout = { [weak self] in self?.revealPendingItemIfPossible() }
        scrollView.onUserScroll = { [weak self] in self?.pendingRevealItem = nil }
        NotificationCenter.default.addObserver(self, selector: #selector(sidebarDidScroll(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    var selectedItem: SidebarItem? { (outlineView.item(atRow: outlineView.selectedRow) as? SidebarNode)?.item }
    var rows: [SidebarNode] { groups.flatMap { [$0] + $0.children } }

    func reload(groups: [SidebarNode], selection: SidebarItem?, reveal: Bool = false) {
        isReloading = true
        isProgrammaticScroll = true
        defer {
            isProgrammaticScroll = false
            isReloading = false
        }
        let savedOrigin = scrollView.contentView.bounds.origin
        let hadLayout = scrollView.contentView.bounds.height > 0
        let collapsed = Set(self.groups.filter { !outlineView.isItemExpanded($0) }.map(\.title))
        self.groups = groups
        outlineView.reloadData()
        for group in groups where !collapsed.contains(group.title) {
            outlineView.expandItem(group)
        }
        if hadLayout {
            outlineView.tile()
            outlineView.layoutSubtreeIfNeeded()
            let insets = scrollView.contentView.contentInsets
            let minY = -insets.top
            let maxY = max(minY, outlineView.frame.height - scrollView.contentView.bounds.height + insets.bottom)
            let clamped = NSPoint(x: savedOrigin.x, y: min(max(savedOrigin.y, minY), maxY))
            scrollView.contentView.scroll(to: clamped)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        select(selection, reveal: reveal)
    }

    func select(_ item: SidebarItem?, reveal: Bool = false) {
        let wasReloading = isReloading
        isReloading = true
        defer { isReloading = wasReloading }
        if reveal, let item,
           let group = groups.first(where: { $0.children.contains { $0.item == item } }),
           !outlineView.isItemExpanded(group) {
            outlineView.expandItem(group)
        }
        let row = rowIndex(for: item)
        outlineView.selectRowIndexes(row >= 0 ? [row] : [], byExtendingSelection: false)
        if reveal {
            pendingRevealItem = item
            revealPendingItemIfPossible()
        } else if pendingRevealItem != item {
            pendingRevealItem = nil
        }
    }

    /// True when `item`'s row is expanded and vertically within the sidebar's unobscured viewport.
    func isItemVisible(_ item: SidebarItem) -> Bool {
        let row = rowIndex(for: item)
        guard row >= 0, row < outlineView.numberOfRows else { return false }
        let rowRect = outlineView.rect(ofRow: row)
        guard !rowRect.isEmpty else { return false }
        let visible = unobscuredVisibleRect
        return visible.height > 0 && rowRect.minY >= visible.minY - 0.5 && rowRect.maxY <= visible.maxY + 0.5
    }

    private func rowIndex(for item: SidebarItem?) -> Int {
        guard let item else { return -1 }
        return rows.first { $0.item == item }.map { outlineView.row(forItem: $0) } ?? -1
    }

    private var unobscuredVisibleRect: NSRect {
        let insets = scrollView.contentView.contentInsets
        var visible = scrollView.documentVisibleRect
        visible.origin.y += insets.top
        visible.size.height = max(0, visible.size.height - insets.top - insets.bottom)
        return visible
    }

    @objc private func sidebarDidScroll(_ notification: Notification) {
        let currentTop = scrollView.contentView.contentInsets.top
        if currentTop != lastObservedContentInsetsTop {
            lastObservedContentInsetsTop = currentTop
            if pendingRevealItem != nil {
                revealPendingItemIfPossible()
            }
            return
        }
        guard !isReloading, !isProgrammaticScroll else { return }
        pendingRevealItem = nil
    }

    private func revealPendingItemIfPossible() {
        guard let item = pendingRevealItem, item == selectedItem else {
            pendingRevealItem = nil
            return
        }
        if scrollView.contentView.bounds.height <= 0 {
            scrollView.superview?.layoutSubtreeIfNeeded()
        }
        guard scrollView.contentView.bounds.height > 0 else { return }
        let row = rowIndex(for: item)
        guard row >= 0 else {
            pendingRevealItem = nil
            return
        }
        scrollRowIntoViewIfNeeded(row)
        let waitingForFullSizeTitlebarInset = scrollView.window?.styleMask.contains(.fullSizeContentView) == true
            && scrollView.contentView.contentInsets.top <= 0
        if !waitingForFullSizeTitlebarInset {
            pendingRevealItem = nil
        }
    }

    private func scrollRowIntoViewIfNeeded(_ row: Int) {
        guard row >= 0, row < outlineView.numberOfRows else { return }
        outlineView.tile()
        outlineView.layoutSubtreeIfNeeded()
        let rowRect = outlineView.rect(ofRow: row)
        guard !rowRect.isEmpty else { return }
        let visible = unobscuredVisibleRect
        if visible.height > 0 && rowRect.minY >= visible.minY - 0.5 && rowRect.maxY <= visible.maxY + 0.5 {
            return
        }
        let wasProgrammatic = isProgrammaticScroll
        isProgrammaticScroll = true
        defer { isProgrammaticScroll = wasProgrammatic }
        // When scrolling upward to a group's first child, bring its group header along if needed.
        if rowRect.minY < visible.minY, row > 0,
           (outlineView.item(atRow: row - 1) as? SidebarNode)?.item == nil {
            outlineView.scrollRowToVisible(row - 1)
        }
        outlineView.scrollRowToVisible(row)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? SidebarNode)?.children.count ?? groups.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? SidebarNode)?.children[index] ?? groups[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? SidebarNode)?.item == nil
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? SidebarNode)?.item == nil
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? SidebarNode)?.item != nil
    }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        (item as? SidebarNode)?.item == nil
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        if node.item == nil {
            let id = NSUserInterfaceItemIdentifier("SidebarHeader")
            let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? SidebarHeaderCell ?? SidebarHeaderCell(identifier: id)
            cell.configure(node, onAdd: { [weak self] in self?.onAddCollection?() })
            return cell
        }
        let id = NSUserInterfaceItemIdentifier("SidebarRow")
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? SidebarCell ?? SidebarCell(identifier: id)
        cell.configure(node)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let item = selectedItem else { return }
        onSelect?(item)
    }

    // MARK: Drop wallpapers on Favorites or a collection

    private func dropTarget(_ item: Any?) -> SidebarItem? {
        switch (item as? SidebarNode)?.item {
        case .favorites?: return .favorites
        case .collection(let id)?: return .collection(id)
        default: return nil
        }
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        guard dropTarget(item) != nil else { return [] }
        outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let target = dropTarget(item) else { return false }
        let identities = info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: .wallpierReference) } ?? []
        return !identities.isEmpty && (onDrop?(target, identities) ?? false)
    }
}

final class SidebarCell: NSTableCellView {
    private let icon = NSImageView()
    private let countLabel = NSTextField(labelWithString: "")
    private let rotationBadge = NSImageView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12.5)
        label.lineBreakMode = .byTruncatingTail
        label.allowsExpansionToolTips = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.textColor = Theme.inkSecondary
        countLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        rotationBadge.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Rotating")
        rotationBadge.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        icon.contentTintColor = Theme.inkSecondary
        rotationBadge.contentTintColor = Theme.accentText
        rotationBadge.toolTip = "Automatic rotation uses this source"
        let stack = NSStackView(views: [icon, label, rotationBadge, countLabel])
        stack.spacing = 6
        stack.setCustomSpacing(4, after: rotationBadge)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        // The icon is deliberately not the `imageView` outlet: source-list styling would
        // re-tint it and render it near-black in inactive dark windows.
        textField = label
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            icon.contentTintColor = selected ? .alternateSelectedControlTextColor : Theme.inkSecondary
            rotationBadge.contentTintColor = selected ? .alternateSelectedControlTextColor : Theme.accentText
            countLabel.textColor = selected ? .alternateSelectedControlTextColor : Theme.inkSecondary
        }
    }

    func configure(_ node: SidebarNode) {
        icon.image = node.symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        textField?.stringValue = node.title
        textField?.toolTip = node.title
        countLabel.stringValue = node.count.map(String.init) ?? ""
        countLabel.isHidden = node.count == nil
        rotationBadge.isHidden = !node.isRotating
        let count = node.count.map { ", \($0) wallpaper\($0 == 1 ? "" : "s")" } ?? ""
        setAccessibilityLabel(node.title + count + (node.isRotating ? ", used for automatic rotation" : ""))
    }
}

/// The Collections header also carries the `+` that creates a collection.
final class SidebarHeaderCell: NSTableCellView {
    private let heading = NSTextField(labelWithString: "")
    private let addButton = NSButton()
    private var onAdd: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        // The source-list textField outlet applies its own muted group-label color.
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.textColor = Theme.sidebarHeading
        heading.setAccessibilityElement(false)
        heading.translatesAutoresizingMaskIntoConstraints = false
        addSubview(heading)
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Collection")
        addButton.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        addButton.isBordered = false
        addButton.imagePosition = .imageOnly
        addButton.contentTintColor = Theme.inkSecondary
        addButton.toolTip = "New Collection (⇧⌘N)"
        addButton.setAccessibilityLabel("New Collection")
        addButton.target = self; addButton.action = #selector(addClicked)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(addButton)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            heading.centerYAnchor.constraint(equalTo: centerYAnchor),
            addButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            addButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            addButton.widthAnchor.constraint(equalToConstant: 22),
            addButton.heightAnchor.constraint(equalToConstant: 22),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    func configure(_ node: SidebarNode, onAdd: @escaping () -> Void) {
        heading.stringValue = node.title
        addButton.isHidden = !node.hasAddButton
        self.onAdd = onAdd
        setAccessibilityLabel(node.title)
    }

    @objc private func addClicked() { onAdd?() }
}

// MARK: - Quick Source Navigator (⌘K)

/// Keeps its own text Undo history so ⌘Z while filtering sources never reaches library removals.
private final class NavigatorSearchField: NSSearchField {
    private let textUndoManager = UndoManager()
    override var undoManager: UndoManager? { textUndoManager }
}

final class SourceNavigatorTableView: NSTableView {
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if plain, event.keyCode == 36 || event.keyCode == 76 {
            onConfirm?()
            return
        }
        if plain, event.keyCode == 53 {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Native Print Room Quick Source Navigator popover: unified keyboard + pointer jump across
/// Library, Collections, all native Discover sources (with truthful media-kind labels), and
/// external browser-only art websites.
@MainActor
final class SourceNavigatorPopoverController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let popoverSize = NSSize(width: 360, height: 440)

    let searchField: NSSearchField = NavigatorSearchField()
    let scopeControl = NSSegmentedControl()
    let tableView = SourceNavigatorTableView()
    let footerLabel = NSTextField(labelWithString: SourceNavigatorModel.defaultFooterGuidance)
    let emptyLabel = NSTextField(labelWithString: "No matching sources or art websites.")
    private let scrollView = NSScrollView()

    private var snapshot = SourceNavigatorSnapshot(
        favoritesCount: 0,
        folderTitle: "Folder",
        folderCount: nil,
        isFolderRotating: false,
        collections: [],
        currentSelection: nil
    )
    private(set) var rows: [SourceNavigatorRow] = []
    private var lastAppliedQuery = ""

    var onActivate: ((SourceNavigatorDestination) -> Void)?
    var onDismiss: (() -> Void)?

    var currentScope: SourceNavigatorScope {
        SourceNavigatorScope(rawValue: scopeControl.selectedSegment) ?? .all
    }

    var selectedEntry: SourceNavigatorEntry? {
        let row = tableView.selectedRow
        guard rows.indices.contains(row) else { return nil }
        return rows[row].entry
    }

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: Self.popoverSize))

        let heading = NSTextField(labelWithString: "Go to Source")
        heading.font = Theme.serif(17)
        heading.textColor = Theme.inkPrimary
        heading.setAccessibilityElement(false)

        let shortcutHint = NSTextField(labelWithString: "⌘K")
        shortcutHint.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        shortcutHint.textColor = Theme.sidebarHeading
        shortcutHint.setAccessibilityElement(false)

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let titleRow = NSStackView(views: [heading, headerSpacer, shortcutHint])
        titleRow.orientation = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 8

        searchField.placeholderString = "Filter sources, collections, or art websites…"
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldChanged(_:))
        searchField.setAccessibilityLabel("Filter sources and art websites")
        searchField.setAccessibilityHelp("Type to filter Library, Collections, native Discover sources, and external art websites. Use Up and Down arrows to choose and Return to open.")

        scopeControl.segmentCount = SourceNavigatorScope.allCases.count
        scopeControl.trackingMode = .selectOne
        scopeControl.controlSize = .small
        scopeControl.segmentDistribution = .fillEqually
        for scope in SourceNavigatorScope.allCases {
            scopeControl.setLabel(scope.title, forSegment: scope.rawValue)
            let tip: String
            switch scope {
            case .all: tip = "Show library views, native Discover sources, and external art websites"
            case .inApp: tip = "Show library views, collections, and in-app Discover sources"
            case .websites: tip = "Show curated external art websites that open in your browser"
            }
            scopeControl.setToolTip(tip, forSegment: scope.rawValue)
        }
        scopeControl.selectedSegment = SourceNavigatorScope.all.rawValue
        scopeControl.target = self
        scopeControl.action = #selector(scopeChanged(_:))
        scopeControl.setAccessibilityLabel("Source scope")

        let headerStack = NSStackView(views: [titleRow, searchField, scopeControl])
        headerStack.orientation = .vertical
        headerStack.alignment = .leading
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        for control in [titleRow, searchField, scopeControl] {
            control.widthAnchor.constraint(equalTo: headerStack.widthAnchor).isActive = true
        }

        let topSeparator = NSBox()
        topSeparator.boxType = .separator
        topSeparator.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SourceNavigator"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.usesAutomaticRowHeights = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked(_:))
        tableView.onConfirm = { [weak self] in self?.activateSelected() }
        tableView.onCancel = { [weak self] in self?.onDismiss?() }
        tableView.setAccessibilityLabel("Sources and art websites")

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12.5)
        emptyLabel.textColor = Theme.inkSecondary
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let bottomSeparator = NSBox()
        bottomSeparator.boxType = .separator
        bottomSeparator.translatesAutoresizingMaskIntoConstraints = false

        footerLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        footerLabel.textColor = Theme.sidebarHeading
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.allowsExpansionToolTips = true
        footerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        for subview in [headerStack, topSeparator, scrollView, emptyLabel, bottomSeparator, footerLabel] {
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            headerStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            headerStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            topSeparator.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 10),
            topSeparator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topSeparator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomSeparator.topAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 18),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -18),
            bottomSeparator.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomSeparator.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerLabel.topAnchor.constraint(equalTo: bottomSeparator.bottomAnchor, constant: 7),
            footerLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            footerLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            footerLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        ])

        view = root
        preferredContentSize = Self.popoverSize
        reloadRows()
    }

    func prepare(snapshot: SourceNavigatorSnapshot, resetQuery: Bool = true) {
        _ = view
        self.snapshot = snapshot
        if resetQuery {
            searchField.stringValue = ""
            lastAppliedQuery = ""
            scopeControl.selectedSegment = SourceNavigatorScope.all.rawValue
        }
        reloadRows()
    }

    func focusSearchField() {
        view.window?.makeFirstResponder(searchField)
    }

    func setScope(_ scope: SourceNavigatorScope) {
        _ = view
        scopeControl.selectedSegment = scope.rawValue
        reloadRows()
    }

    func setQuery(_ query: String) {
        _ = view
        searchField.stringValue = query
        lastAppliedQuery = query
        reloadRows()
    }

    func moveSelection(delta: Int) {
        let selectable = rows.indices.filter { rows[$0].entry != nil }
        guard !selectable.isEmpty else { return }
        let target: Int
        if let position = selectable.firstIndex(of: tableView.selectedRow) {
            target = selectable[min(max(0, position + delta), selectable.count - 1)]
        } else {
            target = delta >= 0 ? selectable[0] : selectable[selectable.count - 1]
        }
        tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        if delta < 0, target > 0, rows[target - 1].entry == nil {
            tableView.scrollRowToVisible(target - 1)
        }
        tableView.scrollRowToVisible(target)
        updateFooter()
    }

    func activateSelected() {
        guard let entry = selectedEntry ?? rows.compactMap(\.entry).first else {
            NSSound.beep()
            return
        }
        onActivate?(entry.destination)
    }

    private func reloadRows() {
        rows = SourceNavigatorModel.rows(for: snapshot, scope: currentScope, query: searchField.stringValue)
        tableView.reloadData()
        emptyLabel.isHidden = !rows.isEmpty
        if let first = rows.firstIndex(where: { $0.entry != nil }) {
            tableView.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
        } else {
            tableView.deselectAll(nil)
        }
        updateFooter()
    }

    private func updateFooter() {
        let guidance = selectedEntry?.footerGuidance ?? SourceNavigatorModel.defaultFooterGuidance
        footerLabel.stringValue = guidance
        footerLabel.toolTip = guidance
    }

    @objc private func scopeChanged(_ sender: NSSegmentedControl) {
        reloadRows()
        focusSearchField()
    }

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        guard sender.stringValue != lastAppliedQuery else { return }
        lastAppliedQuery = sender.stringValue
        reloadRows()
    }

    @objc private func tableClicked(_ sender: NSTableView) {
        let row = sender.clickedRow
        guard rows.indices.contains(row), let entry = rows[row].entry else { return }
        onActivate?(entry.destination)
    }

    // MARK: - NSSearchFieldDelegate / NSControlTextEditingDelegate

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === searchField else { return }
        lastAppliedQuery = searchField.stringValue
        reloadRows()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            activateSelected()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onDismiss?()
            return true
        default:
            return false
        }
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows.indices.contains(row) && rows[row].entry != nil
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 30 }
        return rows[row].entry == nil ? 24 : 30
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("SourceNavigatorRowView")
        if let rowView = tableView.makeView(withIdentifier: id, owner: nil) as? SourceNavigatorRowView {
            return rowView
        }
        let rowView = SourceNavigatorRowView()
        rowView.identifier = id
        return rowView
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .section(let title):
            let id = NSUserInterfaceItemIdentifier("SourceNavigatorGroup")
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SourceNavigatorGroupCell
                ?? SourceNavigatorGroupCell(identifier: id)
            cell.configure(title: title)
            return cell
        case .entry(let entry):
            let id = NSUserInterfaceItemIdentifier("SourceNavigatorRow")
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SourceNavigatorRowCell
                ?? SourceNavigatorRowCell(identifier: id)
            cell.configure(entry)
            return cell
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateFooter()
    }
}

private final class SourceNavigatorRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }

        let match = effectiveAppearance.bestMatch(from: [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua
        ])
        let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
        guard !isEmphasized, isDark else {
            super.drawSelection(in: dirtyRect)
            return
        }

        let pillRect = bounds.insetBy(dx: 6, dy: 1)
        guard pillRect.width > 0, pillRect.height > 0 else { return }

        // While the search field keeps keyboard focus, AppKit draws an unemphasized selection
        // that blends into the translucent dark popover. Use a warm-ink tint and clear edge,
        // strengthened under Increase Contrast.
        let isHighContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || match == .accessibilityHighContrastDarkAqua

        let path = NSBezierPath(roundedRect: pillRect, xRadius: Theme.cornerRadius, yRadius: Theme.cornerRadius)
        Theme.inkPrimary.withAlphaComponent(isHighContrast ? 0.20 : 0.12).setFill()
        path.fill()

        let strokeWidth: CGFloat = isHighContrast ? 1.5 : 1
        let borderInset = strokeWidth / 2
        let borderRect = pillRect.insetBy(dx: borderInset, dy: borderInset)
        let borderRadius = max(0, Theme.cornerRadius - borderInset)
        let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: borderRadius, yRadius: borderRadius)
        borderPath.lineWidth = strokeWidth
        Theme.inkPrimary.withAlphaComponent(isHighContrast ? 0.72 : 0.30).setStroke()
        borderPath.stroke()
    }
}

private final class SourceNavigatorGroupCell: NSTableCellView {
    private let heading = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.textColor = Theme.sidebarHeading
        heading.lineBreakMode = .byTruncatingTail
        heading.setAccessibilityElement(false)
        heading.translatesAutoresizingMaskIntoConstraints = false
        addSubview(heading)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            heading.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            heading.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    func configure(title: String) {
        heading.stringValue = title
        setAccessibilityLabel(title)
    }
}

private final class SourceNavigatorRowCell: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let rotationBadge = NSImageView()
    private let detailLabel = NSTextField(labelWithString: "")
    private let activeBadge = NSImageView()
    private var isActiveEntry = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        iconView.contentTintColor = Theme.inkSecondary
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 12.5)
        titleLabel.textColor = Theme.inkPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.allowsExpansionToolTips = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setAccessibilityElement(false)

        rotationBadge.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Rotating")
        rotationBadge.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        rotationBadge.contentTintColor = Theme.accentText
        rotationBadge.toolTip = "Automatic rotation uses this source"
        rotationBadge.setContentHuggingPriority(.required, for: .horizontal)

        detailLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        detailLabel.textColor = Theme.sidebarHeading
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        detailLabel.setAccessibilityElement(false)

        activeBadge.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Current source")
        activeBadge.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        activeBadge.contentTintColor = Theme.accentText
        activeBadge.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)

        let stack = NSStackView(views: [iconView, titleLabel, spacer, rotationBadge, detailLabel, activeBadge])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        textField = titleLabel

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use programmatic initialization") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        iconView.contentTintColor = emphasized ? .alternateSelectedControlTextColor : (isActiveEntry ? Theme.accentText : Theme.inkSecondary)
        titleLabel.textColor = emphasized ? .alternateSelectedControlTextColor : Theme.inkPrimary
        detailLabel.textColor = emphasized ? .alternateSelectedControlTextColor : Theme.sidebarHeading
        rotationBadge.contentTintColor = emphasized ? .alternateSelectedControlTextColor : Theme.accentText
        activeBadge.contentTintColor = emphasized ? .alternateSelectedControlTextColor : Theme.accentText
    }

    func configure(_ entry: SourceNavigatorEntry) {
        isActiveEntry = entry.isSelected
        iconView.image = NSImage(systemSymbolName: entry.symbolName, accessibilityDescription: nil)
        titleLabel.stringValue = entry.title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: entry.isSelected ? .medium : .regular)
        titleLabel.toolTip = entry.title
        detailLabel.stringValue = entry.detail
        rotationBadge.isHidden = !entry.isRotating
        activeBadge.isHidden = !entry.isSelected
        toolTip = entry.isExternal ? "\(entry.title) — \(entry.detail)" : "\(entry.title) (\(entry.groupTitle) · \(entry.detail))"
        setAccessibilityLabel(entry.accessibilityDescription)
        applyColors()
    }
}
