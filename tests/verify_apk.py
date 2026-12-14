"""Offline APK verification. No build, key access, ADB, network or installation.

Historical V0.4.3: python tests/verify_apk.py [--profile legacy] [--apk PATH]
Separate preview: python tests/verify_apk.py --profile preview --apk PATH
    --sha256 EXPECTED_APK_SHA256 --cert-sha256 EXPECTED_SIGNER_CERT_SHA256
Supply pins independently from the approved build record, not from an untrusted APK.
Non-debug preview R: same explicit arguments with --profile R and the two
approved release-record pins. No support for upgrading an earlier debug build.
All profiles use --sdk SDK_ROOT (or ANDROID_HOME) and JAVA_HOME or java on PATH.
"""
import argparse
from contextlib import nullcontext
import hashlib
import os
from pathlib import Path
import re
import struct
import subprocess
import zipfile

import verify_game_data as game
from verify_game_data import ROOT, LEGACY_SCRIPTS, SCENE, digest, require

LEGACY_SHA = "48b77908625d02c7a171542bb24435c9628349cb025edbaf12a54bf46594b500"  # V043_ACCEPTANCE
# This independently verified local preview is a separate application, not a Play release.
R_SHA = "1893bb28cbeeb1f45c9a80b7d3df5f242601fb81e13172e2447a1561ad0ff355"
R_CERT = "a829e2495103685a8a98364b86bd8377e6b691df6d1f19ce73a87a715e5cb533"
PACKAGES = {
    "legacy": ("com.zhaoyiben.scraplanet", "7", "0.4.3"),
    "preview": ("com.zhaoyiben.scraplanet.preview", "8", "0.8.0-preview.1"),
    "R": ("com.zhaoyiben.scraplanet.preview", "9", "0.8.0-preview.2"),
}
PERMISSION = "android.permission.VIBRATE"
LAUNCHER = "com.godot.game.GodotAppLauncher"

def parse(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
                                     allow_abbrev=False)
    parser.add_argument("--profile", choices=PACKAGES, default="legacy")
    parser.add_argument("--apk", type=Path)
    parser.add_argument("--sdk", type=Path, default=os.getenv("ANDROID_HOME") or
                        os.getenv("ANDROID_SDK_ROOT") or Path.home() / "AppData/Local/Android/Sdk")
    parser.add_argument("--sha256", type=str.lower)
    parser.add_argument("--cert-sha256", type=str.lower)
    args = parser.parse_args(argv)
    if args.profile == "legacy":
        args.apk = args.apk or ROOT / "build/scrap-planet-v043.apk"
        require(args.sha256 in (None, LEGACY_SHA), "Legacy digest differs from V043_ACCEPTANCE")
        args.sha256 = LEGACY_SHA
    else:
        require(args.apk and args.sha256 and args.cert_sha256,
                "Preview needs --apk, --sha256 and --cert-sha256; it is NOT an in-place upgrade")
    for pin in (args.sha256, args.cert_sha256):
        require(pin is None or re.fullmatch("[0-9a-f]{64}", pin), "Expected a 64-digit SHA-256 hex digest")
    require(args.apk.suffix.lower() == ".apk", "Expected an APK")
    if args.profile == "R":
        require((args.sha256, args.cert_sha256) == (R_SHA, R_CERT), "Expected both approved R fingerprints")
    return args


def run(*cmd):
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False, timeout=120)
    text = result.stdout.decode("utf-8", errors="replace")
    require(result.returncode == 0, text or f"{cmd[0]} failed")
    return text


def elements(tree, tag):
    """Yield one indented aapt element at a time; don't join unrelated intent filters."""
    lines = tree.splitlines()
    for i, line in enumerate(lines):
        match = re.match(r"^(\s*)E: (" + tag + r")(?:\s|$)", line)
        if match:
            start = len(match[1])
            j = i + 1
            while j < len(lines) and (not lines[j].strip() or len(lines[j]) - len(lines[j].lstrip()) > start):
                j += 1
            yield "\n".join(lines[i:j])


