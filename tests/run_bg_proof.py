"""BG / isolated Win64 feasibility proof, not a new save format or recovery routine.
Run from a verified AV checkout with python -I -B -X utf8 -u tests/run_bg_proof.py.
All disk images (including malformed negatives) are made here, not taken from player profiles.
"""

import hashlib
import importlib.util
import json
import os
import re
import secrets
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

if (
    __name__ != "__main__"
    or os.name != "nt"
    or len(sys.argv) != 1
    or not sys.flags.isolated
    or not sys.dont_write_bytecode
    or sys.flags.optimize
):
    raise SystemExit(
        "Windows only: python -I -B -X utf8 -u tests/run_bg_proof.py (no extra args, -O forbidden)"
    )

ROOT = Path(__file__).absolute().parents[1]
POLICY = ROOT / "tests/verify_candidate_source.py"
ENGINE_SHA = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
SOURCE_SHA = "27d04bbf00e4a3aff82029e8201e573f03fde3b6bc2a1de25e0483146befee64"
WRITER = "systems/progress/save_manager.gd"
PROBE = "tests/bg_prior_probe.gd"
EXTRA = {
    PROBE: "d2c15a236e2cddae8ca4a4a7076462dc3870d8fedb6df79259331d471bedbba6",
    PROBE + ".uid": "955ca6e55fa374a33c29cd26c72900323d0c5b1842f91879115ee5d81ff0db28",
}
ALERT = re.compile(
    r"(?mi)^\s*(?:SCRIPT ERROR|ERROR|WARNING|FATAL):|Leaked instance:|resources still in use at exit"
)


def h(b):
    return hashlib.sha256(b).hexdigest()


def sha(p):
    return h(p.read_bytes())


def raw(o):
    return json.dumps(o, separators=(",", ":"), sort_keys=True).encode("ascii")


assert sha(POLICY) == "18861ff431fc9df0b115e8a502a5c83b879b502ba6d59bffbaa7771f1e7d09cf"
spec = importlib.util.spec_from_file_location("bg_census", POLICY)
inputs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inputs)
manifest = inputs.snapshot(ROOT)
pins = inputs.parse_manifest(manifest)
assert (
    len(pins) == 1543
    and h(manifest) == SOURCE_SHA
    and pins[WRITER] == "3c910ceb1afe80fc2f7efbf1892c9582ee490342325717f40c0d1476fee5736c"
)
bin_source = ROOT / "dist/bg-engine/Godot.exe"
assert inputs.read_input(bin_source) == ENGINE_SHA
for k, v in EXTRA.items():
    assert inputs.read_input(ROOT / k) == v
# Never use the checkout, existing editor cache or Windows player's directory as an engine project.
here = inputs.local_path(Path(tempfile.mkdtemp(prefix="bg-proof-", dir=ROOT / "dist")))
g = here / "g"
engine = here / "bin/Godot.exe"


def write(path, data):
    assert path.is_relative_to(here)
    path.parent.mkdir(parents=True, exist_ok=True)
    inputs.local_path(path.parent)
    with path.open("xb") as stream:
        stream.write(data)


write(engine, bin_source.read_bytes())
del pins["export_presets.cfg"]
pins.update(EXTRA)
for k, digest in pins.items():
    data = inputs.local_path(ROOT / k).read_bytes()
    assert h(data) == digest
    write(g / k, data)


def verify():
    assert inputs.read_input(engine) == ENGINE_SHA
    for name, digest in pins.items():
        assert inputs.read_input(g / name) == digest, name


verify()
print("AV v39", SOURCE_SHA, "proof", here, flush=True)
batch = secrets.token_hex(4)


def tree(path):
    # Inspect only the newly created test profile. Include directories in all byte comparisons.
    assert inputs.local_path(path).is_relative_to(here) and path.is_dir()
    result = {}
    pending = [path]
    while pending:
        for p in pending.pop().iterdir():
            inputs.local_path(p)
            k = p.relative_to(path).as_posix()
            if p.is_dir():
                result[k] = None
                pending.append(p)
            else:
                result[k] = inputs.read_input(p, manifest=True)
    return result


