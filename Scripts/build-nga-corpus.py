#!/usr/bin/env python3
"""Build Wallpier's pinned National Gallery of Art corpus from the official opendata archive.

The archive is the codeload zip of NationalGalleryOfArt/opendata at one recorded commit. Sol's
transport receipt records its exact SHA-256, so the generator refuses any other archive. Four CSVs
are joined and filtered to rows the NGA's own data marks open access (`openaccess == 1`), primary
views only. Nothing is invented here: dimensions are the archive's own, the thumbnail is the exact
`iiifthumburl`, and a row whose `iiifurl` does not point at its own UUID is excluded.

Output: compact JSON with short keys, raw DEFLATE (`wbits=-15`), which Foundation reads with
`NSData.decompressed(using: .zlib)` — verified interoperable on macOS 13+.

    python3 -I Scripts/build-nga-corpus.py --self-test
    python3 -I Scripts/build-nga-corpus.py --archive /path/to/opendata-<commit>.zip

The generator runs offline on the maintainer's machine; the app only ever reads the bundled result.
"""

import argparse
import csv
import hashlib
import io
import json
import re
import sys
import zipfile
import zlib
from datetime import datetime, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT = REPO_ROOT / "Wallpier" / "Resources" / "nga-corpus.json.deflate"

# Pinned upstream, recorded from receipts before this generator first ran. Never update these from a
# download alone: a new snapshot is a deliberate rerun after the receipts are re-verified.
COMMIT = "343e6d65fc7d3e8f7ab6465af6e1a93ea30d8f38"
COMMIT_DATE = "2026-11-27T11:00:46Z"
ARCHIVE_SHA256 = "3afef93336f45da1d6da7f8ea32e11f29593482aabe5667a95bc12fde31f3ad5"
ARCHIVE_PREFIX = f"opendata-{COMMIT}/data"

# Mirrors CatalogLibrary.maximumImagePixels and CatalogLibrary.inspect's side cap.
MAXIMUM_IMAGE_PIXELS = 54_000_000
MAXIMUM_SIDE = 16_384

IIIF_TEMPLATE = "https://api.nga.gov/iiif/{uuid}"
UUID_PATTERN = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

CSV_COLUMNS = {
    "published_images.csv": ("uuid", "iiifurl", "iiifthumburl", "viewtype", "sequence", "width",
                             "height", "maxpixels", "openaccess", "created", "modified",
                             "depictstmsobjectid", "assistivetext"),
    "objects.csv": ("objectid", "uuid", "accessioned", "accessionnum", "locationid", "title",
                    "displaydate", "beginyear", "endyear", "visualbrowsertimespan", "medium",
                    "dimensions", "inscription", "markings", "attributioninverted", "attribution",
                    "provenancetext", "creditline", "classification", "subclassification",
                    "visualbrowserclassification", "parentid", "isvirtual", "departmentabbr",
                    "portfolio", "series", "volume", "watermarks", "lastdetectedmodification",
                    "wikidataid", "customprinturl"),
    "objects_constituents.csv": ("objectid", "constituentid", "displayorder", "roletype"),
    "constituents.csv": ("constituentid", "forwarddisplayname"),
}


def _integer(text, minimum=None):
    """A strict integer, or None when absent or malformed. Never guessed."""
    try:
        value = int(text)
    except (TypeError, ValueError):
        return None
    if minimum is not None and value < minimum:
        return None
    return value


def _primary_sort_key(sequence, fallback_uuid):
    # An unranked row only wins when no ranked row exists; ties break by UUID, so the choice is stable.
    parsed = _integer(sequence)
    return (1, 0, fallback_uuid) if parsed is None else (0, parsed, fallback_uuid)


