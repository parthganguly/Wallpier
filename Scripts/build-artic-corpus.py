#!/usr/bin/env python3
"""Build Wallpier's pinned Art Institute of Chicago corpus from the official api-data archive.

The archive is the AIC's own monthly full dump (`api-data`, the GitHub archive of the same rows the
official API serves), downloaded from the wildcard S3 snapshot. Sol's transport receipt records its
exact SHA-256 and the snapshot's Last-Modified date, so the generator refuses any other archive.
Each tar member `artic-api-data/json/artworks/<id>.json` is one raw row dict; the generator keeps the
documented CC0 factual fields only — `id`, `title`, `date_display`, `medium_display`,
`artist_display` (verbatim, qualifiers intact), `artist_title`, `artist_id`, `artwork_type_title`,
`place_of_origin`, `main_reference_number` — and carries none of the long descriptions, LQIP
thumbnails, colour chips, trademarks, rights-bearing media fields (`image_id`) or any other column
the dump happens to include. There is no count cap: every applicable factual row ships.

A row's single creator pivot (`v`) is the record's own `artist_id`, and only when the row itself
states it reliably: one id in `artist_ids`, and `artist_titles` exactly matching the record's
`artist_title`. A qualified, multiple or mismatched attribution keeps its text (`a`, `n`) but never
gains an id — none is invented.

The program is text-only: Wallpier never fetches AIC media (the API/IIIF image endpoints refuse
unauthorised clients), so no image address is stored and none is built.

Output: AIC1, a zlib-compressed UTF-8 string table and ordered artwork records. The header
retains the original archive digest, snapshot date, generation date and exclusion counts.

    python3 -I Scripts/build-artic-corpus.py --self-test
    python3 -I Scripts/build-artic-corpus.py --archive /path/to/artic-api-data.tar.bz2

The generator runs offline on the maintainer's machine; the app only ever reads the bundled result.
"""

import argparse
import bz2
import hashlib
import json
import re
import struct
import sys
import tarfile
import zlib
from datetime import datetime, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT = REPO_ROOT / "Wallpier" / "Resources" / "artic-corpus.bin.zlib"

# Pinned upstream, recorded from receipts before this generator first ran. Never update these from a
# download alone: a new snapshot is a deliberate rerun after the receipts are re-verified.
ARCHIVE_SHA256 = "632d9b8796015c577ca54120a5466a8cd916ad24ff522b2650a9ef29573f7892"
SNAPSHOT_DATE = "2026-10-18"   # receipt `Last-Modified: Sun, 18 Oct 2026 06:38:28 GMT`
ARCHIVE_PREFIX = "artic-api-data/json/artworks"

# The member IS the id: `artworks/<id>.json`, no padding, no suffix. Anything else is not a row.
MEMBER = re.compile(r"^artic-api-data/json/artworks/([1-9][0-9]*)\.json$")

# Documented CC0 factual text fields, in the order they may land on a row. Nothing outside this
# table is copied from a record.
TEXT_FIELDS = (
    ("d", "date_display"),
    ("a", "artist_display"),
    ("n", "artist_title"),
    ("m", "medium_display"),
    ("y", "artwork_type_title"),
    ("o", "place_of_origin"),
    ("r", "main_reference_number"),
)


def _text(record, field):
    """The record's non-empty text for a field, or None. Whitespace-only text is absent, never guessed."""
    value = record.get(field)
    if not isinstance(value, str):
        return None
    stripped = value.strip()
    return stripped or None


def _reliable_creator(record):
    """The row's own `artist_id`, exactly as recorded, only when the row itself vouches for it."""
    artist_id = record.get("artist_id")
    if not isinstance(artist_id, int) or isinstance(artist_id, bool) or artist_id < 1:
        return None
    artist_ids = record.get("artist_ids")
    if not isinstance(artist_ids, list) or artist_ids != [artist_id]:
        return None
    artist_title = _text(record, "artist_title")
    if artist_title is None:
        return None
    artist_titles = record.get("artist_titles")
    if not isinstance(artist_titles, list) or artist_titles != [artist_title]:
        return None
    return artist_id


