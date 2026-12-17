"""Read-only local preview asset gate. No arguments: isolated in-memory tests.

Use: python -B tests/test_local_preview_assets.py --apk FILE.apk --sha256 EXPECTED
No device, SDK, signing tools, network or file extraction. Not a publication clearance.
"""
import argparse
from contextlib import redirect_stdout
import hashlib
from io import BytesIO, StringIO
from pathlib import Path
import re
import struct
import sys
import unittest
from unittest.mock import patch
import zipfile

sys.dont_write_bytecode = True
import verify_asset_provenance as provenance
import verify_game_data as game
import verify_apk as apk


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


# Godot 4.7.2-stable android_release.apk, arm64-v8a with no themed_icon.xml.
# Pin 114 shell paths (including both dexopt entries) and 93 fixed members.
TEMPLATE = {
    "paths": "1c59adba7c59e05847a5cfa5f31d62c84f89d5fdff81395ca551673e3bd1414b",
    "fixed": "40ca6388c18a4ab28db9aac2da384050c5db3712eb28edc0997396e096364e8c",
}
LIMIT = 192 << 20


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify_sources():
    # Keep the existing source preflight and its separate publication refusal intact.
    with redirect_stdout(StringIO()):
        unresolved = provenance.verify()
    require(unresolved == 673 and len(game.NOTICES) == 4, "Source review changed; repeat the gate review")
    return unresolved


def check_shell(z):
    # The Android resource table, manifest and launcher/splash images can be
    # rewritten by Godot. Pin their names as well as all other shell file names.
    names = sorted(n for n in z.namelist() if not n.startswith("assets/") or n.startswith("assets/dexopt/"))
    require(sha(("\n".join(names) + "\n").encode()) == TEMPLATE["paths"],
            "Unexpected file outside Godot assets or missing Android template file")
    dynamic = {"AndroidManifest.xml", "resources.arsc", "res/drawable/splash_icon.webp"}
    launcher = re.compile(r"res/mipmap(?:-[a-z]+-v4)?/icon(?:_background|_foreground)?\.webp")
    fixed = [sha(z.read(n)) + "  " + n for n in names if n not in dynamic and not launcher.fullmatch(n)]
    require(sha(("\n".join(fixed) + "\n").encode()) == TEMPLATE["fixed"],
            "Unchanged Android template member differs")
    require(not z.comment and all(not row.comment and not row.is_dir() for row in z.infolist()),
            "Unexpected archive comment or directory entry")


def check_imports(z):
    # The shared game-data verifier matches each import to source, validates the
    # compiled targets and rejects extra project assets. Also enforce a bijection.
    names = {"assets/" + n + ".import" for n in game.media_names()}
    require(names == {n for n in z.namelist() if n.endswith(".import")}, "Incomplete import set")
    targets = set()
    for name in names:
        matches = re.findall(r'^path(?:\.[\w.]+)?="res://(\.godot/imported/[^"]+)"',
                             z.read(name).decode("utf-8"), re.M)
        require(len(matches) == 1, "Missing or ambiguous media mapping")
        targets.add("assets/" + matches[0])
    compiled = {n for n in z.namelist() if n.startswith("assets/.godot/imported/")}
    require(len(targets) == 674 and targets == compiled, "Expected 674 distinct media with no orphan imports")


def inspect_preview(blob, expected):
    require(len(blob) <= LIMIT and sha(blob) == expected, "APK SHA-256 or size mismatch")
    stream = BytesIO(blob)
    apk.bounded_directory(stream)
    with zipfile.ZipFile(stream) as z:
        game.check_entries(z, apk=True)
        check_shell(z)
        receipts = {}
        for name in game.NOTICES:
            key = "assets/" + name
            require(key in z.NameToInfo, "Missing notice: " + name)
            receipts[key] = sha(z.read(key))
            require(receipts[key] == sha(game.source_bytes(name)), "Notice bytes differ: " + name)
        apk.verify_release_resources(z)
        check_imports(z)
        return receipts


