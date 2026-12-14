"""Read-only, fail-closed backup of a known original Android debug build.

Use Python 3.13+ and a pre-existing, private, local destination directory.
There is no installation, restore, force-stop, cleanup or preview-package mode.
"""
import argparse
import ctypes
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "com.zhaoyiben.scraplanet"
# Original package only: (versionName, SHA-256 of installed base.apk, highest schema).
# Pinned to docs/V01_ACCEPTANCE.md through V043_ACCEPTANCE.md. V044/V045 have no APK.
RELEASES = {
    1: ("0.1.0", "0c6b32307fbe6bef4ba24099dec797a913d85779d40b8921d641e4a1391bafff", 4),
    2: ("0.2.0", "7a7083bf292334b54987085e1f95db9dd06e0f2a877d147ac33cc55dfe351621", 5),
    3: ("0.3.0", "10e9dd706b4ea5999931a0de0eb2cbf50c46f2208180369a9ebcecc0371b1e9c", 6),
    4: ("0.4.0", "bccb414381040001decabe97bd778f4b36ef045d40665840873ace4285826629", 7),
    5: ("0.4.1", "4c0ecda6fd1112448338b10c94c7e8e359f3273553549d24fe00d81369b4d0ac", 8),
    6: ("0.4.2", "04990a0302ff6ea1b8995e95d613c8c54224e935e4e2278508c59b25061f7952", 9),
    7: ("0.4.3", "48b77908625d02c7a171542bb24435c9628349cb025edbaf12a54bf46594b500", 10),
}
SLOTS = ("files", "files/slot_2", "files/slot_3")
SAVES = tuple(f"{slot}/{name}" for slot in SLOTS for name in ("save_v1.json", "save_v1.bak.json", "previous.json"))
SETTINGS = "files/settings.cfg"
PATHS = (*SAVES, SETTINGS)
MAX_BYTES = 16 * 1024 * 1024
PRIVATE_NOTICE = "备份未加密，只能存放在本机私有目录，请勿上传、共享或放入项目。"


class Refused(Exception):
    """Fixed public messages only. Never include a path, device response or exception."""


def require(ok, reason="校验未通过，已停止。"):
    if not ok:
        raise Refused(reason)


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def private_root():
    if os.name == "nt":
        return Path(os.environ["LOCALAPPDATA"])
    return Path.home() / ".local" / "share"


def check_parents(path):
    require(path.is_absolute() and ".." not in path.parts and not str(path).startswith(("\\\\", "//")))
    if os.name == "nt":
        require(re.fullmatch(r"[a-zA-Z]:", path.drive)
                and ctypes.windll.kernel32.GetDriveTypeW(path.anchor) == 3)
    for part in (*reversed(path.parents), path):
        info = part.lstat()
        require(not stat.S_ISLNK(info.st_mode)
                and not (getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT))


def validate_output(target):
    root = private_root()
    require(target.is_absolute() and target.is_relative_to(root) and target.parent != root
            and not target.is_relative_to(ROOT) and not os.path.lexists(target)
            and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{0,80}\.zip", target.name),
            "请指定本机私有子目录中一个不存在的新 .zip 文件。")
    require(not any(re.match(r"(?i)onedrive|dropbox|google ?drive|icloud|public$|desktop$|documents$|downloads$|sync", part)
                    or part.rstrip(" .") != part or ":" in part for part in target.relative_to(root).parts))
    check_parents(target.parent)
    require(target.parent.is_dir() and target.parent.stat().st_dev == root.stat().st_dev)
    if os.name == "nt":
        require(sys.version_info >= (3, 13) and not os.path.isreserved(target))
    else:
        info = target.parent.stat()
        require(info.st_uid == os.getuid() and info.st_mode & 0o077 == 0)
    return root


