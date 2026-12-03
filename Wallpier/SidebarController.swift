import AppKit

enum SidebarItem: Equatable {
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
