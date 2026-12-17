extends SceneTree

## 05.3：合成全局供需，使用真实材料账本和生产预留，不推进场景或读写玩家档案。
const Grid := preload("res://core/power_grid.gd")
const BIO := {"id": "a", "kind": "biomass", "output": 1, "terrain_permille": 1000, "fuel_ticks": 3}
const SUN := {"id": "s", "kind": "solar", "output": 1, "terrain_permille": 500}
var passed := 0
var failed := 0


func _init() -> void:
	_load_changes()
	_fractions()
	_biomass()
	_dispatch()
	_bad_inputs()
	_replay()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _next(grid: Grid, world: WorldState, demand: int, base: int, sources: Array = []) -> Dictionary:
	world.tick += 1
	return grid.step(world, demand, base, sources)


func _load_changes() -> void:
	var grid := Grid.new()
	var world := WorldState.new()
	world.robot = {"pos": Vector2(3.5, 6.5)}
	world.cargo = {"crushed_can": 1}
	var idle := _next(grid, world, 0, 0)
	_check("供需均为零时效率为一", idle.ok and idle.efficiency == 1.0 and idle.work_units == 1000000)
	var first := _next(grid, world, 8, 2)
	_check("基地仅供四分之一", first.ok and first.work_units == 250000 and first.efficiency == 0.25)
	var a := Grid.remaining(2000000, first.work_units)
	var b := Grid.remaining(5000000, first.work_units)
	_check("不同产线使用同一份进度", a == 1750000 and b == 4750000)
	var outage := _next(grid, world, 8, 0)
	_check("断电不重置在制任务", outage.ok and outage.work_units == 0
		and outage.efficiency == 0.0 and Grid.remaining(a, outage.work_units) == 1750000)
	_check("供电调度不触碰主机器人与货舱", world.robot == {"pos": Vector2(3.5, 6.5)}
		and world.cargo == {"crushed_can": 1} and world.hp == 100)
	var partial := _next(grid, world, 8, 6)
	var full := _next(grid, world, 8, 11)
	var left := Grid.remaining(a, partial.work_units)
	_check("恢复部分供电不补停机进度", partial.ok and left == 1000000)
	_check("恢复满供电只推进一整步", full.ok and full.work_units == 1000000
		and Grid.remaining(left, full.work_units) == 0)
	_check("完成不欠负工作量", Grid.remaining(3, 500000) == 0)
	var generators := [SUN, {"id": "b", "kind": "wind", "output": 2, "terrain_permille": 1250},
		{"id": "c", "kind": "hydro", "output": 5, "terrain_permille": 800}]
	var terrain := _next(grid, world, 16, 1, generators)
	_check("基地与三种异地发电合流，地形小数不逐台截断", terrain.ok
		and terrain.supply_milli == 8000 and terrain.demand == 16 and terrain.work_units == 500000)


func _fractions() -> void:
	var world := WorldState.new()
	var grid := Grid.new()
	var total := 0
	for i in 3:
		total += _next(grid, world, 3, 1).work_units
	_check("三次三分之一恰好推进一整步", total == 1000000)
	var first := _next(grid, world, 6, 1)
	var dark := _next(grid, world, 6, 0)
	var second := _next(grid, world, 3, 1)
	_check("六分之一停电后转三分之一，保留余数", first.work_units == 166666
		and dark.work_units == 0 and second.work_units == 333334)
	var low := _next(grid, world, 2147483647, 1)
	var high := _next(grid, world, 2147483646, 2147483645)
	_check("大分母切换不向上取整凭空多给工作量", low.work_units == 0 and high.work_units == 999999)
	var recover := _next(grid, world, 2147483647, 1)
	_check("微量进度累计后能继续工作", recover.work_units == 1)
	var maxed := _next(grid, world, 2147483647, 2147483647)
	_check("合法最大供需不会溢出", maxed.ok and maxed.work_units == 1000000)


func _biomass() -> void:
	var grid := Grid.new()
	var world := WorldState.new()
	var dry := _next(grid, world, 1, 0, [BIO])
	_check("无燃料不发电、不创建库存", dry.ok and dry.work_units == 0
		and dry.fuel_starved and dry.fuel_spent == 0 and world.materials.is_empty())
	world.add_materials({"organic": 2})
	world.industry.production.job = {"cost": {"organic": 1}}
	var idle := _next(grid, world, 0, 0, [BIO])
	var enough := _next(grid, world, 1, 1, [BIO])
	_check("无需求或被动供电充足时不烧料", idle.fuel_spent == 0 and enough.fuel_spent == 0
		and world.material_count("organic") == 2)
	var burn := _next(grid, world, 1, 0, [BIO])
	_check("生物质起炉从真实有机材料扣一次", burn.ok and burn.fuel_spent == 1
		and burn.work_units == 1000000 and world.material_count("organic") == 1)
	var before := grid.snapshot()
	var repeated := grid.step(world, 1, 0, [BIO])
	world.tick -= 1
	var old := grid.step(world, 1, 0, [BIO])
	world.tick += 1
	_check("同一步和倒退的步都不能扣料或消耗炉时", not repeated.ok and not old.ok
		and grid.snapshot() == before and world.material_count("organic") == 1)
	var paused := _next(grid, world, 1, 1, [BIO])
	_check("被动供电恢复时暂停已付炉时", paused.fuel_spent == 0 and grid.snapshot().fuel == {"a": 2})
	var two := _next(grid, world, 1, 0, [BIO])
	var three := _next(grid, world, 1, 0, [BIO])
	_check("一份燃料只供约定三步", two.work_units == 1000000 and three.work_units == 1000000
		and two.fuel_spent == 0 and three.fuel_spent == 0 and grid.snapshot().fuel.is_empty())
	var reserved := _next(grid, world, 1, 0, [BIO])
	_check("生产线预留材料不可烧掉", reserved.fuel_starved and reserved.work_units == 0
		and world.material_count("organic") == 1 and world.industry.production.reserved("organic") == 1)
	world.industry.production.job = {}
	var restarted := _next(grid, world, 1, 0, [BIO])
	_check("释放预留后再扣料、恢复发电", restarted.fuel_spent == 1
		and restarted.work_units == 1000000 and world.material_count("organic") == 0)