def tools(adb, godot):
    # No redirected debug servers, client-side traces, or implicit path discovery.
    require(not any(os.environ.get(key) for key in ("ADB_SERVER_SOCKET", "ANDROID_ADB_SERVER_ADDRESS",
                                                    "ANDROID_ADB_SERVER_PORT", "ADB_TRACE", "ADB_TRACE_LOG")),
            "请先关闭重定向的调试服务器和调试日志。")
    for path in (adb, godot):
        check_parents(path)
        require(path.is_file())
    require(adb.name.lower() in ("adb.exe", "adb") and re.fullmatch(r"(?i)godot(?:_v4\.7\.2[-\w.]*)?(?:\.exe)?", godot.name))


def checked(run, argv, *, env=None, timeout=30):
    result = run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout, env=env, shell=False)
    require(result.returncode == 0 and not result.stderr, "读取或离线校验失败。请检查设备授权、原包和工具版本。")
    return result.stdout


def probe_script():
    # Static allowlist only. Reject nontraversable directories, pending writes, links
    # (including broken ones), nonregular or multiply linked files. Do not list user data.
    steps = ["set -eu", "test -d files || exit 31"]
    for folder in SLOTS:
        steps += [
            f"test ! -L {folder} || exit 31",
            f"if test -e {folder}; then test -d {folder} && test -r {folder} && test -x {folder} || exit 31; fi",
        ]
        for tmp in ("save_v1.tmp.json", "previous.json.tmp"):
            steps.append(f"test ! -e {folder}/{tmp} && test ! -L {folder}/{tmp} || exit 32")
    for path in PATHS:
        steps.append(f"f={path}; test ! -L \"$f\" || exit 31; "
                     'if test ! -e "$f"; then echo -; else '
                     'test -f "$f" && test -r "$f" && test "$(stat -c %h "$f")" = 1 || exit 31; '
                     'n=$(wc -c < "$f"); test "$n" -gt 0 && test "$n" -le 16777216 || exit 33; '
                     'h=$(sha256sum < "$f"); echo "$n $h"; fi')
    return "; ".join(steps)


