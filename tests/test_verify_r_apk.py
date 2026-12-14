"""R APK verification with memory-only archives. Never opens a key or runs a tool."""
from io import BytesIO
import hashlib
import struct
import unittest
from unittest.mock import patch
import zipfile

import verify_apk as check
from test_verify_preview_apk import BADGING, TREE, SIGNATURE, CERT, SHA, archive, fixture, library, source

CLI = ["--profile", "R", "--apk", "only-here.apk", "--sha256", SHA, "--cert-sha256", CERT]
BADGE = BADGING.replace("'8'", "'9'").replace("preview.1", "preview.2")
BACKUP = "    A: android:allowBackup(0x01010280)=(type 0x12)0x0"
XML = TREE.replace("  E: application", "  E: application\n" + BACKUP)
SPARSE = "assets/assets.sparsepck"
BOOT = "assets/_cl_"
BASELINES = {"assets/dexopt/baseline.prof": b"R profile", "assets/dexopt/baseline.profm": b"R profile metadata"}
LAUNCH = [b"--xr_mode_regular", b"--xr-mode", b"off", b"--fullscreen", b"--background_color", b"#000000"]
OLD_SHA = "e3f56b76ef0a91e1452662428b938653d9c468828cbed0dd0f29f4396561e648"
OLD_CERT = "667c02d2c046c7a9fccefb47bceec62db030b51e2fabd165e1c8343eecc13de1"


def arguments(flags):
    return struct.pack("<I", len(flags)) + b"".join(struct.pack("<I", len(s)) + s for s in flags)


def index(files):
    records = []
    for key, data in files.items():
        if not key.startswith("assets/") or key in (BOOT, SPARSE) or key in BASELINES:
            continue
        name = key[7:].encode()
        name += bytes(-len(name) % 4)
        records.append(struct.pack("<I", len(name)) + name +
                       struct.pack("<QQ16sI", 0, len(data), hashlib.md5(data).digest(), 0))
    return (struct.pack("<4s5I2Q64xI", b"GDPC", 4, 4, 7, 2, 6, 0, 104, len(records)) +
            b"".join(records))


def sample_source(path):
    # Different folders reuse grade labels (fine.png, rare.png ...), not runtime targets.
    if path.endswith(".import") and path[:-7] not in check.game.IMPORTS:
        uid = hashlib.sha256(path.encode()).hexdigest()[:16].encode()
        return source(path).replace(b"-001.", b"-" + uid + b".")
    return source(path)


def full_project():
    files = fixture()
    files.update(BASELINES)
    files["lib/arm64-v8a/libc++_shared.so"] = library()
    files["assets/data/waste_defs.json"] = check.game.source_bytes("data/waste_defs.json")
    for path in check.game.STAGES["O"]:
        files["assets/" + path + ".remap"] = f'path="res://{path}c"'.encode()
        files["assets/" + path + "c"] = b"GDSCtokens"
    for path in check.game.media_names():
        mapping = sample_source(path + ".import")
        key = mapping.decode().split('res://')[1].split('"')[0]
        files["assets/" + path + ".import"] = mapping
        files["assets/" + key] = b"GST2image" if key.endswith(".ctex") else b"RSCCresource"
    files[BOOT] = arguments(LAUNCH)
    files[SPARSE] = index(files)
    return files


def at(data, offset, change):
    return data[:offset] + change + data[offset + len(change):]


class RegisteredBuild(unittest.TestCase):
    def test_registered_release_pins(self):
        for pin in (check.R_SHA, check.R_CERT):
            self.assertRegex(pin or "", "^[0-9a-f]{64}$")
            self.assertNotIn(pin, (OLD_SHA, OLD_CERT, SHA, CERT))
        self.assertNotEqual(check.R_SHA, check.R_CERT)
        args = check.parse(CLI[:5] + [check.R_SHA.upper(), "--cert-sha256", check.R_CERT.upper()])
        self.assertEqual((args.sha256, args.cert_sha256), (check.R_SHA, check.R_CERT))
        for sha, cert in ((OLD_SHA, check.R_CERT), (check.R_SHA, OLD_CERT)):
            with self.subTest(sha=sha, cert=cert), self.assertRaises(SystemExit):
                check.parse(CLI[:5] + [sha, "--cert-sha256", cert])


