extends SceneTree

## Q（fbd8796）隔离实走样档：首岸 38157，已付一份藻材余 299 步，下炉为有机。
## 只在校验完整 SHA 后复制到隔离槽。新台的领域测试另用少量自备原料，不改旧版样档。
const LEGACY := "res://tests/fixtures/auxiliary_v28.json"
const DIGEST := "6533838d6da8e9a6a31bbc8bd9824945169fc12739dcf98ac85769e4ce8dce80"
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const SEED := 38157
const START := 1700000000
const EMPTY := {"version": 1, "world_seed": SEED, "sites": {}}
const KIT := "factory_kit/0"
const Sites := preload("res://core/refinery_sites.gd")
const HistoryFixture := preload("res://tests/test_planet_integration.gd")
const EXPECTED := 47
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if not SaveManager.is_test_directory():
		quit(1)
		return
	_legacy()
	_layout()
	_remote()
	_full()
	_conflict(false)
	_conflict(true)
	_cap()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed == EXPECTED else 1)


func _reject(data: Dictionary, expected := &"invalid_save") -> bool:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var before := sim.snapshot()
	var result := sim.restore(data)
	return not result.ok and result.code == expected and result.events.is_empty() and sim.snapshot() == before


func _finish(job) -> Dictionary:
	var result: Dictionary = job.progress()
	for frame in 200:
		if result.phase != &"running":
			break
		result = job.pump()
	return result


func _cold(seconds: int) -> Dictionary:
	var job := Settlement.new()
	job.begin(1, START + seconds)
	return _finish(job)


func _write(name: String, row: Dictionary) -> bool:
	if not SaveManager.is_test_directory() or name not in [SaveManager.SAVE, SaveManager.BACKUP]:
		return false
	var f := FileAccess.open(SaveManager.path(name), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(row, "", true, true))
	f.close()
	return true


func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制原版 v28 已验隔离样档", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == DIGEST):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var entry := _cold(0)
	if not _check("在原钟读旧档不推进、不换备份", entry.phase == &"done" and entry.report.is_empty()
			and before.schema_version == 28 and before.tick == 28749 and before.last_wall_time == START
			and before.world_seed == SEED and not SaveManager.recovered):
		return
	var sim: Simulation = entry.simulation
	var raw := sim.snapshot()
	_check("无辅助台则省略新账，保留付清的藻炉、自动轴承和旧区", raw.schema_version >= 29
		and raw.schema_version == WorldState.SCHEMA_VERSION and not raw.has("auxiliaries")
		and raw.power.grid.kelp_paid == {"region_01": true} and raw.power.grid.fuel.region_01 == 299
		and raw.production.job.remaining == 80 and raw.regions.has("2"))
	_check("v28 不能夹带空账或 null", _reject(before.merged({"auxiliaries": EMPTY}))
		and _reject(before.merged({"auxiliaries": null})))
	_check("v29 只允许省略，拒显式空账、空值和列表", _reject(raw.merged({"auxiliaries": EMPTY}))
		and _reject(raw.merged({"auxiliaries": null})) and _reject(raw.merged({"auxiliaries": []})))
	var future := EMPTY.merged({"version": 2}, true)
	_check("未知辅助台协议不当损坏档回退", _reject(raw.merged({"auxiliaries": future}), &"unsupported_save_version"))
	var other := raw.duplicate(true)
	other.regions["2"].auxiliaries = EMPTY
	_check("已核验的远区也不能夹带全局账", _reject(other))
	other.regions["2"].auxiliaries = future
	_check("已核验的远区未知子协议也受保护", _reject(other, &"unsupported_save_version"))
	var after := _cold(10)
	if not _check("真实 v28 前进 300 步，只续原本三枚轴承和下一份有机", after.phase == &"done"
			and after.report.produced == 3 and after.report.processed == 0 and after.report.fuel_used == {"organic": 1}
			and after.report.material_delta == {"metal": -6, "plastic": -3, "organic": -1}):
		return
	var current := SaveManager._read(1, SaveManager.SAVE)
	_check("升版主档不生成空台，原版备份逐字保留", current.tick == 29049
		and current.schema_version == WorldState.SCHEMA_VERSION and not current.has("auxiliaries")
		and current.power.grid.fuel.region_01 == 299 and current.production.job.remaining == 50
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == DIGEST
		and _cold(10).report.is_empty() and FileAccess.get_sha256(LEGACY) == DIGEST)
	_check("未知子协议的备份也锁整槽", _write(SaveManager.BACKUP, current.merged({"auxiliaries": future}))
		and SaveManager.slots()[0].status == "future" and not SaveManager.start_slot(1, "replace").ok)
	_check("主档未知而备份有效仍禁止回退", _write(SaveManager.BACKUP, before)
		and _write(SaveManager.SAVE, current.merged({"auxiliaries": future})) and SaveManager.slots()[0].status == "future"
		and not _cold(10).ok)
	_check("已知协议但缺站的坏主档走真实备份", _write(SaveManager.SAVE, current.merged({"auxiliaries": EMPTY}))
		and SaveManager.slots()[0].status == "backup" and _cold(0).ok and SaveManager.recovered)


