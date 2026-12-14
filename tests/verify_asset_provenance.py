#!/usr/bin/env python3
"""Read-only preflight for the Scrap Planet media inventory. No network, APK signing or approvals."""
import argparse
import json
from pathlib import Path
import re
import sys
from collections import Counter
import csv, io, hashlib
BASE = Path(__file__).resolve().parents[1]


def sha(data):
    return hashlib.sha256(data).hexdigest()


def content(path):
    data = path.read_bytes()
    if path.suffix in {".txt", ".tres", ".gdshader"}:
        data = data.replace(b"\r\n", b"\n")
    return data


def engine_notices(facts):
    version = facts["version"]
    components, licenses = facts["components"], facts["licenses"]
    sections = [
        "Godot Engine | Component notices and license texts",
        "Engine build: {} / {}".format(version["string"], version["hash"]),
        "Source: Engine.get_copyright_info() and Engine.get_license_info().",
        "This is the engine's full attribution catalog. Not all components are built on every platform.",
        "",
        f"COMPONENTS ({len(components)})",
    ]
    for number, item in enumerate(components, 1):
        sections.extend(["", f'{number}. {item["name"]}'])
        for part in item["parts"]:
            sections.extend("   Files: " + s for s in part["files"])
            sections.extend("   Copyright: " + s for s in part["copyright"])
            sections.append("   License: " + part["license"])
    sections.extend(["", f"LICENSE TEXTS ({len(licenses)})"])
    for key in sorted(licenses):
        sections.extend(["", "===== " + key + " =====", "", licenses[key]])
    return {
        "licenses/GODOT_ENGINE.txt": facts["engine"].encode("utf-8"),
        "licenses/GODOT_THIRD_PARTY.txt": "\n".join(sections).encode("utf-8"),
    }

RULES = {
    ".png": ("image", "unverified", "no_release_record"),
    ".wav": ("sound", "unverified", "no_release_record"),
    ".ttf": ("font", "notice_present", "assets/fonts/OFL.txt"),
    ".tres": ("godot_resource", "source_only", "not_a_media_grant"),
    ".gdshader": ("shader", "source_only", "not_a_media_grant"),
}


def expected_inventory():
    rows = []
    for path in sorted((BASE / "assets").rglob("*"), key=lambda p: p.as_posix()):
        if not path.is_file() or path.suffix in {".import", ".uid"}:
            continue
        name = path.relative_to(BASE).as_posix()
        if name in {"assets/README.md", "assets/fonts/OFL.txt"}:
            continue
        if path.suffix not in RULES or path.is_symlink():
            raise ValueError(f"unclassified file or symlink: {name}")
        kind, state, evidence = RULES[path.suffix]
        body = content(path)
        rows.append((name, kind, len(body), sha(body), state, evidence))
    table = io.StringIO(newline="")
    writer = csv.writer(table, lineterminator="\n")
    writer.writerow(("path", "kind", "normalized_bytes", "sha256", "status", "evidence"))
    writer.writerows(rows)
    return rows, table.getvalue().encode("utf-8")

MANIFEST = "docs/ASSET_PROVENANCE.csv"
INVENTORY_SHA = "76d4aaef9346afd81581932be305656194c214cd71078153adcfea1596b06c72"
NOTICES = {
    "licenses/GODOT_ENGINE.txt": "b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80",
    "licenses/GODOT_THIRD_PARTY.txt": "38c62367cc3c28ba89e6ee02cc383c85c577d096c3ef5cb827fd39f52215311f",
    "licenses/FUSION_PIXEL_OFL.txt": "bc518cf64b8032c07690f33cc270c35c179255a6ac8efa7c165ebae7e8f76a63",
}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def verify_sources():
    # Static dependency guard only. A packaged-project boot test remains necessary.
    game = (BASE / "project.godot").read_text(encoding="utf-8-sig")
    check('run/main_scene="res://scenes/game/game.tscn"' in game, "game entry changed")
    review = BASE / "scenes/art_review"
    skipped = [BASE / "scenes/asset_preview.tscn", BASE / "scenes/collection_art_preview.tscn"]
    skipped.extend(p for p in review.rglob("*") if p.is_file())
    identifiers = set()
    for path in skipped:
        if path.suffix not in {".tscn", ".gd", ".uid"}:
            continue
        source = path.read_text(encoding="utf-8-sig")
        identifiers.update(re.findall(r"^class_name\s+(\w+)", source, re.M))
        if path.suffix == ".uid":
            identifiers.add(source.strip())
        elif path.suffix == ".tscn":
            identifiers.update(re.findall(r'uid="(uid://[^"]+)"', source.splitlines()[0]))
    identifiers.discard("")
    scripts = [BASE / "project.godot"]
    for folder in ("core", "systems", "scenes/game", "assets", "ui", "data"):
        scripts.extend(p for p in (BASE / folder).rglob("*")
                       if p.suffix in {".gd", ".tscn", ".json", ".tres", ".gdshader"})
    blocked = re.compile(r"(?:^|[/\\])(?:art_review/|(?:collection_art_|asset_)preview\.tscn)")
    for path in scripts:
        src = path.read_text(encoding="utf-8-sig")
        check(not blocked.search(src) and not any(name in src for name in identifiers),
              f"runtime may reference an excluded preview resource: {path.relative_to(BASE)}")
    return len(scripts)


def verify(report=None):
    rows, expected = expected_inventory()
    body = (BASE / MANIFEST).read_bytes().replace(b"\r\n", b"\n")
    check(sha(body) == INVENTORY_SHA, "provenance manifest changed: review and re-pin before preview")
    if body != expected:
        diffs = sorted(set(expected.splitlines()) ^ set(body.splitlines()))
        names = sorted({line.split(b",", 1)[0].decode("utf-8", "replace") for line in diffs})
        raise ValueError(f"asset inventory mismatch: {names[:8]}")
    for path, digest in NOTICES.items():
        check(sha(content(BASE / path)) == digest, f"notice changed: {path}")
    check((BASE / "licenses/FUSION_PIXEL_OFL.txt").read_bytes() == (BASE / "assets/fonts/OFL.txt").read_bytes(),
          "included OFL must be an exact copy of the source")
    if report:
        facts = json.loads(report.read_text(encoding="utf-8-sig"))
        for path, raw in engine_notices(facts).items():
            check(content(BASE / path) == raw, f"engine API mismatch: {path}")
    sources = verify_sources()
    kinds = Counter(r[1] for r in rows)
    unresolved = [r for r in rows if r[4] == "unverified"]
    print(f"PREVIEW CHECK PASS: {len(rows)} resources; {len(NOTICES)} notices + original OFL; "
          f"{sources} static runtime sources inspected.")
    print(f"PUBLICATION BLOCKED: {len(unresolved)} files lack verified rights "
          f"({kinds['image']} PNG, {kinds['sound']} WAV). No distribution clearance.")
    return len(unresolved)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--publish", action="store_true", help="Fail until the rights review is complete.")
    parser.add_argument("--engine-json", type=Path, help="Compare notices with a local Engine API capture.")
    args = parser.parse_args()
    try:
        verify(args.engine_json)
    except (OSError, KeyError, ValueError, TypeError, IndexError) as error:
        print("PREVIEW CHECK FAILED:", error, file=sys.stderr)
        return 1
    # Deliberately fail closed; rights review also covers source and distribution context.
    return 2 if args.publish else 0


if __name__ == "__main__":
    sys.exit(main())
