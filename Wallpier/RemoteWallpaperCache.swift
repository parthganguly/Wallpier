import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum RemoteWallpaperCacheError: Error, LocalizedError {
    case invalidImage
    case capacityReached

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "The downloaded wallpaper was not a valid image."
        case .capacityReached:
            return "The wallpaper cache is full of saved assets, or this image exceeds its limit. Remove unused favorites or collection items and try again."
        }
    }
}

actor RemoteWallpaperCache {
    static let defaultMaximumSizeBytes: Int64 = 500 * 1_024 * 1_024

    private let fileManager: FileManager
    nonisolated let rootURL: URL
    private let maximumSizeBytes: Int64

    init(
        rootURL: URL? = nil,
        maximumSizeBytes: Int64 = RemoteWallpaperCache.defaultMaximumSizeBytes
    ) {
        let fileManager = FileManager()
        self.fileManager = fileManager
        self.maximumSizeBytes = maximumSizeBytes
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let cachesURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            self.rootURL = cachesURL
                .appendingPathComponent("Wallpier", isDirectory: true)
                .appendingPathComponent("Originals", isDirectory: true)
        }
    }

    nonisolated static func filename(for reference: WallpaperReference) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        func sanitized(_ value: String) -> String {
            String(value.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" })
        }

        let digest = SHA256.hash(data: Data(reference.originalURL.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let rawExtension = reference.originalURL.pathExtension.lowercased()
        let usefulExtension = rawExtension.isEmpty || rawExtension.count > 8 ? "img" : rawExtension
        return "\(sanitized(reference.providerIdentifier))-\(sanitized(reference.wallpaperID))-\(digest).\(usefulExtension)"
    }

    /// `accepting` adds a provider's own check (Openverse: the exact original); nil keeps the plain image check.
    func cachedURL(for reference: WallpaperReference, accepting: ((URL) -> Bool)? = nil) throws -> URL? {
        func valid(_ url: URL) -> Bool { Self.isValidImage(url) && (accepting?(url) ?? true) }
        for url in candidates(for: reference) where valid(url) {
            try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return url
        }
        return nil
    }

    /// The saved path when it is a direct child of the cache, then the file this reference would be installed as.
    private func candidates(for reference: WallpaperReference) -> [URL] {
        let canonical = rootURL.appendingPathComponent(Self.filename(for: reference), isDirectory: false)
        guard let path = reference.cachedLocalPath else { return [canonical] }
        let saved = URL(fileURLWithPath: path).standardizedFileURL
        guard saved != canonical, saved.deletingLastPathComponent() == rootURL.standardizedFileURL else { return [canonical] }
        if reference.requiresPortableCredit {
            // Recovered cache entries share the exact provider, work ID and original-URL digest.
            // A saved path from another image of the same dimensions cannot carry this image's credit.
            let stem = saved.deletingPathExtension()
            guard saved.pathExtension == canonical.pathExtension,
                  stem.deletingPathExtension().lastPathComponent == canonical.deletingPathExtension().lastPathComponent,
                  stem.pathExtension.hasPrefix("recovered-"),
                  UUID(uuidString: String(stem.pathExtension.dropFirst("recovered-".count))) != nil else { return [canonical] }
        }
        return [saved, canonical]
    }

    /// A private copy (an APFS clone where possible) of a cached original, for saving a copy elsewhere. Reading never
    /// touches the cache: no modification date changes, nothing is moved or removed, and no state records it. The clone,
    /// not the cache file, is what gets validated and written, so an eviction or replacement that runs at the same
    /// time can't change the bytes. The caller removes the returned file.
    func exportClone(for reference: WallpaperReference, accepting: ((URL) -> Bool)? = nil) -> URL? {
        for source in candidates(for: reference) where
            (try? source.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let clone = fileManager.temporaryDirectory
                .appendingPathComponent("wallpier-export-\(UUID().uuidString)", isDirectory: false)
                .appendingPathExtension(source.pathExtension)
            guard (try? fileManager.copyItem(at: source, to: clone)) != nil else { continue }
            if Self.isValidImage(clone), accepting?(clone) ?? true { return clone }
            try? fileManager.removeItem(at: clone)
        }
        return nil
    }

    func installDownloadedFile(
        _ temporaryURL: URL,
        for reference: WallpaperReference,
        protectedPaths: Set<String>,
        stateStore: WallpaperStateStore? = nil,
        accepting: ((URL) -> Bool)? = nil
    ) throws -> URL {
        defer { try? fileManager.removeItem(at: temporaryURL) }
        guard Self.isValidImage(temporaryURL) else {
            try? fileManager.removeItem(at: temporaryURL)
            throw RemoteWallpaperCacheError.invalidImage
        }

        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var destination = rootURL.appendingPathComponent(Self.filename(for: reference), isDirectory: false)
        if fileManager.fileExists(atPath: destination.path) {
            // A file that fails the provider's check is stale: leave it, install beside it.
            if Self.isValidImage(destination), accepting?(destination) ?? true {
                try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
                return destination
            }
            // Never replace bytes at a path the desktop may still reference.
            destination = destination.deletingPathExtension()
                .appendingPathExtension("recovered-\(UUID().uuidString)")
                .appendingPathExtension(reference.originalURL.pathExtension)
        }

        do {
            try fileManager.moveItem(at: temporaryURL, to: destination)
        } catch {
            try fileManager.copyItem(at: temporaryURL, to: destination)
            try? fileManager.removeItem(at: temporaryURL)
        }
        try fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)

        let protected = protectedPaths.union([destination.path])
        if let stateStore {
            _ = try stateStore.withCleanupAuthorization { savedPaths in
                try evictIfNeeded(protectedPaths: protected.union(savedPaths))
            }
        } else {
            _ = try evictIfNeeded(protectedPaths: protected)
        }
        let remaining = try fileManager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        let total = try remaining.reduce(Int64(0)) { sum, url in
            let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return sum + Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        guard total <= maximumSizeBytes else {
            try fileManager.removeItem(at: destination)
            throw RemoteWallpaperCacheError.capacityReached
        }
        return destination
    }

    static func isValidImage(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }

    @discardableResult
    func evictIfNeeded(protectedPaths: Set<String>) throws -> [URL] {
        guard fileManager.fileExists(atPath: rootURL.path) else { return [] }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .totalFileAllocatedSizeKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let urls = try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )
        var entries: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for url in urls {
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true else { continue }
            let size = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            total += size
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
        }

        guard total > maximumSizeBytes else { return [] }
        let protected = Set(protectedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var removed: [URL] = []
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > maximumSizeBytes else { break }
            guard !protected.contains(entry.url.standardizedFileURL.path) else { continue }
            try fileManager.removeItem(at: entry.url)
            total -= entry.size
            removed.append(entry.url)
        }
        return removed
    }
}

