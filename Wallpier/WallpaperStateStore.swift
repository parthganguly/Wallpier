import Darwin
import Foundation
import os.log

final class WallpaperStateStore {
    enum StateFileError: LocalizedError {
        case missingPrimary, changed, nonRegularFile, differentMigrationBackup, requiresLoad, unrecognizedContent, actionUnavailable, backupUnavailable

        var errorDescription: String? {
            switch self {
            case .actionUnavailable: return "This recovery action is unavailable for these state files."
            case .backupUnavailable: return "A recovery copy cannot be verified. Your main state can be viewed, but saving and cleanup are paused."
            case .missingPrimary: return "The main state file is missing and a recovery copy exists."
            case .changed: return "The state or a recovery file changed since Wallpier opened it."
            case .nonRegularFile: return "A state or recovery path does not contain a regular file."
            case .differentMigrationBackup: return "An existing upgrade backup belongs to a different state file."
            case .unrecognizedContent: return "This version of Wallpier cannot preserve all the information in the saved file."
            case .requiresLoad: return "The existing state must be read successfully before it can be updated."
            }
        }
    }

    enum RecoverySource: String, CaseIterable { case previous, migration, staged }
    enum RecoveryAction { case restore(RecoverySource), startFresh, repairBackup }

    struct RecoveryPlan {
        let issue: String
        let sources: [RecoverySource]
        let canStartFresh: Bool
        let canRepairBackup: Bool
        fileprivate let files: Files
        fileprivate let stateURL: URL
        fileprivate let identifier = UUID()
    }

    fileprivate struct FileBytes: Equatable {
        var data: Data?
        var readError: String?
    }

    fileprivate struct Files: Equatable {
        var primary: FileBytes
        var previous: FileBytes
        var migration: FileBytes
        var staged: FileBytes

        subscript(source: RecoverySource) -> FileBytes {
            switch source { case .previous: return previous; case .migration: return migration; case .staged: return staged }
        }
        var allAbsent: Bool { [primary, previous, migration, staged].allSatisfy { $0.data == nil && $0.readError == nil } }
    }

    private enum Record {
        case missing, valid(WallpaperState), malformed(Error), unsupported(Error), unreadable
        var state: WallpaperState? { if case .valid(let state) = self { return state }; return nil }
        var preventsSaving: Bool {
            switch self { case .missing, .valid: return false; default: return true }
        }
        var canReplace: Bool {
            switch self { case .valid, .malformed, .missing: return true; case .unsupported, .unreadable: return false }
        }
    }

    private struct Header: Decodable { let version: Int? }

    private let writePrimary: (Data, URL) throws -> Void
    private let promotePrevious: (URL, URL) throws -> Void
    private let fileManager: FileManager
    let stateURL: URL
    var previousURL: URL { stateURL.deletingPathExtension().appendingPathExtension("previous.json") }
    var migrationURL: URL { stateURL.deletingPathExtension().appendingPathExtension("before-v2.json") }
    var stagedURL: URL { stateURL.deletingPathExtension().appendingPathExtension("pending-previous.json") }
    private let logger = Logger(subsystem: "com.parth.Wallpier", category: "State")
    private let lock = NSLock()
    private var expected: Files?
    private var loadIssue: String?
    private var lastSaveIssue: String?
    private var persisted: WallpaperState?
    private var primaryPaths = Set<String>()
    private var previousPaths = Set<String>()
    private var migrationPaths = Set<String>()
    private var stagedPaths = Set<String>()
    private var needsMigrationBackup = false
    private var archives: [URL: (file: FileBytes, paths: Set<String>?)] = [:]

