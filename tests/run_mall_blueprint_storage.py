"""Windows two-version save proof for the permanent Mall blueprint. No live profiles."""
import argparse
from copy import deepcopy
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import tempfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PARENT = "4f90944b0e72b571bd9db7f94cf0fc3f4fc57797"
TREE = "c4e9b68a298b6265a527d18efedbcbe123e71072"
ENGINE = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
PROBE = "tests/mall_blueprint_storage_probe.gd"
PRIMARY, BACKUP = "save_v1.json", "save_v1.bak.json"
PAIR = (PRIMARY, BACKUP)
CLOCK, SEED = 1700000002, 38157
COUNTS = {"emit-v40": 8, "v40-read": 6, "v41-migrate": 6,
          "v41-buy": 8, "v41-read": 8, "v40-deny": 6}
ALERT = re.compile(r"(?im)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|\[FAIL\]|"
                   r"resources still in use at exit|ObjectDB instances leaked|Leaked instance:")


def need(ok, label):
    if not ok:
        raise RuntimeError(str(label))


def digest(raw):
    return sha256(raw).hexdigest()


def pair_digests(pair):
    return {name: digest(raw) for name, raw in pair.items()}


def safe_source(name):
    posix = PurePosixPath(name)
    need(not posix.is_absolute() and ".." not in posix.parts and ":" not in name
         and "\\" not in name and posix.as_posix() == name, ("unsafe relative path", name))
    source = ROOT.joinpath(*posix.parts)
    resolved = source.resolve(strict=True)
    need(source == resolved and resolved.is_relative_to(ROOT) and source.is_file(), name)
    return source


def overlays(names):
    data = {}
    for name in names:
        path = PurePosixPath(name)
        need(len(path.parts) >= 2 and path.parts[0] in {"core", "data", "systems"}
             and name.endswith((".gd", ".gd.uid")) and name not in data
             and name not in {"systems/progress/save_manager.gd", "systems/progress/save_codec.gd"},
             ("unapproved or duplicate runtime overlay", name))
        data[name] = safe_source(name).read_bytes()
    return data


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, check=True,
                          timeout=60, creationflags=subprocess.CREATE_NO_WINDOW).stdout


def archive():
    need(git("rev-parse", PARENT + "^{tree}").decode().strip() == TREE, "old writer tree changed")
    return git("archive", "--format=zip", PARENT)


def project(run, version, zipped, extra):
    dest = run / f"source-v{version}"
    dest.mkdir()
    with ZipFile(BytesIO(zipped)) as src:
        for item in src.infolist():
            name = item.filename.rstrip("/")
            path = PurePosixPath(name)
            need(name and not path.is_absolute() and ".." not in path.parts and ":" not in name
                 and "\\" not in name and not stat.S_ISLNK(item.external_attr >> 16),
                 ("unsafe Git archive member", name))
        src.extractall(dest)
    for name, raw in extra.items():
        target = dest.joinpath(*PurePosixPath(name).parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(raw)
    return dest


def run_engine(engine, run, project_root, label, mode=None, incoming=None):
    root = run / label
    root.mkdir()
    env = dict(os.environ, MALL_STORAGE_QA_HOME=str(root), MALL_STORAGE_QA_MODE=mode or "", NO_COLOR="1")
    for name in ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TEMP", "TMP", "TMPDIR",
                 "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"):
        root_name = root / name.lower()
        root_name.mkdir()
        env[name] = str(root_name)
    if incoming is not None:
        need(set(incoming) == set(PAIR), "input does not consist of exactly two save files")
        folder = root / "incoming"
        folder.mkdir()
        for name, raw in incoming.items():
            (folder / name).write_bytes(raw)
    log = root / "engine.log"
    args = [str(engine), "--headless", "--disable-crash-handler", "--path", str(project_root),
            "--log-file", str(log)]
    args += ["--editor", "--import", "--quit"] if mode is None else [
        "--fixed-fps", "60", "--script", "res://" + PROBE]
    proc = subprocess.run(args, cwd=project_root, env=env, capture_output=True,
                          timeout=180, creationflags=subprocess.CREATE_NO_WINDOW)
    (root / "stdout.log").write_bytes(proc.stdout)
    (root / "stderr.log").write_bytes(proc.stderr)
    text = log.read_text(encoding="utf-8")
    all_text = text + "\n" + (proc.stdout + proc.stderr).decode("utf-8", "replace")
    need(proc.returncode == 0 and text.startswith("Godot Engine v4.7.2.stable")
         and not ALERT.search(all_text), (label, proc.returncode, log))
    if mode is not None:
        count = COUNTS[mode]
        need(text.count("[PASS]") == count and text.count("MALL_STORAGE_RESULT") == 1
             and f"MALL_STORAGE_RESULT {mode} pass={count} ok=true" in text,
             (label, "incorrect test end mark", log))
        print(f"{label} {count}/{count}", flush=True)
    return root


def read_pair(folder):
    need({p.name for p in folder.iterdir()} == set(PAIR), ("unexpected save folder", folder))
    return {name: (folder / name).read_bytes() for name in PAIR}


def row_without_disk(row):
    return {key: value for key, value in row.items() if key not in {"saved_at", "last_wall_time"}}


def json_at(base, name):
    return json.loads((base / name).read_bytes())


def old_record(data, tick, clock):
    prod = data["production"]
    need(data["schema_version"] == 40 and data["world_seed"] == SEED and data["level_id"] == 1
         and data["tick"] == tick and data["last_wall_time"] == data["saved_at"] == clock
         and prod["plans"]["plan_1"]["source"] == {"sku": "union_bearing", "tick": 0}
         and prod["job"] == {"id": "plan_1", "rev": 1, "remaining": 90 - tick,
                             "cost": {"metal": 3, "plastic": 1}}
         and prod["selected"] == {"id": "plan_1", "rev": 2} and prod["running"] is True,
         ("unexpected v40 fixture", tick))


