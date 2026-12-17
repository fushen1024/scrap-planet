extends SceneTree

## 06.1 / 06.3：地图来自项目配置和 Simulation 快照。种群、质量和负荷仅为合成输入。
## 全部状态在内存中，不读写存档，不表示生态玩法已经接入主场景。
const Planet := preload("res://systems/eco/planet_recovery.gd")
const LegacyFixture := preload("res://tests/test_planet_integration.gd")
const EXPECTED := 57
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	SaveManager.use_test_directory()
	_survey(Planet.new())
	_global(Planet.new())
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _survey(planet: RefCounted) -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0))
	_check("空世界和未初始化对象不能完成", planet.advance({}, {}, {}).is_empty() and planet.snapshot().is_empty())
	_check("拒绝负世界种子", not planet.setup(-1))
	_check("按正式配置建立清理清单", planet.setup(sim.state.world_seed))
	var initial := sim.snapshot()
	var before := initial.duplicate(true)
	var report: Dictionary = planet.survey(initial)
	_check("20 个区域加西侧水域，岸线零列不重复计面积",
		report.regions.size() == 21 and report.area == 20 * 64 * 64 + 48 * 64)
	_check("未到访区域也计入分母", report.total == 1312 + 23 and report.remaining == report.total
		and report.regions.region_20.remaining == 58)
	_check("西侧按水域真实生成记录计数", report.regions.west_water.total == sim.state.water.finds.size())
	_check("草地不能省去种群目标，旧工业区可保留硬地",
		not report.regions.region_1.industrial and report.regions.region_3.industrial)
	_check("调查不改动原快照", initial == before)
	report.regions.region_1.area = 0
	_check("返回值不泄露权重引用", planet.survey(initial).regions.region_1.area == 4096)
	var first: String = sim.state.wastes.keys()[0]
	sim.state.take_one_waste(first)
	_check("清理按实物而非浮点污染百分比结算", planet.survey(sim.snapshot()).remaining == 1334)
	if not LegacyFixture.legacy_fixture_access(sim, 2):
		_check("历史夹具可合法进入第二区", false)
		return
	_check("真实切区后仍计入原区域", sim.load_level(ConfigLoader.load_level_config(1)).ok
		and planet.survey(sim.snapshot()).regions.region_1.remaining == 35)
	_check("JSON 数字读回仍能调查", planet.survey(JSON.parse_string(JSON.stringify(sim.snapshot()))).remaining == 1334)
	var bad := sim.snapshot()
	bad.regions["2"] = initial
	_check("当前区域在远区重复时拒绝", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.regions["99"] = initial
	_check("拒绝未知区域", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.regions["1"].level_id = 2
	_check("拒绝错配远区身份", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.waste.append(bad.waste[0])
	_check("重复陆地实体不能污染计数", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.waste[0].remaining = -1
	_check("负剩余量不能抵消其他废品", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.water.equipment = 2
	bad.water.taken = [sim.state.water.finds.keys()[0], sim.state.water.finds.keys()[0]]
	_check("重复水域 ID 拒绝计数", planet.survey(bad).is_empty())
	bad.water.equipment = 1
	bad.water.taken = ["water_-35_26"]
	_check("无潜水能力不能计入深海清理", planet.survey(bad).is_empty())
	bad.water.taken = ["water_fake"]
	_check("不存在的水域 ID 拒绝计数", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.erase("water")
	_check("缺少水域不能忽略", planet.survey(bad).is_empty())
	bad = sim.snapshot()
	bad.world_seed = 0
	_check("异种子快照拒绝使用", planet.survey(bad).is_empty())


## 模拟所有区域已清完的边界，直接消耗地面记录，不模拟玩家的装备、商店和生产流程。
func _clean_world(seed_value: int) -> Dictionary:
	var sim := Simulation.new()
	var levels := ConfigLoader.load_level_list()
	sim.setup(ConfigLoader.load_level_config(0, seed_value))
	if not LegacyFixture.legacy_fixture_access(sim, levels.size()):
		return {}
	for i in levels.size():
		if i > 0 and not sim.load_level(ConfigLoader.load_level_config(i, seed_value)).ok:
			return {}
		for id in sim.state.wastes.keys():
			sim.state.take_one_waste(id)
	sim.state.water.equipment = WorldState.Water.DEEP
	for id in sim.state.water.finds:
		sim.state.water.taken[id] = true
	sim.state.tick = 123
	return sim.snapshot()


func _global(planet: RefCounted) -> void:
	var world := _clean_world(101)
	_check("自选种子生成的真实地图支持清单", not world.is_empty() and planet.setup(101))
	var report: Dictionary = planet.survey(world)
	_check("西侧与全部陆地区域均清完", not report.is_empty() and report.remaining == 0)
	# 只验证评估边界；所用目标、种群和工业负荷不是当前游戏中的真实生产状态。
	var goals := {}
	var facts := {}
	for key in report.regions:
		var species := {} if report.regions[key].industrial else {"plant": 50, "animal": 10}
		goals[key] = {"quality": 10000, "species": species}
		facts[key] = {"quality": 10000, "populations": species.duplicate(), "industrial_load": 0}
	_check("没有目标和生态事实时不能只靠清理通关", planet.advance(world, {}, {}).is_empty())
	var invalid := world.duplicate(true)
	invalid.regions["999"] = invalid.regions["3"]
	_check("外来区域不可触发结局", planet.advance(invalid, goals, facts).is_empty())
	var bad := goals.duplicate(true)
	bad.erase("region_19")
	_check("缺少地区目标时失败关闭", planet.view(world, bad, facts).is_empty())
	bad = goals.duplicate(true)
	bad.region_2.species.clear()
	_check("非工业生态区不能省略必需物种", planet.view(world, bad, facts).is_empty())
	bad = goals.duplicate(true)
	bad.west_water.species.plant = 0
	_check("零物种门槛不能作为满分", planet.view(world, bad, facts).is_empty())
	bad = facts.duplicate(true)
	bad.region_77 = bad.region_1
	_check("多余的区域不能影响分母", planet.view(world, goals, bad).is_empty())
	bad = facts.duplicate(true)
	bad.region_1.erase("industrial_load")
	_check("未提供工业统计不等于已治理", planet.view(world, goals, bad).is_empty())
	bad = facts.duplicate(true)
	bad.region_3.industrial_load = -1
	_check("负工业负荷拒绝", planet.view(world, goals, bad).is_empty())
	bad = facts.duplicate(true)
	bad.region_1.populations.plant = 1.5
	_check("种群必须为整数", planet.view(world, goals, bad).is_empty())
	bad.region_1.populations.plant = 1.0e30
	_check("过大种群不能溢出计分", planet.view(world, goals, bad).is_empty())
	bad.region_1.populations.plant = INF
	_check("非有限种群拒绝", planet.view(world, goals, bad).is_empty())
	bad = facts.duplicate(true)
	bad.region_1.quality = NAN
	_check("非有限环境质量拒绝", planet.view(world, goals, bad).is_empty())
	bad.region_1.quality = 10001
	_check("环境质量不可越界", planet.view(world, goals, bad).is_empty())
	var last := world.duplicate(true)
	last.water.taken.erase("water_-35_26")
	_check("全部陆地达标后仍差最后一份海底废品", not planet.view(last, goals, facts).complete
		and planet.advance(last, goals, facts).is_empty())
	last = world.duplicate(true)
	last.regions.erase("1")
	_check("缺少任何远区进度不能触发结局", not planet.view(last, goals, facts).complete
		and planet.advance(last, goals, facts).is_empty())
	facts.region_3.industrial_load = 1
	_check("有负荷的工业地不算达标", not planet.view(world, goals, facts).complete
		and planet.advance(world, goals, facts).is_empty())
	facts.region_3.industrial_load = 0
	facts.region_1.populations = {"plant": 999}
	_check("多余植株不能抵消缺少动物", not planet.view(world, goals, facts).complete
		and planet.advance(world, goals, facts).is_empty())
	facts.region_1.populations[&"animal"] = 10
	_check("模拟层 StringName 与配置 JSON 的同名物种一致", planet.view(world, goals, facts).get("complete", false))
	facts.region_1.populations = {"plant": 999, "animal": 10}
	facts.west_water.quality = 5000
	var health: Dictionary = planet.view(world, goals, facts)
	_check("按土地与水域面积加权，不按区域数平均",
		is_equal_approx(health.ratio, 1.0 - 0.5 * (48.0 * 64.0) / report.area))
	facts.west_water.quality = 9999
	health = planet.view(world, goals, facts)
	_check("全球 99.999% 仍不显示 100%，也不通关", health.ratio > 0.99999
		and health.display_basis_points == 9999 and health.display_percent == 99 and not health.complete
		and planet.advance(world, goals, facts).is_empty())
	facts.west_water.quality = 10000
	health = planet.view(world, goals, facts)
	_check("允许合规工业区，纯查询不触发事件", health.complete and health.display_percent == 100
		and health.display_basis_points == 10000 and health.completed_tick == -1)
	_latch(planet, world, goals, facts)


func _latch(planet: RefCounted, world: Dictionary, goals: Dictionary, facts: Dictionary) -> void:
	var damaged := world.duplicate(true)
	damaged.tick = -1
	_check("非法模拟步不能产生结局", planet.advance(damaged, goals, facts).is_empty())
	var events: Array = planet.advance(world, goals, facts)
	_check("首次精确达标仅发一次事件", events.size() == 1 and events[0].type == &"planet_restored"
		and events[0].tick == 123 and events[0].payload.world_seed == 101)
	_check("同一边界重复结算无新事件", planet.advance(world, goals, facts).is_empty())
	_check("不能通过再次初始化清空结局", not planet.setup(101))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(planet.snapshot()))
	var loaded: RefCounted = Planet.new()
	_check("保存后可从 JSON 恢复达标记录", loaded.setup(101) and loaded.restore(saved, world.tick))
	_check("重启后不再触发结局", loaded.advance(world, goals, facts).is_empty())
	world.tick = 124
	facts.region_3.industrial_load = 1
	var health: Dictionary = loaded.view(world, goals, facts)
	_check("继续经营允许污染反弹，历史事件不撤销", not health.complete and health.ratio < 1.0
		and health.completed_tick == 123 and loaded.advance(world, goals, facts).is_empty())
	facts.region_3.industrial_load = 0
	_check("恢复满值也不二次通关", loaded.view(world, goals, facts).complete
		and loaded.advance(world, goals, facts).is_empty())
	var bad := saved.duplicate()
	bad.completed_tick = -1
	_check("已达标记录拒绝回退为未达标", not loaded.restore(bad, world.tick))
	bad = saved.duplicate()
	bad.world_seed = 0
	_check("不同世界的历史不可混用", not loaded.restore(bad, world.tick))
	bad = saved.duplicate()
	bad.version = 2
	_check("未知版本不可静默覆盖", not loaded.restore(bad, world.tick))
	_check("拒绝未来结局且不破坏已有记录", not loaded.restore(saved, 122)
		and loaded.snapshot().completed_tick == 123)
