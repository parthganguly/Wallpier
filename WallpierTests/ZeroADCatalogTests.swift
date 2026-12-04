import AppKit
import Foundation
import XCTest
@testable import Wallpier

extension WallpierTests {
    private static let zeroADGallery = "https://play0ad.com/media/screenshots/"
    private static let zeroADMedia = "https://play0ad.com/wp-content/gallery/screenshots/"
    private static let zeroADFirst = "behind_the_skenes"
    private static let zeroADPNG = "screenshot0088"

    private static func zeroADShot(_ id: String) throws -> ZeroADCatalogAdapter.Shot {
        try XCTUnwrap(ZeroADCatalogAdapter.shot(id), id)
    }

    /// An adapter holding one made-up pin per id, so the settable path is exercised without claiming any real file's facts.
    private static func zeroADPinned(_ ids: [String], bytes: Int64 = 10) -> ZeroADCatalogAdapter {
        ZeroADCatalogAdapter(pins: Dictionary(uniqueKeysWithValues: ids.map {
            ($0, ZeroADCatalogAdapter.Verified(width: 3840, height: 2160, bytes: bytes, sha256: String(repeating: "ab", count: 32)))
        }))
    }

    private static func zeroADURL(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text), text) }

    private static func zeroADResponse(_ url: URL, type: String, status: Int = 200) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type]))
    }

    private static func zeroADTinyPNG() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testZeroADPinsTheWholePublishedGalleryWithPublisherCreditAndLicense() throws {
        let shots = ZeroADCatalogAdapter.shots
        XCTAssertEqual(shots.count, 68, "the gallery lists 68 screenshots")
        XCTAssertEqual(Set(shots.map(\.id)).count, 68)
        XCTAssertEqual(Set(shots.map(\.original)).count, 68)
        XCTAssertEqual(Set(shots.map(\.preview)).count, 68)
        XCTAssertEqual(shots.first?.title, "Behind the Skenes", "the publisher's order is kept")
        XCTAssertEqual(shots.last?.title, "Rubble and Waves")
        XCTAssertEqual(shots.first?.id, Self.zeroADFirst)
        // The two files with a space in their published address keep that address exactly and get a plain id.
        let outpost = try Self.zeroADShot("Roman-Outpost")
        XCTAssertEqual(outpost.originalURL.absoluteString, Self.zeroADMedia + "Roman%20Outpost.jpeg")
        XCTAssertEqual(outpost.previewURL.absoluteString, Self.zeroADMedia + "Roman%20Outpost_hu_55f4cc62e2549c71.webp")
        XCTAssertNotNil(ZeroADCatalogAdapter.shot("Mauryan-CC"))
        XCTAssertNil(ZeroADCatalogAdapter.shot("logo"), "nothing outside the gallery is listed")
        XCTAssertEqual(try Self.zeroADShot(Self.zeroADPNG).mime, "image/png")
        XCTAssertEqual(try Self.zeroADShot(Self.zeroADFirst).mime, "image/jpeg")
        XCTAssertEqual(try Self.zeroADShot("Mauryan-CC").mime, "image/jpeg")
        XCTAssertTrue(ZeroADCatalogAdapter.snapshotDescription.contains("68 screenshots"))
        XCTAssertTrue(ZeroADCatalogAdapter.snapshotDescription.contains("CC BY-SA 3.0"))

        for shot in shots {
            XCTAssertFalse(shot.title.isEmpty, shot.id)
            XCTAssertTrue(shot.preview.hasSuffix(".webp"), shot.id)
            XCTAssertTrue(["jpg", "jpeg", "png"].contains((shot.original as NSString).pathExtension), shot.id)
            XCTAssertTrue(shot.originalURL.absoluteString.hasPrefix(Self.zeroADMedia), shot.id)
            let reference = ZeroADCatalogAdapter.reference(for: shot, pins: ZeroADCatalogAdapter.verified)
            XCTAssertEqual(reference.licenseDescription, "CC BY-SA 3.0", shot.id)
            XCTAssertEqual(reference.licenseURL?.absoluteString, "https://creativecommons.org/licenses/by-sa/3.0/")
            XCTAssertNotNil(CatalogLibrary.licensePage(for: reference))
            XCTAssertEqual(reference.catalog?.credit, "Wildfire Games")
            XCTAssertEqual(reference.exportCredit, "Wildfire Games")
            // No maker is claimed: the publisher is the credit, even where a caption mentions a contributor.
            XCTAssertNil(reference.catalog?.creator)
            XCTAssertNil(reference.catalog?.account)
            XCTAssertNil(reference.uploader)
            XCTAssertNil(reference.displayCredit)
            XCTAssertEqual(reference.sourcePageURL.absoluteString, Self.zeroADGallery)
            XCTAssertNotNil(CatalogLibrary.sourcePage(for: reference), shot.id)
            XCTAssertEqual(reference.identityKey, "zeroAD:" + shot.id)
            XCTAssertTrue(reference.tags.contains("screenshot"))
            XCTAssertFalse(reference.tags.contains { $0.localizedCaseInsensitiveContains("concept") }, "screenshots are never concept art")
        }
        XCTAssertEqual(try Self.zeroADShot("colossus_of_rhodes_by_nifa").title, "Colossus of Rhodes by nifa", "the caption is kept verbatim")
    }

    func testZeroADPinsEveryOriginalExactlyAsVerified() throws {
        let pins = ZeroADCatalogAdapter.verified
        XCTAssertEqual(pins.count, 68, "all 68 originals are pinned")
        XCTAssertEqual(Set(pins.keys), Set(ZeroADCatalogAdapter.shots.map(\.id)), "one pin per listed screenshot, none extra")
        XCTAssertEqual(Set(pins.values.map(\.sha256)).count, 68, "no two screenshots share a digest")
        for (id, pinned) in pins {
            XCTAssertEqual(pinned.sha256.count, 64, id)
            XCTAssertTrue(pinned.sha256.allSatisfy { "0123456789abcdef".contains($0) }, id)
            XCTAssertGreaterThan(pinned.width, 0, id)
            XCTAssertGreaterThan(pinned.height, 0, id)
            XCTAssertGreaterThan(pinned.bytes, 0, id)
            XCTAssertLessThanOrEqual(pinned.bytes, CatalogLibrary.maximumOriginalBytes, id)
            XCTAssertLessThanOrEqual(pinned.width, 16_384, id)
            XCTAssertLessThanOrEqual(pinned.height, 16_384, id)
            XCTAssertLessThanOrEqual(pinned.width * pinned.height, CatalogLibrary.maximumImagePixels, id)
        }
        // Spot checks against the independently retrieved evidence: first, last, a PNG, the largest file, and the two spaced names.
        typealias Pin = ZeroADCatalogAdapter.Verified
        XCTAssertEqual(pins["behind_the_skenes"], Pin(
            width: 1600, height: 900, bytes: 350829, sha256: "7cc8aec99fab38f94c7a025cdba897a0c42e4bb90395dd30874c283ad8e67312"))
        XCTAssertEqual(pins["screenshot0279"], Pin(
            width: 1920, height: 1080, bytes: 591407, sha256: "cacfd0161836e66cb916b0ac1db9d04f7dd6cb1c60bda1046f1f9dc89c40ef8b"))
        XCTAssertEqual(pins["screenshot0088"], Pin(
            width: 1280, height: 720, bytes: 1762711, sha256: "d6d7b0c8834bdde2a95ade031898a16f822f75e1239245a215487f29536a92ca"))
        XCTAssertEqual(pins["magadhan-elephant-palms"]?.bytes, 3_824_051)
        XCTAssertEqual(pins.values.map(\.bytes).max(), 3_945_391, "desert-settlement is the largest, far below the 40 MiB limit")
        XCTAssertEqual(pins["Roman-Outpost"], Pin(
            width: 1000, height: 562, bytes: 157466, sha256: "23caea1a518fc91cf0361369046d0f4d46675013c0a6304d921d516ff7aada3c"))
        XCTAssertEqual(pins["Mauryan-CC"], Pin(
            width: 1000, height: 562, bytes: 90508, sha256: "b72a9c790a46d21d93785243cd683299e99cc1c9c95d0d3a6a6e689b6698fed6"))

        // The originals that do not share the previews' 16:9 proportions: their previews can never show the true framing.
        let notSixteenNine = pins.filter { abs(Double($0.value.width) / Double($0.value.height) - 16.0 / 9.0) / (16.0 / 9.0) > 0.01 }
        XCTAssertEqual(Set(notSixteenNine.keys), [
            "screenshot0095", "screenshot0144", "ambient-occlusion-romantemple", "gardensingame_ao_waterfalltest2",
            "mauryan-shields-01", "0adpersia39-1", "0adceltbrochfort02", "0adceltbrochfort", "celt_henge_monument-1",
            "tilt-shift-filter", "screenshot0343"
        ])

        // Every row is settable, with its reviewed size and exact addresses.
        for shot in ZeroADCatalogAdapter.shots {
            let reference = ZeroADCatalogAdapter.reference(for: shot, pins: pins)
            XCTAssertFalse(reference.isBrowseOnly, shot.id)
            XCTAssertNil(reference.useRestriction, shot.id)
            XCTAssertTrue(CatalogLibrary.canUse(reference), shot.id)
            XCTAssertEqual(reference.originalURL, shot.originalURL, shot.id)
            XCTAssertEqual(reference.previewURL, shot.previewURL, shot.id)
            XCTAssertEqual(reference.thumbnailURL, shot.previewURL, shot.id)
            XCTAssertEqual(reference.width, pins[shot.id]?.width, shot.id)
            XCTAssertEqual(reference.height, pins[shot.id]?.height, shot.id)
        }
    }

    func testZeroADMediaAllowsOnlyTheExactPinnedOriginalAndPreviewOfEachShot() throws {
        let id = Self.zeroADFirst
        let original = Self.zeroADMedia + "behind_the_skenes.jpg"
        let preview = Self.zeroADMedia + "behind_the_skenes_hu_b4de7780e0e8ead2.webp"
        func url(_ text: String) throws -> URL { try Self.zeroADURL(text) }

        // With no reviewed original nothing is allowed, not even the exact addresses.
        let unpinned = ZeroADCatalogAdapter(pins: [:])
        XCTAssertEqual(unpinned.hosts, ["play0ad.com"])
        XCTAssertFalse(unpinned.allowsMedia(try url(original), id: id, original: true))
        XCTAssertFalse(unpinned.allowsMedia(try url(preview), id: id, original: false), "an unreviewed row has no preview either")
        XCTAssertNil(unpinned.expectedSHA256(for: id))

        let adapter = Self.zeroADPinned([id, Self.zeroADPNG])
        XCTAssertTrue(adapter.allowsMedia(try url(original), id: id, original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(preview), id: id, original: false), "the exact published preview may be shown")
        XCTAssertFalse(adapter.allowsMedia(try url(preview), id: id, original: true), "a preview is never the original")
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: id, original: false), "the original is not a preview")
        for variant in [original, preview] {
            for isOriginal in [true, false] {
                XCTAssertFalse(adapter.allowsMedia(try url(variant + "?x=1"), id: id, original: isOriginal), variant)
                XCTAssertFalse(adapter.allowsMedia(try url(variant + "#x"), id: id, original: isOriginal), variant)
                XCTAssertFalse(adapter.allowsMedia(try url(variant.replacingOccurrences(of: "https", with: "http")), id: id, original: isOriginal), variant)
                XCTAssertFalse(adapter.allowsMedia(try url(variant.replacingOccurrences(of: "play0ad.com", with: "example.org")), id: id, original: isOriginal), variant)
                XCTAssertFalse(adapter.allowsMedia(try url(variant.replacingOccurrences(of: "play0ad.com", with: "www.play0ad.com")), id: id, original: isOriginal), variant)
                XCTAssertFalse(adapter.allowsMedia(try url(variant.replacingOccurrences(of: "/gallery/screenshots/", with: "/uploads/2014/10/")),
                                                   id: id, original: isOriginal), "the press kit's logos are not screenshots")
            }
        }
        XCTAssertFalse(adapter.allowsMedia(try url(Self.zeroADMedia + "behind_the_skenes_hu_0000000000000000.webp"), id: id, original: false),
                       "a re-hashed preview is not the reviewed one")
        XCTAssertFalse(adapter.allowsMedia(try url(Self.zeroADMedia + "stonehenge.jpg"), id: id, original: true), "files belong to their own shot")
        XCTAssertFalse(adapter.allowsMedia(try url(Self.zeroADMedia + "stonehenge_hu_6e4882e74e0cc0e6.webp"), id: id, original: false))
        XCTAssertFalse(adapter.allowsMedia(try url(Self.zeroADMedia + "stonehenge.jpg"), id: "stonehenge", original: true), "an unpinned shot has no media")
        XCTAssertFalse(adapter.allowsMedia(try url(original), id: "unlisted", original: true))
        XCTAssertTrue(adapter.allowsMedia(try url(Self.zeroADMedia + "screenshot0088.png"), id: Self.zeroADPNG, original: true))

        // The pinned row carries the reviewed size and the exact addresses.
        let reference = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(id), pins: adapter.pins)
        XCTAssertFalse(reference.isBrowseOnly)
        XCTAssertEqual(reference.originalURL.absoluteString, original)
        XCTAssertEqual(reference.previewURL.absoluteString, preview)
        XCTAssertEqual([reference.width, reference.height], [3840, 2160])
        XCTAssertEqual(adapter.expectedSHA256(for: id), String(repeating: "ab", count: 32))

        // Pages: only the gallery itself, and only for a listed shot.
        XCTAssertTrue(adapter.allowsPage(try url(Self.zeroADGallery), id: id))
        XCTAssertFalse(adapter.allowsPage(try url(Self.zeroADGallery + "?x=1"), id: id))
        XCTAssertFalse(adapter.allowsPage(try url("https://play0ad.com/press/"), id: id))
        XCTAssertFalse(adapter.allowsPage(try url("https://play0ad.com/"), id: id))
        XCTAssertFalse(adapter.allowsPage(try url(Self.zeroADGallery), id: "unlisted"))
    }

    func testUnsupportedZeroADDecoderSkipsPinnedPreviewsWithoutSubstitutingOriginals() throws {
        let unsupported = RemoteThumbnailProvider(memoryOnly: true, decodesWebP: false)
        let normal = RemoteThumbnailProvider(memoryOnly: true, decodesWebP: true)
        // Every pinned preview is refused up front; completion runs synchronously with nil, so no task was ever created.
        // An original's address is not a WebP preview, so the gate never applies to it (and the gallery never asks for one).
        for shot in ZeroADCatalogAdapter.shots {
            let reference = ZeroADCatalogAdapter.reference(for: shot, pins: ZeroADCatalogAdapter.verified)
            let preview = try XCTUnwrap(reference.galleryThumbnailURL(large: false), shot.id)
            XCTAssertEqual(preview, shot.previewURL, shot.id)
            XCTAssertNotEqual(preview, shot.originalURL, shot.id)
            XCTAssertFalse(unsupported.canLoad(preview), shot.id)
            XCTAssertTrue(normal.canLoad(preview), shot.id)
            var called = false
            unsupported.requestThumbnail(for: preview) { image in XCTAssertNil(image); called = true }
            XCTAssertTrue(called, "an unsupported decoder answers immediately without a network request: \(shot.id)")
            XCTAssertTrue(unsupported.canLoad(shot.originalURL), "JPEG/PNG addresses are unaffected: \(shot.id)")
        }
        // Other providers' thumbnails are unaffected by the WebP gate.
        XCTAssertTrue(unsupported.canLoad(try Self.zeroADURL("https://example.org/a.jpg")))
    }

    func testZeroADWebPIsDecodedOnlyForExactPinnedPreviews() throws {
        // The scope: exactly the 68 pinned preview addresses, nothing else on the host or anywhere.
        for shot in ZeroADCatalogAdapter.shots {
            XCTAssertTrue(CatalogLibrary.allowsWebPPreview(shot.previewURL), shot.id)
            XCTAssertTrue(ZeroADCatalogAdapter.isPublishedPreview(shot.previewURL), shot.id)
            XCTAssertFalse(CatalogLibrary.allowsWebPPreview(shot.originalURL), "an original is never decoded as WebP: \(shot.id)")
        }
        let preview = try Self.zeroADShot(Self.zeroADFirst).previewURL
        for text in [preview.absoluteString + "?x=1", preview.absoluteString + "#x",
                     preview.absoluteString.replacingOccurrences(of: "https", with: "http"),
                     preview.absoluteString.replacingOccurrences(of: "play0ad.com", with: "example.org"),
                     preview.absoluteString.replacingOccurrences(of: "play0ad.com", with: "www.play0ad.com"),
                     preview.absoluteString.replacingOccurrences(of: "b4de7780e0e8ead2", with: "0000000000000000"),
                     Self.zeroADMedia + "logo.webp", Self.zeroADGallery, "https://example.org/a.webp"] {
            XCTAssertFalse(CatalogLibrary.allowsWebPPreview(try Self.zeroADURL(text)), text)
        }
        XCTAssertEqual([ZeroADCatalogAdapter.previewWidth, ZeroADCatalogAdapter.previewHeight], [640, 360])
        XCTAssertEqual(ZeroADCatalogAdapter.previewMIME, "image/webp")

        // The library offers a pinned row's preview as both its thumbnail and its large preview, and nothing for a text card.
        let reference = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: ZeroADCatalogAdapter.verified)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: false), preview)
        XCTAssertEqual(CatalogLibrary.thumbnail(for: reference, large: true), preview)
        XCTAssertEqual(reference.galleryThumbnailURL(large: false), preview)
        let textCard = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: [:])
        XCTAssertNil(CatalogLibrary.thumbnail(for: textCard, large: false))
        XCTAssertNil(CatalogLibrary.thumbnail(for: textCard, large: true))

        // Responses: a pinned preview is accepted only as image/webp, with no redirect, and within the thumbnail byte cap.
        let cap = RemoteThumbnailProvider.maximumThumbnailBytes
        XCTAssertTrue(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp"), for: preview, byteCount: 22_264))
        XCTAssertTrue(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp; charset=binary"), for: preview, byteCount: 22_264))
        for type in ["image/jpeg", "image/png", "application/octet-stream", "text/html", "image/gif", "image/webp2"] {
            XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: type), for: preview, byteCount: 22_264), type)
        }
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp"), for: preview, byteCount: 0))
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp"), for: preview, byteCount: 22_263))
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp"), for: preview, byteCount: cap + 1))
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(preview, type: "image/webp", status: 404), for: preview, byteCount: 22_264))
        let elsewhere = try Self.zeroADURL(Self.zeroADMedia + "other.webp")
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(elsewhere, type: "image/webp"), for: preview, byteCount: 22_264),
                       "a redirect off the exact preview is refused")
        // Any other address on the host keeps the JPEG/PNG-only rule: WebP is refused, JPEG still passes.
        let original = try Self.zeroADShot(Self.zeroADFirst).originalURL
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(original, type: "image/webp"), for: original, byteCount: 10))
        XCTAssertFalse(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(elsewhere, type: "image/webp"), for: elsewhere, byteCount: 10))
        XCTAssertTrue(RemoteThumbnailProvider.accepts(try Self.zeroADResponse(original, type: "image/jpeg"), for: original, byteCount: 10))

        // Decoding: the WebP path takes only a RIFF/WEBP file; JPEG/PNG bytes and junk are refused there, while the ordinary
        // catalog path is unchanged (a PNG still decodes) and never accepts a WebP-labelled flag by itself.
        let png = try Self.zeroADTinyPNG()
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: png, maximumPixelSize: 1000, catalog: true, webPPreview: preview))
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: Data(), maximumPixelSize: 1000, catalog: true, webPPreview: preview))
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: Data("RIFF....WEBPVP8 junk".utf8), maximumPixelSize: 1000, catalog: true, webPPreview: preview))
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: Data("RIFF".utf8), maximumPixelSize: 1000, catalog: true, webPPreview: preview))
        XCTAssertNotNil(RemoteThumbnailProvider.makeThumbnail(data: png, maximumPixelSize: 1000, catalog: true))
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: png, maximumPixelSize: 1000, catalog: true, webPPreview: original),
                     "an original's address is never a WebP preview")
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: Data("RIFF....WEBPVP8 junk".utf8), maximumPixelSize: 1000, catalog: true),
                     "without the exact-preview flag WebP is not a catalog image")
    }

    func testZeroADPreviewBytesMustMatchTheirPinnedLengthAndDigestBeforeAnyDecode() throws {
        let shots = ZeroADCatalogAdapter.shots
        let pins = ZeroADCatalogAdapter.previewPins
        XCTAssertEqual(pins.count, 68)
        XCTAssertEqual(Set(pins.keys), Set(shots.map(\.id)))
        XCTAssertEqual(Set(pins.values.map(\.sha256)).count, 68)
        for (id, pin) in pins {
            XCTAssertEqual(pin.sha256.count, 64, id)
            XCTAssertTrue(pin.sha256.allSatisfy { "0123456789abcdef".contains($0) }, id)
            XCTAssertTrue((1...RemoteThumbnailProvider.maximumThumbnailBytes).contains(pin.bytes), id)
        }
        XCTAssertEqual(ZeroADCatalogAdapter.previewPin(for: try Self.zeroADShot("behind_the_skenes").previewURL),
                       .init(bytes: 22264, sha256: "ad6bf001a9728ce3c39f5893827ec7392e8b381a3551d1c0592cf389347166fb"))
        XCTAssertEqual(ZeroADCatalogAdapter.previewPin(for: try Self.zeroADShot("tilt-shift-filter").previewURL)?.bytes, 16524)
        XCTAssertEqual(ZeroADCatalogAdapter.previewPin(for: try Self.zeroADShot("alpha-8-persianheavyinfantry").previewURL)?.bytes, 90766)
        XCTAssertNil(ZeroADCatalogAdapter.previewPin(for: try Self.zeroADShot("behind_the_skenes").originalURL), "no pin for an original")
        XCTAssertNil(ZeroADCatalogAdapter.previewPin(for: try Self.zeroADURL(Self.zeroADMedia + "other.webp")))

        // Wrong bytes of the right length, the right bytes cut short or padded, and empty data are all refused before ImageIO.
        let url = try Self.zeroADShot("behind_the_skenes").previewURL
        let pin = try XCTUnwrap(ZeroADCatalogAdapter.previewPin(for: url))
        let wrongDigest = Data(repeating: 0x52, count: pin.bytes)   // exact length, wrong SHA-256
        XCTAssertFalse(ZeroADCatalogAdapter.isPinnedPreviewData(wrongDigest, for: url))
        XCTAssertFalse(ZeroADCatalogAdapter.isPinnedPreviewData(Data(repeating: 0x52, count: pin.bytes - 1), for: url))
        XCTAssertFalse(ZeroADCatalogAdapter.isPinnedPreviewData(Data(repeating: 0x52, count: pin.bytes + 1), for: url))
        XCTAssertFalse(ZeroADCatalogAdapter.isPinnedPreviewData(Data(), for: url))
        XCTAssertFalse(ZeroADCatalogAdapter.isPinnedPreviewData(wrongDigest, for: try Self.zeroADURL(Self.zeroADMedia + "other.webp")))
        // Even a perfectly formed RIFF/WEBP-looking body is not decoded unless it is the pinned file.
        var riff = Data("RIFF".utf8); riff.append(contentsOf: [0, 0, 0, 0]); riff.append(Data("WEBPVP8 ".utf8))
        riff.append(Data(repeating: 0, count: pin.bytes - riff.count))
        XCTAssertEqual(riff.count, pin.bytes)
        XCTAssertNil(RemoteThumbnailProvider.makeThumbnail(data: riff, maximumPixelSize: 1000, catalog: true, webPPreview: url))
    }

    func testZeroADPreviewsAreAlwaysCroppedApproximationsAndNeverProofFraming() throws {
        for shot in ZeroADCatalogAdapter.shots {
            let reference = ZeroADCatalogAdapter.reference(for: shot, pins: ZeroADCatalogAdapter.verified)
            let preview = try XCTUnwrap(reference.remotePreview, shot.id)
            XCTAssertEqual(preview.url, shot.previewURL, shot.id)
            XCTAssertEqual(preview.fidelity, .croppedThumbnail, "a 0 A.D. preview never claims the original's framing: \(shot.id)")
            XCTAssertLessThan(preview.fidelity, PreviewFidelity.lowResolution)
            XCTAssertLessThan(preview.fidelity, PreviewFidelity.original, "the original always replaces it")
        }
        // A text card has no preview to draw at all.
        XCTAssertNil(ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: [:]).remotePreview)

        // The caption is the shared cropped-thumbnail notice, not specific to any one source, and says framing is approximate.
        let notice = try XCTUnwrap(PreviewFidelity.croppedThumbnail.notice)
        XCTAssertTrue(notice.text.contains("framing is approximate"))
        XCTAssertFalse(notice.help.contains("Wallhaven"))
        XCTAssertTrue(notice.help.contains("full original"))
        XCTAssertNil(PreviewFidelity.original.notice)

        // The low-resolution caption other sources use is unchanged.
        XCTAssertEqual(PreviewFidelity.lowResolution.notice?.text, "Low-resolution preview; detail may differ.")
    }

    func testZeroADDownloadMustMatchTheReviewedLengthAndTypeOfItsExtension() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 10).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let adapter = Self.zeroADPinned([Self.zeroADFirst, Self.zeroADPNG])
        func response(_ type: String) throws -> HTTPURLResponse {
            try Self.zeroADResponse(try Self.zeroADURL(Self.zeroADMedia), type: type)
        }
        func reference(_ id: String) throws -> WallpaperReference {
            ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(id), pins: adapter.pins)
        }
        try adapter.validateDownload(file, response: try response("image/jpeg"), for: try reference(Self.zeroADFirst))
        try adapter.validateDownload(file, response: try response("image/png"), for: try reference(Self.zeroADPNG))
        // An original is JPEG or PNG: a WebP, a page or the wrong one of the two is refused.
        for (id, type) in [(Self.zeroADFirst, "image/png"), (Self.zeroADFirst, "text/html"), (Self.zeroADFirst, "image/webp"),
                           (Self.zeroADPNG, "image/jpeg"), (Self.zeroADPNG, "image/webp")] {
            XCTAssertThrowsError(try adapter.validateDownload(file, response: try response(type), for: try reference(id)), "\(id) \(type)") {
                XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
            }
        }
        // A different length is not the reviewed file, and a shot with no pin has nothing to match.
        let longer = Self.zeroADPinned([Self.zeroADFirst], bytes: 11)
        XCTAssertThrowsError(try longer.validateDownload(file, response: try response("image/jpeg"), for: try reference(Self.zeroADFirst))) {
            XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
        }
        XCTAssertThrowsError(try ZeroADCatalogAdapter(pins: [:]).validateDownload(
            file, response: try response("image/jpeg"), for: try reference(Self.zeroADFirst))) {
            XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
        }

        // With the real pins, bytes that are not the reviewed original are neither accepted nor called faithful.
        let real = ZeroADCatalogAdapter()
        let realReference = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: ZeroADCatalogAdapter.verified)
        XCTAssertThrowsError(try real.validateDownload(file, response: try response("image/jpeg"), for: realReference)) {
            XCTAssertEqual($0 as? RemoteProviderError, .mediaRejected)
        }
        XCTAssertEqual(real.expectedSHA256(for: Self.zeroADFirst), "7cc8aec99fab38f94c7a025cdba897a0c42e4bb90395dd30874c283ad8e67312")
        let png = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Self.zeroADTinyPNG().write(to: png)
        defer { try? FileManager.default.removeItem(at: png) }
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(png, reference: realReference), "a 4×4 PNG is not the 1600×900 original")
        XCTAssertFalse(CatalogLibrary.isFaithfulOriginal(file, reference: realReference), "undecodable bytes are not an original")
    }

    func testZeroADSearchIsOfflinePagedInPublisherOrderAndTextCardsNeverTouchTheNetwork() async throws {
        let client = ZeroADFixtureClient()
        let library = CatalogLibrary(client: client)
        let expected = ZeroADCatalogAdapter.shots.map(\.id)
        let size = ZeroADCatalogAdapter.pageSize
        XCTAssertEqual(size, 30)

        var seen: [String] = []
        for page in 1...3 {
            let result = try await library.search(.zeroAD, query: CatalogSearchOptions(query: ""), page: page)
            XCTAssertEqual(result.currentPage, page)
            XCTAssertEqual(result.total, 68)
            XCTAssertEqual(result.lastPage, 3)
            XCTAssertEqual(result.hasMorePages, page < 3)
            XCTAssertEqual(result.wallpapers.count, page < 3 ? size : 68 - 2 * size)
            XCTAssertTrue(result.wallpapers.allSatisfy { !$0.isBrowseOnly }, "every shipped screenshot is a settable image")
            seen += result.wallpapers.map(\.wallpaperID)
        }
        XCTAssertEqual(seen, expected, "read in order, the pages are every screenshot exactly once")
        for page in [4, 5, 1_000_000, Int.max] {
            let beyond = try await library.search(.zeroAD, query: CatalogSearchOptions(query: ""), page: page)
            XCTAssertTrue(beyond.wallpapers.isEmpty, "page \(page)")
            XCTAssertFalse(beyond.hasMorePages)
            XCTAssertEqual(beyond.total, 68)
        }

        // Filters apply to the whole list before it is paged, on the publisher's own caption.
        let roman = try await library.search(.zeroAD, query: CatalogSearchOptions(query: "roman"), page: 1)
        let romanShots = ZeroADCatalogAdapter.shots.filter { $0.title.localizedCaseInsensitiveContains("roman") }
        XCTAssertGreaterThan(romanShots.count, 3)
        XCTAssertEqual(roman.wallpapers.map(\.wallpaperID), romanShots.map(\.id))
        let nothing = try await library.search(.zeroAD, query: CatalogSearchOptions(query: "no such screenshot"), page: 1)
        XCTAssertTrue(nothing.wallpapers.isEmpty)
        XCTAssertEqual(nothing.lastPage, 1)
        // No screenshot names a person, so an artist pivot is empty rather than invented.
        let pivot = try await library.search(.zeroAD, query: CatalogSearchOptions(
            query: "", creator: CatalogCreator(id: "nifa", name: "nifa")), page: 1)
        XCTAssertTrue(pivot.wallpapers.isEmpty)

        // A saved or injected row without a reviewed original is a text card: it refuses to be checked or downloaded and
        // never touches the network.
        let textCard = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: [:])
        XCTAssertEqual(textCard.useRestriction, .catalogBrowseOnly)
        XCTAssertTrue(textCard.isBrowseOnly)
        XCTAssertEqual([textCard.originalURL, textCard.previewURL, textCard.thumbnailURL],
                       Array(repeating: textCard.sourcePageURL, count: 3))
        XCTAssertEqual([textCard.width, textCard.height], [0, 0], "no size is claimed without a reviewed original")
        do { _ = try await library.checkedReference(for: textCard); XCTFail("a text card is not checkable") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogBrowseOnly) }
        do { _ = try await library.downloadOriginal(for: textCard); XCTFail("a text card must not download") }
        catch { XCTAssertEqual(error as? RemoteProviderError, .catalogOriginalIneligible) }
        XCTAssertEqual(client.requests, [], "search, refresh and text cards request nothing")
    }

    func testZeroADJoinsTheSourcesWithoutDisturbingPersistentState() throws {
        XCTAssertEqual(Array(RemoteProviderID.allCases.prefix(10)).map(\.rawValue),
                       ["wallhaven", "openverse", "cma", "plasma", "pepper", "met", "wellcome", "inaturalist", "nasa", "portfolios"])
        XCTAssertTrue(RemoteProviderID.allCases.contains(.zeroAD), "the new case only appends")
        XCTAssertEqual(RemoteProviderID.allCases.firstIndex(of: .zeroAD), RemoteProviderID.allCases.firstIndex(of: .revoyFramasoft).map { $0 + 1 })
        XCTAssertEqual(RemoteProviderID.zeroAD.rawValue, "zeroAD")
        XCTAssertEqual(RemoteProviderID.zeroAD.displayName, "0 A.D. Screenshots")
        XCTAssertTrue(RemoteProviderID.zeroAD.isCatalog)
        XCTAssertFalse(RemoteProviderID.zeroAD.filtersPublishedCatalog)
        XCTAssertEqual(CatalogLibrary.endpoint(for: .zeroAD)?.absoluteString, Self.zeroADGallery)
        XCTAssertTrue(SourceNavigation.groups.flatMap(\.providers).contains(.zeroAD))
        XCTAssertTrue(CatalogLibrary.isMediaHost(try Self.zeroADURL(Self.zeroADMedia + "x.jpg")))

        // A favorite survives a state round trip unchanged, with its cache path and its use restriction.
        var favorite = ZeroADCatalogAdapter.reference(for: try Self.zeroADShot(Self.zeroADFirst), pins: ZeroADCatalogAdapter.verified)
        favorite.cachedLocalPath = "/tmp/zero-ad-behind-the-skenes.jpg"
        var state = WallpaperState()
        state.favorites = [favorite]
        state.discoverProvider = .zeroAD
        let decoded = try JSONDecoder().decode(WallpaperState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.favorites, [favorite])
        XCTAssertEqual(decoded.discoverProvider, .zeroAD)
        XCTAssertEqual(decoded.favorites.map(\.identityKey), ["zeroAD:" + Self.zeroADFirst])
        XCTAssertFalse(decoded.favorites[0].isBrowseOnly)
        XCTAssertEqual(decoded.favorites[0].remotePreview?.fidelity, .croppedThumbnail)
    }
}

/// Answers every request with an empty page and remembers each requested URL.
private final class ZeroADFixtureClient: NetworkClient, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URL] = []

    var requests: [URL] { lock.withLock { seen } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        lock.withLock { seen.append(url) }
        return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])))
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (body, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try body.write(to: file)
        return (file, response)
    }
}
