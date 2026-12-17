extends "res://tests/test_auxiliary_journey.gd"

## BV2 / 03.3. True empty-slot player journey, not the synthetic compatibility fixture.
## The runner makes two private Godot processes; the second receives the first one's native
## main and backup bytes. All irreversible player actions use actual scene input.
const RETIRED_BANK := {"metal": 13, "plastic": 12, "organic": 21}
const REBUILT_BANK := {"metal": 7, "plastic": 9, "organic": 20}
const PAIR := [SaveManager.SAVE, SaveManager.BACKUP]
const NAMES := ["prepare", "rebuild"]
const RETIRE_OPEN := Rect2(242, 122, 59, 22)
const RETIRE_CANCEL := Rect2(10, 122, 140, 22)
const RETIRE_CONFIRM := Rect2(160, 122, 141, 22)
var _folder := ""
var _stage := ""
var _evidence := {}


func _init() -> void:
	_folder = OS.get_environment("AUX_RETIRE_QA_HOME").replace("\\", "/").simplify_path()
	var home := OS.get_user_data_dir().replace("\\", "/").simplify_path()
	if not _folder.is_absolute_path() or not home.begins_with(_folder + "/APPDATA/") \
			or (OS.get_cmdline_user_args().size() != 1 and OS.get_cmdline_user_args().size() != 4):
		quit(2)
		return
	SaveManager.use_test_directory()
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_stage = args[0]
	var ok := _require(SaveManager.is_test_directory() and SaveManager.set_test_time(T0)
		and not SaveManager.has_save(), "独立空测试目录与固定时钟")
	if ok and _stage == NAMES[0] and args.size() == 1:
		_boot()
		ok = await _story()
	elif ok and _stage == NAMES[1] and args.size() == 4:
		ok = await _rebuild(args)
	else:
		ok = false
	if is_instance_valid(game):
		game.free()
	await process_frame
	if ok and failed == 0:
		var f := FileAccess.open(SaveManager.path("aux_retire_receipt.json"), FileAccess.WRITE)
		ok = f != null and f.store_string(JSON.stringify(_evidence, "", true, true))
		if f != null:
			f.close()
	print("BV2_PROFILE ", SaveManager.directory.get_file())
	print("BV2_RESULT ", _stage, " pass=", passed, " fail=", failed, " ok=", ok)
	quit(0 if ok and failed == 0 else 1)


func _require(ok: bool, label: String) -> bool:
	return _check(label, ok)


func _hash_pair() -> Array:
	var out := []
	for name in PAIR:
		var hash_value := FileAccess.get_sha256(SaveManager.path(name))
		if hash_value.length() != 64:
			return []
		out.append(hash_value)
	return out


func _archive_disk(name: String) -> bool:
	var source := SaveManager.path(SaveManager.SAVE)
	var target := SaveManager.path(name)
	return not FileAccess.file_exists(target) and DirAccess.copy_absolute(source, target) == OK \
		and FileAccess.get_sha256(target) == FileAccess.get_sha256(source)


func _retire_quote() -> Dictionary:
	return game.sim.query({"kind": "auxiliary_quote", "request": {"action": "retire"}})


func _retired() -> bool:
	var w := game.sim.state
	var row := _aux()
	return w.world_seed == SEED_A and w.level_id == 1 and not row.installed and not row.within_range \
		and row.retire_reason == &"unknown_entity" and row.retire_quote.is_empty() \
		and _retire_quote().is_empty() and _offer("collect").is_empty() and _offer("unload").is_empty() \
		and w.materials == RETIRED_BANK and w.industry.coins == 0 and w.industry.products.is_empty() \
		and not game.sim.snapshot().has("auxiliaries")


