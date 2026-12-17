"""Fixtures for Windows preview guards. No engine, SDK or user profile access."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

TOOLS = Path(__file__).absolute().parents[1] / "tools"
sys.path.insert(0, str(TOOLS))
import windows_trial as trial
import build_windows_trial as build
sys.path.pop(0)


class WindowsTrial(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=Path(__file__).absolute().parent)
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_immutable_inputs_fail_closed(self):
        payload = self.root / "runtime"
        payload.mkdir()
        path = payload / "x"
        path.write_bytes(b"abc")
        expected = trial.inventory(payload)
        trial.check_payload(payload, expected)
        for extra in ("Godot.pck", "override.cfg", "_sc_"):
            (payload / extra).write_bytes(b"")
            with self.assertRaises(ValueError):
                trial.check_payload(payload, expected)
            (payload / extra).unlink()
        path.write_bytes(b"ABC")
        with self.assertRaises(ValueError):
            trial.check_payload(payload, expected)
        path.unlink()
        with self.assertRaises(ValueError):
            trial.check_payload(payload, expected)

    def test_source_tampering_rejected_before_copy(self):
        path = self.root / "src"
        path.write_bytes(b"spoof")
        target = self.root / "out"
        with self.assertRaises(ValueError):
            build.copy_verified(path, target, "0"*64)
        self.assertFalse(target.exists())

    def test_frozen_candidate_name_cannot_be_a_path(self):
        self.assertEqual(build.bundle_id("37", "04547d1" + "0"*33), "Play-v37-04547d1")
        for revision in ("", "04547d1", "../Play-AB", "f"*39 + "/", "1"*40 + "\n"):
            with self.assertRaises(ValueError):
                build.bundle_id("37", revision)

    def test_existing_copy_is_never_replaced(self):
        path = self.root / "src"
        path.write_bytes(b"approved")
        target = self.root / "out"
        target.write_bytes(b"other")
        with self.assertRaises(FileExistsError):
            build.copy_verified(path, target, hashlib.sha256(b"approved").hexdigest())
        self.assertEqual(target.read_bytes(), b"other")

    def test_expected_profile_is_not_a_parameter(self):
        with self.assertRaises(ValueError):
            trial.launch(self.root, ["play", "--path", "elsewhere"])
        with self.assertRaises(ValueError):
            trial.launch(self.root, ["check", "--log-file", "elsewhere"])

    def test_profiles_separated_and_old_player_directory_refused(self):
        (self.root / "player").mkdir()
        with self.assertRaises((ValueError, OSError)):
            trial.profile(self.root, "play", "unique")
        first = trial.profile(self.root, "check", "unique")
        second = trial.profile(self.root, "check", "unique")
        self.assertNotEqual(first, second)
        self.assertTrue(first.is_dir() and second.is_dir())

    def test_player_identity_is_required_on_reopen(self):
        first = trial.profile(self.root, "play", "first")
        self.assertEqual(first, trial.profile(self.root, "play", "first"))
        with self.assertRaises(ValueError):
            trial.profile(self.root, "play", "second")

    def test_scratch_env_rejects_inherited_paths(self):
        with patch.dict("os.environ", {"APPDATA": "old", "HOME": "old", "GODOT_ARGS": "unsafe"}):
            env = trial.environment(self.root)
        for name in ("APPDATA", "LOCALAPPDATA", "HOME", "TMP", "TEMP", "USERPROFILE"):
            self.assertEqual(env[name], str(self.root))
        self.assertNotIn("GODOT_ARGS", env)

    def test_exact_import_mapping(self):
        name = "assets/ok.png"
        good = ".godot/imported/ok.png-" + "a"*32 + ".ctex"
        def fixture(path):
            return f'path="res://{path}"\nsource_file="res://{name}"\n'
        self.assertEqual(build.import_target(name, fixture(good)), good)
        for path in ("../secret", good + ".bad", good.replace("ok.png", "other.png")):
            with self.assertRaises(ValueError):
                build.import_target(name, fixture(path))
        with self.assertRaises(ValueError):
            build.import_target(name, fixture(good)*2)

    def test_unaccepted_package_can_never_open_player(self):
        payload = self.root / "runtime"
        payload.mkdir()
        content = json.dumps({"files": {}, "schema": 36}).encode()
        (self.root / "manifest.json").write_bytes(content)
        with patch.object(trial, "STAMP", self.root.name), \
                patch.object(trial, "PIN", hashlib.sha256(content).hexdigest()), \
                patch.object(trial, "engine") as engine:
            with self.assertRaises((OSError, ValueError)):
                trial.launch(self.root, ["play"])
            self.assertFalse((self.root / "player").exists())
            engine.assert_not_called()

    def test_profile_rejects_linked_files_before_launch(self):
        profile = trial.profile(self.root, "play", "fixture")
        (self.root / "other").write_bytes(b"simulated")
        (profile / "linked").hardlink_to(self.root / "other")
        with self.assertRaises(ValueError):
            trial.profile(self.root, "play", "fixture")

    def test_no_engine_start_if_log_already_exists(self):
        exe = self.root / "dummy"
        exe.write_bytes(b"dummy")
        (self.root / "create.log").write_text("do not replace")
        with patch.object(trial, "ENGINE", trial.digest(exe)), patch("subprocess.run") as run:
            with self.assertRaisesRegex(ValueError, "old log"):
                trial.engine(exe, self.root, self.root, self.root, "create")
            run.assert_not_called()

    def test_bad_package_never_launches_engine(self):
        with patch("subprocess.run") as run:
            with self.assertRaises((OSError, ValueError)):
                trial.launch(self.root, ["play"])
            run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
