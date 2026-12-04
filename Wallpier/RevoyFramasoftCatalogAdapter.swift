import Foundation

// David Revoy's illustrations for Framasoft, from the creator-controlled Pepper&Carrot gallery
// (www.peppercarrot.com/en/artworks/framasoft.html), as one dated, pinned snapshot.
//
// Snapshot: taken 2026-12-03 from the gallery and each work's own viewer page. The gallery links 127 works; 126 are
// listed below, newest first as the publisher lists them (2017-04-24 ... 2025-04-28). The one left out,
// `2023-05-20_Dorlotons-Degooglisons`, publishes an original beyond `CatalogLibrary.maximumImagePixels`, so it stays
// ineligible rather than being shrunk or substituted. Nothing outside this list, and nothing from the gallery root,
// is ever treated as licensed.
//
// Rights: each work's own viewer page states `"Title" by David Revoy, framasoft.org − CC-BY 4.0 − AI derivation
// prohibited`, linking the canonical CC BY 4.0 deed and the author's licence update. The credit therefore carries the
// author's name, the commissioning site and the AI-derivation notice; Wallpier only displays, sets and saves these
// pictures and never feeds them to any model.
//
// Media: the pinned `hi-res` JPEG is the original, at the exact pixel size the page publishes (many are not wallpaper
// shaped: squares, banners and posters are kept as published and shown with the usual Fit, Fill or Center); the pinned
// `low-res` JPEG is the preview and thumbnail. Search uses this manifest only, 30 works a page. Refresh re-reads the
// work's own page and requires every pinned fact (title, credit, licence, notice, date, size, both media addresses)
// to be unchanged.

struct RevoyFramasoftCatalogAdapter: CatalogAdapter {
    let id: RemoteProviderID = .revoyFramasoft
    let endpoint = URL(string: "https://www.peppercarrot.com/en/artworks/framasoft.html")!
    let hosts: Set<String> = ["www.peppercarrot.com"]

    static let artist = "David Revoy"
    static let creator = CatalogCreator(id: "david-revoy", name: artist)
    static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let credit = "\(artist) · framasoft.org · AI derivation prohibited"
    static let snapshotDate = "2026-12-03"
    static let pageSize = 30
    static let snapshotDescription = "Searches 126 of the 127 David Revoy illustrations for Framasoft that Pepper&Carrot lists, as of \(snapshotDate). One work with an oversized original is left out"
    private static let site = "https://www.peppercarrot.com"
    private static let media = "\(site)/0_sources/0ther/framasoft"
    private static let noticeLink = "https://www.davidrevoy.com/article1178/license-update-ai-derivation-prohibited-on-all-my-art-lore-stories-and-comics"

    /// One reviewed work: the publisher's file stem (without `_by-David-Revoy`), title, creation date and original size.
    struct Work: Equatable {
        let stem: String
        let title: String
        let date: String
        let width: Int
        let height: Int

        var id: String { "\(stem)_by-David-Revoy" }
    }

    /// The one gallery work whose published original exceeds the library's pixel limit; never offered.
    static let oversizedID = "2023-05-20_Dorlotons-Degooglisons_by-David-Revoy"