func _story() -> bool:
	if not await _make_kit() or not await _erect() or not await _fill() or not await _both() or not await _claims():
		return false
	if not _require(_aux().get("retire_reason") == &"processing" and _retire_quote().is_empty(),
			"末批断电仍占用台，不能领取退役报价"):
		return false
	await _energy()
	await _panel(258, 132)
	await _leave()
	if not _require(_idle(121) and _aux().input == 0 and _aux().output == home_gain
			and _aux().get("retire_reason") == &"output" and _retire_quote().is_empty(),
			"实际恢复供电、处理末货；有出料时拒绝退役"):
		return false
	if not _walk(PORT) or not await _entry():
		return false
	await _panel(230, 135)
	var w := game.sim.state
	var snap := game.sim.snapshot()
	var row := _aux()
	var quote := _retire_quote()
	if not _require(row.installed and row.position == SITE and row.port == PORT and row.within_range
			and row.get("retire_reason") == &"ok" and row.get("retire_quote") == quote and not quote.is_empty()
			and row.used == 0 and row.input == 0 and row.job.is_empty() and not row.link.connected
			and w.materials == RETIRED_BANK and w.industry.coins == 0 and w.industry.products.is_empty()
			and w.cargo.is_empty() and _archive_disk("aux_retire_before.json"), "真领 13/12/21，台空、零币、零套件，已记录盘前状态"):
		return false
	var before := _hash_pair()
	var writes := int(SaveManager._writes.get(1, 0))
	if not _require(before.size() == 2 and await _review_retire(quote), "空台触屏打开退役核对"):
		return false
	if not _require(await _cancel_retire() and _shown() and _aux().installed and game.sim.snapshot() == snap
			and _hash_pair() == before and SaveManager._writes.get(1, 0) == writes, "真取消不写盘、不改库存或台"):
		return false
	if not await _review_retire(quote) or not await _confirm_retire():
		return false
	var expected := snap.duplicate(true)
	expected.erase("auxiliaries")
	if not _require(_retired() and game.sim.snapshot() == expected and _hash_pair().size() == 2
			and _hash_pair()[1] == before[0] and _hash_pair()[0] != before[0] \
			and SaveManager._writes.get(1, 0) == writes + 1, "双触确认只删本区空台，只轮换一次主备、无退款或联动"):
		return false
	_evidence.before = before
	_evidence.original_tick = snap.auxiliaries.sites["1"].built_tick
	_evidence.retired_tick = w.tick
	_evidence.kit = item_key
	_evidence.retired_sha = _hash_pair()[0]
	print("BV2 RETIRED ", _evidence)
	return true


## 已落盘的原始主备由 Windows 驱动核验后放入本进程唯一目录。
func _copy_native_pair(args: PackedStringArray) -> bool:
	var expect := [args[1], args[2]]
	for i in 2:
		var source := _folder.path_join("incoming").path_join(PAIR[i])
		var target := SaveManager.path(PAIR[i])
		if expect[i].length() != 64 or FileAccess.get_sha256(source) != expect[i] or FileAccess.file_exists(target) \
				or DirAccess.copy_absolute(source, target) != OK:
			return false
	return _hash_pair() == expect


func _spend_makes(remaining: Dictionary, output: String) -> bool:
	var w := game.sim.state
	return _only_product(output) and w.materials == remaining and w.industry.coins == 0


func _craft_fresh() -> bool:
	await _workbench()
	await _panel(62, 16)
	await _panel(187, 134)
	await _panel(240, 134, true)
	if not _require(_spend_makes({"metal": 10, "plastic": 12, "organic": 21}, "alloy_blank"),
			"制造页双触只造一件合金坯，实扣 3/0/0"):
		return false
	await _panel(154, 45)
	await _panel(240, 134)
	if not _require(_spend_makes({"metal": 8, "plastic": 11, "organic": 21}, "precision_rotor"),
			"合金坯真实消耗，转子扣 2/1/0"):
		return false
	await _panel(253, 45)
	await _panel(240, 134)
	if not _require(_spend_makes(REBUILT_BANK, "factory_kit"), "转子制造唯一新套件，扣 1/2/1"):
		return false
	item_key = game.sim.state.industry.products.keys()[0]
	await _leave()
	return true