def build_row(member_id, record):
    """The compact row a record becomes, or None when the record is not an applicable factual row.

    Returns `(row, exclusion)`; a kept row always has an exclusion of None.
    """
    record_id = record.get("id")
    if not isinstance(record_id, int) or isinstance(record_id, bool) or record_id != member_id:
        return None, "id"
    title = _text(record, "title")
    if title is None:
        return None, "title"
    row = {"i": record_id, "t": title}
    for key, field in TEXT_FIELDS:
        value = _text(record, field)
        if value:
            row[key] = value
    artist_id = _reliable_creator(record)
    if artist_id is not None:
        row["v"] = artist_id
    return row, None


def build_corpus(members, generated_at):
    """Join the archive's artwork rows into the corpus document. Pure: no archive, no output side effects."""
    counts = {"rows": 0, "kept": 0, "noCreator": 0,
              "excludedBy": {"member": 0, "malformed": 0, "id": 0, "title": 0}}
    rows = []
    for name, payload in members:
        counts["rows"] += 1
        match = MEMBER.fullmatch(name)
        if match is None:
            counts["excludedBy"]["member"] += 1
            continue
        try:
            record = json.loads(payload.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            counts["excludedBy"]["malformed"] += 1
            continue
        if not isinstance(record, dict):
            counts["excludedBy"]["malformed"] += 1
            continue
        row, exclusion = build_row(int(match.group(1)), record)
        if row is None:
            counts["excludedBy"][exclusion] += 1
            continue
        if "v" not in row:
            counts["noCreator"] += 1
        rows.append(row)

    # Id order is the dump's own; the app sorts matches for display, so paging is stable either way.
    rows.sort(key=lambda row: row["i"])
    counts["kept"] = len(rows)
    document = {
        "source": "artic",
        "archiveSHA256": ARCHIVE_SHA256,
        "snapshotDate": SNAPSHOT_DATE,
        "generatedAt": generated_at,
        "counts": counts,
        "rows": rows,
    }
    return document


def serialize(document):
    """AIC1 stores each distinct factual string once. All integer words are little-endian uint32.

    The first eight bytes are the magic and uncompressed size. Inside the checksummed zlib stream
    come header length, string count, work count, the UTF-8 JSON header, length-prefixed UTF-8
    strings, then ten words per work. Zero means absent for both string indices and artist IDs.
    """
    rows = document["rows"]
    metadata = {key: value for key, value in document.items() if key != "rows"}
    header = json.dumps(metadata, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    strings = {"": 0}
    records = bytearray()
    for row in rows:
        indices = [strings.setdefault(row[key], len(strings)) if key in row else 0
                   for key in ("t", "d", "a", "n", "m", "y", "o", "r")]
        records.extend(struct.pack("<10I", row["i"], row.get("v", 0), *indices))
    payload = bytearray(struct.pack("<3I", len(header), len(strings), len(rows)))
    payload.extend(header)
    for text in strings:
        value = text.encode("utf-8")
        payload.extend(struct.pack("<I", len(value)))
        payload.extend(value)
    payload.extend(records)
    return b"AIC1" + struct.pack("<I", len(payload)) + zlib.compress(payload, 9)


def open_archive(path):
    """Stream the artwork rows from the pinned archive, verifying digest and layout first."""
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    if digest.hexdigest() != ARCHIVE_SHA256:
        raise SystemExit(
            f"archive digest mismatch: expected {ARCHIVE_SHA256}, got {digest.hexdigest()}. "
            "Do not ship a corpus from an unverified archive.")

    def stream():
        with bz2.open(path, "rb") as decompressed, tarfile.open(fileobj=decompressed, mode="r|") as archive:
            for member in archive:
                if not member.isfile():
                    continue
                name = member.name.lstrip("./")
                if not name.startswith(ARCHIVE_PREFIX):
                    continue
                extracted = archive.extractfile(member)
                if extracted is None:
                    continue
                yield name, extracted.read()

    return stream


def _record_bytes(record):
    return json.dumps(record, ensure_ascii=False).encode("utf-8")


def self_test():
    """Tiny inline rows over every rule; the corpus document must come out exactly as decided."""
    seurat = {
        "id": 7, "title": "A Sunday on La Grande Jatte — 1884",
        "date_display": "1884/86",
        "artist_display": "Georges Seurat\nFrench, 1859-1891",
        "artist_title": "Georges Seurat", "artist_id": 27732, "artist_ids": [27732],
        "artist_titles": ["Georges Seurat"],
        "medium_display": "Oil on canvas", "artwork_type_title": "Painting",
        "place_of_origin": "France", "main_reference_number": "1926.224",
        # Columns the dump carries but the corpus must never copy:
        "image_id": "e85b4d55-a3c0-1dd2-4b8c-05f5e2ad5eb3", "is_public_domain": True,
        "description": "<p>A long description</p>", "credit_line": "Gift of the Friends of the Museum",
        "thumbnail": {"lqip": "data:image/gif;base64,R0lGODlh"},
    }
    members = [
        # Kept: the full factual row, sorted first by id.
        ("artic-api-data/json/artworks/7.json", _record_bytes(seurat)),
        # Kept minimal: only the id and title are factual enough to stand alone; no creator is invented.
        ("artic-api-data/json/artworks/12.json", _record_bytes({"id": 12, "title": "Skating in Central Park",
                                                                "artist_ids": [], "artist_titles": []})),
        # Kept, but the attribution is qualified and multiple, so its text ships without an id.
        ("artic-api-data/json/artworks/20.json", _record_bytes({
            "id": 20, "title": "Etching after van Dyck",
            "artist_display": "Robert van Voerst (Flemish, 1597-1636/37)\nafter Anthony van Dyck (Flemish, 1599-1641)",
            "artist_title": "Robert van Voerst", "artist_id": 27558, "artist_ids": [27558, 9],
            "artist_titles": ["Robert van Voerst"]})),
        # Kept, but `artist_titles` disagrees with `artist_title`, so no pivot id.
        ("artic-api-data/json/artworks/25.json", _record_bytes({
            "id": 25, "title": "Mismatched Credit", "artist_title": "A. Maker",
            "artist_id": 3, "artist_ids": [3], "artist_titles": ["B. Maker"]})),
        # Kept, but the artist id is absent while the ids list holds it as null.
        ("artic-api-data/json/artworks/27.json", _record_bytes({
            "id": 27, "title": "Null Artist", "artist_id": None, "artist_ids": [None],
            "artist_titles": ["Someone"]})),
        # Excluded: the record's id disagrees with its own member name.
        ("artic-api-data/json/artworks/100.json", _record_bytes({"id": 101, "title": "Off By One"})),
        # Excluded: a record id that is not a plain positive integer.
        ("artic-api-data/json/artworks/110.json", _record_bytes({"id": "110", "title": "String Id"})),
        # Excluded: no usable title.
        ("artic-api-data/json/artworks/120.json", _record_bytes({"id": 120, "title": None})),
        ("artic-api-data/json/artworks/130.json", _record_bytes({"id": 130, "title": "   "})),
        # Excluded: the payload is not a JSON object.
        ("artic-api-data/json/artworks/140.json", b"not json"),
        ("artic-api-data/json/artworks/150.json", b"[]"),
        # Excluded: not a row member (padded id, bare id 0, stray file).
        ("artic-api-data/json/artworks/016.json", _record_bytes({"id": 16, "title": "Padded"})),
        ("artic-api-data/json/artworks/0.json", _record_bytes({"id": 0, "title": "Zero"})),
        ("artic-api-data/json/artworks/.DS_Store", b"\x00"),
    ]

    document = build_corpus(members, generated_at="2026-11-30T00:00:00Z")
    counts = document["counts"]

    assert document["source"] == "artic" and document["snapshotDate"] == SNAPSHOT_DATE
    assert document["archiveSHA256"] == ARCHIVE_SHA256
    assert counts["rows"] == 14, counts
    assert counts["excludedBy"]["member"] == 3, counts
    assert counts["excludedBy"]["malformed"] == 2, counts
    assert counts["excludedBy"]["id"] == 2, counts
    assert counts["excludedBy"]["title"] == 2, counts
    assert counts["noCreator"] == 4, counts  # rows 12, 20, 25 and 27 ship without a reliable id
    assert counts["kept"] == 5, counts

    rows = {row["i"]: row for row in document["rows"]}
    assert sorted(rows) == [7, 12, 20, 25, 27], sorted(rows)
    # The full row keeps exactly the documented factual fields, verbatim; no image, rights or dump
    # column ever follows it into the corpus.
    assert rows[7]["t"] == "A Sunday on La Grande Jatte — 1884"
    assert rows[7]["d"] == "1884/86"
    assert rows[7]["a"] == "Georges Seurat\nFrench, 1859-1891"
    assert rows[7]["n"] == "Georges Seurat"
    assert rows[7]["v"] == 27732
    assert rows[7]["m"] == "Oil on canvas"
    assert rows[7]["y"] == "Painting"
    assert rows[7]["o"] == "France"
    assert rows[7]["r"] == "1926.224"
    serialized_probe = json.dumps(rows[7], ensure_ascii=False, separators=(",", ":"))
    for forbidden in ("image_id", "is_public_domain", "description", "credit_line", "thumbnail", "lqip"):
        assert forbidden not in serialized_probe, forbidden
    # The minimal row carries only what it states; empty ids lists never become a creator.
    assert set(rows[12]) == {"i", "t"}
    # A qualified, multi-id attribution keeps its verbatim text and its title but no id.
    assert rows[20]["a"] == ("Robert van Voerst (Flemish, 1597-1636/37)\n"
                             "after Anthony van Dyck (Flemish, 1599-1641)")
    assert rows[20]["n"] == "Robert van Voerst"
    assert "v" not in rows[20] and "v" not in rows[25] and "v" not in rows[27]
    assert rows[25]["n"] == "A. Maker"

    serialized = serialize(document)
    assert serialized[:4] == b"AIC1"
    round_trip = zlib.decompress(serialized[8:])
    assert len(round_trip) == struct.unpack_from("<I", serialized, 4)[0]
    header_size, text_count, work_count = struct.unpack_from("<3I", round_trip)
    pos = 12 + header_size
    assert json.loads(round_trip[12:pos]) == {k: v for k, v in document.items() if k != "rows"}
    strings = []
    for _ in range(text_count):
        length, = struct.unpack_from("<I", round_trip, pos)
        pos += 4
        strings.append(round_trip[pos:pos+length].decode("utf-8"))
        pos += length
    assert strings[0] == ""
    decoded = []
    for object_id, artist_id, *indices in struct.iter_unpack("<10I", round_trip[pos:]):
        fields = {k: strings[i] for k, i in zip(("t", "d", "a", "n", "m", "y", "o", "r"), indices) if i}
        decoded.append(dict(fields, i=object_id, **({"v": artist_id} if artist_id else {})))
    assert len(decoded) == work_count and decoded == document["rows"]
    expected_creatorless = sum(1 for row in document["rows"] if "v" not in row)
    assert expected_creatorless == 4, expected_creatorless
    assert counts["noCreator"] == expected_creatorless, counts
    print(f"self-test ok: {counts['kept']} works, deflate round-trip "
          f"{len(round_trip)} -> {len(serialized)} bytes")


def main():
    parser = argparse.ArgumentParser(description="Build the pinned AIC corpus, or run its self-test.")
    parser.add_argument("--self-test", action="store_true", help="run the tiny-fixture checks and exit")
    parser.add_argument("--archive", type=Path, help="path to the pinned tar.bz2 of the api-data snapshot")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="corpus output path")
    arguments = parser.parse_args()

    if arguments.self_test:
        self_test()
        return
    if arguments.archive is None:
        parser.error("either --self-test or --archive is required")

    generated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    document = build_corpus(open_archive(arguments.archive)(), generated_at=generated_at)
    if not document["rows"]:
        raise SystemExit("no rows qualified; refusing to write an empty corpus")

    payload = serialize(document)
    output = arguments.output
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(payload)

    counts = document["counts"]
    print(f"corpus written: {output} ({len(payload)} bytes compressed)")
    print(f"rows {counts['rows']}, kept {counts['kept']}, without a reliable creator {counts['noCreator']}")
    print("excluded by: " + json.dumps(counts["excludedBy"], ensure_ascii=False))
    print(f"snapshot date {SNAPSHOT_DATE}, archive sha256 {ARCHIVE_SHA256}")


if __name__ == "__main__":
    main()
