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
    "test_seeded_world": 11,
    "test_seed_persistence": 37,
    "test_seed_ui": 20,
    "test_world_integration": 15,
    "test_render_chunks": 11,
    "test_seed_journey": 10,
    "test_depot_relocation": 35,
    "test_base_construction": 36,
    "test_move_persistence": 36,
    "test_relocation_freight": 31,
    "test_relocation_ui": 29,
    "test_relocation_journey": 13,
    "test_planet_recovery": 57,
    "test_offline_policy": 29,
    "test_merchants": 34,
    "test_water_navigation": 21,
    "test_multistage": 41,
    "test_industrial_ui": 15,
    "test_industry_journey": 24,
    "test_power_grid": 38,
    "test_merchant_integration": 20,
    "test_powered_work": 23,
    "test_substitutions": 35,
    "test_meadow_habitat": 51,
    "test_merchant_ui": 20,
    "test_merchant_journey": 21,
    "test_powered_consumers": 32,
    "test_remote_power": 21,
    "test_power_system": 38,
    "test_power_integration": 32,
    "test_power_journey": 35,
    "test_power_panel": 26,
    "test_habitat_journey": 47,
    "test_ecology_ui": 21,
    "test_ecology_integration": 43,
    "test_ecology": 62,
    "test_renewable_industry": 28,
    "test_habitat_visuals": 17,
    "test_merchant_economy": 10,
    "test_trade_journey": 38,
    "test_auto_sale_panel": 32,
    "test_trade_integration": 35,
    "test_trade_contracts": 37,
    "test_merchant_exchange_ui": 22,
    "test_workbench": 29,
    "test_offline_executor": 27,
    "test_workbench_journey": 25,
    "test_workbench_integration": 34,
    "test_workbench_render": 15,
    "test_workbench_ui": 25,
    "test_idle_habitat": 28,
    "test_offline_journey": 35,
    "test_offline_report": 34,
    "test_offline_ui": 28,
    "test_offline_storage": 61,
    "test_offline_runtime": 34,
    "test_biome_habitats": 28,
    "test_biome_integration": 55,
    "test_biome_journey": 31,
    "test_biome_ecology": 50,
    "test_habitat_panel": 28,
    "test_biome_visuals": 66,
    "test_industrial_remediation": 29,
    "test_filter_economy": 20,
    "test_planet_journey": 32,
    "test_planet_integration": 47,
    "test_planet_tracker": 26,
    "test_planet_panel": 34,
    "test_ending_storage": 39,
    "test_second_seed": 8,
    "test_milestone_rules": 22,
    "test_journal_integration": 36,
    "test_history_journey": 34,
    "test_milestone_journal": 26,
    "test_guide_panel": 34,
    "test_planet_recap": 21,
    "test_journal_storage": 21,
    "test_recovery_integration": 37,
    "test_fiber_outlet": 14,
    "test_recovery_economy": 19,
    "test_recovery_offline": 20,
    "test_resilience_journey": 33,
    "test_recovery_order": 34,
    "test_recovery_panel": 37,
    "test_harvester_license": 21,
    "test_harvester_integration": 42,
    "test_harvester_journey": 43,
    "test_harvester_ui": 33,
    "test_harvester_power": 23,
    "test_fiber_harvesters": 51,
    "test_refinery_integration": 56,
    "test_refinery_power": 21,
    "test_refinery_journey": 46,
    "test_refinery_sites": 35,
    "test_refinery_ui": 41,
    "test_renewable_refineries": 28,
    "test_preview_safe_area": 24,
    "test_kelp_dispatch": 10,
    "test_kelp_blueprint": 18,
    "test_kelp_farm_ui": 28,
    "test_kelp_farm_journey": 37,
    "test_kelp_farm_storage": 31,
    "test_kelp_ecology": 39,
    "test_kelp_economy": 15,
    "test_kelp_inventory": 16,
    "test_kelp_journey": 36,
    "test_kelp_storage": 35,
    "test_kelp_trade": 49,
    "test_kelp_ui": 30,
    "test_sorting_dispatch": 13,
    "test_sorting_journey": 39,
    "test_sorting_network": 59,
    "test_sorting_recovery": 18,
    "test_sorting_routes": 36,
    "test_sorting_storage": 30,
    "test_sorting_ui": 38,
    "test_kelp_fuel_dispatch": 10,
    "test_kelp_grid": 32,
    "test_kelp_power_system": 47,
    "test_kelp_fuel_storage": 39,
    "test_biomass_ui": 27,
    "test_kelp_fuel_journey": 24,
    "test_biomass_journey": 38,
    "test_live_resume_input": 48,
    "test_live_resume_journey": 54,
    "test_live_resume_slots": 25,
    "test_resume_recovery": 37,
    "test_resume_settlement": 41,
    "test_resume_storage": 38,
    "test_field_station_journey": 43,
    "test_field_station_ui": 26,
    "test_auxiliary_dispatch": 12,
    "test_auxiliary_power": 39,
    "test_auxiliary_storage": 47,
    "test_auxiliary_ui": 32,
    "test_auxiliary_link_journey": 37,
    "test_auxiliary_link_ui": 23,
    "test_auxiliary_recycling": 40,
    "test_auxiliary_recovery": 17,
    "test_auxiliary_journey": 57,
    "test_skimmer_dispatch": 12,
    "test_water_skimmer": 38,
    "test_skimmer_ecology": 27,
    "test_skimmer_storage": 51,
    "test_skimmer_water_rules": 34,
    "test_skimmer_ui": 37,
    "test_skimmer_journey": 39,
    "test_skimmer_deep": 35,
    "test_skimmer_deep_rules": 30,
    "test_skimmer_deep_ecology": 27,
    "test_skimmer_idle_sync": 8,
    "test_skimmer_deep_ui": 29,
    "test_skimmer_deep_storage": 17,
    "test_skimmer_deep_journey": 40,
    "test_dive_integrity": 7,
    "test_return_panel": 24,
    "test_return_status": 15,
    "bench_frontier": "WorldView benchmark PASS",
    "check_levels": "全部 20 块区域检查通过",
    "check_weather": "天气与地形、地名全部对得上",
    "check_minimap": "小地图配色与地形一致",
    "test_regions": "20 区连续移动与重启回访 PASS",
}
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")


