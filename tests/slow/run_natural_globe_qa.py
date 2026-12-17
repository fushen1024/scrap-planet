"""Opt-in, certified-seed Godot command QA. The default full test runner never calls this."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time


SCRIPT = Path(__file__).with_name("natural_globe_qa.gd").resolve()
STAGES = ("initial", "west", "east", "tour", "cold")
CERTIFIED_SEEDS = (2024, 4096, 38157)
PROFILE_KEYS = ("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "XDG_DATA_HOME",
                "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "TEMP", "TMP", "TMPDIR")
PREFIX = "F PORTABLE RESULT "
ERROR = re.compile(r"^\s*(?:SCRIPT ERROR:|ERROR:)|resources still in use at exit", re.M | re.I)


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write_json(path, item):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(item, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    tmp.replace(path)


def private_env(directory):
    directory.mkdir()
    env = dict(os.environ)
    for key in PROFILE_KEYS:
        point = directory / key
        point.mkdir()
        env[key] = str(point)
    return env


def child(command, cwd, env, log, timeout):
    options = {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if os.name == "nt" else {"start_new_session": True}
    with log.open("wb") as out:
        process = subprocess.Popen(command, cwd=cwd, env=env, stdout=out, stderr=subprocess.STDOUT, **options)
        try:
            return process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            if os.name == "nt":
                taskkill = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "taskkill.exe"
                try:
                    subprocess.run([str(taskkill), "/PID", str(process.pid), "/T", "/F"],
                                   stdout=out, stderr=subprocess.STDOUT, timeout=10, check=False)
                except (OSError, subprocess.TimeoutExpired):
                    pass
                if process.poll() is None:
                    process.kill()
            else:
                os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            out.write(b"\nERROR: isolated engine phase timed out\n")
            return 124


def failure(root, manifest, label, log, detail):
    manifest["status"] = "failed"
    manifest["failed_stage"] = label
    manifest["error"] = detail
    write_json(root / "manifest.json", manifest)
    print(f"{label}: {detail}. Logs and checkpoints: {root}", file=sys.stderr)
    if log.is_file():
        print("\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-14:]), file=sys.stderr)
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, help="already imported, isolated project.godot parent")
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"), help="Godot 4.7.2 console executable")
    parser.add_argument("--artifact-parent", type=Path, help="new uniquely named logs/checkpoints folder is made under this path")
    parser.add_argument("--timeout", type=int, default=420, help="seconds per phase including import; default %(default)s")
    parser.add_argument("--overall-timeout", type=int, default=900, help="overall wall-clock seconds; default %(default)s")
    parser.add_argument("--seed", type=int, choices=CERTIFIED_SEEDS, default=2024,
                        help="certified world seed; default %(default)s")
    parser.add_argument("--through", choices=STAGES, default="cold", help="stop after this phase (initial is a smoke run)")
    parser.add_argument("--plan", action="store_true", help="show phases only; no Godot process or files")
    args = parser.parse_args()
    if args.plan:
        print("initial (new/restock via real survey) -> west (23 finds + marine species) -> east (actual crossing) -> "
              "tour (20 centers and one 100% event) -> cold (fresh engine trades again, no event)")
        return 0
    if args.project is None or args.timeout < 10 or args.overall_timeout < 10:
        parser.error("--project is required and timeouts must be at least 10 seconds")
    started = time.monotonic()
    deadline = started + args.overall_timeout
    project = args.project.resolve()
    found = shutil.which(args.godot)
    if not (project / "project.godot").is_file() or found is None:
        parser.error("Godot console executable or project.godot not found")
    if not (project / ".godot" / "global_script_class_cache.cfg").is_file():
        parser.error("use an already imported, isolated project; this script never copies or imports a project")
    engine = Path(found).resolve()
    parent = args.artifact_parent.resolve() if args.artifact_parent else None
    if parent is not None:
        if parent.is_relative_to(project):
            parser.error("place --artifact-parent outside the source project")
        parent.mkdir(parents=True, exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="scrap-planet-natural-", dir=parent)).resolve()
    print(f"Isolated QA artifacts: {root}", flush=True)
    manifest = {"status": "running", "world_seed": args.seed, "source_project": str(project), "engine": str(engine),
                "engine_sha256": sha256(engine), "script_sha256": sha256(SCRIPT), "stages": [],
                "phase_limit_seconds": args.timeout, "overall_limit_seconds": args.overall_timeout}
    write_json(root / "manifest.json", manifest)
    prior = None
    for n, stage in enumerate(STAGES[:STAGES.index(args.through) + 1]):
        folder = root / f"{n:02d}-{stage}"
        folder.mkdir()
        env = private_env(folder / "profile")
        env["F_PROBE_ISOLATED"] = "1"
        checkpoint = folder / "checkpoint.json"
        env["F_PROBE_CHECKPOINT"] = str(checkpoint)
        prior_hash = sha256(prior) if prior else ""
        if prior:
            env["F_PROBE_SOURCE"] = str(prior)
            env["F_PROBE_SOURCE_HASH"] = prior_hash
        log = folder / "engine.log"
        command = [str(engine), "--headless", "--disable-crash-handler", "--path", str(project),
                   "--script", str(SCRIPT), "--", "--" + stage, "--seed", str(args.seed)]
        phase_start = time.monotonic()
        budget = min(args.timeout, deadline - phase_start)
        if budget <= 0:
            return failure(root, manifest, stage, log, "overall deadline expired before phase")
        code = child(command, folder, env, log, budget)
        elapsed = round(time.monotonic() - phase_start, 3)
        manifest["elapsed_seconds"] = round(time.monotonic() - started, 3)
        report = log.read_text(encoding="utf-8", errors="replace")
        rows = [line[len(PREFIX):] for line in report.splitlines() if line.startswith(PREFIX)]
        if code or ERROR.search(report) or len(rows) != 1 or not checkpoint.is_file():
            return failure(root, manifest, stage, log, f"exit={code}; expected one verified checkpoint receipt")
        receipt = json.loads(rows[0])
        expected_endings = int(stage == "tour")
        if (receipt.get("phase") != stage or receipt.get("ok") is not True or receipt.get("failed") != 0
                or receipt.get("ending_events") != expected_endings or receipt.get("world_seed") != args.seed
                or receipt.get("world_size") != [2048, 1024] or receipt.get("sha256") != sha256(checkpoint)
                or (prior and sha256(prior) != prior_hash)):
            return failure(root, manifest, stage, log, "checkpoint, lineage, or event receipt mismatch")
        if stage in ("tour", "cold") and (receipt.get("completed_tick", -1) < 0 or receipt.get("remaining") != 0
                or receipt.get("basis_points") != 10000 or receipt.get("seen") != 20):
            return failure(root, manifest, stage, log, "archive checkpoint is not genuine 100%")
        if stage == "cold" and receipt["completed_tick"] != manifest["stages"][-1]["completed_tick"]:
            return failure(root, manifest, stage, log, "first completion changed on reopening")
        receipt["checkpoint"] = str(checkpoint.relative_to(root))
        receipt["source_sha256"] = prior_hash
        receipt["wall_seconds"] = elapsed
        receipt["isolated_profile"] = {key: str(Path(env[key]).relative_to(root)) for key in PROFILE_KEYS}
        manifest["stages"].append(receipt)
        write_json(root / "manifest.json", manifest)
        print(f"{stage}: {receipt['passed']} checks, tick {receipt['tick']}, "
              f"{receipt['remaining']} remaining, {elapsed:.3f}s wall, sha256 {receipt['sha256']}", flush=True)
        prior = checkpoint
    manifest["status"] = "passed" if args.through == "cold" else "prefix_passed"
    write_json(root / "manifest.json", manifest)
    if args.through == "cold":
        print(f"First exact recovery {manifest['stages'][-2]['completed_tick']}; cold continuation confirmed. {root}")
    else:
        print(f"Prefix through {args.through} only; this run does not certify the full chain. {root}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
