extends SceneTree

## 由 S（4106521）隔离实走生成：世界 38157，浮航已获，玩家携桶，主辅各余半步工时。
## 历史档只复制进新测试目录，所有负例只改副本。新船用独立夹具支付真实船壳。
const LEGACY := "res://tests/fixtures/skimmer_v29.json"
const DIGEST := "915c9220619482bc687878a1a05e7d76d8e154b636e06c047a1a7ec767aebc1a"
const Settlement := preload("res://systems/progress/offline_settlement.gd")
const SEED := 38157
const START := 1700000000
const FIRST := "water_-3_26"
const DRUM := {"wet_drum": 1}
const PARTS := {"metal": 1, "plastic": 2}
const EXPECTED := 54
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
	_route()
	_reserved()
	_parity()
	_conflict(false)
	_conflict(true)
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


## 为精确旧航行时序提供真实 v41 资格，不拨动现代模拟属性。
func _historic_routes(sim: Simulation) -> Dictionary:
	var data := sim.snapshot()
	data.schema_version = 41
	data.unlocked_level = 2
	data.erase("visited")
	data.erase("waypoints")
	data.water.erase("diving")
	data.last_wall_time = START
	return data


func _legacy() -> void:
	var path := SaveManager.path(SaveManager.SAVE)
	if not _check("只复制原版 v29 已验隔离样档", FileAccess.get_sha256(LEGACY) == DIGEST
			and DirAccess.copy_absolute(ProjectSettings.globalize_path(LEGACY), ProjectSettings.globalize_path(path)) == OK
			and FileAccess.get_sha256(path) == DIGEST):
		return
	var before := SaveManager._read(1, SaveManager.SAVE)
	var entry := _cold(0)
	if not _check("原钟读旧档不推进，仍是原有浮航与玩家在舱的一桶", entry.phase == &"done" and entry.report.is_empty()
			and before.schema_version == 29 and before.tick == 7426 and before.last_wall_time == START
			and before.world_seed == SEED and not SaveManager.recovered and entry.simulation.state.cargo.wet_drum == 1
			and before.water.equipment == 1 and before.water.taken == ["water_-3_26"]):
		return
	var raw: Dictionary = entry.simulation.snapshot()
	_check("旧档升版不自动生成船，主场和辅助台半步都保留", raw.schema_version >= 30
		and raw.schema_version == WorldState.SCHEMA_VERSION and not raw.has("skimmer")
		and raw.facilities[0].job.work_credit == 500000 and raw.auxiliaries.sites["1"].job.work_credit == 500000)
	_check("v29 不能夹带空账或 null", _reject(before.merged({"skimmer": {}})) and _reject(before.merged({"skimmer": null})))
	_check("v30 未装时只能省略，拒显式空账、空值及列表", _reject(raw.merged({"skimmer": {}}))
		and _reject(raw.merged({"skimmer": null})) and _reject(raw.merged({"skimmer": []})))
	var future := {"version": 2}
	_check("未知船协议不能当作可覆盖的损坏档", _reject(raw.merged({"skimmer": future}), &"unsupported_save_version"))
	var stowaway := raw.duplicate(true)
	stowaway.water["skimmer"] = null
	_check("全局水域内部也不能藏第二份船账", _reject(stowaway))
	stowaway.water.skimmer = future
	_check("水域内夹带的未来协议仍锁档", _reject(stowaway, &"unsupported_save_version"))
	var other := Simulation.new()
	other.setup(ConfigLoader.load_level_config(0, SEED))
	if not other.restore(_historic_routes(other)).ok:
		_check("隔离旧许可证可恢复", false)
		return
	var moved := other.load_level(ConfigLoader.load_level_config(1, SEED))
	if not moved.ok:
		return
	var remote := other.snapshot()
	remote.regions["1"]["skimmer"] = {}
	_check("首区行不能寄存全局船账", _reject(remote))
	remote.regions["1"].skimmer = future
	_check("分区内的未来船协议同样锁档", _reject(remote, &"unsupported_save_version"))
	var after := _cold(3)
	if not _check("实走样档继续九十步，只推进主辅原有半速负载", after.phase == &"done" and after.report.processed == 0
			and after.report.material_delta.is_empty() and after.simulation.state.tick == 7516):
		return
	var current := SaveManager._read(1, SaveManager.SAVE)
	_check("玩家原货与海账不变，半工时精确，原始备份逐字保留", current.cargo == before.cargo
		and current.water == before.water.merged({"diving": false}) and not current.has("skimmer")
		and current.facilities[0].job.remaining == 15
		and current.auxiliaries.sites["1"].job.remaining == 15 and current.facilities[0].job.work_credit == 500000
		and current.auxiliaries.sites["1"].job.work_credit == 500000 and _cold(3).report.is_empty()
		and FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP)) == DIGEST and FileAccess.get_sha256(LEGACY) == DIGEST)
	_check("未来船协议在备份也锁整槽", _write(SaveManager.BACKUP, current.merged({"skimmer": future}))
		and SaveManager.slots()[0].status == "future" and not SaveManager.start_slot(1, "replace").ok)
	_check("未来船协议主档遇有效旧备份也拒回退", _write(SaveManager.BACKUP, before)
		and _write(SaveManager.SAVE, current.merged({"skimmer": future})) and SaveManager.slots()[0].status == "future"
		and not _cold(3).ok)
	_check("已知空账损坏走原 v29 备份", _write(SaveManager.SAVE, current.merged({"skimmer": {}}))
		and SaveManager.slots()[0].status == "backup" and _cold(0).ok and SaveManager.recovered)