def passed(code, output, expected):
    output = ANSI.sub("", output)
    if code != 0 or ERRORS.search(output):
        return False
    if isinstance(expected, int):
        summaries = re.findall(r"(?m)^通过 \d+ 项，失败 \d+ 项\r?$", output)
        return ([line.strip() for line in summaries] == [f"通过 {expected} 项，失败 0 项"]
                and output.count("[PASS]") == expected)
    if expected == SUITES["test_regions"]:
        ids = re.findall(r"(?m)^REGION (\d+) .* PASS\r?$", output)
        if ids != [f"{n:02d}" for n in range(1, 21)]:
            return False
    return expected in output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    args = parser.parse_args()
    LOG.mkdir(parents=True, exist_ok=True)
    (ROOT / "dist" / ".gdignore").touch(exist_ok=True)
    # Never mix logs from interrupted runs with fresh results.
    run_log = Path(tempfile.mkdtemp(prefix="run-", dir=LOG))
    print(f"Logs in {run_log}", flush=True)
    with tempfile.TemporaryDirectory(dir=run_log) as temp:
        env = dict(os.environ, USERPROFILE=temp, HOME=temp, APPDATA=temp, LOCALAPPDATA=temp,
                   XDG_DATA_HOME=temp, XDG_CACHE_HOME=temp, XDG_CONFIG_HOME=temp,
                   TEMP=temp, TMP=temp, TMPDIR=temp, NO_COLOR="1",
                   DOTNET_CLI_TELEMETRY_OPTOUT="1", POWERSHELL_TELEMETRY_OPTOUT="1")

        def run(name, *flags):
            cmd = [args.godot, "--headless", "--path", str(ROOT), *flags]
            try:
                proc = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT, timeout=180)
                code, raw = proc.returncode, proc.stdout
            except subprocess.TimeoutExpired as exc:
                code, raw = 124, (exc.stdout or b"") + b"\nERROR: timed out after 180s\n"
            (run_log / f"{name}.log").write_bytes(raw)
            with (run_log / "exit-codes.txt").open("a", encoding="utf-8") as codes:
                codes.write(f"{name} {code}\n")
            return code, raw.decode("utf-8", errors="replace").replace("\r\n", "\n")

        code, out = run("import", "--recovery-mode", "--import")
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
            print(name, "PASS" if ok else "FAIL", out.strip().splitlines()[-1:] or ["no output"], flush=True)
            if not ok:
                failed.append(name)
        print(f"{len(SUITES) - len(failed)}/{len(SUITES)} suites passed. Logs in {run_log}")
        return int(bool(failed))


if __name__ == "__main__":
    sys.exit(main())
