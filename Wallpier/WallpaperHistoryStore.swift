import CryptoKit
import Foundation
import ImageIO
import os.log

/// Owns every file the desktop or Undo depends on: rollback copies of external wallpapers, and copies of
/// remote originals taken out of purgeable ~/Library/Caches when they are set. Cleanup keeps only what
/// the saved assignments and bounded history reference, so this never grows into a second cache.
actor WallpaperHistoryStore {
    static let maximumSizeBytes: Int64 = 250 * 1_024 * 1_024
    nonisolated let root: URL
    private let limit: Int64
    private let files = FileManager()
    private let logger = Logger(subsystem: "com.parth.Wallpier", category: "History")

    init(root: URL? = nil, maximumSizeBytes: Int64 = WallpaperHistoryStore.maximumSizeBytes) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wallpier/Rollback", isDirectory: true)
        limit = maximumSizeBytes
    }

    /// An owned, verified copy of a cached remote original, under the same name, for the desktop to reference.
    /// Throws instead of ever returning the purgeable cache file. On failure only this call's own partial copy is removed.
    func retain(_ original: URL) throws -> URL {
        try Task.checkCancellation()
        let destination = root.appendingPathComponent(original.lastPathComponent)
        if Self.validImage(destination) { return destination }
        let partial = root.appendingPathComponent(".partial-\(UUID().uuidString)")
        do {
            // FileManager, not URL resource values: those are cached per URL instance and go stale.
            let size = try fileSize(original)
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            guard try ownedBytes() + size <= limit else { throw RetentionError.storageFull }
            // On APFS this is a clone: no extra space until the cache copy is evicted.
            try files.copyItem(at: original, to: partial)
            guard try fileSize(partial) == size, Self.validImage(partial) else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            // rename(2) replaces only a stale invalid file of this name; a directory there makes it fail, untouched.
            guard rename(partial.path, destination.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return destination
        } catch {
            try? files.removeItem(at: partial)
            logger.error("Could not retain \(original.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            if error is CancellationError || error is RetentionError { throw error }
            throw RetentionError.failed(error)
        }
    }

    func prepare(previous: DisplayAssignment, replacement: DisplayAssignment) -> HistoryEntry {
        var entry = HistoryEntry(previous: previous, replacement: replacement, timestamp: Date())
        let source = URL(fileURLWithPath: previous.imagePath)
        guard Self.validImage(source) else {
            entry.undoUnavailableReason = .previousFileUnavailable
            logger.notice("Previous wallpaper is unavailable: \(source.path, privacy: .public)")
            return entry
        }
        // Resolve symlinks before deciding ownership: an external symlink isn't owned storage.
        // Cached remote originals aren't owned either: Caches is purgeable.
        let resolved = source.resolvingSymlinksInPath()
        if isDirectChild(source, of: root) {
            if resolved.path != source.standardizedFileURL.path { entry.rollbackPath = resolved.path }
            return entry
        }
        do {
            entry.rollbackPath = try preserve(resolved).path
        } catch {
            logger.error("Could not preserve previous wallpaper: \(error.localizedDescription, privacy: .public)")
            entry.undoUnavailableReason = .preservationFailed
        }
        return entry
    }

    func undoAssignment(for entry: HistoryEntry) -> DisplayAssignment? {
        guard entry.undoUnavailableReason == nil else { return nil }
        let path = entry.rollbackPath ?? entry.previous.imagePath
        guard Self.validImage(URL(fileURLWithPath: path)) else { return nil }
        return DisplayAssignment(displayID: entry.previous.displayID, displayName: entry.previous.displayName,
                                 imagePath: path, scaling: entry.previous.scaling)
    }

    /// Called only after a successful state save, never against an uncommitted history snapshot.
    func cleanup(protectedPaths: Set<String>, stateStore: WallpaperStateStore? = nil) {
        if let stateStore {
            _ = stateStore.withCleanupAuthorization { savedPaths in
                removeUnprotectedFiles(protectedPaths: protectedPaths.union(savedPaths))
            }
        } else {
            removeUnprotectedFiles(protectedPaths: protectedPaths)
        }
    }

    private func removeUnprotectedFiles(protectedPaths: Set<String>) {
        let protected = Set(protectedPaths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        do {
            guard files.fileExists(atPath: root.path) else { return }
            for url in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
                guard isDirectChild(url, of: root),
                      !protected.contains(url.resolvingSymlinksInPath().path),
                      try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                try files.removeItem(at: url)
            }
        } catch { logger.error("Rollback cleanup failed: \(error.localizedDescription, privacy: .public)") }
    }

    private func preserve(_ source: URL) throws -> URL {
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, Int64(size) <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
        let hash = try Self.sha256(of: source)
        let ext = source.pathExtension.lowercased()
        let suffix = ext.isEmpty ? "img" : ext
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var destination = root.appendingPathComponent("rollback-\(hash).\(suffix)")
        if files.fileExists(atPath: destination.path) {
            if Self.validImage(destination), try Self.sha256(of: destination) == hash { return destination }
            destination = root.appendingPathComponent("rollback-\(hash)-\(UUID()).\(suffix)")
        }
        let bytes = try ownedBytes()
        guard bytes + Int64(size) <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
        try Task.checkCancellation()
        do {
            try files.copyItem(at: source, to: destination)
            // A source modified while copying must not produce a mislabeled snapshot.
            let copiedSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard bytes + Int64(copiedSize) <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
            guard Self.validImage(destination), try Self.sha256(of: destination) == hash else { throw CocoaError(.fileReadCorruptFile) }
            return destination
        } catch {
            // This fresh, unique destination has never been referenced by a desktop/history.
            try? files.removeItem(at: destination)
            throw error
        }
    }

    private func fileSize(_ url: URL) throws -> Int64 {
        (try files.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func ownedBytes() throws -> Int64 {
        try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey]).reduce(Int64(0)) { sum, url in
            sum + Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
    }

    /// Chunked, cancellable SHA-256 of a file, lowercase hex. Also checks pinned catalog originals.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let chunk = try handle.read(upToCount: 1_024 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func isDirectChild(_ url: URL, of directory: URL) -> Bool {
        url.resolvingSymlinksInPath().deletingLastPathComponent() == directory.resolvingSymlinksInPath()
    }

    private static func validImage(_ url: URL) -> Bool {
        guard FileManager.default.isReadableFile(atPath: url.path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceThumbnailMaxPixelSize: 32,
                                      kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }
}


/// A remote original could not be kept outside purgeable Caches, so the desktop was left unchanged.
enum RetentionError: LocalizedError {
    case storageFull
    case failed(Error)
    var errorDescription: String? {
        let reason: String
        switch self {
        case .storageFull: reason = "Its storage for active and Undo wallpapers is full."
        case .failed(let error): reason = error.localizedDescription
        }
        return "Wallpier couldn’t keep its own copy of this wallpaper, so the desktop was not changed. \(reason) Try again, or choose a different wallpaper."
    }
}
