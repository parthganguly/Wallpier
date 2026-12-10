//
//  WallpierUITests.swift
//  WallpierUITests
//
//  Created by parth on 28/08/26.
//

import AppKit
import CryptoKit
import XCTest

final class WallpierUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            // This measures how long it takes to launch your application.
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    func testObservePackagedGalleryFaultFixture() throws {
        let environment = ProcessInfo.processInfo.environment
        guard NSUserName() == "runner" else {
            throw XCTSkip("The packaged Release fixture requires the disposable runner's account")
        }
        guard let rootPath = environment["WALLPIER_QA_GUEST_ROOT"],
              let expectedSHA = environment["WALLPIER_QA_EXECUTABLE_SHA"] else {
            throw XCTSkip("The UI test runner did not receive the isolated guest's fixture path and executable hash")
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true).resolvingSymlinksInPath()
        let bundle = root.appendingPathComponent("release/Wallpier.app", isDirectory: true)
        let executable = bundle.appendingPathComponent("Contents/MacOS/Wallpier")
        func sha256(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(try sha256(Data(contentsOf: executable)), expectedSHA)
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("isolated-run.json"))) as? [String: String]
        XCTAssertEqual(fixture?["runner"], "github-hosted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/Applications/Wallpier.app"))
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").isEmpty)

        let app = XCUIApplication(url: bundle)
        app.launch()
        defer { app.terminate() }
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").first)
        XCTAssertEqual(running.executableURL?.resolvingSymlinksInPath().path, executable.path)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let query = window.descendants(matching: .any).matching(identifier: "wallpier-artwork-card")
        // AppKit can expose the same collection item through both a group and its collection wrapper.
        let card = query.matching(NSPredicate(format: "label == %@", "Wallpier Gallery Control")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Visible card labels: \(query.allElementsBoundByAccessibilityElement.map(\.label))")
        XCTAssertTrue(card.frame.intersects(window.frame))
        // XCTest does not expose the custom AX group value on every runner. The generated image's
        // RGB gradient is measured directly in the observed card, independent of thumbnail metadata.
        let deadline = Date().addingTimeInterval(9)
        var cardImage = Data()
        var paintedSamples = 0
        repeat {
            cardImage = card.screenshot().pngRepresentation
            paintedSamples = try galleryFixtureSamples(in: cardImage)
            if paintedSamples < 30 { RunLoop.current.run(until: Date().addingTimeInterval(0.35)) }
        } while paintedSamples < 30 && Date() < deadline
        let image = window.screenshot().pngRepresentation
        let imageName = "window.png"
        let cardImageName = "card.png"
        try image.write(to: root.appendingPathComponent(imageName), options: .withoutOverwriting)
        try cardImage.write(to: root.appendingPathComponent(cardImageName), options: .withoutOverwriting)
        let receipt: [String: Any] = [
            "fixture": "local-release-gallery", "executableSHA256": expectedSHA,
            "windowImage": imageName, "windowSHA256": sha256(image),
            "cardImage": cardImageName, "cardSHA256": sha256(cardImage),
            "cards": [["title": card.label, "paintedSamples": paintedSamples]]
        ]
        try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys])
            .write(to: root.appendingPathComponent("gallery.json"), options: .withoutOverwriting)
    }

    func testObservePackagedBrowserHandoff() throws {
        let environment = ProcessInfo.processInfo.environment
        guard NSUserName() == "runner", let path = environment["WALLPIER_QA_GUEST_ROOT"],
              let expected = environment["WALLPIER_QA_EXECUTABLE_SHA"] else {
            throw XCTSkip("The disposable hosted guest and exact package are required")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let identity = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("isolated-run.json"))) as? [String: String])
        XCTAssertEqual(identity["runner"], "github-hosted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/Applications/Wallpier.app"))
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").isEmpty)
        let bundle = root.appendingPathComponent("release/Wallpier.app", isDirectory: true)
        let executable = bundle.appendingPathComponent("Contents/MacOS/Wallpier")
        let digest = SHA256.hash(data: try Data(contentsOf: executable)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, expected)

        let sentinel = try XCTUnwrap(URL(string: "https://wallpier-qa.invalid/launch-services"))
        let browserBundle = try XCTUnwrap(NSWorkspace.shared.urlForApplication(toOpen: sentinel))
        XCTAssertEqual(Bundle(url: browserBundle)?.bundleIdentifier, "com.apple.Safari")
        let safari = XCUIApplication(bundleIdentifier: "com.apple.Safari")

        func address(matching expected: URL, deadline: TimeInterval) -> URL? {
            while ProcessInfo.processInfo.systemUptime < deadline {
                if safari.state == .runningForeground {
                    safari.typeKey("l", modifierFlags: .command)
                    for field in safari.textFields.allElementsBoundByAccessibilityElement + safari.searchFields.allElementsBoundByAccessibilityElement {
                        guard let value = field.value as? String,
                              let current = URL(string: value.contains("://") ? value : "https://" + value),
                              let host = current.host?.lowercased() else { continue }
                        let expectedHost = expected.host?.lowercased()
                        if (host == expectedHost || "www." + host == expectedHost || host == "www." + (expectedHost ?? "")) &&
                            (current.path == expected.path || expected.path.isEmpty || expected.path == "/") {
                            return current
                        }
                    }
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
            return nil
        }

        XCTAssertTrue(NSWorkspace.shared.open(sentinel))
        XCTAssertNotNil(address(matching: sentinel, deadline: ProcessInfo.processInfo.systemUptime + 20),
                        "Default Safari must receive the sentinel before any Wallpier input")
        let sites = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("websites.json"))) as? [[String: String]])
        let app = XCUIApplication(url: bundle)
        app.launch()
        defer { app.terminate() }
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").first)
        XCTAssertEqual(running.executableURL?.resolvingSymlinksInPath().path, executable.path)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        let view = app.menuBars.menuBarItems["View"]
        var observed: [[String: Any]] = []
        defer {
            let receipt: [String: Any] = ["executableSHA256": digest, "handoffs": observed, "registeredCount": sites.count]
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: root.appendingPathComponent("handoff-observation.json"), options: .withoutOverwriting)
            }
        }
        for site in sites {
            let title = try XCTUnwrap(site["title"]), group = try XCTUnwrap(site["group"]), url = try XCTUnwrap(site["url"])
            app.activate()
            view.click()
            let websites = app.menuItems["Browse Art Websites"]
            websites.click()
            let section = app.menuItems[group]
            section.click()
            let destination = app.menuItems[title + " (Opens in Browser)"]
            XCTAssertTrue(destination.waitForExistence(timeout: 3), title)
            destination.click()
            let expectedURL = try XCTUnwrap(URL(string: url))
            let delivered = address(matching: expectedURL, deadline: ProcessInfo.processInfo.systemUptime + 10)
            let observedURL = delivered?.absoluteString ?? ""
            observed.append(["title": title, "expected": url, "received": observedURL,
                             "observation": observedURL == url ? "exact" : delivered == nil ? "unverified" : "same-site navigation"])
        }
        XCTAssertEqual(observed.count, sites.count)
        XCTAssertFalse(observed.contains { $0["observation"] as? String == "unverified" },
                       "One or more endpoints could not be identified in the default browser")
    }

    // This captures evidence, not an automatic gallery pass. A human must inspect the images.
    func testObservePackagedProviderJourney() throws {
        let env = ProcessInfo.processInfo.environment
        guard NSUserName() == "runner", let rootPath = env["WALLPIER_QA_GUEST_ROOT"],
              let expectedSHA = env["WALLPIER_QA_EXECUTABLE_SHA"] else {
            throw XCTSkip("A disposable hosted guest and packaged executable are required")
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true).resolvingSymlinksInPath()
        let bundle = root.appendingPathComponent("release/Wallpier.app", isDirectory: true)
        let executable = bundle.appendingPathComponent("Contents/MacOS/Wallpier")
        func sha256(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(try sha256(Data(contentsOf: executable)), expectedSHA)
        let witness = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("isolated-run.json"))) as? [String: String])
        XCTAssertEqual(witness["runner"], "github-hosted")
        let testCase = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("case.json"))) as? [String: String])
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/Applications/Wallpier.app"))
        XCTAssertTrue(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").isEmpty)
        let app = XCUIApplication(url: bundle)
        app.launch()
        defer { app.terminate() }
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.parth.Wallpier").first)
        XCTAssertEqual(running.executableURL?.resolvingSymlinksInPath().path, executable.path)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        let cards = window.descendants(matching: .any).matching(identifier: "wallpier-artwork-card")
        // Allow real network media to settle even after metadata appears. A timeout is evidence,
        // never proof of external denial or of a successfully rendered gallery.
        _ = cards.firstMatch.waitForExistence(timeout: 45)
        RunLoop.current.run(until: Date().addingTimeInterval(15))
        let image = window.screenshot().pngRepresentation
        try image.write(to: root.appendingPathComponent("provider-window.png"), options: .withoutOverwriting)
        let visible = cards.allElementsBoundByAccessibilityElement.filter { $0.frame.intersects(window.frame) }
        var rows: [[String: String]] = []
        for (index, card) in visible.prefix(12).enumerated() {
            let name = "provider-card-\(index).png"
            let data = card.screenshot().pngRepresentation
            try data.write(to: root.appendingPathComponent(name), options: .withoutOverwriting)
            rows.append(["label": card.label, "value": String(describing: card.value), "image": name, "sha256": sha256(data)])
        }
        let query = window.descendants(matching: .any).matching(identifier: "wallpier-provider-query").firstMatch
        let receipt: [String: Any] = ["case": testCase, "executableSHA256": expectedSHA,
            "pid": running.processIdentifier, "windowImage": "provider-window.png", "windowSHA256": sha256(image),
            "queryValue": String(describing: query.value), "cards": rows,
            "windowDescription": window.debugDescription, "verdict": "needs-review"]
        try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
            .write(to: root.appendingPathComponent("provider-observation.json"), options: .withoutOverwriting)

        if let journey = testCase["case"], ["morevna-sorry", "wellcome-original"].contains(journey) {
            try verifyPackagedOriginal(in: app, window: window, from: visible, journey: journey,
                                       executableSHA: expectedSHA, output: root)
        }

        if testCase["case"] == "saam-default" {
            // Select only an identified, hittable gallery card. Never dispatch Return or a wallpaper command.
            guard let selected = visible.first(where: { $0.isHittable }) else {
                try Data("No hittable SAAM card; preview not run".utf8)
                    .write(to: root.appendingPathComponent("preview-not-run.txt"), options: .withoutOverwriting)
                return
            }
            let selectedTitle = selected.label
            selected.click()
            let viewMenu = app.menuBars.menuBarItems["View"]
            guard viewMenu.waitForExistence(timeout: 5) else {
                try Data("View menu unavailable; preview not run".utf8)
                    .write(to: root.appendingPathComponent("preview-not-run.txt"), options: .withoutOverwriting)
                return
            }
            viewMenu.click()
            let command = viewMenu.menuItems["Preview on Desktop"]
            guard command.waitForExistence(timeout: 5), command.isEnabled else {
                try Data("Preview on Desktop unavailable; preview not run".utf8)
                    .write(to: root.appendingPathComponent("preview-not-run.txt"), options: .withoutOverwriting)
                return
            }
            command.click()
            RunLoop.current.run(until: Date().addingTimeInterval(15))
            let preview = window.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Desktop preview of ")).firstMatch
            let previewImage = window.screenshot().pngRepresentation
            try previewImage.write(to: root.appendingPathComponent("preview-window.png"), options: .withoutOverwriting)
            let previewReceipt: [String: Any] = ["selectedTitle": selectedTitle,
                "previewLabel": preview.exists ? preview.label : "", "previewValue": preview.exists ? String(describing: preview.value) : "",
                "windowImage": "preview-window.png", "windowSHA256": sha256(previewImage),
                "executableSHA256": expectedSHA, "pid": running.processIdentifier,
                "windowDescription": window.debugDescription, "verdict": "needs-review"]
            try JSONSerialization.data(withJSONObject: previewReceipt, options: [.prettyPrinted, .sortedKeys])
                .write(to: root.appendingPathComponent("preview-observation.json"), options: .withoutOverwriting)
        }
    }

    private func verifyPackagedOriginal(in app: XCUIApplication, window: XCUIElement, from cards: [XCUIElement],
                                        journey: String, executableSHA: String, output: URL) throws {
        let morevna = journey == "morevna-sorry"
        let card = try XCTUnwrap(cards.first { $0.isHittable && (morevna ? $0.label == "Sorry" : $0.label.hasPrefix("Curtis")) })
        let title = card.label
        card.click()

        let files = FileManager.default
        let downloads = try XCTUnwrap(files.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        func contents() throws -> Set<URL> {
            Set(try files.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))
        }
        let before = try contents()
        let menu = app.menuBars.menuBarItems["Wallpaper"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.click()
        let download = menu.menuItems["Download Original…"]
        XCTAssertTrue(download.exists && download.isEnabled)
        download.click()
        let sheet = window.sheets.firstMatch
        let save = sheet.buttons["Save"].firstMatch
        let started = ProcessInfo.processInfo.systemUptime
        var stages: [[String: Any]] = []
        for bound in (morevna ? [35.0] : [2.0, 15.0, 35.0, 75.0]) {
            let remaining = bound - (ProcessInfo.processInfo.systemUptime - started)
            if save.exists || (remaining > 0 && save.waitForExistence(timeout: remaining)) {
                stages.append(["seconds": ProcessInfo.processInfo.systemUptime - started, "savePanel": true])
                break
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let filename = "export-stage-\(Int(bound)).png"
            try window.screenshot().pngRepresentation
                .write(to: output.appendingPathComponent(filename), options: .withoutOverwriting)
            stages.append(["seconds": elapsed, "savePanel": false, "screenshot": filename,
                           "wallpierWindows": app.windows.debugDescription])
        }
        try JSONSerialization.data(withJSONObject: stages, options: [.sortedKeys, .prettyPrinted])
            .write(to: output.appendingPathComponent("export-stages.json"), options: .withoutOverwriting)
        XCTAssertTrue(save.exists, "The original never reached its Save panel within the diagnostic bound")
        let credit = sheet.checkBoxes["Save credit as a text file alongside"].firstMatch
        XCTAssertTrue(credit.exists)
        if morevna, (credit.value as? Int) == 0 { credit.click() }
        if !morevna { XCTAssertFalse(credit.isEnabled, "The original must carry its publisher credit") }
        let panel = sheet.screenshot().pngRepresentation
        try panel.write(to: output.appendingPathComponent("original-save-panel.png"), options: .withoutOverwriting)
        save.click()

        let deadline = Date().addingTimeInterval(20)
        var added = try contents().subtracting(before)
        while added.count < 2 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            added = try contents().subtracting(before)
        }
        let image = try XCTUnwrap(added.first { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) })
        let creditURL = image.deletingLastPathComponent().appendingPathComponent(image.lastPathComponent + ".credit.txt")
        XCTAssertTrue(added.contains(creditURL))
        let bytes = try Data(contentsOf: image)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let text = try String(contentsOf: creditURL, encoding: .utf8)
        XCTAssertTrue(text.contains("SHA-256: \(digest)"))
        XCTAssertTrue(text.contains("License: CC BY 4.0 — https://creativecommons.org/licenses/by/4.0/"))
        if morevna {
            XCTAssertEqual(digest, "e58481de7e609c802a0742c2b08c48557b83bfaf638b2de9e0e2b9e8d63d2192")
            XCTAssertTrue(text.contains("Credit: Anastasia Majzhegisheva · Morevna Project"))
        } else {
            XCTAssertEqual(digest, "318482295a838ed06a5ecb3c797a4d0adbd770fb48a0b20c55425722e5c4ced1")
            XCTAssertTrue(text.contains("Credit: Wellcome Collection"))
            XCTAssertTrue(text.contains("Original: https://iiif.wellcomecollection.org/image/"))
            XCTAssertTrue(text.contains("/full/full/0/default.jpg"))
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: bytes))
        if !morevna {
            XCTAssertEqual(bitmap.pixelsWide, 7107)
            XCTAssertEqual(bitmap.pixelsHigh, 6077)
        }
        let receipt: [String: Any] = ["selectedTitle": title, "executableSHA256": executableSHA,
            "originalSHA256": digest, "bytes": bytes.count, "width": bitmap.pixelsWide, "height": bitmap.pixelsHigh, "credit": text]
        try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted])
            .write(to: output.appendingPathComponent("original-observation.json"), options: .withoutOverwriting)
    }

    private func galleryFixtureSamples(in data: Data) throws -> Int {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertTrue(bitmap.pixelsWide >= 32 && bitmap.pixelsHigh >= 32, "Fixture card has no measurable area")
        var samples = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(pixel.redComponent * 255 - 60) <= 14, abs(pixel.blueComponent * 255 - 190) <= 14 {
                    samples += 1
                }
            }
        }
        return samples
    }
}