def check_file(path, expected):
    require(path.suffix.lower() == ".apk" and re.fullmatch(r"[a-f0-9]{64}", expected),
            "An explicit APK and its expected SHA-256 are required")
    require(expected == apk.R_SHA, "Expected the approved R artifact digest")
    require(not str(path).startswith(("\\\\", "//")) and not path.is_symlink() and path.is_file()
            and path.stat().st_size <= LIMIT, "Expected a regular local preview APK")
    unresolved = verify_sources()
    # Read a single bounded snapshot; do not extract, execute or modify the input.
    with path.open("rb") as stream:
        receipts = inspect_preview(stream.read(LIMIT + 1), expected)
    print("LOCAL ASSET CHECK PASS: 674 media; 4 notices; SHA-256", expected)
    for name, digest in receipts.items():
        print(digest, name)
    print(f"PUBLICATION BLOCKED: {unresolved} unresolved PNG/WAV files; local asset check only.")


class AssetChecks(unittest.TestCase):
    """No APK dependency. Real source maps and notices; runtime binaries are stand-ins."""
    @classmethod
    def setUpClass(cls):
        verify_sources()
        files = {
            "AndroidManifest.xml": b"xml", "resources.arsc": b"table", "classes.dex": b"dex",
            "lib/arm64-v8a/libgodot_android.so": b"template", "lib/arm64-v8a/libc++_shared.so": b"runtime",
            "assets/project.binary": b"ECFGres://scenes/game/game.tscn",
            "assets/.godot/uid_cache.bin": b"uids",
            "assets/.godot/global_script_class_cache.cfg": b"classes",
        }
        for name in game.NOTICES + game.CONFIGS + game.RAW:
            files["assets/" + name] = game.source_bytes(name)
        for name in game.STAGES["O"]:
            files["assets/" + name + ".remap"] = f'path="res://{name}c"'.encode()
            files["assets/" + name + "c"] = b"GDSCtest"
        for name in game.BINARY_RESOURCES:
            suffix = ".scn" if name.endswith(".tscn") else ".res"
            target = ".godot/exported/1/" + Path(name).stem + suffix
            files["assets/" + name + ".remap"] = f'path="res://{target}"'.encode()
            files["assets/" + target] = b"RSCCtest"
        for name in game.media_names():
            body = game.source_bytes(name + ".import")
            files["assets/" + name + ".import"] = body
            target = re.search(rb'^path="res://([^"]+)"', body, re.M)[1].decode()
            files["assets/" + target] = b"GST2test" if target.endswith(".ctex") else b"RSRCtest"
        # Reconstruct the sparse index, never reuse the real APK as the fixture.
        entries = [(n[7:], data) for n, data in files.items() if n.startswith("assets/")]
        index = bytearray(struct.pack("<4s5I2Q64xI", b"GDPC", 4, 4, 7, 2, 6, 0, 104, len(entries)))
        for key, body in entries:
            path = key.encode()
            size = (len(path) + 3) & ~3
            index += struct.pack("<I", size) + path.ljust(size, b"\0")
            index += struct.pack("<QQ16sI", 0, len(body), hashlib.md5(body, usedforsecurity=False).digest(), 0)
        files["assets/assets.sparsepck"] = bytes(index)
        flags = (b"--xr_mode_regular", b"--xr-mode", b"off", b"--fullscreen", b"--background_color", b"#000000")
        args = b"".join(struct.pack("<I", len(f)) + f for f in flags)
        files["assets/_cl_"] = struct.pack("<I", len(flags)) + args
        cls.baselines = {}
        for name in game.ANDROID_BASELINES:
            files[name] = b"fixture:" + name.encode()
            cls.baselines[name] = sha(files[name])
        cls.files = files

    @staticmethod
    def pack(files):
        buf = BytesIO()
        with zipfile.ZipFile(buf, "w") as writer:
            for name, body in files.items():
                writer.writestr(name, body)
        return buf.getvalue()

    def audit(self, files, digest=None):
        blob = self.pack(files)
        # Replace only the Android template fingerprints for these synthetic binaries.
        with patch.dict(TEMPLATE, self.fixture_pins(), clear=True):
            with patch.object(game, "ANDROID_BASELINES", self.baselines):
                return inspect_preview(blob, digest or sha(blob))

    def fixture_pins(self):
        names = sorted(n for n in self.files if not n.startswith("assets/") or n in self.baselines)
        fixed = [sha(self.files[n]) + "  " + n for n in names if n not in ("AndroidManifest.xml", "resources.arsc")]
        return {"paths": sha(("\n".join(names) + "\n").encode()),
                "fixed": sha(("\n".join(fixed) + "\n").encode())}

    def reject(self, changes):
        files = dict(self.files)
        for name, data in changes.items():
            if data is None:
                files.pop(name)
            else:
                files[name] = data
        with self.assertRaises((ValueError, SystemExit)):
            self.audit(files)

    def test_complete(self):
        digests = self.audit(self.files)
        self.assertEqual(len(digests), 4)
        for name in game.NOTICES:
            self.assertEqual(digests["assets/" + name], sha(game.source_bytes(name)))

    def test_wrong_digest(self):
        with self.assertRaises(ValueError):
            self.audit(self.files, "00" * 32)

    def test_each_notice_is_mandatory(self):
        for name in game.NOTICES:
            with self.subTest(name=name):
                self.reject({"assets/" + name: None})

    def test_license_bytes_not_just_filenames(self):
        for name in game.NOTICES:
            with self.subTest(name=name):
                self.reject({"assets/" + name: game.source_bytes(name) + b"\n"})

    def test_ambient_audio_even_if_unused(self):
        self.reject({"assets/assets/audio/ambient_wind.wav.import": None})

    def test_mapped_target_needed(self):
        self.reject({next(n for n in self.files if n.endswith(".fontdata")): None})

    def test_redirected_sprite(self):
        self.reject({"assets/assets/flora/coastal_kelp_growth.png.import":
                     self.files["assets/assets/flora/fiber_grass_growth.png.import"]})

    def test_orphan_cache_and_preview_files(self):
        for name in ("assets/.godot/imported/unused.ctex", "assets/docs/sample.png",
                     "assets/scenes/art_review/demo.gdc", "assets/.godot/editor/layout.cfg"):
            with self.subTest(name=name):
                self.reject({name: b"extra"})

    def test_fixture_save_and_private_signing_material(self):
        for name in ("assets/tests/fixture.gdc", "assets/slot_2/save_v1.json", "res/raw/preview.jks",
                     "assets/export_credentials.cfg", "credentials.properties"):
            with self.subTest(name=name):
                self.reject({name: b"not-a-real-secret"})

    def test_case_alias_and_parent_path(self):
        for name in ("ASSETS/PROJECT.BINARY", "assets/../outside", "assets\\other"):
            with self.subTest(name=name):
                self.reject({name: b"extra"})

    def test_android_shell_change(self):
        self.reject({"classes.dex": b"modified"})
        self.reject({"assets/dexopt/baseline.profm": b"modified"})
        self.reject({"assets/_cl_": b"extra"})
        self.reject({"assets/assets.sparsepck": self.files["assets/assets.sparsepck"] + b"extra"})

    def test_current_scripts_not_older_pack(self):
        self.reject({"assets/scenes/game/sorting_panel.gdc": None})


def main():
    if len(sys.argv) == 1:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(AssetChecks)
        return int(not unittest.TextTestRunner().run(suite).wasSuccessful())
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--sha256", type=str.lower, required=True)
    args = parser.parse_args()
    try:
        check_file(args.apk, args.sha256)
    except game.INVALID_ARCHIVE + (OSError, struct.error, SystemExit) as exc:
        print("LOCAL ASSET CHECK FAILED:", exc, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