// MARK: - Saving a copy of an original

/// The image formats Wallpier will copy out, named by what the bytes are, never by a file name or URL.
enum OriginalKind: String, CaseIterable {
    case jpeg, png, heic, heif

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .heif: return "heif"
        }
    }

    /// Extensions that already say what these bytes are; a name keeping one of them is not renamed.
    var acceptedExtensions: Set<String> {
        switch self {
        case .jpeg: return ["jpg", "jpeg"]
        case .png: return ["png"]
        case .heic, .heif: return ["heic", "heif"]
        }
    }

    var contentTypes: [UTType] {
        switch self {
        case .jpeg: return [.jpeg]
        case .png: return [.png]
        case .heic, .heif: return [.heic, .heif]
        }
    }

    /// Formats a remote source may supply; local files may also be HEIC/HEIF.
    static let remote: Set<OriginalKind> = [.jpeg, .png]

    /// The format of a decodable image file, or nil for anything else (including a format not in `allowing`).
    static func detect(_ url: URL, allowing: Set<OriginalKind> = Set(OriginalKind.allCases)) -> OriginalKind? {
        guard RemoteWallpaperCache.isValidImage(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        let kind: OriginalKind
        switch identifier {
        case "public.jpeg": kind = .jpeg
        case "public.png": kind = .png
        case "public.heic": kind = .heic
        case "public.heif": kind = .heif
        default: return nil
        }
        return allowing.contains(kind) ? kind : nil
    }
}

enum OriginalExportError: Error, Equatable, LocalizedError {
    case destinationExists(name: String)
    case managedDestination
    case unsupportedDestination
    case cannotWrite(folder: String)
    case sourceUnavailable(name: String)
    case unsupportedImage(name: String)

    var errorDescription: String? {
        switch self {
        case .destinationExists(let name):
            return "A file named “\(name)” appeared in the meantime; nothing was replaced."
        case .managedDestination:
            return "Wallpier manages this folder. Choose another location."
        case .unsupportedDestination:
            return "This folder doesn’t support safe saving."
        case .cannotWrite(let folder):
            return "Wallpier couldn’t save the file to \(folder). Check folder permissions and available disk space, then try again."
        case .sourceUnavailable(let name):
            return "“\(name)” can’t be read, so it wasn’t copied."
        case .unsupportedImage(let name):
            return "“\(name)” isn’t an image Wallpier can copy."
        }
    }
}

