"""Build a new local Windows trial only, then run a guarded two-process slot check."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import uuid

TOOLS = Path(__file__).absolute().parent
ROOT = TOOLS.parent
if __name__ == "__main__":
    sys.path.insert(0, str(TOOLS))
import windows_trial as trial
from windows_trial import require

MAIN = 'run/main_scene="res://scenes/game/game.tscn"'
BOOT = '''[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://aq_boot.gd" id="1"]

[node name="TrialGate" type="Node"]
script = ExtResource("1")
'''


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    require(trial.safe(path.parent), "unsafe output")
    with path.open("xb") as stream:
        stream.write(data)


def copy_verified(src, dst, expected):
    require(not trial.safe(src), "expected regular source")
    data = src.read_bytes()
    require(sha256(data).hexdigest() == expected, f"changed input: {src.name}")
    write(dst, data)
    require(trial.digest(dst) == expected, "copy verification failed")


def import_target(name, text):
    suffix = {".png": ".ctex", ".wav": ".sample", ".ttf": ".fontdata"}[Path(name).suffix]
    found = re.findall(r'^path(?:\.[\w.]+)?="res://([^"]+)"', text, re.M)
    shape = re.escape(".godot/imported/" + Path(name).name + "-") + r"[0-9a-f]{32}" + re.escape(suffix)
    require(re.findall(r'^source_file="res://([^"]+)"', text, re.M) == [name]
            and len(found) == 1 and re.fullmatch(shape, found[0]), f"unsafe import: {name}")
    return found[0]


def collect_imports(game, stage, sources):
    media = {name for name in sources if name.endswith((".png", ".wav", ".ttf"))}
    require(media == {name[:-7] for name in sources if name.endswith(".import")} and media,
            "media inputs and import paths differ")
    targets = {}
    for name in sorted(media):
        spec = name + ".import"
        target = import_target(name, (game / spec).read_text("utf8"))
        require(target not in targets and target == import_target(name, (stage / spec).read_text("utf8")),
                f"changed import target: {name}")
        src = stage / target
        require(not trial.safe(src), "non-file import")
        with src.open("rb") as stream:
            header = stream.read(4)
        require(header in ((b"GST2",) if name.endswith(".png") else (b"RSCC", b"RSRC")),
                f"broken compiled resource: {name}")
        targets[target] = trial.digest(src)
        copy_verified(src, game / target, targets[target])
    classes = ".godot/global_script_class_cache.cfg"
    require(not trial.safe(stage / classes), "missing class cache")
    names = re.findall(r'"path": "res://([^"]+)"', (stage / classes).read_text("utf8"))
    require(names and all(n in sources and n.endswith(".gd") for n in names), "invalid global classes")
    targets[classes] = trial.digest(stage / classes)
    copy_verified(stage / classes, game / classes, targets[classes])
    return targets


def bundle_id(schema, revision):
    require(re.fullmatch(r"[1-9][0-9]*", schema), "invalid schema")
    if revision is None:
        return "AQ" + schema + "-" + uuid.uuid4().hex[:10]
    require(re.fullmatch(r"[a-f0-9]{40}", revision), "expected reviewed full revision")
    return "Play-v" + schema + "-" + revision[:7]


def build(source, count, pin, *, frozen_root=None, revision=None):
    # Internal caller may supply a separately attested, read-only QA tree. Output stays here.
    require((frozen_root is None) == (revision is None), "frozen root and revision belong together")
    candidate = ROOT if frozen_root is None else frozen_root
    require(trial.safe(candidate), "expected isolated candidate")
    require(os.name == "nt" and sys.version_info >= (3, 10), "Windows and Python 3.10+ required")
    engine = ROOT.parent / "Play-AB" / "Godot.exe"
    require(not trial.safe(engine) and trial.digest(engine) == trial.ENGINE, "wrong AB engine")
    raw = source.snapshot(candidate)
    entries = source.parse_manifest(raw)
    require(len(entries) == count and sha256(raw).hexdigest() == pin, "wrong frozen source pin/count")
    schema = re.findall(r"^const SCHEMA_VERSION := (\d+)$",
                        (candidate / "core/world_state.gd").read_text("utf8"), re.M)
    require(len(schema) == 1, "cannot identify schema")
    stamp = bundle_id(schema[0], revision)
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    require(trial.safe(dist), "unsafe output root")
    work = dist / ("trial-" + uuid.uuid4().hex[:10])
    work.mkdir()
    package = work / stamp
    runtime = package / "runtime"
    game = runtime / "game"
    stage = work / "import"
    editor = work / "engine"
    scratch = work / "scratch"
    scratch.mkdir()
    print("AQ scratch:", work, flush=True)
    copy_verified(engine, runtime / "Godot.exe", trial.ENGINE)
    copy_verified(engine, editor / "Godot.exe", trial.ENGINE)
    write(editor / "_sc_", b"")
    write(editor / "editor_data/editor_settings-4.7.tres",
          b'[gd_resource type="EditorSettings" format=3]\n[resource]\nnetwork/connection/network_mode = 0\n')
    # No APK preset, tests, add-ons, editor state or old .godot/ file is staged.
    expected = {}
    for name, digest in entries.items():
        if name not in ("export_presets.cfg", "project.godot"):
            copy_verified(candidate / name, stage / name, digest)
            copy_verified(stage / name, game / name, digest)
            expected[name] = digest
    original = candidate / "project.godot"
    require(not trial.safe(original) and trial.digest(original) == entries["project.godot"], "project drift")
    cfg = original.read_text("utf8")
    require(cfg.count(MAIN) == 1 and "[autoload]" not in cfg and "custom_user_dir" not in cfg,
            "review changed project startup")
    gate = 'run/main_scene="res://aq_boot.tscn"\nconfig/use_custom_user_dir=true\n'
    cfg = cfg.replace(MAIN, gate + f'config/custom_user_dir_name="{stamp}"')
    boot = (TOOLS / "aq_boot.gd.txt").read_text("utf8")
    boot = boot.replace("@@STAMP@@", stamp).replace("@@SCHEMA@@", schema[0])
    for name, text in {"project.godot": cfg, "aq_boot.gd": boot, "aq_boot.tscn": BOOT}.items():
        write(stage / name, text.encode())
        write(game / name, text.encode())
        expected[name] = sha256(text.encode()).hexdigest()
    # Import staging has the same closed startup gate, never the original entry.
    trial.check_payload(stage, expected)
    trial.engine(editor / "Godot.exe", stage, scratch, scratch, "import")
    imports = collect_imports(game, stage, entries)
    total = len(imports) - 1  # global class map is counted separately
    expected.update(imports)
    approved = {"game/" + n: h for n, h in expected.items()}
    approved["Godot.exe"] = trial.ENGINE
    trial.check_payload(runtime, approved)
    receipt = {"revision": revision, "source_sha256": pin, "count": count, "schema": int(schema[0]),
               "media": total, "files": approved}
    data = json.dumps(receipt, sort_keys=True, indent=2).encode()
    write(package / "manifest.json", data)
    launcher = (TOOLS / "windows_trial.py").read_text("utf8")
    launcher = launcher.replace('STAMP = ""', f'STAMP = "{stamp}"')
    launcher = launcher.replace('PIN = ""', f'PIN = "{sha256(data).hexdigest()}"')
    write(package / "run.py", launcher.encode())
    require(sys.executable.isascii() and not any(c in sys.executable for c in '%"!\r\n'),
            "use a trusted local Python path with simple ASCII characters")
    require(source.snapshot(candidate) == raw, "candidate changed during build")
    subprocess.run([sys.executable, "-I", "-B", "-X", "utf8", str(package / "run.py"), "check"],
                   cwd=package, check=True, timeout=600)
    trial.check_payload(runtime, receipt["files"])
    require(not os.path.lexists(package / "player"), "unexpected player profile")
    for action in ("play", "check"):
        # No batch arguments are interpolated or forwarded.
        script = ('@echo off\r\nsetlocal DisableDelayedExpansion\r\n'
                  f'"{sys.executable}" -I -B -X utf8 "%~dp0run.py" {action}\r\n'
                  'if errorlevel 1 (echo AQ stopped. & pause & exit /b 1)\r\n')
        write(package / (action.title() + ".cmd"), script.encode("ascii"))
    write(package / "check-passed.sha256", sha256(data).hexdigest().encode("ascii"))
    print("AQ WINDOWS CHECK PASSED:", package, "media", total, "runtime", len(receipt["files"]))
    return package


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--count", type=int, required=True)
    parser.add_argument("--sha256", type=str.lower, required=True)
    args = parser.parse_args()
    sys.path.insert(0, str(ROOT / "tests"))
    import verify_candidate_source
    build(verify_candidate_source, args.count, args.sha256)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit("AQ BUILD STOP: " + str(error))