def without_mall(data):
    value = deepcopy(data)
    production = value["production"]
    plan = production["plans"].pop("plan_2")
    need(plan["source"] == {"sku": "mall_bearing", "tick": 14}
         and plan["versions"] == [{"amounts": [2, 1, 1], "model": 1, "product": "bearing"}]
         and production["serial"] == 2, "new original/receipt/version is not exact")
    production["serial"] -= 1
    value["industry"]["coins"] += 10
    return value


def summary(path, result):
    path.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--evidence-parent", required=True, type=Path, help="existing local output parent")
    parser.add_argument("--phase", choices=("old", "migration", "all"), default="all")
    parser.add_argument("--overlay", action="append", default=[], help="explicit current runtime change from Git root")
    args = parser.parse_args()
    need(os.name == "nt", "Windows pinned-engine proof only")
    engine = args.godot.resolve(strict=True)
    output = args.evidence_parent.resolve(strict=True)
    need(output.is_dir() and engine.is_file() and digest(engine.read_bytes()) == ENGINE
         and not str(engine).startswith("\\\\") and not str(output).startswith("\\\\")
         and not output.is_relative_to(ROOT), "engine/output path is not the reviewed local layout")
    changed = overlays(args.overlay)
    need(args.phase == "old" or "core/world_state.gd" in changed,
         "a new proof requires the explicit WorldState overlay")
    work = Path(tempfile.mkdtemp(prefix="mall-storage-run-", dir=output))
    print(work, flush=True)
    witness = {name: safe_source(name).read_bytes() for name in (PROBE, PROBE + ".uid")}
    zipped = archive()
    report = {"v40_parent": PARENT, "v40_tree": TREE, "engine_sha256": ENGINE,
              "witness": pair_digests(witness), "runtime_overlay": pair_digests(changed)}
    summary(work / "source-pins.json", report)
    old = project(work, 40, zipped, witness)
    protected_paths = ["core/world_state.gd", "core/simulation.gd", "core/production.gd",
                       "systems/progress/save_manager.gd", "systems/progress/save_codec.gd"]
    projected = {name: (old / name).read_bytes() for name in protected_paths}
    need(all(projected[k] == git("show", f"{PARENT}:{k}") for k in projected), "old runtime not exact")
    run_engine(engine, work, old, "old-import")
    old_writer = run_engine(engine, work, old, "old-writer", "emit-v40")
    original = read_pair(old_writer / "outgoing")
    old_main, old_backup = (json.loads(original[name]) for name in PAIR)
    old_record(old_main, 14, CLOCK)
    old_record(old_backup, 13, CLOCK - 1)
    old_reader = run_engine(engine, work, old, "old-reader", "v40-read", original)
    need(json_at(old_reader, "opened.json") == row_without_disk(old_main), "old reader full projection")
    report["v40_pair"] = pair_digests(original)
    report["old_finished"] = digest((old_reader / "finished.json").read_bytes())
    if args.phase == "old":
        summary(work / "checks.json", report)
        return
    new = project(work, 41, zipped, {**changed, **witness})
    run_engine(engine, work, new, "new-import")
    migrate = run_engine(engine, work, new, "new-migrate", "v41-migrate", original)
    expected = {**old_main, "schema_version": 41}
    migrated = read_pair(migrate / "outgoing")
    need(json_at(migrate, "opened.json") == row_without_disk(expected)
         and json.loads(migrated[PRIMARY]) == expected and migrated[BACKUP] == original[PRIMARY],
         "explicit migration must only lift outer schema while retaining real old backup bytes")
    report["migrated_pair"] = pair_digests(migrated)
    if args.phase == "migration":
        summary(work / "checks.json", report)
        return
    buy = run_engine(engine, work, new, "new-buy", "v41-buy", migrated)
    purchased = read_pair(buy / "outgoing")
    paid = json.loads(purchased[PRIMARY])
    need(without_mall(paid) == expected and purchased[BACKUP] == migrated[PRIMARY],
         "permanent purchase changed unrelated disk state")
    read = run_engine(engine, work, new, "new-reader", "v41-read", purchased)
    new_finished = without_mall(json_at(read, "finished.json"))
    old_finished = json_at(old_reader, "finished.json")
    need(json_at(read, "opened.json") == row_without_disk(paid)
         and new_finished == {**old_finished, "schema_version": 41},
         "reopened plans or resulting AV output diverged")
    report["purchased_pair"] = pair_digests(purchased)
    report["new_finished"] = digest((read / "finished.json").read_bytes())
    for label, mixed in [
        ("old-future-primary", {PRIMARY: purchased[PRIMARY], BACKUP: original[PRIMARY]}),
        ("old-future-backup", {PRIMARY: original[PRIMARY], BACKUP: purchased[PRIMARY]}),
    ]:
        denial = run_engine(engine, work, old, label, "v40-deny", mixed)
        need(read_pair(denial / "incoming") == mixed and read_pair(denial / "outgoing") == mixed,
             (label, "old program modified genuine primary/backup bytes"))
        report[label] = pair_digests(mixed)
    need(all((old / name).read_bytes() == raw for name, raw in projected.items()),
         "old runtime source changed during witness")
    need(all((new / name).read_bytes() == raw for name, raw in changed.items()),
         "new runtime source changed during witness")
    summary(work / "checks.json", report)
    print("MALL STORAGE CROSS-VERSION OK", flush=True)


if __name__ == "__main__":
    main()
