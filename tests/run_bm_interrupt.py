"""BM 07.2, optional Win64 fault-injection ONLY on this harness's own waiting test children.
No pid input or lookup. Never runs a game session from the checkout or a player's profile.
Requires a deliberate mode argument. Default operating rule: any ambiguity means no interruption.
"""

import hashlib
import importlib.util
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

DRY = "--verify-checkpoints-only"
ARM = "--interrupt-own-waiting-test-child"
if (
    __name__ != "__main__"
    or os.name != "nt"
    or len(sys.argv) != 2
    or sys.argv[1] not in (DRY, ARM)
    or not sys.flags.isolated
    or not sys.dont_write_bytecode
    or sys.flags.optimize
):
    raise SystemExit(
        "Only: python -I -B -X utf8 -u tests/run_bm_interrupt.py " + DRY + " (or " + ARM + ")"
    )

ROOT = Path(__file__).absolute().parents[1]
POLICY = ROOT / "tests/verify_candidate_source.py"
ENGINE_SHA = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
INPUT_SHA = "5d8acfdcfe9f08d88d0144b5deffeb12ad432e446af9de3959c15381bfb9d3f7"
MANAGER = "systems/progress/save_manager.gd"
BF_SHA = "84eb7b693bfe93fd56d38381d107eb2e3865df2faeeeded4e6ad6f0cffdb41d9"
PROBE = "tests/bm_interrupt_probe.gd"
EXTRA = {
    PROBE: "ffb5af6afc6c1f4e4a8dec9890d2cf2883670f199fd52ed0dbd944f61f5bbaa0",
    PROBE + ".uid": "06843217d2022e39fcc08ac0d7eec7200a3b098cf236cb2a6605245de82bb84c",
}
CENSUS_SHA = "18861ff431fc9df0b115e8a502a5c83b879b502ba6d59bffbaa7771f1e7d09cf"
S, B, T, A = "save_v1.json", "save_v1.bak.json", "save_v1.tmp.json", "previous.json"
PINS = {
    "archive": "3f418924e29cf8c96783c561a7efdf9391e3fa324ffeeb44ecb85f96dffa7cb0",
    "P": "3a0b302abbe77df23307762e913162a637bf1d46ab754c7fdb8786bd17b6a33c",
    "O": "4d39edcdea2cd032acdbeb4075177e804fe8f4f43846d0b6d694e6dcfbd2fa8a",
    "N": "4b94297dc5f1c5c4c37ef86652f0f269607559b62755659812614fb6c25e2d49",
    "next": "7837d0996d2b30c8710113f044da8d19080046612ba50ebdf4cd51687182ecc8",
}
ALERT = re.compile(
    r"(?mi)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|Leaked instance:|resources still in use at exit"
)
START = 1700000000


def h(b):
    return hashlib.sha256(b).hexdigest()


def encoded(o):
    return json.dumps(o, separators=(",", ":"), sort_keys=True).encode("ascii")


def hashes(m):
    return {k: h(b) for k, b in m.items()}


def need(ok, msg):
    if not ok:
        raise RuntimeError(msg)


need(h(POLICY.read_bytes()) == CENSUS_SHA, "wrong runtime census")
spec = importlib.util.spec_from_file_location("bm_census", POLICY)
inputs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inputs)
manifest = inputs.snapshot(ROOT)
pins = inputs.parse_manifest(manifest)
need(len(pins) == 1545 and h(manifest) == INPUT_SHA and pins[MANAGER] == BF_SHA, "unreviewed build")
source_exe = ROOT / "dist/bm-engine/Godot.exe"
need(inputs.read_input(source_exe) == ENGINE_SHA, "unreviewed engine")
for name, digest in EXTRA.items():
    need(inputs.read_input(ROOT / name) == digest, "unreviewed probe")
pins.update(EXTRA)
del pins["export_presets.cfg"]


