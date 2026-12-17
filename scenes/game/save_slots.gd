extends Control

## 由 GameRoot 统一转发轻触与返回，避免屏幕触摸和模拟鼠标各提交一次。
signal selected(simulation: Simulation)
signal cancelled()

const Settlement := preload("res://systems/progress/offline_settlement.gd")
const LANDSCAPE := preload("res://assets/release/title_landscape.png")
const MAIN_ICON := preload("res://assets/ui/save_main.png")
const ARCHIVE_ICON := preload("res://assets/ui/save_backup.png")
const WARNING := preload("res://assets/ui/status_warning.png")
const SKY := Color("102338")
const NIGHT := Color("09192a")
const INK := Color("152b3b")
const CLOUD := Color("ecf8eb")
const MINT := Color("8cecc5")
const SAND := Color("ffda88")
const SILVER := Color("a3bdca")
const DANGER := Color("ffae88")
const DEFAULT_SEED := ConfigLoader.DEFAULT_WORLD_SEED
const MAX_SEED := ConfigLoader.MAX_WORLD_SEED

var _face: FontFile = preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
var _rows := []
var _in_game := false
var _target := 0
var _seed_text := ""
var _action := ""
var _restart_source := {}
# Only true during the synchronous selected signal for an explicitly fresh slot.
var new_world_handoff := false
var _notice := ""
var _clock := 0.0
var _busy := false
var _job: Settlement
var offline := preload("res://scenes/game/offline_report_panel.gd").new()
var clock_rollback := false
var archive := {}
var _handoff_frame := -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_face.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	_face.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	_face.hinting = TextServer.HINTING_NONE


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var before := int(_clock * 3)
	_clock += delta
	if int(_clock * 3) != before:
		queue_redraw()


func open(in_game := false) -> void:
	if _job != null:
		_job.cancel()
		_job = null
	offline.reset()
	clock_rollback = false
	archive = {}
	_in_game = in_game
	_rows = SaveManager.slots()
	_target = 0
	_seed_text = ""
	_action = ""
	_restart_source = {}
	_notice = ""
	_busy = false
	show()
	queue_redraw()


## 同进程返回必须以暂停时已写盘的同一会话为源。无有效时长不重建世界；
## 有进度时只画结算层，不预读三档。原会话已封存，取消或失败后只能重新选档。
func start_live_resume(sim: Simulation, lease: int) -> Dictionary:
	if visible or _job != null:
		return {"ok": false, "phase": &"failed", "code": &"busy", "error": "已有存档操作"}
	var job := Settlement.new()
	var result := job.begin_resume(sim, lease)
	if result.phase == &"skipped":
		return result
	_in_game = false
	_rows = []
	clock_rollback = false
	archive = {}
	offline.reset()
	offline.slot = SaveManager.active_slot
	_job = job
	_busy = true
	show()
	_handle_settlement(result)
	return result


func open_resume_conflict(message: String) -> void:
	open(false)
	_notice = message if not message.is_empty() else "存档已变化，请重新选择"
	_handoff_frame = Engine.get_process_frames()


func back() -> bool:
	if not visible:
		return false
	if handoff_locked():
		return true
	if _busy:
		if not _rows.is_empty() or offline.drawn:
			_finish_offline()
		return true
	if not _notice.is_empty():
		_notice = ""
	elif _action == "new":
		_action = ""
		_target = 0
		_seed_text = ""
	elif not _action.is_empty():
		_action = ""
	elif _target:
		_target = 0
	elif _in_game:
		hide()
		cancelled.emit()
	else:
		return false
	queue_redraw()
	return true


