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
