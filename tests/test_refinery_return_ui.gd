extends "res://tests/test_relocation_ui.gd"

## G07: only the initial position, kit, coins and input inventories are a fixture.
## Build, pay, power, dispatch, wait, operate the touch UI and decode the save for real.
const Fixture := preload("res://tests/test_refinery_integration.gd")
const RETURN := "return_refinery_delivery"
const RECEIPT := "refinery_delivery_returned"
const KIT := "factory_kit/4"
const DEPOT := Vector2(4.5, 28.5)
const PREVIEW := Vector2(194, 135)
const CONFIRM := Vector2(267, 135)
const CANCEL := Vector2(55, 135)
const WITNESS := "user://tests/refinery-return-cold-witness"
var _requests: Array[Dictionary] = []


func _row() -> Dictionary:
	return sim.query({"kind": "industry", "refinery": true}).get("refinery", {})


func _ticket() -> Dictionary:
	return _row().get("return_quote", {})


func _command(action: String, data: Dictionary) -> Dictionary:
	return sim.submit({"type": action, "payload": data})


func _configure(enabled: bool) -> bool:
	return _command("set_refinery", {"world_seed": sim.state.world_seed, "level_id": 1,
		"enabled": enabled, "keep": 0}).ok


func _tap_at(p: Vector2, index := 0) -> void:
	_touch(game._hud.get_transform() * (game._workshop._origin() + p), index)


func _button_at(p: Vector2) -> bool:
	return game._workshop._buttons.any(func(button): return button.rect.has_point(p))


func _digests() -> Array[String]:
	return [FileAccess.get_sha256(SaveManager.path(SaveManager.SAVE)),
		FileAccess.get_sha256(SaveManager.path(SaveManager.BACKUP))]


func _receipts() -> Array[Dictionary]:
	game._telemetry.flush()
	var rows: Array[Dictionary] = []
	for line in FileAccess.get_file_as_string(game._telemetry.session_path).split("\n", false):
		var row: Variant = JSON.parse_string(line)
		if row is Dictionary and row.get("event") == RECEIPT:
			rows.append(row)
	return rows


func _returned_state(row: Dictionary) -> bool:
	return not row.is_empty() and row.installed and not row.enabled and row.job.is_empty() \
		and row.packet == 0 and row.route.is_empty() and row.output == 3 and _ticket().is_empty()


func _refused(original: Dictionary) -> bool:
	var before := sim.snapshot()
	var denied := _command(RETURN, original)
	return not denied.ok and denied.events.is_empty() and sim.snapshot() == before


func _run() -> void:
	if OS.get_cmdline_user_args().has("--cold-read"):
		_cold_read()
	else:
		var ready := await _fixture()
		if ready:
			await _touch_journey()
	if is_instance_valid(game):
		game.queue_free()
		await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 and passed > 0 else 1)


func _fixture() -> bool:
	game = load("res://scenes/game/game.tscn").instantiate()
	game.show_slots_in_test = true
	root.add_child(game)
	game.set_process(false)
	var opened := SaveManager.start_slot(1, "new", 38157)
	if not opened.ok or not SaveManager.is_test_directory():
		_check("隔离空档", false)
		return false
	game._start_session(opened.simulation)
	game._audio_enabled = false
	game._vibration_enabled = false
	sim = game.sim
	sim.state.robot.pos = Vector2(7.5, 29.5)
	sim.state.industry.coins = 1000
	sim.state.industry.discovered["factory_kit"] = true
	sim.state.industry.products[KIT] = 1
	sim.state.add_materials({"metal": 12, "plastic": 6, "plant_fiber": 3, "bio_resin": 99})
	var build := Fixture.locate(sim, KIT)
	var built: bool = not build.is_empty() and _command("build_refinery", build).ok \
		and _command("depot", {"position": DEPOT}).ok
	var route := sim.query({"kind": "refinery_route", "index": 0})
	var connected: bool = built and not route.is_empty() and _command("connect_refinery", route).ok and _configure(true)
	_check("真实建站、造仓、按原格价连接，精炼消耗真实原料", connected \
		and sim.state.industry.coins == 1000 - route.price and sim.state.industry.products.is_empty())
	if not connected or failed:
		return false
	game._open_refinery()
	game._workshop.requested.connect(_observe_request)
	sim.advance_to(sim.state.tick + 90)
	game._refresh_workshop()
	await _frame()
	var in_transit := _row()
	_check("已发出的三份在途包不可退，不显示可触入口", in_transit.packet == 3 and in_transit.remaining > 0 \
		and _ticket().is_empty() and not _button_at(PREVIEW) and not _button_at(CONFIRM))
	sim.advance_to(sim.state.tick + int(route.ticks))
	game._refresh_workshop()
	await _frame()
	var waiting := _row()
	_check("仍在运行且到仓满格：原包等待，不成为可退报价", waiting.enabled and waiting.remaining == 0 \
		and waiting.blocked and waiting.packet == 3 and waiting.output == 0 and _ticket().is_empty() \
		and not _button_at(PREVIEW) and sim.state.material_count("plant_fiber") == 0)
	var stopped := _configure(false) and SaveManager.save(sim)
	game._refresh_workshop()
	await _frame()
	var q := _ticket()
	_check("停止、无在制、满仓且本站箱有余：出现准确三份退款为零的出口", stopped and _row().job.is_empty() \
		and not q.is_empty() and q.quantity == 3 and q.output == 0 and q.stock == 99 and q.refund == 0 \
		and not _digests().has("") and _button_at(PREVIEW) and not _button_at(CONFIRM) and _fits())
	return failed == 0


