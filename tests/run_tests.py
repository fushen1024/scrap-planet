"""Run from the repository with Python 3 and the Godot 4.7.2 console executable."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOG = ROOT / "dist" / "tests"
ERRORS = re.compile(r"(?im)^\s*(?:SCRIPT ERROR:|ERROR:|WARNING:|Leaked instance:)|\[FAIL\]|resources still in use at exit")
SUITES = {
    "test_core": 105,
    "test_persistence": 49,
    "test_generator": 8,
    "test_scene": 26,
    "test_android": 18,
    "test_industry": 46,
    "test_automation": 62,
    "test_automation_ui": 16,
    "test_waterways": 43,
    "test_roads": 91,
    "test_slots": 40,
    "test_terrain": 86,
    "test_sweep_finish": 34,
    "test_frontier_ui": 18,
    "test_station": 42,
    "test_freight": 49,
    "test_dispatch_ui": 23,
    "test_dispatch_live": 32,
    "test_fleet_replay": 160,
    "bench_frontier": "WorldView benchmark PASS",
    "check_levels": "全部 20 块区域检查通过",
    "check_weather": "天气与地形、地名全部对得上",
    "check_minimap": "小地图配色与地形一致",
    "test_regions": "20 区连续移动与重启回访 PASS",
}


def passed(code, output, expected):
    if code != 0 or ERRORS.search(output):
        return False
    if isinstance(expected, int):
        return (f"通过 {expected} 项，失败 0 项" in output
                and output.count("[PASS]") == expected)
    return expected in output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    args = parser.parse_args()
    LOG.mkdir(parents=True, exist_ok=True)
    (ROOT / "dist" / ".gdignore").touch(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=LOG) as temp:
        env = dict(os.environ, APPDATA=temp, LOCALAPPDATA=temp, XDG_DATA_HOME=temp,
                   XDG_CACHE_HOME=temp, XDG_CONFIG_HOME=temp)

        def run(name, *flags):
            cmd = [args.godot, "--headless", "--path", str(ROOT), *flags]
            proc = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, timeout=180)
            out = proc.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
            (LOG / f"{name}.log").write_text(out, encoding="utf-8")
            return proc.returncode, out

        code, out = run("import", "--import")
        if not passed(code, out, "Godot Engine"):
            print(out[-2000:])
            return 1
        # Force the original false-positive pattern without modifying any project script.
        probe = Path(temp) / "probe.gd"
        probe.write_text('extends SceneTree\nfunc _init():\n\tbroken()\n\tprint("probe finished")\n\tquit(0)\n'
                         'func broken():\n\tvar data := {}\n\tprint(data.missing)\n', encoding="utf-8")
        code, out = run("intentional_error", "--script", str(probe))
        if code != 0 or "SCRIPT ERROR:" not in out or "probe finished" not in out or passed(code, out, "probe finished"):
            print("Error detection self-test failed", out)
            return 1
        print("Self-test PASS (script error with exit 0 rejected)")
        failed = []
        for name, expected in SUITES.items():
            code, out = run(name, "--fixed-fps", "60", "--script", f"res://tests/{name}.gd")
            ok = passed(code, out, expected)
            if name == "test_regions":
                ok = ok and len(re.findall(r"(?m)^REGION .* PASS\r?$", out)) == 20
            print(name, "PASS" if ok else "FAIL", out.strip().splitlines()[-1:] or ["no output"])
            if not ok:
                failed.append(name)
        print(f"{len(SUITES) - len(failed)}/{len(SUITES)} suites passed. Logs in {LOG}")
        return int(bool(failed))


if __name__ == "__main__":
    sys.exit(main())
