#!/usr/bin/env python3
"""Evaluate evidence from Wallpier's visible Release interface. Missing evidence never passes."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import tempfile

ART = "Artwork loaded, 420 by 300 pixels"
TEXT = "Text only"
ISSUES = {
    "empty": "No matching results",
    "outage": "Provider unavailable",
    "rate-limit": "Provider rate limited",
}


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def attached(root, record, path_key, digest_key):
    relative = record.get(path_key)
    checksum = record.get(digest_key)
    if not isinstance(relative, str) or not isinstance(checksum, str):
        return False
    path = (root / relative).resolve()
    try:
        path.relative_to(root)
        return path.is_file() and digest(path) == checksum
    except (OSError, ValueError):
        return False


def adequate_pixels(node, prefix):
    value = node.get("value") or ""
    match = re.fullmatch(prefix + r", (\d+) by (\d+) pixels", value)
    return match is not None and min(map(int, match.groups())) >= 16


def card_counts(cards):
    rendered = sum(adequate_pixels(card, "Artwork loaded") for card in cards)
    text = sum(card.get("value") == TEXT for card in cards)
    return rendered, text, len(cards) - rendered - text


def evaluate(receipt, root, revision, executable_sha, source, scenario, query, scope):
    failures = []
    observed = receipt.get("observation")
    if not isinstance(observed, dict):
        return {"verdict": "not-run", "failures": ["No visible window observation"]}

    def require(condition, issue):
        if not condition:
            failures.append(issue)

    require(receipt.get("source") == source and receipt.get("scenario") == scenario, "Wrong provider or scenario")
    require(receipt.get("revision") == revision and receipt.get("configuration") == "Release", "Wrong source or build configuration")
    require(observed.get("executableSHA256") == executable_sha and bool(observed.get("pid")), "Wrong running executable")
    require(attached(root, {**observed, "image": receipt.get("windowImage")}, "image", "windowSHA256"),
            "Missing or changed window screenshot")
    require(receipt.get("visibleSourceConfirmed") is True, "Active source not confirmed in the window")
    require(receipt.get("appliedQuery") == query and (observed.get("query") or {}).get("value") == query,
            "Saved, draft, and applied search do not match the frozen case")

    cards = observed.get("cards") or []
    rendered, text_cards, unavailable = card_counts(cards)

    if scenario in ISSUES:
        require(receipt.get("settledState") == scenario, "Expected " + ISSUES[scenario])
        require(not cards, "Gallery retained stale cards")
    else:
        require(receipt.get("settledState") == "results", "Request did not settle with results")
        require(bool(observed.get("viewport")) and bool(cards), "No visible gallery cards")
        require(receipt.get("windowReviewed") is True, "The window image was not inspected")
        require(unavailable == 0, "Some visible cards never rendered or have unknown state")
        if scope in ("image", "mixed"):
            require(bool(rendered), "Metadata available but no artwork rendered")
        if scope == "image":
            require(not text_cards, "Text cards found in an image-only gallery case")
        if scope == "text":
            require(not rendered and bool(text_cards), "Text-only gallery classification does not match visible results")

    return {"verdict": "fail" if failures else "pass",
            "rendered": rendered, "text": text_cards, "not_rendered": unavailable,
            "failures": failures}


def check_release_fault(receipt, root, executable_sha, variant):
    if receipt.get("executableSHA256") != executable_sha or receipt.get("fixture") != "local-release-gallery":
        raise ValueError("The observer did not report the packaged executable and expected fixture")
    if not attached(root, receipt, "windowImage", "windowSHA256"):
        raise ValueError("Missing screenshot from the packaged application")
    if not attached(root, receipt, "cardImage", "cardSHA256"):
        raise ValueError("Missing screenshot of the measured fixture card")
    cards = receipt.get("cards") or []
    if len(cards) != 1 or cards[0].get("title") != "Wallpier Gallery Control":
        raise ValueError("Invalid fixture or an unobserved gallery; cannot evaluate the injected fault")
    painted = cards[0].get("paintedSamples")
    if not isinstance(painted, int) or painted < 0:
        raise ValueError("Missing measured fixture pixels")
    rendered = int(painted >= 30)
    passed = rendered == 1 if variant == "control" else painted == 0
    return {"verdict": "pass" if passed else "fail", "variant": variant,
            "rendered": rendered, "not_rendered": 1 - rendered, "paintedSamples": painted}


def check_preview(receipt, root, revision, executable_sha, title):
    observed = receipt.get("observation")
    if not isinstance(observed, dict):
        return {"verdict": "not-run", "failures": ["No preview observation"]}
    preview = observed.get("preview") or {}
    failures = []
    if receipt.get("configuration") != "Release" or receipt.get("revision") != revision or observed.get("executableSHA256") != executable_sha:
        failures.append("Wrong Release artifact")
    if preview.get("title") != "Desktop preview of " + title or not adequate_pixels(preview, "Preview loaded"):
        failures.append("Selected artwork has no rendered preview")
    if receipt.get("windowReviewed") is not True:
        failures.append("The window image was not inspected")
    if not attached(root, {**observed, "image": receipt.get("windowImage")}, "image", "windowSHA256"):
        failures.append("Missing or changed window screenshot")
    return {"verdict": "fail" if failures else "pass", "failures": failures}


def check_original(receipt, root, expected_title, expected_sha):
    if not receipt.get("originalPath"):
        return {"verdict": "not-run", "failures": ["No original evidence"]}
    failures = []
    if receipt.get("title") != expected_title or receipt.get("originalSHA256") != expected_sha:
        failures.append("Wrong title or independently expected original digest")
    if not attached(root, receipt, "originalPath", "originalSHA256"):
        failures.append("Missing or altered original")
    if receipt.get("decodedWidth", 0) < 1 or receipt.get("decodedHeight", 0) < 1:
        failures.append("Original did not decode")
    if not receipt.get("rightsSource") or receipt.get("wallpaperEligibility") != "eligible":
        failures.append("Wallpaper eligibility and publisher rights were not established")
    return {"verdict": "fail" if failures else "pass", "failures": failures}


def check_external(receipt, root, revision, executable_sha, destination):
    observed = receipt.get("observation")
    if not isinstance(observed, dict):
        return {"verdict": "not-run", "failures": ["No Release handoff observation"]}
    failures = []
    if (receipt.get("configuration") != "Release" or receipt.get("revision") != revision
            or observed.get("executableSHA256") != executable_sha or not observed.get("pid")):
        failures.append("Wrong Release artifact")
    if receipt.get("expectedDestination") != destination or receipt.get("handoffURL") != destination:
        failures.append("Browser handoff did not match the registered destination")
    if not attached(root, {**observed, "image": receipt.get("windowImage")}, "image", "windowSHA256"):
        failures.append("Missing or changed Wallpier screenshot")
    if not attached(root, receipt, "browserImage", "browserSHA256"):
        failures.append("Missing or changed browser screenshot")
    if (receipt.get("browserReviewed") is not True or receipt.get("browserState") != "destination-open"
            or not receipt.get("finalURL")):
        failures.append("Browser did not show the intended destination after handoff")
    return {"verdict": "fail" if failures else "pass", "failures": failures}


def self_test():
    """Mutation-check the checker. This is contract evidence, not a macOS Release run."""
    from copy import deepcopy

    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        window = root / "window.png"
        window.write_bytes(b"observer screenshot bytes")
        receipt = {"source": "saam", "revision": "frozen", "configuration": "Release", "scenario": "default",
                   "windowImage": "window.png", "visibleSourceConfirmed": True, "appliedQuery": "",
                   "settledState": "results", "windowReviewed": True, "observation": {
                       "executableSHA256": "binary", "pid": 31, "windowSHA256": digest(window), "viewport": {"width": 200},
                       "query": {"value": ""}, "cards": [{"value": ART}, {"value": ART}]}}
        args = (root, "frozen", "binary", "saam", "default", "", "image")
        assert evaluate(receipt, *args)["verdict"] == "pass"

        mutants = {
            "empty gallery": lambda r: r["observation"].update(cards=[]),
            "saved query hides the catalogue": lambda r: r["observation"].update(query={"value": "old"}),
            "200 with blank wells": lambda r: r["observation"].update(cards=[{"value": "Artwork unavailable"}]),
            "a 4 by 5 pixel placeholder": lambda r: r["observation"].update(cards=[{"value": "Artwork loaded, 4 by 5 pixels"}]),
            "a 320 by 6 texture strip": lambda r: r["observation"].update(cards=[{"value": "Artwork loaded, 320 by 6 pixels"}]),
            "no screenshot review": lambda r: r.update(windowReviewed=False),
            "text masquerades as artwork": lambda r: r["observation"].update(cards=[{"value": TEXT}]),
            "stale source": lambda r: r.update(source="nga"),
            "outage recorded as working browse": lambda r: r.update(settledState="outage"),
            "429 treated as working browse": lambda r: r.update(settledState="rate-limit"),
            "wrong artifact": lambda r: r.update(revision="stale"),
            "Debug substituted for Release": lambda r: r.update(configuration="Debug"),
            "missing screenshot": lambda r: r.update(windowImage="missing.png"),
        }
        for name, mutate in mutants.items():
            broken = deepcopy(receipt)
            mutate(broken)
            assert evaluate(broken, *args)["verdict"] == "fail", name
            print("Rejected", name)
        broken = deepcopy(receipt)
        broken.update(scenario="empty", settledState="empty", appliedQuery="nonsense")
        broken["observation"].update(query={"value": "nonsense"})
        assert evaluate(broken, root, "frozen", "binary", "saam", "empty", "nonsense", "image")["verdict"] == "fail"
        print("Rejected stale images after a negative search")
        receipt["observation"]["preview"] = {"title": "Desktop preview of Fells", "value": "Preview loaded, 640 by 480 pixels"}
        assert check_preview(receipt, root, "frozen", "binary", "Fells")["verdict"] == "pass"
        receipt["observation"]["preview"]["value"] = "Preview unavailable"
        assert check_preview(receipt, root, "frozen", "binary", "Fells")["verdict"] == "fail"
        print("Rejected a broken preview")
        original = root / "original.jpg"
        original.write_bytes(b"verified file fixture")
        media = {"title": "Fells", "originalPath": original.name, "originalSHA256": digest(original),
                 "decodedWidth": 100, "decodedHeight": 80, "rightsSource": "publisher", "wallpaperEligibility": "eligible"}
        assert check_original(media, root, "Fells", digest(original))["verdict"] == "pass"
        media["wallpaperEligibility"] = "browse-only"
        assert check_original(media, root, "Fells", digest(original))["verdict"] == "fail"
        print("Rejected browse-only wallpaper claim")
        media["wallpaperEligibility"] = "eligible"
        original.write_bytes(b"corrupt replacement")
        assert check_original(media, root, "Fells", media["originalSHA256"])["verdict"] == "fail"
        print("Rejected a corrupt original independently of gallery results")
        browser = root / "browser.png"
        browser.write_bytes(b"browser screenshot fixture")
        destination = "https://example.org/artwork/"
        external = {**receipt, "expectedDestination": destination, "handoffURL": destination,
                    "finalURL": destination, "browserImage": browser.name, "browserSHA256": digest(browser),
                    "browserReviewed": True, "browserState": "destination-open"}
        external_args = (root, "frozen", "binary", destination)
        assert check_external(external, *external_args)["verdict"] == "pass"
        bad_url = {**external, "handoffURL": "https://example.org/other/"}
        assert check_external(bad_url, *external_args)["verdict"] == "fail"
        print("Rejected the wrong browser destination")
        blocked = {**external, "browserState": "access-denied"}
        assert check_external(blocked, *external_args)["verdict"] == "fail"
        print("Rejected a denied page after successful handoff")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("self-test")
    gallery = sub.add_parser("gallery")
    arguments = (("evidence", Path), ("revision", str), ("executable_sha", str))
    for command in (gallery, sub.add_parser("preview"), sub.add_parser("external")):
        for name, kind in arguments:
            command.add_argument(name, type=kind)
    gallery.add_argument("provider")
    gallery.add_argument("scenario", choices=["default", "positive", "held-out", *ISSUES])
    gallery.add_argument("--query", default="")
    gallery.add_argument("--scope", choices=["image", "mixed", "text"], required=True)
    sub.choices["preview"].add_argument("title")
    sub.choices["external"].add_argument("destination")
    fault = sub.add_parser("release-fault")
    fault.add_argument("evidence", type=Path)
    fault.add_argument("executable_sha")
    fault.add_argument("variant", choices=["control", "blank-thumbnails"])
    original = sub.add_parser("original")
    original.add_argument("evidence", type=Path)
    original.add_argument("title")
    original.add_argument("original_sha")

    args = parser.parse_args()
    if args.command == "self-test":
        self_test()
        return 0
    path = args.evidence.resolve()
    record = json.loads(path.read_text())
    if args.command == "gallery":
        result = evaluate(record, path.parent, args.revision, args.executable_sha,
                          args.provider, args.scenario, args.query, args.scope)
    elif args.command == "preview":
        result = check_preview(record, path.parent, args.revision, args.executable_sha, args.title)
    elif args.command == "external":
        result = check_external(record, path.parent, args.revision, args.executable_sha, args.destination)
    elif args.command == "release-fault":
        result = check_release_fault(record, path.parent, args.executable_sha, args.variant)
    else:
        result = check_original(record, path.parent, args.title, args.original_sha)
    print(json.dumps(result, indent=2))
    return 0 if result["verdict"] == "pass" else 1


if __name__ == "__main__":
    raise SystemExit(main())
