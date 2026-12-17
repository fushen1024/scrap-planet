class_name GameRoot
extends Node2D

## 游戏入口：装配核心模拟与画面，负责固定步长推进、输入转发、存档。
## 场景与 UI 只通过 submit / query / advance_to 与核心交互。

const Geo := preload("res://systems/world/world_geography.gd")
const StreamScheduler := preload("res://scenes/game/stream_scheduler.gd")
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
var _view_config := {}
var _view_key := Vector3i(-1, -1, -1)
## 内部只用显示配置。外部明确要求正式原图时才提升，保持同代字典引用与原始键序。
var world_config: Dictionary:
	get:
		if _view_key.z >= 0:
			var complete := ConfigLoader.load_level_config(_view_key.z, _view_key.x)
			_view_config.clear()
			_view_config.merge(complete)
			_view_key = Vector3i(-1, -1, -1)
		return _view_config
	set(value):
		_view_key = Vector3i(-1, -1, -1)
		_view_config = value

var _world_view: WorldView
var _geo: Geo
var _centers: Dictionary[int, WorldView] = {}
var _field_bounds := Rect2()
var _stream := StreamScheduler.new()
var _preview_power := {}
var _power_current := false
var _neighbor: WorldView
var _neighbor_id := 0
var _neighbor_config := {}
var _destination := 0
var _to_dock := false
var _survey_check := 0
var _announced_roads := {}
var _announced_sweeper_areas := {}
var _region_labels: Array[Dictionary] = []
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
var _sample_frames := OS.is_debug_build() and (OS.has_feature("android") \
		or OS.get_cmdline_user_args().has("--sample-frames"))
var _atlas_open_usec := -1
var _atlas_opens := 0
var _accumulator := 0.0
var _save_timer := -1.0
var _flexible_save := false
var _urgent_frame := false
const SAVE_SLACK := 0.067  # 长延时自动保存可提前在空闲帧处理，不延长最早期限。
const SAVE_DEADLINE_EPSILON := 1e-9
var _feedback_timer := 0.0
var _placing := false
var _slot_confirm_pending := false
var _slots_return_to_map := false
var _system_back_exit_deadline_msec := -1
var _last_android_back_msec := -1
var _layout_kind := ""
var _site_camera := Vector2.INF
var _layout_value: Variant
var _pending_layout := {}
var _sweeper_request := -1
var _sweeper_preview := {}
var _field_sweep_source := {}
const FEEDBACK_LIFE := 1.8
const SYSTEM_BACK_CONFIRM_MSEC := 1800
const SYSTEM_BACK_COALESCE_MSEC := 75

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

## 当前地块下标（0 起）。调试起点不授予地图权限。
var _level_index := 0
var _debug_start := false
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
				_debug_start = true
	if _autotest or _debug_start or _show_map_on_ready:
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
	_system_back_exit_deadline_msec = -1
	if _hud == null or _slots.visible or not _status.ready:
		return
	_joystick.release_all()
	sim.reset_move_input()
	# 这次保存若刚补签了首次档案，不能让选档层立刻遮掉它。
	if not _save_game() or _workshop.planet.first:
		_hud.close_region_select()
		return
	_stream.cancel(sim)
	_telemetry.reset_frames()
	_telemetry.flush()
	_slots_return_to_map = _hud.is_region_open()
	_cancel_overlay()
	_slots.open(true)


func _cancel_slots() -> void:
	_slots.hide()
	_skip_resume_frame = true
	var restore_map := _slots_return_to_map
	_slots_return_to_map = false
	if restore_map:
		_open_region_select()


## 正式切换只相信这一代模拟，不提升可由外部访问的邻区配置。
func _bind_current_land(current: Dictionary = {}) -> void:
	if current.is_empty():
		current = _status
	_level_index = current.level_id - 1
	_geo = ConfigLoader.geography(current.world_seed, current.generator_version, current.world_size)
	world_config = sim.session_land_view()
	if _view_config.is_empty():
		world_config = ConfigLoader.load_level_config(_level_index, current.world_seed,
				current.generator_version, current.world_size)
	elif _geo == null:
		_view_key = sim.state.water._remote_key


