extends "res://tests/test_renewable_industry.gd"

## S：域夹具只预置必要库存，命令和调度调用正式接口。另有真实新档旅程。
const BASIC := "factory_kit/0"
const BEST := "factory_kit/4"


func _fresh() -> void:
	sim.setup(ConfigLoader.load_level_config(0, 38157))
	sim.state.industry.discovered = {"factory_kit": true}
	sim.state.industry.products = {BASIC: 1, BEST: 1}


func _view() -> Dictionary:
	return sim.query({"kind": "auxiliary"})


func _offer(request: Dictionary) -> Dictionary:
	return sim.query({"kind": "auxiliary_quote", "request": request})


func _find() -> Dictionary:
	for y in range(24, 42):
		for x in range(4, 21):
			var q := _offer({"action": "build", "position": Vector2(x + 0.5, y + 0.5), "kit": BEST})
			if not q.is_empty():
				return q
	return {}


func _build() -> bool:
	_fresh()
	var q := _find()
	if q.is_empty() or not _command("auxiliary", q).ok:
		_check(false, "本区实体选址并支付成功")
		return false
	sim.state.robot.pos = q.port
	return true


func _load(cargo: Dictionary) -> bool:
	sim.state.cargo = cargo.duplicate()
	return _command("auxiliary", _view().unload_quote).ok


func _advance(n: int) -> Array:
	var events := []
	while n > 0:
		var step := mini(16, n)
		var data := sim._advance_automation(sim.state.tick, sim.state.tick + step)
		if not data.ok:
			_check(false, "共享调度到达本轮终点")
			break
		events.append_array(data.events)
		n -= step
	return events.filter(func(e): return e.type == &"batch_completed")


func _roundtrip() -> bool:
	var original := sim.snapshot()
	return sim.restore(JSON.parse_string(JSON.stringify(original, "", true, true))).ok and sim.snapshot() == original


func _bad(changes: Dictionary) -> bool:
	var snap := sim.snapshot()
	snap.auxiliaries.sites["1"].merge(changes, true)
	return not Simulation.new().restore(snap).ok


func _strict(q: Dictionary) -> bool:
	if q.is_empty() or not _reject("auxiliary", q.merged({"other": 1})):
		return false
	for field in q:
		var bad := q.duplicate(true)
		bad.erase(field)
		if not _reject("auxiliary", bad):
			return false
		bad[field] = float(q[field]) if q[field] is int else null
		if not _reject("auxiliary", bad):
			return false
	return true


func _construction() -> void:
	_fresh()
	var w := sim.state
	_check(_view().kits == {BASIC: 1, BEST: 1} and not _view().installed and not w.auxiliary.has_buffered(),
		"独立处理台只报价真实可用档位")
	var before := sim.snapshot()
	var q := _find()
	if not _check(not q.is_empty() and q.price == 0 and q.kit == BEST and q.quantity == 1
			and q.port == q.position + Vector2.DOWN and before == sim.snapshot(), "场址查询不扣料、真实入口在下沿"):
		return
	print("AUX seed 38157 ", q.position, " port ", q.port)
	var request := {"action": "build", "position": q.position, "kit": BEST}
	_check(_offer(request.merged({"foo": true})).is_empty() and _offer({"action": "build"}).is_empty()
		and _offer({"action": "build", "position": Vector2.INF, "kit": BEST}).is_empty()
		and _offer({"action": "build", "position": q.position, "kit": "factory_kit/5"}).is_empty()
		and _strict(q), "拒错位、错档、多缺字段与数值类型混用")
	w.industry.production.job = {"parts": {BEST: 1}}
	_check(not _view().kits.has(BEST) and _offer(request).is_empty() and _reject("auxiliary", q),
		"预留样本的精确套件档不允许抢用")
	w.industry.production.job = {}
	w.robot.pos = q.port
	_check(_reject("auxiliary", q), "施工复查实体占位，不信旧报价")
	w.robot.pos = Vector2(7.5, 26.5)
	var main := w.facilities.duplicate(true)
	var result := _command("auxiliary", q)
	if not _check(result.ok and result.events.size() == 1 and result.events[0].type == &"auxiliary_built"
			and w.industry.products == {BASIC: 1} and not w.industry.coins and w.facilities == main,
			"一件指定套件建成，不收费、不改原场"):
		return
	var f := _view()
	_check(_reject("auxiliary", q) and _offer(request).is_empty() and f.installed and f.limit == 24
		and f.batch == 6 and f.duration == 60 and f.capacity == 36 and f.kit == BEST, "每区一台，防同一报价重放")
	_check(w.get_facility(f.id).is_empty() and _reject("collect_output", {"facility_id": f.id})
		and _reject("unload_cargo", {"facility_id": f.id}), "旧投料与远程领取接口不能绕过站口")
	_check(_bad({"built_tick": 1}) and _bad({"output": {"metal": 1}}) and _bad({"x": -2})
		and _bad({"kit": "factory_kit/01"}) and _bad({"blocked": 1}) and _bad({"blocked": true}),
		"拒非法日期、凭空产出、越界、别名档和伪造堵仓")


