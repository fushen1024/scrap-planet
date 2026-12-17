"""Optional 04.1 / 10.1 Windows regression. Run in a freshly imported isolated checkout."""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from collections import deque
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROBE = "tests/slow_cold_planet_journey.gd"
ENGINE = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
PAIR = ("save_v1.json", "save_v1.bak.json")
CHECKS = {"measure": 13, "play": 25, "cold": 5}
SEEDS = (1, 7, 17, 42, 99, 137, 233, 997, 2025, 4096, 65535, 104729)
INDUSTRIAL = [3, 13, 14, 15, 16]
CLOCK = 1700000000
ALERT = re.compile(r"(?im)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|Leaked instance:|"
                   r"\[FAIL\]|resources still in use at exit|ObjectDB instances leaked")


def need(ok, message):
    if not ok:
        raise RuntimeError(str(message))


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def farthest(layout):
    """Independent four-neighbour distances from the ordinary station, ignoring steering."""
    start = tuple(layout["dock"])
    blocked = {tuple(p) for p in layout["blocked"]}
    waste = layout["waste"]
    need(start not in blocked and len(waste) == 78, "invalid fourth region")
    queue = deque([start])
    cost = {start: 0}
    while queue:
        x, y = queue.popleft()
        for p in ((x - 1, y), (x, y + 1), (x + 1, y), (x, y - 1)):
            if p not in cost and p not in blocked and 0 <= p[0] < 64 and 0 <= p[1] < 64:
                cost[p] = 1 + cost[x, y]
                queue.append(p)
    hops = {}
    for key, (item, x, y, length) in waste.items():
        hops[key] = cost.get((int(x), int(y)))
        need(item and hops[key] is not None and hops[key] == length, (key, hops[key], length))
    far = max(hops.values())
    return far, {k: waste[k] for k in sorted(waste) if hops[k] == far}


def witness(samples):
    need(set(samples) == set(map(str, SEEDS)), "unexpected seed selection")
    rows = {k: farthest(v) for k, v in samples.items()}
    far = max(row[0] for row in rows.values())
    winners = [key for key, row in rows.items() if row[0] == far]
    need(winners == ["42"] and far == 88, ("AR independent criterion", rows))
    return rows


def check_play(samples, traces, ride):
    layout = ride["live"]
    ref = samples["42"]
    need(layout["dock"] == ref["dock"] and layout["waste"] == ref["waste"]
         # TestMap.setup collapses duplicate keys. Keep the raw observation, compare legal cells.
         and {tuple(p) for p in layout["blocked"]} == {tuple(p) for p in ref["blocked"]}
         and farthest(layout) == traces["42"], "live fourth map differs from reference")
    land = ride["land"]
    need([r[0] for r in land] == list(range(1, 21)) and sum(r[3] for r in land) == 1312,
         "incomplete 20-region drive")
    t = 0
    for _, begin, end, qty, loads, gates in land:
        need(t == begin < end and qty > 0 and loads > 0 and gates == 1, "gate, time or unload discontinuity")
        t = end
    route = [1, *range(2, 21), *range(1, 21), *INDUSTRIAL]
    need([r[:2] for r in ride["visits"]] == [list(pair) for pair in zip(route, route[1:])],
         "unexpected menu route")
    hits = ride["collected"]
    need(hits.keys() == ref["waste"].keys(), "missing waste IDs")
    for key, hit in hits.items():
        need(hit[:3] == ref["waste"][key][:3] and land[3][1] < hit[3] <= land[3][2], ("pickup", key, hit))
    found = {key: hits[key] for key in traces["42"][1]}
    print("42 / 04 / 88 pickup [item,x,y,tick]:", found, flush=True)
    prices = {"metal": 3, "plastic": 2, "organic": 2}
    need(set(ride["raw"]) == set(prices) and all(n > 0 for n in ride["raw"].values()), "net stock")
    gross = sum(prices[k] * n for k, n in ride["raw"].items())
    bill = 5 * (9 + 2 * 8)
    plots = ride["plots"]
    zones = {f"region_{i}" for i in range(1, 21) if i not in INDUSTRIAL} | {"west_water"}
    need(ride["filters"] == bill and set(plots) == zones, "coverage or filter cost")
    for name, row in plots.items():
        paid = sum(n * unit for n, unit in row["prices"].values())
        need(paid == row["debit"] > 0, ("habitat", name))
        if row["fallback"]:
            print("Habitat fallback:", name, row, flush=True)
        bill += paid
    need(gross == ride["income"] and gross - bill == ride["balance"] > 0, "insolvent or ledger mismatch")
    print("Income, outlay, reserve:", gross, bill, ride["balance"], flush=True)
    return found


def inspect(row, ride, level):
    need(type(row["schema_version"]) is int and row["schema_version"] == 41 and row["world_seed"] == row["water"]["seed"] == 42
         and row["saved_at"] == row["last_wall_time"] == CLOCK and row["level_id"] == level
         and row["unlocked_level"] == 20 and not row["cargo"] and not row["devices"]
         and row["industry"]["coins"] == ride["balance"] > 0, "disk identity, time or balance")
    water = row["water"]
    need(water["equipment"] == 2 and len(set(water["taken"])) == len(water["taken"]) == 23
         and not any(water[k] for k in ("input", "output", "job")), "west water")
    regions = {**row["regions"], str(level): row}
    need(len(row["regions"]) == 19 and len(regions) == 20, "regions")
    for i, _, _, qty, _, _ in ride["land"]:
        zone = regions[str(i)]
        station, = zone["facilities"]
        need(zone["level_id"] == i and zone["world_seed"] == 42 and zone["initial_waste_count"] == qty
             and not zone["waste"] and not any(station[k] for k in ("stacks", "output", "job")), ("depleted", i))
    need(set(row["remediation"]["sites"]) == set(map(str, INDUSTRIAL)) and not row["ecology"]["stock"]
         and len(row["ecology"]["plots"]) == 16, "plant and filter receipts")
    need(all(item["quantity"] >= 0 for item in row["materials"]), "negative material")
    return row["ecology"]["plots"]["20"]["populations"]["meadow_butterfly"]


