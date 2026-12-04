import AppKit
import XCTest
@testable import Wallpier

@MainActor
extension WallpierTests {
    private func fixture(_ body: (URL, WallpaperStateStore) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("terra-recovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir, WallpaperStateStore(stateURL: dir.appendingPathComponent("state.json")))
    }
    private func write(_ s: String, _ url: URL) throws { try Data(s.utf8).write(to: url, options: .atomic) }
    private func response(_ index: Int) -> NSApplication.ModalResponse {
        NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
    }

    func testFreshLaunchSkipsRecoveryPresentation() throws {
        try fixture { dir, store in
            let coordinator = StateRecoveryCoordinator(present: { _ in
                XCTFail("unexpected recovery prompt")
                return .alertFirstButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch(let state) = coordinator.resolveLaunchState(for: store) else { return XCTFail("fresh launch should open") }
            XCTAssertEqual(state, WallpaperState())
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
        }
    }

    func testInterruptedSaveBackupIsAnExplicitRecoveryChoice() throws {
        try fixture { _, store in
            try write("{", store.stateURL)
            let checkpoint = #"{"version":2,"folderPath":"/interrupted-checkpoint"}"#
            try write(checkpoint, store.stagedURL)
            var dialogs = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                dialogs += 1
                if dialogs == 1 {
                    XCTAssertEqual(alert.buttons[1].title, "Restore Interrupted Save’s Backup…")
                    return .alertSecondButtonReturn
                }
                XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Restore Backup"])
                return .alertSecondButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch(let state) = coordinator.resolveLaunchState(for: store) else { return XCTFail("verified checkpoint should open") }
            XCTAssertEqual(dialogs, 2)
            XCTAssertEqual(state.folderPath, "/interrupted-checkpoint")
            XCTAssertFalse(store.requiresRecovery)
        }
    }

    func testCorruptCancelThenRestoreUsesActualAlertsAndPreservesInput() throws {
        try fixture { dir, store in
            let corrupt = Data("{".utf8), previous = #"{"version":1,"folderPath":"/previous"}"#
            try corrupt.write(to: store.stateURL); try write(previous, store.previousURL)
            var stage = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                stage += 1
                if stage == 1 || stage == 3 {
                    XCTAssertEqual(alert.buttons.map(\.title), ["Quit Wallpier", "Restore Previous Save…", "Start Fresh…", "Show Saved Files and Quit"])
                    XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
                    return self.response(1)
                }
                XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Restore Previous Save"])
                XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
                XCTAssertTrue(alert.buttons[1].hasDestructiveAction)
                XCTAssertEqual(alert.buttons[1].keyEquivalent, "")
                if stage == 2 {
                    XCTAssertEqual(try? Data(contentsOf: store.stateURL), corrupt)
                    return .alertFirstButtonReturn
                }
                return .alertSecondButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch(let state) = coordinator.resolveLaunchState(for: store) else { return XCTFail("restore should launch") }
            XCTAssertEqual(stage, 4); XCTAssertEqual(state.folderPath, "/previous")
            let archived = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("state.json.preserved-") }
            XCTAssertTrue(archived.contains { (try? Data(contentsOf: $0)) == corrupt })
        }
    }
    func testFutureStateCannotOfferDestructiveRecovery() throws {
        try fixture { _, store in
            let future = Data(#"{"version":999,"folderPath":"/future"}"#.utf8)
            try future.write(to: store.stateURL); try write(#"{"version":1,"folderPath":"/previous"}"#, store.previousURL)
            var called = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                called += 1; XCTAssertEqual(alert.buttons.map(\.title), ["Quit Wallpier", "Show Saved Files and Quit"])
                XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
                return .alertFirstButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .quit = coordinator.resolveLaunchState(for: store) else { return XCTFail("unsupported must quit") }
            XCTAssertEqual(called, 1); XCTAssertEqual(try Data(contentsOf: store.stateURL), future)
        }
    }
    func testReadableWithDamagedBackupOffersReadOnlyAndRepair() throws {
        try fixture { _, store in
            let primary = #"{"version":2,"folderPath":"/current"}"#
            try write(primary, store.stateURL); try write("{", store.previousURL)
            var shown = false
            let coordinator = StateRecoveryCoordinator(present: { alert in
                shown = true
                XCTAssertEqual(alert.buttons.map(\.title), ["Open Without Saving", "Repair Recovery Copies…", "Show Saved Files and Quit", "Quit Wallpier"])
                XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r"); XCTAssertEqual(alert.buttons.last?.keyEquivalent, "\u{1b}")
                return .alertFirstButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch(let state) = coordinator.resolveLaunchState(for: store) else { return XCTFail("read-only should launch") }
            XCTAssertTrue(shown); XCTAssertEqual(state.folderPath, "/current"); XCTAssertNotNil(store.persistenceIssue)
            XCTAssertFalse(store.save(state)); XCTAssertEqual(try String(contentsOf: store.stateURL), primary)
        }
    }
    func testStaleRestorePlanShowsFailureAndNeverOverwritesNewPrimary() throws {
        try fixture { _, store in
            try write("{", store.stateURL); try write(#"{"version":1,"folderPath":"/previous"}"#, store.previousURL)
            let replacement = #"{"version":1,"folderPath":"/external"}"#
            var stage = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                stage += 1
                if stage == 1 { return self.response(1) }
                if stage == 2 {
                    do { try self.write(replacement, store.stateURL) }
                    catch { XCTFail("Could not write external fixture: \(error)"); return .alertFirstButtonReturn }
                    return .alertSecondButtonReturn
                }
                XCTAssertEqual(alert.messageText, "Wallpier couldn’t complete recovery")
                XCTAssertEqual(alert.buttons.map(\.title), ["Quit Wallpier", "Show Saved Files and Quit"])
                return .alertFirstButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .quit = coordinator.resolveLaunchState(for: store) else { return XCTFail("stale plan must quit") }
            XCTAssertEqual(stage, 3); XCTAssertEqual(try String(contentsOf: store.stateURL), replacement)
        }
    }
    func testStartFreshAndRepairUseSafeConfirmation() throws {
        try fixture { _, store in
            try write("{", store.stateURL)
            var stage = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                stage += 1
                if stage == 1 {
                    XCTAssertEqual(alert.buttons.map(\.title), ["Quit Wallpier", "Start Fresh…", "Show Saved Files and Quit"])
                    return self.response(1)
                }
                XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Start Fresh"])
                XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
                return .alertSecondButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch = coordinator.resolveLaunchState(for: store) else { return XCTFail("fresh should launch") }
            XCTAssertEqual(stage, 2); XCTAssertNil(store.persistenceIssue)
        }
        try fixture { _, store in
            try write(#"{"version":2,"folderPath":"/current"}"#, store.stateURL); try write("{", store.previousURL)
            var stage = 0
            let coordinator = StateRecoveryCoordinator(present: { alert in
                stage += 1
                if stage == 1 { return self.response(1) }
                XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Repair Recovery Copies"])
                XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
                return .alertSecondButtonReturn
            }, showFolder: { _ in XCTFail("unexpected Finder") })
            guard case .launch(let state) = coordinator.resolveLaunchState(for: store) else { return XCTFail("repair should launch") }
            XCTAssertEqual(stage, 2); XCTAssertEqual(state.folderPath, "/current"); XCTAssertNil(store.persistenceIssue)
        }
    }

}