func tap(point: Vector2) -> void:
	if not visible or handoff_locked() or (_rows.is_empty() and not _busy):
		return
	queue_redraw()
	if _busy:
		_offline_tap(point)
		return
	if not _notice.is_empty():
		_notice = ""
		return
	if _action == "new":
		_seed_tap(point)
		return
	if _target:
		_manage_tap(point)
		return
	if _in_game and return_rect().has_point(point):
		back()
		return
	for row in _rows:
		if not slot_rect(row.slot).has_point(point):
			continue
		match row.status:
			"empty":
				if seed_rect(row.slot).has_point(point):
					_target = row.slot
					_action = "new"
				else:
					_start(row.slot, "new")
			"upgrade_pending":
				# 不开放换种、替换或恢复上一代。玩家点此才继续核验首次升版。
				_start(row.slot, "continue")
			"future":
				_notice = "版本不兼容，存档已保护"
			"damaged":
				_notice = str(row.get("error", "无法读取，存档已保护"))
			_:
				if manage_rect(row.slot).has_point(point):
					_target = row.slot
				else:
					_start(row.slot, "continue")
		return


func _seed_valid() -> bool:
	if _seed_text.length() > 10 or not _seed_text.is_valid_int():
		return false
	var value := _seed_text.to_int()
	return value >= 0 and value <= MAX_SEED


## 数字只由触控键盘追加。保留第 11 位显示越界，不能把超长输入截成可提交的值。
func _seed_tap(point: Vector2) -> void:
	if seed_cancel_rect().has_point(point):
		back()
	elif seed_confirm_rect().has_point(point):
		if _seed_valid():
			_start(_target, "new", _seed_text.to_int())
	elif random_rect().has_point(point):
		_seed_text = str(RandomNumberGenerator.new().randi() & MAX_SEED)
	elif erase_rect().has_point(point):
		_seed_text = _seed_text.left(-1)
	elif _seed_text.length() < 11:
		for digit in 10:
			if digit_rect(digit).has_point(point):
				_seed_text += str(digit)
				return


func _manage_tap(point: Vector2) -> void:
	if cancel_rect().has_point(point):
		back()
	elif not _action.is_empty():
		if confirm_rect().has_point(point):
			_start(_target, _action)
	elif replace_rect().has_point(point):
		if _rows[_target - 1].get("archive_locked", false):
			_notice = "旧档异常，已停止替换"
		else:
			_restart_source = {}
			if _rows[_target - 1].get("generator_version") == ConfigLoader.CONTINUITY_GENERATOR_VERSION:
				var before := SaveManager.prepare_continuity_restart(_target)
				if not before.ok:
					open(_in_game)
					_notice = before.error
					return
				_rows[_target - 1] = before.row
				_restart_source = before.source
			_action = "replace"
	elif restore_rect().has_point(point) and not _rows[_target - 1].previous.is_empty():
		_action = "restore"


func _start(slot: int, action: String, world_seed := DEFAULT_SEED) -> void:
	_busy = true
	if action == "continue":
		offline.slot = slot
		_job = Settlement.new()
		_handle_settlement(_job.begin(slot))
		return
	var result: Dictionary
	if action == "new":
		# This is the development candidate size, not a published Android size decision.
		result = SaveManager.start_slot(slot, action, world_seed, ConfigLoader.CONTINUITY_GENERATOR_VERSION,
				ConfigLoader.DEFAULT_WORLD_SIZE)
	elif action == "replace" and not _restart_source.is_empty():
		result = SaveManager.start_slot(slot, action, world_seed, ConfigLoader.CONTINUITY_GENERATOR_VERSION,
				_rows[slot - 1].world_size, _restart_source)
	else:
		result = SaveManager.start_slot(slot, action, world_seed)
	if result.ok:
		hide()
		new_world_handoff = action in ["new", "replace"]
		selected.emit(result.simulation)
		new_world_handoff = false
		return
	open(_in_game)
	_notice = result.error


## 继续使用独立候选；未成功落盘前既不切换 GameRoot，也不展示任何结算数据。
func pump_offline() -> void:
	if visible and _job != null and offline.phase == &"running" and offline.drawn:
		_handle_settlement(_job.pump())


