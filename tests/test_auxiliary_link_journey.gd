extends "res://tests/test_auxiliary_storage.gd"

## 仅预置建造用套件、星币和待交料。双端交接、报价、调度、切区与离线均走正式接口。
const Base := preload("res://core/base_construction.gd")


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_round_trip()
	_hold()
	_partial()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _link(sim: Simulation) -> Dictionary:
	return sim.query({"kind": "auxiliary"}).link


func _link_command(sim: Simulation, quote: Dictionary) -> bool:
	return sim.submit({"type": "auxiliary", "payload": quote}).ok


func _prep(amount: int) -> Simulation:
	var sim := _built(amount)
	if sim == null:
		return null
	var w := sim.state
	var main: Dictionary = w.facilities.values()[0]
	w.industry.coins = 500
	w.robot.pos = main.pos + Vector2.DOWN
	w.add_cargo("tangled_net", 12)
	if not sim.submit({"type": "unload_cargo", "payload": {"facility_id": main.id}}).ok:
		return null
	return sim


## v31 当时没有探索集合和显式水层，保留同场、同台、同货的历史格式。
func _v31(raw: Dictionary) -> Dictionary:
	var old := raw.duplicate(true)
	old.schema_version = 31
	old.erase("visited")
	old.erase("waypoints")
	old.water.erase("diving")
	return old


func _round_trip() -> void:
	var sim := _prep(6)
	if not _check("两处实际交料，主场十二件辅台六件", sim != null and sim.state.facilities.values()[0].input == {"tangled_net": 12}):
		return
	var before := sim.snapshot()
	var old := _v31(before)
	var migrated := Simulation.new()
	_check("v31 读入不免费接线，原台原物保留", migrated.restore(old).ok and not _link(migrated).connected
		and migrated.snapshot().auxiliaries == before.auxiliaries)
	var plan := _link(sim)
	var q: Dictionary = plan.quote
	var price: int = plan.price
	var ticks: int = plan.ticks
	_check("按实际陆地路径收费，两端对应真实场口", price > 0 and price == plan.path.size() - 1
		and plan.path.front() == sim.state.facilities.values()[0].pos
		and plan.path.back() == sim.query({"kind": "auxiliary"}).port and ticks == 6 * price)
	_check("错价或附带未知字段不能扣款", not _link_command(sim, q.merged({"price": 0}, true))
		and not _link_command(sim, q.merged({"skip": true})) and sim.snapshot() == before)
	if not _check("接线仅扣一次，线路锁住主场迁址", _link_command(sim, q) and not _link_command(sim, q)
			and sim.state.industry.coins == 500 - price and Base._busy(sim.state)):
		return
	var stale: Dictionary = _link(sim).remove_quote
	var view: Dictionary = sim.query().auxiliary.link
	view.path.clear()
	_check("图上路径为副本", sim.query().auxiliary.link.path.size() == price + 1)
	sim.advance_to(1)
	var row := _link(sim)
	var f: Dictionary = sim.state.facilities.values()[0]
	if not _check("只发多余六件，主场在制留在原位", row.feed.count == 6 and row.feed.remaining == ticks
			and f.input == {"tangled_net": 6} and f.job.items == f.input):
		return
	_check("货已发出，先前的拆线报价被拒绝", not _link_command(sim, stale) and row.remove_quote.is_empty())
	var start := sim.snapshot()
	var ref: Dictionary = start.auxiliaries.sites["1"].link
	for change in [{"x": ref.x + 1}, {"cells": ref.cells + 1}, {"enabled": 1}, {"built_tick": 1},
			{"feed": {"remaining": ticks + 1, "packet": {"tangled_net": 6}}},
			{"feed": {"remaining": ticks, "packet": {"wet_drum": 1}}},
			{"feed": {"remaining": ticks, "packet": {"tangled_net": 7}}},
			{"back": {"remaining": ticks, "packet": {"metal": 1}}}]:
		_check("拒绝伪造线路 %s" % str(change), _reject(_mutated(start, {"link": ref.merged(change, true)})))
	var forged := _v31(start)
	_check("旧协议拒绝偷带线路", _reject(old.merged({"auxiliaries": forged.auxiliaries}, true)))
	var fork := Simulation.new()
	if not _check("在途 JSON 往返一致，仍有实际货物", fork.restore(JSON.parse_string(JSON.stringify(start, "", true, true))).ok
			and fork.snapshot().auxiliaries == start.auxiliaries and fork.state.auxiliary.has_buffered()):
		return
	_check("暂停保留已发货物", _link_command(fork, _link(fork).quote) and not _link(fork).enabled)
	fork.advance_to(ticks)
	_check("到达前一步不交付，停发期间不另发回运", _link(fork).feed.remaining == 1 and _link(fork).back.count == 0)
	var delivery := fork.advance_to(ticks + 1).filter(func(e): return e.type == &"auxiliary_delivery")
	_check("按时卸包且发出一次事件", delivery.size() == 1 and delivery[0].payload.items == {"tangled_net": 6}
		and _link(fork).feed.count == 0)
	_check("停空后拆线不退款，恢复迁址", _link_command(fork, _link(fork).remove_quote)
		and not Base._busy(fork.state) and fork.state.industry.coins == 500 - price)
	if not _check("带货出区保存，无驻留机队的原区仍在工作", _move(sim, 2) and SaveManager.save(sim) and sim._remote.running.has("1")):
		return
	var online := Simulation.new()
	if not _check("跨区在途可重开", online.restore(sim.snapshot()).ok):
		return
	var events := online.advance_to(1801)
	var deliveries := events.filter(func(e): return e.type == &"auxiliary_delivery")
	var expected := online.snapshot()
	_check("跨区送六件废品，回运四包材料，均来自原区", deliveries.size() == 5
		and deliveries.all(func(e): return e.payload.level_id == 1 and e.payload.automatic))
	var cold := _cold(60)
	if not _check("离线60秒与在线同一时刻的场、台及在途货物完全相同", cold.phase == &"done"
			and cold.simulation.snapshot().auxiliaries == expected.auxiliaries
			and cold.simulation.snapshot().regions["1"].facilities == expected.regions["1"].facilities
			and cold.simulation.state.tick == 1801):
		return
	var returned: Simulation = cold.simulation
	if not _check("回原区，十八件网恰得三十六有机，未代领", returned.state.level_id == 2 and _move(returned, 1)
			and returned.state.level_id == 1
			and returned.state.facilities.values()[0].output == {"organic": 36}
			and returned.snapshot().materials == before.materials and not returned.state.auxiliary.has_buffered()):
		return
	_check("只有手提主场才入总库", _take(returned) and not _take(returned)
		and returned.state.material_count("organic") == 36)