def insert_stops(source):
    # A duplicate only. No substituted result, bypassed write or change of file roles.
    need(h(source) == BF_SHA, "manager changed")
    text = source.decode("utf-8")
    for phase, line, after in [
        ("verified", "\tvar main_path := _file(slot, SAVE)", False),
        ("moved", "\tif dir.rename(TEMP, SAVE) != OK:", False),
        ("installed", "\t_writes[slot] = int(_writes.get(slot, 0)) + 1", True),
    ]:
        needle = "\n" + line + "\n"
        need(text.count(needle) == 1, "non-unique stop")
        hook = (
            '\tif Engine.has_meta(&"bm_watch"):\n\t\tEngine.get_meta(&"bm_watch").call("' + phase + '")'
        )
        block = line + "\n" + hook if after else hook + "\n" + line
        text = text.replace(needle, "\n" + block + "\n")
    need(
        "Engine.has_meta" not in source.decode("utf-8")
        and text.count('Engine.has_meta(&"bm_watch")') == 3,
        "unexpected hook",
    )
    return text.encode("utf-8")


work = inputs.local_path(Path(tempfile.mkdtemp(prefix="bm-proof-", dir=ROOT / "dist")))
clean = work / "clean"
stage = work / "stage"
engine = work / "bin/Godot.exe"
print("BM", sys.argv[1], work, flush=True)


def fresh(path, b):
    need(path.is_relative_to(work) and ".." not in path.parts, "bad output")
    path.parent.mkdir(parents=True, exist_ok=True)
    inputs.local_path(path.parent)
    with path.open("xb") as stream:
        stream.write(b)


fresh(engine, source_exe.read_bytes())
need(inputs.read_input(engine) == ENGINE_SHA, "copied engine mismatch")
for name, ref in pins.items():
    data = inputs.local_path(ROOT / name).read_bytes()
    need(h(data) == ref, "source digest changed")
    fresh(clean / name, data)
    fresh(stage / name, insert_stops(data) if name == MANAGER else data)
observed = inputs.read_input(stage / MANAGER)
need(observed == h(insert_stops((clean / MANAGER).read_bytes())), "stage not reproduced")
fresh(work / "source-manifest.txt", manifest)
fresh(work / "stage-manager.txt", (stage / MANAGER).read_bytes())


def verify(project):
    expected = pins if project == clean else {**pins, MANAGER: observed}
    for k, v in expected.items():
        need(inputs.read_input(project / k) == v, "runtime changed: " + k)


def profile():
    nonce = secrets.token_hex(32)
    path = work / ("bm-" + nonce)
    path.mkdir()
    inputs.local_path(path)
    need(path.resolve() == path and not list(path.iterdir()), "not fresh and local")
    return path, nonce


def app(path):
    return path / "Godot" / "app_userdata" / "废物星球"


def read(file):
    need(file.is_relative_to(work), "outside scratch")
    return inputs.read_input(file, manifest=True)


def files(folder):
    # Exact allow-list: do not proceed around unknown files, links, directories or hardlinks.
    inputs.local_path(folder)
    need(folder.resolve() == folder and folder.is_relative_to(work), "folder alias")
    out = {}
    for file in folder.iterdir():
        need(file.name in (S, B, T, A), "unexpected save file")
        out[file.name] = read(file)
    return out


progress = []