class ReleaseVerification(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = full_project()
        cls.payload = archive(cls.files)

    def setUp(self):
        hashes = {n: hashlib.sha256(d).hexdigest() for n, d in BASELINES.items()}
        for guard in (patch.object(check.subprocess, "run", side_effect=AssertionError("real subprocess")),
                      patch.object(check.game, "ANDROID_BASELINES", hashes, create=True),
                      patch.multiple(check, R_SHA=SHA, R_CERT=CERT, create=True)):
            guard.start()
            self.addCleanup(guard.stop)

    def test_explicit_profile_and_pins(self):
        args = check.parse(CLI)
        self.assertEqual((args.profile, args.sha256, args.cert_sha256), ("R", SHA, CERT))
        self.assertEqual(check.PACKAGES["R"], ("com.zhaoyiben.scraplanet.preview", "9", "0.8.0-preview.2"))
        for pos in (2, 4, 6):
            with self.subTest(pos=pos), self.assertRaises(SystemExit):
                check.parse(CLI[:pos] + CLI[pos+2:])
        for sha, cert in ((OLD_SHA, OLD_CERT), (OLD_SHA, CERT), (SHA, OLD_CERT), (CERT, SHA)):
            with self.subTest(sha=sha, cert=cert), self.assertRaises(SystemExit):
                check.parse(CLI[:5] + [sha, "--cert-sha256", cert])

    def test_release_manifest_and_default_not_debuggable(self):
        check.manifest(BADGE, XML, "R")
        check.manifest(BADGE, XML.replace(BACKUP, BACKUP + "\n    A: android:debuggable=(type 0x12)0x0"), "R")
        for invalid in [BADGING, BADGE + "application-debuggable\n", BADGE.replace("'9'", "'8'"),
                        BADGE.replace("preview.2", "preview.1"), BADGE.replace("VIBRATE", "INTERNET"),
                        BADGE.replace("arm64-v8a", "x86"), BADGE.replace("24", "23"), BADGE.replace("36", "35")]:
            with self.subTest(badging=invalid), self.assertRaises(SystemExit):
                check.manifest(invalid, XML, "R")

    def test_reject_backup_debug_testonly_or_wrong_scope(self):
        for attr in ("debuggable", "testOnly", "allowBackup"):
            bad = f"    A: android:{attr}(0x0101000f)=(type 0x12)0xffffffff"
            with self.subTest(attr=attr), self.assertRaises(SystemExit):
                check.manifest(BADGE, XML.replace(BACKUP, BACKUP + "\n" + bad), "R")
        for invalid in (TREE, XML.replace(BACKUP, BACKUP.replace("0x0", "0x1")),
                        XML.replace(BACKUP, "    E: activity\n  " + BACKUP),
                        XML.replace(BACKUP, BACKUP + "\n" + BACKUP), XML.replace("MAIN", "VIEW"),
                        XML.replace("  E: application", '  E: uses-permission-sdk-23\n    A: android:name="INTERNET"\n  E: application')):
            with self.subTest(xml=invalid), self.assertRaises(SystemExit):
                check.manifest(BADGE, invalid, "R")

    def test_launcher_and_permissions_are_direct_names(self):
        for invalid in (
            XML.replace("E: activity-alias", "E: activity-alias\n      E: meta-data"),
            XML.replace("E: activity-alias", 'E: activity-alias\n      A: android:name="com.godot.game.GodotAppLauncher"'),
            XML.replace("E: action", "E: action\n          E: child"),
            XML.replace("E: uses-permission", "E: uses-permission\n    E: child"),
        ):
            with self.subTest(xml=invalid), self.assertRaises(SystemExit):
                check.manifest(BADGE, invalid, "R")

    def test_signature_chain_and_alignment(self):
        args = check.parse(CLI)
        with patch.object(check, "run", side_effect=[SIGNATURE, "", BADGE, XML]) as run:
            self.assertEqual(check.verify_tools(args), CERT)
        self.assertEqual(run.call_args_list[1].args[1:5], ("-c", "-P", "16", "4"))
        for invalid in (SIGNATURE.replace(CERT, OLD_CERT), SIGNATURE.replace("true", "false", 1),
                        SIGNATURE.replace("v3 ", "v3.1 "), SIGNATURE.replace("signers: 1", "signers: 2"),
                        SIGNATURE + f"Signer #2 certificate SHA-256 digest: {CERT}\n",
                        SIGNATURE.replace("Signer #1", "Signer #2")):
            with patch.object(check, "run", side_effect=[invalid, "", BADGE, XML]), self.assertRaises(SystemExit):
                check.verify_tools(args)

    def inspect(self, data):
        catalog = self.files["assets/data/waste_defs.json"]
        with patch.object(check.game, "source_bytes", side_effect=lambda n: catalog if n == "data/waste_defs.json" else sample_source(n)):
            return check.verify_archive(BytesIO(data), "R")

    def test_complete_real_name_graph(self):
        report = self.inspect(self.payload)
        for text in ("72 scripts", "674 media", "1536", "4 notices"):
            self.assertIn(text, report)
        with self.assertRaises(SystemExit):
            self.inspect(archive(fixture()))

    def test_changed_script_and_mismatched_index(self):
        key = "assets/core/sorting_routes.gdc"
        with self.assertRaisesRegex(SystemExit, "sparse"):
            self.inspect(archive({**self.files, key: b"GDSCchange"}))
        for missing in (key, SPARSE, BOOT, "assets/licenses/GODOT_THIRD_PARTY.txt"):
            files = self.files.copy()
            del files[missing]
            with self.subTest(missing=missing), self.assertRaises(SystemExit):
                self.inspect(archive(files))

    def test_foreign_file_with_consistent_index_is_not_accepted(self):
        files = self.files.copy()
        files["assets/core/unplanned.gdc"] = files.pop("assets/core/power_grid.gdc")
        files[SPARSE] = index(files)
        with self.assertRaisesRegex(SystemExit, "power_grid"):
            self.inspect(archive(files))

    def test_template_baselines_are_not_project_files(self):
        for path in BASELINES:
            missing = self.files.copy()
            del missing[path]
            for bad in (missing, {**self.files, path: b"replaced"}):
                with self.subTest(path=path), self.assertRaisesRegex(SystemExit, "baseline"):
                    self.inspect(archive(bad))
        with self.assertRaises(SystemExit):
            self.inspect(archive({**self.files, "assets/dexopt/extra.prof": b"not part of template"}))

    def test_command_line_is_exact(self):
        for bad in (arguments(LAUNCH + [b"--remote-debug"]), arguments(LAUNCH) + b"\0",
                    arguments(LAUNCH[:-1]), b"\xff" * 4):
            with self.subTest(value=bad[:12]), self.assertRaises(SystemExit):
                self.inspect(archive({**self.files, BOOT: bad}))

    def test_crc_and_abi_still_enforced(self):
        with self.assertRaises(SystemExit):
            self.inspect(self.payload.replace(b"Godot runtime cache", b"Godot runtime cachE"))
        missing = self.files.copy()
        del missing["lib/arm64-v8a/libc++_shared.so"]
        with self.assertRaises(SystemExit):
            self.inspect(archive(missing))
        for path, data in (("lib/x86/evil.so", library()), ("lib/arm64-v8a/libgodot_android.so", library(4096)),
                           ("lib/arm64-v8a/extra.so", library()), ("root.so", library()),
                           ("assets/private.jks", b"bad"), ("assets/.godot/editor/debug.cfg", b"bad")):
            with self.subTest(path=path), self.assertRaises(SystemExit):
                self.inspect(archive({**self.files, path: data}))

    def corrupt_index(self, cases):
        with zipfile.ZipFile(BytesIO(self.payload)) as z:
            for label, blob in cases:
                with self.subTest(case=label), self.assertRaises(SystemExit):
                    check.validate_sparse(z, blob)

    def test_sparse_header_lengths_and_trailing_bytes(self):
        blob = self.files[SPARSE]
        changes = [(f"offset_{p}", at(blob, p, b"\xff")) for p in (0, 4, 8, 12, 16, 20, 24, 32, 40, 103, 104)]
        self.corrupt_index(changes + [("short", blob[:103]), ("record", blob[:-1]), ("trailing", blob + b"\0")])

    def test_sparse_offsets_flags_md5_and_size(self):
        blob = self.files[SPARSE]
        pos = 112 + struct.unpack_from("<I", blob, 108)[0]
        self.corrupt_index([(p, at(blob, pos + p, bytes([blob[pos+p] ^ 1]))) for p in (0, 8, 16, 32)])

    def test_sparse_paths_padding_duplicates_and_bounds(self):
        blob = self.files[SPARSE]
        first = 108
        stop = first + 40 + struct.unpack_from("<I", blob, first)[0]
        stop2 = stop + 40 + struct.unpack_from("<I", blob, stop)[0]
        self.corrupt_index([
            ("duplicate", blob[:stop] + blob[first:stop] + blob[stop2:]),
            ("traversal", at(blob, 112, b"../")), ("invalid utf8", at(blob, 112, b"\xff")),
            ("null", at(blob, 112, b"\0")), ("too long", at(blob, 108, b"\xff"*4)),
            ("empty", at(blob, 108, bytes(4))), ("unaligned", at(blob, 108, struct.pack("<I", 13))),
            ("overpadded", at(blob, 108, struct.pack("<I", stop-first-36))[:stop-36] + bytes(4) + blob[stop-36:]),
        ])

    def test_unsafe_duplicate_and_encrypted_archive(self):
        for name in ("ASSETS/project.binary", "assets/../bad", "assets\\bad", "assets//bad", "E:bad", "a\x01b"):
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.inspect(archive({**self.files, name: b"bad"}))
        for filename in ("assets/extra", "assets/bad"):
            info = zipfile.ZipInfo(filename)
            info.external_attr = 0o120777 << 16
            with self.assertRaises(SystemExit):
                self.inspect(archive({**self.files, info: b"target"}))

    def test_zip_limits_before_inflate_or_sdk(self):
        data = self.payload
        directory = data.index(b"PK\x01\x02")
        for bad in (data + b"trailing", at(data, len(data)-12, b"\xff\xff"),
                    at(data, directory + 8, b"\x01"), at(data, directory + 24, struct.pack("<I", 40 << 20))):
            with patch.object(zipfile.ZipFile, "testzip", side_effect=AssertionError("inflated too early")), \
                    self.assertRaises(SystemExit):
                self.inspect(bad)
        with patch.object(check, "digest", return_value=SHA), \
                patch.object(check, "verify_archive", side_effect=SystemExit("preflight refused")), \
                patch.object(check, "verify_tools", side_effect=AssertionError("SDK ran before preflight")), \
                self.assertRaisesRegex(SystemExit, "preflight refused"):
            check.verify(check.parse(CLI))

    def test_total_size_limit_before_crc(self):
        data = self.payload
        p = data.index(b"PK\x01\x02")
        for i in range(10):
            data = at(data, p + 24, struct.pack("<I", 30 << 20))
            p = data.index(b"PK\x01\x02", p + 1)
        with patch.object(zipfile.ZipFile, "testzip", side_effect=AssertionError("inflated too early")), \
                self.assertRaises(SystemExit):
            self.inspect(data)

    def test_sha_checked_both_sides_of_tools(self):
        for sides in ([OLD_SHA], [SHA, OLD_SHA]):
            with patch.object(check, "digest", side_effect=sides), \
                    patch.object(check, "verify_archive", return_value="archive"), \
                    patch.object(check, "verify_tools", return_value=CERT) as sdk, self.assertRaises(SystemExit):
                check.verify(check.parse(CLI))
            self.assertEqual(sdk.call_count, len(sides) - 1)


if __name__ == "__main__":
    unittest.main()
