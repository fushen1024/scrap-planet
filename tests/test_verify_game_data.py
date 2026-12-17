"""In-memory data-pack tests. These fixtures are NOT Android applications."""
from io import BytesIO
import unittest
from unittest.mock import patch

from test_verify_preview_apk import archive, fixture, source, SHA
import verify_game_data as check


WASTE = "data/waste_defs.json"
N_CATALOG = (check.ROOT / WASTE).read_bytes()
M_CATALOG = N_CATALOG.replace(',\n  "kelp_biomass": "海藻原料"'.encode(), b"")
PANEL = "scenes/game/kelp_panel.gd"
RETURN_STATUS = "systems/progress/return_status.gd"
SKIMMER = ("core/water_skimmer.gd", "scenes/game/skimmer_panel.gd")
AUXILIARY = ("core/auxiliary_recycling.gd", "scenes/game/auxiliary_panel.gd")
SORTING = ("core/sorting_routes.gd", "core/sorting_network.gd", "data/sorting_rules.gd",
           "scenes/game/sorting_panel.gd")


def project(stage="M"):
    files = {name[7:]: value for name, value in fixture().items() if name.startswith("assets/")}
    files[WASTE] = M_CATALOG if stage == "M" else N_CATALOG
    scripts = {"M": (), "N": (PANEL,), "O": (PANEL,) + SORTING,
               "S": (PANEL,) + SORTING + AUXILIARY,
               "T": (PANEL,) + SORTING + AUXILIARY + SKIMMER}
    scripts["U"] = scripts["T"]
    scripts["V"] = scripts["U"] + (RETURN_STATUS,)
    scripts["W"] = scripts["V"] + ("core/auxiliary_transfer.gd",)
    scripts["X"] = scripts["W"] + ("systems/eco/kelp_farm.gd",)
    scripts["Y"] = scripts["X"] + ("core/field_station.gd", "scenes/game/field_station_panel.gd")
    for name in scripts[stage]:
        files[name + ".remap"] = f'[remap]\npath="res://{name}c"'.encode()
        files[name + "c"] = b"GDSCtokens"
    return files


