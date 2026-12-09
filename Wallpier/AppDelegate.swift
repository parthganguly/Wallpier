import AppKit

@MainActor
final class StateRecoveryCoordinator {
    enum LaunchDecision { case launch(WallpaperState), quit }

    private enum Choice {
        case keepViewing, restore(WallpaperStateStore.RecoverySource), startFresh, repairBackup, showFolder, quit

        var title: String {
            switch self {
            case .keepViewing: return "Open Without Saving"
            case .restore(.previous): return "Restore Previous Save…"
            case .restore(.migration): return "Restore Pre-Upgrade Copy…"
            case .restore(.staged): return "Restore Interrupted Save’s Backup…"
            case .startFresh: return "Start Fresh…"
            case .repairBackup: return "Repair Recovery Copies…"
            case .showFolder: return "Show Saved Files and Quit"
            case .quit: return "Quit Wallpier"
            }
        }

        var change: WallpaperStateStore.RecoveryAction? {
            switch self {
            case .restore(let source): return .restore(source)
            case .startFresh: return .startFresh
            case .repairBackup: return .repairBackup
            case .keepViewing, .showFolder, .quit: return nil
            }
        }

        var confirmation: (title: String, detail: String, action: String)? {
            switch self {
            case .restore(.previous):
                return ("Restore the previous save?", "Wallpier will reopen your library and settings from its previous save. It keeps the current files for recovery.", "Restore Previous Save")
            case .restore(.migration):
                return ("Restore the pre-upgrade copy?", "Wallpier will reopen your library and settings from before the upgrade. It keeps the current files for recovery.", "Restore Pre-Upgrade Copy")
            case .restore(.staged):
                return ("Restore the backup from an interrupted save?", "Wallpier will reopen your library and settings from before that save. It keeps the current files for recovery.", "Restore Backup")
            case .startFresh:
                return ("Start with an empty library?", "Wallpier will open with default settings and an empty library. It keeps the current files for recovery.", "Start Fresh")
            case .repairBackup:
                return ("Repair the recovery copies?", "Wallpier will keep your current library and settings, set the existing recovery files aside, and save fresh recovery copies.", "Repair Recovery Copies")
            case .keepViewing, .showFolder, .quit: return nil
            }
        }
    }

    private let present: @MainActor (NSAlert) -> NSApplication.ModalResponse
    private let showFolder: @MainActor (URL) -> Void

    convenience init() {
        self.init(present: { alert in
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal()
        }, showFolder: { NSWorkspace.shared.open($0) })
    }

    init(present: @escaping @MainActor (NSAlert) -> NSApplication.ModalResponse,
         showFolder: @escaping @MainActor (URL) -> Void) {
        self.present = present
        self.showFolder = showFolder
    }

