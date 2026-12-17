extends SceneTree

## 投影互验，仅允许主持脚本创建的隔离档。v40 与 v41 共用观察器，不替游戏写入版本号或图纸收据。
const SEED := 38157
const START := 1700000000
const END_CLOCK := START + 2
const AV := "union_bearing"
const MALL := "mall_bearing"
const FILES := [SaveManager.SAVE, SaveManager.BACKUP, SaveManager.TEMP, SaveManager.PREVIOUS]
var home := ""
var mode := ""
var pass_count := 0


func _check(ok: bool, label: String) -> bool:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		pass_count += 1
	return ok


func _init() -> void:
	home = OS.get_environment("MALL_STORAGE_QA_HOME").replace("\\", "/").simplify_path().trim_suffix("/")
	mode = OS.get_environment("MALL_STORAGE_QA_MODE")
	var app := OS.get_environment("APPDATA").replace("\\", "/").simplify_path().trim_suffix("/")
	var user := ProjectSettings.globalize_path("user://").simplify_path()
	var project := ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if OS.get_name() != "Windows" or not home.get_base_dir().get_file().begins_with("mall-storage-run-") \
			or app != home.path_join("appdata") or not user.begins_with(app + "/") \
			or project.get_base_dir() != home.get_base_dir() \
			or project.get_file() not in ["source-v40", "source-v41"] \
			or mode not in ["emit-v40", "v40-read", "v41-migrate", "v41-buy", "v41-read", "v40-deny"]:
		quit(2)
		return
	SaveManager.use_test_directory()
	var expected := 41 if mode.begins_with("v41-") else 40
	if not _check(SaveManager.is_test_directory() and WorldState.SCHEMA_VERSION == expected, "隔离并验证运行代码的格式上限"):
		quit(1)
		return
	var ok := _emit() if mode == "emit-v40" else _consume_pair()
	print("MALL_STORAGE_RESULT %s pass=%d ok=%s" % [mode, pass_count, str(ok)])
	quit(0 if ok else 1)


func _input() -> bool:
	for name in [SaveManager.SAVE, SaveManager.BACKUP]:
		var source := home.path_join("incoming").path_join(name)
		if not FileAccess.file_exists(source) or DirAccess.copy_absolute(source,
				ProjectSettings.globalize_path(SaveManager.path(name))) != OK:
			return false
	return true


func _part() -> Dictionary:
	var out := {}
	for name in FILES:
		var file := SaveManager.path(name)
		if FileAccess.file_exists(file):
			out[name] = FileAccess.get_sha256(file)
	return out


func _export_pair() -> bool:
	var dest := home.path_join("outgoing")
	if DirAccess.make_dir_absolute(dest) != OK:
		return false
	for name in [SaveManager.SAVE, SaveManager.BACKUP]:
		var from := ProjectSettings.globalize_path(SaveManager.path(name))
		if DirAccess.copy_absolute(from, dest.path_join(name)) != OK:
			return false
	return _part().size() == 2


func _export_json(name: String, row: Dictionary) -> bool:
	var file := FileAccess.open(home.path_join(name), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(row, "", true, true))
	file.close()
	return true


func _cmd(sim: Simulation, kind: String, payload: Dictionary) -> Dictionary:
	return sim.submit({"type": kind, "payload": payload})


func _legacy_job(row: Dictionary) -> bool:
	var book: Dictionary = row.production.plans.get("plan_1", {})
	return book.get("source") == {"sku": AV, "tick": 0} and book.versions.size() == 2 \
		and book.versions[0] == {"model": 1, "product": "bearing", "amounts": [3, 1, 0]} \
		and book.versions[1] == {"model": 1, "product": "bearing", "amounts": [4, 1, 0]} \
		and row.production.job == {"id": "plan_1", "rev": 1, "remaining": 90 - row.tick,
			"cost": {"metal": 3, "plastic": 1}} \
		and row.production.selected == {"id": "plan_1", "rev": 2} and row.production.running


func _emit() -> bool:
	var opened := SaveManager.start_slot(1, "new", SEED)
	if not _check(opened.ok, "旧版正式选槽创建世界"):
		return false
	var sim: Simulation = opened.simulation
	# 合成盘面资金与原料；试制、购图、预约、在制和两个原生存档均由旧运行程序生成。
	sim.state.industry.coins = 40
	sim.state.add_materials({"metal": 24, "plastic": 12})
	if not _check(_cmd(sim, "manufacture", {"amounts": [2, 1, 0]}).ok, "旧版实际试制轴承"):
		return false
	var q := sim.query({"kind": "merchant_buy_quote", "merchant_id": "salvage_union", "id": AV})
	var buy := _cmd(sim, "merchant_buy", q)
	if not _check(buy.ok and buy.events.size() == 1 and buy.events[0].type == &"traded"
			and buy.data.plan_id == "plan_1" and sim.state.industry.coins == 30, "旧版实际付 10 币买入 AV 原图"):
		return false
	if not _check(_cmd(sim, "blueprint", {"action": "start", "id": "plan_1", "rev": 1}).ok, "旧版开动原始 V1"):
		return false
	sim.advance_to(13)
	if not _check(_cmd(sim, "manufacture", {"target": "bearing", "amounts": [4, 1, 0]}).ok
			and _cmd(sim, "blueprint", {"action": "update", "id": "plan_1", "rev": 1}).ok
			and _cmd(sim, "blueprint", {"action": "start", "id": "plan_1", "rev": 2}).ok
			and _cmd(sim, "blueprint", {"action": "rename", "name": "AV 重工", "id": "plan_1", "rev": 1}).ok
			and _legacy_job(sim.snapshot()), "在制仍为 V1，已安排下一批 V2 并保留购买来源"):
		return false
	if not _check(SaveManager.set_test_time(START + 1) and SaveManager.save(sim), "旧版正常写入第一份工作记录"):
		return false
	sim.advance_to(14)
	return _check(_legacy_job(sim.snapshot()) and SaveManager.set_test_time(END_CLOCK)
		and SaveManager.save(sim) and _export_pair(), "旧版正常轮换两个真 v40 文件")