func _at(sim: Simulation) -> Vector2:
	for y in range(6, 60):
		for x in range(4, 60):
			var p := Vector2(x, y) + Vector2.ONE * 0.5
			if Sites.validate_auxiliary(sim.state, sim.map, p):
				return p
	return Vector2.INF


func _action(sim: Simulation, request: Dictionary) -> bool:
	var q := sim.query({"kind": "auxiliary_quote", "request": request})
	return not q.is_empty() and sim.submit({"type": "auxiliary", "payload": q}).ok


func _supply(sim: Simulation, amount: int) -> bool:
	if not sim.state.cargo.is_empty() or amount > sim.state.remaining_capacity():
		return false
	sim.state.add_cargo("tangled_net", amount)
	return _action(sim, {"action": "unload"}) and sim.state.cargo.is_empty()


## 只在隔离世界提供套件与两趟原废品。落地、实付、交料、分电、切区与提货走正式逻辑。
func _built(amount := 12, extra := false) -> Simulation:
	SaveManager.use_test_directory()
	# 历史通行权在隔离空槽第一次保存前通过真实 codec 解码；不重写活档的权利或预置到访。
	var seed_world := Simulation.new()
	seed_world.setup(ConfigLoader.load_level_config(0, SEED))
	if not HistoryFixture.legacy_fixture_access(seed_world, 2) \
			or not seed_world.submit({"type": &"set_guide", "payload": {"world_seed": SEED, "enabled": true}}).ok \
			or not SaveManager.save(seed_world):
		return null
	var opened := SaveManager.start_slot(1, "continue")
	if not opened.ok:
		return null
	var sim: Simulation = opened.simulation
	var w := sim.state
	w.industry.discovered["factory_kit"] = true
	w.industry.products[KIT] = 2 if extra else 1
	if extra:
		w.industry.coins = 100
		w.add_materials({"metal": 9, "plastic": 6})
		if not sim.submit({"type": "depot", "payload": {"position": Vector2(4.5, 28.5)}}).ok:
			return null
		var r := sim.query({"kind": "refinery_build_quote", "position": _at(sim), "kit": KIT})
		if r.is_empty() or not sim.submit({"type": "build_refinery", "payload": r}).ok:
			return null
	var pos := _at(sim)
	if not pos.is_finite() or not _action(sim, {"action": "build", "position": pos, "kit": KIT}):
		return null
	w.robot.pos = Sites.port(pos)
	if not _supply(sim, mini(amount, 12)) or (amount > 12 and not _supply(sim, amount - 12)):
		return null
	return sim


func _move(sim: Simulation, level: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(level - 1, SEED)).ok


func _mutated(raw: Dictionary, change: Dictionary) -> Dictionary:
	var bad := raw.duplicate(true)
	bad.auxiliaries.sites["1"].merge(change, true)
	return bad