## 预置浮航原料与一份外壳；实体安装、在途和拆解使用正式命令，非 UI 旅程。
func _action(sim: Simulation, request: Dictionary) -> bool:
	var q := sim.query({"kind": "skimmer_quote", "request": request})
	return not q.is_empty() and sim.submit({"type": "skimmer", "payload": q}).ok


func _boat() -> Simulation:
	SaveManager.use_test_directory()
	var opened := SaveManager.start_slot(1, "new", SEED)
	if not opened.ok or not _write(SaveManager.SAVE, _historic_routes(opened.simulation)):
		return null
	var continued := SaveManager.start_slot(1, "continue")
	if not continued.ok or not SaveManager.owns_active_session(continued.simulation):
		return null
	var sim: Simulation = continued.simulation
	var w := sim.state
	w.robot.pos = WorldState.Water.SHORE
	w.industry.discovered["casing"] = true
	w.industry.products["casing/0"] = 1
	w.add_materials(WorldState.Water.FLOAT)
	if not sim.submit({"type": "water_module", "payload": {"module": "float"}}).ok \
			or not _action(sim, {"action": "build", "casing": "casing/0"}) \
			or not _action(sim, {"action": "set_working", "working": true}):
		return null
	return sim


func _move(sim: Simulation, level: int) -> bool:
	return sim.load_level(ConfigLoader.load_level_config(level - 1, SEED)).ok


func _retains(raw: Dictionary) -> bool:
	var clone := Simulation.new()
	if not clone.restore(JSON.parse_string(JSON.stringify(raw, "", true, true))).ok:
		return false
	var copy := clone.snapshot()
	return copy.skimmer == raw.skimmer and copy.water == raw.water and copy.cargo == raw.cargo and copy.tick == raw.tick


func _forged(raw: Dictionary, fields: Dictionary) -> Dictionary:
	var other := raw.duplicate(true)
	other.skimmer.merge(fields, true)
	return other