def build_corpus(published_images, objects, objects_constituents, constituents, generated_at):
    """Join the four CSV row streams into the corpus document. Pure: no archive, no output side effects."""
    counts = {
        "rows": 0,
        "openaccess": 0,
        "qualified": 0,
        "noArtist": 0,
        "excludedBy": {
            "openaccess": 0, "viewtype": 0, "uuid": 0, "objectid": 0, "pixels": 0,
            "iiifurl": 0, "duplicatePrimary": 0, "duplicateUUID": 0, "orphanObject": 0,
        },
    }
    # objectid -> (sort key, candidate row); a later primary replaces the incumbent only when strictly better.
    chosen = {}
    seen_uuids = set()

    for row in published_images:
        counts["rows"] += 1
        if row.get("openaccess") != "1":
            counts["excludedBy"]["openaccess"] += 1
            continue
        counts["openaccess"] += 1
        if row.get("viewtype") != "primary":
            counts["excludedBy"]["viewtype"] += 1
            continue
        image_uuid = (row.get("uuid") or "").strip()
        # Lowercase canonical UUIDs only; anything else fails closed rather than being normalised.
        if UUID_PATTERN.fullmatch(image_uuid) is None:
            counts["excludedBy"]["uuid"] += 1
            continue
        object_id = _integer(row.get("depictstmsobjectid"), minimum=1)
        if object_id is None:
            counts["excludedBy"]["objectid"] += 1
            continue
        width = _integer(row.get("width"))
        height = _integer(row.get("height"))
        if (width is None or height is None or not 1 <= width <= MAXIMUM_SIDE
                or not 1 <= height <= MAXIMUM_SIDE or width * height > MAXIMUM_IMAGE_PIXELS):
            counts["excludedBy"]["pixels"] += 1
            continue
        # This binds the IIIF address to the row's own image; anything else is not this record's URL.
        if row.get("iiifurl") != IIIF_TEMPLATE.format(uuid=image_uuid):
            counts["excludedBy"]["iiifurl"] += 1
            continue
        if image_uuid in seen_uuids:
            counts["excludedBy"]["duplicateUUID"] += 1
            continue
        candidate = {
            "i": image_uuid, "o": object_id, "w": width, "h": height,
            "th": row.get("iiifthumburl") or "",
        }
        key = _primary_sort_key(row.get("sequence"), image_uuid)
        winner = chosen.get(object_id)
        if winner is not None:
            counts["excludedBy"]["duplicatePrimary"] += 1
            if not key < winner[0]:
                continue
            seen_uuids.discard(winner[1]["i"])
        seen_uuids.add(image_uuid)
        chosen[object_id] = (key, candidate)

    # Artists: only `roletype == "artist"`, ordered by `displayorder`; donor and owner roles never become the maker.
    artist_ids = set()
    artists_by_object = {}
    for row in objects_constituents:
        if row.get("roletype") != "artist":
            continue
        object_id = _integer(row.get("objectid"))
        constituent_id = _integer(row.get("constituentid"))
        if object_id is None or constituent_id is None or object_id not in chosen:
            continue
        display_order = _integer(row.get("displayorder")) or 0
        entries = artists_by_object.setdefault(object_id, [])
        if (display_order, constituent_id) not in entries:
            entries.append((display_order, constituent_id))
            artist_ids.add(constituent_id)

    names_by_constituent = {}
    for row in constituents:
        constituent_id = _integer(row.get("constituentid"))
        if constituent_id in artist_ids:
            names_by_constituent[constituent_id] = (row.get("forwarddisplayname") or "").strip()

    for object_id, candidate in chosen.items():
        artists = [{"i": str(constituent_id), "n": names_by_constituent.get(constituent_id, "")}
                   for _, constituent_id in sorted(artists_by_object.get(object_id, []))]
        artists = [artist for artist in artists if artist["n"]]
        if not artists:
            counts["noArtist"] += 1
        else:
            candidate[1]["k"] = [[artist["i"], artist["n"]] for artist in artists]

    needed_objects = set(chosen)
    object_fields = {}
    for row in objects:
        object_id = _integer(row.get("objectid"))
        if object_id in needed_objects and object_id not in object_fields:
            object_fields[object_id] = row

    rows = []
    for object_id, candidate in chosen.items():
        work = candidate[1]
        fields = object_fields.get(object_id)
        if fields is None:
            counts["excludedBy"]["orphanObject"] += 1
            continue
        for key, column in (("t", "title"), ("d", "displaydate"), ("a", "attribution"),
                            ("m", "medium"), ("c", "classification")):
            value = (fields.get(column) or "").strip()
            if value:
                work[key] = value
        rows.append(work)

    rows.sort(key=lambda work: work["i"])
    counts["qualified"] = len(rows)
    document = {
        "source": "nga",
        "commit": COMMIT,
        "commitDate": COMMIT_DATE,
        "archiveSHA256": ARCHIVE_SHA256,
        "generatedAt": generated_at,
        "counts": counts,
        "rows": rows,
    }
    return document


def serialize(document):
    """Compact JSON, UTF-8, then raw DEFLATE: what `NSData.decompressed(using: .zlib)` expects."""
    json_bytes = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    return compressor.compress(json_bytes) + compressor.flush()


def _verify_columns(name, reader):
    header = reader.fieldnames or []
    missing = [column for column in CSV_COLUMNS[name] if column not in header]
    if missing:
        raise SystemExit(f"{name}: data dictionary columns missing from archive: {', '.join(missing)}")


