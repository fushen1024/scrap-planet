extends "res://tests/test_bearing_purchase.gd"

## AV 继续/暂停只允许自动生产。用旧旅程实走的带电炉与在制轴承，不捏造库存、余额或排程。
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const LEGACY := "res://tests/fixtures/auxiliary_v28.json"
const HASH := "6533838d6da8e9a6a31bbc8bd9824945169fc12739dcf98ac85769e4ce8dce80"
const START := 1700000000
const RESEARCH := {"target": "bearing", "amounts": [4, 1, 0]}
const REF := {"id": "plan_1", "rev": 1}


func _fund() -> bool:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory() or FileAccess.get_sha256(LEGACY) != HASH:
		return false
	var path := SaveManager.path(SaveManager.SAVE)
	if DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) != OK:
		return false
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok or SaveManager.recovered:
		return false
	sim = opened.simulation
	return sim.state.industry.coins == 0 and sim.state.industry.production.job.remaining == 80 \
		and _command("trade", {"action": "sell", "id": "bearing/0"}).ok \
		and sim.state.industry.coins == 10 and _price().price == 10 and SaveManager.save(sim)


func _locked(scene: Simulation) -> bool:
	var before := scene.snapshot()
	var direct := scene.state.merchants.buy_quote(scene.state, {"merchant_id": OTHER, "id": SKU})
	var bid := scene.query({"kind": "merchant_buy_quote", "merchant_id": OTHER, "id": SKU})
	var board: Dictionary = scene.query({"kind": "merchants", "trade_quotes": true}).merchants[0]
	var shop: Dictionary = scene.query({"kind": "industry", "merchant": {}, "trade_quotes": true}).market.merchants[0]
	var buy := scene.submit({"type": "merchant_buy", "payload": direct})
	var trial := scene.submit({"type": "manufacture", "payload": RESEARCH})
	var edit := scene.submit({"type": "blueprint", "payload": REF.merged({"action": "update"})})
	print("AV LOCK bid=", not bid.is_empty(), " buy=", buy.ok, " trial=", trial.ok, " edit=", edit.ok)
	return not direct.is_empty() and bid.is_empty() and board.get("production_blueprint", {}).get("quote", {}).is_empty() \
		and shop.get("production_blueprint", {}).get("quote", {}).is_empty() and not buy.ok and not trial.ok and not edit.ok \
		and buy.events.is_empty() and trial.events.is_empty() and edit.events.is_empty() and scene.snapshot() == before


func _lease() -> void:
	if not _check(_fund(), "实走旧档回收实际试制品，准备核对 10 币购图"):
		return
	var hold := SaveManager.suspend(sim)
	_check(hold.ok and _locked(sim), "前台暂停时冻结手动购图、试制、改版和三条查询入口")
	_check(hold.ok and SaveManager.cancel_suspend(sim, hold.lease) and not _price().is_empty(),
		"正常交还租约后恢复手动权限")
	var candidate := SaveManager.prepare_continue(1, START + 3)
	_check(candidate.ok and _locked(candidate.simulation), "有正时长的冷继续候选不接手动研究或购图")


func _finish(job) -> Dictionary:
	var current: Dictionary = job.progress()
	for i in 60:
		if current.phase != &"running":
			break
		current = job.pump()
	return current


## 模拟绕开场景的合法模型调用，必须看到整段结算被拒，不能只拦前台按钮。
func _bypass(action: String, resume := false) -> bool:
	var p := REF
	if action == "delete":
		if not _command("blueprint", REF.merged({"action": "copy"})).ok or not SaveManager.save(sim):
			return false
		p = REF.merged({"id": "plan_2"}, true)
	var settlement := Settlement.new()
	var hold := SaveManager.suspend(sim) if resume else {}
	if resume and not hold.ok:
		return false
	var before := SaveManager._revision(1)
	var opening := settlement.begin_resume(sim, hold.lease, START + 3) if resume else settlement.begin(1, START + 3)
	if opening.phase != &"running" or settlement._candidate == sim or (resume and not _locked(settlement._candidate)):
		return false
	var candidate: Simulation = settlement._candidate
	var w := candidate.state
	var b = w.industry.production
	var done := false
	match action:
		"buy":
			var q := w.merchants.buy_quote(w, {"merchant_id": OTHER, "id": SKU})
			done = w.merchants.buy(w, q).ok
		"trial":
			done = w.industry.manufacture(w, RESEARCH).ok
		"rename":
			done = b.edit(REF.merged({"action": "rename", "name": "临时"})) == &""
		"toggle":
			done = b.edit({"action": "stop"}) == &"" and b.edit(REF.merged({"action": "start"})) == &""
		_:
			done = b.edit(p.merged({"action": action})) == &""
	if not done:
		return false
	var report := _finish(settlement)
	print("AV DIRECT ", "resume " if resume else "cold ", action, " ", report.phase, " same_slot=", SaveManager._revision(1) == before)
	return not report.ok and report.phase == &"failed" and report.report.is_empty() \
		and report.simulation == null and SaveManager._revision(1) == before


