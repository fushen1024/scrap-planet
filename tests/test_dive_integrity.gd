extends "res://tests/test_skimmer_deep.gd"

## 转向当步仍在目标中心时，只有实体装货和主动召回能留下合法存档。
func _init() -> void:
	SaveManager.use_test_directory()
	if not _check(_fixture(true) and _advance(247).is_empty() and _view().phase == "picking",
			"抵达第一件残骸，拾取还差一步"):
		quit(1)
		return
	var pending := sim.snapshot()
	_check(_power_boat(false) and _view().phase == "returning" and _roundtrip()
			and not sim.state.water.taken.has(WRECK), "主动召回当步空返，未拾取的目标仍保留")
	_check(sim.restore(pending).ok and _advance(1).size() == 1 and _roundtrip()
			and _view().cargo == {"wet_wreck": 1}, "已拾取当步只持一件真货，重读不丢失")
	var valid := sim.snapshot()
	var lost := valid.duplicate(true)
	lost.skimmer.cargo.clear()
	lost.skimmer.picked = 0
	var result := sim.restore(JSON.parse_string(JSON.stringify(lost)))
	_check(not result.ok and result.code == &"invalid_save" and sim.snapshot() == valid,
			"目标已移除且尚未驶离时，拒绝缺失艇货并保持原实例")
	_check(sim.restore(pending).ok, "恢复到玩家抢先取件前")
	sim.state.robot.pos = sim.state.water.finds[WRECK].position
	var above := []
	sim.state.water.collect(sim.state, 0.1, above)
	var dove: bool = above.is_empty() and not sim.state.water.taken.has(WRECK) \
			and _command("water_layer", {"diving": true}).ok
	var events := sim.advance_to(248)
	var picked := events.filter(func(e): return e.type == &"waste_collected" and e.payload.waste_id == WRECK)
	var boat_claimed := events.any(func(e): return e.type == &"skimmer_collected")
	_check(dove and picked.size() == 1 and not boat_claimed and _view().phase == "returning" \
			and _view().cargo.is_empty() and sim.state.cargo == {"wet_wreck": 1}
			and sim.snapshot().skimmer.progress == pending.skimmer.progress - 1
			and _roundtrip() and sim.state.water.diving, "同拍玩家先取，空艇已返航一拍，仍可读档")
	var claimed := sim.snapshot()
	var short := claimed.duplicate(true)
	short.skimmer.deep.upgraded_tick = short.tick - short.skimmer.progress - 1
	_check(not sim.restore(short).ok and sim.snapshot() == claimed,
			"去程与回程都要计时，玩家先取也不能用少一拍的升级记录")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == 7 else 1)