func _dispatch() -> void:
	var world := WorldState.new()
	world.add_materials({"organic": 3})
	var grid := Grid.new()
	var b := BIO.duplicate()
	b.id = "b"
	b.terrain_permille = 500
	var first := _next(grid, world, 1, 0, [b, BIO])
	_check("同成本按稳定 ID 而非传入顺序启炉", first.fuel_spent == 1
		and first.work_units == 1000000 and grid.snapshot().fuel == {"a": 2})
	var second := _next(grid, world, 2, 0, [BIO, b])
	_check("另一座炉只为缺口追加真实投入", second.fuel_spent == 1
		and second.work_units == 750000 and world.material_count("organic") == 1)
	var third := _next(grid, world, 2, 0, [b, BIO])
	_check("上次付费的最后一步不重复开炉", third.work_units == 750000
		and third.fuel_spent == 0 and grid.snapshot().fuel == {"b": 1})
	var prepaid := _next(grid, world, 1, 0, [BIO, b, SUN])
	_check("已有炉时优先于新扣料", prepaid.work_units == 1000000
		and prepaid.fuel_spent == 0 and world.material_count("organic") == 1)
	b.terrain_permille = 0
	var disabled := _next(grid, world, 1, 0, [b])
	_check("地形系数为零的发电机不消耗材料", disabled.work_units == 0
		and disabled.fuel_spent == 0 and world.material_count("organic") == 1)
	b.terrain_permille = 1000
	var scarce := _next(grid, world, 2, 0, [b, BIO])
	_check("两炉争最后一份只供一次，剩余缺口真实可见", scarce.work_units == 500000
		and scarce.fuel_spent == 1 and scarce.fuel_starved and world.material_count("organic") == 0)


func _bad_inputs() -> void:
	var world := WorldState.new()
	world.add_materials({"organic": 4})
	var grid := Grid.new()
	var before := grid.snapshot()
	var errors := 0
	for value in [true, null, "1", {}, [], -1, 1.5, NAN, INF, -INF, 2147483648, 9223372036854775807]:
		if grid.step(world, value, 0, [BIO]).ok or grid.step(world, 1, value, [BIO]).ok:
			errors += 1
	_check("非法供需拒绝执行", errors == 0)
	for pair in [["id", ""], ["kind", "other"], ["output", -1], ["output", 2147483648],
			["terrain_permille", -1], ["terrain_permille", INF], ["fuel_ticks", 0], ["fuel_ticks", NAN],
			["fuel_ticks", 2147483648], ["fuel", 20], ["materials", {"organic": 5}]]:
		var bad := BIO.duplicate()
		bad[pair[0]] = pair[1]
		if grid.step(world, 5, 0, [bad]).ok:
			errors += 1
	_check("拒绝非法发电配置与外部注入的燃料", errors == 0)
	_check("重复发电机 ID、缺项与总供给越界拒绝", not grid.step(world, 5, 0, [BIO, BIO]).ok
		and not grid.step(world, 5, 0, [BIO, {}]).ok and not grid.step(world, 5, 2147483647, [SUN]).ok)
	_check("所有拒绝均不扣料、不占用步号", grid.snapshot() == before and world.material_count("organic") == 4)
	_check("修正后同一步可重试", grid.step(world, 1, 0, [BIO]).ok and world.material_count("organic") == 3)


func _replay() -> void:
	var world := WorldState.new()
	var original := Grid.new()
	world.add_materials({"organic": 2})
	_next(original, world, 3, 0, [BIO])
	var saved: Dictionary = JSON.parse_string(JSON.stringify(original.snapshot()))
	var loaded := Grid.new()
	_check("JSON 回读保留余数和付费炉时", loaded.restore(saved, 1, [BIO])
		and loaded.snapshot() == original.snapshot())
	var detached := original.snapshot()
	detached.fuel.clear()
	_check("修改快照不影响运行中炉时", original.snapshot().fuel == {"a": 2})
	var other := WorldState.new()
	other.tick = world.tick
	other.materials = world.materials.duplicate()
	_check("重开同一步不重复推进", not loaded.step(other, 3, 0, [BIO]).ok)
	var matches := true
	for i in 10:
		var a := _next(original, world, 3, 0, [BIO])
		var b := _next(loaded, other, 3, 0, [BIO])
		matches = matches and a.ok and a == b and original.snapshot() == loaded.snapshot()
	matches = matches and world.materials == other.materials and other.material_count("organic") == 0
	_check("跨多轮燃料耗尽结果与不断档逐步一致", matches)
	var before := loaded.snapshot()
	var invalid := 0
	for pair in [["fuel", {"a": 3}], ["fuel", {"a": -1}], ["fuel", {"x": 1}], ["last_tick", 0],
			["divisor", 0], ["remainder", -1], ["remainder", 3], ["materials", {"organic": 1}]]:
		var broken := saved.duplicate(true)
		broken[pair[0]] = pair[1]
		if loaded.restore(broken, 1, [BIO]):
			invalid += 1
	_check("坏档不能延长炉时、伪造余数或覆盖已运行状态", invalid == 0 and before == loaded.snapshot())