func _handle_settlement(result: Dictionary) -> void:
	queue_redraw()
	if result.phase == &"running":
		offline.update(result)
		return
	_job = null
	if result.phase != &"done" or not result.ok:
		open(_in_game)
		if result.phase != &"cancelled":
			_notice = result.error if not result.error.is_empty() else "结算失败，请重试"
		_handoff_frame = Engine.get_process_frames()
		return
	clock_rollback = result.code == &"rollback"
	archive = result.get("archive", {})
	if result.report.is_empty():
		offline.reset()
		hide()
	else:
		offline.show_report(result.report)
	selected.emit(result.simulation)


func _finish_offline() -> void:
	if offline.phase == &"running":
		_handle_settlement(_job.cancel())
	elif offline.phase == &"done" and offline.drawn:
		_handoff_frame = Engine.get_process_frames()
		offline.reset()
		_busy = false
		hide()


func handoff_locked() -> bool:
	return Engine.get_process_frames() == _handoff_frame


func offline_cancel_rect() -> Rect2:
	return offline.cancel_rect(size)


func offline_accept_rect() -> Rect2:
	return offline.accept_rect(size)


func offline_prev_rect() -> Rect2:
	return offline.prev_rect(size)


func offline_next_rect() -> Rect2:
	return offline.next_rect(size)


func _offline_tap(point: Vector2) -> void:
	if not offline.drawn:
		return
	if offline.phase == &"running":
		if offline_cancel_rect().has_point(point):
			_finish_offline()
		return
	if offline.open_issues(size, point):
		queue_redraw()
		return
	if offline_accept_rect().has_point(point):
		_finish_offline()
	elif offline_prev_rect().has_point(point):
		offline.turn(-1)
	elif offline_next_rect().has_point(point):
		offline.turn(1)


func _exit_tree() -> void:
	if _job != null:
		_job.cancel()
		_job = null


## 卡片最小高度 42。宽屏额外空间留给左侧游戏原画。
func _panel() -> Rect2:
	var w := clampf(floorf(size.x * 0.56), 196, 236)
	var h := clampf(floorf(size.y - 4), 176, 206)
	return Rect2(Vector2(size.x - w - 6, floorf((size.y - h) * 0.5)), Vector2(w, h))


func slot_rect(slot: int) -> Rect2:
	var panel := _panel()
	var pitch := floorf((panel.size.y - 30) / 3.0)
	return Rect2(panel.position + Vector2(0, 32 + pitch * (slot - 1)), Vector2(panel.size.x, pitch - 5))


func seed_rect(slot: int) -> Rect2:
	var rect := slot_rect(slot)
	return Rect2(rect.end - Vector2(64, rect.size.y), Vector2(64, rect.size.y))


## 固定在逻辑安全区内，不弹出会遮挡横屏内容的系统键盘。
func _seed_dialog() -> Rect2:
	var extent := Vector2(284, 164)
	return Rect2(((size - extent) * 0.5).floor(), extent)


func _key_rect(column: int, row: int) -> Rect2:
	return Rect2(_seed_dialog().position + Vector2(144 + 45 * column, 10 + 37 * row), Vector2(40, 33))


func digit_rect(digit: int) -> Rect2:
	if digit == 0:
		return _key_rect(1, 3)
	return _key_rect((digit - 1) % 3, floori((digit - 1) / 3.0))


func random_rect() -> Rect2:
	return _key_rect(0, 3)


func erase_rect() -> Rect2:
	return _key_rect(2, 3)


func seed_confirm_rect() -> Rect2:
	return Rect2(_seed_dialog().position + Vector2(10, 84), Vector2(124, 33))


func seed_cancel_rect() -> Rect2:
	return Rect2(_seed_dialog().position + Vector2(10, 121), Vector2(124, 33))


func manage_rect(slot: int) -> Rect2:
	var rect := slot_rect(slot)
	return Rect2(rect.end - Vector2(29, rect.size.y), Vector2(29, rect.size.y))


