"""BU / 03.3, optional Windows headless run. Use a previously imported project."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROBE = "tests/slow_program_depot.gd"
STEPS = {"prepare": 19, "cold": 11, "verify": 3}
PAIR = ("save_v1.json", "save_v1.bak.json")
RAW = {"prepare": "bu_paid.json", "cold": "bu_offline.json"}
# For each raw snapshot: tick, active area, metal in stock, coins, package size, steps remaining.
SETTLED = (26636, 4, 99, 59, 0, 0)
EXPECTED = {
    "prepare": {PAIR[0]: (26287, 3, 98, 56, 2, 0), PAIR[1]: (26286, 3, 98, 56, 2, 1),
                RAW["prepare"]: (25982, 4, 98, 56, 0, 0)},
    "cold": {PAIR[0]: SETTLED, PAIR[1]: SETTLED, RAW["cold"]: (26347, 3, 98, 56, 2, 0)},
    "verify": {PAIR[0]: SETTLED, PAIR[1]: SETTLED},
}
ALERT = re.compile(r"(?im)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|Leaked instance:|"
                   r"\[FAIL\]|resources still in use at exit|ObjectDB instances leaked")


def need(ok, message):
    if not ok:
        raise RuntimeError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def single(pattern, log):
    matches = re.findall(pattern, log, re.MULTILINE)
    need(len(matches) == 1, f"expected exactly one {pattern}")
    return matches[0]


def inspect(path, stage):
    """Read the native file independently of SaveManager; never reserialize or load it as a game."""
    row = json.loads(path.read_bytes())
    tick, level, metal, coins, cargo, remaining = EXPECTED[stage][path.name]
    clock = 1700000000 if stage == "prepare" else 1700000002
    need(type(row["schema_version"]) is int and row["schema_version"] == 41 and row["world_seed"] == 38157
         and row["saved_at"] == row["last_wall_time"] == clock
         and row["level_id"] == level and row["tick"] == tick, path)
    area = row if level == 4 else row["regions"]["4"]
    need(area["seed"] == 1803844358 and area["initial_waste_count"] == 78, path)
    station, = area["facilities"]
    depot, = area["depots"]
    paid = path.name == RAW["prepare"]
    stock = [(s["id"], s["quantity"]) for s in row["materials"]]
    need(sorted(stock) == [("metal", metal), ("organic", 107), ("plastic", 72)]
         and row["industry"]["coins"] == coins and row["cargo"] == [] and not row["freight"], path)
    need(depot == {"x": 8, "y": 48, "connected": True, "remaining": remaining,
                   "packet": {"metal": cargo} if cargo else {}} and not station["job"]
         and not station["output"] and not station["stacks"], path)
    need(len(area["waste"]) == (76 if paid else 75)
         and any(w["id"] == "w062" for w in area["waste"]) == paid, path)
    return dict(sha256=digest(path), tick=row["tick"], metal=metal, coins=coins, depot=depot)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True, help="Godot 4.7.2 Win64 executable")
    engine = parser.parse_args().godot.resolve(strict=True)
    need(os.name == "nt" and engine.suffix.lower() == ".exe", "use a Windows engine")
    need((ROOT / ".godot/global_script_class_cache.cfg").is_file(), "run --headless --import first")
    run = Path(tempfile.mkdtemp(prefix="bu-depot-")).resolve()
    print("BU evidence:", run, flush=True)
    env = dict(os.environ, BU_DEPOT_ROOT=str(run), NO_COLOR="1")
    for key in ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TMP", "TEMP", "TMPDIR",
                "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
        (run / key).mkdir()
        env[key] = str(run / key)
    reports = {}
    files = {}
    profiles = set()
    # Preserve only the executable and inputs needed to identify this run, not absolute local paths.
    inputs = {"engine": engine, "runner": Path(__file__), "probe": ROOT / PROBE,
              "uid": ROOT / (PROBE + ".uid"), "driver": ROOT / "tests/test_regions.gd"}
    source = {name: digest(p) for name, p in inputs.items()}
    args = ["--prepare"]
    for stage, count in STEPS.items():
        log = run / (stage + ".log")
        cmd = [str(engine), "--headless", "--path", str(ROOT), "--fixed-fps", "60",
               "--resolution", "960x576", "--log-file", str(log), "--script", "res://" + PROBE, "--"]
        result = subprocess.run(cmd + args, cwd=ROOT, env=env, capture_output=True, timeout=120,
                                creationflags=subprocess.CREATE_NO_WINDOW)
        raw = result.stdout + b"\n" + result.stderr
        (run / (stage + ".stdio")).write_bytes(raw)
        text = log.read_text(encoding="utf-8")
        need(result.returncode == 0 and not ALERT.search(text + "\n" + raw.decode("utf-8", "replace"))
             and text.startswith("Godot Engine v4.7.2.stable")
             and text.count("[PASS]") == count and f"BU total={count} failed=0 ok=true" in text, log)
        slug = single(r"^BU_PROFILE ([0-9]+-[0-9]+)$", text)
        home, = (run / "APPDATA").rglob("tests/" + slug)
        pid = slug.split("-")[0]
        need(home.resolve().is_relative_to(run) and pid not in profiles, home)
        profiles.add(pid)
        pins = [digest(home / n) for n in PAIR]
        if stage == "verify":
            need("BU_NEXT " not in text and pins == args[2:], log)
        else:
            flag, current, *hashes = single(
                r"^BU_NEXT (--cold|--verify) ([0-9]+-[0-9]+) ([a-f0-9]{64}) ([a-f0-9]{64})$", text)
            need(flag == ("--cold" if stage == "prepare" else "--verify")
                 and current == slug and pins == hashes, log)
            args = [flag, slug, *hashes]
            receipt, pin = single(r"^BU_RAW (bu_[a-z]+\.json) ([a-f0-9]{64})$", text)
            need(receipt == RAW[stage] and digest(home / receipt) == pin, log)
        ledger = {}
        for name in EXPECTED[stage]:
            ledger[name] = inspect(home / name, stage)
            files[home / name] = ledger[name]["sha256"]
        reports[stage] = dict(profile=slug, checks=count, ledger=ledger, log_sha256=digest(log))
        print(stage, count, "PASS", [r["tick"] for r in ledger.values()], flush=True)
    need(all(digest(p) == h for p, h in files.items()), "earlier process files changed")
    need(all(digest(inputs[name]) == h for name, h in source.items()), "driver or engine changed")
    data = dict(source=source, reports=reports, passed=sum(STEPS.values()))
    (run / "evidence.json").write_text(json.dumps(data, indent=2), encoding="utf-8")
    print(f"BU PASS {data['passed']}/{data['passed']}, three isolated Windows processes")


if __name__ == "__main__":
    main()