def open_archive(path):
    """Stream each needed CSV from the pinned archive, verifying digest, layout and columns first."""
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    if digest.hexdigest() != ARCHIVE_SHA256:
        raise SystemExit(
            f"archive digest mismatch: expected {ARCHIVE_SHA256}, got {digest.hexdigest()}. "
            "Do not ship a corpus from an unverified archive.")

    archive = zipfile.ZipFile(path)
    members = {}
    for name in CSV_COLUMNS:
        member = f"{ARCHIVE_PREFIX}/{name}"
        if member not in archive.namelist():
            raise SystemExit(f"archive does not contain {member}; refusing to guess the layout")
        members[name] = member

    def stream(name):
        with archive.open(members[name]) as raw:
            reader = csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8-sig", newline=""))
            _verify_columns(name, reader)
            for row in reader:
                yield row

    return stream


def _csv_text(columns, rows):
    buffer = io.StringIO()
    writer = csv.writer(buffer, lineterminator="\n")
    writer.writerow(columns)
    writer.writerows(rows)
    return buffer.getvalue()


def self_test():
    """Tiny inline CSVs over every rule; the corpus document must come out exactly as decided."""
    def image(uuid, viewtype="primary", sequence="1", width="100", height="80", openaccess="1",
              object_id="12", assistive="", iiifurl=None):
        return [uuid, iiifurl or IIIF_TEMPLATE.format(uuid=uuid),
                IIIF_TEMPLATE.format(uuid=uuid) + "/full/!200,200/0/default.jpg",
                viewtype, sequence, width, height, "0", openaccess, "2020-01-01", "2020-01-01",
                object_id, assistive]

    published = _csv_text(CSV_COLUMNS["published_images.csv"], [
        # kept: open access, primary, ranked second by sequence
        image("00000000-0000-4000-8000-000000000001", sequence="2", object_id="12",
              assistive="Line one\nLine two of assistive text, quoted with a comma"),
        # duplicate primary for the same object, higher sequence: must lose
        image("00000000-0000-4000-8000-000000000009", sequence="7", object_id="12"),
        # openaccess 0: excluded
        image("00000000-0000-4000-8000-000000000002", openaccess="0", object_id="13"),
        # non-primary: excluded
        image("00000000-0000-4000-8000-000000000003", viewtype="detail", object_id="13"),
        # iiifurl pointing at another UUID: excluded
        image("00000000-0000-4000-8000-000000000004", object_id="13",
              iiifurl="https://api.nga.gov/iiif/11111111-1111-4111-8111-111111111111"),
        # oversized pixels: excluded
        image("00000000-0000-4000-8000-000000000005", width="9000", height="7000", object_id="13"),
        # malformed UUID: excluded
        image("not-a-uuid", object_id="13"),
        # non-integer object id: excluded
        image("00000000-0000-4000-8000-000000000006", object_id="notanobject"),
        # kept, unranked (no sequence): object 18
        image("00000000-0000-4000-8000-000000000007", sequence="", object_id="18"),
        # kept, ranked: same object 18, must beat the unranked one
        image("00000000-0000-4000-8000-000000000008", object_id="18"),
        # object 19 exists but has no artist rows: still ships, without a creator
        image("00000000-0000-4000-8000-00000000000a", object_id="19"),
        # object 99 has no objects.csv row: orphan, excluded
        image("00000000-0000-4000-8000-00000000000b", object_id="99"),
    ])

    object_columns = CSV_COLUMNS["objects.csv"]

    def object_row(object_id, title, displaydate, attribution, medium, classification):
        row = [""] * len(object_columns)
        row[object_columns.index("objectid")] = object_id
        row[object_columns.index("title")] = title
        row[object_columns.index("displaydate")] = displaydate
        row[object_columns.index("attribution")] = attribution
        row[object_columns.index("medium")] = medium
        row[object_columns.index("classification")] = classification
        return row

    objects = _csv_text(object_columns, [
        object_row("12", "Adoration of the Magi", "c. 1450", "Workshop of Rogier van der Weyden",
                   "tempera on panel", "painting"),
        object_row("13", "Restricted Object", "c. 1500", "Anonymous", "oil on panel", "painting"),
        object_row("18", "Ranked Study", "1880", "", "graphite on paper", "drawing"),
        object_row("19", "Untitled (No Artist)", "1900", "", "bronze", "sculpture"),
        # object 20 is never referenced by any image: simply unused
        object_row("20", "Unpublished Object", "1901", "", "marble", "sculpture"),
    ])

    objects_constituents = _csv_text(CSV_COLUMNS["objects_constituents.csv"], [
        # object 12: donor and owner roles must never become the maker
        ["12", "101", "1", "donor"],
        ["12", "102", "2", "owner"],
        # object 12: two artists, out of order on purpose; displayorder must sort them
        ["12", "201", "2", "artist"],
        ["12", "200", "1", "artist"],
        # object 13: only a donor, so a kept image there would have no maker
        ["13", "101", "1", "donor"],
        # object 18: one artist
        ["18", "301", "1", "artist"],
    ])

    constituents = _csv_text(CSV_COLUMNS["constituents.csv"], [
        ["101", "Collector"],
        ["102", "Museum"],
        ["200", "Artist B (forward)"],
        ["201", "Artist A (forward)"],
        ["301", "Solo Maker"],
    ])

    def parse(text):
        return list(csv.DictReader(io.StringIO(text)))

    document = build_corpus(parse(published), parse(objects), parse(objects_constituents),
                            parse(constituents), generated_at="2026-11-30T00:00:00Z")
    counts = document["counts"]

    assert document["source"] == "nga" and document["commit"] == COMMIT and document["commitDate"] == COMMIT_DATE
    assert counts["rows"] == 12, counts
    assert counts["openaccess"] == 11, counts
    assert counts["excludedBy"]["openaccess"] == 1, counts
    assert counts["excludedBy"]["viewtype"] == 1, counts
    assert counts["excludedBy"]["iiifurl"] == 1, counts
    assert counts["excludedBy"]["pixels"] == 1, counts
    assert counts["excludedBy"]["uuid"] == 1, counts
    assert counts["excludedBy"]["objectid"] == 1, counts
    assert counts["excludedBy"]["duplicatePrimary"] == 2, counts  # higher-sequence rival for 12; ranked replacement for 18
    assert counts["noArtist"] == 2, counts  # object 19, and object 99 before its orphan exclusion
    assert counts["excludedBy"]["orphanObject"] == 1, counts  # object 99
    assert counts["qualified"] == 3, counts

    rows = {work["i"]: work for work in document["rows"]}
    assert sorted(rows) == ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000008",
                            "00000000-0000-4000-8000-00000000000a"], sorted(rows)
    # The lower sequence won for object 12; artists are displayorder-sorted and donors/owners never appear.
    assert rows["00000000-0000-4000-8000-000000000001"]["o"] == 12
    assert rows["00000000-0000-4000-8000-000000000001"]["k"] == [["200", "Artist B (forward)"],
                                                                 ["201", "Artist A (forward)"]]
    # The ranked row beat the unranked one for object 18.
    assert rows["00000000-0000-4000-8000-000000000008"]["o"] == 18
    assert rows["00000000-0000-4000-8000-000000000008"]["k"] == [["301", "Solo Maker"]]
    # The artist-less work ships with no `k` at all, and empty attribution stays out.
    assert "k" not in rows["00000000-0000-4000-8000-00000000000a"]
    assert "a" not in rows["00000000-0000-4000-8000-00000000000a"]
    # Title, medium, classification, date and the credit line come from the objects join, as reported.
    assert rows["00000000-0000-4000-8000-000000000001"]["t"] == "Adoration of the Magi"
    assert rows["00000000-0000-4000-8000-000000000001"]["d"] == "c. 1450"
    assert rows["00000000-0000-4000-8000-000000000001"]["a"] == "Workshop of Rogier van der Weyden"
    assert rows["00000000-0000-4000-8000-000000000001"]["m"] == "tempera on panel"
    assert rows["00000000-0000-4000-8000-000000000001"]["c"] == "painting"
    # Quoted multiline assistive text parsed as one field and is not carried into the corpus.
    for work in rows.values():
        assert "assistivetext" not in work and "maxpixels" not in work and "created" not in work

    serialized = serialize(document)
    round_trip = zlib.decompress(serialized, wbits=-15)
    assert round_trip == json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    print(f"self-test ok: {counts['qualified']} works, deflate round-trip "
          f"{len(round_trip)} -> {len(serialized)} bytes")