func _layout() -> void:
	var sim := _built(12, true)
	if not _check("首区实建仓、精炼站与新台再移至二区", sim != null and _move(sim, 2)):
		return
	var raw := sim.snapshot()
	var home: Dictionary = raw.regions["1"]
	var sites: Dictionary = raw.auxiliaries.sites
	var clone := Simulation.new()
	if not _check("异区真实布局只存一次，JSON 原样重开", not home.has("auxiliaries")
			and sites.size() == 1 and sites.has("1") and home.facilities.size() == 1 and home.depots.size() == 1
			and clone.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok
			and clone.snapshot().auxiliaries == raw.auxiliaries):
		return
	var refinery: Dictionary = raw.refineries.sites["1"]
	var store: Dictionary = home.depots[0]
	_check("相同分区缓存不能用来覆盖真实仓和精炼站", _reject(_mutated(raw, {"x": store.x, "y": store.y}))
		and _reject(_mutated(raw, {"x": refinery.x, "y": refinery.y})))
	var unseen := raw.duplicate(true)
	unseen.auxiliaries.sites["3"] = unseen.auxiliaries.sites["1"]
	unseen.auxiliaries.sites.erase("1")
	_check("仅已访问地区可存台，不能将当前站降版托管", _reject(unseen) and _reject(raw.merged({"schema_version": 28}, true)))
	var buried := raw.duplicate(true)
	buried.regions["1"].auxiliaries = buried.auxiliaries.duplicate(true)
	_check("全局与异区不可各存一份同源输入或在制", _reject(buried))
	var forged := raw.duplicate(true)
	forged.auxiliaries.world_seed = SEED + 1
	_check("跨世界串账及未来建造时刻均拒", _reject(forged) and _reject(_mutated(raw, {"built_tick": raw.tick + 1})))


func _remote() -> void:
	var sim := _built()
	if not _check("真实装料后完成部分工时，切至另一张地图", sim != null and sim._advance_automation(0, 17).ok
			and _move(sim, 2) and SaveManager.save(sim)):
		return
	var snap := sim.snapshot()
	var site: Dictionary = snap.auxiliaries.sites["1"]
	if not _check("未接线、无机队也保留真实远区在制，原本六份预留不另扣", site.input == {"tangled_net": 12}
			and site.job.remaining == 43 and site.job.items == {"tangled_net": 6} and site.output.is_empty()):
		return
	var online := Simulation.new()
	if not _check("预热过的休眠区仍要重建真实站点", online.restore(snap).ok
			and Simulation.new().restore(snap).ok and _reject(_mutated(snap, {"x": -1}))):
		return
	var events := online.advance_to(317)
	var spent := events.filter(func(e): return e.type == &"batch_completed")
	var target := online.snapshot()
	var finished: Dictionary = target.auxiliaries.sites["1"]
	if not _check("两批在原区准时完工，实物停在原区箱，未转入旧场或库", spent.size() == 2
			and spent[0].tick == 60 and spent[1].tick == 120 and finished.input.is_empty()
			and finished.output == {"organic": 24} and finished.job.is_empty()
			and target.regions["1"].facilities == snap.regions["1"].facilities and target.materials == snap.materials):
		return
	var token := SaveManager.suspend(sim)
	var job := Settlement.new()
	if not _check("同进程恢复只在候选计算", token.ok and job.begin_resume(sim, token.lease, START + 10).phase == &"running"
			and job.pump().phase == &"running" and sim.snapshot() == snap):
		return
	var warm := _finish(job)
	var now: Dictionary = SaveManager._read(1, SaveManager.SAVE)
	if not _check("热恢复只报两批，零运输零自动提货，落盘后才展示", warm.phase == &"done"
			and warm.report.processed == 2 and warm.report.shipped == 0 and warm.report.material_delta.is_empty()
			and warm.simulation.snapshot().auxiliaries == target.auxiliaries and now.last_wall_time == START + 10
			and now.tick == 317 and not now.regions["1"].has("auxiliaries")):
		return
	var base := SaveManager._read(1, SaveManager.BACKUP)
	SaveManager.use_test_directory()
	if not _check("同一起点备份保留未完工时刻", base.tick == 17 and _write(SaveManager.SAVE, base)):
		return
	var cold := _cold(10)
	if not _check("冷启动与热恢复严格一致，重开不重复", cold.phase == &"done" and cold.report == warm.report
			and cold.simulation.snapshot() == warm.simulation.snapshot() and _cold(10).report.is_empty()):
		return
	var reopened: Simulation = _cold(10).simulation
	if not _check("异区不得远领，同地图回到实物台后才可取", not _action(reopened, {"action": "collect"}) and _move(reopened, 1)):
		return
	reopened.state.robot.pos = Sites.port(Vector2(site.x + 0.5, site.y + 0.5))
	_check("提取后仅一次入总库，重开保持空箱", _action(reopened, {"action": "collect"})
		and not _action(reopened, {"action": "collect"}) and reopened.state.material_count("organic") == 24
		and SaveManager.save(reopened) and _cold(10).simulation.snapshot().auxiliaries.sites["1"].output.is_empty())


