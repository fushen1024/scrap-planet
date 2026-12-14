"""Verify the standalone Godot ZIP data pack, NEVER an APK or an installable build.

Run against this checkout: python tests/verify_game_data.py --zip PATH --sha256 EXPECTED_DIGEST [--stage M|N|O|S|T|U|V|W|X]
M is the original preview (default), N adds kelp, O adds local sorting,
S adds auxiliary recycling. T and U share the skimmer script inventory.
V adds return-time diagnostics. These checks identify file sets, not exact runtime revisions.
The APK verifier separately reuses the Godot resource checks under its assets/ prefix.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
SCENE = "scenes/game/game.tscn"
# Exact Android runtime profiles from the official Godot 4.7.2 release template.
# These are outside the Godot project and must never appear in a standalone data pack.
ANDROID_BASELINES = {
    "assets/dexopt/baseline.prof": "5c8ecf451ee7671ff148a42f57d1dfb2bd26f868ab9141bfe3c34f68e67ecedf",
    "assets/dexopt/baseline.profm": "5a00c2444c73258785333ade01c8616f743909c8f3e785e943896d65b14a5bcf",
}
CONFIGS = tuple("data/" + name + ".json" for name in
                "levels level_1 level_2 level_3 waste_defs buffs v0_1_test_map".split())
NOTICES = ("licenses/GODOT_ENGINE.txt", "licenses/GODOT_THIRD_PARTY.txt",
           "licenses/FUSION_PIXEL_OFL.txt", "assets/fonts/OFL.txt")
LEGACY_SCRIPTS = """
scenes/game/game scenes/game/workshop scenes/game/save_slots scenes/game/water_view
systems/progress/telemetry systems/progress/save_manager systems/world/terrain_border
systems/world/freight systems/world/waterways systems/world/region_roads systems/world/remote_bases
core/industry core/recycling core/production core/logistics data/industry_rules data/automation_rules
""".split()
# Pin this release's source closure, not whatever files happen to remain on disk.
SCRIPTS = tuple(name + ".gd" for name in LEGACY_SCRIPTS + """
core/base_construction core/config_loader core/industrial_catalog core/material_equivalence core/merchants
core/power_grid core/power_system core/powered_work core/refinery_sites core/renewable_refineries
core/simulation core/world_state systems/eco/ecology systems/eco/fiber_harvesters
systems/eco/industrial_remediation systems/eco/meadow_habitat systems/eco/planet_recovery
systems/eco/planet_tracker systems/eco/pollution_field systems/economy/recovery_order
systems/progress/milestone_journal systems/progress/offline_executor systems/progress/offline_policy
systems/progress/offline_report systems/progress/offline_settlement systems/progress/save_codec
systems/world/region_generator systems/world/test_map systems/world/waste_index
scenes/game/auto_sale_panel scenes/game/ecology_panel scenes/game/habitat_visuals
scenes/game/harvester_panel scenes/game/hud scenes/game/joystick scenes/game/merchant_panel
scenes/game/offline_report_panel scenes/game/planet_panel scenes/game/planet_recap
scenes/game/power_panel scenes/game/refinery_panel scenes/game/tutorial_guide_panel
scenes/game/water_chart scenes/game/workbench_panel scenes/game/world_view
data/biome_habitat_rules data/collection_rules data/merchant_rules data/milestone_rules data/power_rules
""".split())
KELP_SCRIPTS = SCRIPTS + ("scenes/game/kelp_panel.gd",)
SORTING_SCRIPTS = KELP_SCRIPTS + ("core/sorting_routes.gd", "core/sorting_network.gd",
                                  "data/sorting_rules.gd", "scenes/game/sorting_panel.gd")
AUXILIARY_SCRIPTS = SORTING_SCRIPTS + ("core/auxiliary_recycling.gd", "scenes/game/auxiliary_panel.gd")
SKIMMER_SCRIPTS = AUXILIARY_SCRIPTS + ("core/water_skimmer.gd", "scenes/game/skimmer_panel.gd")
STAGES = {
    "M": SCRIPTS,
    "N": KELP_SCRIPTS,
    "O": SORTING_SCRIPTS,
    "S": AUXILIARY_SCRIPTS,
    "T": SKIMMER_SCRIPTS,
    "U": SKIMMER_SCRIPTS,
    "V": SKIMMER_SCRIPTS + ("systems/progress/return_status.gd",),
    "W": SKIMMER_SCRIPTS + ("systems/progress/return_status.gd", "core/auxiliary_transfer.gd"),
    "X": SKIMMER_SCRIPTS + ("systems/progress/return_status.gd", "core/auxiliary_transfer.gd",
                            "systems/eco/kelp_farm.gd"),
}
STAGES["Y"] = STAGES["X"] + ("core/field_station.gd", "scenes/game/field_station_panel.gd")
# This is the one raw file whose exact bytes changed after M.
# Pin both revisions, so a newer checkout cannot silently bless a mixed archive.
KELP_CATALOG_SHA256 = "60b389a45e144b4b23120df662ae72c7f58eef79046773715a5a74023bdfffe1"
WASTE_SHA256 = {
    "M": "9bc05c92fea5ec692c070d5edd11321c3334812471df448dec8329e017ff1745",
    "N": KELP_CATALOG_SHA256,
    "O": KELP_CATALOG_SHA256,
    "S": KELP_CATALOG_SHA256,
    "T": KELP_CATALOG_SHA256,
    "U": KELP_CATALOG_SHA256,
    "V": KELP_CATALOG_SHA256,
    "W": KELP_CATALOG_SHA256,
    "X": KELP_CATALOG_SHA256,
    "Y": KELP_CATALOG_SHA256,
}
IMPORTS = tuple("assets/" + name for name in """
fonts/fusion-pixel-12px-zh_hans.ttf materials/alloy_blank.png materials/precision_rotor.png
materials/factory_kit.png materials/bio_resin.png industry/riparian_harvester.png
industry/renewable_refiner.png industry/levels/fabrication_workbench_2.png
flora/fiber_grass_growth.png flora/coastal_kelp_growth.png trade/merchant_landing_pad.png
audio/ambient_wind.wav audio/deny.wav audio/pickup.wav audio/unload.wav audio/upgrade.wav
release/title_landscape.png release/title_landscape_abandoned.png
""".split())
BINARY_RESOURCES = tuple("""
scenes/game/game.tscn ui/collection_hud.tscn
assets/effects/assembly_piston.tres assets/effects/collection_flash.tres
assets/effects/river_mist_material.tres assets/effects/sorting_belt.tres assets/effects/unload_burst.tres
assets/ground/land_recovery/industrial_recovery_tiles.tres assets/ground/waterways/waterway_tiles.tres
assets/ground/eco_basin_tiles.tres assets/ground/frontier_world_tiles.tres assets/ground/outpost_ground.tres
assets/robot/terrain_motion/collector_terrain_motion.tres assets/robot/collector_motion.tres
""".split())
RAW = ("assets/effects/river_mist.gdshader", "assets/icons/icon_512.png")
INVALID_ARCHIVE = (zipfile.BadZipFile, zlib.error, RuntimeError, KeyError, ValueError, TypeError, AttributeError)

EXCLUDED = re.compile(
    r"(^|/)(?:tests?|docs|dist|build|godot|logs?|__pycache__|cache|editor|shader_cache|\.git|\.gradle|"
    r"\.env(?:\..*)?|export_(?:credentials|presets)\.cfg|local\.properties|debug\.keystore|"
    r"(?:save|slot)[_-]?\d*\.(?:sav|dat|json))(/|$)|"
    r"\.(?:apk|apks|aab|idsig|zip|7z|rar|tar|gz|keystore|jks|key|pem|p12|pfx|log|docx|pyc?|md5|bak|tmp|sav)$",
    re.I,
)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def source_bytes(name):
    return (ROOT / name).read_bytes()


def check_entries(z, *, apk=False):
    """Audit the entire directory before decompressing any data, including CRC testing."""
    mib = 1 << 20
    require(len(z.infolist()) <= 8192, "ZIP file count exceeds limit")
    total = 0
    seen = set()
    for info in z.infolist():
        name = info.filename.rstrip("/")
        key = name.casefold()
        limit = 128 * mib if apk and key.startswith("lib/") else 32 * mib
        if key == "assets/assets.sparsepck":
            limit = mib
        elif key == "assets/_cl_":
            limit = 1024
        total += info.file_size
        require(info.file_size <= limit and total <= 256 * mib and info.compress_size <= 192 * mib
                and not (info.flag_bits & 1) and info.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED),
                f"Unsafe ZIP size, compression or encryption: {name}")
        require(len(info.filename.encode("utf-8")) <= 1024 and not info.filename.endswith("//")
                and (apk or not key.endswith(".sparsepck")), f"Invalid ZIP path: {name}")
        require(key not in seen and info.orig_filename == info.filename and not stat.S_ISLNK(info.external_attr >> 16)
                and not ({"", ".", ".."} & set(name.split("/"))) and not re.search(r"[\\:\x00-\x1f]", name)
                and (not EXCLUDED.search(name) or apk and name == "META-INF/com/android/build/gradle/app-metadata.properties"),
                f"Unexpected ZIP entry: {name}")
        seen.add(key)
    require(z.testzip() is None, "ZIP CRC failure")


def media_names():
    media = {p.relative_to(ROOT).as_posix() for p in (ROOT / "assets").rglob("*")
             if p.suffix in (".png", ".wav", ".ttf")}
    require(len(media) == 674 and set(IMPORTS) <= media, "Unexpected source media inventory")
    return media


def check_levels(data):
    levels = json.loads(data)["levels"]
    require(len(levels) == 20 and all(type(row.get("id")) is int and row["id"] == i
            for i, row in enumerate(levels, 1)), "Expected 20 ordered regions")


def preview_assets(z, prefix="", *, stage="M", android_sparse=False):
    """Read the exact export closure. Outside this closure, even orphaned imports are not allowed."""
    seen = set()

    def read(name):
        key = prefix + name
        require(key in z.NameToInfo and z.getinfo(key).file_size > 0, f"Missing or empty {name}")
        seen.add(key)
        return z.read(key)

    def target(name):
        pattern = r'^path(?:\.[\w.]+)?="res://([^"]+)"'
        paths = re.findall(pattern, read(name).decode("utf-8"), re.M)
        if name.endswith(".import"):
            original = re.findall(pattern, source_bytes(name).decode("utf-8"), re.M)
            require(paths == original, f"Different import mapping: {name}")
        require(len(paths) == 1, f"Expected one runtime path: {name}")
        return paths[0]

    check_levels(read("data/levels.json"))
    project = read("project.binary")
    require(project.startswith(b"ECFG") and SCENE.encode() in project, "Wrong Godot main scene")
    read(".godot/uid_cache.bin")
    classes = read(".godot/global_script_class_cache.cfg")
    require(b"res://tests/" not in classes and b"res://scenes/art_review/" not in classes, "Test-only class")
    scripts = STAGES[stage]
    for name in scripts:
        require(target(name + ".remap") == name + "c" and read(name + "c").startswith(b"GDSC"),
                f"Invalid compiled script: {name}")
    for name in CONFIGS + NOTICES + RAW:
        data = read(name)
        if not prefix and name == "data/waste_defs.json":
            require(hashlib.sha256(data).hexdigest() == WASTE_SHA256[stage],
                    f"Wrong stage {stage} catalog: {name}")
        else:
            require(data == source_bytes(name), f"Stale packaged file: {name}")
    require(read(NOTICES[-1]) == read(NOTICES[-2]), "Font license mismatch")
    for name in BINARY_RESOURCES:
        path = target(name + ".remap")
        suffix = ".scn" if name.endswith(".tscn") else ".res"
        filename = re.escape(Path(name).stem + suffix)
        require(re.fullmatch(r"\.godot/exported/\d+/(?:export-[\da-f]+-)?" + filename, path)
                and read(path).startswith((b"RSRC", b"RSCC")), f"Bad compiled resource: {name}")

    media = media_names()
    for name in sorted(media):
        path = target(name + ".import")
        extension = {".png": ".ctex", ".wav": ".sample", ".ttf": ".fontdata"}[Path(name).suffix]
        base = ".godot/imported/" + Path(name).name + "-"
        require(path.startswith(base) and path.endswith(extension)
                and read(path).startswith(b"GST2" if extension == ".ctex" else (b"RSRC", b"RSCC")),
                f"Broken import: {name}")
    # Godot Android may add launch arguments; a standalone data pack must never contain them.
    if prefix:
        seen.add(prefix + "_cl_")
    if android_sparse:
        require(prefix == "assets/" and stage == "O", "Sparse index is Android-only")
        seen.add(prefix + "assets.sparsepck")
        for path, sha in ANDROID_BASELINES.items():
            require(path in z.NameToInfo and hashlib.sha256(z.read(path)).hexdigest() == sha,
                    f"Missing or changed Android baseline: {path}")
            seen.add(path)
    extra = {info.filename for info in z.infolist() if not info.is_dir() and info.filename.casefold().startswith(prefix)} - seen
    require(not extra, f"Unexpected project file(s): {sorted(extra)[:4]}")
    # Only a source census: some paths are assembled at runtime, so absence is not proof of dead art.
    sources = scripts + CONFIGS + BINARY_RESOURCES + ("project.godot", "assets/effects/river_mist.gdshader")
    text = b"\n".join(source_bytes(name) for name in sources)
    images = {name for name in media if name.endswith(".png")}
    promo = {name for name in images if name.startswith("assets/release/")}
    indirect = {name for name in images if name[7:].encode() not in text}
    return (f"20 regions; {len(scripts)} scripts; {len(media)} media imports; 4 notices; "
            f"{len(indirect)}/{len(images)} PNGs, {len(promo & indirect)}/{len(promo)} release images "
            "without literal paths in source (dynamic paths may still be used)")


def verify_archive(path, *, stage="M"):
    try:
        with zipfile.ZipFile(path) as z:
            check_entries(z)
            return preview_assets(z, stage=stage)
    except INVALID_ARCHIVE as exc:
        raise SystemExit(f"Invalid data pack: {exc}") from exc


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--stage", choices=STAGES, default="M")
    parser.add_argument("--zip", type=Path, required=True)
    parser.add_argument("--sha256", type=str.lower, required=True)
    args = parser.parse_args(argv)
    require(args.zip.suffix.lower() == ".zip", "Only a standalone Godot data ZIP is accepted")
    require(re.fullmatch("[0-9a-f]{64}", args.sha256), "Expected a 64-digit SHA-256 hex digest")
    require(digest(args.zip) == args.sha256, "Data ZIP SHA-256 mismatch before inspection")
    report = verify_archive(args.zip, stage=args.stage)
    require(digest(args.zip) == args.sha256, "Data ZIP changed during inspection")
    print("PASS Godot DATA ONLY; NOT an APK or installable build; CRC;", f"stage {args.stage};", report)
    print("Data ZIP SHA256", args.sha256)


if __name__ == "__main__":
    try:
        main()
    except OSError as exc:
        raise SystemExit(f"Data-pack verification failed: {exc}") from exc
