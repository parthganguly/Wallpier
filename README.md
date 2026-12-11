# Wallpier

Wallpier is a native macOS wallpaper browser and setter built with Swift and AppKit. Browse local files and artwork sources in Print Room, save selections to favorites or collections, preview the composition for a display, and set or rotate wallpapers with Undo.

## What you can do

- Browse local images, search artwork sources, explore an artist’s works, or jump to a source or collection with Command-K. Some catalogues provide official links for browsing.
- Choose **Explore → Search Across Sources** to find artwork by title, creator or subject. Use **Sources** to choose up to three catalogues for the next search, or **Themes** for curated starting points. **Wallpaper-ready only** limits the gallery to eligible works.
- Preview the selected display’s shape with Fit, Fill or Center. Crop proofing uses a verified original when available.
- Apply a wallpaper per display, rotate from a local folder or collection, and undo supported changes. Eligible downloaded originals are retained while needed for active wallpaper or history.
- Export eligible originals. Verified CC BY 4.0 exports include a companion credit file.
- Use iNaturalist’s verified CC BY 4.0 filter for additional nature photographs. These originals can be set or saved manually. Automatic rotation skips them.

## Requirements

The deployment target is **macOS 12 Monterey** with Swift 5 language mode. The app builds for Intel and Apple silicon. Local development evidence covers Intel macOS Ventura 13.7.8 with Xcode 15.2. The reviewed CI list covers state recovery, provider rules, artwork search, artwork retention and mocked wallpaper changes. Hosted checks run on Intel and Apple silicon macOS 15. Separate disposable Release sessions exercise selected provider journeys with live media. See [CONTRIBUTING.md](CONTRIBUTING.md) for physical desktop and operating-system qualification.

## Build from source

1. Open `Wallpier.xcodeproj` in Xcode 15.2 or a compatible newer version.
2. Select the shared **Wallpier** scheme and **My Mac**.
3. Build and run. Choose a local signing configuration if Xcode requests one.

To compile a Debug build without a signing identity:

~~~sh
xcodebuild -project Wallpier.xcodeproj -scheme Wallpier \
  -configuration Debug -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
~~~

The three offline catalogue snapshots are checked in. A normal build does not need to fetch or regenerate them. Maintainers can use `Scripts/package-test-build.sh` to produce a universal ad-hoc test archive and `Scripts/audit-release-app.sh` to inspect the extracted app. Public executable distribution has a separate Developer ID, notarization and Gatekeeper workflow.

## Recovery, upgrades and rollback

Wallpier stores settings, favorites, collections, history and retained artwork in your user Library. If its recovery copies need attention, you may be able to open a readable library with saving, wallpaper changes and rotation paused. The recovery dialog shows the choices available for those files. Restore, Repair Recovery Copies and Start Fresh require confirmation. Wallpier keeps the original bytes and offers access to saved files in Finder when a file cannot safely be replaced.

If a wallpaper change succeeds and its history cannot be saved, the wallpaper stays applied. Use **Retry Save** when available. Undo for an unsaved wallpaper change may still be available in the current session. Quitting gives an eligible save one more try and asks before discarding unsaved changes. Wallpier pauses automatic rotation while saving is blocked.

Artwork cleanup can pause when Wallpier cannot read a set-aside recovery file. Wallpier identifies the file and folder. Back up that file and any artwork you want to keep before moving it to a safe folder. Quit Wallpier before moving files and reopen it when you are ready.

Before downgrading, quit Wallpier and back up your saved state, recovery copies and retained artwork. Use a matching app and state backup to restore an older installation. Run only one Wallpier version against a library at a time. Older copies can discard newer provider and attribution fields and may delete artwork referenced only by recovery copies. Wallpier’s current writer checks apply to builds that use its locking protocol.

## Code, artwork and data

Wallpier’s original code and app icon are available under the [MIT License](LICENSE). The [third-party notices](THIRD_PARTY_NOTICES.md) identify the bundled catalogue snapshots and their terms. Remote artwork keeps its own attribution and licence. Wallpier shows the provider and available rights on the artwork record.