func return_rect() -> Rect2:
	var panel := _panel()
	return Rect2(panel.position + Vector2(panel.size.x - 46, 1), Vector2(46, 27))


func _dialog() -> Rect2:
	return Rect2(((size - Vector2(270, 144)) * 0.5).floor(), Vector2(270, 144))


func replace_rect() -> Rect2:
	return Rect2(_dialog().position + Vector2(12, 64), Vector2(117, 32))


func restore_rect() -> Rect2:
	return Rect2(_dialog().position + Vector2(141, 64), Vector2(117, 32))


func confirm_rect() -> Rect2:
	return Rect2(_dialog().position + Vector2(141, 102), Vector2(117, 30))


func cancel_rect() -> Rect2:
	var width := 246 if _action.is_empty() else 117
	return Rect2(_dialog().position + Vector2(12, 102), Vector2(width, 30))


func _draw() -> void:
	if _rows.is_empty():
		if offline.phase != &"":
			offline.paint(self)
		return
	var panel := _panel()
	_draw_landscape(int(panel.position.x) - 6)
	draw_texture(MAIN_ICON, panel.position + Vector2(1, 7))
	_text("选择存档", panel.position + Vector2(23, 19), CLOUD)
	if _in_game:
		_button(return_rect(), "返回", Color("2b4758"), CLOUD)
	for row in _rows:
		_draw_card(row)
	if offline.phase != &"":
		offline.paint(self)
		return
	if _action == "new":
		_draw_seed()
	elif _target:
		_draw_manage(_rows[_target - 1])
	if not _notice.is_empty():
		draw_rect(Rect2(Vector2.ZERO, size), Color("071524ba"))
		var box := Rect2((size * 0.5).floor() - Vector2(115, 26), Vector2(230, 52))
		_plate(box, INK, DANGER)
		_center(_notice, box.position + Vector2(115, 20), DANGER)
		_center("轻触返回", box.position + Vector2(115, 38), CLOUD)


func _draw_landscape(span: int) -> void:
	draw_rect(Rect2(Vector2.ZERO, size), SKY)
	var scale_px := maxi(1, floori(minf(span / 156.0, size.y / 166.0)))
	var extent := LANDSCAPE.get_size() * scale_px
	var origin := Vector2(floorf(span * 0.5 - 182 * scale_px), size.y - extent.y)
	draw_texture_rect(LANDSCAPE, Rect2(origin, extent), false)
	var horizon := maxi(int(size.y * 0.4), int(origin.y + extent.y * 0.28))
	draw_rect(Rect2(0, 0, size.x, horizon - 19), SKY)
	for i in 15:
		var mist := SKY
		mist.a = 1.0 - smoothstep(0.0, 14.0, i)
		draw_rect(Rect2(0, horizon - 19 + 3 * i, size.x, 3), mist)
	for i in 10:
		var fog := SKY
		fog.a = (i + 1) * 0.1
		draw_rect(Rect2(span - 20 + 2 * i, 0, 2, size.y), fog)
	draw_rect(Rect2(span, 0, size.x - span, size.y), SKY)
	for i in 18:
		var p := Vector2((i * 101 + 7) % span, (i * 37 + 6) % (horizon - 6))
		var gleam := Color("597285") if sin(_clock * 2 + i * 7) < 0.55 else SAND
		draw_rect(Rect2(p, Vector2.ONE), gleam)
		if i % 7 == 0:
			draw_line(p - Vector2.RIGHT, p + Vector2.RIGHT * 2, gleam)
			draw_line(p - Vector2.DOWN, p + Vector2.DOWN * 2, gleam)
	var mid := Vector2(floorf(span / 2.0), floorf(horizon * 0.51))
	_center("废物星球", mid + Vector2(1, 2), Color("956436"), 24)
	_center("废物星球", mid, SAND, 24)
	_center("SCRAP PLANET", mid + Vector2(0, 16), CLOUD)
	draw_rect(Rect2(span, 4, 1, size.y - 8), Color("30485c"))