func _clean(resume: bool) -> void:
	var mode := "同进程恢复" if resume else "冷继续"
	if not _check(_fund() and _command("merchant_buy", _price()).ok
			and _command("blueprint", {"action": "start", "id": "plan_2", "rev": 1}).ok
			and SaveManager.save(sim), mode + "前实购并指定下一批，保留原批 80 步"):
		return
	var control := Simulation.new()
	if not _check(control.restore(sim.snapshot()).ok, mode + "独立线上对照就绪"):
		return
	var now := sim.state.tick
	var expected := control.advance_to(now + 180)
	var job := Settlement.new()
	var hold := SaveManager.suspend(sim) if resume else {}
	var opening := job.begin_resume(sim, hold.get("lease"), START + 6) if resume else job.begin(1, START + 6)
	if not _check(opening.phase == &"running" and job._candidate != sim, mode + "真实六秒候选就绪"):
		return
	var w: WorldState = job._candidate.state
	_check(not w.industry.manufacture(w, {"amounts": [0, 0, 0]}).ok
		and w.industry.production.edit({"action": "update"}) == &"unknown_plan"
		and not w.merchants.buy(w, {}).ok, "未成功的操作不污染合法候选")
	var result := _finish(job)
	var online := control.snapshot()
	var settled: Dictionary = result.simulation.snapshot() if result.ok else {}
	# 离线不移动玩家、不拾取临时增益；其余世界数据逐项相等，同刻冷读下方另作完整比对。
	var compared := settled.duplicate()
	for field in ["pickups", "buff_timer"]:
		online.erase(field)
		compared.erase(field)
	if not _check(result.ok and result.phase == &"done" and online == compared
			and expected.filter(func(e): return e.type == &"auto_finished").size() == 2
			and result.simulation.state.industry.production.job.id == "plan_2"
			and result.simulation.state.industry.production.job.remaining == 80,
			"自动完工并切换已购配方，工业账、预留、原料和供电与在线 180 步一致"):
		return
	var reload := Settlement.new().begin(1, START + 6)
	_check(reload.ok and reload.phase == &"done" and reload.report.is_empty()
		and reload.simulation.snapshot() == settled
		and reload.simulation.submit({"type": "manufacture", "payload": RESEARCH}).ok,
		"同刻重开不重复结算，接管后可继续付料试制")


## 低层结算也不能把试制冒充完工；即使给出与在制工单完全一致的配方。
func _nonjob(mode: String) -> bool:
	if not _fund():
		return false
	var job := Settlement.new()
	if job.begin(1, START + 1).phase != &"running":
		return false
	var candidate := job._candidate
	var w := candidate.state
	var before := candidate.snapshot()
	var saved := SaveManager._read(1, SaveManager.SAVE)
	var paid := w.industry.production
	var accepted := false
	match mode:
		"fake":
			accepted = w.industry.manufacture(w, RESEARCH, true).ok
		"same":
			accepted = w.industry.manufacture(w, {"target": "bearing", "amounts": [2, 1, 0]}, true).ok
		"copy":
			var forgery := {"world": w.get_instance_id(), "tick": w.tick, "batch": paid.job.duplicate(true)}
			forgery.batch.remaining = 0
			accepted = w.industry.manufacture(w, {"target": "bearing", "amounts": [2, 1, 0]}, forgery).ok
		"consume":
			for i in 80:
				if not paid.consume(w, 1000000).is_empty():
					accepted = true
		"step":
			for i in 80:
				if not paid.step(w).is_empty():
					accepted = true
	var intact := before == candidate.snapshot()
	var result := _finish(job)
	var disk := SaveManager._read(1, SaveManager.SAVE)
	print("AV WORK ", mode, " accepted=", accepted, " phase=", result.phase, " remaining=",
		disk.production.job.get("remaining"), " stock=", disk.industry.products)
	return not accepted and intact and result.phase == &"done" and result.ok and w.tick == 28779 \
		and paid.job.remaining == 50 and w.industry.snapshot() == before.industry \
		and candidate.snapshot().materials == before.materials and disk.tick == 28779 \
		and disk.production.job.remaining == 50 and disk.industry.products.is_empty() \
		and disk.industry == saved.industry and disk.materials == saved.materials