func _cargo() -> void:
	if not _build():
		return
	var w := sim.state
	var f := _view()
	w.cargo = {"wet_net": 1, "wet_drum": 2, "wet_wreck": 1}
	_check(f.within_range and _view().unload_reason == &"wet_only" and _offer({"action": "unload"}).is_empty(),
		"所有真实水废种类在台前仍不接收")
	w.cargo = {"glass_bottle": 2, "wet_drum": 1, "circuit_board": 2}
	w.temp_capacity = 4
	w.active_buffs.capacity = 100
	var q: Dictionary = _view().unload_quote
	_check(_strict(q), "交货报价严格验证且只读")
	w.robot.pos = f.port + Vector2(2, 0)
	_check(_view().unload_reason == &"out_of_range" and _reject("auxiliary", q), "离开站口后旧交货报价失效")
	w.robot.pos = f.port
	w.cargo.glass_bottle += 1
	_check(_reject("auxiliary", q), "同站货舱内容变化后重新报价")
	var result := _command("auxiliary", _offer({"action": "unload"}))
	_check(result.ok and result.events[0].type == &"cargo_unloaded" and result.data.moved.size() == 2
		and w.cargo == {"wet_drum": 1} and w.temp_capacity == 4 and w.active_buffs.has("capacity")
		and _view().input == 9 and w.materials.is_empty(), "混装按容量只转移普通件，水废与临时货舱保留")
	_check(_load({"crushed_can": 12}) and _view().input == 21 and w.temp_capacity == 0
		and not w.active_buffs.has("capacity"), "交空才撤临时扩容")
	_check(_load({"circuit_board": 2, "glass_bottle": 1}) and _view().input == 24
		and w.cargo == {"circuit_board": 1, "glass_bottle": 1} and _view().unload_reason == &"output_full"
		and _view().unload_quote.is_empty(), "按进入顺序无关的 ID 规则整件截断，满仓保留余货")
	var row := _view()
	row.stacks.clear()
	var raw := w.auxiliary.snapshot()
	raw.sites["1"].input.clear()
	_check(_view().input == 24 and not w.auxiliary.can_idle_skip(w) and w.auxiliary.has_buffered(),
		"视图和快照副本隔离，待加工既非空闲也不能申领救济")
	_check(_bad({"input": {"wet_drum": 1}}) and _bad({"input": {"crushed_can": 25}})
		and _bad({"input": {"circuit_board": 9}}) and _bad({"input": {"crushed_can": true}}),
		"拒水废、超容、伪造单位和布尔计数")


func _power() -> void:
	if not _build():
		return
	var w := sim.state
	var f: Dictionary = w.facilities.values()[0]
	f.input = {"crushed_can": 6}
	w.active_buffs["yield"] = 400
	_check(_command("set_power", {"source_id": "starter", "enabled": false}).ok
		and _load({"glass_bottle": 6}) and _advance(20).is_empty() and _view().input == 6
		and _view().remaining == 60 and _view().job.mult == 1 and f.job.mult == 3 and f.job.remaining == 60,
		"断电锁定两笔输入，原场三倍不外溢至辅助台")
	var power := sim.query({"kind": "power"})
	_check(power.demand == 48 and power.supply == 0 and power.auxiliary_lines == 1
		and _view().collect_reason == &"empty_output", "零供电不免真实需求，不预支本地产物")
	w.add_materials({"metal": 3, "plastic": 2})
	_check(_command("power_install", {"level_id": 1, "world_seed": 38157, "kind": "solar"}).ok
		and _advance(1).is_empty() and _view().job.get("work_credit") == 500000 and _view().remaining == 60,
		"单太阳能两线分摊，得到半步")
	_check(_bad({"job": {"items": {"glass_bottle": 6}, "remaining": 60, "mult": 3}})
		and _bad({"job": {"items": {"crushed_can": 6}, "remaining": 60, "mult": 1}})
		and _bad({"job": {"items": {"glass_bottle": 6}, "remaining": 1, "mult": 1}}),
		"拒改倍率、偷换输入及缩短建台以来的最短工时")
	var old := w
	_check(_roundtrip() and _view().job.get("work_credit") == 500000, "JSON 重开保留半步与真正两笔预留")
	w = sim.state
	_check(_advance(118).is_empty() and _view().remaining == 1 and _view().input == 6
		and _view().used == 0, "最后半步不提前提交")
	var events := _advance(1)
	var board := _view()
	_check(events.size() == 2 and events[1].payload.facility_id == board.id and events[1].payload.level_id == 1
		and board.output == {"plastic": 6} and w.facilities.values()[0].output == {"metal": 18}
		and w.material_count("plastic") == 0 and _advance(2).is_empty(), "并行完成恰好两张回执，各入本地箱而不进总仓")
	_check(w.auxiliary.can_idle_skip(w) and w.auxiliary.has_buffered()
		and old.get_instance_id() != w.get_instance_id() and _strict(board.collect_quote),
		"仅成品可跳时但不视为空仓；手提签名守恒")
	var offer: Dictionary = board.collect_quote
	w.materials.plastic = 2147483642
	_check(_view().collect_reason == &"output_full" and _reject("auxiliary", offer)
		and _view().used == 6, "总仓只余五格时不能截断手提")
	w.materials.plastic = 0
	w.robot.pos = Vector2(7.5, 26.5)
	_check(_reject("auxiliary", offer), "离站不得手提")
	w.robot.pos = board.port
	_check(_roundtrip() and _reject("auxiliary", offer), "同种子同库存读档后旧回执仍无效")
	offer = _view().collect_quote
	var result := _command("auxiliary", offer)
	_check(result.ok and result.events[0].type == &"output_collected" and result.data.materials == {"plastic": 6}
		and sim.state.material_count("plastic") == 6 and not sim.state.auxiliary.has_buffered()
		and _reject("auxiliary", offer), "仅现场一次取清整箱，不重复入账")