func _draw_card(row: Dictionary) -> void:
	var number: int = row.slot
	var rect := slot_rect(number)
	var empty: bool = row.status == "empty"
	var locked: bool = row.status in ["future", "damaged"]
	var current := _in_game and number == SaveManager.active_slot
	var accent := SAND if current else (DANGER if locked else (SILVER if empty else MINT))
	var rim := SAND if current else (Color("3a5365") if empty else Color("55897f"))
	_plate(rect, Color("192f43") if empty else Color("1b3c49"), Color("915e54") if locked else rim)
	var center := rect.get_center().floor()
	var start := Vector2(rect.position.x, center.y)
	draw_rect(Rect2(rect.position + Vector2(1, 3), Vector2(2, rect.size.y - 6)), accent)
	_text("%02d" % number, start + Vector2(9, -3 if current else 4), accent)
	if current:
		_text("当前", start + Vector2(5, 11), SAND)
	draw_rect(Rect2(start + Vector2(30, -12), Vector2(1, 24)), rim)
	var content := start + Vector2(36, 0)
	if empty:
		_text("新建存档", content + Vector2(0, -3), CLOUD)
		_text("默认种子 %d" % DEFAULT_SEED, content + Vector2(0, 12), SILVER)
		var choice := seed_rect(number)
		_button(choice.grow_individual(-3, -5, -6, -5), "选种", Color("24544f"), MINT)
		return
	if row.status == "upgrade_pending":
		_text("升级待核对 · 点击继续", content + Vector2(0, -3), SAND)
		_text("请勿用旧版打开此档", content + Vector2(0, 12), SILVER)
		draw_texture(WARNING, Vector2(rect.end.x - 26, center.y - 6))
		return
	if locked:
		_text("版本不兼容" if row.status == "future" else "存档异常", content + Vector2(0, -3), DANGER)
		_text("已保护原文件", content + Vector2(0, 12), SILVER)
		draw_texture(WARNING, Vector2(rect.end.x - 26, center.y - 6))
		return
	_text(row.name, content + Vector2(0, -3), CLOUD)
	var detail := "清扫机 %d 台" % row.devices
	if row.status == "backup":
		detail = "备份可用"
	elif row.has("visited_count"):
		detail = "到访%d地 / %d台" % [row.visited_count, row.devices]
	_text(detail, content + Vector2(0, 12), SAND if row.status == "backup" else MINT)
	_button(Rect2(Vector2(rect.end.x - 66, center.y - 12), Vector2(36, 24)), "继续", SAND, NIGHT)
	var menu := manage_rect(number).get_center().floor()
	for i in [-5, 0, 5]:
		draw_rect(Rect2(menu + Vector2(i - 1, -1), Vector2(3, 3)), CLOUD)


func _draw_seed() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("06121dcc"))
	var box := _seed_dialog()
	_plate(box, INK, Color("668897"))
	var anchor := box.position + Vector2(72, 0)
	var valid := _seed_valid()
	var invalid := not _seed_text.is_empty() and not valid
	_center("存档 %02d · 世界种子" % _target, anchor + Vector2(0, 22), SAND)
	_plate(Rect2(box.position + Vector2(10, 31), Vector2(124, 30)), NIGHT, DANGER if invalid else MINT)
	if _seed_text.is_empty():
		_center("请输入数字", anchor + Vector2(0, 50), SILVER)
	else:
		_center(_seed_text, anchor + Vector2(0, 50), DANGER if invalid else CLOUD)
	_center("0 至 %d" % MAX_SEED, anchor + Vector2(0, 76), DANGER if invalid else SILVER)
	for digit in 10:
		_button(digit_rect(digit), str(digit), Color("2b4758"), CLOUD)
	_button(random_rect(), "随机", Color("24544f"), MINT)
	_button(erase_rect(), "退格", Color("67493e"), DANGER)
	if valid:
		_button(seed_confirm_rect(), "创建存档", SAND, NIGHT)
	else:
		_button(seed_confirm_rect(), "超出范围" if invalid else "创建存档", Color("1c3241"), DANGER if invalid else SILVER)
	_button(seed_cancel_rect(), "取消", Color("2b4758"), CLOUD)


