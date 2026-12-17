extends SceneTree

## 05.3 / G08：只验证全局电源账本；模拟入口和触控另行覆盖。
const System := preload("res://core/power_system.gd")
var passed := 0
var failed := 0


func _init() -> void:
	_baseline()
	_installation()
	_geography()
	_biomass()
	_storage()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)


func _world(level := 1) -> WorldState:
	var world := WorldState.new()
	world.setup(ConfigLoader.load_level_config(level - 1))
	return world


func _next(system: System, world: WorldState, count: int) -> Dictionary:
	world.tick += 1
	return system.step(world, count)


func _request(w: WorldState, kind: String) -> Dictionary:
	return {"world_seed": w.world_seed, "level_id": w.level_id, "kind": kind}


func _switch(system: System, world: WorldState, id: String, enabled: bool) -> Dictionary:
	return system.set_enabled(world, {"source_id": id, "enabled": enabled})


func _baseline() -> void:
	var p := System.new()
	var w := _world()
	var v := p.view(w)
	_check("全局基地默认开启，仅提供一次 96", v.starter_enabled and v.base_supply == 96
		and v.supply == 96 and v.installed.is_empty() and v.sites.is_empty())
	var idle := _next(p, w, 0)
	_check("零负载不耗能，效率为一", idle.ok and idle.demand == 0 and idle.efficiency == 1)
	var full := _next(p, w, 4)
	_check("四条在制线满速", full.ok and full.demand == 96 and full.work_units == 1000000)
	var short := _next(p, w, 5)
	_check("第五条线触发统一降速", short.ok and short.work_units == 800000 and p.view(w).lines == 5)
	var before := p.snapshot()
	var rejects := 0
	for value in [true, -1, 23, 1.5, "1", INF, NAN]:
		var bad := p.step(w, value)
		if not bad.ok and bad.work_units == 0 and bad.code == &"invalid_load":
			rejects += 1
	_check("越界与伪造负载不占用时钟", rejects == 7 and p.snapshot() == before)
	_check("同一模拟步不重复授予工作量", not p.step(w, 1).ok and p.snapshot() == before)
	var disabled := _switch(p, w, "starter", false)
	_check("停用基地一次且同步只读读数", disabled.ok and disabled.events.size() == 1
		and disabled.events[0].type == &"power_changed" and p.view(w).base_supply == 0
		and _switch(p, w, "starter", false).code == &"unchanged")
	_check("完全断电暂停生产", _next(p, w, 1).work_units == 0 and p.view(w).efficiency == 0.0)
	_check("无需材料即可恢复基地", _switch(p, w, "starter", true).ok
		and _next(p, w, 1).work_units == 1000000 and w.materials.is_empty())


func _installation() -> void:
	var p := System.new()
	var w := _world()
	var req := _request(w, "solar")
	var initial := p.snapshot()
	_check("空仓无法建站", p.install(w, req).code == &"insufficient_materials" and w.materials.is_empty())
	w.add_materials({"metal": 3, "plastic": 2})
	var good := w.materials.duplicate()
	var all_rejected := true
	for patch in [{"world_seed": 1}, {"level_id": 2}, {"kind": "other"}, {"kind": true},
			{"output": 999}, {"cost": {}}, {"terrain_permille": 9999}, {"level_id": 1.0}]:
		var denied := p.install(w, req.merged(patch, true))
		all_rejected = all_rejected and not denied.ok and denied.events.is_empty()
	_check("拒绝错区、串种、改价及注入输出", all_rejected and initial == p.snapshot() and w.materials == good)
	w.industry.production.job = {"cost": {"metal": 1}}
	_check("装机不得使用生产预留", not p.install(w, req).ok and w.materials == good)
	w.industry.production.job = {}
	var offer: Dictionary = p.view(w).offers[0]
	offer.cost.metal = 0
	var installed := p.install(w, req)
	_check("修改读模型不能改价，初次安装一次扣清", installed.ok and installed.events.size() == 1
		and installed.events[0].tick == w.tick and w.material_count("metal") == 0 and w.material_count("plastic") == 0)
	var v := p.view(w)
	_check("河岸太阳能提供 24，安装立刻可见", v.installed.get("source_id") == "region_01"
		and v.installed.power == 24 and v.supply == 120)
	w.add_materials({"metal": 6, "plastic": 4})
	var after := w.materials.duplicate()
	_check("同区域重复装机或换装不扣第二次", p.install(w, req).code == &"site_occupied"
		and not p.install(w, _request(w, "wind")).ok and w.materials == after)
	_check("未知电源和伪布尔不影响状态", not _switch(p, w, "region_02", false).ok
		and not p.set_enabled(w, {"source_id": "starter", "enabled": 0}).ok and p.view(w).supply == 120)
	if not v.installed.is_empty():
		v.installed.enabled = false
		v.sites[0].power = 200
	_check("站点视图与权威数据隔离", p.view(w).installed.get("enabled", false) and _next(p, w, 5).work_units == 1000000)