func _start_session(selected: Simulation) -> void:
	_system_back_exit_deadline_msec = -1
	_slots_return_to_map = false
	if _layout_kind == "solar":
		_cancel_overlay()
	_clear_live_sleep()
	_end_atlas_sample(false)
	_atlas_opens = 0
	# 报告已入账，但确认前仍由选档层独占输入，主世界暂停。
	if _slots.offline.phase != &"done":
		_slots.hide()
	else:
		# 报告独占输入时不消耗此标记，回到现场的首帧才清除。
		_skip_resume_frame = true
	if _telemetry != null:
		if _sample_frames:
			sim.query({"kind": &"arrival_metrics", "enabled": false})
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
	_region_labels.clear()
	_destination = 0
	_to_dock = false
	_announced_roads.clear()
	_announced_sweeper_areas.clear()
	_accumulator = 0.0
	_save_timer = -1.0
	_flexible_save = false
	_urgent_frame = false
	_feedback_timer = 0.0
	var current := _status
	_bind_current_land(current)
	var prefs := ConfigFile.new()
	if prefs.load(SaveManager.path("settings.cfg")) == OK:
		_audio_enabled = prefs.get_value("feedback", "audio", true)
		_vibration_enabled = prefs.get_value("feedback", "vibration", true)

	_telemetry = Telemetry.new()
	_telemetry.start({
		"version": "world-dev", "schema_version": WorldState.SCHEMA_VERSION,
		"generator_version": current.generator_version,
		"world_size": [] if _geo == null else [current.world_size.x, current.world_size.y],
		"platform": OS.get_name(),
		"start_region": _level_index + 1,
	})
	if _sample_frames:
		SaveManager.take_save_metrics()
		sim.query({"kind": &"arrival_metrics", "enabled": true})

	if _world_view == null:
		_build_view()
		_build_camera()
		_build_audio()
	else:
		_world_view.setup(sim, _view_config)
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
	var tutorial := sim.query({"kind": &"guide"})
	_hud.prepare_tutorial_hints(tutorial, _slots.new_world_handoff and not _slots.visible)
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
	_world_view.setup(sim, _view_config)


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
	# 只保留 _update_camera 的指数跟随，跨锚点时不让内置缓动再横穿一次世界。
	_camera.position_smoothing_enabled = false


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	layer.layer = 10
	add_child(layer)

	_hud = GameHud.new()
	_hud.name = "Hud"
	_hud.position = Vector2.ZERO
	_hud.size = _viewport_size()
	_hud.site_focus_requested.connect(_focus_site)
	_hud.unload_requested.connect(_on_unload_requested)
	_hud.water_layer_requested.connect(_on_water_layer_requested)
	_hud.craft_requested.connect(_on_craft_requested)
	_hud.upgrade_requested.connect(_on_upgrade_requested)
	_hud.route_requested.connect(_on_route_requested)
	_hud.route_cancelled.connect(_on_route_cancelled)
	_hud.travel_requested.connect(_on_travel_requested)
	_hud.map_requested.connect(_open_region_select)
	_hud.zone_region_requested.connect(_zone_region_requested)
	_hud.zone_confirm_requested.connect(_zone_confirm_requested)
	_hud.zone_map_closed.connect(_zone_map_closed)
	_hud.option_requested.connect(_toggle_option)
	_hud.slots_requested.connect(_open_slots)
	_hud.planet_requested.connect(_open_planet)
	_hud.survey_requested.connect(_open_survey)
	_hud.kelp_requested.connect(_open_kelp)
	layer.add_child(_hud)
	_world_view.hud = _hud
	_hud.workshop_requested.connect(_open_workshop.bind(0))
	_hud.tutorial_requested.connect(_open_tutorial_hint)
	_hud.cargo_requested.connect(_open_workshop.bind(4))
	_workshop = Workshop.new()
	_workshop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_workshop.hide()
	_hud.add_child(_workshop)
	_workshop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_workshop.requested.connect(_on_industry_command)
	_workshop.freight_preview_requested.connect(_preview_dispatch)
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
	var moving := is_same(_layout_value, "move")
	var request := {"action": "move" if moving else "build", "position": point}
	var quote := sim.query({"kind": "field_station_quote", "request": request})
	var path: Array = quote.get("path", [])
	_world_view.layout_preview = {"target": "field_station", "position": point, "path": path, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	_hud.refinery_path = path
	_hud.field_path = not path.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "请改选 3×3 可达空地"
		_hud.layout_detail = "避开旧站、建筑、栖地及废品" if moving else "避开建筑、道路、栖地及废品"
		return
	_hud.refinery_right = _ui_point(get_canvas_transform() * (point * WorldView.TILE)).x < _hud.size.x * 0.5
	var title := "迁址" if moving else "集运站"
	_hud.layout_prompt = "%s · 专线 %d 格 · 单程 %.1f 秒" % [title, quote.cells, float(quote.ticks) / Simulation.STEPS_PER_SECOND]
	var coins: int = _workshop.data.coins
	if coins < quote.price:
		_hud.layout_warning = true
		_hud.layout_detail = "需 %d 币 · 还差 %d 币" % [quote.price, quote.price - coins]
		return
	_hud.layout_detail = "付后余 %d 币 · %s" % [coins - quote.price, "旧线不退" if moving else "拆站不退"]
	_hud.layout_confirm = "确认付 %d 币" % quote.price
	_pending_layout = {"type": "field_station", "payload": quote}


func _open_auxiliary(kit := "") -> void:
	_cancel_overlay()
	_open_workshop(0)
	_workshop.auxiliary.open()
	if kit.begins_with("factory_kit/"):
		_workshop.auxiliary.grade = int(kit.get_slice("/", 1))
	_refresh_workshop()


func _preview_auxiliary(point: Vector2) -> void:
	var moving: bool = _layout_value == "move"
	var request := {"action": "move" if moving else "build", "position": point}
	if not moving:
		request["kit"] = _layout_value
	var quote := sim.query({"kind": "auxiliary_quote", "request": request})
	_world_view.layout_preview = {"target": "auxiliary", "position": point, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "请改选 3×3 可达空地"
		_hud.layout_detail = "避开建筑、道路、栖地及废品"
		return
	var grade := int(str(quote.kit).get_slice("/", 1))
	_hud.layout_prompt = "辅助台 (%d,%d) · 占地 3×3" % [int(point.x), int(point.y)]
	_hud.layout_detail = "保留原套件 · 接线另付" if moving else "下方交领 · 不接主场物流"
	_hud.layout_confirm = "确认免费迁址" if moving else "扣%s套件建台" % Workshop.R.GRADES[grade]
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
	var moving: bool = _layout_value == "move"
	var quote := sim.query({"kind": "refinery_move_quote", "position": point} if moving else
		{"kind": "refinery_build_quote", "position": point, "kit": _layout_value})
	_world_view.layout_preview = {"target": "refinery", "position": point, "valid": not quote.is_empty()}
	_hud.layout_warning = quote.is_empty()
	if quote.is_empty():
		_hud.layout_prompt = "需可达 3×3 空地，底边留出口"
		_hud.layout_detail = "避开建筑、道路及栖地"
		return
	var grade := int(str(quote.kit).get_slice("/", 1))
	_hud.layout_prompt = "精炼站 (%d,%d) · 占地 3×3" % [int(point.x), int(point.y)]
	_hud.layout_detail = "保留原套件 · 接线另付" if moving else "不扣币 · 接线另计"
	_hud.layout_confirm = "确认免费迁址" if moving else "扣%s套件建站" % Workshop.R.GRADES[grade]
	_pending_layout = {"type": "move_refinery" if moving else "build_refinery", "payload": quote}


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
	if not _status.center_visited:
		_workshop.notice = _code_to_text("center_unvisited")
		return
	var whole_region := sim.state.generator_version == Geo.CONTINUITY
	if kind == "field_sweep" and not whole_region:
		_workshop.notice = "旧地图仅支持本区作业"
		return
	if kind == "refinery" and value == "move":
		# 工坊内仍会自动开批，不能让上一帧的空站按钮把玩家带到无效预览。
		_refresh_workshop()
		var reason: StringName = _workshop.data.get("refinery", {}).get("move_reason", &"unknown_entity")
		if reason != &"ok":
			_workshop.notice = _workshop.refinery.move_hint(reason)
			return
	if kind == "solar":
		if not _workshop.power.begin_site(self, value):
			return
		value = sim.state.get_instance_id()
	elif kind in ["move_depot", "move_facility"]:
		# 工坊内模拟仍在走，以点下按钮时的最新状态为准。
		_refresh_workshop()
		var rows: Array = _workshop.data.depots
		var warehouse := kind == "move_depot"
		var blocker := Workshop.relocation_blocker(rows, value if warehouse else -1, _workshop.data.get("refinery_index", -1))
		if _workshop.sorting.blocks(_workshop.data.get("sorting", {}), value if warehouse else -1):
			blocker = "须先解除分拣线"
		if not warehouse and _workshop.data.get("field_station_bound", false):
			blocker = "迁址前先清空并拆除集运站"
		if not warehouse and _workshop.data.get("auxiliary_bound", false):
			blocker = _workshop.auxiliary.BOUND_HINT
		var freight := _workshop.freight_blocker(value if warehouse else -1)
		if not freight.is_empty():
			blocker = freight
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
		if kind == "auxiliary" and value == "move":
			_refresh_workshop()
			var reason: StringName = _workshop.data.get("auxiliary", {}).get("move_reason", &"unknown_entity")
			if reason != &"ok":
				_workshop.notice = _workshop.auxiliary.move_hint(reason)
				return
		if kind == "field_station" and is_same(value, "move"):
			# 等待运输时不能进入暂停模拟的选址状态。按真实库存复核上次绘制后新增的货物。
			var station := sim.query({"kind": "field_station"})
			if not station.get("can_move", false):
				_workshop.notice = "站内和在途货物清空后才能迁址"
				_refresh_workshop()
				return
			_hud.layout_prompt = "集运站迁址 · 点新址底边中格"
			_hud.layout_detail = "只收新专线全价 · 旧线不退"
		elif kind == "field_station":
			_hud.layout_prompt = "集运站 · 点 3×3 空地底边中格"
			_hud.layout_detail = "下方留站口 · 预览不扣费"
		elif kind == "auxiliary":
			_hud.layout_prompt = "辅助台 · 点 3×3 空地底边中格"
			_hud.layout_detail = "免费迁址 · 避开原台口" if value == "move" else "下方留一格台口 · 确认才扣件"
		elif kind == "refinery":
			_hud.layout_prompt = "精炼站 · 点 3×3 空地底边中格"
			_hud.layout_detail = "免费迁址 · 旧口留空" if value == "move" else "仅预览，确认前不扣件"
		_joystick.hide()
	else:
		if kind == "zone" and not whole_region:
			_hud.layout_prompt = "点本区地面指定清扫中心"
		else:
			_hud.layout_prompt = "选择物流仓位置" if kind == "depot" else "选择作业地形"
	_layout_kind = kind
	_layout_value = value
	_pending_layout = {}
	_workshop.hide()
	_placing = true
	_hud.placing = true
	_hud.site_enabled = _geo != null and kind in ["depot", "move_depot"]
	if _hud.site_enabled:
		_joystick.hide()
	if kind in ["sorting", "sorting_view"]:
		_sorting_route(value, kind == "sorting_view")
	elif kind == "refinery_route":
		_refinery_route(value)
	elif kind == "route":
		var quote := sim.query({"kind": "route", "index": value})
		if quote.is_empty():
			_hud.layout_prompt = "无可用路线"
		else:
			_world_view.layout_preview = quote
			_hud.layout_prompt = "处理场至仓 %d   %d 格 · %d 币" % [value + 1, quote.path.size() - 1, quote.price]
			if _workshop.data.coins < quote.price:
				_hud.layout_warning = true
				_hud.layout_detail = "还差 %d 币 · 取消不收费" % [quote.price - _workshop.data.coins]
			else:
				_pending_layout = {"type": "connect_depot", "payload": quote}
				_hud.layout_confirm = "确认支付 %d 币" % quote.price
	_hud.queue_redraw()
	if whole_region and kind in ["zone", "field_sweep"] and not _open_sweeper_atlas(kind == "field_sweep"):
		_cancel_overlay()
		_open_workshop(7)
		_workshop.notice = "地图未就绪，请重试"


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
	if _layout_kind == "solar":
		_workshop.power.confirm_site(self)
		return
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
	var before := sim.snapshot()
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
	# 本区派工、仓库、直送线和迁移费用与存档一同生效。不能先派发成功回执再发现写入失败。
	if not _save_game(false):
		var restored := SaveManager.rollback_unwritten(sim, before)
		_cancel_overlay()
		_hud.refresh(sim.query())
		_open_workshop({"zone": 7, "move_facility": 0}.get(kind, 8))
		_workshop.notice = "保存失败，未结算" if restored else "保存失败，请重载"
		if restored and kind == "zone":
			_workshop.notice = "保存失败，作业区未更新" if payload.action == "zone" else "保存失败，未驻留"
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
			_workshop.notice = "作业区已更新" if payload.action == "zone" else "已驻留本区"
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


func _focus_site(point: Vector2) -> void:
	if not _placing or _geo == null or not _hud.site_enabled:
		return
	if not _site_camera.is_finite():
		_site_camera = _camera.position
	# 定位只移动取景框。移动旧仓需保留起点，之前的候选/报价不可继续确认。
	_pending_layout = {}
	_hud.layout_confirm = ""
	_hud.layout_warning = false
	_hud.layout_prompt = "镜头 (%d,%d) · 点地面预览仓口" % [floori(point.x), floori(point.y)]
	_hud.layout_detail = "定位不移动机器人 · 确认才扣费"
	if _layout_kind == "move_depot":
		_world_view.layout_preview = {"target": "depot", "from": _world_view.layout_preview["from"]}
	else:
		_world_view.layout_preview = {}
	_camera.position = point * WorldView.TILE
	_camera.force_update_scroll()
	_stream_globe(_status.position)


func _layout_tap(screen: Vector2) -> void:
	# 新连续世界只认整区地图；图层暂不可用也不回退。旧世界保留现场选点。
	if _layout_kind == "field_sweep" or (_layout_kind == "zone" and sim.state.generator_version == Geo.CONTINUITY):
		return
	var local := _ui_point(screen)
	if _hud.site_tap(local):
		return
	if _layout_kind == "solar" and not is_same(sim.state.get_instance_id(), _layout_value):
		_cancel_overlay()
		return
	var moving := _layout_kind in ["solar", "field_station", "auxiliary", "move_depot", "move_facility", "refinery", "refinery_route"]
	if _hud.confirm_rect().has_point(local):
		# 选点同帧的第二个触点不能支付尚未绘制的报价。
		if not _pending_layout.is_empty():
			if _hud.layout_confirm_drawn:
				_confirm_layout()
			return
		if moving:
			return
	if (moving or _hud.site_enabled) and (_hud.prompt_rect().has_point(local) or _hud.detail_rect().has_point(local)):
		return
	if _layout_kind in ["route", "refinery_route", "sorting", "sorting_view"]:
		return
	var point := (get_canvas_transform().affine_inverse() * screen / WorldView.TILE).floor() + Vector2.ONE * 0.5
	_pending_layout = {}
	_hud.layout_confirm = ""
	if moving:
		if _layout_kind == "solar":
			_workshop.power.preview_site(self, point)
		elif _layout_kind == "field_station":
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
	elif _layout_kind == "zone":
		var job := sim.query({"kind": "zone", "id": _layout_value, "position": point})
		_hud.layout_warning = job.is_empty()
		if job.is_empty():
			_hud.layout_prompt = "请选择本区可达的陆地"
		else:
			_world_view.layout_preview = job
			_pending_layout = {"type": "device", "payload": {"action": "zone", "id": _layout_value, "position": point}}
			_hud.layout_prompt = "作业半径 %d 格，可点地面更改" % job.radius
			_hud.layout_confirm = "确认作业区"
	_hud.queue_redraw()


func _open_planet(celebrate := false) -> void:
	_cancel_overlay()
	_open_workshop(2)
	_workshop.planet.open(celebrate, _geo)
	_refresh_workshop()


func _open_workshop(tab := 0) -> void:
	if _layout_kind == "solar":
		_cancel_overlay()
	_workshop.cancel_salvage()
	_workshop.cancel_dispatch()
	_workshop.cancel_depot_line()
	_workshop.mall_blueprint.close()
	_workshop.skimmer.close()
	_workshop.auxiliary.close()
	_workshop.field_station.close()
	_workshop.guide.close()
	_workshop.sorting.close()
	_workshop.counter.close()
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


func _open_tutorial_hint(lesson: int) -> void:
	_open_workshop(0)
	_workshop.guide.open_hint(lesson)
	_refresh_workshop()


func _preview_dispatch(request: Dictionary) -> void:
	if _workshop.visible and _workshop.tab == 10 and request.get("kind") == &"freight_quote":
		_workshop.show_freight_quote(sim.query(request))


func _refresh_workshop() -> void:
	var progress := sim.query({"kind": "planet"}) if _workshop.planet.active else {}
	var view := sim.query(_workshop.filters())
	if _workshop.mall_blueprint.active:
		view["mall_blueprint_offer"] = sim.query({"kind": "mall_blueprint_offer"})
	if _workshop.skimmer.active:
		var order := _workshop.skimmer.request(view.get("skimmer", {}))
		if not order.is_empty():
			view["skimmer_order"] = sim.query({"kind": "skimmer_quote", "request": order})
	if _workshop.counter.active:
		var orders := {}
		for request in _workshop.counter.requests(view):
			orders[request.action] = sim.query({"kind": "sorting_quote", "request": request})
		view["counter_orders"] = orders
	if _workshop.sorting.active:
		# 只核对正在查看的实箱或待确认单，不在每帧重算接线路径。
		var ports := _workshop.sorting
		var bin: Dictionary = view.get("sorting", {}).get("bins", {}).get(str(ports.index), {})
		if not ports.pending.is_empty() or bin.get("used", 0) > 0:
			var operation := ports.request(ports.pending.get("action", "collect"))
			view["sorting_check"] = sim.query({"kind": "sorting_quote", "request": operation})
	if _workshop.planet.active or _workshop.guide.active:
		var journal := sim.query({"kind": "journal"})
		# 已确认的历史和成就才可供回看，尚未落盘的首达不能替代档案。
		journal.archive = _restored_archive
		journal.abilities.rebirth = not _restored_archive.is_empty()
		view.journal = journal
	if _workshop.tab == 7:
		view["sweeper_region_enabled"] = sim.state.generator_version == Geo.CONTINUITY
	_workshop.kelp_tracking = not _hud.kelp.is_empty()
	_workshop.refresh(view, progress, _restored_archive)


## 只在确实落盘后切换到首次达标页面。档案不依据闸口、百分比或未提交的模拟快照。
func _commit_ending(event: Dictionary) -> bool:
	_urgent_frame = true
	var result := SaveManager.confirm_ending(sim, event)
	if not result.ok or result.archive.is_empty():
		return false
	_restored_archive = result.archive
	_pending_ending = {}
	_save_timer = -1.0
	_open_planet(true)
	return true


## 处理可能消除最后一项负荷的命令，先存再播，失败时连同首达一起回退。
func _change_industrial_load(command: Dictionary) -> void:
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
		var failure := "保存失败，未报废" if command.type == "retire_biomass" else "保存失败，未扣件"
		if command.type == "retire_workbench":
			failure = "保存失败，未拆除"
		_workshop.notice = failure if reverted else "保存失败，请重载"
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
	else:
		_hud.set_tutorial_hints_enabled(command.payload.enabled)
		if _workshop.guide.active:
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
	if _destination:
		_workshop.notice = "先在小地图取消路线"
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
	if _destination:
		_workshop.notice = "先在小地图取消路线"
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
		if command.type in ["freight", "freight_link"] or result.code == &"center_unvisited":
			_workshop.notice = _code_to_text(result.code)
		elif command.type == "set_biomass_fuel":
			_workshop.notice = "机组已变化，请重新选择燃料"
		elif command.type == "skimmer":
			_workshop.notice = _workshop.skimmer.rejection(result.code, command.payload.get("action") == "upgrade")
		elif command.type in ["field_station", "station_dispatch"]:
			_workshop.notice = _workshop.field_station.rejection(result.code)
		elif command.type == "auxiliary":
			_workshop.notice = _workshop.auxiliary.rejection(result.code)
		elif command.type == "sorting":
			_workshop.notice = "分拣状态已变化，请重新确认"
		elif command.type == "salvage_rotor":
			_workshop.notice = "转子或库存已变化"
		elif command.type == "reclaim_kit":
			_workshop.notice = "仅当前游戏可以拆解套件" if result.code == &"invalid_command" \
				else "套件或库存已变化，请重新核对"
		elif command.type == "survey_recovery":
			_workshop.notice = _workshop.ecology.survey_rejection(result.code)
		elif command.type in ["install_kelp_farm", "set_kelp_farm", "set_kelp_sale"] or command.payload.get("id") == "kelp_harvester":
			_workshop.notice = "采藻条件已变化，请重新核对"
		elif command.type == "mall_blueprint_buy":
			_workshop.notice = "商城图纸报价已变化，请重新核对"
		elif command.type == "merchant_buy" and command.payload.get("id") == "union_bearing":
			_workshop.notice = "轴承图纸报价已变化，请重新核对"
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
		var failure := "保存失败，未拆除" if command.type == "auxiliary" \
			and command.payload.get("action") == "retire" else "保存失败，未结算"
		if command.type == "mall_blueprint_buy":
			failure = "保存失败，未购入图纸"
		elif command.type == "reclaim_kit":
			failure = "保存失败，未拆解套件"
		_workshop.notice = failure if restored else "保存失败，请重载"
		_play_sfx("deny")
	else:
		var mall_plan := ""
		for event in result.events:
			if command.type == "mall_blueprint_buy" and event.type == &"traded" \
					and event.payload.get("id") == "mall_bearing":
				mall_plan = str(event.payload.get("plan_id", ""))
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
		if not mall_plan.is_empty():
			_refresh_workshop()
			_workshop.show_purchase(mall_plan)
		if command.type == "merchant_buy" and result.data.get("id") == "union_bearing":
			_refresh_workshop()
			_workshop.show_purchase(result.data.plan_id)
	_hud.refresh(sim.query())
	_refresh_workshop()


const REFINERY_COMMANDS := ["build_refinery", "move_refinery", "set_refinery", "collect_refinery",
	"connect_refinery", "disconnect_refinery", "return_refinery_delivery"]


## 升级已到持久化提交点却未收尾时，不能把旧版本回滚到活动会话。
func _commit_depot_line(payload: Dictionary) -> void:
	if not _workshop.visible or _workshop.tab != 8 or _slots.visible or _live_sleep_pending:
		return
	if not _pending_ending.is_empty():
		_workshop.notice = "请先保存星球恢复记录，再确认仓线"
		_refresh_workshop()
		return
	_urgent_frame = true
	var result := SaveManager.commit_depot_line(sim, payload)
	if not result.ok:
		match result.code:
			&"pending_finalize", &"restore_required":
				_save_timer = -1.0
				_cancel_overlay()
				_slots.open_resume_conflict("仓线存档需恢复，请在存档界面处理")
				return
			&"v42_main_required":
				_workshop.notice = "先正常保存一次以恢复旧版主档，再确认升级"
			&"write_failed":
				_workshop.notice = "保存失败，未更改普通仓线"
			&"depot_bound":
				_workshop.notice = "存在其他运输线路，暂不能停发此仓"
			&"depot_busy":
				_workshop.notice = "末包尚未入库，暂不能断线"
			_:
				_workshop.notice = "仓线或当前会话已变化，请重新核对"
		_play_sfx("deny")
	else:
		_save_timer = -1.0
		for event: Dictionary in result.events:
			if event.type == &"depot_line_changed":
				var notices := {"start": "已停发 · 原有末包照常入库",
					"cancel": "原线路已恢复发货", "disconnect": "已断线 · 仓库保留"}
				_workshop.notice = notices[event.payload.action]
				_play_sfx("unload")
			else:
				_on_sim_event(event)
	_hud.refresh(sim.query())
	_refresh_workshop()


func _on_industry_command(command: Dictionary) -> void:
	if command.type == "depot_line":
		_commit_depot_line(command.payload)
		return
	if command.type in REFINERY_COMMANDS or command.type in ["freight", "freight_link", "set_biomass_fuel", "salvage_rotor", "mall_blueprint_buy", "reclaim_kit"] \
			or command.type in ["skimmer", "field_station", "station_dispatch", "auxiliary", "sorting", "survey_recovery", "install_harvester", "set_harvester", "harvest_kelp", "install_kelp_farm", "set_kelp_farm", "set_kelp_sale"] \
			or (command.type == "merchant_sale" and command.payload.get("id") == "kelp_biomass") \
			or (command.type == "trade" and command.payload.get("id") == "plant_fiber") \
			or (command.type == "merchant_buy" and command.payload.get("id") in ["riparian_harvester", "kelp_harvester", "union_bearing"]):
		_bank_transaction(command)
		return
	if command.type == "set_guide":
		_set_guide(command)
		return
	if command.type in ["install_filter", "retire_biomass", "retire_workbench"]:
		_change_industrial_load(command)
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
	_joystick.robot_bounds = _world_view.robot_viewport_rect
	_joystick.process_priority = 1  # 世界动画和相机先更新，再按本帧位置避让。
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
	if _placing and _geo != null and _camera != null:
		_camera.force_update_scroll()
		_stream_globe(_status.position)


func _layout_controls(bounds: Rect2) -> void:
	# 仅移动 UI，世界坐标与相机不受刘海、导航栏影响。
	var factor := minf(1.0, minf(bounds.size.x / 320.0, bounds.size.y / 192.0))
	if factor <= 0.0:
		return
	if _joystick != null and (_joystick.position != bounds.position \
			or _joystick.size != bounds.size / factor or _joystick.scale != Vector2.ONE * factor):
		_joystick.release_all()
		if _hud != null and _hud.is_region_open():
			_hud.atlas_cancel_input()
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

## 本帧入口统一排出前一帧的各模块计数。耗时段可嵌套，不能相加当作区间总长。
func _sample_stream(now_usec: int) -> void:
	var arrival := sim.query({"kind": &"arrival_metrics"})
	var durations: Dictionary = arrival.get("durations", {})
	for stage in durations:
		_telemetry.record_duration(stage, durations[stage])
	var storage := SaveManager.take_save_metrics()
	for stage in storage:
		_telemetry.record_duration(stage, storage[stage])
	var terrain := _world_view.terrain_stats()
	# 顺序见 Telemetry.COUNTER_COLUMNS。每项均为当前量或自上次排出以来的次数。
	_telemetry.record_stream(now_usec, [
		maxi(_stream.pending, arrival.get("pending", 0)), terrain.pages, terrain.hits,
		terrain.misses, terrain.holes, _stream.warmed, arrival.get("hits", 0),
		arrival.get("misses", 0), _centers.size() + int(_neighbor != null), _stream.count(),
		_stream.reused, _stream.rebound, _stream.created, _stream.missing,
	], get_tree().get_node_count())
	_stream.drain_counts()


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
	var frame_start := Time.get_ticks_usec()
	if _sample_frames:
		_sample_stream(frame_start)
	if _save_timer > 0.0 and _layout_kind != "solar":
		# 0.5 秒扣 15 次 1/30 会剩正小数；不让舍入把强制落盘推到下一帧。
		var left := _save_timer - delta
		_save_timer = 0.0 if left <= SAVE_DEADLINE_EPSILON else left

	if _show_map_on_ready:
		_show_map_on_ready = false
		_open_region_select()
	if _sweeper_request >= 0 and _hud.is_zone_atlas_open():
		if _hud.zone_atlas_request() != _sweeper_request:
			_clear_sweeper_quote()
		elif _sweeper_preview.get("phase") == &"pending":
			if _layout_kind == "field_sweep":
				_apply_field_sweep_preview(sim.pump_field_sweep_quote())
			else:
				_apply_sweeper_preview(sim.pump_sweeper_quote())
		elif _sweeper_preview.has("confirm_by") and Time.get_ticks_usec() >= int(_sweeper_preview.confirm_by):
			if _layout_kind == "field_sweep":
				sim.cancel_field_sweep_quote()
				_apply_field_sweep_preview({"phase": &"stale"})
			else:
				sim.cancel_sweeper_quote()
				_apply_sweeper_preview({"phase": &"stale"})
	if _atlas_open_usec >= 0 and not _hud.is_region_open():
		_end_atlas_sample(false)
	if _hud.is_region_open() or _placing:
		_service_autosave(frame_start, false)
		_telemetry.reset_frames()
		_urgent_frame = false
		return
	if _workshop.visible:
		_telemetry.reset_frames()
		if _workshop.guide.active:
			_workshop.guide.elapsed += delta
	elif _sample_frames:
		_telemetry.sample_frame(frame_start)
	_accumulator += delta
	var step := 1.0 / float(STEPS_PER_SECOND)
	var steps := 0
	var refreshed := false
	while _accumulator >= step && steps < 5:
		_accumulator -= step
		steps += 1
	if steps > 0:
		var before := _status
		var target: int = int(before.tick) + steps
		var started := Time.get_ticks_usec()
		var events: Array = sim.advance_to(target)
		if _sample_frames:
			_telemetry.record_duration("simulation", Time.get_ticks_usec() - started)
			if _geo != null and not _workshop.visible:
				# 两种证据在同一帧只置一次标志：合批净位移，或跨界事件的整周折返。
				# 普通换区的锚点差和局部平移会相消；快移不经过 advance_to。
				for crossing in events:
					if crossing.type == &"road_crossed":
						var leg: Dictionary = crossing.payload
						var delta_x := _geo.anchor(leg.level_id).x - _geo.anchor(leg["from"]).x
						_telemetry.record_seam_shift(float(delta_x) + Vector2(leg.local_shift).x)
				var after := _status
				var from_cell := _geo.absolute(before.level_id, Vector2i(before.position.floor()))
				var to_cell := _geo.absolute(after.level_id, Vector2i(after.position.floor()))
				if absi(from_cell.x - to_cell.x) * 2 > _geo.world_size.x:
					_telemetry.record_crossing(from_cell, to_cell)
		refreshed = _dispatch_events(events, true)
		var clearance := _sweeper_clearance_key(before)
		if not clearance.is_empty() and not _announced_sweeper_areas.has(clearance):
			_announce_sweeper_area(_status)

	if steps > 0:
		_update_kelp()
	if _workshop.visible and steps > 0:
		_refresh_workshop()
	# 过界已用 advance_to 最终状态刷新了 HUD，不能再遍历一遍新地表。
	if not refreshed:
		_hud.refresh(sim.query({"kind": &"collection"}))
	_update_camera(false)
	if not _workshop.visible:
		_update_survey()
	# 先吸收本帧的过界、在途、拾取与强制存档，再选择一次自动落盘或可选预热。
	_service_autosave(frame_start, not _workshop.visible)
	if not _urgent_frame and _geo != null and not _workshop.visible and not _hud.is_region_open():
		var optional_start := Time.get_ticks_usec()
		_stream.pump(sim, _world_view, _geo, _joystick.drive_vector(), frame_start)
		if _sample_frames:
			_telemetry.record_duration("stream_optional", Time.get_ticks_usec() - optional_start)
	_urgent_frame = false

	if _feedback_timer > 0.0:
		_feedback_timer -= delta
		if _feedback_timer <= 0.0:
			_feedback_timer = 0.0
			if _hud != null:
				_hud.set_feedback("")

	if _sample_frames:
		_telemetry.record_duration("game_process", Time.get_ticks_usec() - frame_start)
	if _autotest:
		_run_autotest(delta)


## 合并同一批驻留基地事件，后续事件不能把较早的落盘期限无限推迟。
func _schedule_save(seconds: float) -> void:
	if _save_timer < 0 or _save_timer > seconds:
		_save_timer = seconds
		_flexible_save = seconds >= 0.5


func _service_autosave(frame_start: int, driving: bool) -> void:
	if _save_timer < 0.0 or _layout_kind == "solar":
		return
	if _save_timer > 0.0:
		# 冷预览、切换、首达失败重试或正忙于控件时不抢跑。期限已到则照常保证写盘。
		if not driving or not _flexible_save or _save_timer > SAVE_SLACK or _urgent_frame \
				or not _pending_ending.is_empty() or Time.get_ticks_usec() - frame_start > 4000:
			return
	var early := _save_timer > 0.0
	if not early:
		_save_timer = -1.0
	_flexible_save = false
	var started := Time.get_ticks_usec()
	# 空闲帧尝试失败不吞掉原有期限。届时按既有流程重试并报错。
	_save_game(not early)
	if _sample_frames:
		_telemetry.record_duration("autosave", Time.get_ticks_usec() - started)


func _save_game(show_hud_error := true) -> bool:
	if _hud == null or _slots.visible:
		return false
	_urgent_frame = true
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


func _sweeper_clearance_key(status: Dictionary) -> String:
	var id = status.get("level_id")
	if not id is int or id <= 0:
		return ""
	if is_same(status.get("field_area_cleared"), true):
		return "field:%d" % id
	if not is_same(status.get("field_assignment_here"), true) and is_same(status.get("sweeper_area_cleared"), true):
		return "facility:%d" % id
	return ""


## 两份权威判据分别提示，中心完成或一次回仓不是整地形完成。
func _announce_sweeper_area(status: Dictionary) -> void:
	var key := _sweeper_clearance_key(status)
	if key.is_empty() or _geo == null or _geo.version != Geo.CONTINUITY \
			or status.level_id != _level_index + 1 or _announced_sweeper_areas.has(key) \
			or _workshop.visible or _slots.visible or _hud.is_region_open() or _hud.is_banner_playing() \
			or not _hud.survey.is_empty() or not _hud.kelp.is_empty():
		return
	_announced_sweeper_areas[key] = true
	var tint := Color(0.62, 0.95, 0.72)
	if is_same(status.get("field_area_cleared"), true):
		# 不在片区完整结束后再弹权威更弱的旧中心提示。
		_announced_sweeper_areas["facility:%d" % status.level_id] = true
		_hud.show_region_banner("本区可清扫垃圾已清", "清扫机待命 · 可指定新地形", tint)
	else:
		_hud.show_region_banner("本处理场作业范围已清", "工坊 → 自动 → 机队 → 指定新地形", tint)


## 地名区只选派工目标，不触发玩家导航。
func _open_sweeper_atlas(field := false) -> bool:
	if _geo == null or _geo.version != Geo.CONTINUITY or _slots.visible:
		return false
	var atlas := sim.query({"kind": &"atlas"})
	if atlas.is_empty():
		return false
	_joystick.release_all()
	sim.reset_move_input()
	_stream.cancel(sim)
	_hud.set_atlas_data(atlas)
	if field:
		return _hud.open_field_sweep_atlas(ConfigLoader.load_level_list(), _level_index, atlas.waypoints,
				atlas.visited, _mini_cache, "陆地机 %d" % (_workshop.robot + 1))
	return _hud.open_zone_atlas(ConfigLoader.load_level_list(), _level_index, atlas.waypoints,
			atlas.visited, _mini_cache, "陆地机 %d" % (_workshop.robot + 1))


func _clear_sweeper_quote() -> void:
	_sweeper_request = -1
	_sweeper_preview = {}
	_field_sweep_source = {}
	if _layout_kind == "field_sweep":
		sim.cancel_field_sweep_quote()
	else:
		sim.cancel_sweeper_quote()


func _zone_region_requested(request: int, id: int) -> void:
	if request <= 0 or request != _hud.zone_atlas_request() or id != _hud.zone_atlas_region() \
			or _layout_kind not in ["zone", "field_sweep"] or _slots.visible:
		return
	_clear_sweeper_quote()
	_sweeper_request = request
	if _layout_kind == "field_sweep":
		_begin_field_sweep_preview(id)
		return
	if _geo == null or not _geo.district(id).has_area():
		_apply_sweeper_preview({"phase": &"invalid"})
	elif id == sim.state.level_id:
		for device: Dictionary in sim.query({"kind": &"industry"}).get("fleet", []):
			if device.id == _layout_value:
				_apply_sweeper_preview({"phase": &"local_ready", "region": id, "paused": device.paused})
				return
		_apply_sweeper_preview({"phase": &"stale"})
	else:
		_apply_sweeper_preview(sim.begin_sweeper_region_quote(str(_layout_value), id))


func _apply_sweeper_preview(result: Dictionary) -> void:
	if _sweeper_request < 0 or not _hud.is_zone_atlas_open() or result == _sweeper_preview:
		return
	var phase := StringName(result.get("phase", &"invalid"))
	if phase == &"ready":
		phase = &"dispatch_ready"
	var messages := {
		&"pending": "正在核对通往目标处理场的陆路",
		&"local_ready": "驻留本区，仅清扫处理场可达范围",
		&"dispatch_ready": "仅清扫处理场可达范围 · 首次派遣备份并升级本槽",
		&"invalid": "当前无法派往该地形，请另选区域",
		&"unvisited": "请先到访该地形的处理场",
		&"no_route": "未找到通往目标处理场的陆路",
		&"budget": "路线未能算完，可重试或另选地形",
		&"unavailable": "地图或处理场尚未就绪，请重试",
		&"stale": "派遣条件已变，请重新选择地形",
		&"busy": "请等清扫机空舱待命，或先召回",
	}
	if phase not in messages:
		phase = &"invalid"
	var detail := str(messages[phase])
	if phase == &"dispatch_ready" and sim.storage_schema() >= 44:
		detail = "仅清扫处理场可达范围 · 保留本槽 v%d" % sim.storage_schema()
	if phase in [&"local_ready", &"dispatch_ready"] and not _workshop.field_assignment_for(str(_layout_value)).is_empty():
		detail = "确认将结束原野外派工 · 改为处理场范围"
	if phase == &"busy" and result.get("detail") == &"fleet_limit":
		detail = "在途清扫机已达上限，请稍后再派"
	if phase in [&"dispatch_ready", &"local_ready"] and result.get("paused", false):
		detail += " · 保持待命"
	if _hud.set_zone_atlas_preview(_sweeper_request, phase, result.get("route", PackedVector2Array()), detail):
		_sweeper_preview = result
	else:
		_clear_sweeper_quote()


func _zone_confirm_requested(request: int) -> void:
	if request != _sweeper_request or not _hud.zone_atlas_confirmed(request) \
			or _layout_kind not in ["zone", "field_sweep"] or _slots.visible or _live_sleep_pending:
		return
	if _layout_kind == "field_sweep":
		_confirm_field_sweep()
		return
	if not _pending_ending.is_empty():
		_apply_sweeper_preview({"phase": &"stale"})
		_show_feedback("请先保存星球恢复记录，再确认作业区")
		return
	match StringName(_sweeper_preview.get("phase", &"")):
		&"local_ready":
			_pending_layout = {"type": "device", "payload": {
				"id": _layout_value, "action": "assign_region", "region": _sweeper_preview.region}}
			_confirm_layout()
			if _hud.is_zone_atlas_open():
				_apply_sweeper_preview({"phase": &"stale"})
		&"ready":
			var payload: Dictionary = _sweeper_preview.get("payload", {})
			if payload.is_empty():
				_apply_sweeper_preview({"phase": &"stale"})
				return
			_urgent_frame = true
			var result := SaveManager.commit_sweeper_dispatch(sim, payload)
			if result.ok:
				_save_timer = -1.0
				_cancel_overlay()
				_open_workshop(7)
				_dispatch_events(result.events)
				_workshop.notice = "派遣已保存 · 在途"
				_hud.refresh(sim.query())
				_refresh_workshop()
				_play_sfx("unload")
			elif result.code in [&"pending_finalize", &"restore_required"]:
				_save_timer = -1.0
				_cancel_overlay()
				_slots.open_resume_conflict("清扫机派遣存档需恢复，请在存档界面处理")
			else:
				_apply_sweeper_preview({"phase": &"stale"})
				_show_feedback("请先正常保存一次，再重新选择路线" if result.code == &"dispatch_main_required" \
					else ("保存失败，未派出清扫机" if result.code == &"write_failed" else "派遣条件有变化，请重选地形"))
				_play_sfx("deny")


## 野外派工和普通派遣是两张独立的报价。过期、换槽、身份或格式变化均须重新确认。
func _field_sweep_identity(capability: Dictionary) -> Dictionary:
	if not is_same(capability.get("ok"), true) or not capability.get("slot") is int \
			or not capability.get("source_generation") is int or not capability.get("schema") is int \
			or not capability.get("requires_upgrade") is bool or not is_same(capability.get("target_schema"), 45):
		return {}
	var slot: int = capability.slot
	var schema: int = capability.schema
	var protocol = capability.get("field_protocol")
	var cross_allowed = capability.get("cross_allowed")
	if slot < 1 or slot > SaveManager.SLOT_COUNT or schema < 42 or schema > 45 \
			or capability.source_generation < 0 or capability.requires_upgrade != (schema < 45) \
			or not protocol is int or (schema < 45 and protocol != 0) \
			or (schema == 45 and protocol not in [2, 3]) or not cross_allowed is bool \
			or (cross_allowed and protocol == 2):
		return {}
	return {"slot": slot, "schema": schema, "requires_upgrade": capability.requires_upgrade,
		"generation": capability.source_generation, "session": sim.get_instance_id(),
		"region": sim.state.level_id, "protocol": protocol, "cross_allowed": cross_allowed}


func _field_storage_note(code: StringName) -> String:
	match code:
		&"runtime_unavailable": return "这个版本尚未启用整区野外清扫"
		&"field_main_required": return "请先正常保存，再启用整区野外清扫"
		&"stale_source": return "活动存档已变，请重新预览"
		&"quote_changed", &"invalid_command": return "派工报价已失效，请重新预览"
		&"cross_unavailable": return "当前存档只能安排本区野外清扫"
		&"destination_unavailable": return "目标处理场已不可用，请重新选择"
		&"write_failed": return "保存失败，未启用野外清扫"
		_: return "当前存档不能启用，请检查存档"


func _begin_field_sweep_preview(id: int) -> void:
	if _geo == null or not _geo.district(id).has_area():
		_reject_field_sweep("请选择地图中的地形")
		return
	var capability := SaveManager.field_sweep_capability(sim)
	_field_sweep_source = _field_sweep_identity(capability)
	if _field_sweep_source.is_empty():
		_reject_field_sweep(_field_storage_note(capability.get("code", &"invalid_command")))
		return
	if id == _field_sweep_source.region:
		_apply_field_sweep_preview(sim.begin_field_sweep_quote(str(_layout_value)))
	elif not _field_sweep_source.cross_allowed:
		_reject_field_sweep(_field_storage_note(&"cross_unavailable"))
	else:
		_apply_field_sweep_preview(sim.begin_field_sweep_region_quote(str(_layout_value), id))


func _reject_field_sweep(detail: String) -> void:
	_sweeper_preview = {}
	sim.cancel_field_sweep_quote()
	if not _hud.set_zone_atlas_preview(_sweeper_request, &"field_unavailable", PackedVector2Array(), detail):
		_clear_sweeper_quote()


func _field_sweep_offer_label(result: Dictionary) -> String:
	if is_same(result.get("cross_region"), true):
		if is_same(result.get("paused"), true) or is_same(result.get("detail"), &"paused"):
			return "同一台清扫机沿陆路出发 · 到站保持暂停"
		return "同一台清扫机沿陆路出发 · 到站后清扫野外"
	if is_same(result.get("docking"), true):
		return "已核对首段野外路线 · 确认后先回本区处理场"
	return "已核对首段往返路线 · 仅限本区"


func _apply_field_sweep_preview(result: Dictionary) -> void:
	if _sweeper_request <= 0 or _layout_kind != "field_sweep" \
			or not _hud.is_zone_atlas_open() or result == _sweeper_preview:
		return
	var phase := StringName(result.get("phase", &"disabled"))
	var remote := _hud.zone_atlas_region() != sim.state.level_id
	if phase == &"ready":
		var payload = result.get("payload")
		var deadline = result.get("confirm_by")
		var route = result.get("route")
		if _field_sweep_source.is_empty() or not is_same(result.get("region"), _hud.zone_atlas_region()) \
				or not payload is Dictionary or not payload.get("quote_id") is String \
				or payload.quote_id.is_empty() or not deadline is int or deadline <= Time.get_ticks_usec() \
				or not result.get("docking", false) is bool \
				or not is_same(result.get("cross_region", false), remote) \
				or (remote and (not _field_sweep_source.cross_allowed or result.get("docking", false))) \
				or not route is PackedVector2Array or route.size() < 2:
			_reject_field_sweep("路线报价已失效，请重新预览")
			return
		var receipt := "%d 号存档 · 先单独备份原档，再升级到 v45" % _field_sweep_source.slot \
				if _field_sweep_source.requires_upgrade else "%d 号存档 · 保留 v45" % _field_sweep_source.slot
		var preview_phase := &"field_dispatch_ready" if remote else &"field_ready"
		if _hud.set_zone_atlas_preview(_sweeper_request, preview_phase, route,
				_field_sweep_offer_label(result), receipt):
			_sweeper_preview = result
		else:
			_reject_field_sweep("路线报价已失效，请重新预览")
		return
	var messages := {
		&"pending": "正在核对通往目标处理场的陆路" if remote else "正在核对野外可走陆路",
		&"budget": "路线未能算完，请重试",
		&"no_route": "未找到通往目标处理场的合法陆路" if remote else "未找到可达野外废品的陆路",
		&"unvisited": "请先到访该地形的处理场",
		&"no_work": "没有可安排的野外垃圾",
		&"unavailable": "目标处理场或地图尚未就绪" if remote else "野外地形或设备暂未就绪",
		&"disabled": "当前不可安排跨区野外清扫" if remote else "当前不可安排本区野外清扫",
		&"busy": "请等清扫机驻留、空舱并结束当前作业",
		&"stale": "派工条件已变，请重新预览",
	}
	var detail: String = messages.get(phase, "当前无法安排整区野外清扫")
	if result.get("detail") == &"destination_unavailable":
		detail = _field_storage_note(&"destination_unavailable")
	if phase == &"busy" and result.get("detail") == &"fleet_limit":
		detail = "在途清扫机已达上限，请稍后再派"
	if phase in [&"pending", &"no_work", &"unvisited", &"no_route", &"budget"]:
		if _hud.set_zone_atlas_preview(_sweeper_request,
				&"field_no_work" if phase == &"no_work" else phase, PackedVector2Array(), detail):
			_sweeper_preview = result
		else:
			_clear_sweeper_quote()
	else:
		_reject_field_sweep(detail)


func _confirm_field_sweep() -> void:
	if _sweeper_preview.get("phase") != &"ready":
		return
	if not _pending_ending.is_empty():
		_reject_field_sweep("请先保存星球恢复记录，再确认野外清扫")
		return
	var capability := SaveManager.field_sweep_capability(sim)
	var current := _field_sweep_identity(capability)
	if current != _field_sweep_source or current.is_empty() \
			or _sweeper_preview.confirm_by <= Time.get_ticks_usec() \
			or _sweeper_preview.region != _hud.zone_atlas_region() \
			or not is_same(_sweeper_preview.get("cross_region", false), _sweeper_preview.region != current.region) \
			or (_sweeper_preview.region != current.region and not current.cross_allowed):
		_reject_field_sweep(_field_storage_note(capability.get("code", &"stale_source"))
				if current.is_empty() else "存档或报价已变，请重新预览")
		return
	_urgent_frame = true
	var docking := is_same(_sweeper_preview.get("docking"), true)
	var remote := is_same(_sweeper_preview.get("cross_region"), true)
	var result := SaveManager.commit_field_sweep(sim, _sweeper_preview.payload)
	if result.ok:
		_save_timer = -1.0
		_cancel_overlay()
		_open_workshop(7)
		_dispatch_events(result.events)
		_workshop.notice = "跨区野外派工已保存" if remote else ("派工已保存 · 回站接单" if docking else "野外清扫已启用")
		_hud.refresh(sim.query())
		_refresh_workshop()
		_play_sfx("unload")
	elif result.code in [&"pending_finalize", &"restore_required"]:
		_save_timer = -1.0
		_cancel_overlay()
		_slots.open_resume_conflict("野外清扫存档需恢复，请在存档界面处理")
	else:
		_reject_field_sweep(_field_storage_note(result.code))
		_play_sfx("deny")


func _zone_map_closed() -> void:
	if _layout_kind in ["zone", "field_sweep"]:
		_cancel_overlay()
		_open_workshop(7)


## 只有玩家主动打开地图才暂停驾驶。预览只读，不登记到访。
func _open_region_select() -> void:
	if _hud == null or _slots.visible or _placing or _workshop.visible or _workshop.planet.first \
			or _hud.is_region_open():
		return
	var started := Time.get_ticks_usec()
	var levels := ConfigLoader.load_level_list()
	if levels.is_empty():
		return
	_joystick.release_all()
	sim.reset_move_input()
	_stream.cancel(sim)
	var atlas := sim.query({"kind": &"atlas"})
	var waypoints: Dictionary = atlas.waypoints if atlas.has("waypoints") else sim.query({"kind": &"waypoints"})
	var visited: Dictionary = atlas.visited if atlas.has("visited") else sim.query({"kind": &"visited"})
	_hud.set_atlas_data(atlas)
	_hud.open_region_select(levels, _level_index, waypoints, visited, _mini_cache)
	if _sample_frames:
		_end_atlas_sample(false)
		_atlas_opens += 1
		_atlas_open_usec = started
		RenderingServer.frame_post_draw.connect(_atlas_drawn)
	_play_sfx("unload")
	_vibrate(40)


## 事件到首个可操作地图提交。此处不是 Android Surface 实际呈现的时间戳。
func _atlas_drawn() -> void:
	if not is_instance_valid(_hud) or not _hud.is_region_open():
		_end_atlas_sample(false)
	elif _hud.atlas_interactive():
		_end_atlas_sample(true)


func _end_atlas_sample(interactive: bool) -> void:
	if _atlas_open_usec < 0:
		return
	if RenderingServer.frame_post_draw.is_connected(_atlas_drawn):
		RenderingServer.frame_post_draw.disconnect(_atlas_drawn)
	if _telemetry != null:
		_telemetry.log_event("atlas_frame", {"open": _atlas_opens, "start_usec": _atlas_open_usec,
			"elapsed_usec": Time.get_ticks_usec() - _atlas_open_usec, "interactive": interactive})
	_atlas_open_usec = -1


func _on_route_requested(goal: int, to_dock: bool) -> void:
	if not _hud.is_region_open():
		return
	_hud.close_region_select()
	_destination = goal
	_to_dock = to_dock
	_update_route(true)
	if _destination:
		_hud.kelp = {}
		_hud.survey = {}
		_hud.dismiss_guide()
		_show_feedback("沿金线返回西岸水域站" if _to_dock else "沿金线前往目标处理场")


func _on_route_cancelled() -> void:
	_hud.close_region_select()
	_clear_route()
	_show_feedback("已取消路线")


func _clear_route() -> void:
	_to_dock = false
	_destination = 0
	_world_view.navigation = []
	_hud.set_route(0, false, [], [])
	_world_view.queue_redraw()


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


## 只消耗模拟提供的路线。携货/空舱、沿途拾取或换区都不是取消条件。
func _update_route(force := false, current: Dictionary = {}) -> void:
	if _destination == 0:
		return
	if current.is_empty():
		current = _status
	var cell := Vector2i(current.position.floor())
	# 从格线进入交料范围时也要确认到达，不等下一个格心。
	var near: bool = current.level_id == _destination and _hud.near_target(_to_dock)
	if not force and not near and cell == _last_cell:
		return
	_last_cell = cell
	var path := _world_view.navigation
	if not force and not near and path.size() > 1:
		# 走上下一段才移去上一格；贴礁时保留本格格心，偏离才向模拟重查。
		if Vector2i(path[1].floor()) == cell:
			path.pop_front()
			return
		if Vector2i(path.front().floor()) == cell:
			return
	var request := {"kind": &"water_route"} if _to_dock else {"kind": &"directions", "id": _destination}
	var data := sim.query(request)
	if data.is_empty() or data.get("blocked", false) or data.get("goal") != _destination:
		var message := "无法返航，请检查装备与航道" if _to_dock else "路线不可达，请检查地形与装备"
		_show_feedback(str(data.get("reason", message)))
		_clear_route()
		return
	if data.get("arrived", false):
		_show_feedback("已抵达西岸水域站" if _to_dock else "已抵达处理场")
		_clear_route()
		return
	_world_view.navigation = data.path
	_hud.set_route(_destination, _to_dock, data.hops, _world_view.navigation)


## 权威状态已变：连刚隐藏的回望副本也失效，只复用解绑后的空壳。
func _retire_preview(id: int) -> void:
	_stream.invalidate(id)
	if id == _neighbor_id and _neighbor != null:
		_clear_neighbor()
	elif _centers.has(id):
		_stream.recycle(_centers[id])
		_centers.erase(id)


func _clear_neighbor() -> void:
	_stream.cancel(sim)
	for id in _centers.keys():
		_retire_preview(id)
	_stream.clear()
	_preview_power.clear()
	_power_current = false
	_field_bounds = Rect2()
	if _neighbor != null:
		_neighbor.hide()
		_neighbor.queue_free()
		_neighbor = null
	_neighbor_id = 0
	_neighbor_config = {}


## 只接收模拟提供的独立投影。旧图允许延后生成装饰，新图按可见矩形校验。
func _preview_center(id: int, offset: Vector2, region := Rect2()) -> WorldView:
	if _geo != null:
		var cached := _stream.take(id)
		if cached != null:
			cached.position = offset
			cached.show()
			return cached
	_urgent_frame = true
	var request := {"kind": &"neighbor", "id": id, "render_only": true, "page_terrain": true}
	if region.has_area():
		request.region = region
	var started := Time.get_ticks_usec()
	var preview := sim.query(request)
	if _sample_frames:
		_telemetry.record_duration("preview", Time.get_ticks_usec() - started)
	if preview.is_empty():
		return null
	started = Time.get_ticks_usec()
	var node := _stream.acquire(self)
	node.hud = _hud
	node.position = offset
	if _geo == null:
		_neighbor_config = preview.config
	node.setup(preview.get("simulation"), preview.config, preview.get("virgin"))
	if _geo != null:
		node.bind_globe(_geo)
	# 电站启停/建设、选档与快移作废缓存；只存显示字段，不持有电网和库存。
	if not _power_current:
		for site in sim.query({"kind": &"power"}).sites:
			if site.has("position"):
				_preview_power[site.level_id] = {"position": site.position, "enabled": site.enabled}
		_power_current = true
	node.preview_solar = _preview_power.get(id, {})
	node.show()
	if _sample_frames:
		_telemetry.record_duration("preview_view", Time.get_ticks_usec() - started)
	return node


func _update_fleet(node: WorldView, id: int) -> void:
	if node == null:
		return
	# 邻景模拟是入镜时的静态副本，不能据其空机队跳过在途交接，也不能沿用旧帧。
	if node.sim == null:
		node.preview_fleet = []
		return
	var fleet := sim.query({"kind": &"neighbor_fleet", "id": id})
	var devices: Array = fleet.devices
	node.preview_fleet = devices if devices.is_empty() \
		else WorldView.hide_moving_sweeper_ids(devices, sim.field_sweeper_markers())
	if id == 1:
		node.preview_skimmer = fleet.get("skimmer", {})
		node.preview_taken = fleet.get("taken", {})


## 视口差分只回收离开的中心。当前活动地表永远由 _world_view 提供。
func _sync_centers(active: int, bounds: Rect2) -> void:
	var now := Time.get_ticks_usec()
	_stream.expire(now)
	var visible := {}
	for entry in _geo.visible_centers(active, bounds):
		if entry.id != active:
			visible[entry.id] = Vector2(entry.offset) * WorldView.TILE
	for id in _centers.keys():
		if not visible.has(id):
			# 驻留生产的在制、装车和倒计时可能没有独立事件。已访地只留解绑空壳，
			# 不把冻结的货运/仓储标记带到下次入镜。未访地没有驻留生产，才可热回望。
			if sim.query({"kind": &"visited"}).has(id):
				_stream.recycle(_centers[id])
			else:
				_stream.park(id, _centers[id], now)
			_centers.erase(id)
	for id in visible:
		var node: WorldView = _centers.get(id)
		if node == null:
			node = _preview_center(id, visible[id], bounds)
			if node == null:
				_stream.missing += 1
				continue
			_centers[id] = node
		node.position = visible[id]
		_update_fleet(node, id)


## 野外件只走一次主视图查询；缓存覆盖雷达与视口，拾取事件立即作废。
func _stream_field(player: Vector2, bounds: Rect2) -> void:
	var half := float(GameHud.RADAR + Geo.PAGE) * 0.5
	var covered := bounds.merge(Rect2(player - Vector2.ONE * half, Vector2.ONE * (half * 2.0)))
	if _field_bounds.encloses(covered):
		return
	_field_bounds = covered.grow(Geo.PAGE)
	var started := Time.get_ticks_usec()
	var data := sim.query({"kind": &"field_items", "region": _field_bounds})
	_world_view.field_items = data.get("items", [])
	_hud.field_items = _world_view.field_items
	_world_view.field_landmarks = data.get("landmarks", [])
	if _sample_frames:
		_telemetry.record_duration("field_query", Time.get_ticks_usec() - started)


func _stream_globe(player: Vector2) -> void:
	var focus := _camera.get_screen_center_position() / WorldView.TILE
	var extent := get_viewport_rect().size / _camera.zoom / WorldView.TILE
	var bounds := Rect2(focus - extent * 0.5, extent).grow(4.0)
	var active := _level_index + 1
	var started := Time.get_ticks_usec()
	_sync_centers(active, bounds)
	if _sample_frames:
		_telemetry.record_duration("centers", Time.get_ticks_usec() - started)
	_stream_field(player, bounds)
	started = Time.get_ticks_usec()
	_world_view.stream_pages(_geo, active, bounds)
	if not _placing:
		_stream.request(active, bounds, _joystick.drive_vector())
	if _sample_frames:
		_telemetry.record_duration("visible_pages", Time.get_ticks_usec() - started)


## 旧图沿整条边界预览相邻地貌。四角的山丘限制视野，避免露出未加载的斜对角。
func _stream_neighbor(pos: Vector2) -> void:
	var id := 0
	var normal := Vector2.ZERO
	var half := get_viewport_rect().size * 0.5 / _camera.zoom
	var nearest := INF
	if pos.x >= 0:
		for side in _hud.roads:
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
			_neighbor = _preview_center(id, normal * WORLD_PIXELS)
			if _neighbor != null:
				_neighbor_id = id
	_update_fleet(_neighbor, _neighbor_id)
	var extension := normal * half if _neighbor != null else Vector2.ZERO
	var west := -WorldState.Water.WIDTH * 16 if sim.state.water.active and normal.y == 0 else 0
	_camera.limit_left = mini(west, floori(extension.x))
	_camera.limit_top = mini(0, floori(extension.y))
	_camera.limit_right = int(WORLD_PIXELS.x) + maxi(0, ceili(extension.x))
	_camera.limit_bottom = int(WORLD_PIXELS.y) + maxi(0, ceili(extension.y))


func _update_camera(snap: bool) -> void:
	var current := _status
	var position_tiles: Vector2 = current.position
	if _geo == null:
		_stream_neighbor(position_tiles)
	else:
		# 经线可绕行；南北视野只在真实两极收住。
		var offset := _geo.anchor(_level_index + 1)
		_camera.limit_left = -_geo.world_size.x * int(WorldView.TILE)
		_camera.limit_right = -_camera.limit_left
		_camera.limit_top = -offset.y * int(WorldView.TILE)
		_camera.limit_bottom = (_geo.world_size.y - offset.y) * int(WorldView.TILE)
	_update_route(snap, current)
	var target := position_tiles * WorldView.TILE
	if snap:
		_camera.position = target
		_camera.reset_smoothing()
	else:
		# 缓动跟随：相机按指数衰减追机器人，而不是每帧硬贴上去。
		# 游戏逻辑每秒只走 30 步，硬跟随会把每一步的顿挫原样放大到画面上。
		var weight: float = 1.0 - exp(-CAMERA_EASE * get_process_delta_time())
		_camera.position = _camera.position.lerp(target, weight)
	_camera.force_update_scroll()
	if _geo != null:
		_stream_globe(position_tiles)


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
	elif _hud.is_region_open():
		return  # 地图只接收 _input 转发的完整手势，不能按按下事件命中旧控件。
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
		var solar := _world_view.solar_site()
		if solar.has("position") and WorldView.solar_rect(solar.position).has_point(world):
			_workshop.power.return_to_grid(self)
			return
		for f in scene.facilities:
			var base: Vector2 = f.position * WorldView.TILE
			if WorldView.bench_rect(base).has_point(world) or _world_view.bench_hit(base).has_point(world):
				_open_workshop(1)
				return
			if WorldView.plant_rect(base).grow_side(SIDE_BOTTOM, 8.0).has_point(world):
				_open_workshop(0)
				return
		if _joystick.accepts_press(local):
			_joystick.press(local, index)


func _input(event: InputEvent) -> void:
	_handle_game_input(event, OS.has_feature("android"))


func _handle_game_input(event: InputEvent, android: bool) -> void:
	if not _has_focus or _app_paused or _live_sleep_pending:
		return
	# Android sends a companion key event as well as WM_GO_BACK_REQUEST.
	# Leave the hardware press to the notification, without clearing its timer.
	if android and event is InputEventKey and (event.keycode == KEY_BACK or event.physical_keycode == KEY_BACK):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event.is_pressed():
		_system_back_exit_deadline_msec = -1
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
		_back_from_live_play()
		return
	if _hud.is_zone_atlas_open() or (_hud.is_region_open() and not _placing and not _workshop.visible):
		# 也转发安全区外的松手和系统 cancel。打开地图的旧触点没有对应按下，不参与点选。
		if event is InputEventScreenTouch or event is InputEventScreenDrag or event is InputEventMouse:
			_hud.atlas_input(event, _ui_point(event.get("position")))
			get_viewport().set_input_as_handled()
		elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
			if _hud.is_zone_atlas_open():
				_zone_map_closed()
			else:
				_hud.close_region_select()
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
			elif key.keycode == KEY_M and _hud != null:
				_open_region_select()


## 地图的可用按钮仅作提示，最终资格与安全落点必须由模拟重新判定。
func _on_travel_requested(goal: int) -> void:
	if not _hud.is_region_open():
		return
	_hud.close_region_select()
	var result := sim.submit({"type": &"fast_travel", "payload": {"id": goal}})
	if not result.ok:
		_show_feedback(_code_to_text(str(result.code)))
		_play_sfx("deny")
		return
	_dispatch_events(result.events)


func _arrive_by_travel() -> void:
	_clear_route()
	_clear_neighbor()
	var current := _status
	_bind_current_land(current)
	_world_view.setup(sim, _view_config)
	_hud.refresh(sim.query())
	_autotest_initial = current.waste_remaining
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
	_hud.set_geography(_geo, _level_index + 1)
	if _geo != null:
		return
	if _mini_cache.has(_level_index):
		_hud.set_terrain_minimap(_mini_cache[_level_index])
		return
	var water := sim.state.water
	var src_h := water.row_count()
	if src_h == 0:
		_hud.set_terrain_minimap([])
		return
	var src_w := water.row_width()
	var target := 32
	var grid: Array = []
	for gy in range(target):
		var line: Array = []
		# 只保留当前一组源行，不经地表页或兼容整图；每个色块仍按原 y、x 顺序累加。
		var y0: int = int(float(gy) * float(src_h) / float(target))
		var y1: int = mini_i(int(float(gy + 1) * float(src_h) / float(target)), src_h)
		var strip: Array[String] = []
		for y in range(y0, y1):
			strip.append(water.surface_line(y))
		for gx in range(target):
			var x0: int = int(float(gx) * float(src_w) / float(target))
			var x1: int = mini_i(int(float(gx + 1) * float(src_w) / float(target)), src_w)
			var counts: Dictionary = {}
			var total := 0
			for src in strip:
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
## via: start 启动 / menu 快移 / road 驾驶穿越。
func _announce_region(via: String = "menu") -> void:
	if _hud == null:
		return
	_hud.survey = {}
	_hud.kelp = {}
	var name_cn := str(_view_config.get("level_name", ""))
	# 只在选档时复制目录标签。驶入只需要网格和名称，不拼装不会弹出的详情。
	if _region_labels.is_empty():
		for row in ConfigLoader.load_level_list():
			_region_labels.append({"grid": Vector2i(row.grid_x, row.grid_y), "biome": row.biome})
	var label: Dictionary = {}
	if _level_index >= 0 and _level_index < _region_labels.size():
		label = _region_labels[_level_index]
	if _telemetry != null:
		var grid: Vector2i = label.get("grid", Vector2i.ZERO)
		_telemetry.region_enter(_level_index + 1, name_cn, grid, via, _last_region)
		_last_region = _level_index + 1
		_region_enter_ms = Time.get_ticks_msec()
		_region_collects = 0
	if via == "road":
		# 来回贴边不打断导航、拾取或通行失败的提示。地名常驻在右上角。
		var now := Time.get_ticks_msec()
		if _feedback_timer <= 0.0 and now >= int(_announced_roads.get(_level_index, 0)):
			_show_feedback("驶入 " + name_cn)
		_announced_roads[_level_index] = now + 12000
		return
	var current := _status
	var biome := str(label.get("biome", ""))
	var weather := str(_view_config.get("weather", "clear"))
	var biome_cn: String = str(BIOME_NAMES.get(biome, ""))
	var weather_cn: String = str(WEATHER_NAMES.get(weather, ""))
	var parts: Array = []
	if not biome_cn.is_empty():
		parts.append(biome_cn)
	if not weather_cn.is_empty():
		parts.append(weather_cn + "天")
	if not current.center_visited:
		parts.append("未访中心 · 地图可引路")
	elif current.waste_remaining == 0:
		parts.append("中心已清" if _geo != null else "陆地原废已清")
	else:
		parts.append(("中心余 %d 件" if _geo != null else "残 %d 件") % current.waste_remaining)
		var restored := float(current.restoration)
		if restored > 0.01:
			parts.append("已清理 %d%%" % floori(restored * 100.0))
	# 只有新手真正进入现场时短暂替换提示栏；不弹窗、不抢输入、结算时不播。
	var tint: Color = WEATHER_TINTS.get(weather, Color(0.94, 0.97, 1.0))
	if via == "start" and _level_index == 0 and not _slots.visible and _restored_archive.is_empty():
		var guide := sim.query({"kind": "guide"})
		if guide.get("guide_enabled", false) and not guide.earned.has("cargo_unloaded"):
			var hint := "回场卸货" if current.used > 0 else "左下摇杆"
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


func _on_water_layer_requested(diving: bool) -> void:
	# 切换作业层不释放主触点，不修改移动向量，失败保留原层及路线。
	var result := sim.submit({"type": &"water_layer", "payload": {"diving": diving}})
	if not result.ok:
		_show_feedback(_code_to_text(str(result.code)))
		_play_sfx("deny")
		return
	_dispatch_events(result.events)
	_hud.refresh(sim.query())
	_update_route(true)


func _on_unload_requested() -> void:
	var view := sim.query({"kind": &"collection"})
	var target_id := ""
	for row in view.get("facilities", []):
		var f: Dictionary = row
		if bool(f.get("within_unload_range", false)):
			target_id = str(f.get("id", ""))
			break
	if view.water.near and (target_id.is_empty() or view.water.wet_count > 0):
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
	if result.ok:
		_dispatch_events(result.events)
		_schedule_save(0.05)
		return
	if target_id == WorldState.Water.WET and result.code == &"no_accepted_items":
		_show_feedback("水域站不收普通货，请送普通场")
	elif target_id == WorldState.Water.WET and result.code == &"output_full":
		_show_feedback("水域站仓位不足 · 余货已留舱")
	else:
		_show_feedback(_code_to_text(str(result.code)))
	_play_sfx("deny")
	_vibrate(40)


func _code_to_text(code: String) -> String:
	match code:
		"center_unvisited": return "尚未到访本地中心 · 地图可引路"
		"already_in_layer": return "已在该水层"
		"needs_dive": return "请先在工坊安装潜水模块"
		"not_divable": return "此处无法下潜，请驶入深水"
		"level_locked": return "先驾驶到访，之后可快移"
		"landing_blocked": return "落点受阻，请改用引路"
		"invalid_save": return "地点记录异常，已保留原位置"
		"freight_target": return "请选择已到访的其他基地"
		"freight_depot": return "请先在发货区接通物流仓"
		"freight_conflict": return "同一基地不能同时收货和发货"
		"wet_only": return "水域货留舱 · 地图→回水域站"
		"module_order": return "请先安装浮航模块，已装模块无需再造"
		"plan_in_use": return "请停机并等待当前批次完成"
		"invalid_name": return "请输入一至十个字"
		"no_sample": return "请先手动制造成品"
		"different_product": return "只能用同种成品更新图纸"
		"library_full": return "图纸或版本数量已满"
		"quote_changed": return "路线已变化，请重新预览"
		"depot_busy": return "货运占用 · 先停发并等末包送达"
		"invalid_payload": return "请求已失效，请重新选择"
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


func _back_from_live_play() -> void:
	if _hud == null:
		return
	if _hud.is_region_open() or _placing or _workshop.visible:
		_exit_overlay()
	else:
		_open_slots()


func _exit_overlay() -> void:
	if _hud.is_zone_atlas_open():
		_zone_map_closed()
	elif _layout_kind == "solar":
		_workshop.power.return_to_grid(self)
	elif _layout_kind == "field_station":
		_open_field_station()
	elif _layout_kind == "auxiliary":
		_open_auxiliary(_layout_value)
	elif _layout_kind in ["sorting", "sorting_view"]:
		_open_sorting(_layout_value)
	elif not _placing and not _workshop.visible and _hud.is_region_open():
		_hud.atlas_back()
	else:
		_cancel_overlay()


func _cancel_overlay() -> void:
	if _sweeper_request >= 0 or _hud.is_zone_atlas_open():
		_clear_sweeper_quote()
	if _hud.site_enabled:
		_hud.close_site_map()
		_joystick.show()
	if _site_camera.is_finite():
		_camera.position = _site_camera
		_site_camera = Vector2.INF
		_camera.force_update_scroll()
		_stream_globe(_status.position)
	if _layout_kind in ["solar", "field_station", "auxiliary", "move_depot", "move_facility", "refinery", "refinery_route", "sorting", "sorting_view"]:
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
	_workshop.cancel_depot_line()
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

## submit() 与 advance_to() 使用同一事件管线；返回本批是否已在过界时刷新了 HUD。
func _dispatch_events(events: Array, live_frame := false) -> bool:
	# advance_to 可能在一帧内跨越多条边，模拟只保留了最后的权威地表。
	# 先一次性平移旧画面，再按事件时序把新出现的特效换算到最终锚点。
	var remaining := Vector2.ZERO
	var crossed: Array[int] = []
	var last := -1
	var source := _level_index + 1
	for i in events.size():
		var row = events[i]
		if row is Dictionary and row.get("type") == &"road_crossed":
			remaining += Vector2(row.payload.local_shift)
			crossed.append(row.payload.level_id)
			last = i
	if last >= 0:
		if _sample_frames:
			_telemetry.record_legs(crossed.size())
		_bind_after_crossing(remaining, crossed)
	for i in events.size():
		var e = events[i]
		if not e is Dictionary:
			continue
		if e.get("type") == &"road_crossed":
			remaining -= Vector2(e.payload.local_shift)
			source = e.payload.level_id
			if i == last:
				_announce_region("road")
		# 手工回执、离线候选及恢复不会开启本次现场动画。
		if live_frame and e.get("type") == &"batch_completed":
			_recycle_flash(e, source)
		_on_sim_event(e, remaining, source)
	return last >= 0


func _recycle_flash(event: Dictionary, source: int) -> void:
	var w := sim.state
	if source != w.level_id or source != _level_index + 1 or _world_view == null or _world_view.sim != sim:
		return
	var payload: Dictionary = event.payload
	# 远区也会使用 facility_starter；本地普通处理场的回执没有显式地区。
	if not is_same(payload.get("level_id", source), source):
		return
	var id: String = payload.facility_id
	var station: Dictionary = w.facilities.get(id, {})
	# 只处理普通站，水站是全局共用的，辅助台也有独立实体。
	if not station.is_empty():
		_world_view.flash_recycling(id, station.pos, event.tick)


## 全局路径点已经连续展开。按真实驶入的顺序消去途经地名，不能将回折路径去重。
## 只有沿预定路线且仍在当前/下一格时才保留；偏航或旧图由模拟重算。
func _shift_route(shift: Vector2, crossed: Array[int]) -> bool:
	if _destination == 0:
		return true
	if _geo == null or crossed.is_empty() or _hud.hops.size() < crossed.size():
		return false
	for index in crossed.size():
		if _hud.hops[index] != crossed[index]:
			return false
	var path := _world_view.navigation
	if path.is_empty():
		return false
	for index in path.size():
		path[index] += shift
	_hud.set_route(_destination, _to_dock, _hud.hops.slice(crossed.size()), path)
	_last_cell = Vector2i(2147483647, 2147483647)
	return true


func _bind_after_crossing(shift: Vector2, crossed: Array[int] = []) -> void:
	_urgent_frame = true
	var started := Time.get_ticks_usec()
	_camera.position += shift * WorldView.TILE
	var current := _status
	if _geo == null:
		_clear_neighbor()
	else:
		for id in crossed:
			_retire_preview(id)
		if crossed.is_empty():
			_retire_preview(current.level_id)
		_field_bounds = Rect2()
		for node in _centers.values():
			node.position += shift * WorldView.TILE
	_bind_current_land(current)
	_world_view.setup(sim, _view_config, null, shift, true)
	if _sample_frames:
		_telemetry.record_duration("arrival_view", Time.get_ticks_usec() - started)
	_hud.refresh(sim.query({"kind": &"collection"}))
	_update_route(not _shift_route(shift, crossed), current)
	_push_minimap_terrain()


func _on_sim_event(event: Dictionary, shift_tail := Vector2.ZERO, source := 0) -> void:
	var type := str(event.get("type", ""))
	if _hud != null:
		match type:
			"waste_collected":
				_hud.offer_tutorial_hint(&"collected")
			"cargo_unloaded":
				_hud.offer_tutorial_hint(&"unloaded")
			"device_crafted":
				_hud.offer_tutorial_hint(&"fleet")
			"water_layer_changed":
				_hud.offer_tutorial_hint(&"water")
			"center_visited":
				if event.payload.get("level_id", 0) != 1:
					_hud.offer_tutorial_hint(&"atlas")
	# 驻留生产事件按实际发生地撤销显示副本。不能用当前玩家所在位置猜测异地到货端。
	if type in ["field_station_delivery", "field_station_toggled", "auxiliary_delivery",
			"sorting_sent", "sorting_arrived", "refinery_finished", "refinery_sent", "refinery_arrived",
			"auto_finished", "freight_arrived", "batch_completed", "dispatch_sent", "dispatch_arrived"]:
		var owner_id: int = event.payload.get("level_id", 0)
		if owner_id > 0 and owner_id != _level_index + 1:
			_retire_preview(owner_id)
	match type:
		"fast_traveled":
			_arrive_by_travel()
			_telemetry.log_event(type, event.payload)
		"center_visited":
			if event.payload.level_id == _level_index + 1:
				_show_feedback("已到访 " + str(_view_config.get("level_name", "")))
			_telemetry.log_event(type, event.payload)
			_schedule_save(0.5)
		"road_crossed":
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
		"water_layer_changed":
			_show_feedback("已下潜 · 海床打捞" if event.payload.diving else "已上浮 · 水面作业")
			_telemetry.log_event(type, event.payload)
			_schedule_save(0.1)
		"module_installed":
			_update_route(true)
			_play_sfx("upgrade")
			_workshop.notice = "已装浮航 · 从缓坡下水" if event.payload.gear == WorldState.Water.SURFACE else "已装潜水 · 深水处点下潜"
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
			if type == "skimmer_collected" and _geo == null:
				_retire_preview(1)
			# 设备作业不播放玩家拾取、卸料音效，也不把湿件画进主机货舱。
			_schedule_save(SAVE_DEBOUNCE)
			_telemetry.log_event(type, event.payload)
		"field_station_built":
			_workshop.notice = "集运站已接通 · 支付 %d 币" % event.payload.price
			_play_sfx("upgrade")
		"field_station_moved":
			_workshop.notice = "已迁址 · 支付 %d 币 · %s" % [event.payload.price, "运行中" if event.payload.enabled else "保持停发"]
			_play_sfx("upgrade")
		"field_station_unloaded":
			var count := 0
			for item in event.payload.moved:
				count += int(item.quantity)
			_workshop.notice = "已交 %d 件普通废品" % count
			if sim.query().water.wet_count > 0:
				_workshop.notice = "已交%d件 · 余货送水域站" % count
			_play_sfx("unload")
		"field_station_toggled":
			_workshop.notice = ("%02d 区已恢复发车" if event.payload.enabled else "%02d 区停发 · 在途仍配送") % event.payload.level_id
			_play_sfx("unload")
		"field_station_removed":
			_workshop.notice = "集运站及专线已拆除，不退费"
			_play_sfx("unload")
		"field_station_delivery":
			_schedule_save(1.0)
		"auxiliary_moved":
			_workshop.notice = "辅助台已迁址 · 接线另付"
			_play_sfx("upgrade")
		"auxiliary_retired":
			_workshop.notice = "辅助台已拆除 · 不返套件，不退币料"
			_play_sfx("unload")
			_telemetry.log_event(type, event.payload)
		"auxiliary_built":
			_workshop.notice = "辅助台已建好 · 靠近台口交领"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"refinery_delivery_returned":
			_workshop.notice = "已退回本站箱 %d 树脂 · 断线不退费" % event.payload.materials.bio_resin
			_play_sfx("unload")
			_telemetry.log_event(type, event.payload)
		"refinery_built", "refinery_moved", "refinery_changed", "refinery_collected", "refinery_connected", "refinery_disconnected":
			_workshop.notice = {"refinery_built": "精炼站已建好，默认停机", "refinery_changed": "精炼设置已应用",
				"refinery_moved": "精炼站已迁址 · 接线另付",
				"refinery_collected": "已领取箱内树脂", "refinery_connected": "树脂专线已接通",
				"refinery_disconnected": "已断线，接线费不退"}[type]
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"counter_installed", "counter_removed":
			_workshop.notice = "已扩建贸易柜台" if type == "counter_installed" else "已拆柜，原仓与线路保留"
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
		"kelp_sale_changed":
			_workshop.notice = "海藻自动出售已开启" if event.payload.enabled else "海藻自动出售已关闭"
			_play_sfx("upgrade")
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
		"kit_reclaimed":
			var recovered: int = event.payload.products.get("precision_rotor/0", 0)
			_workshop.notice = "已拆套件 · 普通精密转子 +%d" % recovered
			_play_sfx("unload")
			_telemetry.log_event(type, event.payload)
		"rotor_salvaged":
			_workshop.notice = "已拆转子 · 金属 +%d" % event.payload.materials.metal
			_play_sfx("unload")
			_telemetry.log_event(type, event.payload)
		"workbench_retired":
			_clear_neighbor()
			_workshop.notice = "已拆除改装 · 不返套件"
			_play_sfx("unload")
		"workbench_upgraded":
			_clear_neighbor()
			_workshop.notice = "工作台已升至 II 级 · 新批 %d 步" % event.payload.next_bench_ticks
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"power_changed":
			# 电站可能由异地面板启停。只撤销绘制副本，下一帧按可见区域重取。
			_clear_neighbor()
			if event.payload.get("action") == "retire_biomass":
				_workshop.notice = "机组已报废 · 未返款、返料"
			_play_sfx("upgrade")
			_telemetry.log_event(type, event.payload)
		"automation_changed":
			_play_sfx("upgrade")
			_workshop.notice = "设置已保存"
			_telemetry.log_event(type, event.payload)
		"dispatch_changed":
			if event.payload.has("from_depot"):
				_workshop.notice = "材料专线 仓%d→仓%d · -%d币" % [event.payload.from_depot + 1,
						event.payload.to_depot + 1, event.payload.price]
			else:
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
			elif type == "traded" and data.action == "buy" and data.id == "mall_bearing":
				_workshop.notice = "商城图纸已入库  -%d 币" % data.price
			elif type == "traded" and data.action == "buy" and data.id == "union_bearing":
				_workshop.notice = "同盟轴承已入库  -%d 币" % data.price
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
			if event.payload.get("field", false):
				_field_bounds = Rect2()
			var payload: Dictionary = event.get("payload", {})
			var world_pos: Vector2 = payload.get("position", Vector2.ZERO) + shift_tail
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
				_telemetry.region_collect(source if source else _level_index + 1, str(payload.get("item_id", "")),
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
			var remaining := sim.query()
			var wet: int = remaining.water.wet_count
			if str(event.payload.get("facility_id", "")).begins_with("auxiliary_"):
				_workshop.notice = "已交辅助台 · 水域货留舱" if wet else "普通货已交辅助台"
			elif event.payload.get("facility_id") == WorldState.Water.WET:
				if wet:
					_show_feedback("水域站仓位不足 · 余货已留舱")
				elif remaining.cargo.used_capacity:
					_show_feedback("水域货已交 · 普通货留舱送普通场")
				else:
					_show_feedback("已送入水域站 · 水域页收取")
			elif wet:
				var ordinary_left := false
				for stack in remaining.cargo.stacks:
					if not WorldState.Water.GOODS.has(stack.item_id):
						ordinary_left = true
						break
				_show_feedback("普通场仓位不足 · 水域货另交" if ordinary_left else "普通货已交 · 余货送水域站")
			elif remaining.cargo.used_capacity:
				_show_feedback("普通场仓位不足 · 余货已留舱")
			else:
				_show_feedback("已卸货")
			_play_sfx("unload")
			_vibrate(25)
			_schedule_save(SAVE_DEBOUNCE)
		"device_crafted":
			if _telemetry != null:
				var cp: Dictionary = event.get("payload", {})
				_telemetry.craft(str(cp.get("device_id", "")), cp.cost)
			_show_feedback("清扫机已出厂 · 工坊可查看机队")
			_schedule_save(0.05)
		"sweeper_arrived":
			var level: int = event.payload.get("level_id", _level_index + 1)
			if level != _level_index + 1:
				_retire_preview(level)
			_schedule_save(0.05)
		"device_deposit", "device_collected":
			if event.payload.get("field", false):
				_field_bounds = Rect2()
			var level: int = event.payload.get("level_id", _level_index + 1)
			if type == "device_deposit" and level == _level_index + 1:
				_play_sfx("unload")
			elif level != _level_index + 1:
				# 让权威投影刷新驻地，场景不再修改预览副本的垃圾和污染。
				_retire_preview(level)
			_schedule_save(SAVE_DEBOUNCE)
		"buff_gained":
			var bp: Dictionary = event.get("payload", {})
			var is_bad := bool(bp.get("is_debuff", false))
			var kind := str(bp.get("kind", ""))
			var bdef: Dictionary = _view_config.buff_defs.get(kind, {})
			var bname := str(bdef.get("name", kind))
			var bdesc := str(bdef.get("desc", ""))
			_play_sfx("deny" if is_bad else "pickup")
			_vibrate(35 if is_bad else 15)
			if _world_view != null:
				_world_view.flash_pickup(bp.get("position", Vector2.ZERO) + shift_tail)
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
			var cleared: int = event.payload.level_id
			if cleared != _level_index + 1:
				_telemetry.log_event(type, event.payload)
				_schedule_save(0.05)
				return
			if _telemetry != null:
				_telemetry.region_clear(cleared,
					float(Time.get_ticks_msec() - _region_enter_ms) / 1000.0,
					_region_collects, _status.waste_remaining)
			_hud.show_region_banner(str(_view_config.get("level_name", "")) + (" 中心已清" if _geo != null else " 陆地已清"),
					"从地图查看星球恢复进度", Color(0.62, 0.95, 0.72))
			_play_sfx("unload")
			_vibrate(60)
			_save_game()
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

## Returns a quit request only after a successful save when leaving live play.
## Keeping the request separate lets the regression test drive Android's
## ordering without shutting down the headless test runner.
func _system_back_requests_quit(android: bool, now_msec := -1) -> bool:
	if _live_sleep_pending or not _has_focus or _app_paused:
		return false
	var now := Time.get_ticks_msec() if now_msec < 0 else now_msec
	if android:
		# Some Android back dispatch routes emit two WM callbacks for the same tap.
		# Suppress the duplicate before changing menus or considering an exit.
		if _last_android_back_msec >= 0 and now - _last_android_back_msec < SYSTEM_BACK_COALESCE_MSEC:
			return false
		_last_android_back_msec = now
	if _slots != null and _slots.visible:
		_system_back_exit_deadline_msec = -1
		return not _slots.back()
	if not android or _hud == null or not _status.ready \
			or _hud.is_region_open() or _placing or _workshop.visible:
		_system_back_exit_deadline_msec = -1
		_back_from_live_play()
		return false
	if _system_back_exit_deadline_msec >= now:
		_system_back_exit_deadline_msec = -1
		_joystick.release_all()
		sim.reset_move_input()
		return _save_game()
	_system_back_exit_deadline_msec = now + SYSTEM_BACK_CONFIRM_MSEC
	_show_feedback("再按一次返回桌面")
	return false


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			if _system_back_requests_quit(OS.has_feature("android")):
				get_tree().quit()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			_system_back_exit_deadline_msec = -1
			_last_android_back_msec = -1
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
	if _layout_kind == "solar" or _hud.is_zone_atlas_open():
		_cancel_overlay()
	if _hud.is_region_open():
		_hud.atlas_cancel_input()
	_end_atlas_sample(false)
	_stream.cancel(sim)
	_accumulator = 0.0
	_skip_resume_frame = true
	_joystick.release_all()
	sim.reset_move_input()


func _flush_suspend_metrics() -> void:
	if _sample_frames:
		# 暂停通知不是下一次主循环入口，不能把未走完的区间当作一帧。
		var interrupted := sim.query({"kind": &"arrival_metrics"})
		_telemetry.log_event("stream_suspend", {"at_usec": Time.get_ticks_usec(),
			"stages_usec": interrupted.get("durations", {}), "storage_usec": SaveManager.take_save_metrics()})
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
	if _world_view != null:
		_world_view.clear_recycling_flash()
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
	_end_atlas_sample(false)
	if _sample_frames and _telemetry != null:
		sim.query({"kind": &"arrival_metrics", "enabled": false})
	_stream.cancel(sim)
	for player in _sfx.values():
		player.stop()
		player.stream = null
	_sfx.clear()
	if _telemetry != null:
		_telemetry.finish()
		_telemetry = null