/// Writes a validated original to a place the user chose: the exact bytes, never replacing anything silently.
enum OriginalExport {
    static let whereFromsKey = "com.apple.metadata:kMDItemWhereFroms"
    static let attributionKey = "com.parth.Wallpier.attribution"
    /// `RENAME_EXCL` from <sys/stdio.h>: rename fails with EEXIST rather than replacing the destination.
    private static let renameExcl: UInt32 = 0x4
    private static let maximumNameBytes = 200

    /// A file name for a saved copy: filesystem-unsafe characters replaced, no hidden-file dot, bounded length, and
    /// the extension of the actual image format (a name's own extension is kept only when it already fits the format).
    static func fileName(base: String, fallback: String, kind: OriginalKind, keepingExtension original: String? = nil) -> String {
        func clean(_ text: String) -> String {
            let unsafe = CharacterSet(charactersIn: "/:\0").union(.controlCharacters)
            let replaced = text.unicodeScalars.map { unsafe.contains($0) ? "-" : String($0) }.joined()
            var trimmed = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasPrefix(".") { trimmed.removeFirst() }
            return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let kept = original.map { $0.lowercased() }.flatMap { kind.acceptedExtensions.contains($0) ? $0 : nil }
        let ext = kept ?? kind.fileExtension
        var name = clean(base)
        if name.isEmpty || name == "Untitled" { name = clean(fallback) }
        if name.isEmpty { name = "Wallpaper" }
        while name.utf8.count + ext.utf8.count + 1 > maximumNameBytes { name.removeLast() }
        return "\(name).\(ext)"
    }

    /// A local file that may be copied: a regular file (after resolving links) that decodes as a supported image.
    /// Read-only; the file is never modified.
    static func inspectLocal(_ url: URL) throws -> (file: URL, kind: OriginalKind) {
        let name = url.lastPathComponent
        let resolved = url.resolvingSymlinksInPath()
        guard (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              FileManager.default.isReadableFile(atPath: resolved.path) else { throw OriginalExportError.sourceUnavailable(name: name) }
        guard SupportedWallpaperFiles.isSupported(url), let kind = OriginalKind.detect(resolved) else {
            throw OriginalExportError.unsupportedImage(name: name)
        }
        return (resolved, kind)
    }

    /// Keep the full image filename so two formats of the same work can share a destination folder.
    static func creditURL(for image: URL) -> URL {
        image.deletingLastPathComponent()
            .appendingPathComponent("\(image.lastPathComponent).credit.txt", isDirectory: false)
    }

    /// A short, human-readable credit that travels with the image wherever the pair is copied, mailed or uploaded.
    /// Only the source's public record is written: no local paths, account or dates. The digest lets a bare,
    /// renamed copy of the unmodified image be matched back to this credit.
    static func creditText(_ attribution: [String: String], fileName: String, sha256: String) -> String {
        let a = attribution
        func joined(_ parts: String?...) -> String? {
            let kept = parts.compactMap { $0 }.filter { !$0.isEmpty }
            return kept.isEmpty ? nil : kept.joined(separator: " — ")
        }
        let lines: [String?] = [
            a["title"],
            a["credit"].map { "Credit: \($0)" },
            a["creator"].map { "Creator: \($0)" },
            joined(a["source"], a["sourcePage"]).map { "Source: \($0)" },
            joined(a["license"], a["licenseURL"]).map { "License: \($0)" },
            a["rightsNotice"],
            a["originalURL"].map { "Original: \($0)" },
            "",
            "File: \(fileName)",
            "SHA-256: \(sha256)"
        ]
        return lines.compactMap { $0 }.joined(separator: "\n") + "\n"
    }

    /// Check the panel choice, then check it again immediately before creating the staging file. With a credit file,
    /// its name must be free too, so the pair is saved together or not at all.
    static func checkedDestination(_ destination: URL, protectedRoots: [URL], creditFile: Bool = false) throws -> URL {
        guard destination.isFileURL else { throw OriginalExportError.unsupportedDestination }
        let directory = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let directoryPath = directory.path
        for root in protectedRoots {
            let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
            if directoryPath == rootPath || directoryPath.hasPrefix(rootPath + "/") {
                throw OriginalExportError.managedDestination
            }
        }
        guard let volume = try? directory.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey]), volume.isDirectory == true else {
            throw OriginalExportError.cannotWrite(folder: directory.lastPathComponent)
        }
        guard volume.volumeIsLocal != false else { throw OriginalExportError.unsupportedDestination }
        let checked = directory.appendingPathComponent(destination.lastPathComponent, isDirectory: false)
        var existing = stat()
        guard lstat(checked.path, &existing) != 0 else { throw OriginalExportError.destinationExists(name: checked.lastPathComponent) }
        let credit = creditURL(for: checked)
        guard !creditFile || lstat(credit.path, &existing) != 0 else { throw OriginalExportError.destinationExists(name: credit.lastPathComponent) }
        return checked
    }

