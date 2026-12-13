"""Verify the V0.4.3 debug artifact using Android SDK Build Tools 36.0.0 and a JDK."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def run(*cmd):
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False)
    text = result.stdout.decode("utf-8", errors="replace")
    require(result.returncode == 0, text or f"{cmd[0]} failed")
    return text


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--apk", type=Path, default=ROOT / "build/scrap-planet-v043.apk")
    parser.add_argument("--sdk", type=Path, default=os.getenv("ANDROID_HOME") or
                        os.getenv("ANDROID_SDK_ROOT") or Path.home() / "AppData/Local/Android/Sdk")
    args = parser.parse_args()
    apk = args.apk
    bt = args.sdk / "build-tools/36.0.0"
    ext = ".exe" if os.name == "nt" else ""
    java = Path(os.environ["JAVA_HOME"]) / "bin" / ("java" + ext) if os.getenv("JAVA_HOME") else "java"
    signature = run(java, "-jar", bt / "lib/apksigner.jar", "verify", "--verbose", apk)
    for version in ("v2", "v3"):
        require(re.search(rf"Verified using {version} .*: true", signature), f"Missing {version} signature")
    run(bt / ("zipalign" + ext), "-c", "-P", "16", "4", apk)
    aapt = bt / ("aapt" + ext)
    manifest = run(aapt, "dump", "badging", apk)
    for value in ("package: name='com.zhaoyiben.scraplanet' versionCode='7' versionName='0.4.3'",
                  "sdkVersion:'24'", "targetSdkVersion:'36'", "native-code: 'arm64-v8a'"):
        require(value in manifest, f"Unexpected manifest, missing {value}")
    permissions = re.findall(r"uses-permission[^:]*: name='([^']+)'", manifest)
    require(permissions == ["android.permission.VIBRATE"], f"Unexpected permissions: {permissions}")
    tree = run(aapt, "dump", "xmltree", apk, "AndroidManifest.xml")
    for token in ("com.godot.game.GodotAppLauncher", "android.intent.category.LAUNCHER", "android.intent.action.MAIN"):
        require(token in tree, f"Missing launcher entry: {token}")
    with zipfile.ZipFile(apk) as archive:
        require(archive.testzip() is None, "Corrupt APK")
        names = set(archive.namelist())
        for name in ("scenes/game/game.tscn.remap", "scenes/game/game.gdc", "systems/progress/telemetry.gdc",
                     "scenes/game/workshop.gdc", "scenes/game/save_slots.gdc", "systems/progress/save_manager.gdc",
                     "systems/world/terrain_border.gdc", "systems/world/freight.gdc", "core/industry.gdc", "core/recycling.gdc", "data/industry_rules.gdc",
                     "core/production.gdc", "core/logistics.gdc", "data/automation_rules.gdc",
                     "systems/world/waterways.gdc", "systems/world/region_roads.gdc", "systems/world/remote_bases.gdc", "scenes/game/water_view.gdc"):
            require("assets/" + name in names, f"Missing {name}")
        for data in (ROOT / "data").glob("*.json"):
            require(archive.read("assets/data/" + data.name) == data.read_bytes(), f"Stale config: {data}")
        levels = json.loads(archive.read("assets/data/levels.json"))["levels"]
        require([level["id"] for level in levels] == list(range(1, 21)), "Expected 20 ordered levels")
        for name in names:
            require(not re.search(r"^assets/(tests|docs|dist|build|Godot)/|\.(keystore|jks|log|docx|zip|py)$|export_credentials\.cfg$", name, re.I),
                    f"Unexpected entry: {name}")
    print("PASS v2/v3, 16 KiB alignment, manifest, launcher, CRC, game assets, 20 regions")
    print("SHA256", hashlib.sha256(apk.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
