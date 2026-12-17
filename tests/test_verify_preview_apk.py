"""Pure fixture tests: never start Java, an SDK tool, an emulator, or a device."""
import hashlib
from io import BytesIO
import json
import struct
from pathlib import Path
import unittest
from unittest.mock import patch
import zipfile

import verify_apk as check


CERT = "31" * 32
SHA = "af" * 32
PREVIEW = ["--profile", "preview", "--apk", "candidate.apk", "--sha256", SHA, "--cert-sha256", CERT]
SIGNATURE = f"""Verifies
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Number of signers: 1
Signer #1 certificate SHA-256 digest: {CERT}
"""
BADGING = """package: name='com.zhaoyiben.scraplanet.preview' versionCode='8' versionName='0.8.0-preview.1'
sdkVersion:'24'
targetSdkVersion:'36'
uses-permission: name='android.permission.VIBRATE'
native-code: 'arm64-v8a'
"""
TREE = """E: manifest
  E: uses-permission (line=10)
    A: android:name(0x01010003)="android.permission.VIBRATE"
  E: application
    E: activity-alias
      A: android:name(0x01010003)="com.godot.game.GodotAppLauncher"
      E: intent-filter
        E: action
          A: android:name(0x01010003)="android.intent.action.MAIN"
        E: category
          A: android:name(0x01010003)="android.intent.category.LAUNCHER"
"""
LEVELS = json.dumps({"levels": [{"id": n} for n in range(1, 21)]}).encode()


def source(name):
    if name == "scenes/game/save_slots.gd":
        return b'preload("res://assets/release/title_landscape.png")'
    if name.endswith(".import"):
        extension = {".ttf": ".fontdata", ".png": ".ctex", ".wav": ".sample"}[Path(name[:-7]).suffix]
        return f'path="res://.godot/imported/{Path(name[:-7]).name}-001{extension}"'.encode()
    return LEVELS if name == "data/levels.json" else b"fixture text"


def archive(files):
    stream = BytesIO()
    with zipfile.ZipFile(stream, "w") as writer:
        for name, contents in files.items():
            writer.writestr(name, contents)
    return stream.getvalue()


