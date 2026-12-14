class_name GameRoot
extends Node2D

## 游戏入口：装配核心模拟与画面，负责固定步长推进、输入转发、存档。
## 场景与 UI 只通过 submit / query / advance_to 与核心交互。

const STEPS_PER_SECOND := Simulation.STEPS_PER_SECOND
const WORLD_PIXELS := Vector2(1024.0, 1024.0)   # 64 格 x 16 像素
const SAVE_DEBOUNCE := 3.0                      # 拾取后延迟落盘，避免频繁写
## 相机跟随的缓动系数：越大越贴手，越小越飘
const CAMERA_EASE := 12.0

var sim := Simulation.new()
var _status: Dictionary:
	get:
		return sim.query({"kind": &"status"})
## 本地埋点：整局的行为记录，用于量化分析与报告
var _telemetry: Telemetry = null
var _last_region := -1
var _region_enter_ms := 0
var _region_collects := 0
var world_config: Dictionary = {}

var _world_view: WorldView
var _neighbor: WorldView
var _neighbor_id := 0
var _neighbor_config := {}
var _destination := 0
var _to_dock := false
var _survey_check := 0
var _last_load := -1
var _last_cell := Vector2i(-99, -99)
var _camera: Camera2D
const Workshop := preload("res://scenes/game/workshop.gd")
var _workshop: Workshop
var _hud: GameHud
var _joystick: TouchJoystick

var _sfx: Dictionary = {}
var _last_pickup_ms := -100
var _audio_enabled := true
var _vibration_enabled := true

var _has_focus := true
var _app_paused := false
var _skip_resume_frame := false
var _live_sleep_pending := false
var _live_sleep_paused := false
var _live_sleep_lease := 0
var _live_sleep_code := &"ok"
var _sample_frames := OS.is_debug_build() and OS.has_feature("android")
var _accumulator := 0.0
var _save_timer := -1.0
var _feedback_timer := 0.0
var _placing := false
var _slot_confirm_pending := false
var _layout_kind := ""
var _layout_value: Variant
var _pending_layout := {}
const FEEDBACK_LIFE := 1.8

## 自动化冒烟测试开关：命令行加 `-- --autotest` 启动后，
## 机器会自动走向最近的垃圾，验证「摇杆 → 命令 → 模拟 → 事件 → HUD」整条链路。
var _autotest := false
var _autotest_time := 0.0
var _autotest_initial := 0
var _shot_at_3 := false
var _shot_at_15 := false
var _shot_at_35 := false
var _shot_at_pull := false
var _autotest_level2_seen := false

## 当前地块下标（0 起），以及能进下一块地的状态
var _level_index := 0
var _unlock_all := false
var _show_map_on_ready := false
const Slots := preload("res://scenes/game/save_slots.gd")
var _slots: Slots
var show_slots_in_test := false
var _mini_cache := {}
var _restored_archive := {}
var _pending_ending := {}


func _ready() -> void:
	get_tree().quit_on_go_back = false
	if OS.is_debug_build():
		for arg in OS.get_cmdline_user_args():
			if arg == "--show-map":
				_show_map_on_ready = true
			elif arg == "--autotest":
				_autotest = true
			elif arg.begins_with("--level="):
				_level_index = clampi(int(arg.split("=")[1]) - 1, 0, ConfigLoader.load_level_list().size() - 1)
				_unlock_all = true
	if _autotest or _unlock_all or _show_map_on_ready:
		SaveManager.use_test_directory()
	var force_picker := show_slots_in_test
	if OS.is_debug_build() and OS.get_cmdline_user_args().has("--show-slots"):
		force_picker = true
		SaveManager.use_test_directory()
	var layer := CanvasLayer.new()
	layer.name = "SaveLayer"
	layer.layer = 30
	add_child(layer)
	_slots = Slots.new()
	_slots.hide()
	layer.add_child(_slots)
	_slots.selected.connect(_start_session)
	_slots.cancelled.connect(_cancel_slots)
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()
	if not SaveManager.is_test_directory() or force_picker:
		_slots.open(false)
		return
	# 独立玩法测试可指定初始区域，正式启动一律先选档。
	var initial := Simulation.new()
	if not SaveManager.has_save() or not SaveManager.load_into(initial):
		initial.setup(ConfigLoader.load_level_config(_level_index, ConfigLoader.DEFAULT_WORLD_SEED))
	_start_session(initial)


func _open_slots() -> void:
	_joystick.release_all()
	sim.reset_move_input()
	# 这次保存若刚补签了首次档案，不能让选档层立刻遮掉它。
	if not _save_game() or _workshop.planet.first:
		_hud.close_region_select()
		return
	_telemetry.reset_frames()
	_telemetry.flush()
	_cancel_overlay()
	_slots.open(true)


func _cancel_slots() -> void:
	_slots.hide()
	_skip_resume_frame = true
	_open_region_select()


func _start_session(selected: Simulation) -> void:
	_clear_live_sleep()
	# 报告已入账，但确认前仍由选档层独占输入，主世界暂停。
	if _slots.offline.phase != &"done":
		_slots.hide()
	else:
		# 报告独占输入时不消耗此标记，回到现场的首帧才清除。
		_skip_resume_frame = true
	if _telemetry != null:
		_telemetry.finish()
		_joystick.release_all()
		_clear_neighbor()
		for layer in [_hud.get_parent(), _joystick.get_parent()]:
			remove_child(layer)
			layer.queue_free()
		sim.reset_move_input()
	sim = selected
	# 已载入的首达档案只供回看，不能因为读档而重新授予。
	_restored_archive = sim.query({"kind": "planet_archive"})
	_pending_ending = {}
	# 小地图按区号缓存，仅在本次选定的世界内复用。
	_mini_cache.clear()
	_last_region = -1
	_level_index = _status.level_id - 1
	_destination = 0
	_to_dock = false
	_last_load = -1
	_accumulator = 0.0
	_save_timer = -1.0
	_feedback_timer = 0.0
	world_config = ConfigLoader.load_level_config(_level_index, _status.world_seed)
	var prefs := ConfigFile.new()
	if prefs.load(SaveManager.path("settings.cfg")) == OK:
		_audio_enabled = prefs.get_value("feedback", "audio", true)
		_vibration_enabled = prefs.get_value("feedback", "vibration", true)

	_telemetry = Telemetry.new()
	_telemetry.start({
		"version": "v0.4.3-dispatch",
		"platform": OS.get_name(),
		"start_region": _level_index + 1,
	})

	if _world_view == null:
		_build_view()
		_build_camera()
		_build_audio()
	else:
		_world_view.setup(sim, world_config)
		_world_view.navigation.clear()
	_build_hud()
	_build_joystick()
	_on_viewport_resized()
	_hud.feedback_options = [_audio_enabled, _vibration_enabled]
	if SaveManager.recovered:
		_show_feedback("已从备份恢复")
	_hud.refresh(sim.query({"kind": &"collection"}))
	_update_camera(true)
	_push_minimap_terrain()
	_announce_region("start")
	if not _slots.archive.is_empty():
		_restored_archive = _slots.archive
		_slots.archive = {}
		# 首次离线达标：结算报告优先，玩家关闭后再展示一次纪念页。
		if _slots.visible:
			_slots.hidden.connect(_open_planet.bind(true), CONNECT_ONE_SHOT)
		else:
			_open_planet(true)
	if _slots.clock_rollback:
		_show_feedback("时钟回拨，本次未计离线进度")

	if _autotest:
		_autotest_initial = _status.waste_remaining
		print("[AUTOTEST] 启动，初始地面垃圾 %d 件，货舱 %d/%d"
			% [_autotest_initial, _status.used, _status.capacity])


func _build_view() -> void:
	_world_view = WorldView.new()
	_world_view.name = "WorldView"
	add_child(_world_view)
	_world_view.setup(sim, world_config)


func _build_camera() -> void:
	_camera = Camera2D.new()
	_camera.name = "Camera"
	add_child(_camera)
	_camera.make_current()
	_camera.position = Vector2(WORLD_PIXELS.x * 0.5, WORLD_PIXELS.y * 0.5)
	_camera.limit_left = -WorldState.Water.WIDTH * 16 if sim.state.water.active else 0
	_camera.limit_top = 0
	_camera.limit_right = int(WORLD_PIXELS.x)
	_camera.limit_bottom = int(WORLD_PIXELS.y)
	_camera.limit_smoothed = false
	_camera.position_smoothing_enabled = true
	_camera.position_smoothing_speed = 8.0


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	layer.layer = 10
	add_child(layer)

	_hud = GameHud.new()
	_hud.name = "Hud"
	_hud.position = Vector2.ZERO
	_hud.size = _viewport_size()
	_hud.unload_requested.connect(_on_unload_requested)
	_hud.craft_requested.connect(_on_craft_requested)
	_hud.upgrade_requested.connect(_on_upgrade_requested)
	_hud.region_chosen.connect(_on_region_chosen)
	_hud.map_requested.connect(_open_region_select)
	_hud.option_requested.connect(_toggle_option)
	_hud.slots_requested.connect(_open_slots)
	_hud.planet_requested.connect(_open_planet)
	_hud.survey_requested.connect(_open_survey)
	_hud.kelp_requested.connect(_open_kelp)
	layer.add_child(_hud)
	_hud.workshop_requested.connect(_open_workshop.bind(0))
	_hud.cargo_requested.connect(_open_workshop.bind(4))
	_workshop = Workshop.new()
	_workshop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_workshop.hide()
	_hud.add_child(_workshop)
	_workshop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_workshop.requested.connect(_on_industry_command)
	_workshop.changed.connect(_refresh_workshop)
	_workshop.survey_requested.connect(_track_survey)
	_workshop.kelp_requested.connect(_track_kelp)
	_workshop.layout_requested.connect(_start_layout)
	_workshop.sort_requested.connect(_sort_requested)


## 选址暂停模拟；只提交地图上已经展示过的报价。
func _open_field_station() -> void:
	_cancel_overlay()
	_open_workshop(0)
	_workshop.field_station.open()
	_refresh_workshop()