func _route() -> void:
	var sim := _boat()
	if not _check("首岸实付外壳与浮航，未出现虚构货舱", sim != null and sim.state.industry.products.is_empty()
			and sim.state.skimmer.cargo().is_empty() and sim.state.water.taken.is_empty()):
		return
	sim.advance_to(12)
	var out := sim.snapshot()
	if not _check("十二步走完一格，原位读盘，不接受降版", out.skimmer.phase == "outbound"
			and out.skimmer.progress == 12 and _retains(out) and _reject(out.merged({"schema_version": 29}, true))):
		return
	_check("不能自报航点、负进度、越过已用时间或指定深海沉船", _reject(_forged(out, {"x": -2, "y": 26}))
		and _reject(_forged(out, {"progress": -1})) and _reject(_forged(out, {"progress": out.tick + 1}))
		and _reject(_forged(out, {"target_id": "water_-35_26"})))
	var gear := out.duplicate(true)
	gear.water.equipment = 0
	var parts := out.duplicate(true)
	parts.industry.discovered.erase("casing")
	_check("浮航、历史发现、世界与装配时间缺一不可", _reject(gear) and _reject(parts)
		and _reject(_forged(out, {"world_seed": SEED + 1})) and _reject(_forged(out, {"built_tick": out.tick + 1})))
	sim.advance_to(50)
	var pending := sim.snapshot()
	if not _check("差一拍时仍未移除海图目标，保存不提前给货", pending.skimmer.phase == "picking"
			and pending.skimmer.picked == 14 and pending.water.taken.is_empty() and _retains(pending)
			and _reject(_forged(pending, {"cargo": DRUM}))):
		return
	sim.advance_to(55)
	var raw := sim.snapshot()
	if not _check("回程仅持唯一真实水桶，保存未卸货的格内位置", raw.skimmer.phase == "returning"
			and raw.skimmer.target_id == FIRST and raw.skimmer.progress == 32 and raw.skimmer.cargo == DRUM
			and raw.water.taken == [FIRST] and raw.water.input.is_empty() and _retains(raw)):
		return
	var missing := raw.duplicate(true)
	missing.water.taken.clear()
	_check("返航不能取消原取件、调货种或复制一件", _reject(missing)
		and _reject(_forged(raw, {"cargo": {"wet_net": 1}})) and _reject(_forged(raw, {"cargo": {"wet_drum": 2}})))
	var player := raw.duplicate(true)
	player.cargo.append({"item_id": "wet_drum", "quantity": 1})
	var station := raw.duplicate(true)
	station.water.input = DRUM
	_check("同一水桶不可兼在玩家或水站", _reject(player) and _reject(station))
	var net := "water_%d_21" % sim.state.water.lake_x
	player.water.taken.append(net)
	station.water.taken.append(net)
	_check("另一张网不能充当第二只桶，即使总件数相等", _reject(player) and _reject(station))
	if not _check("玩家留空舱，真实在途船可随全局时钟进入异区", _move(sim, 2)):
		return
	var remote := sim.snapshot()
	if not _check("异区不镜像船，主场休眠也可重建真实西水航线", remote.skimmer == raw.skimmer
			and not remote.regions["1"].has("skimmer") and _retains(remote)):
		return
	var extra := remote.duplicate(true)
	extra.regions["1"].skimmer = raw.skimmer
	var unseen := remote.duplicate(true)
	unseen.regions.erase("1")
	_check("首区未访问或重复船账拒读", _reject(unseen) and _reject(extra))
	var carry := remote.duplicate(true)
	carry.water.taken.append(net)
	carry.cargo.append({"item_id": "wet_net", "quantity": 1})
	var traveler := Simulation.new()
	_check("真实原生湿货在异区可随身恢复，船舱和站内不镜像", traveler.restore(carry).ok
		and traveler.state.cargo == {"wet_net": 1} and traveler.state.skimmer.cargo() == DRUM
		and traveler.state.water.taken.size() == 2 and traveler.state.water.station.input.is_empty())
	_check("异区携湿货不能借空舱快移或远程交料",
		not traveler.load_level(ConfigLoader.load_level_config(0, SEED)).ok
		and not traveler.submit({"type": "unload_cargo", "payload": {"facility_id": WorldState.Water.WET}}).ok
		and traveler.state.cargo == {"wet_net": 1})
	var forged := carry.duplicate(true)
	forged.cargo[0].quantity = 2
	_check("异区一张原生网不能变两张，不能取代船舱的原生桶", _reject(forged))
	forged = carry.duplicate(true)
	forged.cargo[0].item_id = "wet_drum"
	_check("异区玩家复制船舱原桶也拒绝", _reject(forged))


