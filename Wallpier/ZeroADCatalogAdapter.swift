import CryptoKit
import Foundation

// The official 0 A.D. screenshot gallery (play0ad.com/media/screenshots/), as one dated, pinned snapshot of the
// publisher's own list: all 68 screenshots, in the publisher's order.
//
// Snapshot: the gallery page and press-kit page as published by Wildfire Games; `snapshotDate` is the day this evidence
// was reviewed. Search and refresh use the local list only. These are screenshots of a video game, never concept art.
//
// Rights: the press kit (play0ad.com/press/) states "Logos and screenshots of 0 A.D. are released under CC BY-SA 3.0:
// credit Wildfire Games when you use them", and the site footer says Wildfire Games' website content is CC BY-SA 3.0
// (https://creativecommons.org/licenses/by-sa/3.0/). So every row carries CC BY-SA 3.0 and the credit "Wildfire Games".
// The gallery has no per-image page, so the gallery page is each row's source page. No individual is ever claimed as
// creator: a title such as "Colossus of Rhodes by nifa" is kept verbatim as the publisher's caption, nothing more.
// The press kit's logos and the Wildfire Games logo, and the site's fonts, have different terms and are never listed.
// CC BY-SA 3.0 ShareAlike applies to any changed copy that is distributed; Wallpier sets, previews and saves the
// original bytes unchanged, and Fit, Fill and Center only change how the desktop shows them.
//
// Media: a row is settable only when its original (the gallery's own link: JPEG or PNG) was downloaded and decoded and
// its exact size, length and SHA-256 recorded in `verified`; all 68 are. Originals go through the library's ordinary
// JPEG/PNG validation, MIME, size and SHA-256 checks. The gallery's own previews are 640×360 WebP stills; they are
// requested only at their exact pinned addresses (`isPublishedPreview`), where `RemoteThumbnailProvider` alone decodes
// WebP (image/webp, one frame, existing pixel and byte bounds). Some previews do not share their original's proportions,
// so a 0 A.D. preview is always `.croppedThumbnail`: framing is approximate and Crop Proofing stays off until the
// original itself is on stage.