    func resolveLaunchState(for store: WallpaperStateStore) -> LaunchDecision {
        let readableState = try? store.loadForLaunch()
        if let readableState, store.persistenceIssue == nil { return .launch(readableState) }

        while true {
            let plan = try? store.inspectRecovery()
            var choices: [Choice] = readableState == nil ? [.quit] : [.keepViewing]
            if let plan {
                if readableState == nil {
                    choices += plan.sources.map { .restore($0) }
                    if plan.canStartFresh { choices.append(.startFresh) }
                } else if plan.canRepairBackup { choices.append(.repairBackup) }
            }
            choices.append(.showFolder)
            if readableState != nil { choices.append(.quit) }

            let alert = NSAlert()
            alert.alertStyle = .warning
            if readableState != nil {
                let canRepairBackup = plan?.canRepairBackup == true
                alert.messageText = canRepairBackup
                    ? "Wallpier’s recovery copies need repair"
                    : "Wallpier couldn’t verify its recovery copies"
                alert.informativeText = canRepairBackup
                    ? "You can open your saved library without saving, or repair the recovery copies now. Saving, wallpaper changes, and automatic rotation stay paused until the recovery copies are repaired."
                    : "You can open your saved library without saving. Saving, wallpaper changes, and automatic rotation stay paused until the saved files are checked."
            } else {
                let hasRestore = plan?.sources.isEmpty == false
                let hasStartFresh = plan?.canStartFresh == true
                alert.messageText = "Wallpier couldn’t open your saved library"
                switch (hasRestore, hasStartFresh) {
                case (true, true):
                    alert.informativeText = "Choose a verified recovery copy or start with an empty library. Wallpier will keep your current files for recovery."
                case (true, false):
                    alert.informativeText = "Choose a verified recovery copy to reopen your library. Wallpier will keep your current files for recovery."
                case (false, true):
                    alert.informativeText = "No verified recovery copy is available. You can start with an empty library, and Wallpier will keep your current files for recovery."
                case (false, false):
                    alert.informativeText = "Wallpier kept your saved files. Try opening them with a newer version of Wallpier, or show the saved files in Finder."
                }
            }
            for choice in choices { alert.addButton(withTitle: choice.title) }
            alert.buttons.first?.keyEquivalent = "\r"
            if readableState != nil { alert.buttons.last?.keyEquivalent = "\u{1b}" }

            let index = present(alert).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard choices.indices.contains(index) else { return .quit }
            switch choices[index] {
            case .keepViewing:
                return readableState.map(LaunchDecision.launch) ?? .quit
            case .showFolder:
                showFolder(store.stateURL.deletingLastPathComponent())
                return .quit
            case .quit:
                return .quit
            case let choice:
                guard let plan, let action = choice.change, let text = choice.confirmation else { return .quit }
                let confirm = NSAlert()
                confirm.alertStyle = .warning
                confirm.messageText = text.title
                confirm.informativeText = text.detail
                confirm.addButton(withTitle: "Cancel").keyEquivalent = "\r"
                let actionButton = confirm.addButton(withTitle: text.action)
                actionButton.keyEquivalent = ""
                actionButton.hasDestructiveAction = true
                guard present(confirm) == .alertSecondButtonReturn else { continue }
                do { return .launch(try store.recover(action, using: plan)) }
                catch {
                    let failure = NSAlert()
                    failure.alertStyle = .warning
                    failure.messageText = "Wallpier couldn’t complete recovery"
                    failure.informativeText = "Wallpier didn’t finish updating your library. Reopen Wallpier to check your saved files again, or show the saved files in Finder."
                    failure.addButton(withTitle: "Quit Wallpier").keyEquivalent = "\r"
                    failure.addButton(withTitle: "Show Saved Files and Quit").keyEquivalent = ""
                    if present(failure) == .alertSecondButtonReturn {
                        showFolder(store.stateURL.deletingLastPathComponent())
                    }
                    return .quit
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted unit tests exercise injected providers without launching live discovery.
        guard NSClassFromString("XCTestCase") == nil,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        NSApp.setActivationPolicy(.regular)

        let store = WallpaperStateStore()
        let coordinator = StateRecoveryCoordinator()
        guard case .launch(let initialState) = coordinator.resolveLaunchState(for: store) else {
            NSApp.terminate(nil)
            return
        }
        let windowController = MainWindowController(stateStore: store, loadedState: initialState)
        mainWindowController = windowController
        configureMainMenu(for: windowController)
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Command-Q and closing the last window both end here; unsaved state asks first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mainWindowController?.confirmQuit() == false ? .terminateCancel : .terminateNow
    }

    // Hosted tests open their own windows; only closing the real main window quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        mainWindowController != nil
    }

    /// The standard About panel with the app icon, and credits that name the sources and keep Openverse's acknowledgement.
    @objc func showAboutPanel(_ sender: Any?) {
        let sources = RemoteProviderID.allCases.map(\.displayName).joined(separator: ", ")
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.paragraphSpacing = 6
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        let credits = NSAttributedString(string: "Browses \(sources). Each work shows its credit and license as its source reports them.\n"
                                         + "Powered by Openverse; not endorsed by Openverse.\n"
                                         + FlickrFeedAdapter.attributionNotice + "\n"
                                         + "Flickr feed metadata stays in memory. Wallpier filters it on your Mac and opens work links in your browser.",
                                         attributes: attributes)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Wallpier", .credits: credits])
    }

    // Internal so activated-app tests dispatch keys through the production menu bar.
    func configureMainMenu(for controller: MainWindowController) {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        appMenu.addItem(withTitle: "About Wallpier", action: #selector(showAboutPanel(_:)), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        let servicesMenu = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = servicesMenu
        appMenu.addItem(servicesItem)
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Wallpier", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Wallpier", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            mainMenu.addItem(item)
            return menu
        }
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = controller
            item.tag = tag
            return item
        }

        let fileMenu = submenu("File")
        add(fileMenu, "Choose Folder…", #selector(MainWindowController.chooseFolder(_:)), "o")
        add(fileMenu, "Choose Image…", #selector(MainWindowController.chooseImage(_:)), "o", [.command, .option])   // ⇧⌘O is Open on Wallhaven.
        add(fileMenu, "New Collection…", #selector(MainWindowController.createCollection(_:)), "n", [.command, .shift])
        add(fileMenu, "Rename Collection…", #selector(MainWindowController.renameCollection(_:)))
        add(fileMenu, "Delete Collection…", #selector(MainWindowController.deleteCollection(_:)))
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = submenu("Edit")
        // Nil-targeted, so the focused text field or the window's library Undo answers first.
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let viewMenu = submenu("View")
        add(viewMenu, "Hide Sidebar", #selector(MainWindowController.toggleSidebar(_:)), "s", [.command, .control])
        viewMenu.addItem(.separator())
        add(viewMenu, "Go to Source…", #selector(MainWindowController.showSourceNavigator(_:)), "k")
        add(viewMenu, "Search Across Sources…", #selector(MainWindowController.showArtworkSearch(_:)))
        add(viewMenu, "Discover", #selector(MainWindowController.showDiscover(_:)), "1")
        // All eleven sources, grouped as in the sidebar, each by its full name.
        let sources = NSMenu(title: "Discover Sources")
        let sourceItem = NSMenuItem(title: sources.title, action: nil, keyEquivalent: "")
        sourceItem.submenu = sources
        viewMenu.addItem(sourceItem)
        for (index, group) in SourceNavigation.groups.enumerated() {
            if index > 0 { sources.addItem(.separator()) }
            sources.addItem(NSMenuItem(title: group.title, action: nil, keyEquivalent: ""))   // A heading: no action, so it stays disabled.
            for source in group.providers {
                switch source {
                case .wallhaven: add(sources, source.displayName, #selector(MainWindowController.showWallhaven(_:)))
                case .openverse: add(sources, source.displayName, #selector(MainWindowController.showOpenverse(_:)))
                case .cma: add(sources, source.displayName, #selector(MainWindowController.showCMA(_:)))
                default: add(sources, source.displayName, #selector(MainWindowController.showCatalog(_:))).representedObject = source.rawValue
                }
            }
        }
        // External sites open in the browser; Wallpier never fetches them.
        let websites = NSMenu(title: "Browse Art Websites")
        let websitesItem = NSMenuItem(title: websites.title, action: nil, keyEquivalent: "")
        websitesItem.submenu = websites
        viewMenu.addItem(websitesItem)
        for group in SourceNavigation.websiteGroups {
            let groupMenu = NSMenu(title: group.title)
            let groupItem = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            groupItem.submenu = groupMenu
            websites.addItem(groupItem)
            for site in group.sites {
                add(groupMenu, site.name + " (Opens in Browser)", #selector(MainWindowController.openWebsite(_:))).representedObject = site.url
            }
        }
        add(viewMenu, "Folder", #selector(MainWindowController.showLocal(_:)), "2")
        add(viewMenu, "Favorites", #selector(MainWindowController.showFavorites(_:)), "3")
        add(viewMenu, "Collections", #selector(MainWindowController.showCollections(_:)), "4")
        viewMenu.addItem(.separator())
        add(viewMenu, "Preview on Desktop", #selector(MainWindowController.toggleViewer(_:)), "y")
        add(viewMenu, "Show Crop Proofing", #selector(MainWindowController.toggleCropBleed(_:)))
        add(viewMenu, "Cycle Scaling Mode", #selector(MainWindowController.cycleScalingMode(_:)))
        add(viewMenu, "Larger Thumbnails", #selector(MainWindowController.makeThumbnailsLarger(_:)), "+")
        add(viewMenu, "Smaller Thumbnails", #selector(MainWindowController.makeThumbnailsSmaller(_:)), "-")
        viewMenu.addItem(.separator())
        add(viewMenu, "Search Wallhaven", #selector(MainWindowController.focusSearch(_:)), "f")

        let wallpaperMenu = submenu("Wallpaper")
        add(wallpaperMenu, "Set Wallpaper", #selector(MainWindowController.setWallpaper(_:)), "\r")
        add(wallpaperMenu, "Undo Wallpaper Change", #selector(MainWindowController.undoWallpaperChange(_:)))
        // Saves a copy of the selected original; the title becomes “Save a Copy…” for a local file.
        add(wallpaperMenu, "Download Original…", #selector(MainWindowController.downloadOriginal(_:)), "s", [.command, .shift])
        add(wallpaperMenu, "Cancel Download", #selector(MainWindowController.cancelDownload(_:)), ".")
        add(wallpaperMenu, "Show Saved Copy in Finder", #selector(MainWindowController.revealLastDownload(_:)))
        wallpaperMenu.addItem(.separator())
        add(wallpaperMenu, "Previous Wallpaper", #selector(MainWindowController.previousWallpaper(_:)), "[")
        add(wallpaperMenu, "Next Wallpaper", #selector(MainWindowController.nextWallpaper(_:)), "]")
        wallpaperMenu.addItem(.separator())
        add(wallpaperMenu, "Add to Favorites", #selector(MainWindowController.toggleFavorite(_:)), "d")
        let collections = wallpaperMenu.addItem(withTitle: "Add to Collection", action: nil, keyEquivalent: "")
        collections.submenu = NSMenu(title: "Add to Collection")
        collections.submenu?.delegate = controller
        add(wallpaperMenu, "Remove from Collection", #selector(MainWindowController.removeSelected(_:)), "\u{8}")
        // No key equivalents: Return, Space, Esc and the bracket keys keep their meanings.
        add(wallpaperMenu, "More by Creator", #selector(MainWindowController.showCreator(_:)))
        add(wallpaperMenu, "More Like This", #selector(MainWindowController.showSimilarWorks(_:)))
        add(wallpaperMenu, "Explore This Collection…", #selector(MainWindowController.showExploreCollection(_:)))
        add(wallpaperMenu, "Open on Wallhaven", #selector(MainWindowController.openSourcePage(_:)), "o", [.command, .shift])
        add(wallpaperMenu, "View License", #selector(MainWindowController.openLicense(_:)))
        wallpaperMenu.addItem(.separator())
        let rotation = wallpaperMenu.addItem(withTitle: "Automatic Rotation", action: nil, keyEquivalent: "")
        let rotationMenu = NSMenu(title: "Automatic Rotation")
        rotation.submenu = rotationMenu
        for (index, title) in ["Never", "Every 15 Minutes", "Every Hour", "Every Day"].enumerated() {
            add(rotationMenu, title, #selector(MainWindowController.setRotationInterval(_:)), tag: index)
        }
        rotationMenu.addItem(.separator())
        add(rotationMenu, "Shuffle", #selector(MainWindowController.toggleShuffle(_:)))
        rotationMenu.addItem(.separator())
        add(rotationMenu, "Rotation Settings…", #selector(MainWindowController.showRotationSettings(_:)), "r", [.command, .option])

        let windowMenu = NSMenu(title: "Window")
        let windowMenuItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu

        let helpMenu = NSMenu(title: "Help")
        let helpMenuItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        let help = helpMenu.addItem(
            withTitle: "Wallpier Help",
            action: #selector(MainWindowController.showHelp(_:)),
            keyEquivalent: "?"
        )
        help.keyEquivalentModifierMask = [.command, .shift]
        help.target = controller

        NSApp.mainMenu = mainMenu
    }
}

@main
enum WallpierApplication {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}