func _original_site() -> bool:
	if not _walk(Vector2(7.5, 29.5)) or not await _entry():
		return false
	var snap := game.sim.snapshot()
	var grade := int(item_key.get_slice("/", 1))
	var quote := _offer("build")
	if not _require(not quote.is_empty() and quote.position == SITE and quote.port == PORT and quote.kit == item_key
			and quote.quantity == 1 and quote.price == 0, "新套件报价确为原址与原端口，不能使用已消耗套件"):
		return false
	await _panel(36 + grade * 59, 99)
	await _panel(250, 135)
	await _hit_map(SITE)
	if not _require(game._placing and game._pending_layout.get("payload") == quote and snap == game.sim.snapshot(),
			"真地图原址同报价；预览不扣套件"):
		return false
	_touch(game._hud.cancel_rect().get_center())
	await _draw_frame()
	if not _require(_shown() and not game._placing and snap == game.sim.snapshot(), "取消建台原位置仍可选，新套件完整"):
		return false
	await _panel(36 + grade * 59, 99)
	await _panel(250, 135)
	await _hit_map(SITE)
	if game._pending_layout.get("payload") != quote:
		return false
	var writes := int(SaveManager._writes.get(1, 0))
	_touch(game._hud.confirm_rect().get_center())
	_touch(game._hud.confirm_rect().get_center(), 2)
	await _draw_frame()
	var w := game.sim.state
	var row := _aux()
	var now := game.sim.snapshot()
	var site: Dictionary = now.get("auxiliaries", {}).get("sites", {}).get("1", {})
	if not _require(row.installed and row.position == SITE and row.port == PORT and row.kit == item_key
			and not row.link.connected and not row.link.enabled and row.link.feed.count == 0 and row.link.back.count == 0
			and row.input == 0 and row.used == 0 and row.job.is_empty() and w.materials == REBUILT_BANK
			and w.industry.coins == 0 and w.industry.products.is_empty() and now.freight == snap.freight
			and now.facilities == snap.facilities and now.water == snap.water
			and site.get("built_tick") == w.tick and w.tick > _evidence.retired_tick
			and SaveManager._writes.get(1, 0) == writes + 1 and _archive_disk("aux_retire_rebuild.json"),
			"确认只用一件新套件，新建造步，无入料、出料、专线或旧场变化"):
		return false
	_evidence.new_kit = item_key
	_evidence.new_tick = w.tick
	await _leave()
	return true


func _rebuild(args: PackedStringArray) -> bool:
	if not _require(args[3].is_valid_int() and _copy_native_pair(args), "异进程主备原文 SHA 相同"):
		return false
	_boot()
	_tap(game._slots.slot_rect(1))
	await _draw_frame()
	if not _require(not game._slots.visible and not SaveManager.recovered and _retired()
			and _hash_pair() == [args[1], args[2]], "真选槽同钟继续，退役持久、原字节不变、不回退备份"):
		return false
	_evidence.retired_tick = int(args[3])
	if not _require(game.sim.state.tick == _evidence.retired_tick and _walk(PORT) and _retired(),
			"实走到旧台口仍未恢复出口或报价"):
		return false
	if not await _craft_fresh() or not await _original_site():
		return false
	if not _require(_reopen() and _aux().installed and _aux().position == SITE and _aux().port == PORT
			and not _aux().link.connected and _walk(PORT) and _aux().within_range
			and _aux().input == 0 and _aux().used == 0 and game.sim.state.materials == REBUILT_BANK
			and game._save_game(),
			"同槽继续、实走到重建台口，确实恢复手工访问但不生成货"):
		return false
	_evidence.final_tick = game.sim.state.tick
	print("BV2 REBUILT ", _evidence)
	return true




## Require the requested region to be an enabled part of the real drawn Workshop hit map.
func _has_button(rect: Rect2) -> bool:
	return _shown() and game._workshop._buttons.any(func(row): return row.rect == rect)


func _hit_button(rect: Rect2, twice := false) -> bool:
	if not _has_button(rect):
		return false
	var p: Vector2 = game._workshop._origin() + rect.get_center()
	_touch(p)
	if twice:
		_touch(p, 2)
	await _draw_frame()
	return true


func _review_retire(quote: Dictionary) -> bool:
	var panel = game._workshop.auxiliary
	return panel.retire_review.is_empty() and await _hit_button(RETIRE_OPEN) \
		and panel.retire_review == quote and _has_button(RETIRE_CANCEL) and _has_button(RETIRE_CONFIRM) \
		and not _has_button(RETIRE_OPEN)


func _cancel_retire() -> bool:
	return await _hit_button(RETIRE_CANCEL) and game._workshop.auxiliary.retire_review.is_empty() \
		and not _has_button(RETIRE_CONFIRM) and _has_button(RETIRE_OPEN)


func _confirm_retire() -> bool:
	return await _hit_button(RETIRE_CONFIRM, true) and game._workshop.auxiliary.retire_review.is_empty() \
		and not _has_button(RETIRE_CONFIRM) and not _has_button(RETIRE_OPEN) \
		and game._workshop.notice == "辅助台已拆除 · 不返套件，不退币料"