def fill(path, data):
    path.mkdir()
    for k, b in sorted(data.items()):
        dst = path / k
        assert dst.resolve().is_relative_to(path) and not dst.exists()
        if b is None:
            dst.mkdir()
        else:
            write(dst, b)
    assert tree(path) == data


def invoke(profile, lane, mode, w):
    env = {
        k: v
        for k, v in os.environ.items()
        if k.upper()
        in {"SYSTEMROOT", "WINDIR", "COMSPEC", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE"}
    }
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
        env[key] = str(profile)
    env.update(
        PATH=os.environ["SystemRoot"] + "\\System32",
        NO_COLOR="1",
        BG_LANE=lane,
        BG_MODE=mode,
        BG_WITNESS=raw(w).decode("ascii") if w else "",
    )
    flags = (
        ["--recovery-mode", "--import"]
        if mode == "import"
        else ["--fixed-fps", "60", "--quit-after", "2", "--script", "res://" + PROBE]
    )
    args = [
        str(engine),
        "--headless",
        "--disable-crash-handler",
        "--log-file",
        str(profile / "engine.log"),
        "--path",
        str(g),
        *flags,
    ]
    assert inputs.read_input(engine) == ENGINE_SHA
    for k in (WRITER, PROBE, PROBE + ".uid"):
        assert inputs.read_input(g / k) == pins[k]
    print("RUN", profile.name, flush=True)
    start = time.monotonic()
    # Serial, normal exits only. No timeout or process kill.
    with (profile / "console.txt").open("xb") as stream:
        p = subprocess.run(args, cwd=profile, env=env, stdout=stream, stderr=subprocess.STDOUT)
    elapsed = round(time.monotonic() - start, 3)
    assert p.returncode == 0, (profile.name, p.returncode)
    for name in ("console.txt", "engine.log"):
        output = inputs.read_input(profile / name, manifest=True).decode("utf-8")
        assert not ALERT.search(output), (profile.name, name)
        if mode != "import":
            assert len(re.findall(r"(?m)^BG " + lane + " " + mode + r" PASS pid=\d+\r?$", output)) == 1
    reports.append(
        {
            "run": profile.name,
            "returncode": p.returncode,
            "seconds": elapsed,
            "log": sha(profile / "engine.log"),
        }
    )
    return output


S, B, T, A = "save_v1.json", "save_v1.bak.json", "save_v1.tmp.json", "previous.json"
now = 1700000000


def fact(b):
    d = json.loads(b)
    return {
        "size_bytes": len(b),
        "sha256": h(b),
        "seed": d["world_seed"],
        "tick": d["tick"],
        "schema": d["schema_version"],
        "wall": d["last_wall_time"],
        "saved_at": d["saved_at"],
    }


def witness(lane, b, n):
    return {
        "domain": "BG-EXPERIMENT",
        "protocol": 1,
        "slot": 1,
        "nonce": secrets.token_hex(16),
        "lane": lane,
        "P": fact(b[B]),
        "O": fact(b[S]),
        "A": fact(b[A]),
        "N": fact(n),
    }


def extras(w):
    box = "bg-" + w["nonce"]
    return box, box + "/prior.bin", box + "/witness.json", box + "/complete.sha256"


reports = []


def stage(lane, mode, data=None, w=None):
    profile = here / ("run-" + batch + "-" + lane + "-" + mode)
    profile.mkdir()
    if data is not None:
        fill(profile / "input", data)
    output = invoke(profile, lane, mode, w)
    if data is not None:
        assert tree(profile / "input") == data
    print(
        "\n".join(
            line
            for line in output.splitlines()
            if line.startswith(("COLD ", "DENIAL ", "PREFLIGHT ", "BG "))
        ),
        flush=True,
    )
    names = [record.split()[1] for record in output.splitlines() if record.startswith("SANDBOX ")]
    sand = profile / "Godot" / "app_userdata" / "废物星球" / "tests"
    assert set(names) == set(p.name for p in sand.iterdir()) and len(names) == len(set(names))
    rows = [tree(sand / n) for n in names]
    reports[-1]["sandboxes"] = names
    return profile, rows, output


def bad_cases(lane, post, w):
    box, pay, meta, mark = extras(w)
    target = "slot_2"

    def amend(b, k, v):
        o = json.loads(b)
        o[k] = v
        return raw(o)

    outer = amend(post[pay], "schema_version", 40)
    nested = amend(post[pay], "unexpected", [{"trade_point": {"version": 2}}])
    cases = {}

    def case(label, add=None, exclude=()):
        original = {k: b for k, b in post.items() if k not in exclude}
        if add is not None:
            original.update(add)
        cases[label] = original

    for label in ("no_selection", "source_selected", "hot_session", "missing_anchor"):
        case(label)
    case("rescue_truncated", {pay: post[pay][:100]})
    case("rescue_missing", exclude=(pay,))
    case("rescue_missing_marker", exclude=(mark,))
    case("rescue_bad_marker", {mark: b"0" * 64})
    case("rescue_foreign_file", {box + "/stray.bin": b"foreign"})
    for label, o in [
        ("rescue_future_protocol", dict(w, protocol=2)),
        ("rescue_wrong_owner", dict(w, slot=3)),
    ]:
        case(label, {meta: raw(o), mark: h(raw(o)).encode("ascii")})
    case("rescue_missing_receipt", exclude=(meta,))
    case("rescue_conflicting_box", {"bg-" + ("f" * 32): None})
    for label, b in [
        ("future_outer", outer),
        ("future_child", nested),
        ("valid_swapped_O", post[S]),
        ("valid_swapped_N", post[T]),
    ]:
        forged = raw(dict(w, P=fact(b)))
        case("rescue_" + label, {pay: b, meta: forged, mark: h(forged).encode("ascii")})
    case("rescue_swap_no_manifest_update", {pay: post[S]})
    if w["P"] != w["A"]:
        case("rescue_prior_is_archive", {pay: post[A]})
    for role, name in [("S", S), ("B", B)]:
        for suffix, b in [("outer", outer), ("child", nested)]:
            case("future_src_" + role + "_" + suffix, {name: b})
            case("future_dst_" + role + "_" + suffix, {target: None, target + "/" + name: b})
    case("source_replaced", {S: post[T]})
    case("S_missing", exclude=(S,))
    case("T_missing", exclude=(T,))
    case("T_foreign", {T: post[S]})
    case("T_unknown", {T: nested})
    case("A_unknown", {A: outer})
    case("B_returned", {B: post[pay]})
    case("target_empty_dir", {target: None})
    case("target_archive", {target: None, target + "/" + A: post[A]})
    case("target_temp", {target: None, target + "/" + T: post[T]})
    case("target_existing", {target: None, target + "/" + S: post[S]})
    inputs = {}
    for label, data in cases.items():
        inputs[label] = None
        inputs.update({label + "/" + k: b for k, b in data.items()})
    _, rows, out = stage(lane, "negatives", inputs, w)
    labels = [record.split()[1] for record in out.splitlines() if record.startswith("REJECT ")]
    assert set(labels) == set(cases) and len(rows) == len(cases) == len(labels)
    for row, label in zip(rows, labels):
        assert row == cases[label], label
    assert len(cases) == (37 if lane == "alternate" else 38)
    print("BYTE-IDENTICAL REJECTIONS", len(cases))
    return labels


def run(lane):
    p, ls, out = stage(lane, "control")
    b = tree(p / "before")
    (control,) = ls
    assert set(b) == set(control) == {S, B, A} and control[B] == b[S] and control[A] == b[A]
    w = witness(lane, b, control[S])
    assert all(
        w[k]["schema"] == 39 and w[k]["wall"] == w[k]["saved_at"] == (now + 3 if k == "N" else now)
        for k in "POAN"
    )
    assert w["O"]["seed"] == w["N"]["seed"] == 2024 and w["O"]["tick"] + 90 == w["N"]["tick"]
    assert w["A"]["seed"] == 38157 and w["A"]["tick"] == 13 and w["O"] != w["P"]
    if lane == "alternate":
        assert b[B] == b[A] and w["O"]["tick"] == 0
    else:
        assert b[B] != b[A] and w["P"]["seed"] == 2024 and w["P"]["tick"] == 0 and w["O"]["tick"] == 27
    fixed = (
        [
            "49a878de5a8b413302d97b878aeddd64cb04600ab6a963c78cc4e3c45e754419",
            "a33aa6d3c2aa52f74fd55f9360be373bcf2fc66658d86d15e2350abd3d1a0473",
            "8a795d60c77135c88a1ee9810ba9a0751c313158e25d317d16554bcfe1986ad7",
        ]
        if lane == "alternate"
        else [
            "a33aa6d3c2aa52f74fd55f9360be373bcf2fc66658d86d15e2350abd3d1a0473",
            "05d3016e8c5e5b0ce898b494f7d788a53c61571f66ea72143e05da9526b5a8f2",
            "7da1de41aee31deeab227257a819cab3dab16a772d35d9f2e21929929af98911",
        ]
    )
    assert [w[k]["sha256"] for k in "PON"] == fixed and w["A"][
        "sha256"
    ] == "49a878de5a8b413302d97b878aeddd64cb04600ab6a963c78cc4e3c45e754419"
    print("CONTROL", raw(w).decode("ascii"))
    # Freeze externally before SaveManager is called on the denial lane; no reading back authority from a sidecar.
    (p / "controller-pin.json").write_bytes(raw(w))
    box, pay, meta, mark = extras(w)
    _, ls, _ = stage(lane, "preserve", b, w)
    (frozen,) = ls
    assert frozen == dict(b, **{box: None, pay: b[B], meta: raw(w), mark: h(raw(w)).encode("ascii")})
    _, ls, _ = stage(lane, "deny", frozen, w)
    (post,) = ls
    expected = frozen.copy()
    del expected[B]
    expected[T] = control[S]
    assert post == expected
    labels = bad_cases(lane, post, w)
    _, ls, _ = stage(lane, "recover", post, w)
    (exported,) = ls
    assert exported == dict(post, **{"slot_2": None, "slot_2/" + S: b[B]})
    _, ls, _ = stage(lane, "cold", exported, w)
    assert ls == [exported]
    return dict(witness=w, rejections=labels), b, w


def bench(label, b, w):
    _, rows, out = stage(label, "measure", b, w)
    box, pay, meta, mark = extras(w)
    expected = dict(b, **{box: None, pay: b[B], meta: raw(w), mark: h(raw(w)).encode("ascii")})
    assert rows == [expected] * 6
    (line,) = [record for record in out.splitlines() if record.startswith("PREFLIGHT ")]
    us = json.loads(line.split("=", 1)[1])
    assert len(us) == 5
    return {"size": w["P"]["size_bytes"], "us": us, "median_us": statistics.median(us)}


cold = here / "run-import"
cold.mkdir()
invoke(cold, "alternate", "import", None)
verify()
results = {}
for lane in ("alternate", "ordinary"):
    r, b, w = run(lane)
    results[lane] = r
    if lane == "alternate":
        results["small"] = bench("alternate", b, w)
verify()
assert len(reports) == 14 and all(row["returncode"] == 0 for row in reports)
results.update(
    batch=batch,
    script=sha(Path(__file__)),
    probe=sha(g / PROBE),
    exe=sha(engine),
    source=SOURCE_SHA,
    reports=reports,
)
path = here / ("results-" + batch + ".json")
write(path, json.dumps(results, sort_keys=True, ensure_ascii=False, indent=2).encode("utf-8"))
print("BG VERIFIED", path.name, sha(path), len(reports), results["small"], flush=True)