func _full() -> void:
	var sim := _built(24)
	if not _check("只装入两趟十二件网，出料箱为空", sim != null and SaveManager.save(sim)):
		return
	var result := _cold(10)
	if not _check("箱满只加工三批，未偷领", result.phase == &"done" and result.report.processed == 3
			and result.report.shipped == 0 and result.report.material_delta.is_empty()):
		return
	var current: Simulation = result.simulation
	var site: Dictionary = current.snapshot().auxiliaries.sites["1"]
	_check("满箱保留六件输入，装满三十六份待领", site.input == {"tangled_net": 6}
		and site.output == {"organic": 36} and site.job.is_empty())
	var next := _cold(20)
	if not _check("满箱再次继续不消耗、不产生待领外收益", next.phase == &"done" and next.report.processed == 0
			and next.simulation.snapshot().auxiliaries.sites["1"] == site):
		return
	current = next.simulation
	if not _check("领取首箱后才可开最后一批", _action(current, {"action": "collect"}) and SaveManager.save(current)
			and current.state.material_count("organic") == 36):
		return
	var last := _cold(22)
	if not _check("再过两秒恰好完成最后一批", last.phase == &"done" and last.report.processed == 1
			and last.simulation.snapshot().auxiliaries.sites["1"].output == {"organic": 12}
			and last.simulation.state.material_count("organic") == 36):
		return
	_check("二十四份网给四十八份有机，不多不少", _action(last.simulation, {"action": "collect"})
		and last.simulation.state.material_count("organic") == 48 and not _action(last.simulation, {"action": "collect"}))


func _conflict(warm: bool) -> void:
	var label := "热恢复：" if warm else "冷启动："
	var sim := _built(6)
	if not _check(label + "写盘前从隔离新槽登记六件待加工", sim != null and SaveManager.save(sim)):
		return
	var before := sim.snapshot()
	var job := Settlement.new()
	var opened: Dictionary
	if warm:
		var paused := SaveManager.suspend(sim)
		opened = job.begin_resume(sim, paused.lease, START + 3)
	else:
		opened = job.begin(1, START + 3)
	if not _check(label + "第一片尚未提交，备份确实存在", opened.phase == &"running"
			and job.pump().phase == &"running" and SaveManager.is_test_directory()
			and FileAccess.file_exists(SaveManager.path(SaveManager.BACKUP))):
		return
	var f := FileAccess.open(SaveManager.path(SaveManager.BACKUP), FileAccess.READ_WRITE)
	f.seek_end()
	f.store_string(" ")
	f.close()
	var revision := SaveManager._revision(1)
	var denied := _finish(job)
	# 冷启动沿用旧错误码；热恢复单独报告来源冲突。两者都不得触发提交和发奖。
	_check(label + "仅备份同刻变动也拒写，零报告、原世界及双方文件均不变", denied.phase == &"failed"
		and denied.code == (&"stale_source" if warm else &"commit_failed") and denied.error == "存档已变化，请重新选择"
		and denied.report.is_empty() and denied.archive.is_empty() and denied.simulation == null
		and SaveManager._revision(1) == revision and sim.snapshot() == before)
	var retry := _cold(3)
	_check(label + "冲突后从原样主档重试只加工一次", retry.phase == &"done" and retry.report.processed == 1
		and retry.simulation.snapshot().auxiliaries.sites["1"].output == {"organic": 12} and _cold(3).report.is_empty())


func _cap() -> void:
	var sim := _built(6)
	if not _check("单批已付站可开始十二小时上限测试", sim != null and SaveManager.save(sim)):
		return
	var row := _cold(43201)
	if not _check("先启机六十步，后续只待领可快进，超限钟不拆分", row.phase == &"done" and row.capped
			and row.report.processed == 1 and row.report.credited_seconds == 43200 and row.completed_ticks == 1296000
			and row.simulation.snapshot().auxiliaries.sites["1"].output == {"organic": 12}
			and SaveManager._read(1, SaveManager.SAVE).last_wall_time == START + 43201):
		return
	# 同时刻重开不重复结算，但会正式接管；后续手工测试必须由新前台签单。
	var reopened := _cold(43201)
	var clone: Simulation = reopened.simulation
	_check("同刻重开无重复产出，原位首步仍可按正确电网时钟重新开批", reopened.phase == &"done"
		and reopened.report.is_empty() and clone.snapshot().auxiliaries.sites["1"].output == {"organic": 12}
		and _action(clone, {"action": "collect"}) and _supply(clone, 6)
		and clone._advance_automation(1296000, 1296001).ok
		and clone.snapshot().auxiliaries.sites["1"].job.remaining == 59)