func _take(sim: Simulation) -> bool:
	var main: Dictionary = sim.state.facilities.values()[0]
	sim.state.robot.pos = main.pos + Vector2.DOWN
	return sim.submit({"type": "collect_output", "payload": {"facility_id": main.id}}).ok


func _hold() -> void:
	var sim := _prep(12)
	if not _check("为满仓旅程建台接线", sim != null and _link_command(sim, _link(sim).quote)):
		return
	sim.advance_to(1800)
	var link := _link(sim)
	_check("主场满仓，六份留包六份留台", link.back.blocked and link.back.count == 6
		and sim.query({"kind": "auxiliary"}).used == 6 and sim.state.facilities.values()[0].output == {"organic": 36})
	_check("返回清单提示领取主场出料", sim.query({"kind": "return_status"}).rows.any(
		func(r): return r.action == "领取主场出料"))
	var original := sim.snapshot()
	var reload := Simulation.new()
	if not _check("重开仍保留待卸包", reload.restore(original).ok and _link(reload).back.blocked):
		return
	reload.advance_to(1810)
	_check("满仓等待无复制，领取后恢复", reload.snapshot().auxiliaries == original.auxiliaries and _take(reload))
	reload.advance_to(1811 + int(link.ticks))
	_check("两包送完，总量四十八份", _take(reload) and reload.state.material_count("organic") == 48
		and not reload.state.auxiliary.has_buffered())


func _partial() -> void:
	var sim := _prep(22)
	if not _check("辅助台只余两格，允许发包", sim != null and _link_command(sim, _link(sim).quote)):
		return
	var transfer := preload("res://core/auxiliary_transfer.gd")
	var site: Dictionary = sim.state.auxiliary._sites["1"]
	var pack := {"tangled_net": 6}
	_check("放不下整包时零转移且无遗留预留", not transfer._unload_input(sim.state, pack, site)
		and pack == {"tangled_net": 6} and site.input == {"tangled_net": 22} and sim.state._reservations.is_empty())
	var main := {"job": {"items": {"tangled_net": 6}, "mult": 1}, "output": {"organic": 22}}
	var back := {"organic": 6}
	_check("回运不能挤占在制品预留空间", not transfer._unload_output(sim.state, back, main)
		and back == {"organic": 6} and main.output == {"organic": 22})