func _observe_request(command: Dictionary) -> void:
	if command.type == RETURN:
		_requests.append(command.payload.duplicate(true))


func _touch_journey() -> void:
	var before := sim.snapshot()
	var disk := _digests()
	_tap_at(PREVIEW, 0)
	_tap_at(CONFIRM, 1)
	await _frame()
	_check("首触只弹核对，同帧另一指命中确认区域也没有提交或存档", _requests.is_empty() \
		and _receipts().is_empty() and sim.snapshot() == before and _digests() == disk \
		and _button_at(CONFIRM) and _button_at(CANCEL) and not _button_at(PREVIEW) and _fits())
	_tap_at(CANCEL)
	await _frame()
	_check("显式取消不改线路、原包、余额或两份磁盘", sim.snapshot() == before and _digests() == disk \
		and _requests.is_empty() and _receipts().is_empty() and _button_at(PREVIEW) and not _button_at(CONFIRM))
	if failed:
		return
	var obsolete := _ticket()
	_tap_at(PREVIEW)
	await _frame()
	var changed := _configure(true)
	game._refresh_workshop()
	await _frame()
	var changed_state := sim.snapshot()
	_tap_at(CONFIRM)
	await _frame()
	_check("复核时启用站使其失效：原位置无确认，不误触变更后的表单", changed \
		and _ticket().is_empty() and not _button_at(CONFIRM) and _button_at(CANCEL) \
		and _requests.is_empty() and _receipts().is_empty() and sim.snapshot() == changed_state)
	_tap_at(CANCEL)
	await _frame()
	var reset := _configure(false) and SaveManager.save(sim)
	game._refresh_workshop()
	await _frame()
	var quote := _ticket()
	before = sim.snapshot()
	disk = _digests()
	var offline := SaveManager.prepare_continue(1, 1700000001)
	var candidate: Simulation = offline.get("simulation")
	var blocked := false
	if candidate != null:
		var initial := candidate.snapshot()
		var denied := candidate.submit({"type": RETURN, "payload": quote})
		blocked = not denied.ok and denied.events.is_empty() and candidate.snapshot() == initial \
			and candidate.query({"kind": "industry", "refinery": true}).get("refinery", {}).get("return_quote", {}).is_empty()
	_check("报价变化再恢复不可重放旧票，继续候选和本槽磁盘也都没有手工退包", reset and not quote.is_empty() \
		and quote != obsolete and _refused(obsolete) and blocked and _digests() == disk)
	if failed:
		return
	_tap_at(PREVIEW)
	await _frame()
	var stage := SaveManager.path(SaveManager.TEMP)
	if not SaveManager.is_test_directory() or DirAccess.make_dir_absolute(stage) != OK:
		_check("测试槽可安全注入写失败", false)
		return
	_tap_at(CONFIRM, 0)
	_tap_at(CONFIRM, 1)
	await _frame()
	var cleaned := DirAccess.remove_absolute(stage) == OK
	_check("正式银行写失败：同帧最多一次请求，主备原字节、在包线路、钱料不动，无成功回执", cleaned \
		and _requests.size() == 1 and _requests[0] == quote and _receipts().is_empty() \
		and game._workshop.notice.contains("保存失败") and sim.snapshot() == before and _digests() == disk)
	if failed:
		return
	quote = _ticket()
	_tap_at(PREVIEW, 0)
	_tap_at(CONFIRM, 1)
	await _frame()
	if _requests.size() != 1 or not _button_at(CONFIRM):
		_check("重试仍必须重新复核", false)
		return
	_tap_at(CONFIRM, 0)
	_tap_at(CONFIRM, 1)
	await _frame()
	var after := sim.snapshot()
	var expected := before.duplicate(true)
	expected.refineries.sites["1"].output = 3
	expected.refineries.sites["1"].link = {}
	var rows := _receipts()
	_check("只发一次回执：原包到本站出料箱后断线，其他状态逐字段不动，无退款",
		_requests.size() == 2 and _requests[1] == quote and rows.size() == 1 \
		and rows[0].materials == {"bio_resin": 3.0} and rows[0].refund == 0.0 and rows[0].sent_tick == float(quote.sent_tick) \
		and _returned_state(_row()) and after == expected and _digests()[0] != disk[0] and _digests()[1] == disk[0])
	if failed:
		return
	if OS.get_cmdline_user_args().has("--cold-write") and not _cold_write(quote):
		_check("留存独立冷进程所需的隔离合成槽", false)
		return
	var loaded := SaveManager.start_slot(1, "continue")
	var old_sim := sim
	if loaded.ok:
		sim = loaded.simulation
	var persisted: bool = loaded.ok and not SaveManager.recovered and sim != old_sim \
		and _returned_state(_row()) and sim.snapshot() == expected and _refused(quote)
	_check("同槽真正读盘：本站出料、无线路和无新入库保留，旧票不能重放", persisted)
	if failed:
		return
	game._start_session(sim)
	game._open_refinery()
	await _frame()
	_tap_at(Vector2(53, 135), 0)
	_tap_at(Vector2(53, 135), 1)
	await _frame()
	_check("单独手领实际三份，仅一次，停机与断线保持", _row().output == 0 and _row().route.is_empty() \
		and not _row().enabled and sim.state.material_count("bio_resin") == 102)