func _continue_zero() -> Simulation:
	var opening := SaveManager.prepare_continue(1, END_CLOCK)
	if not opening.ok:
		return null
	var active := SaveManager.activate_continue(opening.source, opening.simulation)
	return active.simulation if active.ok else null


func _consume_pair() -> bool:
	if not _check(_input(), "仅从本进程授权的两份隔离输入复制字节"):
		return false
	var before := _part()
	if mode == "v40-deny":
		return _future(before)
	if not _check(SaveManager.slots()[0].status == "ready", "当前用户槽为可读取的正规主档"):
		return false
	var sim := _continue_zero()
	if not _check(sim != null and not SaveManager.recovered and _part() == before, "同刻正式继续不改主备"):
		return false
	var original := sim.snapshot()
	if not _check(_legacy_job(original) and original.tick == 14
			and _export_json("opened.json", original), "保留 AV 来源、图纸版本、在制成本与剩余步"):
		return false
	match mode:
		"v40-read":
			return _finish_control(sim, before)
		"v41-migrate":
			return _check(original.schema_version == 41 and SaveManager.set_test_time(END_CLOCK)
				and SaveManager.save(sim) and _part()[SaveManager.BACKUP] == before[SaveManager.SAVE]
				and _export_pair(), "仅显式保存迁移；已读取 v40 主档逐字节轮换为备份")
		"v41-buy":
			return _buy(sim, original, before)
		"v41-read":
			var offer := sim.query({"kind": "mall_blueprint_offer"})
			if not _check(_mall_plan(original) and offer.get("quote", {}).is_empty()
					and offer.get("reason") == &"already_owned", "冷开永久 Mall 原图，禁止重复付款"):
				return false
			var wrong_schema := original.duplicate(true)
			wrong_schema.schema_version = 40
			var denied := sim.restore(wrong_schema)
			if not _check(not denied.ok and denied.code == &"invalid_save" and sim.snapshot() == original
					and _part() == before, "v40 版本标签不能接纳新协议图纸；确认不碰磁盘"):
				return false
			return _finish_control(sim, before)
	return false


func _mall_plan(snapshot: Dictionary) -> bool:
	var raw: Dictionary = snapshot.production.plans.get("plan_2", {})
	return raw.get("source") == {"sku": MALL, "tick": 14} \
		and raw.get("versions") == [{"model": 1, "product": "bearing", "amounts": [2, 1, 1]}]


func _buy(sim: Simulation, original: Dictionary, before: Dictionary) -> bool:
	var offer := sim.query({"kind": "mall_blueprint_offer"})
	var q: Dictionary = offer.get("quote", {})
	if not _check(q.get("id") == MALL and q.get("price") == 10 and q.get("plan_id") == "plan_2",
			"按真实待用图号与定价取得新商城报价"):
		return false
	var result := _cmd(sim, "mall_blueprint_buy", q)
	var after := sim.snapshot()
	if not _check(result.ok and result.events.size() == 1 and result.events[0].type == &"traded"
			and _mall_plan(after) and after.industry.coins == original.industry.coins - 10
			and after.production.plans.plan_1 == original.production.plans.plan_1
			and after.production.job == original.production.job and after.production.selected == original.production.selected,
			"真正付款生成新永久原图，不影响 AV 或在制"):
		return false
	return _check(_part() == before and SaveManager.set_test_time(END_CLOCK) and SaveManager.save(sim)
		and _part()[SaveManager.BACKUP] == before[SaveManager.SAVE] and _export_pair(),
		"显式写入真正有 Mall 原图的 v41 主档，原档保留为备份")


func _finish_control(sim: Simulation, before: Dictionary) -> bool:
	var events := sim.advance_to(180)
	var finished := events.filter(func(event): return event.type == &"auto_finished")
	return _check(finished.size() == 2 and finished[0].payload.rev == 1 and finished[1].payload.rev == 2
		and _part() == before and _export_json("finished.json", sim.snapshot()),
		"既有 V1 / 后续 V2 顺序完成各一次，不自动改磁盘")


func _future(before: Dictionary) -> bool:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED))
	var snapshot := sim.snapshot()
	var generation := SaveManager.current_generation()
	if not _check(SaveManager.slots()[0].status == "future", "旧 v40 识别为受保护的未来槽"):
		return false
	if not _check(not SaveManager.prepare_continue(1, END_CLOCK).ok
			and not SaveManager.start_slot(1, "continue").ok and not SaveManager.load_into(sim)
			and sim.snapshot() == snapshot, "旧进程拒绝候选、普通继续及兼容 read_into"):
		return false
	if not _check(not SaveManager.start_slot(1, "replace", SEED).ok and not SaveManager.save(sim)
			and SaveManager.current_generation() == generation and SaveManager.active_slot == 1,
			"旧进程拒绝覆盖和保存，不切槽或提升代次"):
		return false
	return _check(before.size() == 2 and _part() == before and _export_pair(),
		"主备原 SHA 不变且未生成新的暂存或前代")
