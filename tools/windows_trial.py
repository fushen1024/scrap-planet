"""AQ local Windows launcher. Builder injects immutable ID and receipt pins."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import time
import uuid

STAMP = ""
PIN = ""
ENGINE = "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def inspect_path(path):
    info = path.lstat()
    require(not stat.S_ISLNK(info.st_mode)
            and not getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT,
            f"linked path refused: {path}")
    if stat.S_ISDIR(info.st_mode):
        return True
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1, f"unexpected file: {path}")
    return False


def safe(path):
    require(path.is_absolute() and not str(path).startswith(("//", "\\\\")) and ".." not in path.parts,
            "direct local path required")
    for part in reversed(path.parents):
        inspect_path(part)
    return inspect_path(path)


def digest(path):
    require(not inspect_path(path), "expected a file")
    h = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def files(root):
    require(safe(root), "directory required")
    pending = [root]
    while pending:
        for path in pending.pop().iterdir():
            if inspect_path(path):
                pending.append(path)
            else:
                yield path


def inventory(root):
    return {p.relative_to(root).as_posix(): digest(p) for p in files(root)}


def check_payload(root, expected):
    require(inventory(root) == expected, "runtime file set or bytes changed")


def profile(root, mode, stamp):
    require(mode in ("play", "check"), "invalid profile")
    require(safe(root), "invalid root")
    path = root / ("player" if mode == "play" else "check-" + uuid.uuid4().hex)
    marker = path / "profile.id"
    try:
        path.mkdir()
    except FileExistsError:
        require(mode == "play" and safe(path), "profile already exists")
        require(not inspect_path(marker) and marker.read_text("ascii") == stamp, "wrong player identity")
        # Inspect names/link metadata only, never read existing save contents.
        for _ in files(path):
            pass
    else:
        with marker.open("x", encoding="ascii") as out:
            out.write(stamp)
    return path


def environment(home):
    require(safe(home), "invalid scratch")
    system = os.environ.get("SystemRoot", r"C:\Windows")
    env = dict(SystemRoot=system, WINDIR=system, PATH=system + r"\System32;" + system,
               NO_COLOR="1", DOTNET_CLI_TELEMETRY_OPTOUT="1")
    for key in ("USERPROFILE", "HOME", "APPDATA", "LOCALAPPDATA", "TEMP", "TMP", "TMPDIR",
                "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME",
                "ANDROID_SDK_ROOT", "ANDROID_HOME", "ANDROID_USER_HOME"):
        env[key] = str(home)
    return env


def engine(exe, game, home, scratch, mode):
    require(mode in ("import", "play", "reject", "create", "reopen"), "bad engine mode")
    require(safe(game) and safe(home) and safe(scratch) and not safe(exe), "invalid engine inputs")
    require(digest(exe) == ENGINE, "wrong engine")
    log = scratch / (mode + ".log")
    require(not os.path.lexists(log), "refusing old log")
    env = environment(home)
    env["AQ_MODE"] = "create" if mode == "reject" else mode
    env["AQ_EXPECT"] = str(home / ("wrong" if mode == "reject" else STAMP))
    flags = ["--disable-crash-handler", "--log-file", str(log), "--path", str(game)]
    if mode != "play":
        flags += ["--headless"]
    if mode == "import":
        flags += ["--recovery-mode", "--import"]
    elif mode != "play":
        flags += ["--quit-after", "180"]
    proc = subprocess.run([str(exe), *flags], cwd=scratch, env=env, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE if mode != "play" else subprocess.DEVNULL,
                          stderr=subprocess.STDOUT, timeout=None if mode == "play" else 180)
    require(not safe(log), "missing isolated launch log")
    text = log.read_text("utf-8", errors="replace")
    if proc.stdout:
        text += "\n" + proc.stdout.decode("utf-8", errors="replace")
    require(proc.returncode == (47 if mode == "reject" else 0)
            and not re.search(r"(?im)^\s*(?:SCRIPT )?(?:ERROR|FATAL|WARNING):", text),
            f"{mode} engine exit={proc.returncode}; inspect {log}")
    if mode == "reject":
        require("AQ_REFUSED" in text and "AQ_SCENE" not in text, "guard did not stop before scene")
    elif mode != "import":
        require("AQ_SCENE " + mode in text and "AQ_OK " + mode in text, f"missing {mode} proof: {log}")
    print("PASS", mode, log)


def launch(root, args):
    require(args in (["play"], ["check"]), "only play or check is allowed")
    require(bool(STAMP) and root.name == STAMP and safe(root), "unrecognized bundle")
    receipt = root / "manifest.json"
    require(digest(receipt) == PIN, "wrong package manifest")
    if args == ["play"]:
        accepted = root / "check-passed.sha256"
        require(not inspect_path(accepted) and accepted.read_bytes() == PIN.encode("ascii"),
                "incomplete trial: checks have not passed")
    spec = json.loads(receipt.read_bytes())
    runtime = root / "runtime"
    start = time.perf_counter()
    check_payload(runtime, spec["files"])
    print("AQ verified", STAMP, "schema", spec["schema"], "payload_ms",
          round((time.perf_counter()-start)*1000), flush=True)
    scratch = root / ("logs-" + uuid.uuid4().hex)
    scratch.mkdir()
    mode = args[0]
    home = profile(root, mode, STAMP)
    print("Isolated profile:", home, flush=True)
    for action in (["play"] if mode == "play" else ["reject", "create", "reopen"]):
        engine(runtime / "Godot.exe", runtime / "game", home, scratch, action)


if __name__ == "__main__":
    try:
        launch(Path(__file__).absolute().parent, sys.argv[1:])
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit("AQ STOP: " + str(error))