class OriginalUSB:
    def __init__(self, tool, serial, run):
        require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,127}", serial)
                and not serial.lower().startswith("emulator-"), "必须明确指定一台原机的 USB 序列号。")
        self.tool, self.serial, self.run = str(tool), serial, run
        self.transport = self.code = self.apk = None

    def adb(self, *args):
        return checked(self.run, [self.tool, *args])

    def shell(self, *args):
        return self.adb("-t", self.transport, "shell", "-T", "-n", *args)

    def text(self, *args):
        return self.shell(*args).decode("utf8").strip()

    def app(self, script):
        return self.shell("run-as", PACKAGE, "sh", "-c", shlex.quote(script))

    def guard(self):
        # -d independently confirms USB; -t prevents a replug silently changing transport.
        rows = [line.split() for line in self.adb("devices", "-l").decode().splitlines() if line.strip()]
        require(len(rows) == 2 and rows[0] == ["List", "of", "devices", "attached"]
                and rows[1][:2] == [self.serial, "device"], "只允许一台已授权的指定 USB 设备。")
        ids = [part[13:] for part in rows[1] if part.startswith("transport_id:")]
        require(len(ids) == 1 and re.fullmatch(r"[1-9]\d*", ids[0]) and self.transport in (None, ids[0]))
        self.transport = ids[0]
        for selector in (("-d",), ("-t", self.transport)):
            require(self.adb(*selector, "get-serialno").decode().strip() == self.serial)
        require(self.text("am", "get-current-user") == "0" and self.text("getprop", "ro.kernel.qemu") in ("", "0"))
        identity = self.text("pm", "path", "--user", "0", PACKAGE)
        require(re.fullmatch(r"package:/data/app/(?:~~[A-Za-z0-9=_-]+/)?" + re.escape(PACKAGE)
                             + r"-[A-Za-z0-9=_-]+/base\.apk", identity))
        apk = identity.removeprefix("package:")
        require(self.apk in (None, apk))
        self.apk = apk
        details = self.text("dumpsys", "package", PACKAGE)
        codes = re.findall(r"(?m)^\s*versionCode=(\d+)(?:\s|$)", details)
        names = re.findall(r"(?m)^\s*versionName=(\S+)", details)
        require(re.findall(r"(?m)^\s*Package \[([^\]]+)\]", details) == [PACKAGE]
                and re.search(r"(?m)^\s*(?:pkgFlags|flags)=\[[^\]\n]*\bDEBUGGABLE\b", details)
                and len(codes) == 1 and re.fullmatch(r"[1-7]", codes[0]))
        code = int(codes[0])
        name, fingerprint, _ = RELEASES[code]
        require(self.code in (None, code) and names == [name] and self.text("sha256sum", apk).split() == [fingerprint, apk],
                "仅支持验收记录中指纹一致的原版调试包。")
        self.code = code
        ps = self.text("ps", "-A", "-o", "PID,ARGS").splitlines()
        require(len(ps) > 1 and ps[0].split() == ["PID", "ARGS"]
                and all(re.fullmatch(r"\s*\d+\s+\S.*", row) for row in ps[1:])
                and any(re.match(r"\s*1\s+", row) for row in ps[1:])
                and all(PACKAGE not in row for row in ps[1:]), "请先手动保存并完全退出游戏，再重试。")

    def inventory(self):
        lines = self.app(probe_script()).decode("ascii").strip().splitlines()
        require(len(lines) == len(PATHS))
        marks = {}
        for path, line in zip(PATHS, lines):
            if line == "-":
                continue
            match = re.fullmatch(r"\s*(\d+)\s+([0-9a-f]{64})\s+-", line)
            require(match and 0 < int(match[1]) <= (4096 if path == SETTINGS else MAX_BYTES))
            marks[path] = (int(match[1]), match[2])
        require(any(f in marks for f in SAVES), "未检测到可独立恢复的原版存档。")
        for offset in range(0, len(SAVES), 3):
            main, backup, previous = SAVES[offset:offset + 3]
            require(previous not in marks or main in marks or backup in marks, "缺少可核验的主档和备用档。")
        return marks

    def read(self, path, mark):
        require(path in PATHS)
        folder = path.rsplit("/", 1)[0]
        data = self.app(f"set -eu; test ! -L files && test ! -L {folder} && test ! -L {path} && test -f {path} "
                        f'&& test "$(stat -c %h {path})" = 1 || exit 31; head -c {mark[0]+1} {path}')
        require((len(data), digest(data)) == mark, "读取前后内容不一致，已停止。")
        return data


def unique(items):
    result = dict(items)
    require(len(items) == len(result))
    return result


def finite_number(number):
    require(math.isfinite(float(number)))
    return float(number)


def schema_of(data, maximum):
    row = json.loads(data.decode("utf8"), object_pairs_hook=unique, parse_constant=finite_number, parse_float=finite_number)
    require(isinstance(row, dict) and type(row.get("schema_version")) is int and 3 <= row["schema_version"] <= maximum)
    return row["schema_version"]


def check_prefs(data):
    lines = [line.strip() for line in data.decode("utf8").splitlines() if line.strip()]
    require(len(lines) == 3 and lines[0] == "[feedback]" and
            {line.split("=")[0] for line in lines[1:]} == {"audio", "vibration"} and
            all(re.fullmatch(r"(?:audio|vibration)=(?:true|false)", line) for line in lines[1:]))


def validate_saves(run, godot, temp, rows, maximum):
    # No player paths, names or JSON appear on a command line or in controller logs.
    payload = temp / "payload"
    payload.mkdir(mode=0o700)
    marks = []
    for i, path in enumerate(SAVES):
        if path not in rows:
            continue
        file = payload / f"{i}.bin"
        file.write_bytes(rows[path])
        marks.append(f"{i}:{digest(rows[path])}")
    profile = temp / "profile"
    profile.mkdir(mode=0o700)
    env = dict(os.environ)
    for key in ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TEMP", "TMP", "TMPDIR",
                "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
        env[key] = str(profile)
    env["NO_COLOR"] = "1"
    output = checked(run, [str(godot), "--headless", "--path", str(ROOT), "--log-file", str(profile / "check.log"),
                           "--script", "res://tests/check_backup.gd", "--", "--check", str(payload), str(maximum)],
                     env=env, timeout=120).decode("utf8")
    require(not re.search(r"ERROR:|WARNING:|\[FAIL\]", output) and
            [s for s in output.splitlines() if s.startswith("BACKUP_VALID")] == ["BACKUP_VALID " + ",".join(marks)],
            "离线存档校验未通过。")