def main():
    parser = argparse.ArgumentParser(description="Build the pinned NGA corpus, or run its self-test.")
    parser.add_argument("--self-test", action="store_true", help="run the tiny-fixture checks and exit")
    parser.add_argument("--archive", type=Path, help="path to the pinned codeload zip of the opendata commit")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="corpus output path")
    arguments = parser.parse_args()

    if arguments.self_test:
        self_test()
        return
    if arguments.archive is None:
        parser.error("either --self-test or --archive is required")

    generated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    stream = open_archive(arguments.archive)
    document = build_corpus(stream("published_images.csv"), stream("objects.csv"),
                            stream("objects_constituents.csv"), stream("constituents.csv"),
                            generated_at=generated_at)
    if not document["rows"]:
        raise SystemExit("no rows qualified; refusing to write an empty corpus")

    payload = serialize(document)
    output = arguments.output
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(payload)

    counts = document["counts"]
    print(f"corpus written: {output} ({len(payload)} bytes compressed)")
    print(f"rows {counts['rows']}, openaccess {counts['openaccess']}, qualified {counts['qualified']}, "
          f"without artist {counts['noArtist']}")
    print("excluded by: " + json.dumps(counts["excludedBy"], ensure_ascii=False))
    print(f"commit {COMMIT}, commit date {COMMIT_DATE}, archive sha256 {ARCHIVE_SHA256}")


if __name__ == "__main__":
    main()