func _geography() -> void:
	var p := System.new()
	var w := _world(5)
	w.add_materials({"metal": 30, "plastic": 20})
	var prev := w.materials.duplicate()
	_check("沙丘无水力条件，拒绝且不扣料", p.install(w, _request(w, "hydro")).code == &"terrain_forbidden"
		and w.materials == prev and not p.view(w).offers[2].allowed)
	_check("沙丘太阳能按真实地貌增至 36", p.install(w, _request(w, "solar")).ok and p.view(w).installed.power == 36)
	w.level_id = 6
	_check("丘陵风力 36，两个区域只计一次基地供给", p.install(w, _request(w, "wind")).ok
		and p.view(w).installed.power == 36 and _next(p, w, 7).supply == 168)
	w.level_id = 2
	_check("河岸水力可用，离开原区发电仍有效", p.install(w, _request(w, "hydro")).ok
		and _next(p, w, 9).supply == 204 and p.view(w).sites.size() == 3)
	_check("远区停机不拆站", _switch(p, w, "region_05", false).ok and _next(p, w, 9).supply == 168)
	w.level_id = 9
	var offers: Array = p.view(w).offers
	_check("森林区四种设备的地形差异", offers.size() == 4 and offers[0].power == 18
		and offers[1].power == 18 and not offers[2].allowed and offers[3].power == 60)


func _biomass() -> void:
	var p := System.new()
	var w := _world()
	w.add_materials({"metal": 3, "plastic": 2, "organic": 2})
	p.install(w, _request(w, "biomass"))
	w.industry.production.job = {"cost": {"organic": 1}}
	_check("基地可覆盖的负载不会烧料", _next(p, w, 4).fuel_spent == 0 and w.material_count("organic") == 2)
	var burn := _next(p, w, 6)
	_check("补缺仅扣可用的一份有机", burn.ok and burn.supply == 144 and burn.fuel_spent == 1
		and p.view(w).fuel_available == 0 and p.view(w).installed.fuel_left == 299)
	var before := p.snapshot()
	_check("重复调度不耗炉时或材料", not p.step(w, 6).ok and before == p.snapshot() and w.material_count("organic") == 1)
	_switch(p, w, "region_01", false)
	_check("停炉时保留已付炉时", _next(p, w, 6).supply == 96 and p.view(w).installed.get("fuel_left") == 299)
	var copy := System.new()
	var loaded := copy.restore(JSON.parse_string(JSON.stringify(p.snapshot())), w.tick, 1, {}, 15)
	_check("停炉存档回读无重复扣料", loaded and copy.snapshot() == p.snapshot() and w.material_count("organic") == 1)
	_switch(copy, w, "region_01", true)
	var covered := true
	for i in 299:
		var next := _next(copy, w, 6)
		covered = covered and next.ok and next.supply == 144 and next.fuel_spent == 0
	_check("重新启动恰好使用余下 299 步", covered and copy.view(w).installed.get("fuel_left") == 0)
	var shortage := _next(copy, w, 6)
	_check("保护最后的预留不能空烧", shortage.ok and shortage.fuel_starved
		and copy.view(w).fuel_starved and w.material_count("organic") == 1)
	w.industry.production.job.clear()
	_check("解除预留后只扣一次", _next(copy, w, 6).fuel_spent == 1 and w.material_count("organic") == 0)


func _storage() -> void:
	var p := System.new()
	var w := _world()
	_check("旧档迁移在原步号建立空能源账本", p.restore(null, 1807, 1, {}, 14)
		and p.snapshot().grid.last_tick == 1807 and p.view(w).base_supply == 96)
	var fresh := System.new()
	_check("旧档迁移未推进也能立即保存再打开", fresh.restore(p.snapshot(), 1807, 1, {}, 15))
	w.tick = 1807
	w.add_materials({"metal": 3, "plastic": 2})
	p.install(w, _request(w, "solar"))
	_switch(p, w, "starter", false)
	var saved := p.snapshot()
	var decoded: Dictionary = JSON.parse_string(JSON.stringify(saved))
	_check("未到访区域不能凭空装机", not fresh.restore(decoded, 1807, 2, {}, 15))
	_check("已访问远区可回读同一供电状态", fresh.restore(decoded, 1807, 2, {"1": {"level_id": 1}}, 15)
		and fresh.snapshot() == saved)
	_check("不能降级重置装机或关闭的基地", not fresh.restore(saved, 1807, 1, {}, 14))
	var intact := fresh.snapshot()
	var valid := true
	for bad in [null, {}, saved.merged({"starter_enabled": 1}, true), saved.merged({"supply": 100}),
			saved.merged({"sites": {"01": {"kind": "solar", "enabled": true}}}, true),
			saved.merged({"sites": {"1": {"kind": "solar", "enabled": true, "fuel": 1}}}, true),
			saved.merged({"sites": {"1": {"kind": "unknown", "enabled": true}}}, true),
			saved.merged({"sites": {"1": {"kind": "wind", "enabled": 0}}}, true)]:
		valid = valid and not fresh.restore(bad, 1807, 1, {}, 15)
	_check("拒绝缺项和损坏配置，且不覆盖活动电源", valid and fresh.snapshot() == intact)
	if saved.sites.has("1"):
		saved.sites["1"].enabled = false
	_check("快照与已恢复对象不共享可变站点", p.snapshot().sites.get("1", {}).get("enabled", false)
		and fresh.snapshot().sites.get("1", {}).get("enabled", false))