def write_archive(file, header, rows):
    content = json.dumps(header, ensure_ascii=True, indent=2, sort_keys=True).encode()
    with file.open("xb") as stream:
        with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_STORED) as archive:
            for path, data in rows.items():
                archive.writestr(path, data)
            archive.writestr("manifest.json", content)
        stream.flush()
        os.fsync(stream.fileno())
    with zipfile.ZipFile(file) as archive:
        require(archive.namelist() == [*rows, "manifest.json"] and archive.read("manifest.json") == content)
        for path, original in rows.items():
            copy = archive.read(path)
            require(copy == original and digest(copy) == header["files"][path]["sha256"])


def sealed_digest(file):
    info = file.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and not stat.S_ISLNK(info.st_mode)
            and not (getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT))
    with file.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").digest()


def backup(args, run):
    target = args.output
    root = validate_output(target)
    tools(args.adb, args.godot)
    source = OriginalUSB(args.adb, args.serial, run)
    source.guard()
    marks = source.inventory()
    rows = {name: source.read(name, mark) for name, mark in marks.items()}
    source.guard()
    require(source.inventory() == marks)
    version, fingerprint, maximum = RELEASES[source.code]
    header = {"format": 1, "package": PACKAGE, "version_name": version, "version_code": source.code,
              "apk_sha256": fingerprint, "files": dict.fromkeys(PATHS)}
    for path, data in rows.items():
        meta = {"size": len(data), "sha256": digest(data)}
        if path == SETTINGS:
            check_prefs(data)
        else:
            meta["schema_version"] = schema_of(data, maximum)
        header["files"][path] = meta
    # Same volume as target. Until final publication the selected directory is untouched.
    with tempfile.TemporaryDirectory(prefix="scrap-backup-", dir=root) as scratch:
        temp = Path(scratch)
        validate_saves(run, args.godot, temp, rows, maximum)
        file = temp / "checked.zip"
        write_archive(file, header, rows)
        fingerprint_zip = sealed_digest(file)
        source.guard()
        require(source.inventory() == marks)
        for path, mark in marks.items():
            require(source.read(path, mark) == rows[path])
        require(source.inventory() == marks)
        source.guard()
        check_parents(temp)
        require(validate_output(target) == root and sealed_digest(file) == fingerprint_zip)
        # Windows rename is exclusive. On POSIX avoid rename's replace behavior.
        if os.name == "nt":
            file.rename(target)
        else:
            os.link(file, target, follow_symlinks=False)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        super().error("参数有误，请查看 --help。")


def main(argv=None, *, run=None):
    parser = Parser(description="仅备份已退出的原包，不支持独立预览包。" + PRIVATE_NOTICE, allow_abbrev=False)
    parser.add_argument("--adb", type=Path, required=True, help="Android SDK 中 adb 的绝对路径")
    parser.add_argument("--godot", type=Path, required=True, help="已完成项目导入的 Godot 4.7.2 控制台绝对路径")
    parser.add_argument("--serial", required=True, help="唯一 USB 原机的序列号")
    parser.add_argument("--output", type=Path, required=True,
                        help="在 LOCALAPPDATA 已有的独立私有子目录中指定不存在的 ASCII 文件名 .zip")
    args = parser.parse_args(argv)
    print(PRIVATE_NOTICE, file=sys.stderr)
    try:
        backup(args, run or subprocess.run)
    except Refused as exc:
        print(str(exc), file=sys.stderr)
        return 1
    except (OSError, KeyError, ValueError, OverflowError, RecursionError, RuntimeError,
            subprocess.SubprocessError, zipfile.BadZipFile):
        print("设备、文件或工具校验失败，已停止。", file=sys.stderr)
        return 1
    print("原包只读备份及完整性校验成功。设备未被修改。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