def attributes(element):
    """aapt prints the element's attributes before any child elements."""
    result = []
    for line in element.splitlines()[1:]:
        if line.lstrip().startswith("E: "):
            break
        result.append(line.strip())
    return result


def attr_name(element):
    fields = [line for line in attributes(element) if re.match(r"A: android:name\b", line)]
    if len(fields) != 1:
        return None
    match = re.match(r'A: android:name(?:\([^)]*\))?="([^"]+)"', fields[0])
    return match[1] if match else None


def application_flags(badging, tree):
    """Only direct application attributes count. Android's omitted debug flag defaults to false."""
    apps = list(elements(tree, "application"))
    require(len(apps) == 1 and not re.search(r"(?m)^\s*application-debuggable\b", badging),
            "Expected one non-debuggable application")
    attrs = attributes(apps[0])
    for name in ("allowBackup", "debuggable", "testOnly"):
        pattern = rf"A: android:{name}\b"
        values = [line for line in attrs if re.match(pattern, line)]
        if not values and name != "allowBackup":
            continue
        require(len(values) == 1 and re.fullmatch(pattern + r"(?:\(0x[\da-f]+\))?=\(type 0x12\)0x0+", values[0]),
                f"Expected explicit false for {name}")


def manifest(badging, tree, profile):
    if profile == "R":
        application_flags(badging, tree)
    package, code, version = PACKAGES[profile]
    expected = f"package: name='{package}' versionCode='{code}' versionName='{version}'"
    lines = badging.splitlines()
    packages = [line for line in lines if line.startswith("package:")]
    require(len(packages) == 1 and packages[0].startswith(expected), f"Expected {expected}")
    for field in ("sdkVersion:'24'", "targetSdkVersion:'36'", "native-code: 'arm64-v8a'"):
        prefix = field.split(":")[0] + ":"
        require([line.strip() for line in lines if line.startswith(prefix)] == [field], f"Expected {field}")
    perms = [line for line in lines if line.startswith("uses-permission")]
    xml_perms = [attr_name(item) for item in elements(tree, r"uses-permission\S*")]
    require(len(perms) == 1 and perms[0].startswith(f"uses-permission: name='{PERMISSION}'")
            and xml_perms == [PERMISSION], f"Unexpected permissions: {perms}, {xml_perms}")
    launchers = [item for item in elements(tree, "activity(?:-alias)?") if attr_name(item) == LAUNCHER]
    require(len(launchers) == 1, "Missing or ambiguous Godot launcher")
    for intent in elements(launchers[0], "intent-filter"):
        if ("android.intent.action.MAIN" in map(attr_name, elements(intent, "action"))
                and "android.intent.category.LAUNCHER" in map(attr_name, elements(intent, "category"))):
            return
    raise SystemExit("Missing MAIN/LAUNCHER filter on Godot launcher")


def verify_tools(args):
    bt = args.sdk / "build-tools/36.0.0"
    ext = ".exe" if os.name == "nt" else ""
    java = Path(os.environ["JAVA_HOME"]) / "bin" / ("java" + ext) if os.getenv("JAVA_HOME") else "java"
    signature = run(java, "-jar", bt / "lib/apksigner.jar", "verify", "--verbose", "--print-certs", args.apk)
    lines = signature.splitlines()
    for scheme in ("v2", "v3"):
        rows = [line for line in lines if line.startswith(f"Verified using {scheme} ")]
        require(len(rows) == 1 and rows[0].endswith(": true"), f"Missing {scheme} signature")
    certs = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})\s*$", signature, re.M)
    counts = [line for line in lines if line.startswith("Number of signers:")]
    signer_rows = [line for line in lines if re.match(r"^Signer #\d+ certificate(?: #\d+)? SHA-256 digest:", line)]
    require(counts == ["Number of signers: 1"] and len(certs) == len(signer_rows) == 1
            and signer_rows[0].startswith("Signer #1 certificate SHA-256 digest:"), "Expected one verified signer")
    cert = certs[0].lower()
    require(args.cert_sha256 is None or cert == args.cert_sha256, "Unexpected signing certificate")
    run(bt / ("zipalign" + ext), "-c", "-P", "16", "4", args.apk)
    aapt = bt / ("aapt" + ext)
    manifest(run(aapt, "dump", "badging", args.apk),
             run(aapt, "dump", "xmltree", args.apk, "AndroidManifest.xml"), args.profile)
    return cert