    /// In the publisher's listing order, newest first; search shows it as is.
    static let works: [Work] = [
        Work(stem: "2025-04-28_Peertube_AMA", title: "Peertube AMA", date: "2025-04-28", width: 6160, height: 3465),
        Work(stem: "2025-04-15_Sepia-vector", title: "Sepia vector", date: "2025-04-15", width: 3840, height: 2160),
        Work(stem: "2025-04-15_Peertube_main", title: "Peertube main", date: "2025-04-15", width: 6160, height: 3465),
        Work(stem: "2024-11-19_07_Envole", title: "07 Envole", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_06_Peertube_7", title: "06 Peertube 7", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_05_Peertube-app", title: "05 Peertube app", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_04_Framaspace-et-Paheko", title: "04 Framaspace et Paheko", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_03_Framamia-et-Lokas", title: "03 Framamia et Lokas", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_02_Coin-Coin-Bilan", title: "02 Coin Coin Bilan", date: "2024-11-19", width: 6160, height: 3465),
        Work(stem: "2024-11-19_01_20-ans", title: "01 20 ans", date: "2024-11-19", width: 7880, height: 4412),
        Work(stem: "2023-11-13_banner_monster-A", title: "Banner monster A", date: "2023-11-13", width: 3998, height: 1800),
        Work(stem: "2023-11-13_banner", title: "Banner", date: "2023-11-13", width: 7997, height: 5711),
        Work(stem: "2023-09-22_Framasoft-Campaign-2023", title: "Framasoft Campaign 2023", date: "2023-09-22", width: 5422, height: 3840),
        Work(stem: "2023-06-07_Mobilizon-stronger-against-spam", title: "Mobilizon stronger against spam", date: "2023-06-07", width: 3200, height: 2400),
        Work(stem: "2023-05-20_Framalistes", title: "Framalistes", date: "2023-05-20", width: 6160, height: 3465),
        Work(stem: "2023-05-20_Framagroupes", title: "Framagroupes", date: "2023-05-20", width: 6160, height: 3465),
        Work(stem: "2023-02-24_Service-Framindmap", title: "Service Framindmap", date: "2023-02-24", width: 4160, height: 2340),
        Work(stem: "2023-02-17_I-am-a-Teapot-418-Error", title: "I am a Teapot 418 Error", date: "2023-02-17", width: 4057, height: 2279),
        Work(stem: "2023-02-11_Another-error-page_301-308", title: "Another error page 301 308", date: "2023-02-11", width: 4160, height: 2340),
        Work(stem: "2023-02-10_Service-Framavox", title: "Service Framavox", date: "2023-02-10", width: 4160, height: 2340),
        Work(stem: "2023-02-10_Another-error-page", title: "Another error page", date: "2023-02-10", width: 4160, height: 2340),
        Work(stem: "2022-12-08_Special-Thanks", title: "Special Thanks", date: "2022-12-08", width: 4400, height: 3600),
        Work(stem: "2022-11-25_Peertube-v5", title: "Peertube v5", date: "2022-11-25", width: 3840, height: 2160),
        Work(stem: "2022-11-10_Framaspace-login-screen", title: "Framaspace login screen", date: "2022-11-10", width: 4541, height: 2600),
        Work(stem: "2022-11-01_Mobilizon-v3", title: "Mobilizon v3", date: "2022-11-01", width: 2679, height: 1592),
        Work(stem: "2022-10-30_Mastodon-and-Peertube", title: "Mastodon and Peertube", date: "2022-10-30", width: 3022, height: 2200),
        Work(stem: "2022-10-19_Service-Framateam", title: "Service Framateam", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Peertube-Search", title: "Peertube Search", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Framaspace", title: "Framaspace", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Emancip-Asso", title: "Emancip Asso", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Echo-Network", title: "Echo Network", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Collectivisons-Convivialisons", title: "Collectivisons Convivialisons", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-10-19_Coin-coin", title: "Coin coin", date: "2022-10-19", width: 4160, height: 2340),
        Work(stem: "2022-05-23_lets-leave-planet-GAFAM-NATU-BATX", title: "Lets leave planet GAFAM NATU BATX", date: "2022-05-23", width: 4960, height: 3508),
        Work(stem: "2022-03-16_Mobilizon-Search-Rose", title: "Mobilizon Search Rose", date: "2022-03-16", width: 1568, height: 1040),
        Work(stem: "2022-02-01_Poster-Framasoft-2022", title: "Poster Framasoft 2022", date: "2022-02-01", width: 5098, height: 7200),
        Work(stem: "2021-10-12_G4_Contributions", title: "G4 Contributions", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_G3_Yakforms", title: "G3 Yakforms", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_G2_Mobilizon", title: "G2 Mobilizon", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_G1_Peertube", title: "G1 Peertube", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F8_Soutiens-divers", title: "F8 Soutiens divers", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F7_Annuaire-mediation-numerique", title: "F7 Annuaire mediation numerique", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F6_Benevalibre", title: "F6 Benevalibre", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F5_CHATONS", title: "F5 CHATONS", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F4_Contribateliers", title: "F4 Contribateliers", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F3_Pytitions", title: "F3 Pytitions", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F2_Coalition", title: "F2 Coalition", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_F1_Manifeste", title: "F1 Manifeste", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_E4_Documentation", title: "E4 Documentation", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_E3_Metacartes", title: "E3 Metacartes", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_E2_Resolu", title: "E2 Resolu", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_E1_Mooc-Chatons", title: "E1 Mooc Chatons", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_D4_Alternative-a-Framasoft", title: "D4 Alternative a Framasoft", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_D3_Support", title: "D3 Support", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_D2_Infrastructure", title: "D2 Infrastructure", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_D1_Accueil-des-services", title: "D1 Accueil des services", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C6_Upload", title: "C6 Upload", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C5_Des-Livres-En-Commun", title: "C5 Des Livres En Commun", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C4_Framalang", title: "C4 Framalang", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C3_Framablog", title: "C3 Framablog", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C2_Medias", title: "C2 Medias", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_C1_Rencontres", title: "C1 Rencontres", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_B4_Degooglisons", title: "B4 Degooglisons", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_B3_Framaforms", title: "B3 Framaforms", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_B2_Framapad", title: "B2 Framapad", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_B1_Framadate", title: "B1 Framadate", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_A4_Deconne", title: "A4 Deconne", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_A3_Equipe-salariee", title: "A3 Equipe salariee", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_A2_Campagnes-de-dons", title: "A2 Campagnes de dons", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_A1_Vie-Interne", title: "A1 Vie Interne", date: "2021-10-12", width: 1800, height: 1800),
        Work(stem: "2021-10-12_00_banner", title: "00 banner", date: "2021-10-12", width: 5760, height: 1200),
        Work(stem: "2021-10-12_00_Face", title: "00 Face", date: "2021-10-12", width: 1680, height: 2400),
        Work(stem: "2021-05-20_Maintenance_illustration", title: "Maintenance illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Framatalk_illustration", title: "Framatalk illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Framapad_illustration", title: "Framapad illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Framaforms_illustration", title: "Framaforms illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Framadate_illustration", title: "Framadate illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Framacalc_illustration", title: "Framacalc illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Erreur-500_illustration", title: "Erreur 500 illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-05-20_Erreur-404_illustration", title: "Erreur 404 illustration", date: "2021-05-20", width: 4160, height: 2340),
        Work(stem: "2021-04-22_Certificate-background-for-UPLOAD", title: "Certificate background for UPLOAD", date: "2021-04-22", width: 3600, height: 5084),
        Work(stem: "2021-04-20_Peertube_Live_appicon_gradient", title: "Peertube Live appicon gradient", date: "2021-04-20", width: 1536, height: 1536),
        Work(stem: "2020-12-11_peertube-V3", title: "Peertube V3", date: "2020-12-11", width: 3840, height: 1747),
        Work(stem: "2020-12-11_peertube-V3-beta", title: "Peertube V3 beta", date: "2020-12-11", width: 3840, height: 1747),
        Work(stem: "2020-12-04_chatons-et-cloud-vers-le-future", title: "Chatons et cloud vers le future", date: "2020-12-04", width: 3840, height: 1747),
        Work(stem: "2020-11-18_periode-hors-confinement", title: "Periode hors confinement", date: "2020-11-18", width: 3840, height: 1747),
        Work(stem: "2020-11-11_refonte_nav-contact-soutenir", title: "Refonte nav contact soutenir", date: "2020-11-11", width: 3840, height: 1747),
        Work(stem: "2020-11-06_la-grande-vague", title: "La grande vague", date: "2020-11-06", width: 3840, height: 1747),
        Work(stem: "2020-10-08-mobilizon-illustration-E_404", title: "Mobilizon illustration E 404", date: "2020-10-08", width: 2616, height: 1698),
        Work(stem: "2020-10-06_silhouette-pack", title: "Silhouette pack", date: "2020-10-06", width: 5234, height: 2189),
        Work(stem: "2020-10-06_Rose", title: "Rose", date: "2020-10-06", width: 1280, height: 1280),
        Work(stem: "2020-10-06_Mobilizon-footer_illustration", title: "Mobilizon footer illustration", date: "2020-10-06", width: 9556, height: 5478),
        Work(stem: "2020-10-06-mobilizon-illustration-D_realisation", title: "Mobilizon illustration D realisation", date: "2020-10-06", width: 3840, height: 2719),
        Work(stem: "2020-10-06-mobilizon-illustration-C_groupe", title: "Mobilizon illustration C groupe", date: "2020-10-06", width: 3840, height: 2719),
        Work(stem: "2020-10-06-mobilizon-illustration-B_creation-evenement", title: "Mobilizon illustration B creation evenement", date: "2020-10-06", width: 3840, height: 2719),
        Work(stem: "2020-10-06-mobilizon-illustration-A_homepage", title: "Mobilizon illustration A homepage", date: "2020-10-06", width: 3840, height: 2719),
        Work(stem: "2020-05-21_Peertube-Research", title: "Peertube Research", date: "2020-05-21", width: 2051, height: 1714),
        Work(stem: "2020-05-21_Peertube-Plugin", title: "Peertube Plugin", date: "2020-05-21", width: 1748, height: 1682),
        Work(stem: "2020-05-21_Peertube-Moderation", title: "Peertube Moderation", date: "2020-05-21", width: 2298, height: 1588),
        Work(stem: "2020-05-21_Peertube-Livestream", title: "Peertube Livestream", date: "2020-05-21", width: 1764, height: 1248),
        Work(stem: "2020-04-25_Peertube-Cinema", title: "Peertube Cinema", date: "2020-04-25", width: 2798, height: 1817),
        Work(stem: "2019-09-13_sketch04_benevalibre", title: "Sketch04 benevalibre", date: "2019-09-13", width: 3954, height: 1791),
        Work(stem: "2019-09-12_sketch13b-metacartes", title: "Sketch13b metacartes", date: "2019-09-12", width: 3954, height: 1791),
        Work(stem: "2019-09-11_sketch15-reveillon", title: "Sketch15 reveillon", date: "2019-09-11", width: 3954, height: 1791),
        Work(stem: "2019-09-11_sketch12_archipelisation", title: "Sketch12 archipelisation", date: "2019-09-11", width: 3954, height: 1791),
        Work(stem: "2019-09-11_sketch09_button-feedback", title: "Sketch09 button feedback", date: "2019-09-11", width: 3954, height: 1791),
        Work(stem: "2019-09-11_sketch06_civitates", title: "Sketch06 civitates", date: "2019-09-11", width: 3954, height: 1791),
        Work(stem: "2019-09-11_carnet-contributopia-polyptyque-4", title: "Carnet contributopia polyptyque 4", date: "2019-09-11", width: 2480, height: 4185),
        Work(stem: "2019-09-11_carnet-contributopia-polyptyque-3", title: "Carnet contributopia polyptyque 3", date: "2019-09-11", width: 2480, height: 4185),
        Work(stem: "2019-09-11_carnet-contributopia-polyptyque-2", title: "Carnet contributopia polyptyque 2", date: "2019-09-11", width: 2480, height: 4185),
        Work(stem: "2019-09-11_carnet-contributopia-polyptyque-1", title: "Carnet contributopia polyptyque 1", date: "2019-09-11", width: 2480, height: 4185),
        Work(stem: "2019-09-10_sketch14_internationalisation", title: "Sketch14 internationalisation", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-10_sketch13-mobilizon2", title: "Sketch13 mobilizon2", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-10_sketch11_mooc-chatons", title: "Sketch11 mooc chatons", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-10_sketch10_future_observations", title: "Sketch10 future observations", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-10_sketch08_unloc_eguilleurs", title: "Sketch08 unloc eguilleurs", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-10_sketch07_failologie", title: "Sketch07 failologie", date: "2019-09-10", width: 3954, height: 1791),
        Work(stem: "2019-09-09_sketch05_peertube", title: "Sketch05 peertube", date: "2019-09-09", width: 3954, height: 1791),
        Work(stem: "2019-09-09_sketch03_framapetition", title: "Sketch03 framapetition", date: "2019-09-09", width: 3954, height: 1791),
        Work(stem: "2019-09-09_sketch02_mobilizon1", title: "Sketch02 mobilizon1", date: "2019-09-09", width: 3954, height: 1791),
        Work(stem: "2019-09-09_sketch01_carnet-intro", title: "Sketch01 carnet intro", date: "2019-09-09", width: 3954, height: 1791),
        Work(stem: "2017-10-09_framasoft-campaign_3_Educ-Pop", title: "Framasoft campaign 3 Educ Pop", date: "2017-10-09", width: 6400, height: 3600),
        Work(stem: "2017-10-09_framasoft-campaign_2_Essaimage", title: "Framasoft campaign 2 Essaimage", date: "2017-10-09", width: 6400, height: 3600),
        Work(stem: "2017-10-09_framasoft-campaign_1_Services", title: "Framasoft campaign 1 Services", date: "2017-10-09", width: 6400, height: 3600),
        Work(stem: "2017-10-09_framasoft-campaign_0_Main-menu", title: "Framasoft campaign 0 Main menu", date: "2017-10-09", width: 6400, height: 3600),
        Work(stem: "2017-04-24_mastodon-framapiaf-error-page", title: "Mastodon framapiaf error page", date: "2017-04-24", width: 2887, height: 2228)
    ]

    static func work(_ id: String) -> Work? { works.first { $0.id == id } }

    // MARK: Exact addresses

    static func sourcePage(for id: String) -> URL { URL(string: "\(site)/en/viewer/framasoft__\(id).html")! }

    static func mediaURL(for id: String, original: Bool) -> URL {
        URL(string: "\(media)/\(original ? "hi-res" : "low-res")/\(id).jpg")!
    }

    static func reference(for work: Work) -> WallpaperReference {
        WallpaperReference(
            providerIdentifier: RemoteProviderID.revoyFramasoft.rawValue, wallpaperID: work.id,
            sourcePageURL: sourcePage(for: work.id), originalURL: mediaURL(for: work.id, original: true),
            previewURL: mediaURL(for: work.id, original: false), thumbnailURL: mediaURL(for: work.id, original: false),
            width: work.width, height: work.height, uploader: artist, tags: ["illustration", "Framasoft"],
            cachedLocalPath: nil, title: work.title, license: "CC BY", licenseVersion: "4.0", licenseURL: licenseURL,
            catalog: CatalogRecord(creator: creator, credit: credit, dateText: work.date))
    }

    // MARK: Search and refresh

    func search(_ options: CatalogSearchOptions, page: Int, transport: CatalogTransport) async throws -> RemoteSearchPage {
        let query = options.trimmedQuery
        // A creator pivot shows these works only for their one creator.
        let wanted = options.creator == nil || options.creator == Self.creator
        let matches = !wanted ? [] : Self.works.map(Self.reference(for:)).filter { item in
            query.isEmpty || ([item.displayTitle, Self.artist, item.catalog?.dateText ?? ""] + item.tags).contains { $0.localizedStandardContains(query) }
        }
        // Bounded pages of the local manifest; a page past the last is empty and never repeats an earlier one.
        let currentPage = max(1, page)
        let lastPage = max(1, (matches.count + Self.pageSize - 1) / Self.pageSize)
        let slice = currentPage > lastPage ? [] : Array(matches.dropFirst((currentPage - 1) * Self.pageSize).prefix(Self.pageSize))
        return RemoteSearchPage(wallpapers: slice, currentPage: currentPage, lastPage: lastPage,
                                total: matches.count, rateLimit: ProviderRateLimit(limit: nil, remaining: nil, resetDate: nil))
    }

    /// The pinned record, but only while the work's own page still states everything the pin relies on.
    func refresh(_ reference: WallpaperReference, transport: CatalogTransport) async throws -> WallpaperReference {
        guard reference.providerIdentifier == id.rawValue, let work = Self.work(reference.wallpaperID) else {
            throw RemoteProviderError.catalogOriginalIneligible
        }
        let page: Data
        do {
            page = try await transport.bytes(from: Self.sourcePage(for: work.id), maximumBytes: 128_000, accept: "text/html", revalidate: true)
        } catch RemoteProviderError.httpStatus(404) {
            throw RemoteProviderError.notOpenAccess
        }
        guard let html = String(data: page, encoding: .utf8), Self.pageConfirms(html, work: work) else {
            throw RemoteProviderError.notOpenAccess
        }
        return Self.reference(for: work)
    }

    /// Every pinned fact, as the page words it. Whitespace is collapsed first, so only the text and addresses matter.
    static func pageConfirms(_ html: String, work: Work) -> Bool {
        let text = html.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let original = mediaURL(for: work.id, original: true).absoluteString
        let preview = mediaURL(for: work.id, original: false).absoluteString
        let expected = [
            "<a href=\"\(original)\"> <img title=\"\(work.title) by \(artist)\" src=\"\(preview)\"/>",
            "<a href=\"\(sourcePage(for: work.id).absoluteString)\">\"\(work.title)\"</a> by \(artist), <a href=\"https://framasoft.org\">framasoft.org</a>"
                + " − <a href=\"\(licenseURL.absoluteString)deed.en\">CC-BY 4.0</a>"
                + " − <a href=\"\(noticeLink)\">AI derivation prohibited</a><br/>",
            "Created on: \(work.date) − <a href=\"\(original)\"> Download the high resolution picture, \(work.width)x\(work.height)px,"
        ]
        return expected.allSatisfy { text.contains($0) }
    }

    // MARK: Policy

    func allowsMedia(_ url: URL, id: String, original: Bool) -> Bool {
        Self.work(id) != nil && url.absoluteString == Self.mediaURL(for: id, original: original).absoluteString
    }

    func allowsPage(_ url: URL, id: String) -> Bool {
        Self.work(id) != nil && url.absoluteString == Self.sourcePage(for: id).absoluteString
    }
}