def verify_disk(near, final, replay, ride, report):
    need(inspect(near, ride, 16) == 3 and near["tick"] == ride["before"]
         and near["planet"]["completed_tick"] == -1 and not near["planet"]["archive"], "premature finish")
    first = ride["before"] + 1
    need(report["first"] == first and report["visits"] == [[16, 1, first]], "unexpected replay")
    for row, tick in [(replay, first), (final, first + 30)]:
        need(inspect(row, ride, 1) == 4 and row["tick"] == tick and row["planet"]["completed_tick"] == first,
             "cold checkpoint")
        archive = row["planet"]["archive"]
        need(archive["tick"] == first and archive["total"] == 1335 and len(archive["regions"]) == 21
             and all(region["industrial_load"] == 0 for region in archive["regions"].values())
             and all(archive["regions"][k]["profile"] == v["profile"] for k, v in ride["plots"].items()),
             "restoration archive")
    need(final["planet"] == replay["planet"] and final["ecology"]["plots"]["1"]["populations"]["fiber_grass"] == 6
         and {r["id"]: r["quantity"] for r in final["materials"] if r["quantity"]} == {"bio_resin": 3},
         "playable endgame")


def run_stage(engine, work, stage, previous=None):
    base = work / stage
    base.mkdir()
    env = dict(os.environ, COLD_PLANET_HOME=str(base), NO_COLOR="1")
    for name in ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TEMP", "TMP", "TMPDIR",
                 "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"):
        (base / name).mkdir()
        env[name] = str(base / name)
    args = ["--" + stage]
    if previous is not None:
        (base / "incoming").mkdir()
        for name in PAIR:
            incoming = base / "incoming" / name
            shutil.copyfile(previous / name, incoming)
            need(sha(previous / name) == sha(incoming), "SHA mismatch")
            args.append(sha(incoming))
    log = base / "engine.log"
    cmd = [str(engine), "--headless", "--disable-crash-handler", "--fixed-fps", "60",
           "--path", str(ROOT), "--resolution", "960x576", "--log-file", str(log),
           "--script", "res://" + PROBE, "--", *args]
    result = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, timeout=300,
                            creationflags=subprocess.CREATE_NO_WINDOW)
    raw = result.stdout + b"\n" + result.stderr
    (base / "stdio.log").write_bytes(raw)
    text = log.read_text(encoding="utf-8")
    count = CHECKS[stage]
    need(result.returncode == 0 and not ALERT.search(text + "\n" + raw.decode("utf-8", "replace"))
         and text.startswith("Godot Engine v4.7.2.stable") and text.count("[PASS]") == count
         and text.count("COLD_RESULT") == 1 and f"COLD_RESULT pass={count} fail=0 ok=true" in text, log)
    slug, = re.findall(r"^COLD_PROFILE ([0-9]+-[0-9]+)$", text, re.MULTILINE)
    home, = (base / "APPDATA").rglob("tests/" + slug)
    need(home.resolve().is_relative_to(base) and home.is_dir(), "private folder")
    data = home / "trace.json"
    pins = {name: sha(home / name) for name in PAIR} if stage != "measure" else {}
    report = {"log": sha(log), "trace": sha(data), "pair": pins, "checks": count}
    print(stage, count, "PASS", flush=True)
    return home, json.loads(data.read_bytes()), report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path, help="Godot 4.7.2 Windows x64 executable")
    engine = parser.parse_args().godot.resolve(strict=True)
    need(os.name == "nt" and engine.suffix.lower() == ".exe" and sha(engine) == ENGINE, "engine mismatch")
    need((ROOT / ".godot/global_script_class_cache.cfg").is_file(), "import isolated project first")
    work = Path(tempfile.mkdtemp(prefix="cold-planet-")).resolve()
    print("Evidence:", work, flush=True)
    paths = [Path(__file__), ROOT / PROBE, ROOT / (PROBE + ".uid"), ROOT / "tests/test_regions.gd",
             ROOT / "tests/test_renewable_industry.gd", ROOT / "tests/test_planet_journey.gd",
             ROOT / "core/simulation.gd", ROOT / "scenes/game/game.gd", engine]
    inputs = {p.name: sha(p) for p in paths}
    stages = {}
    _, measured, stages["measure"] = run_stage(engine, work, "measure")
    samples = measured["samples"]
    traces = witness(samples)
    origin, ride, stages["play"] = run_stage(engine, work, "play")
    found = check_play(samples, traces, ride)
    near = json.loads((origin / PAIR[0]).read_bytes())
    final, report, stages["cold"] = run_stage(engine, work, "cold", origin)
    main_file, prior_file = (json.loads((final / name).read_bytes()) for name in PAIR)
    verify_disk(near, main_file, prior_file, ride, report)
    need(stages["play"]["pair"] == {k: sha(origin / k) for k in PAIR}, "source changed")
    need(inputs == {p.name: sha(p) for p in paths}, "runner, engine or script changed")
    evidence = dict(inputs=inputs, stages=stages, witnesses=traces, collected=found, income=ride["income"],
                    balance=ride["balance"], plots=ride["plots"], before=ride["before"], **report)
    (work / "evidence.json").write_text(json.dumps(evidence, indent=2, sort_keys=True), encoding="utf-8")
    print("COLD PLANET PASS", sum(CHECKS.values()), "first", report["first"], flush=True)


if __name__ == "__main__":
    main()