def library(alignment=16384):
    # Minimal ELF64 header with one loadable program segment.
    binary = bytearray(120)
    binary[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<H", binary, 18, 183)
    struct.pack_into("<Q", binary, 32, 64)
    struct.pack_into("<HH", binary, 54, 56, 1)
    struct.pack_into("<I", binary, 64, 1)
    struct.pack_into("<Q", binary, 112, alignment)
    return bytes(binary)


def fixture():
    files = {
        "AndroidManifest.xml": b"binary xml", "classes.dex": b"dex\n",
        "lib/arm64-v8a/libgodot_android.so": library(),
        "META-INF/com/android/build/gradle/app-metadata.properties": b"appMetadataVersion=1.1",
        "assets/project.binary": b"ECFGres://scenes/game/game.tscn",
        "assets/data/levels.json": LEVELS,
        "assets/.godot/uid_cache.bin": b"Godot runtime cache",
        "assets/.godot/global_script_class_cache.cfg": b"Godot runtime classes",
    }
    for name in check.game.CONFIGS + check.game.NOTICES + check.game.RAW:
        files["assets/" + name] = source(name)
    for name in check.game.BINARY_RESOURCES:
        suffix = ".scn" if name.endswith(".tscn") else ".res"
        target = ".godot/exported/1/export-123-" + Path(name).stem + suffix
        files["assets/" + name + ".remap"] = f'[remap]\npath="res://{target}"'.encode()
        files["assets/" + target] = b"RSCCgame"
    for name in check.game.SCRIPTS:
        files["assets/" + name + "c"] = b"GDSCtokens"
        files["assets/" + name + ".remap"] = f'[remap]\npath="res://{name}c"'.encode()
    for name in check.game.IMPORTS:
        suffix = {".ttf": ".fontdata", ".png": ".ctex", ".wav": ".sample"}[Path(name).suffix]
        target = ".godot/imported/" + name.split("/")[-1] + "-001" + suffix
        files["assets/" + name + ".import"] = f'[remap]\npath="res://{target}"'.encode()
        files["assets/" + target] = b"GST2texture" if suffix == ".ctex" else b"RSCCresource"
    return files


class PreviewVerification(unittest.TestCase):
    def setUp(self):
        no_process = patch.object(check.subprocess, "run", side_effect=AssertionError("real subprocess"))
        no_process.start()
        self.addCleanup(no_process.stop)

    def rejected(self, function, *args):
        with self.assertRaises(SystemExit) as exc:
            function(*args)
        self.assertNotEqual(exc.exception.code, 0)

    def test_legacy_defaults_and_pinned_profile(self):
        args = check.parse([])
        self.assertEqual(args.profile, "legacy")
        self.assertEqual(args.apk, check.ROOT / "build/scrap-planet-v043.apk")
        self.assertEqual(args.sha256, "48b77908625d02c7a171542bb24435c9628349cb025edbaf12a54bf46594b500")
        self.assertEqual(check.parse(["--profile", "legacy", "--apk", "other.apk"]).apk, Path("other.apk"))
        self.rejected(check.parse, ["--profile", "legacy", "--sha256", SHA])

    def test_requires_independent_pins(self):
        for i in [2, 4, 6]:
            self.rejected(check.parse, PREVIEW[:i] + PREVIEW[i + 2:])
        for i in [5, 7]:
            for invalid in ["fff", "y" * 64, CERT + "00"]:
                argv = PREVIEW.copy()
                argv[i] = invalid
                self.rejected(check.parse, argv)

    def test_hash_mismatch_stops_before_tools(self):
        with patch.object(check, "digest", return_value="ee" * 32):
            self.rejected(check.verify, check.parse(PREVIEW))

    def test_offline_tool_invocation(self):
        with patch.object(check, "run", side_effect=[SIGNATURE, "", BADGING, TREE]) as run:
            check.verify_tools(check.parse(PREVIEW))
        calls = [[str(x) for x in call.args] for call in run.call_args_list]
        self.assertEqual(len(calls), 4)
        self.assertIn("--print-certs", calls[0])
        self.assertIn("verify", calls[0])
        self.assertEqual(calls[1][1:5], ["-c", "-P", "16", "4"])
        self.assertEqual(calls[2][1:3], ["dump", "badging"])
        self.assertEqual(calls[3][1:3], ["dump", "xmltree"])
        self.assertTrue(all(call.count("candidate.apk") == 1 for call in calls))

    def test_bad_signatures(self):
        for invalid in [SIGNATURE.replace("true", "false", 1), SIGNATURE.replace("v3 ", "v3.1 "),
                        SIGNATURE.replace(CERT, SHA), SIGNATURE.replace("signers: 1", "signers: 2"), ""]:
            with patch.object(check, "run", side_effect=[invalid, "", BADGING, TREE]):
                self.rejected(check.verify_tools, check.parse(PREVIEW))

    def test_alignment_failure_not_ignored(self):
        with patch.object(check, "run", side_effect=[SIGNATURE, SystemExit("unaligned")]):
            self.rejected(check.verify_tools, check.parse(PREVIEW))

    def test_old_build_or_wrong_manifest(self):
        for old, new in [(".preview'", "'"), ("'8'", "'7'"), ("0.8.0-preview.1", "0.4.3"),
                         ("'24'", "'23'"), ("'36'", "'35'"), ("'arm64-v8a'", "'arm64-v8a' 'x86_64'"),
                         ("VIBRATE", "INTERNET"), ("VIBRATE'", "VIBRATE'\nuses-permission-sdk-23: name='CAMERA'")]:
            with self.subTest(field=old):
                self.rejected(check.manifest, BADGING.replace(old, new), TREE, "preview")
        self.rejected(check.manifest, BADGING, TREE, "legacy")

    def test_xml_permission_and_launcher_scope(self):
        extra = TREE.replace("  E: application", '  E: uses-permission-sdk-23\n    A: android:name="INTERNET"\n  E: application')
        split = TREE.replace("        E: category", "      E: intent-filter\n        E: category")
        for invalid in [extra, split, TREE.replace("GodotAppLauncher", "Other"), TREE.replace("MAIN", "VIEW")]:
            self.rejected(check.manifest, BADGING, invalid, "preview")

    def inspect(self, data):
        with patch.object(check.game, "source_bytes", side_effect=source), \
                patch.object(check.game, "media_names", return_value=check.game.IMPORTS):
            return check.verify_archive(BytesIO(data), "preview")

    def test_complete_resources_and_runtime_cache(self):
        report = self.inspect(archive(fixture()))
        self.assertIn("20", report)
        self.assertIn("1/2 release images without literal paths", report)
        self.assertIn("core/renewable_refineries.gd", check.game.SCRIPTS)
        self.assertIn("systems/progress/offline_settlement.gd", check.game.SCRIPTS)
        self.assertIn("systems/world/test_map.gd", check.game.SCRIPTS)

    def test_missing_gameplay_script_or_notice(self):
        for name in ["core/renewable_refineries.gdc", "scenes/game/refinery_panel.gdc",
                     "systems/eco/fiber_harvesters.gd.remap", "project.binary", *check.game.NOTICES]:
            files = fixture()
            del files["assets/" + name]
            self.rejected(self.inspect, archive(files))

    def test_wrong_game_data_or_build_inputs(self):
        for name in ["data/levels.json", "data/waste_defs.json", "licenses/FUSION_PIXEL_OFL.txt",
                     "scenes/game/game.gdc", "scenes/game/game.gd.remap", "scenes/game/game.tscn.remap",
                     "assets/industry/renewable_refiner.png.import"]:
            self.rejected(self.inspect, archive({**fixture(), "assets/" + name: b"old"}))

    def test_missing_imported_bytes_or_broken_native_abi(self):
        for suffix in [".ctex", ".fontdata", ".scn", ".so"]:
            files = fixture()
            del files[next(name for name in files if name.endswith(suffix))]
            self.rejected(self.inspect, archive(files))
        for name in ["lib/x86/libother.so", "lib/arm64-v8a/libgodot_android.so"]:
            self.rejected(self.inspect, archive({**fixture(), name: b"wrong ABI"}))

        wrong = fixture()
        path = next(name for name in wrong if name.endswith("renewable_refiner.png.import"))
        old = next(name for name in wrong if "renewable_refiner.png-" in name)
        wrong[old.replace("-001", "-002")] = wrong.pop(old)
        wrong[path] = wrong[path].replace(b"-001", b"-002")
        self.rejected(self.inspect, archive(wrong))

    def test_native_pages_and_import_targets(self):
        for name, blob in [("lib/arm64-v8a/libgodot_android.so", library(4096)),
                           ("assets/assets/audio/pickup.wav.import", b"no sample"),
                           ("assets/assets/fonts/fusion-pixel-12px-zh_hans.ttf.import", b"no font")]:
            self.rejected(self.inspect, archive({**fixture(), name: blob}))

    def test_unsafe_or_unintended_assets(self):
        for name in ["ASSETS/private.txt", "assets/tests/test_core.gdc", "assets/docs/readme.md", "assets/.godot/editor/debug.cfg",
                     "assets/.godot/imported/stale.md5", "assets/.git/config", "assets/../save.json",
                     "assets/nested/old.APK", "assets/nested/private.KEY", "assets/scenes/art_review/demo.gdc",
                     "assets/data/export_credentials.cfg", "assets/export_presets.cfg", "debug.jks",
                     "assets/cache/preview.png", "assets/data/slot_1.json", "assets/.godot/local_cache.bin",
                     "assets/.godot/exported/1/export-0000-test_secret.scn", "assets/scenes/game/test_scene.gdc", "assets/.env", "assets\\tests\\x.gd",
                     "assets/CORE/INDUSTRY.GDC", "assets/source.PY", "assets/build/old.zip"]:
            with self.subTest(name=name):
                self.rejected(self.inspect, archive({**fixture(), name: b"unexpected"}))

    def test_legacy_is_not_a_preview(self):
        legacy = BADGING.replace(".preview'", "'").replace("'8'", "'7'").replace("0.8.0-preview.1", "0.4.3")
        check.manifest(legacy, TREE, "legacy")
        files = fixture()
        for name in check.game.NOTICES:
            del files["assets/" + name]
        del files["assets/core/renewable_refineries.gdc"]
        self.assertIn("0.4.3", check.verify_archive(BytesIO(archive(files)), "legacy"))
        self.rejected(self.inspect, archive(files))

    def test_crc_failure(self):
        data = archive(fixture()).replace(b"Godot runtime cache", b"Godot runtime cachE")
        self.rejected(self.inspect, data)

    def test_valid_hash_must_remain_stable(self):
        data = archive(fixture())
        sha = hashlib.sha256(data).hexdigest()
        args = check.parse(PREVIEW[:5] + [sha] + PREVIEW[6:])
        with patch.object(check, "digest", side_effect=[sha, SHA]), patch.object(check, "verify_tools"), \
                patch.object(check, "verify_archive", return_value="valid"):
            self.rejected(check.verify, args)


if __name__ == "__main__":
    unittest.main()