func _blocking() -> void:
	if not _build():
		return
	_check(_load({"tangled_net": 12}) and _load({"tangled_net": 12}) and _advance(181).size() == 3
		and _view().output == {"organic": 36} and _view().input == 6 and _view().blocked,
		"三批满产物 36 后剩余输入六格，不多吞一批")
	_check(sim.query({"kind": "power"}).demand == 0 and _roundtrip() and _advance(80).is_empty()
		and _view().input == 6 and _view().blocked, "堵仓零需求，连同输入完整重开")
	_check(_command("auxiliary", _view().collect_quote).ok and _advance(59).is_empty()
		and _view().remaining == 1 and _advance(1).size() == 1 and _view().output == {"organic": 12}
		and sim.state.material_count("organic") == 36, "取完后下一步接续，24 件共 48 有机不重不漏")


func _simultaneous() -> void:
	if not _build():
		return
	var w := sim.state
	var f: Dictionary = w.facilities.values()[0]
	w.cargo = {"crushed_can": 6}
	var q: Dictionary = _view().unload_quote
	var held := w.reserve_batch(w.cargo, f)
	_check(held.ticket != 0 and _reject("auxiliary", q) and w.cargo == {"crushed_can": 6}
		and _view().input == 0 and f.input.is_empty(), "旧场已预留的同一舱实货，辅台不得夺取")
	w.cancel_batch(held.ticket)
	_check(_command("auxiliary", q).ok and _reject("auxiliary", q) and w.cargo.is_empty()
		and _view().input == 6 and f.input.is_empty(), "撤销旧场票据后，只允许一次真实转移")
	w.add_device("fixture", f.pos, 4)
	var d := w.get_device("fixture")
	d.cargo = {"glass_bottle": 4}
	d.cargo_used = 4
	d.mode = "return"
	d.paused = true
	_check(_advance(1).is_empty() and d.cargo.is_empty() and d.cargo_used == 0
		and _view().stacks == {"crushed_can": 6} and f.input == {"glass_bottle": 4},
		"返航机队即使暂停也仅卸入旧主厂，不代交辅台")
	_check(_advance(59).size() == 2 and f.output == {"plastic": 4} and _view().output == {"metal": 6},
		"设备与手交并行，真实物料只入各自的箱")
	var first: Dictionary = _view().collect_quote
	var original := _view()
	w.cargo = {"crushed_can": 6}
	_check(_reject("auxiliary", q) and _command("auxiliary", _view().unload_quote).ok
		and _reject("auxiliary", first), "同库存再次开批不复用原交料及提取凭据")
	_check(_advance(60).size() == 1 and _view().used == 12 and _reject("auxiliary", original.collect_quote)
		and w.materials.is_empty(), "成品变更重新核单，不用旧预览领取新货")
	_check(_command("auxiliary", _view().collect_quote).ok and w.materials == {"metal": 12}
		and f.output == {"plastic": 4} and not w.auxiliary.has_buffered(), "两批只取辅箱，不动机队实产")


func _init() -> void:
	SaveManager.use_test_directory()
	_construction()
	_cargo()
	_power()
	_blocking()
	_simultaneous()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