func _reserved() -> void:
	var sim := _boat()
	if not _check("关闭初装电，装货航行不消耗站用电", sim != null
			and sim.submit({"type": "set_power", "payload": {"source_id": "starter", "enabled": false}}).ok):
		return
	sim.advance_to(191)
	var raw := sim.snapshot()
	if not _check("第二桶正在回航，第一桶原样预留在水站，停电不推进", raw.skimmer.cargo == DRUM
			and raw.water.input == DRUM and raw.water.job.items == DRUM and raw.water.job.remaining == 60
			and raw.water.taken.size() == 2 and raw.water.output.is_empty() and _retains(raw)):
		return
	var duplicate := raw.duplicate(true)
	duplicate.water.input["wet_drum"] = 2
	_check("水站批次不另占一件，但真实额外输入被拒", _reject(duplicate))
	sim.advance_to(900)
	var full := sim.snapshot()
	_check("停电满站只保留第四件，堵泊状态原样重开且零凭空收益", full.skimmer.phase == "blocked"
		and not full.skimmer.cargo.is_empty() and full.water.taken.size() == 4 and full.water.job.remaining == 60
		and sim.state.facility_input_used(sim.state.water.station) == 6 and full.water.output.is_empty() and _retains(full))


## 在首桶拾起前的最后一拍离开首区；玩家不参与离线拾取或收货。
func _away() -> Simulation:
	var sim := _boat()
	if sim == null:
		return null
	sim.advance_to(50)
	if not _move(sim, 2) or not SaveManager.save(sim):
		return null
	return sim


func _parity() -> void:
	var sim := _away()
	if not _check("异区离岸候选在取件前一拍，不能当作空闲长跳", sim != null
			and sim._automation_idle_until(200) == 50 and sim.state.water.taken.is_empty()):
		return
	var before := sim.snapshot()
	var online := Simulation.new()
	if not _check("取件前一拍异区原位重开", online.restore(before).ok):
		return
	var events := online.advance_to(200)
	var target := online.snapshot()
	var batches := events.filter(func(e): return e.type == &"batch_completed" and e.payload.facility_id == WorldState.Water.WET)
	if not _check("异区逐步镜像只完成首桶，二桶归航，水站出料未入总库", target.water.taken.size() == 2
			and target.skimmer.cargo == DRUM and target.water.output == PARTS and target.materials == before.materials
			and batches.size() == 1 and batches[0].tick == 146):
		return
	var ticket := SaveManager.suspend(sim)
	var job := Settlement.new()
	if not _check("同进程分片已越过首取件但原实例和主档尚未改变", ticket.ok
			and job.begin_resume(sim, ticket.lease, START + 5).phase == &"running" and job.pump().phase == &"running"
			and sim.snapshot() == before and SaveManager._read(1, SaveManager.SAVE).water.taken.is_empty()):
		return
	var warm := _finish(job)
	var current := SaveManager._read(1, SaveManager.SAVE)
	# JSON 原始数字是浮点型；用同一编码比较，再校验解码后真实运行对象的整数状态。
	var on_disk: Dictionary = JSON.parse_string(JSON.stringify(target, "", true, true))
	if not _check("恢复后只报真实两件拾取、一件送站、一批产物，未报运输或入总库", warm.phase == &"done"
			and warm.report.get("skimmer_collected") == 2 and warm.report.get("skimmer_unloaded") == 1
			and warm.report.processed == 1 and warm.report.shipped == 0 and warm.report.material_delta.is_empty()
			and current.last_wall_time == START + 5 and current.tick == 200 and current.skimmer == on_disk.skimmer
			and current.water == on_disk.water and warm.simulation.snapshot().cargo == before.cargo
			and warm.simulation.snapshot().skimmer == target.skimmer and warm.simulation.snapshot().water == target.water):
		return
	var base := SaveManager._read(1, SaveManager.BACKUP)
	SaveManager.use_test_directory()
	if not _check("备份保留分片前的待拾状态", base.tick == 50 and base.skimmer == JSON.parse_string(JSON.stringify(before.skimmer)) and _write(SaveManager.SAVE, base)):
		return
	var cold := _cold(5)
	if not _check("冷启动与前台恢复逐项一致，原刻再次回访不领第二次", cold.phase == &"done"
			and cold.report == warm.report and cold.simulation.snapshot() == warm.simulation.snapshot()
			and _cold(5).report.is_empty()):
		return
	var returned: Simulation = _cold(5).simulation
	if not _check("不可在异区直接领水站产物，回首区不补发船货", not returned.submit({"type": "collect_output",
			"payload": {"facility_id": WorldState.Water.WET}}).ok and _move(returned, 1)
			and returned.snapshot().water == target.water and returned.snapshot().skimmer == target.skimmer):
		return
	returned.state.robot.pos = WorldState.Water.SHORE
	if not _check("停派仍送已取的第二桶，重开只计到站不计重拾", _action(returned, {"action": "set_working", "working": false})
			and SaveManager.save(returned)):
		return
	var last := _cold(10)
	if not _check("第二桶到站处理后水站恰有两桶产物，无全球自动入账", last.phase == &"done"
			and not last.report.has("skimmer_collected") and last.report.get("skimmer_unloaded") == 1
			and last.report.processed == 1 and last.report.material_delta.is_empty()
			and last.simulation.snapshot().water.output == {"metal": 2, "plastic": 4}
			and last.simulation.state.skimmer.cargo().is_empty() and last.simulation.state.water.taken.size() == 2):
		return
	var take := {"type": "collect_output", "payload": {"facility_id": WorldState.Water.WET}}
	_check("回岸只领一次，原刻重开不复生掉落或出料", last.simulation.submit(take).ok
		and not last.simulation.submit(take).ok and last.simulation.state.material_count("metal") == 2
		and last.simulation.state.material_count("plastic") == 4 and SaveManager.save(last.simulation)
		and _cold(10).simulation.state.water.station.output.is_empty())