func _preview_field_station(point: Vector2) -> void:
	var request := {"action": "build", "position": point}
	var quote := sim.query({"kind": "field_station_quote", "request": request})
	var path: Array = quote.get("path", [])
	_world_view.layout_preview = {"target": "field_station", "position": point, "path": path, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	_hud.refinery_path = path
	_hud.field_path = not path.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "请改选 3×3 可达空地"
		_hud.layout_detail = "避开建筑、道路、栖地及废品"
		return
	_hud.refinery_right = _ui_point(get_canvas_transform() * (point * WorldView.TILE)).x < _hud.size.x * 0.5
	_hud.layout_prompt = "集运站 · 专线 %d 格 · 单程 %.1f 秒" % [quote.cells, float(quote.ticks) / Simulation.STEPS_PER_SECOND]
	var coins: int = _workshop.data.coins
	if coins < quote.price:
		_hud.layout_warning = true
		_hud.layout_detail = "需 %d 币 · 还差 %d 币" % [quote.price, quote.price - coins]
		return
	_hud.layout_detail = "付后余 %d 币 · 拆站不退" % (coins - quote.price)
	_hud.layout_confirm = "确认付 %d 币" % quote.price
	_pending_layout = {"type": "field_station", "payload": quote}


func _open_auxiliary(kit := "") -> void:
	_cancel_overlay()
	_open_workshop(0)
	_workshop.auxiliary.open()
	if not kit.is_empty():
		_workshop.auxiliary.grade = int(kit.get_slice("/", 1))
	_refresh_workshop()


func _preview_auxiliary(point: Vector2) -> void:
	var request := {"action": "build", "position": point, "kit": _layout_value}
	var quote := sim.query({"kind": "auxiliary_quote", "request": request})
	_world_view.layout_preview = {"target": "auxiliary", "position": point, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "请改选 3×3 可达空地"
		_hud.layout_detail = "避开建筑、道路、栖地及废品"
		return
	var grade := int(str(quote.kit).get_slice("/", 1))
	_hud.layout_prompt = "辅助台 (%d,%d) · 占地 3×3" % [int(point.x), int(point.y)]
	_hud.layout_detail = "下方交领 · 不接主场物流"
	_hud.layout_confirm = "扣%s套件建台" % Workshop.R.GRADES[grade]
	_pending_layout = {"type": "auxiliary", "payload": quote}


func _open_refinery() -> void:
	_cancel_overlay()
	_open_workshop(2)
	_workshop.ecology.open(_workshop.data)
	_workshop.ecology.service = "fiber"
	_workshop.refinery.open()
	_refresh_workshop()


func _refinery_route(index: int) -> void:
	var offer := sim.query({"kind": "refinery_route", "index": index})
	var coins: int = _workshop.data.coins
	if offer.is_empty():
		_hud.layout_prompt = "精炼站至仓 %d · 无可用路线" % (index + 1)
		_hud.layout_detail = "取消后可改选本地仓库"
		_hud.layout_warning = true
		return
	_world_view.layout_preview = {"path": offer.path}
	_hud.refinery_path = offer.path
	var midpoint: Vector2 = (offer.from + offer.to) * (WorldView.TILE * 0.5)
	_hud.refinery_right = _ui_point(get_canvas_transform() * midpoint).x < _hud.size.x * 0.5
	_hud.layout_prompt = "树脂至仓 %d · %d 格 · %d 步" % [index + 1, offer.length, offer.ticks]
	if coins < offer.price:
		_hud.layout_warning = true
		_hud.layout_detail = "需 %d 币 · 还差 %d 币" % [offer.price, offer.price - coins]
		return
	_hud.layout_detail = "余额 %d · 断线不退" % coins
	_hud.layout_confirm = "确认付 %d 币" % offer.price
	_pending_layout = {"type": "connect_refinery", "payload": offer}


func _preview_refinery(point: Vector2) -> void:
	var quote := sim.query({"kind": "refinery_build_quote", "position": point, "kit": _layout_value})
	_world_view.layout_preview = {"target": "refinery", "position": point, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "需可达 3×3 空地，底边留出口"
		_hud.layout_detail = "避开建筑、道路及栖地"
		return
	var grade := int(str(quote.kit).get_slice("/", 1))
	_hud.layout_prompt = "精炼站 (%d,%d) · 占地 3×3" % [int(point.x), int(point.y)]
	_hud.layout_detail = "不扣币 · 接线另计"
	_hud.layout_confirm = "扣%s套件建站" % Workshop.R.GRADES[grade]
	_pending_layout = {"type": "build_refinery", "payload": quote}


## 取货与断线需要核对第二次；只有在地图选择接通时才会收到带路径的报价。
func _sort_requested(request: Dictionary) -> void:
	var bid := sim.query({"kind": "sorting_quote", "request": request})
	if bid.is_empty():
		_workshop.notice = "分拣条件已变化，请重新查看"
	elif request.action == "configure":
		_bank_transaction({"type": "sorting", "payload": bid})
	else:
		_workshop.sorting.pending = bid


func _open_sorting(draft: Dictionary) -> void:
	_cancel_overlay()
	_open_workshop(8)
	_workshop.depot = draft.index
	_workshop.sorting.open(draft.index, draft)
	_refresh_workshop()


func _sorting_route(request: Dictionary, review: bool) -> void:
	var line := {}
	if review:
		for item in sim.query({"kind": "sorting"}).get("lines", []):
			if item.index == request.index and item.source == request.source:
				line = item
				break
	else:
		line = sim.query({"kind": "sorting_quote", "request": request})
	if line.is_empty():
		_hud.layout_prompt = "两端没有可用分拣路线"
		_hud.layout_warning = true
		return
	var sorting = _workshop.sorting
	var station: String = sorting.source_name(line.source)
	var item: String = sorting.material(line.id)
	var balance: int = _workshop.data.coins
	_world_view.layout_preview = {"path": line.path}
	_hud.refinery_path = line.path
	var midpoint: Vector2 = (line.from + line.to) * (WorldView.TILE * 0.5)
	_hud.refinery_right = _ui_point(get_canvas_transform() * midpoint).x < _hud.size.x * 0.5
	_hud.layout_prompt = "%s→仓%d · %s %d格/%d步" % [station, line.index + 1, item, line.length, line.ticks]
	if review:
		_hud.layout_detail = "已付%d币 · 在途%d 余%d步" % [line.price, line.packet, line.remaining]
		return
	if balance < line.price:
		_hud.layout_warning = true
		_hud.layout_detail = "需 %d 币 · 还差 %d 币" % [line.price, line.price - balance]
		return
	_hud.layout_detail = "优先%d 留%d · 断线不退" % [line.priority, line.keep]
	_hud.layout_confirm = "确认付 %d 币" % line.price
	_pending_layout = {"type": "sorting", "payload": line}


func _start_layout(kind: String, value: Variant) -> void:
	if kind in ["move_depot", "move_facility"]:
		# 工坊内模拟仍在走，以点下按钮时的最新状态为准。
		_refresh_workshop()
		var rows: Array = _workshop.data.depots
		var warehouse := kind == "move_depot"
		var blocker := Workshop.relocation_blocker(rows, value if warehouse else -1, _workshop.data.get("refinery_index", -1))
		if _workshop.sorting.blocks(_workshop.data.get("sorting", {}), value if warehouse else -1):
			blocker = "须先解除分拣线"
		if not warehouse and _workshop.data.get("field_station_bound", false):
			blocker = "迁址前先清空并拆除集运站"
		if not blocker.is_empty():
			_workshop.notice = blocker
			return
		var origin: Vector2 = rows[value].pos if warehouse else sim.query().facilities[0].position
		_world_view.layout_preview = {"from": origin, "target": "depot" if warehouse else "facility"}
		var title := "物流仓 %d" % (value + 1) if warehouse else "普通处理场"
		_hud.layout_prompt = "%s · 点空地预览新址" % title
		_hud.layout_detail = "原址 (%d,%d) · 确认前不扣费" % [int(origin.x), int(origin.y)]
		_joystick.hide()
	elif kind in ["field_station", "auxiliary", "refinery", "refinery_route", "sorting", "sorting_view"]:
		_joystick.hide()
		if kind == "field_station":
			_hud.layout_prompt = "集运站 · 点 3×3 空地底边中格"
			_hud.layout_detail = "下方留站口 · 预览不扣费"
		elif kind == "auxiliary":
			_hud.layout_prompt = "辅助台 · 点 3×3 空地底边中格"
			_hud.layout_detail = "下方留一格台口 · 确认才扣件"
		elif kind == "refinery":
			_hud.layout_prompt = "精炼站 · 点 3×3 空地底边中格"
			_hud.layout_detail = "仅预览，确认前不扣件"
	else:
		_hud.layout_prompt = "选择物流仓位置" if kind == "depot" else "点地面指定清扫中心"
	_layout_kind = kind
	_layout_value = value
	_pending_layout = {}
	_workshop.hide()
	_placing = true
	_hud.placing = true
	if kind in ["sorting", "sorting_view"]:
		_sorting_route(value, kind == "sorting_view")
	elif kind == "refinery_route":
		_refinery_route(value)
	elif kind == "route":
		var quote := sim.query({"kind": "route", "index": value})
		if quote.is_empty():
			_hud.layout_prompt = "无可用路线"
		else:
			_pending_layout = {"type": "connect_depot", "payload": quote}
			_world_view.layout_preview = quote
			_hud.layout_prompt = "处理场至仓 %d   %d 格 · %d 币" % [value + 1, quote.path.size() - 1, quote.price]
			_hud.layout_confirm = "确认支付 %d 币" % quote.price
	_hud.queue_redraw()


func _preview_relocation(point: Vector2) -> void:
	var target := "depot" if _layout_kind == "move_depot" else "facility"
	var origin: Vector2 = _world_view.layout_preview["from"]
	var offer := sim.query({"kind": "relocation", "target": target, "index": _layout_value, "position": point})
	_hud.layout_warning = offer.is_empty()
	if offer.is_empty():
		_world_view.layout_preview = {"target": target, "from": origin, "position": point, "valid": false}
		_hud.layout_prompt = "这是原址，请另选空地" if origin == point else "此处被占或不可达，请另选空地"
		_hud.layout_detail = "避开障碍、建筑和通行口"
		return
	_world_view.layout_preview = offer
	var coins: int = _workshop.data.coins
	var price: int = offer.price
	if target == "depot":
		if offer.connected:
			_hud.layout_prompt = "仓 %d · 新线 %d 格 · %d 币" % [offer.index + 1, offer.path.size() - 1, price]
		else:
			_hud.layout_prompt = "仓 %d 免费迁移 · 接线另付 %d 币" % [offer.index + 1, offer.route_price]
	elif offer.routes.is_empty():
		_hud.layout_prompt = "处理场 · 无已接线路，免费迁址"
	else:
		var cells := 0
		for line in offer.routes:
			cells += line.path.size() - 1
		_hud.layout_prompt = "处理场 · %d 条线 %d 格 · %d 币" % [offer.routes.size(), cells, price]
	if coins < price:
		_hud.layout_warning = true
		_hud.layout_detail = "余额不足 · 还差 %d 币" % (price - coins)
		return
	_hud.layout_detail = "余额 %d 币 · 旧线不退" % coins if price > 0 else "新址 (%d,%d) · 点地面可改" % [int(point.x), int(point.y)]
	_hud.layout_confirm = "确认支付 %d 币" % price if price > 0 else "确认免费迁址"
	_pending_layout = {"type": _layout_kind, "payload": offer}


func _confirm_layout() -> void:
	if _layout_kind == "field_station":
		var command := _pending_layout
		_open_field_station()
		_bank_transaction(command)
		return
	if _layout_kind == "auxiliary":
		var command := _pending_layout
		_open_auxiliary(_layout_value)
		_bank_transaction(command)
		return
	if _layout_kind == "sorting":
		var command := _pending_layout
		_open_sorting(_layout_value)
		_bank_transaction(command)
		return
	if _layout_kind in ["refinery", "refinery_route"]:
		var command := _pending_layout
		_open_refinery()
		_bank_transaction(command)
		return
	var payload: Dictionary = _pending_layout.payload
	var before := sim.snapshot() if _layout_kind != "zone" else {}
	var result := sim.submit(_pending_layout)
	if not result.ok:
		_hud.layout_prompt = _code_to_text(result.code)
		if _layout_kind in ["move_depot", "move_facility"]:
			_pending_layout = {}
			_hud.layout_confirm = ""
			_hud.layout_warning = true
			_hud.layout_detail = "请重新选址或取消"
			_world_view.layout_preview = {"target": payload.target, "from": payload["from"]}
		_hud.queue_redraw()
		return
	var kind := _layout_kind
	# 仓库、直送线和迁移费用与存档一同生效。不能先派发成功回执再发现写入失败。
	if kind != "zone" and not _save_game(false):
		var restored := SaveManager.rollback_unwritten(sim, before)
		_cancel_overlay()
		_hud.refresh(sim.query())
		_open_workshop(0 if kind == "move_facility" else 8)
		_workshop.notice = "保存失败，未结算" if restored else "保存失败，请重载"
		_play_sfx("deny")
		return
	_cancel_overlay()
	_open_workshop({"zone": 7, "move_facility": 0}.get(kind, 8))
	_dispatch_events(result.events)
	match kind:
		"depot":
			_workshop.depot = _workshop.data.depots.size() - 1
			_workshop.notice = "建仓完成，点预览路线接通物流"
		"route":
			_workshop.notice = "物流已接通"
		"zone":
			_workshop.notice = "作业区已更新"
		"move_depot", "move_facility":
			var title := "普通处理场"
			if kind == "move_depot":
				_workshop.depot = payload.index
				title = "物流仓 %d" % (payload.index + 1)
			else:
				_update_route(true)
			_hud.refresh(sim.query())
			var cost := "支付 %d 币" % payload.price if payload.price else "免费"
			_workshop.notice = "%s 已迁至 (%d,%d) · %s" % [title, int(payload.position.x), int(payload.position.y), cost]
	if kind == "zone" and not _save_game():
		_workshop.notice = "保存失败，请检查存储空间"


func _layout_tap(screen: Vector2) -> void:
	var local := _ui_point(screen)
	var moving := _layout_kind in ["field_station", "auxiliary", "move_depot", "move_facility", "refinery", "refinery_route"]
	if _hud.confirm_rect().has_point(local):
		# 选点同帧的第二个触点不能支付尚未绘制的报价。
		if not _pending_layout.is_empty():
			if _hud.layout_confirm_drawn:
				_confirm_layout()
			return
		if moving:
			return
	if moving and (_hud.prompt_rect().has_point(local) or _hud.detail_rect().has_point(local)):
		return
	if _layout_kind in ["route", "refinery_route", "sorting", "sorting_view"]:
		return
	var point := (get_canvas_transform().affine_inverse() * screen / WorldView.TILE).floor() + Vector2.ONE * 0.5
	_pending_layout = {}
	_hud.layout_confirm = ""
	if moving:
		if _layout_kind == "field_station":
			_preview_field_station(point)
		elif _layout_kind == "auxiliary":
			_preview_auxiliary(point)
		elif _layout_kind == "refinery":
			_preview_refinery(point)
		else:
			_preview_relocation(point)
		_hud.queue_redraw()
		return
	_world_view.layout_preview = {"position": point, "valid": false}
	if _layout_kind == "depot":
		var offer := sim.query({"kind": "placement", "position": point})
		if offer.is_empty():
			_hud.layout_prompt = "不可放置，请另选可达空地"
		else:
			_world_view.layout_preview = offer
			_pending_layout = {"type": "depot", "payload": {"position": point}}
			_hud.layout_prompt = "建仓 3 金属 2 塑料 · 接线另付 %d 币" % offer.price
			_hud.layout_confirm = "确认建仓"
	else:
		var info := sim.query({"kind": "zone", "id": _layout_value, "position": point})
		if info.is_empty():
			_hud.layout_prompt = "请选择可达的陆地"
		else:
			_world_view.layout_preview = info
			_pending_layout = {"type": "device", "payload": {"action": "zone", "id": _layout_value, "position": point}}
			_hud.layout_prompt = "作业半径 %d 格，点击可改位置" % info.radius
			_hud.layout_confirm = "确认作业区"
	_hud.queue_redraw()


func _open_planet(celebrate := false) -> void:
	_cancel_overlay()
	_open_workshop(2)
	_workshop.planet.open(celebrate)
	_refresh_workshop()


func _open_workshop(tab := 0) -> void:
	_workshop.skimmer.close()
	_workshop.auxiliary.close()
	_workshop.field_station.close()
	_workshop.guide.close()
	_workshop.sorting.close()
	_workshop.harvester.close()
	_workshop.refinery.close()
	_workshop.planet.close()
	_workshop.power.close()
	_workshop.bench.close()
	_workshop._buttons.clear()
	_workshop.tab = tab
	_joystick.release_all()
	sim.reset_move_input()
	_workshop.notice = ""
	_workshop.show()
	_refresh_workshop()


func _refresh_workshop() -> void:
	var progress := sim.query({"kind": "planet"}) if _workshop.planet.active else {}
	var view := sim.query(_workshop.filters())
	if _workshop.skimmer.active:
		var order := _workshop.skimmer.request(view.get("skimmer", {}))
		if not order.is_empty():
			view["skimmer_order"] = sim.query({"kind": "skimmer_quote", "request": order})
	if _workshop.sorting.active:
		# 只核对正在查看的实箱或待确认单，不在每帧重算接线路径。
		var ports := _workshop.sorting
		var bin: Dictionary = view.get("sorting", {}).get("bins", {}).get(str(ports.index), {})
		if not ports.pending.is_empty() or bin.get("used", 0) > 0:
			var operation := ports.request(ports.pending.get("action", "collect"))
			view["sorting_check"] = sim.query({"kind": "sorting_quote", "request": operation})
	if _workshop.planet.active:
		var journal := sim.query({"kind": "journal"})
		# 已确认的历史和成就才可供回看，尚未落盘的首达不能替代档案。
		journal.archive = _restored_archive
		journal.abilities.rebirth = not _restored_archive.is_empty()
		view.journal = journal
	_workshop.kelp_tracking = not _hud.kelp.is_empty()
	_workshop.refresh(view, progress, _restored_archive)


## 只在确实落盘后切换到首次达标页面。档案不依据闸口、百分比或未提交的模拟快照。
func _commit_ending(event: Dictionary) -> bool:
	var result := SaveManager.confirm_ending(sim, event)
	if not result.ok or result.archive.is_empty():
		return false
	_restored_archive = result.archive
	_pending_ending = {}
	_save_timer = -1.0
	_open_planet(true)
	return true


## 滤芯是单件不可逆安装，先存再播，失败时连同可能触发的首达一起回退。
func _install_filter(command: Dictionary) -> void:
	var before := sim.snapshot()
	var result := sim.submit(command)
	if not result.ok:
		_workshop.notice = "条件变化，请重选"
		_play_sfx("deny")
		return
	var ending := {}
	for event in result.events:
		if event.type == &"planet_restored":
			ending = event
	var saved := _save_game() if ending.is_empty() else _commit_ending(ending)
	if not saved:
		var reverted := SaveManager.rollback_unwritten(sim, before)
		_workshop.notice = "保存失败，未扣件" if reverted else "保存失败，请重载"
		_play_sfx("deny")
	else:
		for event in result.events:
			if event.type != &"planet_restored":
				_on_sim_event(event)
	_hud.refresh(sim.query())
	_refresh_workshop()


func _set_guide(command: Dictionary) -> void:
	var before := sim.snapshot()
	var result := sim.submit(command)
	if not result.ok:
		_workshop.notice = "引导设置已变化，请重新选择"
	elif not _save_game():
		var restored := SaveManager.rollback_unwritten(sim, before)
		_workshop.notice = "保存失败，保留原设置" if restored else "保存失败，请重载"
	elif _workshop.guide.active:
		_workshop.guide.changed(command.payload.enabled)
		if not command.payload.enabled:
			_hud.dismiss_guide()
	_refresh_workshop()


## 追踪仅为本次会话的图标，不接收委托、不写世界，也不代替玩家行走。
func _open_kelp() -> void:
	var bed := sim.query({"kind": "kelp"})
	if not bed.get("supported", false):
		_hud.kelp = {}
		return
	_open_workshop(2)
	_workshop.ecology.open(_workshop.data)
	_workshop.ecology._zone(true)
	_workshop.ecology._service("kelp")
	_refresh_workshop()


func _track_kelp(track: bool) -> void:
	_hud.kelp = {}
	_hud.queue_redraw()
	if not track:
		return
	var bed := sim.query({"kind": "kelp"})
	if not bed.get("available", false):
		_workshop.notice = "藻床已变化，请重新查看"
		return
	# 只显示目标。已有返航路线优先，避免同时给出相反方向。
	if _to_dock:
		_workshop.notice = "先在小地图取消返航"
		return
	_hud.survey = {}
	_hud.kelp = bed
	_workshop.hide()


func _update_kelp() -> void:
	if _hud.kelp.is_empty():
		return
	var bed := sim.query({"kind": "kelp"})
	# 生长或投苗会改变最后一株的位置；不用旧锚点判断是否到达。
	_hud.kelp = bed if bed.get("available", false) else {}


func _track_survey(track: bool) -> void:
	_hud.survey = {}
	if not track:
		_workshop.ecology._service("")
		return
	var order := sim.query({"kind": "recovery_order"})
	if not order.get("available", false) or order.ready:
		_workshop.notice = "勘测条件变化，请重新查看"
		return
	_hud.kelp = {}
	_hud.survey = order
	_workshop.hide()
	_update_survey(true)


func _update_survey(force := false) -> void:
	if _hud.survey.is_empty():
		return
	var current := _status
	var previous: Dictionary = _hud.survey
	if previous.level_id != current.level_id or previous.world_seed != current.world_seed:
		_hud.survey = {}
		return
	var distance: float = current.position.distance_to(previous.target)
	# 远离目标时不做逐帧全星校验；临近时由核心确认距离、地面和实物缺额。
	if force or distance <= previous.range + 0.5 or previous.ready or current.tick >= _survey_check:
		var order := sim.query({"kind": "recovery_order"})
		_survey_check = current.tick + 6
		if not order.get("available", false) or order.stage != previous.stage:
			_hud.survey = {}
			return
		_hud.survey = order
	_hud.queue_redraw()


func _open_survey() -> void:
	_open_workshop(2)
	_workshop.ecology.open(_workshop.data)
	_workshop.ecology._service("survey")
	_refresh_workshop()


## 委托、设备、售卖与下炉选料均确认落盘后再展示回执，失败退回原账。
func _bank_transaction(command: Dictionary) -> void:
	var before := sim.snapshot()
	var result := sim.submit(command)
	if not result.ok:
		if command.type == "set_biomass_fuel":
			_workshop.notice = "机组已变化，请重新选择燃料"
		elif command.type == "skimmer":
			_workshop.notice = _workshop.skimmer.rejection(result.code, command.payload.get("action") == "upgrade")
		elif command.type == "field_station":
			_workshop.notice = _workshop.field_station.rejection(result.code)
		elif command.type == "auxiliary":
			_workshop.notice = _workshop.auxiliary.rejection(result.code)
		elif command.type == "sorting":
			_workshop.notice = "分拣状态已变化，请重新确认"
		elif command.type == "survey_recovery":
			_workshop.notice = _workshop.ecology.survey_rejection(result.code)
		elif command.type in ["install_kelp_farm", "set_kelp_farm"] or command.payload.get("id") == "kelp_harvester":
			_workshop.notice = "采藻条件已变化，请重新核对"
		elif command.type == "harvest_kelp":
			_workshop.notice = _workshop.ecology.kelp.rejection(result.code)
		elif command.type == "merchant_sale":
			_workshop.notice = "海藻报价已变化，请重新核对"
		elif command.type == "trade":
			_workshop.notice = "纤维报价已变化，请重新查看"
		elif command.type in REFINERY_COMMANDS:
			_workshop.notice = _workshop.refinery.rejection(result.code)
		else:
			_workshop.notice = _workshop.harvester.rejection(result.code)
		_play_sfx("deny")
	elif not _save_game(false):
		var restored := SaveManager.rollback_unwritten(sim, before)
		_workshop.notice = "保存失败，未结算" if restored else "保存失败，请重载"
		_play_sfx("deny")
	else:
		for event in result.events:
			if event.type == &"auxiliary_route":
				var notes := {"connect": "辅助台专线已接通", "pause": "已停发，在途继续送达",
					"resume": "辅助台专线已恢复", "remove": "已拆除辅助台专线"}
				_workshop.notice = notes[event.payload.action]
				_play_sfx("unload")
			elif event.type in [&"survey_started", &"survey_completed"]:
				_hud.survey = {}
				if event.type == &"survey_started":
					_workshop.notice = "首点已记录，请前往次点"
				else:
					_workshop.ecology.receipt = event.payload.grant.duplicate(true)
					_workshop.notice = "已结单，苗种已入库"
				_play_sfx("unload")
			else:
				_on_sim_event(event)
	_hud.refresh(sim.query())
	_refresh_workshop()


const REFINERY_COMMANDS := ["build_refinery", "set_refinery", "collect_refinery",
	"connect_refinery", "disconnect_refinery"]


func _on_industry_command(command: Dictionary) -> void:
	if command.type in REFINERY_COMMANDS or command.type == "set_biomass_fuel" \
			or command.type in ["skimmer", "field_station", "auxiliary", "sorting", "survey_recovery", "install_harvester", "set_harvester", "harvest_kelp", "install_kelp_farm", "set_kelp_farm"] \
			or (command.type == "merchant_sale" and command.payload.get("id") == "kelp_biomass") \
			or (command.type == "trade" and command.payload.get("id") == "plant_fiber") \
			or (command.type == "merchant_buy" and command.payload.get("id") in ["riparian_harvester", "kelp_harvester"]):
		_bank_transaction(command)
		return
	if command.type == "set_guide":
		_set_guide(command)
		return
	if command.type == "install_filter":
		_install_filter(command)
		return
	var result := sim.submit(command)
	if not result.ok:
		if command.type in ["buy_specimen", "introduce_species", "harvest_fiber", "refine_fiber"]:
			_workshop.notice = _workshop.ecology.rejection(result.code)
		elif command.type == "upgrade_workbench":
			_workshop.notice = "升级条件已变化，请重新核对"
		elif command.type in ["power_install", "set_power"]:
			_workshop.notice = _workshop.power.rejection(result.code)
		elif command.type in ["merchant_sale", "merchant_buy", "merchant_order"]:
			_workshop.notice = _workshop.merchant.rejection(result.code, command.type)
		elif command.type == "set_auto_sale":
			match result.code:
				&"unchanged": _workshop.notice = "规则与之前相同"
				&"quote_changed": _workshop.notice = "规则已变化，请重新核对"
				_: _workshop.notice = "请检查货号、保留量和底价"
		else:
			_workshop.notice = _code_to_text(result.code)
		_play_sfx("deny")
		return
	var had_record := not _restored_archive.is_empty()
	_dispatch_events(result.events)
	_hud.refresh(sim.query())
	if (had_record or _restored_archive.is_empty()) and not _save_game():
		_workshop.notice = "保存失败，请检查空间或存档版本"
	_refresh_workshop()


func _build_joystick() -> void:
	var layer := CanvasLayer.new()
	layer.name = "JoystickLayer"
	layer.layer = 9
	add_child(layer)

	_joystick = TouchJoystick.new()
	_joystick.name = "Joystick"
	_joystick.direction_changed.connect(_on_joystick_changed)
	layer.add_child(_joystick)
	# 尺寸必须在进入场景树之后设置，否则会被控件默认值覆盖
	_joystick.position = Vector2.ZERO
	_joystick.size = _viewport_size()
	_joystick.queue_redraw()


func _viewport_size() -> Vector2:
	# 画布模式 + expand：UI 铺满窗口实际尺寸，宽屏手机能看到更多世界而不是留黑边
	var visible := get_viewport().get_visible_rect().size
	if visible.x <= 1.0 || visible.y <= 1.0:
		return Vector2(320.0, 192.0)
	return visible


## 窗口尺寸变化（旋转、分屏）时同步 UI 尺寸
func _on_viewport_resized() -> void:
	var bounds := Rect2(Vector2.ZERO, _viewport_size())
	if OS.has_feature("android"):
		var screen := Rect2(DisplayServer.get_display_safe_area())
		var safe := get_viewport().get_screen_transform().affine_inverse() * screen
		if bounds.intersects(safe):
			bounds = bounds.intersection(safe)
	_layout_controls(bounds)


func _layout_controls(bounds: Rect2) -> void:
	# 仅移动 UI，世界坐标与相机不受刘海、导航栏影响。
	if _joystick != null:
		_joystick.release_all()
	var factor := minf(1.0, minf(bounds.size.x / 320.0, bounds.size.y / 192.0))
	for control: Control in [_hud, _joystick, _slots]:
		if control == null:
			continue
		control.position = bounds.position
		control.size = bounds.size / factor
		control.scale = Vector2.ONE * factor
		control.queue_redraw()


func _ui_point(point: Vector2) -> Vector2:
	var control: Control = _slots if _slots.visible else _hud
	return control.get_transform().affine_inverse() * point


func _build_audio() -> void:
	for sfx_name in ["pickup", "unload", "deny", "upgrade"]:
		var path := "res://assets/audio/%s.wav" % sfx_name
		if not ResourceLoader.exists(path):
			push_warning("音效缺失: " + path)
			continue
		var player := AudioStreamPlayer.new()
		player.name = "Sfx_" + sfx_name
		var stream_res: Resource = load(path)
		if stream_res is AudioStream:
			player.stream = stream_res as AudioStream
		player.max_polyphony = 3 if sfx_name == "pickup" else 1
		player.volume_db = -6.0
		player.bus = &"Master"
		add_child(player)
		_sfx[sfx_name] = player


func _play_sfx(sfx_name: String) -> void:
	if not _audio_enabled or DisplayServer.get_name() == "headless":
		return
	var player: AudioStreamPlayer = null
	if _sfx.has(sfx_name):
		player = _sfx[sfx_name]
	if player != null and player.stream != null:
		player.play()


## 震动只在移动端有意义，桌面调用无害但没必要
func _vibrate(duration_ms: int) -> void:
	if not _vibration_enabled:
		return
	if OS.has_feature("android") || OS.has_feature("ios"):
		Input.vibrate_handheld(duration_ms)


# ---------------------------------------------------------------- 主循环

func _process(delta: float) -> void:
	if not _has_focus or _app_paused:
		return
	if _live_sleep_pending:
		_resume_live_frame()
		return
	if _slots.visible:
		_slots.pump_offline()
		return
	if _hud == null:
		return
	if _skip_resume_frame:
		_skip_resume_frame = false
		return
	if _save_timer > 0.0:
		_save_timer -= delta
		if _save_timer <= 0.0:
			_save_timer = -1.0
			_save_game()

	if _show_map_on_ready:
		_show_map_on_ready = false
		_open_region_select()
	if _hud.is_region_open() or _placing:
		_telemetry.reset_frames()
		return
	if _workshop.visible:
		_telemetry.reset_frames()
		if _workshop.guide.active:
			_workshop.guide.elapsed += delta
	elif _sample_frames:
		_telemetry.sample_frame(Time.get_ticks_usec())
	_accumulator += delta
	var step := 1.0 / float(STEPS_PER_SECOND)
	var steps := 0
	while _accumulator >= step && steps < 5:
		_accumulator -= step
		steps += 1
	if steps > 0:
		var target: int = int(_status.tick) + steps
		var started := Time.get_ticks_usec()
		var events: Array = sim.advance_to(target)
		if _sample_frames:
			_telemetry.record_duration("simulation", Time.get_ticks_usec() - started)
		for e in events:
			_on_sim_event(e)

	if steps > 0:
		_update_kelp()
	if _workshop.visible and steps > 0:
		_refresh_workshop()
	var view := sim.query({"kind": &"collection"})
	_hud.refresh(view)
	_update_camera(false)
	if not _workshop.visible:
		_update_survey()

	if _feedback_timer > 0.0:
		_feedback_timer -= delta
		if _feedback_timer <= 0.0:
			_feedback_timer = 0.0
			if _hud != null:
				_hud.set_feedback("")

	if _autotest:
		_run_autotest(delta)


## 合并同一批驻留基地事件，后续事件不能把较早的落盘期限无限推迟。
func _schedule_save(seconds: float) -> void:
	if _save_timer < 0 or _save_timer > seconds:
		_save_timer = seconds


func _save_game(show_hud_error := true) -> bool:
	if _hud == null or _slots.visible:
		return false
	# 仅同一会话保留失败事件；后续手动或自动存档重试，切档即丢弃。
	if not _pending_ending.is_empty() and _commit_ending(_pending_ending):
		return true
	var started := Time.get_ticks_usec()
	var saved := SaveManager.save(sim)
	if _sample_frames:
		_telemetry.record_duration("save", Time.get_ticks_usec() - started)
	if not saved:
		if show_hud_error:
			_show_feedback("保存失败，请检查空间或存档版本")
		return false
	_save_timer = -1.0
	return true


func _toggle_option(index: int) -> void:
	if index == 0:
		_audio_enabled = not _audio_enabled
	else:
		_vibration_enabled = not _vibration_enabled
	_hud.feedback_options = [_audio_enabled, _vibration_enabled]
	_hud.queue_redraw()
	var prefs := ConfigFile.new()
	prefs.set_value("feedback", "audio", _audio_enabled)
	prefs.set_value("feedback", "vibration", _vibration_enabled)
	if prefs.save(SaveManager.path("settings.cfg")) != OK:
		_show_feedback("设置未保存")


func _show_feedback(text: String) -> void:
	_feedback_timer = FEEDBACK_LIFE
	if _hud != null:
		_hud.set_feedback(text)


## 自动驾驶：走完整循环——扫垃圾 → 回场卸货 → 材料够了造清扫机 → 继续扫
func _run_autotest(delta: float) -> void:
	_autotest_time += delta
	if _joystick == null:
		return

	var view: Dictionary = sim.query({"kind": &"collection"})
	if int(view.get("processing", {}).get("used", 0)) > 0:
		_on_industry_command({"type": "collect_output", "payload": {"facility_id": view.processing.id}})
	var pos: Vector2 = _status.position
	var cargo: Dictionary = view["cargo"]
	var used := int(cargo["used_capacity"])
	var capacity: int = maxi(1, int(cargo["capacity"]))
	var facility_pos := Vector2.ZERO
	var near_facility := false
	for row in view.get("facilities", []):
		var f: Dictionary = row
		facility_pos = f.get("position", Vector2.ZERO)
		near_facility = bool(f.get("within_unload_range", false))
		break

	var goal := Vector2.ZERO
	var has_goal := false

	if sim.is_gate_active() and used == 0:
		# 卸空后再去闸口
		goal = sim.gate_position()
		has_goal = true
	elif (sim.is_gate_active() or used >= int(capacity * 0.75)) and not near_facility:
		# 快满了，先回场
		goal = facility_pos
		has_goal = true
	elif near_facility:
		if used > 0:
			_on_unload_requested()
		elif view.can_afford_device:
			_on_craft_requested()
	# 否则去最近的垃圾
	if not has_goal && used < capacity:
		var best := Vector2.ZERO
		var best_d := 1e9
		for row in view.get("waste", []):
			var w: Dictionary = row
			var wp: Vector2 = w.get("position", Vector2.ZERO)
			var d := pos.distance_to(wp)
			if d < best_d:
				best_d = d
				best = wp
		if best_d < 900.0:
			goal = best
			has_goal = true

	var center := _joystick.idle_center()
	_joystick.press(center, 0)
	if has_goal:
		_joystick.drag(center + (goal - pos).normalized() * 12.0, 0)
	else:
		_joystick.drag(center, 0)

	# 吸附拉扯只持续 0.16 秒，抓到一帧就说明动画确实在播
	if _world_view != null && _world_view.has_active_pull() && not _shot_at_pull:
		_shot_at_pull = true
		_save_frame(SaveManager.path("shot_pull.png"))

	# 按时间点连拍，方便一次看到清理前后的地面差别
	if _autotest_time > 3.0 && not _shot_at_3:
		_shot_at_3 = true
		_save_frame(SaveManager.path("shot_t03.png"))
	if _autotest_time > 15.0 && not _shot_at_15:
		_shot_at_15 = true
		_save_frame(SaveManager.path("shot_t15.png"))
	if _autotest_time > 35.0 && not _shot_at_35:
		_shot_at_35 = true
		_save_frame(SaveManager.path("shot_t35.png"))

	var collected := _autotest_initial - int(_status.waste_remaining)
	if _status.level_id >= 2 && not _autotest_level2_seen:
		_autotest_level2_seen = true
		_save_frame(SaveManager.path("shot_level2.png"))
		print("[AUTOTEST] 已进入第 %d 块地，垃圾 %d 件" %
			[_status.level_id, _status.waste_remaining])
	if _autotest_level2_seen || _autotest_time > 260.0:
		_finish_autotest(collected)


func _on_upgrade_requested(kind: String) -> void:
	var result: Dictionary = sim.submit({
		"type": &"upgrade",
		"payload": {"kind": kind},
	})
	if bool(result.get("ok", false)):
		_dispatch_events(result.get("events", []))
	else:
		_play_sfx("deny")
		_vibrate(40)
		_show_feedback(_code_to_text(str(result.get("code", ""))))
	_schedule_save(0.05)


## 清完一块地后打开区域选择，不自动跳关
func _open_region_select() -> void:
	if _hud == null or _workshop.planet.first:
		return
	if _hud.is_region_open():
		return
	var levels := ConfigLoader.load_level_list()
	if levels.is_empty():
		return
	_joystick.release_all()
	sim.reset_move_input()
	var unlocked: int = levels.size() - 1 if _unlock_all else sim.unlocked_level - 1
	_workshop.hide()
	_hud.open_region_select(levels, _level_index, unlocked)
	_play_sfx("unload")
	_vibrate(40)


func _on_region_chosen(index: int) -> void:
	if _hud != null:
		_hud.close_region_select()
	if _hud.can_return_to_dock() and index == _level_index:
		_hud.kelp = {}
		_to_dock = not _to_dock
		_destination = index + 1 if _to_dock else 0
		_show_feedback("沿金线返回西岸水域站" if _to_dock else "导航已取消")
		_update_route(true)
		return
	if _status.used > 0:
		var water: Dictionary = sim.query().water
		if water.wet_count > 0:
			_show_feedback("专属件只能送水域站 · 选 01 返航")
			return
		if water.form != WorldState.Water.LAND and _destination != index + 1:
			_show_feedback("请先靠岸，再导航送货")
			return
		_to_dock = false
		_destination = index + 1 if _destination != index + 1 else 0
		_show_feedback("沿金色路线行驶" if _destination else "导航已取消")
		_update_route(true)
		return
	_jump_to_level(index)


func _save_frame(path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var tex: ViewportTexture = get_viewport().get_texture()
	if tex == null:
		return
	var img: Image = tex.get_image()
	if img != null:
		img.save_png(path)


func _finish_autotest(collected: int) -> void:
	_autotest = false
	var used := int(_status.used)
	var restoration := float(_status.restoration)
	print("[AUTOTEST] 结束：清理 %d 件，货舱 %d/%d，恢复度 %d%%，清扫机 %d 台，经过 %.1f 秒"
		% [collected, used, _status.capacity, int(restoration * 100.0),
		   _status.device_count, _autotest_time])

	_save_frame(SaveManager.path("autotest.png"))
	print("[AUTOTEST] 截图: ", ProjectSettings.globalize_path(SaveManager.path("autotest.png")))

	var ok: bool = _status.level_id >= 2 || collected >= 10
	print("[AUTOTEST] 结果: ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)


func _update_route(force := false) -> void:
	if _destination == 0 and not force:
		return
	var current := _status
	if _to_dock:
		if current.level_id != 1 or (current.position.x >= 1 and current.position.distance_to(WorldState.Water.SHORE) <= 1.8):
			_to_dock = false
			_destination = 0
			_show_feedback("已抵达西岸水域站" if current.level_id == 1 else "导航已取消")
	elif current.used == 0 or _hud.can_return_to_dock():
		# 普通配送途中吸到水货后，不再指向无法交付的陆地处理场。
		_destination = 0
	var cell := Vector2i(current.position.floor())
	if current.used != _last_load:
		force = true
		_last_load = current.used
	if not force and cell == _last_cell and _destination != 0:
		return
	_last_cell = cell
	var path := _world_view.navigation
	if not force and _destination and not path.is_empty() and Vector2i(path.front().floor()) == cell:
		path.pop_front()
		return
	var data := {}
	if _to_dock:
		data = sim.query({"kind": &"water_route"})
		if data.is_empty():
			_to_dock = false
			_destination = 0
			_show_feedback("无法返航 · 请检查装备与航道")
	elif _destination:
		data = sim.query({"kind": &"directions", "id": _destination})
	if data.get("blocked", false):
		_show_feedback("沿途限载 · 请先卸货")
		_destination = 0
	_world_view.navigation = data.get("path", [])
	_hud.water_path = _world_view.navigation if _to_dock else []
	_hud.destination = data.get("goal", 0)
	_hud.hops = data.get("hops", [])


func _clear_neighbor() -> void:
	if _neighbor != null:
		_neighbor.hide()
		_neighbor.queue_free()
		_neighbor = null
	_neighbor_id = 0
	_neighbor_config = {}


## 沿整条边界预览相邻地貌。四角的山丘限制视野，避免露出未加载的斜对角。
func _stream_neighbor(pos: Vector2) -> void:
	var id := 0
	var normal := Vector2.ZERO
	var half := get_viewport_rect().size * 0.5
	var nearest := INF
	if pos.x >= 0:
		for side in _hud.roads:
			if side.target > _hud.open_until:
				continue
			var dir := Vector2(side.dir)
			var distance: float = (side.edge - pos).dot(dir)
			var reach := absf(half.dot(dir)) / WorldView.TILE + 4.0
			var score := distance - (1.5 if side.target == _neighbor_id else 0.0)
			if distance > reach or score >= nearest:
				continue
			nearest = score
			id = side.target
			normal = dir
	if id != _neighbor_id:
		_clear_neighbor()
		if id:
			var started := Time.get_ticks_usec()
			var preview := sim.query({"kind": &"neighbor", "id": id})
			if _sample_frames:
				_telemetry.record_duration("preview", Time.get_ticks_usec() - started)
			if not preview.is_empty():
				_neighbor = WorldView.new()
				_neighbor.preview_only = true
				_neighbor.z_index = -1
				_neighbor.position = normal * WORLD_PIXELS
				add_child(_neighbor)
				_neighbor_config = preview.config
				started = Time.get_ticks_usec()
				_neighbor.setup(preview.simulation, _neighbor_config)
				if _sample_frames:
					_telemetry.record_duration("preview_view", Time.get_ticks_usec() - started)
				_neighbor_id = id
	if _neighbor != null and not _neighbor.sim.state.devices.is_empty():
		_neighbor.preview_fleet = sim.query({"kind": &"neighbor_fleet", "id": _neighbor_id}).devices
	var extension := normal * half if _neighbor != null else Vector2.ZERO
	var west := -WorldState.Water.WIDTH * 16 if sim.state.water.active and normal.y == 0 else 0
	_camera.limit_left = mini(west, floori(extension.x))
	_camera.limit_top = mini(0, floori(extension.y))
	_camera.limit_right = int(WORLD_PIXELS.x) + maxi(0, ceili(extension.x))
	_camera.limit_bottom = int(WORLD_PIXELS.y) + maxi(0, ceili(extension.y))


func _update_camera(snap: bool) -> void:
	var position_tiles: Vector2 = _status.position
	_stream_neighbor(position_tiles)
	_update_route(snap)
	var target: Vector2 = position_tiles * 16.0
	if snap:
		_camera.position = target
		_camera.reset_smoothing()
	else:
		# 缓动跟随：相机按指数衰减追机器人，而不是每帧硬贴上去。
		# 游戏逻辑每秒只走 30 步，硬跟随会把每一步的顿挫原样放大到画面上。
		var weight: float = 1.0 - exp(-CAMERA_EASE * get_process_delta_time())
		_camera.position = _camera.position.lerp(target, weight)


# ---------------------------------------------------------------- 输入

## 统一入口：先判定卸载按钮，再交给摇杆，避免同一根手指被两处争用
func _press(point: Vector2, index: int) -> void:
	if _slots.handoff_locked():
		return
	var local := _ui_point(point)
	if _slots.visible:
		# 重新开始 / 恢复切到确认页时，第二指不能按下还没画出的确认键。
		if _slot_confirm_pending:
			return
		var previous := _slots._action
		_slots.tap(local)
		if _slots.visible and _slots._action != previous and _slots._action in ["replace", "restore"]:
			_slot_confirm_pending = true
			_slots.draw.connect(func(): _slot_confirm_pending = false, CONNECT_ONE_SHOT)
		return
	if not Rect2(Vector2.ZERO, _hud.size).has_point(local):
		return
	if _workshop.visible:
		_workshop.tap(local)
	elif _placing:
		_place_at(point)
	elif not _hud.try_tap(local):
		var world := get_canvas_transform().affine_inverse() * point
		if sim.state.water.active and Rect2(WorldState.Water.SHORE * 16 - Vector2(22, 31), Vector2(44, 45)).has_point(world):
			_open_workshop(9)
			return
		var scene := sim.query()
		var boat: Dictionary = scene.get("skimmer", {})
		if scene.water.home and not boat.is_empty() and WorldView.skimmer_rect(boat.position).has_point(world):
			_open_workshop(9)
			_workshop.skimmer.open()
			_refresh_workshop()
			return
		var field: Dictionary = scene.get("field_station", {})
		if not field.is_empty() and WorldView.field_station_rect(field.position).has_point(world):
			_open_field_station()
			return
		var aux: Dictionary = scene.get("auxiliary", {})
		if not aux.is_empty() and WorldView.auxiliary_rect(aux.position).grow_side(SIDE_TOP, 15).has_point(world):
			_open_auxiliary()
			return
		if not scene.get("refinery", {}).is_empty() and WorldView.refinery_rect(scene.refinery.position).has_point(world):
			_open_refinery()
			return
		for f in scene.facilities:
			var base: Vector2 = f.position * WorldView.TILE
			if WorldView.bench_rect(base).has_point(world) or (not sim.is_gate_active() and WorldView.bench_tag(base).has_point(world)):
				_open_workshop(1)
				return
			if WorldView.plant_rect(base).grow_side(SIDE_BOTTOM, 8.0).has_point(world):
				_open_workshop(0)
				return
		if _joystick.accepts_press(local):
			_joystick.press(local, index)


func _input(event: InputEvent) -> void:
	if not _has_focus or _app_paused or _live_sleep_pending:
		return
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if _slots.visible:
		if event.is_action_pressed("ui_cancel"):
			if not _slots.back():
				get_tree().quit()
		elif event is InputEventScreenTouch and event.pressed and not event.canceled:
			_press(event.position, event.index)
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_press(event.position, -1)
		return
	if _workshop.visible and _workshop._rename.visible and event is InputEventKey:
		if event.is_action_pressed("ui_cancel"):
			_workshop._rename.hide()
			_workshop.queue_redraw()
		return
	if event.is_action_pressed("ui_cancel"):
		_exit_overlay()
		return
	if event is InputEventScreenTouch:
		if event.pressed and not event.canceled:
			_press(event.position, event.index)
		else:
			_joystick.release(event.index)
	elif event is InputEventScreenDrag:
		_joystick.drag(_ui_point(event.position), event.index)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press(event.position, -1)
		else:
			_joystick.release(-1)
	elif event is InputEventMouseMotion:
		_joystick.drag(_ui_point(event.position), -1)
	elif _placing or _workshop.visible:
		return
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed && not key.echo:
			# 桌面调试用：S 切声音，V 切震动
			if key.keycode == KEY_S:
				_toggle_option(0)
			elif key.keycode == KEY_V:
				_toggle_option(1)
			elif key.keycode == KEY_TAB:
				if _hud != null:
					_hud.toggle_stats(_telemetry)
			elif key.keycode == KEY_M:
				if _hud != null:
					if _hud.is_region_open():
						_hud.close_region_select()
					else:
						_open_region_select()
			elif _unlock_all and key.keycode >= KEY_1 && key.keycode <= KEY_9:
				# 区域传送：直接跳到指定区域（后续会做成地图界面）
				_jump_to_level(int(key.keycode - KEY_1))


## 跳到指定区域，材料、升级、清扫机都跟着走
func _jump_to_level(index: int) -> void:
	var levels := ConfigLoader.load_level_list()
	if levels.is_empty():
		return
	var target: int = clampi(index, 0, levels.size() - 1)
	if target == _level_index:
		_show_feedback("已经在这一块了")
		return
	if not _unlock_all and target >= sim.unlocked_level:
		_show_feedback("区域尚未解锁")
		return
	var cfg := ConfigLoader.load_level_config(target, _status.world_seed)
	var result := sim.load_level(cfg, _unlock_all)
	if not result.ok:
		_show_feedback(_code_to_text(result.code))
		return
	_level_index = target
	world_config = cfg
	_world_view.setup(sim, world_config)
	_hud.refresh(sim.query())
	_autotest_initial = _status.waste_remaining
	_update_camera(true)
	_save_game()
	_push_minimap_terrain()
	_announce_region("menu")
	_play_sfx("unload")
	_vibrate(30)


## 把地形降采样成 32×32 的色块网格交给 HUD。
## 每格对应 2×2 格地形，并且按各地形的占比混色——
## 只取"出现最多的那一种"会让半草半沙的块整片显示成绿色，和实际看到的差很远。
func _push_minimap_terrain() -> void:
	if _hud == null:
		return
	if _mini_cache.has(_level_index):
		_hud.set_terrain_minimap(_mini_cache[_level_index])
		return
	var rows: Array = sim.state.water.rows
	if rows.is_empty():
		_hud.set_terrain_minimap([])
		return
	var src_h: int = rows.size()
	var src_w: int = str(rows[0]).length()
	var target := 32
	var grid: Array = []
	for gy in range(target):
		var line: Array = []
		for gx in range(target):
			var x0: int = int(float(gx) * float(src_w) / float(target))
			var x1: int = mini_i(int(float(gx + 1) * float(src_w) / float(target)), src_w)
			var y0: int = int(float(gy) * float(src_h) / float(target))
			var y1: int = mini_i(int(float(gy + 1) * float(src_h) / float(target)), src_h)
			var counts: Dictionary = {}
			var total := 0
			for y in range(y0, y1):
				var src := str(rows[y])
				for x in range(x0, x1):
					if x < src.length():
						var ch := src[x]
						counts[ch] = int(counts.get(ch, 0)) + 1
						total += 1
			line.append(_mini_blend(counts, total))
		grid.append(line)
	_mini_cache[_level_index] = grid
	_hud.set_terrain_minimap(grid)


func mini_i(v: int, limit: int) -> int:
	return clampi(v, 0, limit)


## 小地图地形色表：(颜色, 权重)。权重用来让水域和沥青在小格子里也看得出来
const MINI_PALETTE := {
	"w": [Color(0.16, 0.36, 0.50), 1.45],
	"~": [Color(0.38, 0.35, 0.29), 1.0],
	"#": [Color(0.30, 0.30, 0.31), 1.35],
	"g": [Color(0.29, 0.44, 0.29), 1.0],
	",": [Color(0.46, 0.41, 0.30), 1.0],
	"u": [Color(0.52, 0.47, 0.35), 1.0],
	".": [Color(0.56, 0.49, 0.34), 1.0],
}


## 按占比加权混色：半沙半草就是沙绿各一半，和实地观感一致
func _mini_blend(counts: Dictionary, total: int) -> Color:
	if total <= 0 or counts.is_empty():
		return Color(0.45, 0.40, 0.30)
	var acc := Color(0, 0, 0, 1)
	var weight_sum := 0.0
	for ch in counts.keys():
		var entry = MINI_PALETTE.get(str(ch), null)
		if entry == null:
			continue
		var col: Color = entry[0]
		var w: float = float(counts[ch]) * float(entry[1])
		acc.r += col.r * w
		acc.g += col.g * w
		acc.b += col.b * w
		weight_sum += w
	if weight_sum <= 0.0:
		return Color(0.45, 0.40, 0.30)
	return Color(acc.r / weight_sum, acc.g / weight_sum, acc.b / weight_sum)


## 进入区块时的地名提示：标题 + 地形天气 + 剩余垃圾
## via 记录"怎么进来的"：start 启动 / menu 选关 / gate 走到闸口 / boundary 边界穿越（大世界版本）
func _announce_region(via: String = "menu") -> void:
	if _hud == null:
		return
	_hud.survey = {}
	_hud.kelp = {}
	var name_cn := str(world_config.get("level_name", ""))
	var biome := ""
	var weather := str(world_config.get("weather", "clear"))
	var list := ConfigLoader.load_level_list()
	if _level_index >= 0 and _level_index < list.size():
		biome = str(list[_level_index].get("biome", ""))
	var biome_cn: String = str(BIOME_NAMES.get(biome, ""))
	var weather_cn: String = str(WEATHER_NAMES.get(weather, ""))
	var parts: Array = []
	if not biome_cn.is_empty():
		parts.append(biome_cn)
	if not weather_cn.is_empty():
		parts.append(weather_cn + "天")
	if _status.waste_remaining == 0:
		parts.append("陆地原废已清")
	else:
		parts.append("残 %d 件" % _status.waste_remaining)
		var restored := float(_status.restoration)
		if restored > 0.01:
			parts.append("已清理 %d%%" % floori(restored * 100.0))
	if _telemetry != null:
		var gx := 0
		var gy := 0
		if _level_index >= 0 and _level_index < list.size():
			gx = int(list[_level_index].get("grid_x", 0))
			gy = int(list[_level_index].get("grid_y", 0))
		_telemetry.region_enter(_level_index + 1, name_cn, Vector2i(gx, gy), via, _last_region)
		_last_region = _level_index + 1
		_region_enter_ms = Time.get_ticks_msec()
		_region_collects = 0
	if via == "road":
		_show_feedback("驶入 " + name_cn)
		return
	# 只有新手真正进入现场时短暂替换提示栏；不弹窗、不抢输入、结算时不播。
	var tint: Color = WEATHER_TINTS.get(weather, Color(0.94, 0.97, 1.0))
	if via == "start" and _level_index == 0 and not _slots.visible and _restored_archive.is_empty():
		var guide := sim.query({"kind": "guide"})
		if guide.get("guide_enabled", false) and not guide.earned.has("cargo_unloaded"):
			var hint := "回场卸货" if _status.used > 0 else "左下摇杆"
			_hud.show_region_banner(name_cn, hint + " · 地图→星球→手册", tint, true)
			return
	_hud.show_region_banner(name_cn, "  ·  ".join(parts), tint)


const BIOME_NAMES := {
	"river": "河谷", "coast": "海岸", "tidal": "潮间带", "wetland": "湿地",
	"reedmarsh": "沼泽苇塘", "forest": "林地", "hills": "丘陵", "desert": "沙地",
	"drybed": "干涸河床", "saltflat": "盐碱地", "industrial": "工业遗址",
	"factory": "厂区", "dock": "港坞",
	"snowforest": "雪原林地", "snowridge": "雪山隘口",
	"urban": "都市废墟", "greenhouse": "温室穹顶",
}
const WEATHER_NAMES := {
	"clear": "晴", "overcast": "阴", "rain": "雨", "sandstorm": "沙尘", "snow": "雪",
}
## 地名提示的主色调随天气走，让玩家一眼感到气温与天气
const WEATHER_TINTS := {
	"clear": Color(0.96, 0.99, 0.92),
	"overcast": Color(0.86, 0.90, 0.96),
	"rain": Color(0.78, 0.88, 1.00),
	"sandstorm": Color(1.00, 0.86, 0.60),
	"snow": Color(0.90, 0.96, 1.00),
}


func _on_joystick_changed(direction: Vector2) -> void:
	sim.submit({"type": &"set_move_input", "payload": {"direction": direction}})


func _on_unload_requested() -> void:
	var view := sim.query({"kind": &"collection"})
	var target_id := ""
	for row in view.get("facilities", []):
		var f: Dictionary = row
		if bool(f.get("within_unload_range", false)):
			target_id = str(f.get("id", ""))
			break
	if view.water.near:
		target_id = WorldState.Water.WET
	# 旧场照常卸货。在独立站口展示交接报价，由玩家明确选择交领。
	if target_id.is_empty() and view.get("auxiliary", {}).get("within_range", false):
		_open_auxiliary()
		return
	if target_id.is_empty() and view.get("field_station", {}).get("within_range", false):
		_open_field_station()
		return
	if target_id.is_empty():
		_show_feedback("离处理场太远")
		_play_sfx("deny")
		_vibrate(40)
		return

	var result: Dictionary = sim.submit({
		"type": &"unload_cargo",
		"payload": {"facility_id": target_id},
	})
	if bool(result.get("ok", false)):
		_dispatch_events(result.get("events", []))

	else:
		_show_feedback(_code_to_text(str(result.get("code", ""))))
		_play_sfx("deny")
		_vibrate(40)
	_schedule_save(0.05)


func _code_to_text(code: String) -> String:
	match code:
		"freight_target": return "请选择已到访的其他基地"
		"freight_depot": return "请先在发货区接通物流仓"
		"freight_conflict": return "同一基地不能同时收货和发货"
		"wet_only": return "专属废品请送到首区西侧水域站"
		"module_order": return "请先安装浮航模块，已装模块无需再造"
		"plan_in_use": return "请停机并等待当前批次完成"
		"invalid_name": return "请输入一至十个字"
		"no_sample": return "请先手动制造成品"
		"different_product": return "只能用同种成品更新图纸"
		"library_full": return "图纸或版本数量已满"
		"quote_changed": return "路线已变化，请重新预览"
		"depot_busy": return "请等货包入库后再迁址"
		"empty_output": return "暂时没有产出"
		"insufficient_coins": return "星际币不足"
		"products_full": return "请先出售成品"
		"no_recipe": return "原料不满足配方"
		"cargo_not_empty": return "请先回处理场卸货"
		"invalid_placement": return "此处不能放置"
		"empty_cargo": return "货舱是空的"
		"no_accepted_items": return "废品不匹配，请送往对应处理场"
		"output_full": return "处理场满了"
		"out_of_range": return "离处理场太远"
		"unknown_entity": return "找不到处理场"
		"insufficient_materials": return "材料不够"
		_: return "操作失败"


func _exit_overlay() -> void:
	if _layout_kind == "field_station":
		_open_field_station()
	elif _layout_kind == "auxiliary":
		_open_auxiliary(_layout_value)
	elif _layout_kind in ["sorting", "sorting_view"]:
		_open_sorting(_layout_value)
	else:
		_cancel_overlay()


func _cancel_overlay() -> void:
	if _layout_kind in ["field_station", "auxiliary", "move_depot", "move_facility", "refinery", "refinery_route", "sorting", "sorting_view"]:
		_joystick.show()
	_layout_kind = ""
	_layout_value = null
	_hud.refinery_path = []
	_hud.field_path = false
	_hud.layout_detail = ""
	_hud.layout_warning = false
	_world_view.layout_preview = {}
	_hud.layout_prompt = ""
	_hud.layout_confirm = ""
	_pending_layout = {}
	_workshop.hide()
	_placing = false
	_hud.placing = false
	_hud.close_region_select()
	_hud.queue_redraw()


func _on_craft_requested() -> void:
	if _autotest:
		_craft({})
		return
	_joystick.release_all()
	sim.reset_move_input()
	_placing = true
	_hud.placing = true
	_hud.queue_redraw()


func _place_at(screen_pos: Vector2) -> void:
	if _hud.cancel_rect().has_point(_ui_point(screen_pos)):
		if _layout_kind in ["refinery", "refinery_route"]:
			_open_refinery()
		else:
			_exit_overlay()
		return
	if not _layout_kind.is_empty():
		_layout_tap(screen_pos)
		return
	var tile := get_canvas_transform().affine_inverse() * screen_pos / WorldView.TILE
	var pos := tile.floor() + Vector2(0.5, 0.5)
	if _craft({"position": pos}):
		_cancel_overlay()
	else:
		_hud.queue_redraw()


func _craft(payload: Dictionary) -> bool:
	var result := sim.submit({"type": &"craft_device", "payload": payload})
	if result.ok:
		_dispatch_events(result.events)
		_play_sfx("unload")
		_vibrate(30)
	else:
		_play_sfx("deny")
		_show_feedback(_code_to_text(result.code))
	return result.ok


# ---------------------------------------------------------------- 事件

## 把 submit() 返回的事件也走一遍处理管线。
## 之前这些事件被直接丢弃，导致「已卸货」提示、音效与埋点全都收不到。
func _dispatch_events(events: Array) -> void:
	for e in events:
		if e is Dictionary:
			_on_sim_event(e)


func _on_sim_event(event: Dictionary) -> void:
	var type := str(event.get("type", ""))
	match type:
		"road_crossed":
			var focus := _camera.get_screen_center_position()
			for side in _hud.roads:
				if side.target == event.payload.level_id:
					focus -= Vector2(side.dir) * WORLD_PIXELS
					break
			_level_index = event.payload.level_id - 1
			var started := Time.get_ticks_usec()
			if _neighbor_id == event.payload.level_id and _neighbor_config.get("world_seed") == _status.world_seed:
				world_config = _neighbor_config
			else:
				world_config = ConfigLoader.load_level_config(_level_index, _status.world_seed)
			_world_view.setup(sim, world_config)
			if _sample_frames:
				_telemetry.record_duration("arrival_view", Time.get_ticks_usec() - started)
			_hud.refresh(sim.query())
			_update_camera(true)
			if DisplayServer.get_name() != "headless" and focus.distance_to(_camera.position) < 48.0:
				_camera.position = focus
				_camera.reset_smoothing()
			_camera.force_update_scroll()
			_push_minimap_terrain()
			_announce_region("road")
			_telemetry.log_event(type, event.payload)
			_schedule_save(0.5)
		"planet_restored":
			if not _restored_archive.is_empty() or not _pending_ending.is_empty():
				return
			var progress := sim.query({"kind": "planet"})
			if progress.archive.is_empty() or event.get("tick") != progress.completed_tick \
					or event.get("payload", {}).get("world_seed") != _status.world_seed:
				return
			if not _commit_ending(event):
				_pending_ending = event.duplicate(true)
				_schedule_save(SAVE_DEBOUNCE)
				_show_feedback("首次档案未保存，稍后重试")
		"filter_installed":
			_workshop.notice = "净化滤芯已安装"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"module_installed":
			_play_sfx("upgrade")
			_workshop.notice = "已安装浮航模块 · 从首区水域站向西下水" if event.payload.gear == 1 else "已安装潜水模块 · 沿河向西进入深海"
			_telemetry.log_event(type, event.payload)
		"skimmer_built", "skimmer_working", "skimmer_upgraded":
			if type == "skimmer_upgraded":
				_workshop.notice = "潜航改装完成 · 靠泊待命"
			elif type == "skimmer_built":
				_workshop.notice = "水面机已下水 · 靠泊待命"
			else:
				_workshop.notice = "已开启清扫作业" if event.payload.working else "已召回 · 不再接新目标"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"skimmer_collected", "skimmer_unloaded":
			# 设备作业不播放玩家拾取、卸料音效，也不把湿件画进主机货舱。
			_schedule_save(SAVE_DEBOUNCE)
			_telemetry.log_event(type, event.payload)
		"field_station_built":
			_workshop.notice = "集运站已接通 · 支付 %d 币" % event.payload.price
			_play_sfx("upgrade")
		"field_station_unloaded":
			var count := 0
			for item in event.payload.moved:
				count += int(item.quantity)
			_workshop.notice = "已交 %d 件普通废品" % count
			if sim.state.water.view(sim.state).wet_count > 0:
				_workshop.notice = "已交 %d 件 · 水域货仍在舱内" % count
			_play_sfx("unload")
		"field_station_toggled":
			_workshop.notice = "已恢复发车" if event.payload.enabled else "已停发，在途货继续送达"
			_play_sfx("unload")
		"field_station_removed":
			_workshop.notice = "集运站及专线已拆除，不退费"
			_play_sfx("unload")
		"field_station_delivery":
			_schedule_save(1.0)
		"auxiliary_built":
			_workshop.notice = "辅助台已建好 · 靠近台口交领"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"refinery_built", "refinery_changed", "refinery_collected", "refinery_connected", "refinery_disconnected":
			_workshop.notice = {"refinery_built": "精炼站已建好，默认停机", "refinery_changed": "精炼设置已应用",
				"refinery_collected": "已领取箱内树脂", "refinery_connected": "树脂专线已接通",
				"refinery_disconnected": "已断线，接线费不退"}[type]
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"sorting_connected", "sorting_changed", "sorting_collected", "sorting_disconnected":
			var row: Dictionary = event.payload
			match type:
				"sorting_connected": _workshop.notice = "接通分拣线  -%d 币" % row.price
				"sorting_changed": _workshop.notice = "分拣规则已生效"
				"sorting_collected": _workshop.notice = "已手提 " + _workshop.sorting.stock_text(row.materials)
				"sorting_disconnected": _workshop.notice = "已断分拣线，不退接线费"
			_play_sfx("unload")
			_telemetry.log_event(type, row)
		"sorting_sent", "sorting_arrived", "refinery_finished", "refinery_sent", "refinery_arrived":
			_schedule_save(1.0)
			_telemetry.log_event(type, event.payload)
		"harvester_installed", "harvester_changed":
			_workshop.notice = "已安装，默认关闭" if type == "harvester_installed" else "采收设置已应用"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"kelp_farm_installed", "kelp_farm_changed":
			_workshop.notice = "已安装，默认暂停" if type == "kelp_farm_installed" else "采藻设置已保存"
			_play_sfx("upgrade")
		"kelp_harvested":
			if event.payload.get("automatic", false):
				_schedule_save(1.0)
				return
			_hud.kelp = {}
			_workshop.notice = "已采海藻 %d 份，材料已入库" % event.payload.quantity
			_play_sfx("unload")
			_telemetry.log_event(type, event.payload)
		"specimen_bought", "species_introduced", "fiber_harvested", "fiber_refined":
			var info: Dictionary = event.payload
			if type == "fiber_harvested" and info.get("automatic", false):
				_schedule_save(1.0)
				_telemetry.log_event(type, info)
				return
			match type:
				"specimen_bought":
					_workshop.notice = "购入 %d 份  -%d 星际币" % [info.quantity, info.price]
				"species_introduced":
					_workshop.notice = _workshop.ecology.introduced(_workshop.data, info)
				"fiber_harvested":
					_workshop.notice = "手动采得 %d 份纤维" % info.quantity
				"fiber_refined":
					_workshop.notice = "精制 %d 树脂，可抵塑料" % info.materials.bio_resin
			_play_sfx("unload")
			_telemetry.log_event(type, info)
		"auto_sale_changed":
			_workshop.notice = "自动出售规则已应用"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"workbench_upgraded":
			_workshop.notice = "工作台已升至 II 级 · 新批 %d 步" % event.payload.next_bench_ticks
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"power_changed":
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"automation_changed":
			_play_sfx("upgrade")
			_workshop.notice = "设置已保存"
			_telemetry.log_event(type, event.payload)
		"dispatch_changed":
			_workshop.notice = "已停止新发货" if event.payload.target == 0 else "普通废品发往 %02d 区" % event.payload.target
			_telemetry.log_event(type, event.payload)
		"auto_finished", "freight_arrived", "batch_completed", "dispatch_sent", "dispatch_arrived":
			_schedule_save(1.0)
			_telemetry.log_event(type, event.payload)
		"manufactured", "output_collected", "traded":
			var data: Dictionary = event.payload
			if type == "manufactured":
				_workshop.notice = "制成  %s · %s" % [Workshop.R.GRADES[data.grade], Workshop.R.RECIPES[data.product].name]
			elif type == "traded" and data.get("automatic", false):
				# 同一模拟步可自动成交多笔，不覆盖核价提示，也不连续振动、播放音效。
				_schedule_save(1.0)
				_telemetry.log_event(type, data)
				return
			elif type == "traded" and data.action == "buy" and data.id == "kelp_harvester":
				_workshop.notice = "已购采藻机图纸  -%d 币" % data.price
			elif type == "traded" and data.action == "buy" and data.id == "riparian_harvester":
				_workshop.notice = "已购采收机图纸  -%d 币" % data.price
			elif type == "traded" and data.action == "order":
				_workshop.notice = "已交付  +%d 币 · 含奖励 %d" % [data.price, data.bonus]
			elif type == "traded" and data.has("merchant_id") and data.action == "buy":
				_workshop.notice = "购入 %d 件  -%d 星际币" % [data.quantity, data.price]
			elif type == "traded" and data.id == "kelp_biomass":
				_workshop.notice = "售出海藻 %d 份  +%d 星际币" % [data.quantity, data.price]
			elif type == "traded" and data.has("merchant_id"):
				_workshop.notice = "成交 %d 件  +%d 星际币" % [data.quantity, data.price]
			elif type == "traded":
				_workshop.notice = ("售出  +%d 星际币" if data.action == "sell" else "购入  -%d 星际币") % data.price
			else:
				var count := Simulation.Recycling.total(data.materials)
				_telemetry.count("materials", count)
				_workshop.notice = "已收取 %d 份材料" % count
			_telemetry.log_event(type, data)
			_play_sfx("unload")
			_vibrate(18)
		"waste_collected":
			var payload: Dictionary = event.get("payload", {})
			var world_pos: Vector2 = payload.get("position", Vector2.ZERO)
			if _world_view != null:
				# 本体飞过来 + 一点闪光，而不是凭空消失
				_world_view.pull_waste(str(payload.get("item_id", "")),
					world_pos, _status.position)
				_world_view.flash_pickup(world_pos)
			var now := Time.get_ticks_msec()
			if now - _last_pickup_ms >= 65:
				_last_pickup_ms = now
				_play_sfx("pickup")
				_vibrate(12)
			if _telemetry != null:
				_telemetry.region_collect(_level_index + 1, str(payload.get("item_id", "")),
					_status.used)
				_region_collects += 1
			# 吸附成功后短暂延迟落盘，保证重启不重生已清理的垃圾
			_schedule_save(SAVE_DEBOUNCE)
		"cargo_unloaded":
			if _telemetry != null:
				var up: Dictionary = event.get("payload", {})
				var moved_count := 0
				for row in up.moved:
					moved_count += int(row.quantity)
				_telemetry.region_unload(_level_index + 1, moved_count, up.get("materials", {}))
			if str(event.payload.get("facility_id", "")).begins_with("auxiliary_"):
				_workshop.notice = "普通货已交辅助台"
				if sim.state.water.view(sim.state).wet_count > 0:
					_workshop.notice = "已交辅助台 · 水域货仍在舱内"
			elif event.payload.get("facility_id") == WorldState.Water.WET:
				_show_feedback("已送入水域站 · 水域页收取")
			elif sim.state.water.view(sim.state).wet_count > 0:
				_show_feedback("余下专属废品请送西侧水域站")
			else:
				_show_feedback("已卸货")
			_play_sfx("unload")
			_vibrate(25)
			_schedule_save(SAVE_DEBOUNCE)
		"device_crafted":
			if _telemetry != null:
				var cp: Dictionary = event.get("payload", {})
				_telemetry.craft(str(cp.get("device_id", "")), cp.cost)
			_show_feedback("清扫机已出厂")
			_schedule_save(0.05)
		"device_deposit", "device_collected":
			var level: int = event.payload.get("level_id", _level_index + 1)
			if type == "device_deposit" and level == _level_index + 1:
				_play_sfx("unload")
			elif type == "device_collected" and _neighbor != null and _neighbor_id == level:
				# 只更新独立预览中的垃圾和污染，不重复结算实际区域的采集。
				_neighbor.sim.state.take_one_waste(event.payload.waste_id)
				_neighbor.queue_redraw()
			_schedule_save(SAVE_DEBOUNCE)
		"buff_gained":
			var bp: Dictionary = event.get("payload", {})
			var is_bad := bool(bp.get("is_debuff", false))
			var kind := str(bp.get("kind", ""))
			var bdef: Dictionary = world_config.buff_defs.get(kind, {})
			var bname := str(bdef.get("name", kind))
			var bdesc := str(bdef.get("desc", ""))
			_play_sfx("deny" if is_bad else "pickup")
			_vibrate(35 if is_bad else 15)
			if _world_view != null:
				_world_view.flash_pickup(bp.get("position", Vector2.ZERO))
			if _telemetry != null:
				_telemetry.buff(kind, is_bad)
			_show_feedback(("%s：%s" % [bname, bdesc]) if not bdesc.is_empty() else bname)
		"overloaded":
			if _telemetry != null:
				_telemetry.overload(_status.hp)
			_show_feedback("机体过载，强制返航维修")
			_play_sfx("deny")
			_vibrate(80)
			_schedule_save(0.05)
		"level_cleared":
			if _telemetry != null:
				_telemetry.region_clear(_level_index + 1,
					float(Time.get_ticks_msec() - _region_enter_ms) / 1000.0,
					_region_collects, _status.waste_remaining)
			_hud.show_region_banner(str(world_config.get("level_name", "")) + " 已清空", "从地图查看星球恢复进度", Color(0.62, 0.95, 0.72))
			_play_sfx("unload")
			_vibrate(60)
			_save_game()
		"level_gate_reached":
			_save_game()
			if _autotest:
				_jump_to_level(_level_index + 1)
			else:
				_hud.finished = event.payload.final
				_open_region_select()
		"upgraded":
			var up: Dictionary = event.get("payload", {})
			_play_sfx("upgrade")
			_vibrate(35)
			var kind := str(up.get("kind", ""))
			if _telemetry != null:
				_telemetry.upgrade(kind, int(up.get("level", 0)))
			if _workshop.visible:
				_workshop.notice = "%s 升到 %d 级" % [str(Simulation.UPGRADE_NAMES.get(kind, kind)), int(up.get("level", 0))]
			_show_feedback("%s 升到 %d 级" % [str(Simulation.UPGRADE_NAMES.get(kind, kind)), int(up.get("level", 0))])
			_schedule_save(0.05)


# ---------------------------------------------------------------- 生命周期

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			if _live_sleep_pending or not _has_focus or _app_paused:
				return
			if _slots != null and _slots.visible:
				if not _slots.back():
					get_tree().quit()
			elif _hud != null and (_hud.is_region_open() or _placing or _workshop.visible):
				_exit_overlay()
			elif _save_game():
				get_tree().quit()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			var was_active := _has_focus and not _app_paused
			if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
				_has_focus = false
			else:
				_app_paused = true
			if was_active and _hud != null and _status.ready and not _slots.visible:
				_begin_live_sleep()
			# 失焦本身不是系统后台；两条通知无论谁先到，都只认这一张票。
			if what == NOTIFICATION_APPLICATION_PAUSED and _live_sleep_pending:
				_live_sleep_paused = true
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED:
			if what == NOTIFICATION_APPLICATION_FOCUS_IN:
				_has_focus = true
			else:
				_app_paused = false
			if _has_focus and not _app_paused and is_node_ready():
				_on_viewport_resized()
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_PAUSED:
			if not _live_sleep_pending and _hud != null and _status.ready:
				_suspend_game()


func _freeze_live_input() -> void:
	_accumulator = 0.0
	_skip_resume_frame = true
	_joystick.release_all()
	sim.reset_move_input()


func _flush_suspend_metrics() -> void:
	_telemetry.reset_frames()
	_telemetry.flush()


func _suspend_game() -> void:
	if _hud == null or _slots.visible:
		return
	_freeze_live_input()
	_save_game()
	_flush_suspend_metrics()


func _clear_live_sleep() -> void:
	_live_sleep_pending = false
	_live_sleep_paused = false
	_live_sleep_lease = 0
	_live_sleep_code = &"ok"


func _begin_live_sleep() -> void:
	if _live_sleep_pending:
		return
	_live_sleep_pending = true
	_freeze_live_input()
	# 首达确认单独写盘、保留完整回执，不能又启一个候选吞掉当前首达页。
	if not _pending_ending.is_empty() or _workshop.planet.first:
		_save_game()
	else:
		var paused := SaveManager.suspend(sim)
		if paused.ok:
			_live_sleep_lease = paused.lease
			_save_timer = -1.0
		elif paused.get("code") == &"unbound":
			# 开发快捷入口不拥有正式会话；保留原来仅保存和释放输入的行为。
			_save_game()
		else:
			_live_sleep_code = StringName(paused.get("code", "write_failed"))
	_flush_suspend_metrics()


func _resume_conflict() -> void:
	_cancel_overlay()
	_slots.open_resume_conflict("存档已变化，请重新选择")


func _resume_live_frame() -> void:
	var lease := _live_sleep_lease
	var genuine_pause := _live_sleep_paused
	var code := _live_sleep_code
	_clear_live_sleep()
	# 当前帧已经不推进，不将恢复帧的大 delta 留给下一帧或离线候选。
	_skip_resume_frame = false
	_accumulator = 0.0
	if _slots.visible:
		if lease > 0:
			SaveManager.cancel_suspend(sim, lease)
		return
	if code == &"stale_source":
		_resume_conflict()
		return
	if code != &"ok":
		_show_feedback("暂停存档失败，保留现场，未结算离线进度")
		return
	if lease <= 0:
		return
	if not genuine_pause:
		if not SaveManager.cancel_suspend(sim, lease):
			_resume_conflict()
		return
	var started := _slots.start_live_resume(sim, lease)
	if started.get("phase") != &"skipped":
		# 正秒意味着旧会话退下（包括失败回选档）。旧报价、放置草稿均不能跨会话确认。
		_cancel_overlay()
	elif started.get("code") == &"rollback":
		_show_feedback("时间回拨，保留现场，未结算离线进度")


func _exit_tree() -> void:
	for player in _sfx.values():
		player.stop()
		player.stream = null
	_sfx.clear()
	if _telemetry != null:
		_telemetry.finish()
		_telemetry = null