def check_native(z, info):
    name = info.filename
    require(re.fullmatch(r"lib/arm64-v8a/[^/]+\.so", name), f"Unexpected native library: {name}")
    # zipalign alone is silent about PT_LOAD and compressed libraries.
    with z.open(info) as lib:
        header = lib.read(64)
        require(len(header) == 64 and header.startswith(b"\x7fELF\x02\x01") and header[18:20] == b"\xb7\x00",
                f"Not AArch64: {name}")
        offset = struct.unpack_from("<Q", header, 32)[0]
        stride, count = struct.unpack_from("<HH", header, 54)
        require(stride == 56 and 64 <= offset <= info.file_size - count * stride, f"Bad ELF header: {name}")
        lib.seek(offset)
        rows = struct.iter_unpack("<IIQQQQQQ", lib.read(count * stride))
        loads = [row for row in rows if row[0] == 1]
        require(loads and all(row[7] >= 16384 and row[7] & (row[7] - 1) == 0
                              and (row[2] - row[3]) % 16384 == 0 for row in loads), f"Misaligned ELF: {name}")


def bounded_directory(stream):
    """Bound even the central directory before ZipFile constructs objects. No ZIP64 or comments."""
    length = stream.seek(0, 2)
    require(22 <= length <= 192 << 20, "Unexpected APK length")
    stream.seek(-22, 2)
    magic, disk, start, entries, count, size, offset, comment = struct.unpack("<4s4H2IH", stream.read(22))
    require(magic == b"PK\x05\x06" and disk == start == comment == 0 and 0 < entries == count <= 8192
            and 46 * count <= size <= 4 << 20 and offset + size == length - 22,
            "Unexpected APK ZIP directory")
    stream.seek(offset)
    for _ in range(count):
        raw = stream.read(46)
        require(len(raw) == 46 and raw.startswith(b"PK\x01\x02"), "Invalid ZIP directory entry")
        name, extra, note = struct.unpack_from("<3H", raw, 28)
        require(0 < name <= 1024 and stream.seek(name + extra + note, 1) <= length - 22,
                "Invalid ZIP name or extra field")
    require(stream.tell() == length - 22, "ZIP directory count mismatch")
    stream.seek(-42, 2)
    require(stream.read(4) != b"PK\x06\x07", "Unexpected ZIP64 locator")
    stream.seek(0)


def validate_sparse(z, blob):
    """Validate the Godot 4.7.2 sparse directory, not an embedded game pack.

    MD5 is Godot's per-entry mapping check. Authentication uses the independent
    SHA-256 artifact and certificate pins plus Android signatures.
    """
    header = struct.Struct("<4s5I2Q")
    record = struct.Struct("<QQ16sI")
    require(108 <= len(blob) <= 1 << 20 and header.unpack_from(blob) == (b"GDPC", 4, 4, 7, 2, 6, 0, 104)
            and blob[40:104] == bytes(64), "Invalid sparse pack header")
    expected = {p[7:] for p in z.namelist() if p.startswith("assets/") and not p.endswith("/")}
    expected -= {"assets.sparsepck", "_cl_"}
    expected.difference_update(name[7:] for name in game.ANDROID_BASELINES)
    count, = struct.unpack_from("<I", blob, 104)
    require(count == len(expected) == 1536, "Unexpected sparse resource count")
    at = 108
    for _ in range(count):
        require(at + 4 <= len(blob), "Truncated sparse name")
        width, = struct.unpack_from("<I", blob, at)
        at += 4
        require(0 < width <= 1024 and width % 4 == 0 and at + width + record.size <= len(blob),
                "Invalid sparse record size")
        path = blob[at:at + width].rstrip(b"\0")
        require(path and b"\0" not in path and width - len(path) <= 3, "Invalid sparse path padding")
        try:
            name = path.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise SystemExit("Invalid sparse UTF-8") from exc
        require(name in expected, f"Unexpected or duplicate sparse entry: {name}")
        expected.remove(name)
        at += width
        offset, size, md5, flags = record.unpack_from(blob, at)
        at += record.size
        file = z.getinfo("assets/" + name)
        require(offset == flags == 0 and size == file.file_size
                and hashlib.md5(z.read(file), usedforsecurity=False).digest() == md5,
                f"Invalid sparse mapping: {name}")
    require(not expected and at == len(blob), "Incomplete or trailing sparse directory")
    return count