func _draw_manage(row: Dictionary) -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("06121dcc"))
	var box := _dialog()
	var p := box.position
	_plate(box, INK, Color("668897"))
	draw_texture(ARCHIVE_ICON, p + Vector2(12, 9))
	var title := "管理存档 %02d" % _target
	if _action == "restore":
		title = "恢复存档 %02d？" % _target
		_center("种子 %d" % row.previous.world_seed, p + Vector2(205, 22), MINT)
	elif _action == "replace":
		title = "重新开始存档 %02d？" % _target
		_center("默认种子 %d" % DEFAULT_SEED, p + Vector2(205, 22), MINT)
	_text(title, p + Vector2(34, 22), SAND)
	draw_rect(Rect2(p + Vector2(12, 29), Vector2(246, 1)), Color("375565"))
	if _action.is_empty():
		_center("种子 %d" % row.world_seed, p + Vector2(205, 22), MINT)
		var visits := " · 到访%d地" % row.visited_count if row.has("visited_count") else ""
		_text("%s%s · 清扫机%d台" % [row.name, visits, row.devices], p + Vector2(12, 43), CLOUD)
		_text("保存于 " + _date(row.saved_at), p + Vector2(12, 58), SILVER)
		_button(replace_rect(), "重新开始", Color("67493e"), DANGER)
		if row.previous.is_empty():
			_button(restore_rect(), "暂无旧档", Color("1c3241"), SILVER)
		else:
			_button(restore_rect(), "恢复旧档", Color("24544f"), MINT)
	else:
		var source: Dictionary = row.previous if _action == "restore" else row
		_text("%s  ·  %s" % [source.name, _date(source.saved_at)], p + Vector2(12, 48), CLOUD)
		_text("当前进度会保留为可恢复的旧档。", p + Vector2(12, 68), SILVER)
		if _action == "replace" and not row.previous.is_empty():
			_text("存档仅保留一代，原旧档将被替换。", p + Vector2(12, 86), DANGER)
		_button(confirm_rect(), "确认恢复" if _action == "restore" else "确认替换", SAND, NIGHT)
	_button(cancel_rect(), "返回" if _action.is_empty() else "取消", Color("2b4758"), CLOUD)


func _date(stamp: int) -> String:
	if stamp <= 0:
		return "时间未知"
	var local_stamp := stamp + int(Time.get_time_zone_from_system().bias) * 60
	return Time.get_datetime_string_from_unix_time(local_stamp, true).left(16)


func _plate(rect: Rect2, body: Color, edge: Color) -> void:
	draw_rect(Rect2(rect.position + Vector2(2, 2), rect.size), NIGHT)
	draw_rect(Rect2(rect.position + Vector2(2, 0), rect.size - Vector2(4, 0)), edge)
	draw_rect(Rect2(rect.position + Vector2(0, 2), rect.size - Vector2(0, 4)), edge)
	draw_rect(rect.grow(-1), body)


func _button(rect: Rect2, label: String, body: Color, color: Color) -> void:
	_plate(rect.grow(-1), body, body.lightened(0.18))
	_center(label, rect.get_center().floor() + Vector2(0, 4), color)


func _text(label: String, at: Vector2, color: Color) -> void:
	draw_string(_face, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)


func _center(label: String, at: Vector2, color: Color, height := 12) -> void:
	var width := _face.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
	draw_string(_face, at - Vector2(floorf(width * 0.5), 0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, height, color)