## Optional two-process witness. The runner must supply the same dedicated external
## APPDATA profile to both processes; fresh ordinary suites never use this directory.
func _cold_isolated() -> bool:
	var profile := OS.get_environment("SCRAP_A_REFINERY_RETURN_PROFILE").replace("\\", "/").simplify_path()
	var actual := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	return SaveManager.is_test_directory() and not profile.is_empty() and profile.is_absolute_path() \
		and actual.to_lower().begins_with(profile.trim_suffix("/").to_lower() + "/")


func _cold_write(ticket: Dictionary) -> bool:
	if not _cold_isolated() or DirAccess.dir_exists_absolute(WITNESS) \
			or DirAccess.make_dir_absolute(WITNESS) != OK:
		return false
	var source := SaveManager.path(SaveManager.SAVE)
	if DirAccess.copy_absolute(ProjectSettings.globalize_path(source), ProjectSettings.globalize_path(WITNESS.path_join("checkpoint.json"))) != OK:
		return false
	var f := FileAccess.open(WITNESS.path_join("proof.bin"), FileAccess.WRITE)
	if f == null:
		return false
	f.store_var({"ticket": ticket, "sha": FileAccess.get_sha256(source), "coins": sim.state.industry.coins,
		"tick": sim.state.tick})
	f.close()
	return true


func _cold_read() -> void:
	if not _cold_isolated():
		_check("无需读取用户目录，冷读限于同一隔离配置", false)
		return
	var source := WITNESS.path_join("checkpoint.json")
	var f := FileAccess.open(WITNESS.path_join("proof.bin"), FileAccess.READ)
	var proof: Variant = f.get_var() if f != null else null
	if not proof is Dictionary or proof.get("sha", "").is_empty() or proof.sha != FileAccess.get_sha256(source):
		_check("来自上一进程的合成槽原始 SHA 核验", false)
		return
	var copied := DirAccess.copy_absolute(ProjectSettings.globalize_path(source), ProjectSettings.globalize_path(SaveManager.path(SaveManager.SAVE))) == OK
	var loaded := SaveManager.start_slot(1, "continue") if copied else {}
	if not loaded.get("ok", false):
		_check("第二进程正式读档", false)
		return
	sim = loaded.simulation
	_check("第二进程冷重开：同一步、资金与材料留存，原包只在本站箱且线路消失",
		not SaveManager.recovered and sim.state.tick == proof.tick and sim.state.industry.coins == proof.coins \
		and sim.state.material_count("bio_resin") == 99 and _returned_state(_row()))
	_check("第二进程向正式入口提交原票，事件和库存保持不变", _refused(proof.ticket))
