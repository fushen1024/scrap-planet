"""Read-only candidate SOURCE census. No build, key, SDK or device actions."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import stat
import sys
import unicodedata

ROOT = Path(__file__).absolute().parents[1]

# Mirrors Inputs in tools/build_android_local_preview.ps1, not its historical R pin.
FIXED = ("project.godot", "export_presets.cfg", "licenses/GODOT_ENGINE.txt",
         "licenses/GODOT_THIRD_PARTY.txt", "licenses/FUSION_PIXEL_OFL.txt")
FOLDERS = ("assets", "core", "data", "scenes/game", "systems", "ui")
RUNTIME = re.compile(
    r"assets/(?:fonts/OFL\.txt|.+\.(?:png|ttf|wav|import|gdshader|gdshader\.uid|tres))"
    r"|(?:core|data|scenes/game|systems|ui)/.+\.(?:gd|gd\.uid|tscn|tres)"
    r"|data/(?:buffs|level_[123]|levels|v0_1_test_map|waste_defs)\.json", re.S)
RESERVED = re.compile(r"(?:aux|con|prn|nul|conin\$|conout\$|(?:com|lpt)[1-9¹²³])", re.I)
MAX_MANIFEST = 8 << 20


def validate_name(name):
    if (".." in name or any(c in name for c in '\\:<>"|?*')
            or name != unicodedata.normalize("NFC", name) or not name.isprintable()):
        raise ValueError(f"unsafe path {name!r}")
    for part in name.split("/"):
        if (not part or part != part.strip() or part.endswith(".")
                or RESERVED.fullmatch(part.split(".")[0].rstrip())):
            raise ValueError(f"noncanonical path {name!r}")
    if name not in FIXED and not RUNTIME.fullmatch(name):
        raise ValueError(f"outside input policy: {name!r}")


def parse_manifest(raw):
    """Require a unique byte representation. No source path is ever taken from this file."""
    if not raw or len(raw) > MAX_MANIFEST or not raw.endswith(b"\n"):
        raise ValueError("expected nonempty LF-terminated manifest within size limit")
    result, seen = {}, set()
    previous = ""
    for line in raw[:-1].decode("utf-8").split("\n"):
        digest, _, name = line.partition("  ")
        if not re.fullmatch("[a-f0-9]{64}", digest):
            raise ValueError("expected lowercase SHA-256 and two spaces")
        validate_name(name)
        if name <= previous or name.casefold() in seen:
            raise ValueError(f"duplicate or unsorted path {name!r}")
        result[name] = digest
        seen.add(name.casefold())
        previous = name
    return result


def local_stat(path):
    info = path.lstat()
    if (stat.S_ISLNK(info.st_mode)
            or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
        raise ValueError(f"linked input rejected: {path}")
    return info


def local_path(path):
    # Resolve neither symlinks nor junctions before checking their own attributes.
    if str(path).startswith(("//", "\\\\")) or (path.drive and not path.is_absolute()):
        raise ValueError("expected a local file path")
    path = path.absolute()
    if ".." in path.parts or any(":" in part for part in path.parts[1:]):
        raise ValueError("use a direct local path without parent traversal or streams")
    for ancestor in reversed(path.parents):
        local_stat(ancestor)
    local_stat(path)
    return path


def read_input(path, *, manifest=False):
    # A directory may have been replaced since the initial traversal.
    path = local_path(path)
    info = local_stat(path)
    if info.st_nlink != 1:
        raise ValueError(f"linked file rejected: {path}")
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"not a regular file: {path}")
    if manifest and info.st_size > MAX_MANIFEST:
        raise ValueError("manifest too large")
    with path.open("rb") as stream:
        if not os.path.samestat(info, os.fstat(stream.fileno())):
            raise ValueError(f"file replaced before read: {path}")
        if manifest:
            value = stream.read(MAX_MANIFEST + 1)
        else:
            digest = sha256()
            for block in iter(lambda: stream.read(1 << 20), b""):
                digest.update(block)
            value = digest.hexdigest()
    after = local_stat(path)
    if (not os.path.samestat(info, after) or after.st_nlink != 1 or info.st_size != after.st_size
            or info.st_mtime_ns != after.st_mtime_ns):
        raise ValueError(f"file changed during read: {path}")
    return value


def snapshot(root):
    root = local_path(root)
    names = list(FIXED)
    for name in FIXED + FOLDERS:
        # Windows opens wrong-case aliases; require actual component spellings.
        here = root
        for part in name.split("/"):
            if part not in os.listdir(here):
                raise ValueError(f"missing input: {name}")
            here = here / part
            local_stat(here)
    pending = [root / folder for folder in FOLDERS]
    while pending:
        folder = pending.pop()
        local_stat(folder)
        for path in folder.iterdir():
            info = local_stat(path)
            if stat.S_ISDIR(info.st_mode):
                pending.append(path)
            else:
                name = path.relative_to(root).as_posix()
                if RUNTIME.fullmatch(name):
                    validate_name(name)
                    names.append(name)
    raw = "".join(f"{read_input(root / name)}  {name}\n" for name in sorted(names)).encode()
    parse_manifest(raw)  # Enforce the same alias and encoding rules on locally scanned names.
    return raw


def compare(expected, actual):
    problems = []
    for name in sorted(expected.keys() | actual.keys()):
        if expected.get(name) == actual.get(name):
            continue
        reason = "missing" if name not in actual else "extra" if name not in expected else "changed"
        problems.append(f"{reason}: {name}")
    if problems:
        raise ValueError("; ".join(problems[:10]))


def main(argv=None, *, root=ROOT):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    modes = parser.add_subparsers(dest="mode", required=True)
    report = modes.add_parser("report", allow_abbrev=False, help="untrusted census, not verification")
    report.add_argument("--list", action="store_true", help="send canonical manifest bytes to stdout")
    verify = modes.add_parser("verify", allow_abbrev=False, help="compare with independent frozen inputs")
    verify.add_argument("--sha256", required=True, help="trusted SHA-256 of the canonical manifest")
    verify.add_argument("--count", type=int, required=True, help="trusted number of paths")
    verify.add_argument("--manifest", type=Path, help="optional pinned manifest for per-path comparison")
    args = parser.parse_args(argv)
    try:
        expected = None
        if args.mode == "verify":
            if args.count < 1 or not re.fullmatch("[a-fA-F0-9]{64}", args.sha256):
                raise ValueError("expected a positive count and a 64-digit SHA-256")
            if args.manifest is not None:
                supplied = read_input(args.manifest, manifest=True)
                expected = parse_manifest(supplied)
                if sha256(supplied).hexdigest() != args.sha256.lower() or len(expected) != args.count:
                    raise ValueError("supplied manifest does not match trusted digest/count")
        raw = snapshot(root)
        count, pin = raw.count(b"\n"), sha256(raw).hexdigest()
        summary = f"count={count} sha256={pin}"
        if args.mode == "report":
            print("UNVERIFIED SOURCE REPORT:", summary, file=sys.stderr if args.list else sys.stdout)
            if args.list:
                sys.stdout.buffer.write(raw)
            return 0
        if expected is not None:
            compare(expected, parse_manifest(raw))
        if count != args.count or pin != args.sha256.lower():
            raise ValueError("source differs from trusted digest/count: " + summary)
        print("SOURCE VERIFIED:", summary, "NOT RELEASE APPROVAL")
        return 0
    except (ValueError, OSError) as exc:
        print("SOURCE CHECK FAILED:", exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
