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
        let card = query.firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        let settled = NSPredicate { _, _ in
            let value = card.value as? String ?? ""
            return value.hasPrefix("Artwork loaded, ") || value == "Artwork unavailable"
        }
        let observation = XCTNSPredicateExpectation(predicate: settled, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [observation], timeout: 12), .completed)
        XCTAssertEqual(query.count, 1)
        XCTAssertTrue(card.frame.intersects(window.frame))
        let image = window.screenshot().pngRepresentation
        let imageName = "window.png"
        try image.write(to: root.appendingPathComponent(imageName), options: .withoutOverwriting)
        let receipt: [String: Any] = [
            "fixture": "local-release-gallery", "executableSHA256": expectedSHA,
            "windowImage": imageName, "windowSHA256": sha256(image),
            "cards": [["title": card.label, "value": card.value as? String ?? ""]]
        ]
        try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys])
            .write(to: root.appendingPathComponent("gallery.json"), options: .withoutOverwriting)
    }
}
