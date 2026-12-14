extends "res://tests/test_kelp_farm_journey.gd"

## 同一西岸只有一份真实海藻，手采先发生时，机组不得凭旧状态补收。
func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	var sim := _commission()
	if sim:
		_corrupt(sim.snapshot())
		_compete(sim)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _corrupt(base: Dictionary) -> void:
	for change in [{"enabled": 0}, {"level_id": 2}, {"world_seed": 38158}, {"keep": 5}, {"keep": 12},
			{"rotor": "precision_rotor/5"}, {"quota": 1}, {"harvested": 1}, {"quota": 0, "enabled": true},
			{"job": {"remaining": 599}}, {"job": {"remaining": 600, "work_credit": 1}},
			{"job": {"remaining": 600, "extra": 1}}, {"installed_tick": base.tick + 1}]:
		var bad := base.duplicate(true)
		bad.kelp_farm.merge(change, true)
		_check("拒绝异常记录 %s" % str(change), _reject(bad))
	var no_plan := base.duplicate(true)
	no_plan.harvester_license.erase("kelp_tick")
	_check("无商会图纸不认机器", _reject(no_plan))
	_check("旧版本不得夹带设备", _reject(no_plan.merged({"schema_version": 32}, true)))
	_check("空设备必须省略", _reject(base.merged({"kelp_farm": null}, true)))
	var newer := base.duplicate(true)
	newer.kelp_farm.version = 2
	_check("未来协议锁档", Simulation.new().restore(newer).code == &"unsupported_save_version")
	var view := Simulation.new()
	_check("恢复真实设备", view.restore(base).ok)
	view._preview_level = 1
	_check("预览不能签单、开机或显示可操作视图", view.query({"kind": "kelp_farm"}).is_empty()
		and not _configure(view, true))


func _compete(sim: Simulation) -> void:
	var w := sim.state
	if not _check("打开电源，自动留七株", _send(sim, "set_power", {"source_id": "starter", "enabled": true})
			and _configure(sim, true, 7, -1)):
		return
	sim.advance_to(w.tick + 20)
	var before := _farm(sim)
	var plant := sim.query({"kind": "kelp"})
	w.robot.pos = plant.target
	var hand: Dictionary = sim.query({"kind": "kelp"}).quote
	if not _check("靠近真实目标，手采先得一份", not hand.is_empty() and _send(sim, "harvest_kelp", hand)
			and not _send(sim, "harvest_kelp", hand) and _farm(sim).population == 7):
		return
	sim.advance_to(w.tick + 20)
	var held := _farm(sim)
	_check("机组释放电力、保留进度，只记手采", held.remaining == before.remaining and held.harvested == 0
		and held.stored == before.stored + 1 and w.power.view(w).kelp_lines == 0)
	var copy := Simulation.new()
	if not _check("等待状态读档同值", copy.restore(sim.snapshot()).ok and _farm(copy).remaining == held.remaining):
		return
	copy.advance_to(copy.state.tick + 1200)
	_check("自然长出盈余后接续，恰采一份", _farm(copy).harvested == 1 and _farm(copy).stored == held.stored + 1
		and _farm(copy).population == 7)