def verify_release_resources(z):
    flags = (b"--xr_mode_regular", b"--xr-mode", b"off", b"--fullscreen", b"--background_color", b"#000000")
    command = struct.pack("<I", len(flags)) + b"".join(struct.pack("<I", len(s)) + s for s in flags)
    require(z.read("assets/_cl_") == command, "Unexpected Android launch arguments")
    report = game.preview_assets(z, "assets/", stage="O", android_sparse=True)
    count = validate_sparse(z, z.read("assets/assets.sparsepck"))
    return f"{report}; {count} sparse resources"


def verify_archive(apk, profile):
    require(profile in PACKAGES, "Unknown APK profile")
    try:
        with (nullcontext(apk) if hasattr(apk, "read") else Path(apk).open("rb")) as stream:
            if profile == "R":
                bounded_directory(stream)
            with zipfile.ZipFile(stream) as z:
                return inspect_archive(z, profile)
    except game.INVALID_ARCHIVE + (struct.error,) as exc:
        raise SystemExit(f"Invalid APK contents: {exc}") from exc


def inspect_archive(z, profile):
    game.check_entries(z, apk=True)
    for info in z.infolist():
        if info.filename.lower().startswith("lib/") and not info.is_dir():
            check_native(z, info)
    for name in ("AndroidManifest.xml", "classes.dex", "lib/arm64-v8a/libgodot_android.so"):
        require(name in z.NameToInfo and z.getinfo(name).file_size, f"Missing {name}")
    if profile == "R":
        native = {i.filename for i in z.infolist() if i.filename.lower().endswith(".so")}
        require(native == {"lib/arm64-v8a/libc++_shared.so", "lib/arm64-v8a/libgodot_android.so"},
                "Expected both release-template arm64 libraries only")
        return verify_release_resources(z)
    if profile == "preview":
        return game.preview_assets(z, "assets/")
    # V0.4.3 used different JSON data. Authenticate the archived bytes, not today's checkout.
    game.check_levels(z.read("assets/data/levels.json"))
    for name in [SCENE + ".remap"] + [s + ".gdc" for s in LEGACY_SCRIPTS]:
        require(z.getinfo("assets/" + name).file_size > 0, f"Missing {name}")
    return "20 regions; archived V0.4.3 scripts"


def verify(args):
    require(digest(args.apk) == args.sha256, "APK SHA-256 mismatch before inspection")
    report = verify_archive(args.apk, args.profile)
    cert = verify_tools(args)
    require(digest(args.apk) == args.sha256, "APK changed during inspection")
    print("PASS", *PACKAGES[args.profile], "arm64 SDK24/36; v2/v3; 16 KiB zipalign + ELF; VIBRATE; launcher; CRC;", report)
    print("Certificate SHA256", cert)
    print("APK SHA256", args.sha256)


if __name__ == "__main__":
    try:
        verify(parse())
    except (OSError, subprocess.SubprocessError) as exc:
        raise SystemExit(f"Verification failed: {exc}") from exc
