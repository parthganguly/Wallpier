"""Prepare the local-gallery fault fixture in a fresh, disposable macOS guest."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import pwd
import struct
import subprocess
import sys
import zlib


# Frozen before observing the candidate. No ad-hoc query may enter a hosted run.
CASES = {
    "saam-default": ("saam", ""),
    "saam-held-out": ("saam", "landscape"),
    "blender-default": ("blenderArchive", ""),
    "blender-held-out": ("blenderArchive", "cosmos"),
    "wellcome-default": ("wellcome", ""),
    "wellcome-held-out": ("wellcome", "botanical"),
    "pepper-default": ("pepper", ""),
    "pepper-held-out": ("pepper", "Autumn Run"),
    "pepper-temple": ("pepper", "Temple of Ah"),
    "morevna-sorry": ("morevna", "Sorry"),
    "wellcome-original": ("wellcome", "botanical"),
    "wesnoth-coast": ("wesnoth", "Coast"),
    "zeroad-webp": ("zeroAD", "Behind the Skenes"),
    "cma-water-lilies": ("cma", "water lilies"),
    "met-hokusai": ("met", "Hokusai"),
    "rijks-title": ("rijksmuseum", "Night Watch"),
    "rijks-maker": ("rijksmuseum", "Vermeer"),
    "loc-cats": ("locFreeToUse", "cats"),
    "nga-homer": ("nga", "Homer"),
    "artic-default": ("artic", ""),
    "openverse-default": ("openverse", ""),
    "inaturalist-default": ("inaturalist", ""),
    "flickr-default": ("flickr", ""),
    "tyson-konqi": ("tysonTan", "Konqi"),
    "revoy-krita": ("revoyFramasoft", "Krita"),
    "wallhaven-default": ("wallhaven", ""),
    "portfolios-default": ("portfolios", ""),
    "opengameart-default": ("opengameart", ""),
    "endlessky-default": ("endlessSky", ""),
    "nga-negative": ("nga", "wallpierzzqv48291"),
    "openverse-ccby-search": ("openverse", "gothic architecture"),
    "openverse-ccby-original": ("openverse", ""),
    "nasa-orion": ("nasa", "Orion"),
    "nasa-staff-original": ("nasa", ""),
    "pepper-merci": ("pepper", "Merci"),
    "morevna-cold-autumn": ("morevna", "Cold autumn"),
    "wesnoth-plain": ("wesnoth", "Plain Landscape"),
    "nga-monet-exact": ("nga", "Monet"),
    "openverse-windmill-verified": ("openverse", "windmill"),
    "openverse-windmill-cc0": ("openverse", "windmill"),
    "openverse-windmill-pdm": ("openverse", "windmill"),
    "openverse-negative": ("openverse", "wallpierzzqv48291"),
    "inat-kingfisher-verified": ("inaturalist", "kingfisher"),
    "inat-kingfisher-cc0": ("inaturalist", "kingfisher"),
    "inat-verified-original": ("inaturalist", ""),
    "artic-monet-visual": ("artic", "Cliff Walk at Pourville"),
}


def prepare(case=None):
    user = pwd.getpwuid(os.getuid())
    temp = Path(os.environ["RUNNER_TEMP"]).resolve()
    if not (sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("WALLPIER_QA_RUNNER_KIND") == "github-hosted"
            and user.pw_name == "runner" and user.pw_dir == "/Users/runner"
            and Path("/dev/console").stat().st_uid == user.pw_uid
            and temp.is_relative_to(user.pw_dir) and os.environ.get("GITHUB_RUN_ID", "").isdigit()):
        raise SystemExit("Release fixture blocked: no proven fresh macOS guest with a runner-owned console")
    home = Path(user.pw_dir)
    support = home / "Library/Application Support/Wallpier"
    prefs = home / "Library/Preferences/com.parth.Wallpier.plist"
    installed = Path("/Applications/Wallpier.app")
    running = subprocess.run(["/usr/bin/pgrep", "-x", "Wallpier"], capture_output=True).returncode
    if running != 1 or any(p.exists() or p.is_symlink() for p in (support, prefs, installed, home / "Applications/Wallpier.app")):
        raise SystemExit("Release fixture blocked: an existing Wallpier process, installation or user state was found")

    root = temp / "wallpier-release-fixture"
    images = root / "images"
    images.mkdir(parents=True)
    width, height = 640, 400
    pixels = b"".join(b"\x00" + bytes((60, y % 256, 190)) * width for y in range(height))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")
    (images / "Wallpier Gallery Control.png").write_bytes(png)
    support.mkdir()
    state = {"version": 2, "currentSource": "local", "folderPath": str(images)}
    if case:
        provider, query = CASES[case]
        state = {"version": 2, "currentSource": "discover", "discoverProvider": provider,
                 "catalogQueries": {provider: query}, "rotationInterval": "off"}
        if case.startswith("rijks-"):
            state["rijksSearchScope"] = "maker" if case == "rijks-maker" else "title"
        if case == "cma-water-lilies":
            state["cmaSearch"] = {"query": query}
        if case == "openverse-ccby-search":
            state["openverseSearch"] = {"query": query, "license": "by"}
        if case.startswith("openverse-windmill-") or case == "openverse-negative":
            filters = {"openverse-windmill-cc0": "cc0", "openverse-windmill-pdm": "pdm"}
            state["openverseSearch"] = {"query": query, "license": filters.get(case, "by")}
        if case == "inat-kingfisher-verified":
            state["inaturalistLicenseScope"] = "verifiedCCBY"
        if case == "inat-verified-original":
            asset = "https://inaturalist-open-data.s3.amazonaws.com/photos/773231609/"
            record = {
                "providerIdentifier": "inaturalist", "wallpaperID": "419555287-773231609",
                "sourcePageURL": "https://www.inaturalist.org/observations/419555287",
                "originalURL": asset + "original.jpg", "previewURL": asset + "large.jpg",
                "thumbnailURL": asset + "medium.jpg", "uncroppedPreviewURL": asset + "large.jpg",
                "width": 1723, "height": 2048, "uploader": "Toby A", "tags": [],
                "title": "Bird photograph by Toby A", "sourceName": "iNaturalist",
                "license": "cc-by", "licenseVersion": "4.0",
                "licenseURL": "https://creativecommons.org/licenses/by/4.0/",
                "catalog": {"credit": "(c) Toby A, some rights reserved (CC BY)", "browseOnly": False}
            }
            state = {"version": 2, "currentSource": "favorites", "favorites": [record], "rotationInterval": "off"}
        if case == "openverse-ccby-original":
            original = "https://upload.wikimedia.org/wikipedia/commons/5/5c/Basilica_of_Saint_Denis%2C_Paris%2C_France.JPG"
            thumbnail = "https://thumb.wikimedia.org/wikipedia/commons/thumb/5/5c/Basilica_of_Saint_Denis%2C_Paris%2C_France.JPG/500px-Basilica_of_Saint_Denis%2C_Paris%2C_France.JPG"
            record = {
                "providerIdentifier": "openverse", "wallpaperID": "45e03e70-06df-49f6-ab12-384696e336f5",
                "sourcePageURL": "https://commons.wikimedia.org/w/index.php?curid=46727937",
                "originalURL": original, "previewURL": thumbnail, "thumbnailURL": thumbnail,
                "width": 2915, "height": 2057, "uploader": "Ninaras", "tags": [],
                "title": "Basilica of Saint Denis, Paris, France", "sourceName": "wikimedia",
                "license": "cc-by", "licenseVersion": "4.0",
                "licenseURL": "https://creativecommons.org/licenses/by/4.0/",
                "catalog": {"credit": "Ninaras", "browseOnly": False,
                            "originalContentSHA1": "17924195cc4246f2462a62f19d616ce4496f5b64"}
            }
            state = {"version": 2, "currentSource": "favorites", "favorites": [record], "rotationInterval": "off"}
        if case == "nasa-staff-original":
            media_id = "JSC-20160921-PH_JNB01_0003"
            asset = f"https://images-assets.nasa.gov/image/{media_id}/{media_id}~"
            record = {
                "providerIdentifier": "nasa", "wallpaperID": media_id,
                "sourcePageURL": f"https://images.nasa.gov/details/{media_id}",
                "originalURL": asset + "orig.jpg", "previewURL": asset + "medium.jpg",
                "thumbnailURL": asset + "thumb.jpg", "width": 3000, "height": 2155,
                "tags": [], "title": "Orion's Neutral Buoyancy Lab (NBL) Activities",
                "sourceName": "NASA Image and Video Library", "license": "nasa",
                "licenseURL": "https://www.nasa.gov/nasa-brand-center/images-and-media/",
                "catalog": {"credit": "NASA/James Blair · NASA Image and Video Library", "browseOnly": False}
            }
            state = {"version": 2, "currentSource": "favorites", "favorites": [record], "rotationInterval": "off"}
        if case == "wellcome-original":
            iiif = "https://iiif.wellcomecollection.org/image/L0067157/full"
            record = {
                "providerIdentifier": "wellcome", "wallpaperID": "y5y34jdb",
                "sourcePageURL": "https://wellcomecollection.org/works/c2jj7zfd/images?id=y5y34jdb",
                "originalURL": iiif + "/full/0/default.jpg",
                "previewURL": iiif + "/!1280,1280/0/default.jpg",
                "thumbnailURL": iiif + "/!640,640/0/default.jpg",
                "width": 7107, "height": 6077, "tags": [],
                "title": "Curtis's botanical magazine.", "sourceName": "Wellcome Collection",
                "license": "cc-by", "licenseVersion": "4.0",
                "licenseURL": "https://creativecommons.org/licenses/by/4.0/",
                "catalog": {"credit": "Wellcome Collection", "browseOnly": False}
            }
            # Use the known image from Favorites; its live original route still has to revalidate all publisher data.
            state = {"version": 2, "currentSource": "favorites", "favorites": [record], "rotationInterval": "off"}
            query = ""
        (root / "case.json").write_text(json.dumps({"case": case, "provider": provider, "query": query}))
    (support / "state.json").write_text(json.dumps(state))
    witness = {"runner": "github-hosted", "runID": os.environ["GITHUB_RUN_ID"], "console": user.pw_name}
    (root / "isolated-run.json").write_text(json.dumps(witness))
    print(json.dumps(witness))


def inject_thumbnail_fault():
    witness = Path(os.environ["RUNNER_TEMP"]) / "wallpier-release-fixture/isolated-run.json"
    if not witness.is_file():
        raise SystemExit("Prepare the disposable guest before mutating its source checkout")
    source = Path("Wallpier/MainWindowController.swift")
    text = source.read_text()
    local = """        case .local(let url):
            thumbnailProvider.requestThumbnail(for: url, maximumPixelSize: maximumPixelSize) { [weak item] image in
                guard (item?.representedObject as? String) == represented.identifier else { return }; item?.setThumbnail(image)
            }