func _boundary() -> void:
	if not _check(_fund() and sim.state.tick == 28749, "在制计划一初始余 80 步"):
		return
	var w := sim.state
	var baseline := sim.snapshot()
	var line := w.industry.production
	var events := sim.advance_to(28779)
	_check(events.filter(func(e): return e.type == &"auto_finished").is_empty() and line.job.remaining == 50
		and w.industry.snapshot() == baseline.industry, "补 30 步不出货、不改随机数")
	events = sim.advance_to(28828)
	_check(events.filter(func(e): return e.type == &"auto_finished").is_empty() and line.job.remaining == 1
		and w.industry.snapshot() == baseline.industry and sim.snapshot().materials == baseline.materials,
		"第 79 步仍预留，同配方也不能提前结算")
	events = sim.advance_to(28829).filter(func(e): return e.type == &"auto_finished")
	_check(events.size() == 1 and events[0].tick == 28829 and events[0].payload.id == "plan_1"
		and events[0].payload.rev == 1 and line.job.is_empty() and w.industry.products == {"bearing/2": 1}
		and w.material_count("metal") == 11 and w.material_count("plastic") == 36
		and line.last == baseline.production.last, "第 80 步只完成一次 V1，实扣 2 金 1 塑得到稀有轴承")
	var expected := sim.snapshot()
	_check(not w.industry.manufacture(w, RESEARCH, true).ok and line.consume(w, 1000000).is_empty()
		and sim.snapshot() == expected, "完工后冒充自动不能重领、重抽或启动下一批")
	var payload := {"target": "bearing", "amounts": [2, 1, 0]}
	var replay: Dictionary = events[0].payload if events.size() == 1 else {}
	if not _check(not replay.is_empty() and not w.industry.manufacture(w, payload, replay).ok
			and line._completion.is_empty() and sim._production_grant == null and sim.snapshot() == expected
			and SaveManager.save(sim), "自动事件本身不是二次领取凭证"):
		return
	var disk := SaveManager._read(1, SaveManager.SAVE)
	var reopened := SaveManager.start_slot(1, "continue")
	if not _check(reopened.ok and disk.production.size() == 6 and disk.industry.size() == 5
			and reopened.simulation.state.industry.production._completion.is_empty()
			and reopened.simulation._production_grant == null, "正式保存与冷读没有可复用的临时凭证"):
		return
	var restored: Simulation = reopened.simulation
	var photo := restored.snapshot()
	_check(not restored.state.industry.manufacture(restored.state, payload, replay).ok
		and not w.industry.manufacture(restored.state, payload).ok and restored.snapshot() == photo
		and sim.snapshot() == expected, "不接受旧世界的事件或跨世界的生产请求")


func _between_slices() -> void:
	var job := Settlement.new()
	if not _check(_fund() and job.begin(1, START + 3).phase == &"running"
			and job.pump().phase == &"running", "真实候选已消费首片派电"):
		return
	var w := job._candidate.state
	var line := w.industry.production
	var before := job._candidate.snapshot()
	var elapsed := w.tick - 28749
	_check(elapsed > 0 and elapsed < 80 and line.job.remaining == 80 - elapsed
		and not line.prepare(w) and line.consume(w, 1000000).is_empty() and line.step(w).is_empty()
		and job._candidate.snapshot() == before, "片间重放本步预约和满额派电无效")
	var finished := _finish(job)
	_check(finished.ok and finished.phase == &"done" and w.tick == 28839 and line.job.remaining == 80
		and w.industry.products == {"bearing/2": 1} and w.material_count("metal") == 11
		and w.material_count("plastic") == 36, "片间冒领失败不打断后续合法工时")


func _init() -> void:
	for mode in ["control", "fake", "same", "copy", "consume", "step"]:
		_check(_nonjob(mode), "候选推进只认实际派电 30 步：%s" % mode)
	_boundary()
	_between_slices()
	_lease()
	for action in ["buy", "trial", "save", "update", "copy", "rename", "delete", "start", "stop", "toggle"]:
		_check(_fund() and _bypass(action), "直接模型夹带 %s 不可提交或发报告" % action)
	for action in ["buy", "trial", "toggle"]:
		_check(_fund() and _bypass(action, true), "同进程恢复候选拒绝夹带 %s，拒绝后槽位不变" % action)
	_clean(false)
	_clean(true)
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
