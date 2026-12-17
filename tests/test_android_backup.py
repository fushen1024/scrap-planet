"""Pure tests: not a single external process is allowed, including adb and Godot."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import zipfile


def setUpModule():
    patch = mock.patch("subprocess.Popen", side_effect=AssertionError("real subprocess disabled"))
    patch.start()
    unittest.addModuleCleanup(patch.stop)


class DeprecatedHelper(unittest.TestCase):
    def test_device_entrypoints_stop_before_adb(self):
        import android_device as old
        for options in ([], ["--install"], ["--update"], ["--seconds", "20"]):
            stream = io.StringIO()
            with mock.patch.object(sys, "argv", ["android_device.py", *options]), \
                    contextlib.redirect_stderr(stream), contextlib.redirect_stdout(stream):
                with self.assertRaises(SystemExit) as stopped:
                    old.main()
                self.assertNotEqual(stopped.exception.code, 0)
                self.assertIn("android_backup.py", stream.getvalue() + str(stopped.exception.code))


PKG = "com.zhaoyiben.scraplanet"
SERIAL = "TEST123USB"
APK = f"/data/app/~~Ab-Cd_1==/{PKG}-safe_ab12==/base.apk"
HASH = "48b77908625d02c7a171542bb24435c9628349cb025edbaf12a54bf46594b500"
PAYLOAD = b'{"schema_version":10,"synthetic":"SECRET"}\r\n\n'
SLOTS = ("files/", "files/slot_2/", "files/slot_3/")
FILES = [root + name for root in SLOTS for name in ("save_v1.json", "save_v1.bak.json", "previous.json")]
PREFS = "files/settings.cfg"


def sha(data):
    return hashlib.sha256(data).hexdigest()


class MockTools:
    """Return fake bytes to a narrow set of read-only adb commands. Never execute one."""

    def __init__(self):
        self.commands = []
        self.rows = {FILES[0]: PAYLOAD, PREFS: b"[feedback]\r\n\naudio=true\r\nvibration=false\r\n"}
        self.serial = SERIAL
        self.listing = f"{SERIAL} device usb:1-1 product:mock transport_id:31\n"
        self.path = "package:" + APK
        self.details = f"  Package [{PKG}] (abc):\n    versionCode=7 minSdk=24\n    versionName=0.4.3\n    flags=[ DEBUGGABLE ]"
        self.apk = HASH
        self.ps = "PID ARGS\n1 /system/bin/init\n23 zygote\n"
        self.user = "0"
        self.qemu = "0"
        self.before = None
        self.inventory = self.cats = self.validated = 0

    def send(self, command):
        if command == ["devices", "-l"]:
            return "List of devices attached\n" + self.listing
        if command in (["-d", "get-serialno"], ["-t", "31", "get-serialno"]):
            return self.serial
        if command[:5] != ["-t", "31", "shell", "-T", "-n"]:
            raise AssertionError("unapproved adb command or device")
        request = command[5:]
        if request == ["am", "get-current-user"]:
            return self.user
        if request == ["getprop", "ro.kernel.qemu"]:
            return self.qemu
        if request == ["ps", "-A", "-o", "PID,ARGS"]:
            return self.ps
        if request == ["pm", "path", "--user", "0", PKG]:
            return self.path
        if request == ["dumpsys", "package", PKG]:
            return self.details
        if request == ["sha256sum", APK]:
            return self.apk + "  " + APK
        if request[:4] != ["run-as", PKG, "sh", "-c"] or len(request) != 5:
            raise AssertionError("unknown device operation")
        script = request[4]
        if "sha256sum" in script:
            self.inventory += 1
            if any(name not in script for name in (*FILES, PREFS, "save_v1.tmp.json", "previous.json.tmp")):
                raise AssertionError("missing inventory path")
            if "-L" not in script or "telemetry" in script:
                raise AssertionError("unsafe inventory")
            return "".join(f"{len(self.rows[f])} {sha(self.rows[f])}  -\n" if f in self.rows else "-\n"
                           for f in (*FILES, PREFS))
        for path, data in self.rows.items():
            if "head -c" in script and path in script and "-L" in script:
                self.cats += 1
                return data
        raise AssertionError("unknown file")

    def __call__(self, argv, **kwargs):
        self.commands.append(argv)
        if kwargs.get("shell") or not kwargs.get("timeout"):
            raise AssertionError("shell or unbounded call")
        if self.before:
            error = self.before(argv)
            if error is not None:
                return error
        if "--headless" in argv:
            self.validated += 1
            if not argv[-3] == "--check" or int(argv[-1]) != 10:
                raise AssertionError("unexpected offline validator")
            if kwargs["env"]["APPDATA"] == os.environ.get("APPDATA"):
                raise AssertionError("real Godot profile")
            blobs = sorted(Path(argv[-2]).glob("*.bin"))
            marks = [p.stem + ":" + sha(p.read_bytes()) for p in blobs]
            response = "mock Godot\nBACKUP_VALID " + ",".join(marks) + "\n"
        else:
            response = self.send(argv[1:])
        if isinstance(response, str):
            response = response.encode() + b"\n"
        return subprocess.CompletedProcess(argv, 0, response, b"")


class ReadOnlyBackup(unittest.TestCase):
    def setUp(self):
        import android_backup
        self.mod = android_backup
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name).resolve()
        self.private = self.work / "private"
        self.private.mkdir(mode=0o700)
        self.target = self.private / "backup.zip"
        self.fake = MockTools()
        self.adb = self.work / "adb.exe"
        self.godot = self.work / "Godot_v4.7.2-stable_win64_console.exe"
        self.godot.touch()
        self.adb.touch()
        env = mock.patch.dict(os.environ, {"LOCALAPPDATA": str(self.work)})
        env.start()
        self.addCleanup(env.stop)
        private = mock.patch.object(self.mod, "private_root", return_value=self.work)
        private.start()
        self.addCleanup(private.stop)

    def invoke(self, ok=False, extra=()):
        msg = io.StringIO()
        args = ["--adb", str(self.adb), "--godot", str(self.godot), "--output", str(self.target), "--serial", SERIAL]
        with contextlib.redirect_stderr(msg), contextlib.redirect_stdout(msg):
            rc = self.mod.main([*args, *extra], run=self.fake)
        self.assertEqual(rc == 0, ok, msg.getvalue())
        for part in ("SECRET", "synthetic", SERIAL, str(self.work), "save_v1", "previous.json", "settings.cfg"):
            self.assertNotIn(part, msg.getvalue())
        self.assertEqual(sorted(p.name for p in self.work.iterdir()), sorted((self.adb.name, self.godot.name, "private")))
        if not ok:
            self.assertFalse(self.target.exists())

    def test_all_slots_binary_exact_and_double_checked(self):
        for i, name in enumerate(FILES):
            self.fake.rows[name] = PAYLOAD + b" " * i
        self.invoke(True)
        self.assertGreaterEqual(self.fake.inventory, 3)
        self.assertEqual(self.fake.cats, 20)
        self.assertEqual(self.fake.validated, 1)
        with zipfile.ZipFile(self.target) as z:
            self.assertIsNone(z.testzip())
            self.assertEqual(set(z.namelist()), {*FILES, PREFS, "manifest.json"})
            header = json.loads(z.read("manifest.json"))
            self.assertEqual(header["package"], PKG)
            self.assertEqual(header["apk_sha256"], HASH)
            self.assertNotIn(SERIAL, str(header))
            for path, data in self.fake.rows.items():
                self.assertEqual(z.read(path), data)
                self.assertEqual(header["files"][path]["sha256"], sha(data))
                self.assertEqual(header["files"][path]["size"], len(data))

    def test_old_single_slot_no_settings(self):
        self.fake.rows = {FILES[0]: PAYLOAD}
        self.invoke(True)
        with zipfile.ZipFile(self.target) as z:
            files = json.loads(z.read("manifest.json"))["files"]
            self.assertEqual(set(files), {*FILES, PREFS})
            self.assertTrue(all(files[name] is None for name in (*FILES[1:], PREFS)))

    def test_older_versions_pinned_to_acceptance_notes(self):
        import re
        for index, suffix in enumerate(["01", "02", "03", "04", "041", "042", "043"], 1):
            text = (Path(__file__).resolve().parents[1] / "docs" / ("V" + suffix + "_ACCEPTANCE.md")).read_text("utf8")
            self.assertEqual(re.findall(r"\b[a-f0-9]{64}\b", text), [self.mod.RELEASES[index][1]])
            self.assertEqual(self.mod.RELEASES[index][2], index + 3)

    def test_no_device_without_required_arguments(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.mod.main([], run=self.fake)
        self.assertEqual(self.fake.commands, [])

    def test_no_serial_injection_and_no_preview_target(self):
        for value in ("adb;echo SECRET", "a:5555", "emulator-5554", "."):
            self.invoke(extra=("--serial", value))
        self.assertEqual(self.fake.commands, [])

    def test_device_ambiguous_offline_or_unknown(self):
        for line in ("", "X device transport_id:31\n", SERIAL + " unauthorized transport_id:31\n",
                     SERIAL + " device\n", self.fake.listing + "X device transport_id:33\n"):
            self.fake.listing = line
            self.invoke()
        self.assertEqual(self.fake.inventory, 0)

    def test_usb_identity_user_and_process_guards(self):
        for prop, value in (("serial", "OTHER"), ("user", "10"), ("qemu", "1"), ("ps", ""),
                            ("ps", "PID ARGS\n1 init\n123 " + PKG + ":game\n")):
            setattr(self.fake, prop, value)
            self.invoke()
            self.assertEqual(self.fake.inventory, 0)
            self.fake = MockTools()

    def test_package_identity(self):
        for prop, value in (("apk", "0" * 64), ("details", self.fake.details.replace(PKG, PKG + ".preview")),
                            ("details", self.fake.details.replace("0.4.3", "0.4.2")),
                            ("details", self.fake.details.replace("=7", "=8")),
                            ("details", self.fake.details.replace("DEBUGGABLE", "RELEASE")),
                            ("path", "package:" + APK.replace(PKG, PKG + ".preview")),
                            ("path", "package:/data/app/inject;echo SECRET/base.apk"),
                            ("path", self.fake.path + "\npackage:/split.apk")):
            setattr(self.fake, prop, value)
            self.invoke()
            self.assertEqual(self.fake.inventory, 0)
            self.fake = MockTools()

    def test_no_valid_save(self):
        for rows in ({}, {PREFS: self.fake.rows[PREFS]}, {FILES[2]: PAYLOAD}):
            self.fake.rows = rows
            self.invoke()

    def test_invalid_archive_member(self):
        for data in (b"[]", b"", b"\xff", b"no", b'{"schema_version":true}', b'{"schema_version":11}',
                     b'{"schema_version":10,"schema_version":3}', b'{"schema_version":10,"tick":NaN}'):
            self.fake.rows[FILES[1]] = data
            self.invoke()

    def test_invalid_settings(self):
        for prefs in (b"[other]\naudio=true", b"[feedback]\naudio=1\nvibration=true",
                      b"[feedback]\naudio=true\naudio=false\nvibration=false"):
            self.fake.rows[PREFS] = prefs
            self.invoke()

    def test_denial_temp_link_and_malformed_inventory(self):
        for rc, data in ((1, b"run-as: SECRET"), (31, b"symlink SECRET"), (32, b"temp SECRET"),
                         (0, b"-\n"), (0, b"9999999999  " + HASH.encode() + b"  -\n" * 10)):
            self.fake.before = lambda a: subprocess.CompletedProcess(a, rc, data, b"") if "run-as" in a else None
            self.invoke()

    def test_truncated_quiet_success(self):
        self.fake.before = lambda a: subprocess.CompletedProcess(a, 0, PAYLOAD[:-2], b"") if "head -c" in a[-1] else None
        self.invoke()

    def test_mid_read_transport_change(self):
        def change(argv):
            if self.fake.cats:
                self.fake.listing = self.fake.listing.replace("31", "32")
        self.fake.before = change
        self.invoke()

    def test_mid_read_disk_change(self):
        def change(argv):
            if self.fake.cats:
                self.fake.rows[FILES[0]] = PAYLOAD + b" "
        self.fake.before = change
        self.invoke()

    def test_second_read_is_not_skipped(self):
        def change(argv):
            if "head -c" in argv[-1] and self.fake.cats >= 2:
                return subprocess.CompletedProcess(argv, 0, PAYLOAD.replace(b"SECRET", b"XXXXXX"), b"")
        self.fake.before = change
        self.invoke()

    def test_final_guard_after_validator(self):
        def change(argv):
            if self.fake.validated:
                self.fake.ps += "22 " + PKG + "\n"
        self.fake.before = change
        self.invoke()

    def test_validator_failure_and_runtime_error(self):
        for code, text in ((1, "SECRET"), (0, ""), (0, "BACKUP_VALID 0:nothex"), (0, "SCRIPT ERROR: SECRET")):
            self.fake.before = lambda a: subprocess.CompletedProcess(a, code, text.encode(), b"") if "--headless" in a else None
            self.invoke()

    def test_timeout_and_io_errors_redacted(self):
        for exc in (subprocess.TimeoutExpired("SECRET", 20, b"SECRET"), PermissionError("SECRET")):
            def fault(argv):
                raise exc
            self.fake.before = fault
            self.invoke()

    def test_output_must_be_private_no_public_or_parent_escape(self):
        for path in (self.work / "a.zip", self.private / ".." / "private" / "a.zip", self.private / "a.apk",
                     self.private / "OneDrive" / "a.zip", Path("relative.zip")):
            self.target = path
            self.invoke()
        self.assertEqual(self.fake.commands, [])

    def test_existing_destination_untouched(self):
        self.target.write_bytes(b"keep")
        with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            status = self.mod.main(["--adb", str(self.adb), "--godot", str(self.godot),
                                    "--output", str(self.target), "--serial", SERIAL], run=self.fake)
        self.assertNotEqual(status, 0)
        self.assertEqual(self.fake.commands, [])
        self.assertEqual(self.target.read_bytes(), b"keep")

    def test_staged_zip_tampered_before_final_guard(self):
        def corrupt(argv):
            if self.fake.validated and self.fake.cats == 4:
                for stage in self.work.glob("scrap-backup-*/checked.zip"):
                    stage.write_bytes(b"SECRET")
        self.fake.before = corrupt
        self.invoke()

    def test_atomic_no_replace_when_another_writer_wins(self):
        def race(argv):
            if self.fake.validated and not self.target.exists():
                self.target.write_bytes(b"other writer")
        self.fake.before = race
        with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            status = self.mod.main(["--adb", str(self.adb), "--godot", str(self.godot),
                                    "--output", str(self.target), "--serial", SERIAL], run=self.fake)
        self.assertNotEqual(status, 0)
        self.assertEqual(self.target.read_bytes(), b"other writer")
        self.assertEqual(list(self.work.glob("scrap-backup-*")), [])

    def test_redirected_adb_server_never_contacted(self):
        with mock.patch.dict(os.environ, {"ADB_SERVER_SOCKET": "tcp:example.invalid:5037"}):
            self.invoke()
        self.assertEqual(self.fake.commands, [])

    def test_local_reparse_ancestor(self):
        saved = Path.lstat

        def reparse(path):
            if path == self.private:
                return mock.Mock(st_mode=0o40700, st_file_attributes=1024)
            return saved(path)

        with mock.patch.object(Path, "lstat", reparse):
            self.invoke()
        self.assertEqual(self.fake.commands, [])

    def test_late_new_slot_appears(self):
        def change(argv):
            if self.fake.cats == 4:
                self.fake.rows[FILES[3]] = PAYLOAD
        self.fake.before = change
        self.invoke()

    def test_old_build_cannot_authorize_newer_schema(self):
        self.fake.details = self.fake.details.replace("0.4.3", "0.1.0").replace("=7", "=1")
        self.fake.apk = self.mod.RELEASES[1][1]
        self.invoke()
        self.assertGreater(self.fake.cats, 0)
        self.assertEqual(self.fake.validated, 0)

    def test_known_paths_only_no_external_writes(self):
        import shlex
        self.invoke(True)
        cmds = [shlex.split(a[-1])[0] for a in self.fake.commands if "run-as" in a]
        probes = [s for s in cmds if "sha256sum" in s]
        self.assertTrue(probes and all(name in probes[0] for name in SLOTS))
        self.assertTrue(all("stat -c %h" in s and "-L" in s for s in cmds))
        for script in cmds:
            self.assertNotRegex(script, r"(?i)\b(rm|mv|cp|dd|chmod|touch|install|pm|reboot|logcat|am)\b|>|\.preview")

    def test_no_publish_if_zip_readback_fails(self):
        with mock.patch("zipfile.ZipFile.read", return_value=b"SECRET"):
            self.invoke()


if __name__ == "__main__":
    unittest.main()