"""
    if text.count(local) != 1:
        raise SystemExit("Fault anchor is missing or ambiguous")
    source.write_text(text.replace(local, local.replace("[weak item] image in", "[weak item] _ in").replace("setThumbnail(image)", "setThumbnail(nil)")))


def bind_test_run(path):
    root = Path(os.environ["RUNNER_TEMP"]) / "wallpier-release-fixture"
    if not (root / "isolated-run.json").is_file():
        raise SystemExit("An isolated runner receipt is required")
    with path.open("rb") as stream:
        run = plistlib.load(stream)
    if "TestConfigurations" in run:
        targets = [target for config in run["TestConfigurations"] for target in config["TestTargets"]]
    else:
        targets = [run.get("WallpierUITests", {})]
    if len(targets) != 1 or not targets[0].get("IsUITestBundle"):
        raise SystemExit("The disposable test configuration must contain exactly one UI test target")
    targets[0].setdefault("EnvironmentVariables", {}).update({
        "WALLPIER_QA_GUEST_ROOT": str(root),
        "WALLPIER_QA_EXECUTABLE_SHA": (root / "executable.sha256").read_text().strip(),
    })
    with path.open("wb") as stream:
        plistlib.dump(run, stream)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("prepare").add_argument("--case", choices=CASES)
    commands.add_parser("inject-thumbnail-fault")
    commands.add_parser("bind-test-run").add_argument("configuration", type=Path)
    arguments = parser.parse_args()
    if arguments.action == "prepare":
        prepare(arguments.case)
    elif arguments.action == "inject-thumbnail-fault":
        inject_thumbnail_fault()
    else:
        bind_test_run(arguments.configuration)
