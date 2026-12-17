"""Independent fixtures for the offline release input check. No real save, SDK or APK."""
import contextlib
from hashlib import sha256
import io
import os
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch

import verify_candidate_source as check


def encode(files):
    return "".join(f"{sha256(data).hexdigest()}  {path}\n"
                   for path, data in sorted(files.items())).encode("utf-8")


class CandidateSource(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).absolute().parent)
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.manifest = self.root / "trusted.sha256"
        names = [
            "project.godot", "export_presets.cfg", "assets/fonts/OFL.txt",
            "licenses/GODOT_ENGINE.txt", "licenses/GODOT_THIRD_PARTY.txt",
            "licenses/FUSION_PIXEL_OFL.txt", "assets/ui/ok.png", "assets/x.png.import",
            "assets/x.wav", "assets/x.ttf", "assets/m.gdshader", "assets/m.gdshader.uid",
            "assets/theme.tres", "core/play.gd", "core/play.gd.uid", "ui/panel.tscn",
            "scenes/game/game.tscn", "systems/eco/habitat.gd", "data/modes.tres",
            "data/level_1.json", "data/level_2.json", "data/level_3.json", "data/buffs.json",
            "data/levels.json", "data/v0_1_test_map.json", "data/waste_defs.json",
        ]
        self.files = {name: f"{name}\r\n".encode() for name in names}
        for name, data in self.files.items():
            self.put(name, data)
        self.expected = encode(self.files)
        self.pin = sha256(self.expected).hexdigest()
        self.manifest.write_bytes(self.expected)

    def put(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def cli(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                rc = check.main(list(args), root=self.root)
            except SystemExit as exc:
                rc = exc.code
        return rc, out.getvalue() + err.getvalue()

    def verify(self, *extra):
        return self.cli("verify", "--sha256", self.pin, "--count", str(len(self.files)), *extra)

    def test_exact_release_filter_and_raw_digest(self):
        for name in ("docs/hidden.png", "assets/README.md", "assets/unused.gd",
                     "assets/x.PNG", "data/level_4.json", "data/secrets.json",
                     "data/test/levels.json", "scenes/art_review/unused.gd",
                     "licenses/unrelated.txt", "export_credentials.cfg", ".godot/tmp.tscn"):
            self.put(name, b"not an input")
        self.assertEqual(check.snapshot(self.root), self.expected)
        self.assertEqual(self.verify("--manifest", str(self.manifest))[0], 0)
        rc, text = self.verify()
        self.assertEqual(rc, 0)
        self.assertIn("SOURCE VERIFIED", text)
        self.assertIn("NOT RELEASE APPROVAL", text)

    def test_report_is_not_verification(self):
        before = {p for p in self.root.rglob("*")}
        rc, text = self.cli("report")
        self.assertEqual(rc, 0)
        self.assertIn("UNVERIFIED", text)
        self.assertIn(self.pin, text)
        self.assertNotIn("SOURCE VERIFIED", text)
        self.assertEqual(before, set(self.root.rglob("*")))

    def test_list_stdout_is_exact_bytes_diagnostics_are_separate(self):
        binary, messages = io.BytesIO(), io.StringIO()
        with io.TextIOWrapper(binary, encoding="utf8") as out:
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(messages):
                self.assertEqual(check.main(["report", "--list"], root=self.root), 0)
            self.assertEqual(binary.getvalue(), self.expected)
        self.assertIn("UNVERIFIED", messages.getvalue())

    def test_line_endings_are_raw_inputs_not_normalized_text(self):
        self.put("assets/x.png.import", self.files["assets/x.png.import"].replace(b"\r\n", b"\n"))
        rc, text = self.verify("--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("changed: assets/x.png.import", text)

    def test_hardlinked_source_is_not_a_frozen_input(self):
        os.link(self.root / "core/play.gd", self.root / "outside-copy")
        self.assertEqual(self.cli("report")[0], 1)

    def test_untrusted_manifest_must_not_be_a_path_source(self):
        with self.assertRaises(ValueError):
            check.parse_manifest(encode({"core/../../../other.gd": b""}))
        self.manifest.write_bytes(self.expected + self.expected)
        rc, text = self.cli("verify", "--sha256", sha256(self.manifest.read_bytes()).hexdigest(),
                            "--count", str(2 * len(self.files)), "--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("duplicate", text.lower())

    def test_requires_both_independent_values(self):
        for args in ((), ("verify",), ("verify", "--count", "26"),
                     ("verify", "--sha256", self.pin),
                     ("report", "--manifest", str(self.manifest)),
                     ("verify", "--manifest", str(self.manifest)),
                     ("verify", "--sha256", "0"*64, "--count", "26"),
                     ("verify", "--sha256", self.pin, "--count", "25"),
                     ("verify", "--sha256", self.pin + "\n", "--count", "26")):
            with self.subTest(args=args):
                self.assertNotEqual(self.cli(*args)[0], 0)

    def test_per_path_change_detected_even_for_same_length(self):
        self.put("core/play.gd", b"x" * len(self.files["core/play.gd"]))
        rc, text = self.verify("--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("changed: core/play.gd", text)
        self.assertEqual(self.verify()[0], 1)

    def test_moved_input_with_same_bytes_and_count(self):
        (self.root / "core/play.gd").rename(self.root / "core/other.gd")
        rc, text = self.verify("--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("missing: core/play.gd", text)
        self.assertIn("extra: core/other.gd", text)

    def test_matched_hidden_dev_file_is_an_extra_input_not_silently_skipped(self):
        self.put("core/.dev/probe.gd", b"")
        rc, text = self.verify("--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("extra: core/.dev/probe.gd", text)

    def test_mandatory_file_missing_even_on_report(self):
        (self.root / "licenses/GODOT_ENGINE.txt").unlink()
        self.assertEqual(self.cli("report")[0], 1)

    def test_missing_source_directory_is_not_silently_ignored(self):
        (self.root / "ui").rename(self.root / "ui2")
        self.assertEqual(self.cli("report")[0], 1)

    def test_canonical_format_rejects_bad_lines_and_path_aliases(self):
        lines = self.expected.splitlines(keepends=True)
        bad = [b"", self.expected[:-1], self.expected.replace(b"\n", b"\r\n"),
               b"\xef\xbb\xbf"+self.expected, self.expected + b"\n",
               b"".join(reversed(lines)), lines[0] * 2, b"\xff",
               b"A"*64 + b"  core/play.gd\n", b"a"*64 + b" core/play.gd\n",
               encode({"core/a.gd": b"", "core/A.gd": b""})]
        for name in ("../core/play.gd", "core/./a.gd", "/core/a.gd", "core//a.gd",
                     "core\\a.gd", "core/a:stream.gd", "core/x..y.gd", "core/a /x.gd",
                     "core/con.gd", "core/a\x00.gd", "core/a\nb.gd", "docs/a.gd",
                     "core/e\u0301.gd", "core/.. /a.gd", "core/a./x.gd"):
            bad.append(encode({name: b"bad"}))
        for raw in bad:
            with self.subTest(sample=raw[:90]), self.assertRaises(ValueError):
                check.parse_manifest(raw)

    def test_tampered_manifest_cannot_replace_trusted_pin(self):
        self.put("data/buffs.json", b"changed")
        self.manifest.write_bytes(encode({**self.files, "data/buffs.json": b"changed"}))
        rc, text = self.verify("--manifest", str(self.manifest))
        self.assertEqual(rc, 1)
        self.assertIn("manifest", text.lower())

    def test_missing_manifest(self):
        self.assertEqual(self.verify("--manifest", str(self.root / "absent"))[0], 1)

    def test_reparse_points_rejected_even_on_platform_without_symlink_privileges(self):
        for target in (self.root, self.root / "scenes", self.root / "assets/ui",
                       self.root / "core/play.gd", self.manifest):
            original = Path.lstat

            def injected(path):
                result = original(path)
                if path == target:
                    result = unittest.mock.Mock(wraps=result, st_mode=result.st_mode,
                                                st_file_attributes=stat.FILE_ATTRIBUTE_REPARSE_POINT)
                return result

            with self.subTest(target=target), patch.object(Path, "lstat", injected):
                rc, text = self.verify("--manifest", str(self.manifest))
                self.assertEqual(rc, 1)
                self.assertIn("link", text.lower())


if __name__ == "__main__":
    unittest.main()
