import Darwin
import Foundation
import os.log

final class WallpaperStateStore {
    enum StateFileError: LocalizedError {
        case missingPrimary, changed, nonRegularFile, differentMigrationBackup, requiresLoad, unrecognizedContent

        var errorDescription: String? {
            switch self {
            case .missingPrimary: return "The main state file is missing and a recovery copy exists."
            case .changed: return "The state or a recovery file changed since Wallpier opened it."
            case .nonRegularFile: return "A state or recovery path does not contain a regular file."
            case .differentMigrationBackup: return "An existing upgrade backup belongs to a different state file."
            case .unrecognizedContent: return "This version of Wallpier cannot preserve all the information in the saved file."
            case .requiresLoad: return "The existing state must be read successfully before it can be updated."
            }
        }
    }

    private struct Files: Equatable {
        var primary: Data?
        var previous: Data?
        var migration: Data?
    }

    private struct Header: Decodable { let version: Int? }

    private let writePrimary: (Data, URL) throws -> Void
    private let fileManager: FileManager
    let stateURL: URL
    var previousURL: URL { stateURL.deletingPathExtension().appendingPathExtension("previous.json") }
    var migrationURL: URL { stateURL.deletingPathExtension().appendingPathExtension("before-v2.json") }
    private let logger = Logger(subsystem: "com.parth.Wallpier", category: "State")
    private let lock = NSLock()
    private var expected: Files?
    private var refusedLoad = false
    private var primaryPaths = Set<String>()
    private var previousPaths = Set<String>()
    private var migrationPaths = Set<String>()
    private var needsMigrationBackup = false

    init(fileManager: FileManager = .default, stateURL: URL? = nil,
         writePrimary: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.writePrimary = writePrimary
        self.fileManager = fileManager
        if let stateURL {
            self.stateURL = stateURL
        } else {
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.stateURL = support.appendingPathComponent("Wallpier", isDirectory: true)
                .appendingPathComponent("state.json")
        }
    }

    /// Owned originals needed to reopen an earlier snapshot must survive normal cache/history cleanup.
    var recoveryProtectedPaths: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return primaryPaths.union(previousPaths).union(migrationPaths)
    }

    /// The real app calls this before creating a window controller, scheduling rotation, or restoring a gallery.
    func loadForLaunch() throws -> WallpaperState {
        lock.lock()
        defer { lock.unlock() }
        refusedLoad = true
        let files = try readFiles()
        guard files.primary != nil || (files.previous == nil && files.migration == nil) else {
            throw StateFileError.missingPrimary
        }
        let state = try files.primary.map(decode) ?? WallpaperState()
        previousPaths = try files.previous.map { try decode($0).protectedCachePaths } ?? []
        migrationPaths = try files.migration.map { try decode($0).protectedCachePaths } ?? []
        needsMigrationBackup = try files.primary.map {
            (try JSONDecoder().decode(Header.self, from: $0).version ?? 1) < WallpaperState.currentVersion
        } ?? false
        primaryPaths = state.protectedCachePaths
        expected = files
        refusedLoad = false
        return state
    }

    /// Injected controllers and existing callers can inspect defaults after a failed read. Writes remain closed.
    func load() -> WallpaperState {
        do { return try loadForLaunch() }
        catch {
            logger.error("Could not load saved state: \(error.localizedDescription, privacy: .public)")
            return WallpaperState()
        }
    }

    @discardableResult
    func save(_ state: WallpaperState) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !refusedLoad else { return false }
        do {
            try fileManager.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Companion builds use the same stable lock inode across atomic primary-file replacements.
            let fd = try openFile(stateURL.appendingPathExtension("lock"), flags: O_RDWR | O_CREAT)
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw posixError() }
            defer { flock(fd, LOCK_UN) }

            var files = try readFiles()
            if let expected {
                guard files == expected else { throw StateFileError.changed }
            } else if files.primary != nil || files.previous != nil || files.migration != nil {
                throw StateFileError.requiresLoad
            }

            let data = try encode(state)
            guard data != files.primary else { return true }
            if let original = files.primary {
                if needsMigrationBackup {
                    if let old = files.migration, old != original { throw StateFileError.differentMigrationBackup }
                    if files.migration == nil {
                        try writeBackup(original, to: migrationURL)
                        files.migration = original
                        migrationPaths = primaryPaths
                        expected = files
                    }
                }
                if files.previous != original {
                    try writeBackup(original, to: previousURL)
                    files.previous = original
                    previousPaths = primaryPaths
                    expected = files
                }
            }
            try writePrimary(data, stateURL)
            files.primary = data
            primaryPaths = state.protectedCachePaths
            needsMigrationBackup = false
            expected = files
            return true
        } catch {
            logger.error("Could not save state: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// mkstemp creates a private (0600) file. Publish it only after its complete contents reach the filesystem.
    private func writeBackup(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        var template = Array(directory.appendingPathComponent(".wallpier-state-XXXXXX").path.utf8CString)
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw posixError() }
        let temporary = String(cString: template)
        defer { unlink(temporary) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temporary, url.path) == 0 else { throw posixError() }
    }

    private func decode(_ data: Data) throws -> WallpaperState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(WallpaperState.self, from: data)
        let encoded = try encode(state)
        if encoded == data { return state }
        // Older code also added fields without bumping v2. Codable ignores unknown keys and some search
        // options intentionally decode to defaults. A read used for rewriting must preserve actual input.
        guard var input = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let output = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw StateFileError.unrecognizedContent
        }
        input.removeValue(forKey: "version") // Checked by the decoder. Upgrades intentionally change this key.
        guard Self.preserves(input, in: output) else { throw StateFileError.unrecognizedContent }
        return state
    }

    private func encode(_ state: WallpaperState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(state)
    }

    /// Migrating an older record can supply new fields. Every meaningful original field must survive.
    private static func preserves(_ input: Any, in output: Any, key: String? = nil) -> Bool {
        if input is NSNull { return true } // Present-but-null optionals decode as absent, like a missing key.
        if let before = input as? [String: Any], let after = output as? [String: Any] {
            return before.allSatisfy { name, value in
                guard let encoded = after[name] else { return value is NSNull }
                return preserves(value, in: encoded, key: name)
            }
        }
        if let before = input as? [Any], let after = output as? [Any] {
            return before.count == after.count && zip(before, after).allSatisfy { preserves($0, in: $1) }
        }
        if let before = input as? NSNumber, let after = output as? NSNumber {
            return CFGetTypeID(before) == CFGetTypeID(after) && before == after
        }
        guard let before = input as? String, let after = output as? String else { return false }
        if before == after { return true }
        if ["id", "selectedCollectionID", "activeRotationCollectionID"].contains(key),
           let uuid = UUID(uuidString: before) { return uuid == UUID(uuidString: after) }
        if key == "timestamp" {
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: before) { return date == formatter.date(from: after) }
        }
        return false
    }

    private func readFiles() throws -> Files {
        try Files(primary: read(stateURL), previous: read(previousURL), migration: read(migrationURL))
    }

    private func read(_ url: URL) throws -> Data? {
        let fd: Int32
        do { fd = try openFile(url, flags: O_RDONLY) }
        catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        return try handle.readToEnd() ?? Data()
    }

    private func openFile(_ url: URL, flags: Int32) throws -> Int32 {
        let fd = url.withUnsafeFileSystemRepresentation { open($0!, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600) }
        guard fd >= 0 else { throw posixError() }
        var info = stat()
        if fstat(fd, &info) != 0 {
            let error = posixError()
            close(fd)
            throw error
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw StateFileError.nonRegularFile
        }
        return fd
    }

    private func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
}