    init(fileManager: FileManager = .default, stateURL: URL? = nil,
         writePrimary: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) },
         promotePrevious: @escaping (URL, URL) throws -> Void = { staged, target in
             guard rename(staged.path, target.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
         }) {
        self.writePrimary = writePrimary
        self.promotePrevious = promotePrevious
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
        _ = refreshArchiveProtection()
        return protectedPaths()
    }

    private func protectedPaths() -> Set<String> {
        var paths = primaryPaths.union(previousPaths).union(migrationPaths).union(stagedPaths)
        for archive in archives.values { if let retained = archive.paths { paths.formUnion(retained) } }
        return paths
    }

    var requiresRecovery: Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadIssue != nil
    }

    var persistenceIssue: String? {
        lock.lock()
        defer { lock.unlock() }
        return loadIssue ?? lastSaveIssue
    }

    /// Preflight for operations that rely on durable state. It cannot reserve a noncooperating writer.
    func verifyWritable() throws {
        lock.lock()
        defer { lock.unlock() }
        do { try withWriterLock { try verify(readFiles()) } }
        catch { lastSaveIssue = error.localizedDescription; throw error }
    }

    var allowsCleanup: Bool { withCleanupAuthorization { _ in true } ?? false }

    /// Compares against the last loaded or successfully saved state.
    func isPersisted(_ state: WallpaperState) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return persisted == state
    }

    /// Local-only explanation for cleanup staying closed because a set-aside recovery file can't be read.
    /// Nil when no such file exists. Nothing is deleted or guessed from the unreadable bytes.
    var cleanupPauseReason: String? {
        lock.lock()
        defer { lock.unlock() }
        _ = refreshArchiveProtection()
        let names = archives.filter { $0.value.paths == nil }.keys.map(\.lastPathComponent).sorted()
        guard let first = names.first else { return nil }
        let more = names.count > 1 ? " and \(names.count - 1) more" : ""
        let folder = stateURL.deletingLastPathComponent().path
        return "Artwork cleanup is paused. Wallpier can’t check which images the set-aside recovery file “\(first)”\(more) in “\(folder)” still needs. Existing artwork was kept. Once you have backed up those files and the artwork you need, you can quit Wallpier, move the files to a safe folder, and reopen Wallpier to resume cleanup."
    }

    /// Call from the actor performing retention, after any suspension. The callback is synchronous
    /// and must not reenter this store. A nil result means the files must be retained.
    func withCleanupAuthorization<T>(_ delete: (Set<String>) throws -> T) rethrows -> T? {
        lock.lock()
        defer { lock.unlock() }
        guard expected != nil, loadIssue == nil, lastSaveIssue == nil,
              let fd = try? acquireWriterLock() else { return nil }
        defer { close(fd) }
        do { try verify(readFiles()) }
        catch { lastSaveIssue = error.localizedDescription; return nil }
        guard refreshArchiveProtection() else { return nil }
        return try delete(protectedPaths())
    }

    private func verify(_ files: Files) throws {
        guard loadIssue == nil else { throw StateFileError.requiresLoad }
        if let expected {
            guard files == expected else {
                loadIssue = StateFileError.changed.localizedDescription
                throw StateFileError.changed
            }
        } else {
            guard files.allAbsent, try preservedURLs().isEmpty else { throw StateFileError.requiresLoad }
        }
    }

    /// The production app calls this before constructing the real window or scheduling rotation.
    func loadForLaunch() throws -> WallpaperState {
        lock.lock()
        defer { lock.unlock() }
        return try install(readFiles())
    }

    private func record(_ file: FileBytes) -> Record {
        guard file.readError == nil else { return .unreadable }
        guard let data = file.data else { return .missing }
        do { return .valid(try decode(data)) }
        catch let error as WallpaperState.UnsupportedVersion { return .unsupported(error) }
        catch let error as StateFileError { return .unsupported(error) }
        catch { return .malformed(error) }
    }

    private func install(_ files: Files) throws -> WallpaperState {
        let state: WallpaperState
        expected = nil
        persisted = nil
        loadIssue = StateFileError.requiresLoad.localizedDescription
        switch record(files.primary) {
        case .valid(let value): state = value
        case .missing:
            guard files.allAbsent, try preservedURLs().isEmpty else { throw StateFileError.missingPrimary }
            state = WallpaperState()
        case .malformed(let error), .unsupported(let error):
            loadIssue = error.localizedDescription
            throw error
        case .unreadable: throw StateFileError.nonRegularFile
        }
        let prior = record(files.previous), migration = record(files.migration), staged = record(files.staged)
        previousPaths = prior.state?.protectedCachePaths ?? []
        migrationPaths = migration.state?.protectedCachePaths ?? []
        stagedPaths = staged.state?.protectedCachePaths ?? []
        needsMigrationBackup = try isLegacy(files.primary.data)
        primaryPaths = state.protectedCachePaths
        persisted = state
        expected = files
        let conflicting = needsMigrationBackup && files.migration.data != nil && files.migration.data != files.primary.data
        if conflicting { loadIssue = StateFileError.differentMigrationBackup.localizedDescription }
        else if distinctStage(files) { loadIssue = Self.stagedNotice }
        else { loadIssue = prior.preventsSaving || migration.preventsSaving || staged.preventsSaving ? StateFileError.backupUnavailable.localizedDescription : nil }
        lastSaveIssue = nil
        return state
    }

    private static let stagedNotice = "The current state was saved. A previous-state checkpoint is awaiting recovery."

    private func distinctStage(_ files: Files) -> Bool {
        files.staged.data != nil && files.staged.data != files.primary.data
    }

    private func isLegacy(_ data: Data?) throws -> Bool {
        try data.map { (try JSONDecoder().decode(Header.self, from: $0).version ?? 1) < WallpaperState.currentVersion } ?? false
    }

    func inspectRecovery() throws -> RecoveryPlan {
        lock.lock()
        defer { lock.unlock() }
        return try plan(for: readFiles())
    }

    private func plan(for files: Files) throws -> RecoveryPlan {
        let primary = record(files.primary)
        let records = Dictionary(uniqueKeysWithValues: RecoverySource.allCases.map { ($0, record(files[$0])) })
        let candidates = RecoverySource.allCases.filter { records[$0]?.state != nil }
        let invalid = RecoverySource.allCases.filter { records[$0]?.preventsSaving == true }
        let conflict = primary.state != nil && files.migration.data != nil &&
            files.primary.data != files.migration.data && ((try? isLegacy(files.primary.data)) == true)
        let canReplace = primary.canReplace && records.values.allSatisfy { $0.canReplace }
        let canRepair = canReplace && primary.state != nil && (!invalid.isEmpty || conflict || distinctStage(files))
        let issue: String
        switch primary {
        case .valid:
            if conflict { issue = StateFileError.differentMigrationBackup.localizedDescription }
            else if distinctStage(files) { issue = Self.stagedNotice }
            else if !invalid.isEmpty { issue = StateFileError.backupUnavailable.localizedDescription }
            else { issue = "The current state file is readable." }
        case .missing: issue = StateFileError.missingPrimary.localizedDescription
        case .malformed(let error), .unsupported(let error): issue = error.localizedDescription
        case .unreadable: issue = files.primary.readError ?? StateFileError.nonRegularFile.localizedDescription
        }
        let hasRecoveryMaterial = !files.allAbsent || ((try? preservedURLs().isEmpty) == false)
        return RecoveryPlan(issue: issue, sources: canReplace ? candidates : [],
                            canStartFresh: canReplace && primary.state == nil && hasRecoveryMaterial,
                            canRepairBackup: canRepair, files: files, stateURL: stateURL)
    }

    /// An explicit recovery decision applies only to the exact files inspected for this plan.
    func recover(_ action: RecoveryAction, using decision: RecoveryPlan) throws -> WallpaperState {
        lock.lock()
        defer { lock.unlock() }
        return try withWriterLock {
            let files = readFiles()
            guard decision.stateURL == stateURL, decision.files == files else { throw StateFileError.changed }
            let target: Data
            let changesPrimary: Bool
            switch action {
            case .repairBackup:
                guard decision.canRepairBackup, let primary = files.primary.data else { throw StateFileError.actionUnavailable }
                target = primary
                changesPrimary = false
            case .restore(let source):
                guard decision.sources.contains(source), let restored = files[source].data else { throw StateFileError.actionUnavailable }
                target = restored
                changesPrimary = true
            case .startFresh:
                guard decision.canStartFresh else { throw StateFileError.actionUnavailable }
                target = try encode(WallpaperState())
                changesPrimary = true
            }
            let legacy = try isLegacy(target)
            let replaceMigration = record(files.migration).preventsSaving ||
                (legacy && files.migration.data != nil && files.migration.data != target)
            let clearStage = files.staged.data != nil
            let verifiedStage = record(files.staged).state == nil ? nil : files.staged.data
            let newPrevious = verifiedStage ?? (record(files.previous).preventsSaving ? target : nil)
            if changesPrimary {
                try preserveRecoveryInputs(files, decision: decision)
                try writePrimary(target, stateURL)
            } else {
                if let original = files.previous.data, newPrevious != nil {
                    try preserve(original, role: RecoverySource.previous.rawValue, decision: decision)
                }
                if let original = files.migration.data, replaceMigration {
                    try preserve(original, role: RecoverySource.migration.rawValue, decision: decision)
                }
                if let original = files.staged.data {
                    try preserve(original, role: RecoverySource.staged.rawValue, decision: decision)
                }
            }
            if let newPrevious { try writeBackup(newPrevious, to: previousURL) }
            if replaceMigration {
                if legacy { try writeBackup(target, to: migrationURL) }
                else { try fileManager.removeItem(at: migrationURL) }
            }
            if clearStage { try fileManager.removeItem(at: stagedURL) }
            return try install(readFiles())
        }
    }

    private var archivePrefix: String { stateURL.lastPathComponent + ".preserved-" }

    private func preservedURLs() throws -> [URL] {
        do {
            return try fileManager.contentsOfDirectory(at: stateURL.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix(archivePrefix) && $0.pathExtension == "json" }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
    }

    /// A preserved but undecodable file may name owned media. Keep deletion closed while it remains here.
    private func refreshArchiveProtection() -> Bool {
        guard let urls = try? preservedURLs() else { return false }
        var current: [URL: (file: FileBytes, paths: Set<String>?)] = [:]
        for url in urls {
            let file = capture(url)
            if let cached = archives[url], cached.file == file { current[url] = cached }
            else { current[url] = (file, record(file).state?.protectedCachePaths) }
        }
        archives = current
        return current.values.allSatisfy { $0.paths != nil }
    }

    private func preserveRecoveryInputs(_ files: Files, decision: RecoveryPlan) throws {
        if let original = files.primary.data { try preserve(original, role: "primary", decision: decision) }
        for source in RecoverySource.allCases {
            if let copy = files[source].data { try preserve(copy, role: source.rawValue, decision: decision) }
        }
    }

    /// Unique, private, non-overwriting originals. Recovery never rotates them as a normal save would.
    private func preserve(_ bytes: Data, role: String, decision: RecoveryPlan) throws {
        let name = archivePrefix + role + "-" + decision.identifier.uuidString
        let destination = stateURL.deletingLastPathComponent().appendingPathComponent(name + ".json")
        if let prior = try read(destination) {
            guard prior == bytes else { throw StateFileError.changed }
            return // A failed primary replacement may be retried with the same plan.
        }
        try writeBackup(bytes, to: destination, exclusive: true)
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
        do {
            return try withWriterLock {
                var files = readFiles()
                try verify(files)
                if files.primary.data != nil, !needsMigrationBackup, persisted == state {
                    lastSaveIssue = nil
                    return true
                }
                let data = try encode(state)
                var promote = false
                if let original = files.primary.data {
                    if needsMigrationBackup {
                        if let old = files.migration.data, old != original { throw StateFileError.differentMigrationBackup }
                        if files.migration.data == nil {
                            try writeBackup(original, to: migrationURL)
                            files.migration.data = original
                            migrationPaths = primaryPaths
                            expected = files
                        }
                    }
                    if files.previous.data == nil {
                        try writeBackup(original, to: previousURL)
                        files.previous.data = original
                        previousPaths = primaryPaths
                        expected = files
                    }
                    if files.previous.data != original || files.staged.data != nil {
                        // Keep the older rolling checkpoint until the primary replacement has succeeded.
                        if let staged = files.staged.data {
                            guard staged == original else { throw StateFileError.changed }
                        } else {
                            try writeBackup(original, to: stagedURL, exclusive: true)
                            files.staged.data = original
                            stagedPaths = primaryPaths
                            expected = files
                        }
                        promote = true
                    }
                }
                do { try writePrimary(data, stateURL) }
                catch {
                    guard (try? read(stateURL)) == data else { throw error }
                    logger.warning("Primary replacement reported an error, but the desired state bytes were verified.")
                }
                if promote {
                    do {
                        try promotePrevious(stagedURL, previousURL)
                        files.staged = FileBytes()
                        stagedPaths = []
                        files.previous = files.primary
                        previousPaths = primaryPaths
                    } catch {
                        // The primary is committed. Both the old rolling backup and the complete staged original remain.
                        loadIssue = Self.stagedNotice
                        logger.warning("Saved state; the previous primary is retained as a separate checkpoint.")
                    }
                }
                files.primary.data = data
                primaryPaths = state.protectedCachePaths
                needsMigrationBackup = false
                expected = files
                persisted = state
                lastSaveIssue = nil
                return true
            }
        } catch {
            lastSaveIssue = error.localizedDescription
            logger.error("Could not save state: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func acquireWriterLock() throws -> Int32 {
        try fileManager.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = try openFile(stateURL.appendingPathExtension("lock"), flags: O_RDWR | O_CREAT)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let error = posixError()
            close(fd)
            throw error
        }
        return fd
    }

    private func withWriterLock<T>(_ operation: () throws -> T) throws -> T {
        let fd = try acquireWriterLock()
        defer { close(fd) }
        return try operation()
    }

    /// mkstemp creates a private (0600) file. Publish it only after its complete contents reach the filesystem.
    private func writeBackup(_ data: Data, to url: URL, exclusive: Bool = false) throws {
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
        let result = exclusive ? link(temporary, url.path) : rename(temporary, url.path)
        guard result == 0 else { throw posixError() }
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

    private func capture(_ url: URL) -> FileBytes {
        do { return FileBytes(data: try read(url), readError: nil) }
        catch { return FileBytes(data: nil, readError: error.localizedDescription) }
    }

    private func readFiles() -> Files {
        Files(primary: capture(stateURL), previous: capture(previousURL), migration: capture(migrationURL), staged: capture(stagedURL))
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
