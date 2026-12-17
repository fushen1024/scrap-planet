extends SceneTree

## 区域生成器的批量校验（对应任务清单 04.1 的验收条件：
## 「同种子同地图；随机种子批量测试无关键地形缺失」）

var _passed := 0
var _failed := 0


func _init() -> void:
	print("==== 区域生成器测试 ====")
	_test_determinism()
	_test_batch_seeds()
	_test_validation_catches_broken()

	print("")
	print("通过 %d 项，失败 %d 项" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_determinism() -> void:
	var params := {"seed": 12345, "width": 64, "height": 64, "waste_count": 30}
	var a := RegionGenerator.generate(params)
	var b := RegionGenerator.generate(params)
	_check("同种子地形一致", a["terrain_rows"] == b["terrain_rows"])
	_check("同种子垃圾位置一致", a["wastes"] == b["wastes"])
	_check("同种子基地位置一致", a["facilities"] == b["facilities"])

	var c := RegionGenerator.generate({"seed": 54321, "width": 64, "height": 64, "waste_count": 30})
	_check("不同种子地形不同", a["terrain_rows"] != c["terrain_rows"])


func _test_batch_seeds() -> void:
	var ok := 0
	var fallback := 0
	var total := 30
	var min_waste := 9999
	var max_attempts := 0
	for i in range(total):
		var cfg := RegionGenerator.generate({
			"seed": 1000 + i * 137,
			"width": 64, "height": 64,
			"waste_count": 36 + (i % 5) * 6,
		})
		cfg["waste_target"] = 36 + (i % 5) * 6
		var problem := RegionGenerator.validate(cfg)
		if problem.is_empty():
			ok += 1
		else:
			print("    种子 %d 校验失败：%s" % [1000 + i * 137, problem])
		if bool(cfg.get("generator_fallback", false)):
			fallback += 1
		min_waste = mini(min_waste, cfg["wastes"].size())
		max_attempts = maxi(max_attempts, int(cfg.get("generator_attempt", 0)))

	_check("%d 个种子全部通过校验" % total, ok == total)
	_check("没有触发保底模板", fallback == 0)
	_check("每张图垃圾数量都不为零", min_waste > 0)
	print("    批量结果：通过 %d/%d，最少垃圾 %d 件，最多重试 %d 次" %
		[ok, total, min_waste, max_attempts])


func _test_validation_catches_broken() -> void:
	# 人为造一张有问题的图：垃圾被水围死
	var cfg := {
		"map_id": "broken", "seed": 1, "map_width": 16, "map_height": 16,
		"terrain_rows": [],
		"facilities": [{"id": "f", "pos": [2.5, 2.5], "input_limit": 10}],
		"blocked_cells": [],
		"wastes": [{"id": "w0", "item_id": "crushed_can", "pos": [10.5, 10.5], "remaining": 1}],
	}
	var rows: Array = []
	for y in range(16):
		var line := ""
		for x in range(16):
			line += "." if x < 8 else "w"
		rows.append(line)
	cfg["terrain_rows"] = rows
	for y in range(16):
		cfg["blocked_cells"].append([8, y])

	var problem := RegionGenerator.validate(cfg)
	_check("不可达的地图会被拒绝", not problem.is_empty())
	print("    校验信息：%s" % problem)


func _check(label: String, ok: bool) -> void:
	if ok:
		_passed += 1
		print("  [PASS] ", label)
	else:
		_failed += 1
		print("  [FAIL] ", label)
