"""Optional BV2 player journey on a freshly imported Windows checkout with the feature."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROBE = "tests/slow_auxiliary_retirement_journey.gd"
ENGINE = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
T0 = 1700000000
SEED = 38157
PAIR = ("save_v1.json", "save_v1.bak.json")
COUNTS = {"prepare": 52, "rebuild": 12}
BEFORE = "aux_retire_before.json"
BUILD = "aux_retire_rebuild.json"
TRACE = "aux_retire_receipt.json"
ORIGINAL_BANK = {"metal": 13, "plastic": 12, "organic": 21}
REBUILT_BANK = {"metal": 7, "plastic": 9, "organic": 20}
ALERT = re.compile(r"(?im)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|Leaked instance:|"
                   r"\[FAIL\]|resources still in use at exit|ObjectDB instances leaked")


def need(ok, detail):
    if not ok:
        raise RuntimeError(str(detail))


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def native(path):
    return json.loads(path.read_bytes())


def inspect(row, stock):
    materials = {x["id"]: x["quantity"] for x in row["materials"]}
    need(type(row["schema_version"]) is int and row["schema_version"] == 41 and row["world_seed"] == SEED
         and row["level_id"] == 1 and row["saved_at"] == row["last_wall_time"] == T0
         and row["industry"]["coins"] == 0 and not row["industry"]["products"] and not row["cargo"]
         and row["freight"] == [] and materials == stock, "native save identity/stock")
    return row


def site(row, tick, kit):
    only = row["auxiliaries"]["sites"]
    need(set(only) == {"1"}, "more than one auxiliary station")
    row = only["1"]
    need(row == dict(x=12, y=31, built_tick=tick, kit=kit, input={}, output={}, job={}, blocked=False),
         ("native station anchor, build or freight", row))


def run_stage(engine, work, mode, previous=None):
    base = work / mode
    base.mkdir()
    env = dict(os.environ, AUX_RETIRE_QA_HOME=str(base), NO_COLOR="1")
    for name in ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TEMP", "TMP", "TMPDIR",
                 "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"):
        env[name] = str(base / name)
        (base / name).mkdir()
    args = [mode]
    if previous is not None:
        outgoing, tick = previous
        (base / "incoming").mkdir()
        for name in PAIR:
            incoming = base / "incoming" / name
            shutil.copyfile(outgoing / name, incoming)
            need(sha(outgoing / name) == sha(incoming), (name, "copy changed bytes"))
            args.append(sha(incoming))
        args.append(str(tick))
    log = base / "engine.log"
    cmd = [str(engine), "--headless", "--disable-crash-handler", "--fixed-fps", "60",
           "--path", str(ROOT), "--resolution", "960x576", "--log-file", str(log),
           "--script", "res://" + PROBE, "--", *args]
    result = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, timeout=120,
                            creationflags=subprocess.CREATE_NO_WINDOW)
    raw = result.stdout + b"\n" + result.stderr
    (base / "stdio.log").write_bytes(raw)
    text = log.read_text(encoding="utf-8")
    count = COUNTS[mode]
    need(result.returncode == 0 and not ALERT.search(text + "\n" + raw.decode("utf-8", "replace"))
         and text.startswith("Godot Engine v4.7.2.stable") and text.count("[PASS]") == count
         and text.count("BV2_RESULT") == 1 and f"BV2_RESULT {mode} pass={count} fail=0 ok=true" in text, log)
    slug, = re.findall(r"^BV2_PROFILE ([0-9]+-[0-9]+)$", text, re.MULTILINE)
    home, = (base / "APPDATA").rglob("tests/" + slug)
    need(home.resolve().is_relative_to(base) and home.is_dir(), "unexpected test profile")
    files = {name: sha(home / name) for name in (*PAIR, BEFORE if mode == "prepare" else BUILD, TRACE)}
    return home, native(home / TRACE), dict(files=files, checks=count, log=sha(log))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path, help="Godot 4.7.2 Windows x64 executable")
    engine = parser.parse_args().godot.resolve(strict=True)
    need(os.name == "nt" and engine.suffix.lower() == ".exe" and sha(engine) == ENGINE, "engine mismatch")
    need((ROOT / ".godot/global_script_class_cache.cfg").is_file(), "import isolated project first")
    result = Path(tempfile.mkdtemp(prefix="aux-retirement-qa-")).resolve()
    print("BV2 evidence:", result, flush=True)
    input_paths = [ROOT / p for p in [PROBE, PROBE + ".uid", "tests/test_auxiliary_journey.gd",
                                     "tests/test_sorting_journey.gd", "tests/test_industry_journey.gd",
                                     "core/auxiliary_recycling.gd", "core/simulation.gd",
                                     "scenes/game/auxiliary_panel.gd", "scenes/game/workshop.gd",
                                     "scenes/game/game.gd"]]
    input_paths += [Path(__file__), engine]
    inputs = {p.name: sha(p) for p in input_paths}
    path, prep, first = run_stage(engine, result, "prepare")
    before = inspect(native(path / BEFORE), ORIGINAL_BANK)
    retired = inspect(native(path / PAIR[0]), ORIGINAL_BANK)
    site(before, prep["original_tick"], prep["kit"])
    expect = dict(before)
    del expect["auxiliaries"]
    need(retired == expect and retired["tick"] == prep["retired_tick"]
         and prep["before"][0] == first["files"][PAIR[1]] == first["files"][BEFORE]
         and prep["retired_sha"] == first["files"][PAIR[0]], "retirement changes beyond target / write boundary")
    print("BV2 prepare", first["checks"], "PASS retired at", prep["retired_tick"], flush=True)
    new_path, trace, second = run_stage(engine, result, "rebuild", (path, prep["retired_tick"]))
    built = inspect(native(new_path / BUILD), REBUILT_BANK)
    continued = inspect(native(new_path / PAIR[0]), REBUILT_BANK)
    for row in (built, continued, inspect(native(new_path / PAIR[1]), REBUILT_BANK)):
        site(row, trace["new_tick"], trace["new_kit"])
    x, y = continued["robot"]["x"], continued["robot"]["y"]
    need(trace["retired_tick"] == prep["retired_tick"] < trace["new_tick"] == built["tick"]
         <= trace["final_tick"] == continued["tick"]
         and (x - 12.5) ** 2 + (y - 32.5) ** 2 <= 1.55 ** 2, "real port return")
    need(first["files"] == {name: sha(path / name) for name in first["files"]}, "source evidence changed")
    need(inputs == {p.name: sha(p) for p in input_paths}, "runtime/fixture bytes changed during verification")
    data = dict(inputs=inputs, stages={"prepare": first, "rebuild": second}, retired=prep,
                rebuilt=trace, origin=ORIGINAL_BANK, after=REBUILT_BANK)
    (result / "evidence.json").write_text(json.dumps(data, indent=2), encoding="utf-8")
    print("BV2 rebuild", second["checks"], "PASS new", trace["new_kit"], "at", trace["new_tick"], flush=True)
    print("BV2 PASS", sum(COUNTS.values()), "two isolated Windows processes")


if __name__ == "__main__":
    main()