    /// Freezes the local bytes before opening the panel, as for a cache export. The private copy is validated and saved.
    static func snapshotLocal(_ url: URL) throws -> (file: URL, kind: OriginalKind) {
        let local = try inspectLocal(url)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("wallpier-export-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: local.file, to: copy)
            try Task.checkCancellation()
            guard let kind = OriginalKind.detect(copy) else { throw OriginalExportError.unsupportedImage(name: url.lastPathComponent) }
            return (copy, kind)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// Stages and labels the bytes beside the destination, then exclusively publishes the new file. With `creditFile`
    /// and an attribution, a plain-text credit is staged too and published first; if the image then can't be
    /// published, the credit is withdrawn, so a failed or cancelled save leaves neither file.
    @discardableResult
    static func write(_ source: URL, to choice: URL, protectedRoots: [URL] = [],
                      whereFroms: [String] = [], attribution optionalFields: [String: String] = [:], creditFile: Bool = false,
                      requiredCredit: ImageAttribution? = nil) throws -> URL {
        try Task.checkCancellation()
        let attribution = requiredCredit?.exportFields ?? optionalFields
        let origins = requiredCredit.map { [$0.original.absoluteString, $0.page.absoluteString, $0.deed.absoluteString] } ?? whereFroms
        let withCredit = requiredCredit != nil || (creditFile && !attribution.isEmpty)
        let destination = try checkedDestination(choice, protectedRoots: protectedRoots, creditFile: withCredit)
        let directory = destination.deletingLastPathComponent()
        let failure = OriginalExportError.cannotWrite(folder: directory.lastPathComponent)
        let collision = OriginalExportError.destinationExists(name: destination.lastPathComponent)
        let part = directory.appendingPathComponent(".wallpier-\(UUID().uuidString).part", isDirectory: false)
        let creditPart = directory.appendingPathComponent(".wallpier-\(UUID().uuidString).part", isDirectory: false)
        let creditDestination = creditURL(for: destination)
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW)
        guard copyfile(source.path, part.path, nil, flags) == 0 else {
            if errno == EEXIST { throw collision }
            try? FileManager.default.removeItem(at: part)
            throw failure
        }
        defer {
            try? FileManager.default.removeItem(at: part)
            try? FileManager.default.removeItem(at: creditPart)
        }
        guard let size = fileSize(source), size > 0, fileSize(part) == size else { throw failure }
        do {
            if !origins.isEmpty { try setAttribute(whereFromsKey, value: origins, at: part) }
            if !attribution.isEmpty { try setAttribute(attributionKey, value: attribution, at: part) }
        } catch { throw failure }
        guard synchronized(part) else { throw failure }
        var creditIdentity = stat()
        if withCredit {
            // The digest is of the staged bytes that are about to be published, which are the source's exact bytes.
            let digest: String
            do { digest = try WallpaperHistoryStore.sha256(of: part) } catch let error as CancellationError { throw error } catch { throw failure }
            let text = creditText(attribution, fileName: destination.lastPathComponent, sha256: digest)
            do { try Data(text.utf8).write(to: creditPart, options: .withoutOverwriting) } catch { throw failure }
            guard synchronized(creditPart), lstat(creditPart.path, &creditIdentity) == 0 else { throw failure }
        }
        try Task.checkCancellation()
        if withCredit { try publish(creditPart, to: creditDestination, failure: failure) }
        do { try publish(part, to: destination, failure: failure) } catch {
            var current = stat()
            if withCredit, lstat(creditDestination.path, &current) == 0,
               current.st_dev == creditIdentity.st_dev, current.st_ino == creditIdentity.st_ino {
                unlink(creditDestination.path)
            }
            throw error
        }
        return destination
    }

    /// Moves a staged file into place without ever replacing what is there.
    private static func publish(_ part: URL, to destination: URL, failure: OriginalExportError) throws {
        guard renamex_np(part.path, destination.path, renameExcl) != 0 else { return }
        switch errno {
        case EEXIST: throw OriginalExportError.destinationExists(name: destination.lastPathComponent)
        case ENOTSUP, EXDEV: throw OriginalExportError.unsupportedDestination
        default: throw failure
        }
    }

    private static func synchronized(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return fsync(descriptor) == 0
    }

    private static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// Stores a binary property list under an extended attribute name.
    static func setAttribute(_ name: String, value: Any, at url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        let result = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