class DataOnly(unittest.TestCase):
    def inspect(self, data, **options):
        with patch.object(check, "source_bytes", side_effect=lambda n: N_CATALOG if n == WASTE else source(n)), \
                patch.object(check, "media_names", return_value=check.IMPORTS):
            return check.verify_archive(BytesIO(data), **options)

    def test_exact_runtime_inventory(self):
        actual = {p.relative_to(check.ROOT).as_posix()
                  for base in ("core", "data", "systems", "scenes/game", "ui")
                  for p in (check.ROOT / base).rglob("*.gd")}
        # Keep historical exported Y strict: live source adds explicitly reviewed modules.
        current_additions = {"systems/world/west_pages.gd", "scenes/game/trade_counter_panel.gd", "systems/world/virgin_region_preview.gd", "scenes/game/shore_pages.gd", "systems/world/land_surface.gd", "systems/world/remote_land.gd", "scenes/game/mall_blueprint_panel.gd"}  # AP, AS, AX, BJ, BR, BS, MALL
        current_additions |= {
            "systems/progress/depot_line_upgrade.gd",
            "systems/progress/world_migration.gd",
            "systems/world/world_coordinates.gd",
            "systems/world/world_geography.gd",
        }
        current_additions |= {
            "data/field_sites.gd",
            "scenes/game/atlas_projection.gd",
            "scenes/game/landmark_layer.gd",
            "scenes/game/stream_scheduler.gd",
            "scenes/game/terrain_layer.gd",
            "scenes/game/world_atlas.gd",
            "systems/world/arrival_cache.gd",
            "systems/world/field_catalog.gd",
            "systems/world/sweeper_dispatch.gd",
            "systems/world/sweeper_route.gd",
            "systems/world/terrain_transition.gd",
        }
        historical_y = set(check.STAGES["Y"])
        self.assertTrue(current_additions.isdisjoint(historical_y))
        self.assertEqual(historical_y | current_additions, actual)
        actual -= current_additions
        actual -= {"core/field_station.gd", "scenes/game/field_station_panel.gd"}
        self.assertEqual(set(check.STAGES["X"]), actual)
        actual -= {"systems/eco/kelp_farm.gd"}
        self.assertEqual(set(check.STAGES["W"]), actual)
        actual -= {"core/auxiliary_transfer.gd"}
        self.assertEqual(set(check.STAGES["V"]), actual)
        skimmer_inventory = actual - {RETURN_STATUS}
        self.assertEqual(set(check.STAGES["U"]), skimmer_inventory)
        self.assertEqual(set(check.STAGES["T"]), skimmer_inventory)
        s_inventory = skimmer_inventory - set(SKIMMER)
        self.assertEqual(set(check.STAGES["S"]), s_inventory)
        previous = s_inventory - set(AUXILIARY)
        self.assertEqual(set(check.STAGES["O"]), previous)
        self.assertEqual(set(check.STAGES["N"]), previous - set(SORTING))
        self.assertEqual(set(check.STAGES["M"]), previous - set(SORTING) - {PANEL})
        self.assertIn("68 scripts", self.inspect(archive(project("N")), stage="N"))
        self.assertIn("67 scripts", self.inspect(archive(project("M")), stage="M"))

    def test_stage_is_not_auto_detected(self):
        with self.assertRaisesRegex(SystemExit, "Missing or empty scenes/game/kelp_panel.gd.remap"):
            self.inspect(archive(project("M")), stage="N")
        with self.assertRaises(SystemExit):
            self.inspect(archive(project("N")))
        for stage, wrong_catalog in (("M", N_CATALOG), ("N", M_CATALOG)):
            with self.subTest(stage=stage), self.assertRaisesRegex(SystemExit, "waste_defs"):
                self.inspect(archive({**project(stage), WASTE: wrong_catalog}), stage=stage)

    def test_no_partial_or_extra_n_scripts(self):
        for name in (PANEL + ".remap", PANEL + "c"):
            files = project("N")
            del files[name]
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.inspect(archive(files), stage="N")
        with self.assertRaisesRegex(SystemExit, "Unexpected project file"):
            self.inspect(archive({**project("N"), "scenes/game/panel.gdc": b"GDSCtokens"}), stage="N")

    def test_o_only_with_exact_scripts_and_catalog(self):
        self.assertIn("72 scripts", self.inspect(archive(project("O")), stage="O"))
        for stage in ("M", "N"):
            with self.subTest(stage=stage), self.assertRaises(SystemExit):
                self.inspect(archive(project(stage)), stage="O")
            with self.subTest(reversed=stage), self.assertRaises(SystemExit):
                self.inspect(archive(project("O")), stage=stage)
        with self.assertRaisesRegex(SystemExit, "waste_defs"):
            self.inspect(archive({**project("O"), WASTE: M_CATALOG}), stage="O")

    def test_o_rejects_missing_extra_and_aliased_scripts(self):
        for name in SORTING:
            for suffix in ("c", ".remap"):
                files = project("O")
                del files[name + suffix]
                with self.subTest(missing=name + suffix), self.assertRaises(SystemExit):
                    self.inspect(archive(files), stage="O")
        files = project("O")
        files["scenes/game/sorting_panel.gd.remap"] = files[PANEL + ".remap"]
        with self.assertRaisesRegex(SystemExit, "Invalid compiled script"):
            self.inspect(archive(files), stage="O")
        with self.assertRaisesRegex(SystemExit, "Unexpected project file"):
            self.inspect(archive({**project("O"), "core/sorting_debug.gdc": b"GDSCtokens"}), stage="O")

    def test_s_is_explicit_and_never_accepted_as_an_older_stage(self):
        current = archive(project("S"))
        self.assertIn("74 scripts", self.inspect(current, stage="S"))
        for stage in ("M", "N", "O"):
            with self.subTest(stage=stage), self.assertRaises(SystemExit):
                self.inspect(archive(project(stage)), stage="S")
            with self.subTest(reversed=stage), self.assertRaises(SystemExit):
                self.inspect(current, stage=stage)
        with self.assertRaisesRegex(SystemExit, "waste_defs"):
            self.inspect(archive({**project("S"), WASTE: M_CATALOG}), stage="S")

    def test_s_rejects_partial_or_aliased_auxiliary(self):
        for name in AUXILIARY:
            for suffix in ("c", ".remap"):
                files = project("S")
                del files[name + suffix]
                with self.subTest(missing=name + suffix), self.assertRaises(SystemExit):
                    self.inspect(archive(files), stage="S")
        files = project("S")
        files[AUXILIARY[1] + ".remap"] = files[PANEL + ".remap"]
        with self.assertRaisesRegex(SystemExit, "Invalid compiled script"):
            self.inspect(archive(files), stage="S")
        with self.assertRaisesRegex(SystemExit, "Unexpected project file"):
            self.inspect(archive({**project("S"), "core/auxiliary_debug.gdc": b"GDSCtokens"}), stage="S")

    def test_t_is_explicit_and_never_accepted_as_an_older_stage(self):
        current = archive(project("T"))
        self.assertIn("76 scripts", self.inspect(current, stage="T"))
        for stage in ("M", "N", "O", "S"):
            with self.subTest(stage=stage), self.assertRaises(SystemExit):
                self.inspect(archive(project(stage)), stage="T")
            with self.subTest(reversed=stage), self.assertRaises(SystemExit):
                self.inspect(current, stage=stage)
        with self.assertRaisesRegex(SystemExit, "waste_defs"):
            self.inspect(archive({**project("T"), WASTE: M_CATALOG}), stage="T")

    def test_t_rejects_partial_or_aliased_skimmer(self):
        for name in SKIMMER:
            for suffix in ("c", ".remap"):
                files = project("T")
                del files[name + suffix]
                with self.subTest(missing=name + suffix), self.assertRaises(SystemExit):
                    self.inspect(archive(files), stage="T")
        files = project("T")
        files[SKIMMER[1] + ".remap"] = files[PANEL + ".remap"]
        with self.assertRaisesRegex(SystemExit, "Invalid compiled script"):
            self.inspect(archive(files), stage="T")
        with self.assertRaisesRegex(SystemExit, "Unexpected project file"):
            self.inspect(archive({**project("T"), "core/skimmer_debug.gdc": b"GDSCtokens"}), stage="T")

    def test_return_diagnostics_required_only_in_v(self):
        self.assertIn("76 scripts", self.inspect(archive(project("U")), stage="U"))
        self.assertIn("77 scripts", self.inspect(archive(project("V")), stage="V"))
        for old in ("T", "U"):
            with self.assertRaises(SystemExit):
                self.inspect(archive(project(old)), stage="V")
            with self.assertRaises(SystemExit):
                self.inspect(archive(project("V")), stage=old)
        for suffix in ("c", ".remap"):
            files = project("V")
            del files[RETURN_STATUS + suffix]
            with self.subTest(missing=suffix), self.assertRaises(SystemExit):
                self.inspect(archive(files), stage="V")

    def test_w_requires_auxiliary_transfer(self):
        self.assertIn("78 scripts", self.inspect(archive(project("W")), stage="W"))
        for source_stage, stage in (("V", "W"), ("W", "V")):
            with self.assertRaises(SystemExit):
                self.inspect(archive(project(source_stage)), stage=stage)

    def test_y_requires_field_station_and_panel(self):
        self.assertIn("81 scripts", self.inspect(archive(project("Y")), stage="Y"))
        for before, after in (("X", "Y"), ("Y", "X")):
            with self.assertRaises(SystemExit):
                self.inspect(archive(project(before)), stage=after)

    def test_x_requires_kelp_farm(self):
        self.assertIn("79 scripts", self.inspect(archive(project("X")), stage="X"))
        for before, after in (("X", "W"), ("W", "X")):
            with self.assertRaises(SystemExit):
                self.inspect(archive(project(before)), stage=after)

    def test_cli_selects_explicit_stage_only(self):
        for options, stage in (([], "M"), (["--stage", "N"], "N"), (["--stage", "O"], "O"),
                               (["--stage", "S"], "S"), (["--stage", "T"], "T"),
                               (["--stage", "U"], "U"), (["--stage", "V"], "V"), (["--stage", "W"], "W"),
                               (["--stage", "X"], "X"), (["--stage", "Y"], "Y")):
            with patch.object(check, "digest", return_value=SHA), \
                    patch.object(check, "verify_archive", return_value="data") as verify, patch("builtins.print"):
                check.main(["--zip", "game.zip", "--sha256", SHA, *options])
                verify.assert_called_once_with(check.Path("game.zip"), stage=stage)

    def test_strict_data_only(self):
        report = self.inspect(archive(project()))
        self.assertIn("20 regions", report)
        self.assertIn("67 scripts", report)
        with self.assertRaises(SystemExit):
            self.inspect(archive(fixture()))

    def test_no_android_payload_or_nested_build(self):
        for name in ["AndroidManifest.xml", "classes.dex", "classes2.dex", "lib/arm64-v8a/libgodot_android.so",
                     "assets/preview.APK", "assets/_cl_", "META-INF/CERT.RSA", "_cl_", "build/a.aab"]:
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.inspect(archive({**project(), name: b"bad"}))

    def test_sparse_index_is_never_standalone_data(self):
        for stage in ("M", "N", "O", "S", "T", "U", "V", "W", "X", "Y"):
            for name in ("assets.sparsepck", "assets/assets.sparsepck", "assets/_cl_", "_cl_"):
                with self.subTest(stage=stage, path=name), self.assertRaises(SystemExit):
                    self.inspect(archive({**project(stage), name: b"GDPC"}), stage=stage)

    def test_no_secrets_samples_or_orphaned_cache(self):
        for name in ["debug.keystore", ".godot/editor/test.cfg", "tests/test_android.gdc",
                     "assets/.env", "scenes/art_review/demo.gdc", ".godot/imported/orphan.png-123.ctex",
                     ".godot/exported/1/export-123-test_scene.scn", "docs/acceptance.md", "../cache/log"]:
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.inspect(archive({**project(), name: b"bad"}))

    def test_resource_graph_complete(self):
        for name in ["scenes/game/game.gdc", "systems/progress/save_codec.gd.remap",
                     "systems/economy/recovery_order.gdc", "core/renewable_refineries.gdc",
                     "assets/effects/river_mist.gdshader", "ui/collection_hud.tscn.remap",
                     "assets/ground/waterways/waterway_tiles.tres.remap", "assets/icons/icon_512.png",
                     ".godot/uid_cache.bin", "project.binary", "data/levels.json", *check.NOTICES]:
            with self.subTest(name=name), self.assertRaises(SystemExit):
                files = project()
                del files[name]
                self.inspect(archive(files))

    def test_edited_config_and_crc(self):
        for name in ["data/waste_defs.json", "licenses/GODOT_ENGINE.txt", "assets/fonts/OFL.txt"]:
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.inspect(archive({**project(), name: b"old"}))
        with self.assertRaises(SystemExit):
            self.inspect(archive(project()).replace(b"Godot runtime cache", b"Godot runtime cachE"))

    def test_pin_and_extension_before_inspection(self):
        for filename, pin in [("old.apk", SHA), ("game.zip", "fa"), ("game.zip", SHA)]:
            with patch.object(check, "digest", return_value="ee" * 32), \
                    patch.object(check, "verify_archive", side_effect=AssertionError("not reached")), \
                    self.assertRaises(SystemExit):
                check.main(["--zip", filename, "--sha256", pin])

    def test_hash_still_matches_after_inspection(self):
        with patch.object(check, "digest", side_effect=[SHA, "ee" * 32]), \
                patch.object(check, "verify_archive", return_value="data"), self.assertRaises(SystemExit):
            check.main(["--zip", "game.zip", "--sha256", SHA])


if __name__ == "__main__":
    unittest.main()