func _conflict(warm: bool) -> void:
	var label := "热恢复：" if warm else "冷启动："
	var sim := _away()
	if not _check(label + "海图上仍有待拾目标", sim != null and sim.state.water.taken.is_empty()):
		return
	var before := sim.snapshot()
	var job := Settlement.new()
	var opened: Dictionary
	if warm:
		var paused := SaveManager.suspend(sim)
		opened = job.begin_resume(sim, paused.lease, START + 5)
	else:
		opened = job.begin(1, START + 5)
	if not _check(label + "候选已采一桶但尚未提交", opened.phase == &"running" and job.pump().phase == &"running"
			and job.progress().completed_ticks == 32 and SaveManager.is_test_directory()
			and FileAccess.file_exists(SaveManager.path(SaveManager.BACKUP))):
		return
	var f := FileAccess.open(SaveManager.path(SaveManager.BACKUP), FileAccess.READ_WRITE)
	f.seek_end()
	f.store_string(" ")
	f.close()
	var revision := SaveManager._revision(1)
	var denied := _finish(job)
	_check(label + "同刻备份变动拒绝收据，原档、原实例和海图均保持", denied.phase == &"failed"
		and denied.code == (&"stale_source" if warm else &"commit_failed") and denied.report.is_empty()
		and denied.archive.is_empty() and denied.simulation == null and SaveManager._revision(1) == revision
		and sim.snapshot() == before and SaveManager._read(1, SaveManager.SAVE).water.taken.is_empty())
	var retry := _cold(5)
	_check(label + "重试只捡两件送一件，同刻不重复", retry.phase == &"done" and retry.report.get("skimmer_collected") == 2
		and retry.report.get("skimmer_unloaded") == 1 and retry.simulation.state.water.station.output == PARTS
		and retry.simulation.state.skimmer.cargo() == DRUM and _cold(5).report.is_empty())