struct ZeroADCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .zeroAD
    let endpoint = URL(string: "https://play0ad.com/media/screenshots/")!
    let hosts: Set<String> = ["play0ad.com"]
    /// The reviewed originals; a screenshot is settable exactly when it has one.
    let pins: [String: Verified]

    init(pins: [String: Verified] = ZeroADCatalogAdapter.verified) {
        self.pins = pins
    }

    static let snapshotDate = "2026-12-04"
    static let credit = "Wildfire Games"
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by-sa/3.0/")!
    static let gallery = URL(string: "https://play0ad.com/media/screenshots/")!
    static let pageSize = 30
    private static let media = "https://play0ad.com/wp-content/gallery/screenshots/"

    /// What the search field and its help say the list is.
    static var snapshotDescription: String {
        "Searches Wallpier’s \(snapshotDate) list of the \(shots.count) screenshots in 0 A.D.’s official gallery, CC BY-SA 3.0 by Wildfire Games"
    }

    /// A downloaded, decoded original: its true pixel size, length and SHA-256.
    struct Verified: Equatable {
        let width: Int
        let height: Int
        let bytes: Int64
        let sha256: String
    }

    /// All 68 originals, retrieved from their exact gallery URLs, geometry-checked and fully decoded, and recorded by byte
    /// length and SHA-256 (evidence: `0ad-verified-originals.json`). Keyed by `Shot.id`; transcribed without change.
    static let verified: [String: Verified] = [
        "behind_the_skenes": Verified(width: 1600, height: 900, bytes: 350829, sha256: "7cc8aec99fab38f94c7a025cdba897a0c42e4bb90395dd30874c283ad8e67312"),
        "a_valley_of_queens": Verified(width: 1600, height: 900, bytes: 371662, sha256: "dd84729a0c553130eccb6528148213879516a2b5e56552ef54a7ed115d357179"),
        "egyptian_morning_4k": Verified(width: 1600, height: 900, bytes: 472630, sha256: "77051b3c6d461ed2cc75d4ab9ad6596b7dbb001ba15b62d9331f3dd02cbc64f8"),
        "colossus_of_rhodes_by_nifa": Verified(width: 1600, height: 900, bytes: 388166, sha256: "1e3f9f13490f5d633039618f46b1d255aac79f3d38340850cbdc43b2335be9d2"),
        "brythonic_broch": Verified(width: 1600, height: 900, bytes: 670629, sha256: "25e1ede3dfc43235ce679853e70f632d4d3a7811c888aea6b07b91266708e32a"),
        "from_afar": Verified(width: 1600, height: 900, bytes: 329860, sha256: "d1f60c0762b7ad5a27d3b4eb733b0f48c204d7ddae593176cb059f9b1ebeb8a5"),
        "give_them_a_volley": Verified(width: 1600, height: 900, bytes: 398803, sha256: "af1d2909a16bdaedd64e04011036acffeefcc48efa98b2ebcd3b93bd86b8f323"),
        "gaul_wonder": Verified(width: 1600, height: 900, bytes: 715139, sha256: "d594cac6cd6aa3cad10406bee9a558261b5f9b393e3d26733ff2cf9dc224a598"),
        "giza_plateau": Verified(width: 1600, height: 900, bytes: 554837, sha256: "36b125791e5273e45ed9e7ea7b4e446a2d69f006dc9c23c0ec4afdda9619689b"),
        "greek_theatrics": Verified(width: 1600, height: 900, bytes: 792358, sha256: "3a53761fdb10a9c5ab6feac6bcffcea8861b0513043a23c3a4b9ada1149f19e7"),
        "han_wonder": Verified(width: 1600, height: 900, bytes: 568290, sha256: "37b1b866b3f6eb886e787009dc8ccd80739deaf108dee725e02566f144ac94e7"),
        "mausoleum_of_halicarnassus": Verified(width: 1600, height: 900, bytes: 632767, sha256: "7b46dd4976c220f0371fd0bcdcb51bb6db194918e30367d0a98279191270beaa"),
        "maximus_jupiter_meridias": Verified(width: 1600, height: 900, bytes: 676900, sha256: "a9600404d31abe32f0e796ca56d78a32012a3b3ff14c681fc543974d877fcf1c"),
        "sanctuary": Verified(width: 1600, height: 900, bytes: 672590, sha256: "b16792f179c690a8c79e8ca8258b61d297e385fa82ef8b3058f083bb3b3c02cc"),
        "shewolf": Verified(width: 1600, height: 900, bytes: 639888, sha256: "5244839875177062e1e23eb0fa09a698258a419a9bc283fd101fd3da9ed94b35"),
        "statuesquire": Verified(width: 1600, height: 900, bytes: 491731, sha256: "e6590c4e9f4af6765d52579b235b4ea331a3d91ce34ec9a2f009d69779e966b3"),
        "staff_meeting": Verified(width: 1600, height: 900, bytes: 789726, sha256: "95fbc0c276cd275fbf654700945d57095ab744f8b30fbd984e582f8c6dbe82ae"),
        "ship_is_wrecked": Verified(width: 1600, height: 900, bytes: 660200, sha256: "6eb9f8b4aac7467303b08eca46eab46e199e9839e953fc790b5aeb8d4e693376"),
        "stonehenge": Verified(width: 1600, height: 900, bytes: 634097, sha256: "016f49340e1d334a8ba862d09ef3d080f7c05bc6a3bbafb12ed1d36be4dedd9b"),
        "the_wonderful_ancient_world": Verified(width: 1600, height: 900, bytes: 503704, sha256: "21a5512c99a60152a697999c46520d99e5e937838db23771b2c1371761c88488"),
        "vale_of_tempe_2025": Verified(width: 1600, height: 900, bytes: 788522, sha256: "73399037a9b146031c63d59e1df80800801b70d35f8b8b97867069c7f76a8e9f"),
        "yearly_training_camp": Verified(width: 1600, height: 900, bytes: 931209, sha256: "16fad7873e4cef7290f9ab146b82f17517fa7e8b244bb611af475738486a7d8f"),
        "EgyptianPyramids": Verified(width: 1600, height: 900, bytes: 996664, sha256: "3c584d7b1fade99ab98393434cc08aede3f4cfab5a31c2177d7a456c7b521b8d"),
        "BritsAbroad": Verified(width: 1600, height: 900, bytes: 697539, sha256: "7ec5701bd518a82232311b593dcf2fa9a453b0557501b9181087fc4a47f55447"),
        "Kushcitycenter": Verified(width: 1600, height: 900, bytes: 697976, sha256: "1e73db657a5ac0c7efa07a52b96577edacef4be62f7a0c241efc638dd65c977a"),
        "BabylonParadise": Verified(width: 1600, height: 900, bytes: 996250, sha256: "b6f9b2fe602109c84571a99a29c13778d4ca79d28c82b6022e3875d6c80623c3"),
        "water-specular": Verified(width: 1600, height: 900, bytes: 470442, sha256: "78bcad56a9e4962ebe7bdec5936cf06af40043496cd4c12619a6b0b308c13c75"),
        "CarthaginianTown": Verified(width: 1600, height: 900, bytes: 986550, sha256: "6c4b372c1d1bf09f0dfb0f4ce77e4db081ff5cbaa2c4ad1aeaaaf8d4d29c5b97"),
        "PersianTradeRoute": Verified(width: 1600, height: 900, bytes: 1064392, sha256: "fcd5e3c3d83c956c4c2c73f5fd7e3aca4eacd9bac307022ec74364a9d6487af5"),
        "SpartanTown": Verified(width: 1600, height: 900, bytes: 1126942, sha256: "3102bb92e676849cce4eea1de81a3210e2ac4d311501b15362f2589b3ad2d6d5"),
        "MauryanColony": Verified(width: 1600, height: 900, bytes: 780868, sha256: "005d8e845286f7805c8494dac6cd135793dca6d3e8cf4fca60fe6f1cb71f706e"),
        "screenshot0088": Verified(width: 1280, height: 720, bytes: 1762711, sha256: "d6d7b0c8834bdde2a95ade031898a16f822f75e1239245a215487f29536a92ca"),
        "screenshot0024": Verified(width: 1600, height: 900, bytes: 491993, sha256: "6c50587688c553032083a8cbf4bd3bb8567c05763c4d6a2eb82a0cc8819be2ce"),
        "screenshot0050": Verified(width: 1600, height: 900, bytes: 417196, sha256: "ba9f43fc8b3efd0cd11645cb49da6c5bb702a90bf13c3ba583e420977a4f96c5"),
        "MacedonPort": Verified(width: 1600, height: 900, bytes: 798382, sha256: "1de7fd0a1ed64838974fbca51b08896b693c5aebff436827e656e3122b8ece86"),
        "magadhan-elephant-palms": Verified(width: 1920, height: 1080, bytes: 3824051, sha256: "dc38ce301e62335043c3227e65af0edfab3482327739640a48a58ee64080c739"),
        "screenshot0060": Verified(width: 1280, height: 720, bytes: 235126, sha256: "e607b9b006b6cbd655c6cef533d223a0eb2ace4e539ebfe6143361a56abf777d"),
        "desert-settlement": Verified(width: 1920, height: 1080, bytes: 3945391, sha256: "9132c311e0ee8aa66fb17f3f5df322ee348a3ca9988fa028c8eafb96f0d677a8"),
        "screenshot0072": Verified(width: 1600, height: 900, bytes: 553919, sha256: "3955f817c69cf45a2066fdc8c0caa8bdf65c040b5107174dc45eafd574e4be02"),
        "roman-temple-colonnade": Verified(width: 1280, height: 720, bytes: 1960482, sha256: "2c9d3b62cd478167e24a315f29cb1e8f2a117e8076b538e2bcf9ca903744b6aa"),
        "water-depth-rendering": Verified(width: 1600, height: 900, bytes: 468588, sha256: "a5ab20974fba71d035f031a8c009bd508925ae83aa31f2c4c964621715010831"),
        "Treasure": Verified(width: 1600, height: 900, bytes: 602127, sha256: "1b1194f4a37302eb0c77cfbc2834ffb9489de125a96b907aefbe44d01c351c2b"),
        "athenian_gymnasion": Verified(width: 1920, height: 1080, bytes: 1258101, sha256: "29015db7d1167a7314023a6b19303c59903ea3b59cc77fa4f12c7596636c5eae"),
        "blacksmiths": Verified(width: 1920, height: 1080, bytes: 660135, sha256: "c77224ec0f170641fae66be832bc02b5dd47a22d2d3597fb5cb888bec41c9a83"),
        "screenshot0343": Verified(width: 1716, height: 1019, bytes: 3108971, sha256: "844181849bc4971ee5ce303f12fdacb07adb384129738fdb92c232442b90909b"),
        "screenshot0344": Verified(width: 1920, height: 1080, bytes: 3777785, sha256: "05449afb93000de573bee17953034f8e220475daa60568e165ae5398718cbfde"),
        "cycladic_arcgipelago_6": Verified(width: 1600, height: 900, bytes: 388352, sha256: "ab8a2b81ec45b646318ca61819e8db749e6c0427b48ed5ac216ec50e5cef829d"),
        "Roman-Outpost": Verified(width: 1000, height: 562, bytes: 157466, sha256: "23caea1a518fc91cf0361369046d0f4d46675013c0a6304d921d516ff7aada3c"),
        "mauryan-structures": Verified(width: 1920, height: 1080, bytes: 798815, sha256: "8ed8b9db81db951ec8e07080289c9fb500fa8fe23618e81767e75c4f424ce33d"),
        "alpha-8-persianheavyinfantry": Verified(width: 1920, height: 1080, bytes: 1416925, sha256: "4b6c3ed18273859ed801b8d216a5d90997eb0d34f220f7dbe52e75727f30a37d"),
        "Mauryan-CC": Verified(width: 1000, height: 562, bytes: 90508, sha256: "b72a9c790a46d21d93785243cd683299e99cc1c9c95d0d3a6a6e689b6698fed6"),
        "0adpersia39-1": Verified(width: 748, height: 406, bytes: 201242, sha256: "b25e401e94e27f12cc1b3872394ca1f5e319f67b140496d3a29edede0b92af32"),
        "zagros-mountains": Verified(width: 1920, height: 1080, bytes: 532377, sha256: "71b4b57e3ff2294dcb4be4d41542aea90231fad44c1a340558a0dffe2e7063ab"),
        "alpha-8-persianbuildings": Verified(width: 1920, height: 1080, bytes: 1301975, sha256: "85de3f088993329c633f45c1b108bd7f0f4ff0d12aaaba4d51a80b35e4b89f4a"),
        "screenshot0095": Verified(width: 1920, height: 1440, bytes: 1936506, sha256: "f6e605e8b7eb508cedffe0a1ac579b8b21d4d7d5c4bf9788a648a1b557c94eb4"),
        "screenshot0144": Verified(width: 800, height: 666, bytes: 1197804, sha256: "2ef09a1462a0d8320d5bbd5b38caad52d04350877026f80c9fcd24078a6425b2"),
        "roman_buildings": Verified(width: 1920, height: 1080, bytes: 1242914, sha256: "57bc9b6028043f9e8cd916094c53e6447089560dc8b0fff821b2b33882f1e69a"),
        "screenshot0044": Verified(width: 1920, height: 1080, bytes: 586021, sha256: "424efe26ad7c5858e30b793e10dab2f7535c3a07eba4bacc62040165a3f4bde5"),
        "screenshot0101": Verified(width: 1920, height: 1080, bytes: 703055, sha256: "c86018cc2caae209d1bb2995ec67e96315d320ce320b3079cef92d1cbd345a6a"),
        "ambient-occlusion-romantemple": Verified(width: 1024, height: 613, bytes: 169589, sha256: "291944aa508db76147ebfb0c2643f3d1a76164610b04fe4474c49119c2faf079"),
        "0adceltbrochfort02": Verified(width: 849, height: 499, bytes: 107736, sha256: "997edcdaf7d835e92ea2dbc701c094c02aeef0c16cc19da7f2410e4c9eb7c8d4"),
        "0adceltbrochfort": Verified(width: 1625, height: 946, bytes: 1018888, sha256: "845f1b3fa519641e4b4ebe5423a894b9fbabcd88b9489fe1d27b2af1653b4d0e"),
        "celt_henge_monument-1": Verified(width: 1692, height: 936, bytes: 739289, sha256: "d9244c28c573820d9b60d4c6aab0a79b2c164edc77ed3ec7235795813fc0b143"),
        "gardensingame_ao_waterfalltest2": Verified(width: 1149, height: 945, bytes: 531856, sha256: "77c272901f639f12396190de5437e7b8c4eb857052ea4fa584d1bc014dbc7339"),
        "scr": Verified(width: 1920, height: 1080, bytes: 1865771, sha256: "b059362e857caae9218b787f7ce52c5688fb88bfacc76ebdcb97d0e9ada9ca25"),
        "tilt-shift-filter": Verified(width: 1713, height: 947, bytes: 293533, sha256: "b14e4236fdc226fb8052835c09b1390098aba9a5fc1065081b17cbde70bf7163"),
        "mauryan-shields-01": Verified(width: 1618, height: 684, bytes: 264246, sha256: "862d25b744a519f61c9e666c6788c947eb1cb44aaf3f5512ca825c8e4443a0f4"),
        "screenshot0279": Verified(width: 1920, height: 1080, bytes: 591407, sha256: "cacfd0161836e66cb916b0ac1db9d04f7dd6cb1c60bda1046f1f9dc89c40ef8b")
    ]

    /// Every publisher preview is a 640×360 single-frame WebP still; the page's own width and height say so, and the
    /// served headers matched for all 68. A preview is only a crop-approximate stand-in, never the original's framing.
    static let previewWidth = 640
    static let previewHeight = 360
    static let previewMIME = "image/webp"

    /// True only for the exact preview address of a pinned screenshot: the one place WebP is ever decoded.
    static func isPublishedPreview(_ url: URL) -> Bool { previewPin(for: url) != nil }

    /// A retrieved preview's exact length and SHA-256 (evidence: `preview-pin-entries.swift.txt`).
    struct PreviewPin: Equatable {
        let bytes: Int
        let sha256: String
    }

    /// The pin for exactly this preview address, if it belongs to a pinned screenshot.
    static func previewPin(for url: URL) -> PreviewPin? {
        guard let shot = shots.first(where: { $0.previewURL.absoluteString == url.absoluteString }),
              verified[shot.id] != nil else { return nil }
        return previewPins[shot.id]
    }

    /// True when `data` is exactly the pinned preview for `url`: its length and SHA-256 match. Checked before ImageIO sees a byte.
    static func isPinnedPreviewData(_ data: Data, for url: URL) -> Bool {
        guard let pin = previewPin(for: url), data.count == pin.bytes else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == pin.sha256
    }

    static let previewPins: [String: PreviewPin] = [
        "behind_the_skenes": PreviewPin(bytes: 22264, sha256: "ad6bf001a9728ce3c39f5893827ec7392e8b381a3551d1c0592cf389347166fb"),
        "a_valley_of_queens": PreviewPin(bytes: 31462, sha256: "9a2ca59af7292eef7a8def249206b4db0faec1417ad35f3cd1c3bedb8bf7f3b5"),
        "egyptian_morning_4k": PreviewPin(bytes: 34512, sha256: "0eff03ea9632764e98ef452344c5a07efaf4689f6992f8450d7a02a90a8daf1f"),
        "colossus_of_rhodes_by_nifa": PreviewPin(bytes: 33354, sha256: "d9a9fa8c7a7f62ecfc61326ca90e7fe87bb18b3d9248958933255074a771e0b1"),
        "brythonic_broch": PreviewPin(bytes: 64000, sha256: "371d251d0e1a1a52fd102cf5510a620ea1dcb4fd433b7d79f09d3bf786989987"),
        "from_afar": PreviewPin(bytes: 26048, sha256: "69d171e9074cfdfb29a30a85d63a832db4e9c3fc2722b1e6a00d3eabeb4f8d2f"),
        "give_them_a_volley": PreviewPin(bytes: 33062, sha256: "655948c5daa683418def59a57a71cba070daec52bd1c6433b489e3ce98d7b081"),
        "gaul_wonder": PreviewPin(bytes: 64514, sha256: "bde32d90b21b2366fee8138c64135b853fafb7fa237b4bb465b833c0d9fce060"),
        "giza_plateau": PreviewPin(bytes: 42656, sha256: "8d4b56a606654b884e4b30c9d1e7a79603173d98946930422ca7058e55709727"),
        "greek_theatrics": PreviewPin(bytes: 77090, sha256: "14d8c0c26b0364f864bf856e4582a33a3aa0593594ce338f749332f32015d651"),
        "han_wonder": PreviewPin(bytes: 51126, sha256: "3bae126c82aa3045d460e9a265075fc57a33e53a83e1b1e1ac6ccd677782acb7"),
        "mausoleum_of_halicarnassus": PreviewPin(bytes: 54100, sha256: "a0699c56b443fcda68d085b067d12d82f78b8a00a3b94a1de5a382f08dc94e19"),
        "maximus_jupiter_meridias": PreviewPin(bytes: 61950, sha256: "39091fc6c48874d0039057a804099c61b03e775a0b9b37680e82c93f06620d9b"),
        "sanctuary": PreviewPin(bytes: 57332, sha256: "4bcc7f1f708b64436d489c95659f5ab172f4a2a85f2c9925300ce0958d1ce034"),
        "shewolf": PreviewPin(bytes: 63748, sha256: "5937ad0f8e019f6a551cd507d55e79ba7da2d42d5cdd0351a94ec486e7878f15"),
        "statuesquire": PreviewPin(bytes: 40380, sha256: "6b93a5e50f2f8dee19063ac5b1555f618a9c9b70f5889b1d00288e46f3bf5beb"),
        "staff_meeting": PreviewPin(bytes: 78566, sha256: "c8b4ba1e3b9d0a63fdae50b27c1b9f7007df621cfad6fc95355412f9b0a94422"),
        "ship_is_wrecked": PreviewPin(bytes: 61316, sha256: "323d51b1e8d9d18462b2991ef5b6247da0bfe003ab60d6b9fe6190e23053df7c"),
        "stonehenge": PreviewPin(bytes: 54022, sha256: "23e350af8b0bf1db8e0aa8db440a2d4727d57457415d1eabbb43c8d0832fb728"),
        "the_wonderful_ancient_world": PreviewPin(bytes: 43482, sha256: "a12075b7ad4eaaf6aa37b5f4ffa6dab864a9467ebad3be34aee5e5ac10a9c449"),
        "vale_of_tempe_2025": PreviewPin(bytes: 64516, sha256: "5c2a5514bc73201db44d4b361bf409707675e8b888bd8e9638fce3d782856bb9"),
        "yearly_training_camp": PreviewPin(bytes: 87844, sha256: "cd32fc7ab9f8d4c13392fcb7c2abaca4e6e3f034fc5923cb3784003c591ad893"),
        "EgyptianPyramids": PreviewPin(bytes: 68568, sha256: "8d34e15d5c6a0f3e4a02b0dcabd7c7a9f324907d82866d91dee5b52aa4861f0e"),
        "BritsAbroad": PreviewPin(bytes: 56534, sha256: "eeec5c0504551e095579f6da585d8b9f7d1778bb75f569fe55f4f1c4c6d00e25"),
        "Kushcitycenter": PreviewPin(bytes: 63850, sha256: "7ec159a081a5e352142dadf80e1ecc7354b60c518c3888607b02f14d9f832207"),
        "BabylonParadise": PreviewPin(bytes: 74978, sha256: "d2142aec2752dcd99807a765d719b19c69e307f4344d928fa5c48db131f8e505"),
        "water-specular": PreviewPin(bytes: 52732, sha256: "19d5f094c2aab2cd5b09d88bfe37ca6264fc4b3626fa2be534cbf513a755f81c"),
        "CarthaginianTown": PreviewPin(bytes: 77464, sha256: "b81d8235d412ad7a5a7e004abca29292fef61d13c6a0c5052d49fadd2bba4b98"),
        "PersianTradeRoute": PreviewPin(bytes: 83788, sha256: "7d2083f804731b841814bfe327482f0da235ba22696a34d063162d2333698109"),
        "SpartanTown": PreviewPin(bytes: 85184, sha256: "f6d0ff3265165667ae52a26021f54046460df06c732988c7f95dbc72128b2a41"),
        "MauryanColony": PreviewPin(bytes: 64770, sha256: "49c7abe326e54c6f06fa4814d8836d93d5e62e62c96e243e2131da96a2a6a5a5"),
        "screenshot0088": PreviewPin(bytes: 61842, sha256: "b38e3d2e9b5858f261acb832e6156d2a72dbb6f0a300fba699d2f889e0557432"),
        "screenshot0024": PreviewPin(bytes: 63182, sha256: "b521d8d17ae271fb98b8a8f72b8ee3c3ff817df8e3b7c0fc1ba274c6deeb2a24"),
        "screenshot0050": PreviewPin(bytes: 52030, sha256: "0f2ef013ccccb187aeaee30e9533a6c84061daf9bd827f22f850acfacc468650"),
        "MacedonPort": PreviewPin(bytes: 66362, sha256: "bf6a3dff30b9b4045ceb51a5d468a87138d34544ef9c86d3d96473018fe5f3d1"),
        "magadhan-elephant-palms": PreviewPin(bytes: 57364, sha256: "7b61e99ddfe03dee2582c8f8772cdde581b4657d00cf791f501be022d5314f04"),
        "screenshot0060": PreviewPin(bytes: 36774, sha256: "ec655313508929ae5d5b7dea652affaa26c576cac7179f6d6eb98b57e19a6f14"),
        "desert-settlement": PreviewPin(bytes: 53386, sha256: "ca91b9ab762c5d048328a769457828dec0af408de3bdefc4aeb62a03839fea27"),
        "screenshot0072": PreviewPin(bytes: 62034, sha256: "22aa313c9d8c66cb3b6db9cfbe5afc72f71770735f6346818c148dc3472864a3"),
        "roman-temple-colonnade": PreviewPin(bytes: 73640, sha256: "a469a8827fa15102c7790ff5d7a3f62bda72e6814084eca29fc2dc86e18d2ee6"),
        "water-depth-rendering": PreviewPin(bytes: 60096, sha256: "b5d50babec1f066966fa7a5b9c298669e490f6611cc0dbd831db9aa6fc646840"),
        "Treasure": PreviewPin(bytes: 47924, sha256: "1700d5ea840688da3b761d6aaaeadca48c6fbc81536aae72a56a5d0a8b9c03cc"),
        "athenian_gymnasion": PreviewPin(bytes: 86842, sha256: "ed18781501edf2f18cc6721df83e4b2227056dadfedb1737da3ddb97ef21ff99"),
        "blacksmiths": PreviewPin(bytes: 39680, sha256: "3f856a4fb20a8e0ba9c58f1cedf20bcb962a41ab7d8f3592027ca2697794ea30"),
        "screenshot0343": PreviewPin(bytes: 37514, sha256: "64f007a6b4a9db0f5825b7f5cff0c43b99f00202d7cd340ff3b42cc6c779d0cb"),
        "screenshot0344": PreviewPin(bytes: 47518, sha256: "9545aa4c4c21992b4145cf293cdfc1428620d82eba4daf5f2336980a59012d19"),
        "cycladic_arcgipelago_6": PreviewPin(bytes: 25502, sha256: "bc92d5d3699462cd350ed6cd6deecc8a3bc9889dc17a4e0168d4e6f2c758d9e1"),
        "Roman-Outpost": PreviewPin(bytes: 48428, sha256: "20465dfaf41d62b4d7d40fe1c09e5f54e14e7ffa551e4251d26c7305fe4ef80a"),
        "mauryan-structures": PreviewPin(bytes: 79968, sha256: "eaa503fb5d77211b05bbb6f8fc6a43ce46e1254077884376cda64d0c3603c597"),
        "alpha-8-persianheavyinfantry": PreviewPin(bytes: 90766, sha256: "6e5c6c257949ad2ff4e1458b45c2f1c1e87fb350bce428b8e393012167c136bc"),
        "Mauryan-CC": PreviewPin(bytes: 24672, sha256: "c47864ba133728462f55be471c2a9c182c5481b71c8edb332e8054cf58197d92"),
        "0adpersia39-1": PreviewPin(bytes: 70772, sha256: "57bb7915bfe06c2dc4984c42810a338404d8f941831e3fb1bfa8adbe4005f725"),
        "zagros-mountains": PreviewPin(bytes: 49102, sha256: "4b48df24df71feb04c368d498adfed9f40f6ff7a3a0aec12731c87a0e3f5b462"),
        "alpha-8-persianbuildings": PreviewPin(bytes: 67534, sha256: "c8248299bcc3db5b5028757e0bce332754915e4e5ad9772c2813b89c17b4af87"),
        "screenshot0095": PreviewPin(bytes: 79906, sha256: "5bbf7e10f9d6eb646f6ec33d340086a78c691301c53633c4b8e4579e56dff385"),
        "screenshot0144": PreviewPin(bytes: 77390, sha256: "0aec0ea8570b360a8e52f7cdb0da050c2b81effab2eb504c31174e91098ee62e"),
        "roman_buildings": PreviewPin(bytes: 83646, sha256: "e168fb5fe424269174d39f22efdcc405ea9fb073656535e74465db77e4644418"),
        "screenshot0044": PreviewPin(bytes: 56538, sha256: "c7f8db180aa59fdfaffe2dc79681db200b745c7a1af7ed65d0bec8edadaf4017"),
        "screenshot0101": PreviewPin(bytes: 72510, sha256: "b46f1cda818cc9621e5889553d5ab2a34ea90045c5b2bc08af7d17a0c73b06f2"),
        "ambient-occlusion-romantemple": PreviewPin(bytes: 50632, sha256: "a9ec8d5e0cafb151045f24c57e389f2554338568061976da63e30780ea6867fa"),
        "0adceltbrochfort02": PreviewPin(bytes: 24722, sha256: "2badf2fef3cb576f7199b34eee6e1abbd157fedca001c5fd80cbfa7098a6c9c2"),
        "0adceltbrochfort": PreviewPin(bytes: 77820, sha256: "9b572e2c9ab1e0adf7bdb1f5d17fb461def884fa66cf7c57a4c4a10fcbcc26c0"),
        "celt_henge_monument-1": PreviewPin(bytes: 77160, sha256: "4c9e8a2accdcca1fc3f52a47e159e1c21d50a1b913b80c47b233dc4be5324979"),
        "gardensingame_ao_waterfalltest2": PreviewPin(bytes: 59444, sha256: "d220b0dd43bf571f260ceb4d1d68045ebedeaec9abcba54c69e3754abec61279"),
        "scr": PreviewPin(bytes: 20666, sha256: "e9a15377d13ae612b943d30489a8839f5b3a863c9d43372a8d4926f30c6668e5"),
        "tilt-shift-filter": PreviewPin(bytes: 16524, sha256: "63845a96e836a9ed8bf58b36ca5d74c7e4bc9c3262d8e5e981bec8d4243a2c9a"),
        "mauryan-shields-01": PreviewPin(bytes: 34474, sha256: "89fa8bec05dce6675ba5f65cf51865c012d6a1d1169d66cd43fbf54af901d1ca"),
        "screenshot0279": PreviewPin(bytes: 53402, sha256: "4c87fd6342f372f43fbbf2e2424bded833171ab0c9552da23d635ef012782ebb")
    ]

    /// One gallery entry exactly as published: the link's file name and the thumbnail's, both percent-encoded as in the
    /// page, and the figcaption.
    struct Shot: Equatable {
        let original: String
        let preview: String
        let title: String

        init(_ original: String, _ preview: String, _ title: String) {
            self.original = original
            self.preview = preview
            self.title = title
        }

        /// The original's file name without its extension, with the page's `%20` as a hyphen.
        var id: String { (original as NSString).deletingPathExtension.replacingOccurrences(of: "%20", with: "-") }
        var originalURL: URL { URL(string: ZeroADCatalogAdapter.media + original)! }
        var previewURL: URL { URL(string: ZeroADCatalogAdapter.media + preview)! }
        var mime: String { original.hasSuffix(".png") ? "image/png" : "image/jpeg" }
    }

    /// The gallery's 68 screenshots, in the publisher's order.
    static let shots: [Shot] = [
        Shot("behind_the_skenes.jpg", "behind_the_skenes_hu_b4de7780e0e8ead2.webp", "Behind the Skenes"),
        Shot("a_valley_of_queens.jpg", "a_valley_of_queens_hu_29b39d962be05c44.webp", "A Valley of Queens"),
        Shot("egyptian_morning_4k.jpg", "egyptian_morning_4k_hu_635bb71275d4dd9c.webp", "Egyptian Morning"),
        Shot("colossus_of_rhodes_by_nifa.jpg", "colossus_of_rhodes_by_nifa_hu_3b7796dadce941d7.webp", "Colossus of Rhodes by nifa"),
        Shot("brythonic_broch.jpg", "brythonic_broch_hu_178d20ac0b68290f.webp", "Brythonic Broch"),
        Shot("from_afar.jpg", "from_afar_hu_85686ac9b6828282.webp", "From Afar"),
        Shot("give_them_a_volley.jpg", "give_them_a_volley_hu_e8100f24dc3f6788.webp", "Give Them A Volley"),
        Shot("gaul_wonder.jpg", "gaul_wonder_hu_a80037f6451f9ab5.webp", "Gaul Wonder"),
        Shot("giza_plateau.jpg", "giza_plateau_hu_35fc9ea939a615b7.webp", "Giza Plateau"),
        Shot("greek_theatrics.jpg", "greek_theatrics_hu_3a638a5c49c88350.webp", "Greek Theatrics"),
        Shot("han_wonder.jpg", "han_wonder_hu_e5fda862e7ebee14.webp", "Han Wonder"),
        Shot("mausoleum_of_halicarnassus.jpg", "mausoleum_of_halicarnassus_hu_bf50757f517ec47e.webp", "Mausoleum of Halicarnassus"),
        Shot("maximus_jupiter_meridias.jpg", "maximus_jupiter_meridias_hu_fc371b07b20cc083.webp", "Maximus Jupiter Meridias"),
        Shot("sanctuary.jpg", "sanctuary_hu_9508221744ec60df.webp", "Sanctuary"),
        Shot("shewolf.jpg", "shewolf_hu_8d7cd433671f6367.webp", "She-Wolf"),
        Shot("statuesquire.jpg", "statuesquire_hu_7fb02e883b934170.webp", "Statuesquire"),
        Shot("staff_meeting.jpg", "staff_meeting_hu_7520356e0665c7df.webp", "Staff Meeting"),
        Shot("ship_is_wrecked.jpg", "ship_is_wrecked_hu_31a3defa416d6a27.webp", "Ship Is Wrecked"),
        Shot("stonehenge.jpg", "stonehenge_hu_6e4882e74e0cc0e6.webp", "Stonehenge"),
        Shot("the_wonderful_ancient_world.jpg", "the_wonderful_ancient_world_hu_32204d432c0e3522.webp", "The Wonderful Ancient World"),
        Shot("vale_of_tempe_2025.jpg", "vale_of_tempe_2025_hu_3829048e19ad7cbd.webp", "Vale of Tempe 2025"),
        Shot("yearly_training_camp.jpg", "yearly_training_camp_hu_a3ccb4096a03ae2e.webp", "Yearly Training Camp"),
        Shot("EgyptianPyramids.jpg", "EgyptianPyramids_hu_f2509a15d1aff7bd.webp", "Egyptian Pyramids"),
        Shot("BritsAbroad.jpg", "BritsAbroad_hu_cd1e96d794130b12.webp", "Brits Abroad!"),
        Shot("Kushcitycenter.jpg", "Kushcitycenter_hu_41e80b579b7786e8.webp", "Kush City Center"),
        Shot("BabylonParadise.jpg", "BabylonParadise_hu_f252a858caf421ca.webp", "Babylon Paradise"),
        Shot("water-specular.jpg", "water-specular_hu_72dfb7d5f8c7366c.webp", "Mediterranean Waves"),
        Shot("CarthaginianTown.jpg", "CarthaginianTown_hu_d2a31b720e11e3e7.webp", "Carthaginian Town"),
        Shot("PersianTradeRoute.jpg", "PersianTradeRoute_hu_822bccd1ae9c56f2.webp", "Persian Trade Route"),
        Shot("SpartanTown.jpg", "SpartanTown_hu_bbce9d5ac4a832bc.webp", "Spartan Town"),
        Shot("MauryanColony.jpg", "MauryanColony_hu_334ae200ddf15969.webp", "Mauryan Colony"),
        Shot("screenshot0088.png", "screenshot0088_hu_9ed48a9b2849429f.webp", "Favored Son of Carthage"),
        Shot("screenshot0024.jpg", "screenshot0024_hu_48fd7e5fd0a2244b.webp", "Destruction"),
        Shot("screenshot0050.jpg", "screenshot0050_hu_4b0db26b79a0db5d.webp", "Roman City"),
        Shot("MacedonPort.jpg", "MacedonPort_hu_864e048ebcd3510d.webp", "Macedon Port"),
        Shot("magadhan-elephant-palms.png", "magadhan-elephant-palms_hu_9ba103ef43f6bdf6.webp", "Magadhan Elephant in Palms"),
        Shot("screenshot0060.jpg", "screenshot0060_hu_ce90e452506aa6a1.webp", "Whales"),
        Shot("desert-settlement.png", "desert-settlement_hu_e63388405300808d.webp", "Desert Settlement"),
        Shot("screenshot0072.jpg", "screenshot0072_hu_14e72dc0b0d291db.webp", "Island Life"),
        Shot("roman-temple-colonnade.png", "roman-temple-colonnade_hu_b9ee2fb982f413a2.webp", "Roman Temple Colonnade"),
        Shot("water-depth-rendering.jpg", "water-depth-rendering_hu_5dfb758eff2fd363.webp", "Water Depth Rendering"),
        Shot("Treasure.jpg", "Treasure_hu_5829225b2fb880f5.webp", "Treasure"),
        Shot("athenian_gymnasion.jpg", "athenian_gymnasion_hu_a0df0d95553577a6.webp", "Athenian Gymnasion"),
        Shot("blacksmiths.jpg", "blacksmiths_hu_964385c6a7cac2fa.webp", "Blacksmiths"),
        Shot("screenshot0343.png", "screenshot0343_hu_65bed7b02fc2842.webp", "Desert Oasis"),
        Shot("screenshot0344.png", "screenshot0344_hu_d49a354df971d6e6.webp", "Carthage"),
        Shot("cycladic_arcgipelago_6.jpg", "cycladic_arcgipelago_6_hu_86cc0b513c8a9808.webp", "Cycladic Archipelago"),
        Shot("Roman%20Outpost.jpeg", "Roman%20Outpost_hu_55f4cc62e2549c71.webp", "Roman Outpost"),
        Shot("mauryan-structures.jpg", "mauryan-structures_hu_1ce28be888047240.webp", "Mauryan Structures"),
        Shot("alpha-8-persianheavyinfantry.jpg", "alpha-8-persianheavyinfantry_hu_1a45df19e0bef08d.webp", "Persian Heavy Infantry"),
        Shot("Mauryan%20CC.jpeg", "Mauryan%20CC_hu_20e377bc8301058.webp", "Mauryan CC"),
        Shot("0adpersia39-1.jpg", "0adpersia39-1_hu_a6ba4d6b4fe99425.webp", "Persian Temple"),
        Shot("zagros-mountains.jpg", "zagros-mountains_hu_73e0f8de82394885.webp", "Zagros Mountains"),
        Shot("alpha-8-persianbuildings.jpg", "alpha-8-persianbuildings_hu_23d0fc80543ca023.webp", "Persian Buildings"),
        Shot("screenshot0095.jpg", "screenshot0095_hu_6eb242998a5bdbdd.webp", "Roman Town"),
        Shot("screenshot0144.png", "screenshot0144_hu_61d63e487301fab1.webp", "Temple of Vesta"),
        Shot("roman_buildings.jpg", "roman_buildings_hu_f53905a6986bf8bf.webp", "Roman Buildings"),
        Shot("screenshot0044.jpg", "screenshot0044_hu_3c248576f92f7997.webp", "Iberian Town"),
        Shot("screenshot0101.jpg", "screenshot0101_hu_124e838e5db5bc3f.webp", "Pericles"),
        Shot("ambient-occlusion-romantemple.jpg", "ambient-occlusion-romantemple_hu_254924e0d89b7ba5.webp", "Graphical Feature -- Ambient Occlusion maps"),
        Shot("0adceltbrochfort02.jpg", "0adceltbrochfort02_hu_f91b14b6a8402555.webp", "Britons - Fortress"),
        Shot("0adceltbrochfort.jpg", "0adceltbrochfort_hu_7bcb724c3a05dab1.webp", "A Britons Town"),
        Shot("celt_henge_monument-1.jpg", "celt_henge_monument-1_hu_d0b74a050c6d83ac.webp", "Celtic Wonder -- Stonehenge"),
        Shot("gardensingame_ao_waterfalltest2.jpg", "gardensingame_ao_waterfalltest2_hu_1794b8dc3d440066.webp", "Persian Wonder -- Hanging Gardens of Babylon"),
        Shot("scr.png", "scr_hu_920febcda34b1248.webp", "Graphical Features in Atlas (as of November 2012)"),
        Shot("tilt-shift-filter.jpg", "tilt-shift-filter_hu_79d914c86fec8ff8.webp", "Graphical Features -- Depth of Field, Distance Fog"),
        Shot("mauryan-shields-01.jpg", "mauryan-shields-01_hu_6b5f6e0f71be2f1.webp", "Mauryan Shields"),
        Shot("screenshot0279.jpg", "screenshot0279_hu_7010a754b9f01653.webp", "Rubble and Waves")
    ]

    static func shot(_ id: String) -> Shot? { shots.first { $0.id == id } }

    /// A pinned row has its original's exact address and size; every other row is a text card whose every address is the
    /// gallery page, so nothing is requested for it.
    static func reference(for shot: Shot, pins: [String: Verified]) -> WallpaperReference {
        let pin = pins[shot.id]
        return WallpaperReference(
            providerIdentifier: RemoteProviderID.zeroAD.rawValue, wallpaperID: shot.id,
            sourcePageURL: gallery, originalURL: pin != nil ? shot.originalURL : gallery,
            previewURL: pin != nil ? shot.previewURL : gallery, thumbnailURL: pin != nil ? shot.previewURL : gallery,
            width: pin?.width ?? 0, height: pin?.height ?? 0, uploader: nil, tags: ["screenshot", "0 A.D."],
            cachedLocalPath: nil, title: shot.title, license: "cc-by-sa", licenseVersion: "3.0", licenseURL: licenseURL,
            catalog: CatalogRecord(credit: credit, browseOnly: pin == nil))
    }

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        // No screenshot names a maker, so a creator pivot has nothing to show.
        let matches = options.creator != nil ? [] : Self.shots.map { Self.reference(for: $0, pins: pins) }.filter { item in
            query.isEmpty || ([item.displayTitle, Self.credit] + item.tags).contains { $0.localizedStandardContains(query) }
        }
        // Bounded pages of the local list; a page past the last is empty and never repeats an earlier one.
        let currentPage = max(1, page)
        let lastPage = max(1, (matches.count + Self.pageSize - 1) / Self.pageSize)
        let slice = currentPage > lastPage ? [] : Array(matches.dropFirst((currentPage - 1) * Self.pageSize).prefix(Self.pageSize))
        return RemoteSearchPage(wallpapers: slice, currentPage: currentPage, lastPage: lastPage,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record itself: nothing is read from the site, so nothing can drift under a saved reference.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let shot = Self.shot(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        return Self.reference(for: shot, pins: pins)
    }

    // MARK: Policy

    /// Exact equality with a reviewed screenshot's own address: its original, or (for a preview) its published WebP.
    /// Nothing else on the host, and no other screenshot's file, is ever allowed.
    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        guard pins[id] != nil, let shot = Self.shot(id) else { return false }
        return url.absoluteString == (original ? shot.originalURL : shot.previewURL).absoluteString
    }

    /// Only the gallery page itself, for a screenshot in the list.
    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.shot(id) != nil && url.absoluteString == Self.gallery.absoluteString
    }

    func expectedSHA256(for id: String) -> String? { pins[id]?.sha256 }

    /// The reviewed file's exact length and the type its extension names, on top of the library's SHA-256 and decode checks.
    func validateDownload(_ file: URL, response: HTTPURLResponse, for reference: WallpaperReference) throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        guard let pinned = pins[reference.wallpaperID], let shot = Self.shot(reference.wallpaperID),
              size == pinned.bytes, response.mimeType?.lowercased() == shot.mime else { throw RemoteProviderError.mediaRejected }
    }
}
