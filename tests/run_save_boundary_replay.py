"""AY / Windows-only isolated save transaction replay. No device or player profile."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).absolute().parents[1]
# Each reviewed input set binds its schema, writer and exact census tool bytes.
# No version, path or digest comes from command-line flags or the save under test.
BUILDS = {
    (1539, "a48df014f1dcc1ddbe6f27384bd481d5c0892cd504dec5ed9e1e35b6a2cef0fb"): (
        "AO 44fa2c5", 37,
        "4b984298817c4245a9c01d513fff7710abefcec6784943922461d43ba6433084",
        "aed717fdebc63bdd077d0acf4a5a0cfe64074f947b013f05f7a73a394421fa4e"),
    (1543, "27d04bbf00e4a3aff82029e8201e573f03fde3b6bc2a1de25e0483146befee64"): (
        "AV d26e812", 39,
        "3c910ceb1afe80fc2f7efbf1892c9582ee490342325717f40c0d1476fee5736c",
        "18861ff431fc9df0b115e8a502a5c83b879b502ba6d59bffbaa7771f1e7d09cf"),
}
POLICY = ROOT / "tests/verify_candidate_source.py"
if sha256(POLICY.read_bytes()).hexdigest() not in {item[3] for item in BUILDS.values()}:
    raise ValueError("unreviewed census tool")
sys.path.insert(0, str(ROOT / "tests"))
import verify_candidate_source as inputs

MANAGER = "systems/progress/save_manager.gd"
HELPER = "tests/save_boundary_probe.gd"
EXTRA = {
    HELPER: "466f501814b76cb92e6e7e456fb3b67402b34cb162e1771a2cea74f8e82c4f92",
    HELPER + ".uid": "89445f3a97e16988aab7eab900c50dd025297a57d312c94f258c435f26a80360",
    "tests/test_planet_integration.gd": "37864d85881b69435854b1bb084cb9f4a514e1482bef021cd566bea086bf1a5c",
}
ENGINE = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
START = 1700000000
S, B, T, A = "save_v1.json", "save_v1.bak.json", "save_v1.tmp.json", "previous.json"
NAMES = {S, B, T, A}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    inputs.local_path(path.parent)
    with path.open("xb") as dst:
        dst.write(data)


def files(profile, stage):
    folder = inputs.local_path(profile / stage)
    result = {}
    for path in folder.iterdir():
        require(path.name in NAMES, "unexpected save artifact")
        inputs.read_input(path)
        result[path.name] = path.read_bytes()
    return result


def summary(profile):
    return json.loads(inputs.read_input(profile / "summary.json", manifest=True))


def verify(run, schema):
    # Separate unmodified control, with predecessor P, pre-commit O, post-commit N and N+1.
    master = run("control")
    old = files(master, "before")
    prior, origin = old[B], old[S]
    require(old == {S: origin, B: prior, A: prior}, "initial pair")
    after = files(master, "settled")
    new = after[S]
    require(after == {S: new, B: new, A: prior}, "first milestone mirror")
    later = files(master, "later")
    newer = later[S]
    require(later == {S: newer, B: new, A: prior}, "next checkpoint")
    for key, payload, tick, clock, completed in [
            ("P", prior, 2690, START - 1, -1), ("O", origin, 2699, START, -1),
            ("N", new, 2789, START + 3, 2700), ("N+1", newer, 2819, START + 4, 2700)]:
        data = json.loads(payload)
        require(data["schema_version"] == schema and data["tick"] == tick
                and data["last_wall_time"] == data["saved_at"] == clock
                and data["planet"]["completed_tick"] == completed, key)
        print(key, sha256(payload).hexdigest(), tick, clock, flush=True)

    trace = run("trace", old)
    require(files(trace, "settled") == after, "instrumented writer parity")
    pending = {**old, T: new}
    gap = {B: origin, T: new, A: prior}
    placed = {S: new, B: origin, A: prior}
    damaged = {S: b"{", B: origin, A: prior}
    fallback = run("fallback", damaged)
    require(files(fallback, "settled") == after, "damaged-main recovery")
    # Only the two truncated TEMP samples below are synthetic. Other images come from
    # snapshots of actual writes and Win32 sharing denials, not fabricated return codes.
    samples = {
        "empty-temp": ({**old, T: b""}, False),
        "half-temp": ({**old, T: new[:len(new) // 2]}, False),
    }

    def collect(source, label, expected, committed=False):
        observed = files(source, label)
        require(observed == expected, "file layout: " + label)
        samples[label] = observed, committed

    collect(trace, "staged", pending)
    collect(trace, "verified", pending)
    collect(trace, "rotated", gap)
    collect(trace, "installed", placed, True)
    collect(trace, "mirror-temp", {**placed, T: new}, True)
    collect(trace, "mirrored", after, True)
    collect(fallback, "detached", gap)
    # A blocked first rename can consume an older backup on some platforms.
    # O must still be the exact main. Never treat a missing predecessor as a clean pair.
    denied = files(run("deny-first", old), "failed")
    require(denied in (pending, {S: origin, T: new, A: prior}), "first rename denial")
    print("denied first rename retains P as backup:", B in denied, flush=True)
    if B not in denied:
        print("AZ LIMIT: O intact; previous automatic backup P is absent", flush=True)
    samples["deny-first"] = denied, False
    for mode, expected in [
            ("deny-swap", {S: origin, T: new, A: prior}),
            ("deny-rollback", gap)]:
        attempt = run(mode, old)
        require(files(attempt, "swap-failed") == gap, "second rename denial")
        require(files(attempt, "failed") == expected, mode)
        samples[mode] = files(attempt, "failed"), False

    for index, (label, (image, committed)) in enumerate(samples.items(), 1):
        # A separate clean engine/process/profile per sample. Byte-compare every file,
        # including stale temporaries deliberately left untouched on zero-time reopen.
        replay = run("readonly" if committed else "retry", image)
        require(files(replay, "before") == image, label + ": source bytes")
        require(files(replay, "settled") == (image if committed else after), label + ": settled")
        require(files(replay, "later") == later, label + ": next second")
        metadata = summary(replay)
        require(metadata["world"] == summary(master)["world"], label + ": full state")
        if not committed:
            require(metadata == summary(master), label + ": report and first delivery")
        print(f"[PASS] {index:02} {label} {'read' if committed else 'credit'}", flush=True)
    require(len(samples) == 12, "boundary count")
    print("AY PASS 12/12", flush=True)


def instrument(data, writer):
    # Never patch the worktree. Insert callbacks only between complete statements
    # in a separate scratch copy; check both source identity and anchor uniqueness.
    require(sha256(data).hexdigest() == writer,
            "review SaveManager before changing the trace")
    text = data.decode("utf-8")
    for label, anchor in (
        ("staged", "\tvar dir := DirAccess.open(folder)"),
        ("verified", "\tvar main_path := _file(slot, SAVE)"),
        ("rotated", "\t\t_checked.erase(backup_path)"),
        ("detached", "\t_checked.erase(main_path)"),
        ("swap-failed", "\t\tif rotate and not dir.file_exists(SAVE):"),
        ("installed", '\tif archive and dir.rename(PREVIOUS + ".tmp", PREVIOUS) != OK:'),
        ("mirror-temp", "\tif dir != null and dir.rename(TEMP, BACKUP) == OK:"),
        ("mirrored", "\t\t_checked[backup] = _checked[main]"),
    ):
        line = "\n" + anchor + "\n"
        require(text.count(line) == 1, "unknown anchor for " + label)
        tabs = anchor[:len(anchor) - len(anchor.lstrip())]
        hook = f'\n{tabs}if Engine.has_meta(&"ay_hook"):\n{tabs}\tEngine.get_meta(&"ay_hook").call("{label}")'
        text = text.replace(line, hook + line)
    return text.encode("utf-8")


def main():
    require(os.name == "nt" and len(sys.argv) == 1, "Windows only; no arguments")
    engine = ROOT / "dist/ay-engine/Godot.exe"
    require(inputs.read_input(engine) == ENGINE, "wrong Godot build")
    raw = inputs.snapshot(ROOT)
    sources = inputs.parse_manifest(raw)
    key = (len(sources), sha256(raw).hexdigest())
    require(key in BUILDS, "unreviewed runtime count or SHA-256")
    stage, schema, writer, policy = BUILDS[key]
    require(inputs.read_input(POLICY) == policy and sources[MANAGER] == writer, "mixed build")
    for name, expected in EXTRA.items():
        require(inputs.read_input(ROOT / name) == expected, "unreviewed test input: " + name)
    sources.update(EXTRA)
    print(stage, "schema", schema, "inputs", *key, flush=True)
    work = Path(tempfile.mkdtemp(dir=ROOT / "dist", prefix="ay-replay-"))
    print(work, flush=True)
    binary = work / "bin/Godot.exe"
    write(binary, engine.read_bytes())
    clean, trace = work / "clean", work / "trace"
    for name, digest in sources.items():
        if name == "export_presets.cfg":
            continue
        src = inputs.local_path(ROOT / name)
        data = src.read_bytes()
        require(sha256(data).hexdigest() == digest, "input changed: " + name)
        write(clean / name, data)
        write(trace / name, instrument(data, writer) if name == MANAGER else data)

    count = 0

    def run(mode, contents=None):
        nonlocal count
        count += 1
        d = work / f"run-{count:02}-{mode}"
        d.mkdir()
        root = clean if mode in {"import-clean", "control", "readonly", "retry"} else trace
        for name, data in (contents or {}).items():
            require(name in NAMES, "unexpected input")
            write(d / "input" / name, data)
        env = {k: v for k, v in os.environ.items() if k.upper() in
               {"SYSTEMROOT", "WINDIR", "COMSPEC", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE"}}
        for key in ("USERPROFILE", "APPDATA", "LOCALAPPDATA", "HOME", "TEMP", "TMP", "TMPDIR",
                    "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "ANDROID_HOME", "ANDROID_SDK_ROOT"):
            env[key] = str(d)
        env.update(PATH=os.environ["SystemRoot"] + "\\System32", NO_COLOR="1", AY_MODE=mode)
        flags = ["--recovery-mode", "--import"] if mode.startswith("import-") else [
            "--fixed-fps", "60", "--quit-after", "2", "--script", "res://" + HELPER]
        require(inputs.read_input(binary) == ENGINE, "scratch engine changed")
        require(inputs.read_input(clean / MANAGER) == sources[MANAGER], "clean writer changed")
        cmd = [str(binary), "--headless", "--disable-crash-handler", "--log-file", str(d / "engine.log"),
               "--path", str(root), *flags]
        with (d / "console.log").open("xb") as log:
            child = subprocess.Popen(cmd, cwd=d, env=env, stdout=log, stderr=subprocess.STDOUT)
            code = child.wait()  # No signals/forced termination; only one isolated process at a time.
        print(d.name, code, flush=True)
        for filename in ["console.log", "engine.log"]:
            text = (d / filename).read_text("utf-8")
            require(code == 0 and not re.search(r"(?mi)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):"
                                               r"|Leaked instance:|resources still in use at exit", text),
                    f"engine failure: {d.name}/{filename}")
        if not mode.startswith("import-"):
            require(text.splitlines().count("AY OK " + mode) == 1, "missing probe result")
        return d

    run("import-clean")
    run("import-trace")
    verify(run, schema)
    require(count == 20, "wrong process count")


if __name__ == "__main__":
    main()