def config(project, path, nonce, mode, phase, before=None, wanted=None, leaf=""):
    need(
        path == work / ("bm-" + nonce)
        and re.fullmatch("[a-f0-9]{64}", nonce)
        and inputs.local_path(path).resolve() == path,
        "profile",
    )
    need(
        inputs.read_input(engine) == ENGINE_SHA
        and {item.name for item in engine.parent.iterdir()} == {"Godot.exe"},
        "engine provenance",
    )
    need(
        project == (stage if mode == "arm" else project if mode == "import" else clean)
        and project in (stage, clean),
        "wrong project",
    )
    for name, digest in {MANAGER: (observed if project == stage else BF_SHA), **EXTRA}.items():
        need(inputs.read_input(project / name) == digest, "altered engine input")
    env = {
        k: v
        for k, v in os.environ.items()
        if k.upper()
        in {"SYSTEMROOT", "WINDIR", "COMSPEC", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE"}
    }
    env.update(
        PATH=os.environ["SystemRoot"] + "\\System32",
        NO_COLOR="1",
        BM_NONCE=nonce,
        BM_MODE=mode,
        BM_PHASE=phase,
        BM_BEFORE=encoded(hashes(before or {})).decode("ascii"),
        BM_EXPECTED=encoded(hashes(wanted or {})).decode("ascii"),
        BM_PREVIOUS_LEAF=leaf,
    )
    for key in (
        "APPDATA",
        "LOCALAPPDATA",
        "USERPROFILE",
        "HOME",
        "TMP",
        "TEMP",
        "TMPDIR",
        "XDG_DATA_HOME",
        "XDG_CONFIG_HOME",
        "XDG_CACHE_HOME",
        "ANDROID_HOME",
        "ANDROID_SDK_ROOT",
    ):
        env[key] = str(path)
    flags = (
        ["--recovery-mode", "--import"]
        if mode == "import"
        else ["--fixed-fps", "60", "--quit-after", "2", "--script", "res://" + PROBE]
    )
    cmd = [
        str(engine),
        "--headless",
        "--disable-crash-handler",
        "--log-file",
        str(path / (mode + "-engine.log")),
        "--path",
        str(project),
        *flags,
    ]
    return cmd, env


def logs(path, mode):
    rows = []
    for name in ("console", "engine"):
        text = read(path / f"{mode}-{name}.log").decode("utf-8")
        need(not ALERT.search(text), "engine issue: " + str(path))
        rows.append(text)
    return rows


def normal(project, path, nonce, mode, phase, wanted=None, leaf=""):
    cmd, env = config(project, path, nonce, mode, phase, wanted=wanted, leaf=leaf)
    with (path / (mode + "-console.log")).open("xb") as out:
        child = subprocess.Popen(cmd, cwd=path, env=env, stdout=out, stderr=subprocess.STDOUT)
        code = child.wait()
    need(code == 0, "ordinary child failed")
    for text in logs(path, mode):
        if mode != "import":
            need(text.splitlines().count("BM OK " + mode + " " + phase) == 1, "missing success")
    progress.append(
        {
            "profile": path.name,
            "mode": mode,
            "phase": phase,
            "exit": code,
            "log": h(read(path / (mode + "-engine.log"))),
        }
    )
    print("BM", mode, phase, "exit", code, flush=True)


def validate_control(d):
    before = files(d / "before")
    settled = files(d / "settled")
    later = files(d / "later")
    need(files(d / "opened") == before and files(d / "same") == settled, "control reread")
    need(hashes(before) == {S: PINS["O"], B: PINS["P"], A: PINS["archive"]}, "wrong P/O/archive")
    need(hashes(settled) == {S: PINS["N"], B: PINS["O"], A: PINS["archive"]}, "wrong N")
    need(hashes(later) == {S: PINS["next"], B: PINS["N"], A: PINS["archive"]}, "wrong next")
    for raw, seed, tick, wall in [
        (before[A], 38157, 13, START),
        (before[B], 2024, 122, START),
        (before[S], 2024, 123, START),
        (settled[S], 2024, 213, START + 3),
        (later[S], 2024, 243, START + 4),
    ]:
        data = json.loads(raw)
        need(
            data["schema_version"] == 40
            and data["world_seed"] == seed
            and data["tick"] == tick
            and data["last_wall_time"] == data["saved_at"] == wall,
            "wrong save metadata",
        )
        need(
            data["industry"]["coins"] == 0
            and not data["industry"]["products"]
            and not data["materials"],
            "unexpected player balances",
        )
        need(all(x["quantity"] > 0 for x in data["cargo"]), "bad cargo")
        facility = data["facilities"][0]
        need(
            all(x["quantity"] > 0 for x in facility["stacks"])
            and all(x > 0 for x in facility["output"].values()),
            "bad station balance",
        )
    p = json.loads(before[B])
    o = json.loads(before[S])
    n = json.loads(settled[S])
    need(p["cargo"] == [{"item_id": "broken_chair", "quantity": 1}] and not o["cargo"], "unearned chair")
    need(
        o["facilities"][0]["stacks"] == p["cargo"] and o["facilities"][0]["job"]["remaining"] == 59,
        "unfunded batch",
    )
    need(
        n["facilities"][0]["output"] == {"metal": 1, "organic": 1} and not n["facilities"][0]["stacks"],
        "wrong completion",
    )
    summary = json.loads(read(d / "results.json"))
    need(
        summary["first"]["processed"] == 1
        and summary["first"]["credited_seconds"] == 3
        and summary["same"] == {}
        and summary["balance"] == 0
        and summary["later"]["processed"] == 0
        and summary["later"]["credited_seconds"] == 1,
        "wrong receipts",
    )
    return before, settled, later, summary


def check_armed(path, nonce, phase, pid, expected):
    # The process object is owned by interrupt(); pid is metadata for this check only.
    root = app(path) / "tests"
    need(
        path == work / ("bm-" + nonce) and inputs.local_path(root).resolve() == root,
        "bad application root",
    )
    actual = list(root.iterdir())
    need(
        len(actual) == 1 and re.fullmatch(str(pid) + r"-[1-9][0-9]*", actual[0].name),
        "unexpected test directory",
    )
    folder = inputs.local_path(actual[0])
    need(
        folder.resolve() == folder and folder.parent == root and folder.is_relative_to(path),
        "outside test profile",
    )
    raw = read(path / "ready.json")
    need(read(path / "sealed") == bytes(nonce + ":" + h(raw), "ascii"), "marker integrity")
    receipt = {
        "domain": "BM-fault-v1",
        "nonce": nonce,
        "phase": phase,
        "pid": pid,
        "tests": folder.as_posix(),
        "project": stage.as_posix(),
        "files": hashes(expected),
        "generation": 1,
        "writes": int(phase == "installed"),
        "status": "running-no-publish",
        "writer": observed,
    }
    need(json.loads(raw) == receipt, "wrong child/phase/provenance")
    need(
        files(folder) == expected
        and files(path / "before") == before
        and files(path / "source") == before,
        "incorrect staged bytes",
    )
    need(
        not any(
            (path / other).exists()
            for other in ("let-exit", "settled", "results.json", "same", "later", "opened")
        ),
        "ambiguous publication",
    )
    return folder, receipt


def interrupt(phase, expected):
    need(phase in ("verified", "moved", "installed"), "unknown stage")
    path, nonce = profile()
    for k, b in before.items():
        fresh(path / "source" / k, b)
    cmd, env = config(stage, path, nonce, "arm", phase, before, expected)
    need(
        files(path / "source") == before and [p.name for p in path.iterdir()] == ["source"],
        "profile not pristine",
    )
    print("BM private waiting child", phase, path.name, flush=True)
    started = time.monotonic()
    acted = False
    with (path / "arm-console.log").open("xb") as console:
        # No shell, pid enumeration, external handle, child search, job group, timeout kill or service.
        child = subprocess.Popen(cmd, cwd=path, env=env, stdout=console, stderr=subprocess.STDOUT)
        try:
            while child.poll() is None and time.monotonic() - started < 15:
                if (path / "sealed").is_file() and (path / "sealed").stat().st_size == 129:
                    break
                time.sleep(0.02)
            need(child.poll() is None and time.monotonic() - started < 15, "no live waiting child")
            folder, receipt = check_armed(path, nonce, phase, child.pid, expected)
            need(
                inputs.read_input(engine) == ENGINE_SHA
                and inputs.read_input(stage / MANAGER) == observed
                and inputs.read_input(stage / PROBE) == EXTRA[PROBE],
                "source changed",
            )
            # Second independent read after the child has reached its voluntary 60 s pause.
            time.sleep(0.08)
            need(
                (folder, receipt) == check_armed(path, nonce, phase, child.pid, expected),
                "non-stationary boundary",
            )
            need(
                child.args == cmd and child.poll() is None and time.monotonic() - started < 20,
                "not the current waiting child",
            )
            if sys.argv[1] == ARM:
                child.kill()
                acted = True
            else:
                fresh(path / "let-exit", b"release")
        finally:
            # If verification ever failed before the intervention the child just releases itself after 60 s.
            code = child.wait()
    print("BM exit", phase, code, "own_interrupt", acted, "layout", hashes(expected), flush=True)
    logs(path, "arm")
    evidence = {
        "phase": phase,
        "profile": path.name,
        "interrupted": acted,
        "exit": code,
        "ready": receipt,
    }
    progress.append(evidence)
    if sys.argv[1] == DRY:
        need(not acted and code == 23 and files(folder) == settled, "unexpected voluntary release")
        return
    need(acted and code == 1 and child.poll() == code, "unexpected child exit")
    # This check happens after Windows confirms the sole child is gone. Preserve raw observed files separately.
    observed_files = files(folder)
    need(observed_files == expected and not (path / "results.json").exists(), "unexpected exit state")
    archive = work / "evidence" / phase
    for k, b in observed_files.items():
        fresh(archive / k, b)
    need(files(archive) == expected and files(folder) == expected, "raw evidence mismatch")
    evidence["after_exit"] = hashes(files(archive))
    fresh(work / "evidence" / (phase + "-closed.json"), encoded(evidence))
    # A new process, no instrumentation, in the same isolated profile. Read the original files, not the archive.
    need(
        inputs.read_input(clean / MANAGER) == BF_SHA
        and folder == inputs.local_path(app(path) / "tests" / folder.name),
        "cold root changed",
    )
    normal(clean, path, nonce, "cold", phase, expected, folder.name)
    summary = json.loads(read(path / "results.json"))
    need(
        summary["leaf"] == folder.name
        and files(path / "opened") == expected
        and files(archive) == expected,
        "not the failed layout",
    )
    need(
        files(path / "settled") == settled
        and files(path / "same") == settled
        and files(path / "later") == later
        and files(folder) == later,
        "wrong recovery",
    )
    wanted = {**control, "leaf": folder.name, "first": {} if phase == "installed" else control["first"]}
    need(summary == wanted, "world or report diverged")
    evidence["after_reopen"] = hashes(files(path / "settled"))
    evidence["report"] = summary
    print(
        "BM recovered",
        phase,
        "processed",
        summary["first"].get("processed", 0),
        "same",
        summary["same"],
        flush=True,
    )


for project in (clean, stage):
    path, token = profile()
    normal(project, path, token, "import", project.name)
    verify(project)
ctrl, token = profile()
normal(clean, ctrl, token, "control", "control")
before, settled, later, control = validate_control(ctrl)
print("BM controls", PINS, flush=True)
for phase, mask in [
    ("verified", {**before, T: settled[S]}),
    ("moved", {B: before[S], T: settled[S], A: before[A]}),
    ("installed", settled),
]:
    interrupt(phase, mask)
verify(clean)
verify(stage)
need(
    inputs.snapshot(ROOT) == manifest and inputs.read_input(engine) == ENGINE_SHA, "frozen input changed"
)
need(len(progress) == (9 if sys.argv[1] == ARM else 6), "incomplete pass")
result = {
    "mode": sys.argv[1],
    "source": INPUT_SHA,
    "writer": BF_SHA,
    "duplicate": observed,
    "engine": ENGINE_SHA,
    "probe": EXTRA,
    "supervisor": inputs.read_input(Path(__file__).absolute()),
    "controls": PINS,
    "normal": control,
    "events": progress,
}
fresh(work / "results.json", encoded(result))
print("BM VERIFIED", sys.argv[1], len(progress), inputs.read_input(work / "results.json"), flush=True)
