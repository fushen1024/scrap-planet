class_name GameHud
extends Control

## 收集界面 HUD：货舱、材料、增益状态、小地图、制造与卸载按钮。
## 只读 Simulation 的 query() 视图，点击按钮发命令，不直接改状态。

signal site_focus_requested(cell_center: Vector2)
signal workshop_requested
signal cargo_requested
signal unload_requested
signal craft_requested
signal upgrade_requested(kind: String)
signal route_requested(goal: int, to_dock: bool)
signal route_cancelled
signal zone_region_requested(request: int, region_id: int)
signal zone_confirm_requested(request: int)
signal zone_map_closed
signal water_layer_requested(diving: bool)
signal travel_requested(goal: int)
signal map_requested
signal planet_requested
signal survey_requested
signal kelp_requested
signal slots_requested
signal tutorial_requested(lesson: int)
signal option_requested(index: int)

const Guide := preload("res://scenes/game/tutorial_guide_panel.gd")
var _tutorial_enabled := false
var _tutorial_seen := {}
var _tutorial_hint := &""
var _tutorial_time := 0.0

var feedback_options := [true, true]
var placing := false
var site_enabled := false
var _site_map: ImageTexture
var _site_open := false
var _site_drawn := false
var _site_depots := []
var layout_prompt := ""
var layout_detail := ""
var layout_warning := false
var refinery_path := []
var refinery_right := false
var field_path := false
var layout_confirm_drawn := false
var layout_confirm := "":
	set(value):
		layout_confirm = value
		layout_confirm_drawn = false

## HUD 正文统一字号：12 在 320 宽的画布上偏大，收到 11
const HUD_FONT := 11
## 辅助读数使用较小字号。
const REGION_FONT := 10
const PANEL_ORIGIN := Vector2(4.0, 4.0)
const FILL_OFFSET := Vector2(10.0, 27.0)
const FILL_MAX_WIDTH := 54.0
const FILL_HEIGHT := 3.0
const BUTTON_SIZE := Vector2(30.0, 28.0)
const BUTTON_MARGIN := 4.0
const CRAFT_SIZE := Vector2(66.0, 20.0)
const MINIMAP_SIZE := 54.0
const MINIMAP_MARGIN := 4.0
const CHIP_SIZE := 18.0
const ICON_SIZE := 12.0
const UPGRADE_SIZE := Vector2(32.0, 20.0)
const UPGRADE_GAP := 3.0
const UPGRADE_KINDS := ["capacity", "speed", "magnet"]
const UPGRADE_CHARS := {"capacity": "舱", "speed": "速", "magnet": "磁"}

const MATERIAL_ICONS := {
	"metal": "res://assets/materials/aluminum.png",
	"plastic": "res://assets/materials/plastic.png",
	"organic": "res://assets/materials/bio_mineral.png",
}
const MATERIAL_LABELS := {"metal": "金", "plastic": "塑", "organic": "有"}

var _panel_tex: Texture2D
var _fill_tex: Texture2D
var _fill_full_tex: Texture2D
var _btn_ready: Texture2D
var _btn_blocked: Texture2D
var _font: Font
var _mat_tex: Dictionary = {}
var _buff_icons: Dictionary = {}

var _cargo_ratio := 0.0
var _cargo_used := 0
var _cargo_capacity := 0
var _can_unload := false
var _near_facility := false
var _workshop_label := "工坊"
var _hint := ""
var _feedback := ""

var _restoration := 0.0
var _materials: Dictionary = {}
var _devices := 0
var _can_craft := false
var _waste_remaining := 0
var _waste_initial := 0
var _level_name := ""

var _buff_rows: Array = []
var _upgrades: Dictionary = {}
var _hp := 100
var _hp_flash := 0.0
var _last_hp := 100
var _hp_max := 100
var _temp_capacity := 0
var _craft_cost: Dictionary = {}
var _upgrade_costs: Dictionary = {}
var _pickups: Array = []
var _wastes: Array = []
var _facilities: Array = []
var _auxiliary := {}
var _field_station := {}
var _field_near := false
var _skimmer := {}
var _device_rows: Array = []
var _robot_pos := Vector2.ZERO

## 当前地表的降采样颜色；地图只复用本次会话已经读过的地形。
var _terrain_mini: Array = []
## 埋点面板（Tab 开关）
var _stats_open := false
var _telemetry_ref: Telemetry = null
var _region_open := false
var _region_list: Array = []
var _region_current := 0
var _visited := {}
const Atlas := preload("res://scenes/game/world_atlas.gd")
var _atlas := Atlas.new()
var _atlas_data := {}
const Geo := preload("res://systems/world/world_geography.gd")
const Chart := preload("res://scenes/game/water_chart.gd")
const RADAR := 48
const RADAR_PAGES_PER_FRAME := 3
const RADAR_SLICE_USEC := 1100
var field_items := []
var _geo: Geo
var _anchor_id := 0
var _center_visited := false
var _radar: ImageTexture
var _radar_origin := Vector2i.ZERO
var _radar_job := {}
var _radar_retry_at := 0
## 到达区域提示
var _banner_title := ""
var _banner_guide := false
var _banner_sub := ""
var _banner_color := Color(0.94, 0.97, 1.0)
var _banner_t := -1.0
const BANNER_IN := 0.6
const BANNER_HOLD := 1.8
const BANNER_OUT := 0.9


func _ready() -> void:
	_panel_tex = _load_tex("res://assets/ui/cargo_panel.png")
	_fill_tex = _load_tex("res://assets/ui/cargo_fill.png")
	_fill_full_tex = _load_tex("res://assets/ui/cargo_fill_full.png")
	_btn_ready = _load_tex("res://assets/ui/unload_button_ready.png")
	_btn_blocked = _load_tex("res://assets/ui/unload_button_blocked.png")
	_font = _load_font("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
	for mat_id in MATERIAL_ICONS.keys():
		var tex := _load_tex(str(MATERIAL_ICONS[mat_id]))
		if tex != null:
			_mat_tex[mat_id] = tex
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _load_tex(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res is Texture2D:
		return res as Texture2D
	return null


func _load_font(path: String) -> Font:
	if not ResourceLoader.exists(path):
		push_warning("字体缺失: " + path)
		return null
	var res: Resource = load(path)
	if res is FontFile:
		var ff := res as FontFile
		ff.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		ff.hinting = TextServer.HINTING_NONE
		return ff
	if res is Font:
		return res as Font
	return null


func set_feedback(text: String) -> void:
	_feedback = text
	queue_redraw()


func _process(delta: float) -> void:
	if not _tutorial_hint.is_empty():
		_tutorial_time -= delta
		if _tutorial_time <= 0.0:
			_clear_tutorial_hint()
	if _geo != null and not _region_open and _pump_radar():
		queue_redraw()
	if _region_open and _atlas.pump():
		queue_redraw()
	if _hp_flash > 0.0:
		_hp_flash = maxf(0.0, _hp_flash - delta)
		queue_redraw()
	if _banner_t >= 0.0:
		_banner_t += delta
		if _banner_t > BANNER_IN + BANNER_HOLD + BANNER_OUT:
			_banner_t = -1.0
		queue_redraw()


## 进入区块时播放地名提示：淡入 → 停留 → 淡出
func show_region_banner(title: String, subtitle: String, tint: Color, guide_hint := false) -> void:
	_banner_guide = guide_hint
	_banner_title = title
	_banner_sub = subtitle
	_banner_color = tint
	_banner_t = 0.0
	queue_redraw()


func prepare_tutorial_hints(journal: Dictionary, fresh: bool) -> void:
	_tutorial_seen.clear()
	_clear_tutorial_hint()
	_tutorial_enabled = journal.get("guide_enabled", false)
	var earned: Array = journal.get("earned", [])
	for mapped in [["waste_collected", &"collected"], ["cargo_unloaded", &"unloaded"],
			["device_crafted", &"fleet"]]:
		if earned.has(mapped[0]) or earned.has(StringName(mapped[0])):
			_tutorial_seen[mapped[1]] = true
	if fresh:
		offer_tutorial_hint(&"welcome")


func set_tutorial_hints_enabled(enabled: bool) -> void:
	_tutorial_enabled = enabled
	if not enabled:
		_clear_tutorial_hint()


func offer_tutorial_hint(id: StringName) -> void:
	if not _tutorial_enabled or not Guide.POPUP_HINTS.has(id) or _tutorial_seen.has(id):
		return
	_tutorial_seen[id] = true
	_tutorial_hint = id
	_tutorial_time = 16.0 if id == &"welcome" else 12.0
	queue_redraw()


func _clear_tutorial_hint() -> void:
	_tutorial_hint = &""
	_tutorial_time = 0.0
	queue_redraw()


func tutorial_hint_id() -> StringName:
	return _tutorial_hint


func tutorial_hint_rect() -> Rect2:
	if _tutorial_hint.is_empty() or _region_open or placing or _stats_open:
		return Rect2()
	return Rect2(floorf((size.x - 154.0) * 0.5), 27, 154, 75)


func tutorial_hint_button(learn: bool) -> Rect2:
	var card := tutorial_hint_rect()
	if not card.has_area():
		return Rect2()
	return Rect2(card.position + Vector2(82 if learn else 7, 47), Vector2(65, 23))


func _draw_tutorial_hint() -> void:
	var box := tutorial_hint_rect()
	if not box.has_area() or _font == null:
		return
	var hint: Array = Guide.POPUP_HINTS[_tutorial_hint]
	draw_rect(Rect2(box.position + Vector2(2, 3), box.size), Color("081525bc"))
	draw_rect(box, Color("122c39fa"))
	draw_rect(box, Color("7dbea8"), false, 1.0)
	draw_rect(Rect2(box.position, Vector2(box.size.x, 2)), Color("a3e2bf"))
	draw_string(_font, box.position + Vector2(7, 15), "新手提示 · " + hint[0],
		HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 14.0, 12, Color("acf0ce"))
	for i in range(2):
		draw_string(_font, box.position + Vector2(7, 29 + 12 * i), hint[1 + i],
			HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 14.0, 10, Color("edf9eb"))
	_draw_action(tutorial_hint_button(false), "跳过")
	_draw_action(tutorial_hint_button(true), "看教程", Color("256858"))


func dismiss_guide() -> void:
	if _banner_guide:
		_banner_t = -1.0
		_banner_guide = false
		queue_redraw()


func is_banner_playing() -> bool:
	return _banner_t >= 0.0 and survey.is_empty() and kelp.is_empty()


## 地名提示：居中偏上，底下一道细线，整体不挡操作
func _draw_region_banner() -> void:
	if _banner_guide or not is_banner_playing() or _font == null or _banner_title.is_empty():
		return
	var alpha := 1.0
	if _banner_t < BANNER_IN:
		alpha = _banner_t / BANNER_IN
	elif _banner_t > BANNER_IN + BANNER_HOLD:
		alpha = 1.0 - (_banner_t - BANNER_IN - BANNER_HOLD) / BANNER_OUT
	alpha = clampf(alpha, 0.0, 1.0)
	# 缓出，避免线性淡入显得生硬
	alpha = alpha * alpha * (3.0 - 2.0 * alpha)

	var title_size := 17
	var sub_size := 9
	var tw := _font.get_string_size(_banner_title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	var sw := _font.get_string_size(_banner_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size).x
	var cx := size.x * 0.5
	# 清场提示放在物资栏和小地图之间，避免“原废已清”压住左侧库存。
	var clear_land := _banner_sub.ends_with("陆地原废已清")
	var reserve_hint := _cargo_ratio >= 1.0
	if clear_land or reserve_hint:
		cx = (100.0 + size.x - 62.0) * 0.5
	var top := 57.0 if reserve_hint else (46.0 if clear_land else 32.0)
	var title_baseline := top + 17.0
	var sub_baseline := top + 33.0
	var line_bottom := top + 40.0

	# 背后压一层柔和的暗色，保证在任何地形上都读得清
	var plate_w: float = maxf(maxf(tw, sw) + 40.0, 136.0)
	if clear_land or reserve_hint:
		plate_w = minf(plate_w, size.x - 162.0)
	var plate := Rect2(cx - plate_w * 0.5, top - 7.0, plate_w, line_bottom - top + 14.0)
	draw_rect(plate, Color(0.03, 0.05, 0.08, (0.82 if clear_land else 0.46) * alpha), true)

	# 上下各一道细线，做出"落款"的框
	var line_w := plate_w * 0.62
	draw_line(Vector2(cx - line_w * 0.5, top - 3.0), Vector2(cx + line_w * 0.5, top - 3.0),
		Color(_banner_color.r, _banner_color.g, _banner_color.b, 0.60 * alpha), 1.0)
	draw_line(Vector2(cx - line_w * 0.5, line_bottom), Vector2(cx + line_w * 0.5, line_bottom),
		Color(_banner_color.r, _banner_color.g, _banner_color.b, 0.38 * alpha), 1.0)

	draw_string(_font, Vector2(cx - tw * 0.5, title_baseline), _banner_title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, title_size,
		Color(_banner_color.r, _banner_color.g, _banner_color.b, alpha))
	if not _banner_sub.is_empty():
		draw_string(_font, Vector2(cx - sw * 0.5, sub_baseline), _banner_sub,
			HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size,
			Color(0.74, 0.80, 0.88, 0.96 * alpha))


func set_terrain_minimap(rows: Array) -> void:
	_terrain_mini = rows
	queue_redraw()


var roads := []
var destination := 0
var hops := []
var _water := {}
var _drawn_layer: StringName = &""
var _chart := Chart.new()
var _to_dock := false
var _route_path := []
var kelp := {}
var kelp_mark: Vector2:
	get:
		if kelp.is_empty():
			return Vector2.ZERO
		var pixel: Vector2 = kelp.target * WorldView.TILE
		return get_global_transform_with_canvas().affine_inverse() * (get_viewport().canvas_transform * pixel)
var survey := {}
var survey_mark: Vector2:
	get:
		if survey.is_empty():
			return Vector2.ZERO
		var pixel: Vector2 = survey.target * WorldView.TILE
		return get_global_transform_with_canvas().affine_inverse() * (get_viewport().canvas_transform * pixel)


func set_route(goal: int, to_dock: bool, next_hops: Array, path: Array) -> void:
	destination = goal
	_to_dock = to_dock
	hops = next_hops
	_route_path = path
	queue_redraw()


func near_target(to_dock: bool) -> bool:
	if not to_dock:
		return _near_facility
	return _water.get("near", false) and _water.get("form") == WorldState.Water.LAND


func refresh(view: Dictionary) -> void:
	_center_visited = view.get("center_visited", false)
	roads = view.get("roads", [])
	_water = view.get("water", {})
	_atlas.remember_west(_water)
	var cargo: Dictionary = view.get("cargo", {})
	_cargo_used = int(cargo.get("used_capacity", 0))
	_cargo_capacity = int(cargo.get("capacity", 1))
	_cargo_ratio = 0.0
	if _cargo_capacity > 0:
		_cargo_ratio = clampf(float(_cargo_used) / float(_cargo_capacity), 0.0, 1.0)

	_restoration = float(view.get("restoration", 0.0))
	_waste_remaining = int(view.get("waste_remaining", 0))
	_waste_initial = int(view.get("waste_initial", 0))
	_level_name = str(view.get("level_name", ""))

	_materials = {}
	for row in view.get("materials", []):
		var m: Dictionary = row
		_materials[str(m.get("id", ""))] = int(m.get("quantity", 0))

	_buff_rows = view.get("active_buffs", [])
	_upgrades = view.get("upgrades", {})
	_upgrade_costs = view.get("upgrade_costs", {})
	var new_hp := int(view.get("hp", 100))
	if new_hp < _last_hp:
		_hp_flash = 0.6
	_last_hp = new_hp
	_hp = new_hp
	_hp_max = int(view.get("hp_max", 100))
	_temp_capacity = int(view.get("temp_capacity", 0))
	_craft_cost = view.get("craft_cost", {})
	_pickups = view.get("pickups", [])
	_wastes = view.get("waste", [])
	_facilities = view.get("facilities", [])
	_site_depots = view.get("depots", [])
	_auxiliary = view.get("auxiliary", {})
	_field_station = view.get("field_station", {})
	_skimmer = view.get("skimmer", {})
	_device_rows = view.get("devices", [])
	_devices = _device_rows.size()

	var robot: Dictionary = view.get("robot", {})
	_robot_pos = robot.get("position", Vector2.ZERO)

	_near_facility = false
	for row in _facilities:
		var f: Dictionary = row
		if bool(f.get("within_unload_range", false)):
			_near_facility = true
			break

	var line: Dictionary = view.get("processing", {})
	_workshop_label = "工坊"
	if line.get("blocked", false):
		_workshop_label = "工坊 仓满"
	elif int(line.get("used", 0)) > 0:
		_workshop_label = "工坊 可取"
	elif int(line.get("input", 0)) > 0:
		_workshop_label = "工坊 加工"
	_can_craft = _near_facility && _affordable()
	var aux_near: bool = _auxiliary.get("within_range", false) and not _near_facility and not _water.get("near", false)
	_field_near = _field_station.get("within_range", false) and not _near_facility \
			and not _water.get("near", false) and not aux_near and _water.get("form", WorldState.Water.LAND) == WorldState.Water.LAND
	_can_unload = (_near_facility or _water.get("near", false) or aux_near or _field_near) && _cargo_used > 0

	if _cargo_used <= 0:
		_hint = "货舱空"
		if _geo != null and not _center_visited:
			_hint = "路过此地 · 地图可引路到中心"
		elif _waste_initial > 0 and not _waste_remaining:
			_hint = "中心已清 · 可继续探索" if _geo != null else "陆地已清 · 可继续探索"
	elif _near_facility:
		_hint = "卸货送加工"
	else:
		_hint = "点小地图可导航送货"
	if line.get("blocked", false):
		_hint = "出料仓满 · 工坊领取"
	for side in roads:
		if (side.edge - _robot_pos).dot(Vector2(side.dir)) < 3.0 and _robot_pos.x >= 0:
			_hint = "前方 · " + side.name
	if not _water.is_empty():
		if not _water.hint.is_empty():
			_hint = _water.hint
		elif destination > 0:
			var target := "西岸水域站" if _to_dock else str(_region_list[destination - 1].name)
			_hint = "沿金线前往 " + target
		elif _water.near and _water.form == WorldState.Water.LAND:
			_hint = "水域站 · 点击卸货" if _water.wet_count > 0 else "点水域站查看装备与出料"
		elif _water.wet_count > 0:
			_hint = "普通场不收水域货 · 地图→回水域站" if _near_facility else "水域货%d件 · 地图→回水域站" % _water.wet_count
		elif _water.diving:
			_hint = "海床作业 · 点上浮返回水面"
		elif _water.terrain == WorldState.Water.DEEP:
			_hint = "深水可浮航 · 点下潜打捞" if _water.can_dive else "海床打捞需要潜水模块"
		elif _water.terrain == WorldState.Water.SHOAL:
			_hint = "可涉浅滩 · 履带通行"
		elif _water.form != WorldState.Water.LAND:
			_hint = "浮航中 · 靠岸自动切换履带"
		elif _water.has("tiles"):
			_hint = "沿岸步行 · 浮航模块可下水" if not _water.gear else "沿岸步行 · 入水自动浮航"
		elif _water.home and _cargo_used == 0 and _robot_pos.x < 11 and absf(_robot_pos.y - 26.5) < 5:
			_hint = "浮航模块在工坊 > 回收 > 水域装备" if _water.gear == 0 else "从水域站向西入河"

	if aux_near and _water.get("form", WorldState.Water.LAND) == WorldState.Water.LAND:
		_hint = "点卸货打开辅助台" if _cargo_used > 0 else "点辅助台查看出料"
		if _water.get("wet_count", 0) > 0:
			_hint = "辅助台仅收普通货 · 水域货留舱"
	elif _field_near:
		_hint = "点卸货打开集运站" if _cargo_used > 0 else "点集运站查看运输"
		if _field_station.blocked:
			_hint = "主场暂满 · 货包等待卸车"
		elif _water.get("wet_count", 0) > 0:
			_hint = "集运站仅收普通货 · 水域货留舱"
	if _cargo_ratio >= 1.0 and destination == 0 and _water.get("hint", "").is_empty():
		_hint = _full_cargo_hint(cargo, aux_near, line)
	queue_redraw()


## 按实物数量区分混装，不拿占格数减水货件数。和场景卸货优先级一致：
## 同时靠近两个站时有水货先交水货，余货始终留在玩家舱里。
func _full_cargo_hint(cargo: Dictionary, aux_near: bool, line: Dictionary) -> String:
	var wet: int = _water.get("wet_count", 0)
	var form: int = _water.get("form", WorldState.Water.LAND)
	if wet == 0 and form == WorldState.Water.DEEP:
		return "满载 · 先上浮靠岸，再点地图回处理场"
	if wet == 0 and form == WorldState.Water.SURFACE:
		return "满载 · 先靠岸，再点地图回处理场"
	var count := 0
	for stack in cargo.get("stacks", []):
		count += int(stack.quantity)
	var mixed := wet > 0 and count > wet
	if wet > 0 and _water.get("near", false):
		if _water.get("station", {}).get("blocked", false):
			return "水域站仓满 · 工坊领取"
		return "先卸水域货 · 普通货送处理场" if mixed else "水域站 · 点击卸货"
	if wet == 0 or mixed:
		if _near_facility:
			if line.get("blocked", false):
				return "出料仓满 · 工坊领取"
			return "先卸普通货 · 水域货另送水域站" if mixed else "处理场 · 点击卸货"
		if _field_near or aux_near:
			return _hint
	if mixed:
		return "满载 · 点地图回水域站，再送普通场"
	return "满载 · 点地图回水域站" if wet > 0 else "满载 · 点地图回处理场"


func _affordable() -> bool:
	for mat_id in _craft_cost.keys():
		if int(_materials.get(mat_id, 0)) < int(_craft_cost[mat_id]):
			return false
	return true


# ---------------------------------------------------------------- 绘制

## 专线可能超出当前镜头。按逐格报价同向缩放站口至仓库的完整路径，不另算里程。
func _draw_refinery_path() -> void:
	if refinery_path.size() < 2:
		return
	var box := Rect2(size.x - 90 if refinery_right else 6.0, 40, 84, 100)
	var extent := Rect2(refinery_path[0], Vector2.ZERO)
	for point in refinery_path:
		extent = extent.expand(point)
	var factor := 64.0 / maxf(1, maxf(extent.size.x, extent.size.y))
	var line := PackedVector2Array()
	for point in refinery_path:
		line.append((box.position + Vector2(42, 42) + (point - extent.get_center()) * factor).round())
	draw_rect(box, Color("101e30f5"))
	draw_rect(box, Color("55748b"), false, 1)
	var route_color := WorldView.FIELD_TINT if field_path else Color("ffe4a3")
	draw_polyline(line, route_color, 2)
	if factor > 6.0:
		for point in line:
			draw_rect(Rect2(point - Vector2(2, 2), Vector2(4, 4)), route_color)
	for end in 2:
		var tint := Color("78ffd4") if end == 0 else Color("deacff")
		var label := "站口" if end == 0 else "仓库"
		if field_path:
			tint = WorldView.FIELD_TINT if end == 0 else Color("ffba57")
			label = "集运" if end == 0 else "主场"
		var pos := box.position + Vector2(11 + end * 42, 89)
		draw_circle(line[0 if end == 0 else -1], 5.0, Color("19344c"))
		draw_circle(line[0 if end == 0 else -1], 4.0, tint)
		draw_circle(pos, 3.0, tint)
		if _font:
			draw_string(_font, pos + Vector2(6, 4), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 10, tint)


func _draw() -> void:
	_drawn_layer = &""
	if size.x <= 0.0 || size.y <= 0.0:
		return
	if _region_open:
		_draw_globe()
		return
	if placing:
		if site_enabled:
			_draw_action(_site_button(), "收起" if _site_open else "定位", Color("27516c"))
			if _site_open:
				_draw_site_map()
				_draw_action(cancel_rect(), "取消")
				_site_drawn = true
				return
			_site_drawn = true
		_draw_refinery_path()
		var label := "点地面放置清扫机" if layout_prompt.is_empty() else layout_prompt
		if layout_prompt.is_empty() and _feedback == "此处不能放置":
			label = "此处不能放置，请重选"
		_draw_action(prompt_rect(), label, Color("743e36") if layout_warning else Color("1b343d"))
		if not layout_detail.is_empty():
			var box := detail_rect()
			draw_rect(box, Color("111e31ee"))
			draw_rect(box, Color("55748b"), false, 1)
			if _font != null:
				draw_string(_font, box.position + Vector2(0, 16), layout_detail,
					HORIZONTAL_ALIGNMENT_CENTER, box.size.x, HUD_FONT, Color("ffdb91"))
		if not layout_confirm.is_empty():
			_draw_action(confirm_rect(), layout_confirm, Color("256a59") if not layout_detail.is_empty() else Color("1b343d"))
			layout_confirm_drawn = true
		_draw_action(cancel_rect(), "取消")
		return
	if not kelp.is_empty() and _water.has("tiles"):
		draw_circle(kelp_mark, 11.0, Color("132c40"), false, 4)
		draw_circle(kelp_mark, 11.0, Color("8affd5"), false, 2)
	_draw_cargo()
	_draw_action(workshop_rect(), _workshop_label)
	_draw_action(live_slots_rect(), "存档")
	_draw_materials()
	_draw_hp()
	_draw_status()
	_draw_buffs()
	_draw_minimap()
	if _water.get("form", WorldState.Water.LAND) == WorldState.Water.LAND:
		_draw_upgrades()
		_draw_buttons()
	else:
		_drawn_layer = _layer_action()
		if _drawn_layer != &"":
			var dive := _drawn_layer == &"dive"
			_draw_action(layer_rect(), "下潜" if dive else "上浮", Color("39567d") if dive else Color("286d76"))
	_draw_kelp()
	_draw_region_banner()
	_draw_tutorial_hint()
	if _stats_open:
		_draw_stats_panel()


## 与货舱、藻床和左下拖动区分离。不上浮/下潜时不占热区。
func layer_rect() -> Rect2:
	return Rect2(size.x - 84, size.y - 63, 80, 25)


func _layer_action() -> StringName:
	if _water.get("can_surface", false):
		return &"surface"
	if _water.get("can_dive", false):
		return &"dive"
	return &""


func live_slots_rect() -> Rect2:
	return Rect2(162, 4, 38, 22)


func workshop_rect() -> Rect2:
	return Rect2(96, 4, 63, 22)


## 先从全中心选取镜头落点，再在原倍率点格心。定位不会移动机器人、下单或扣费。
func _site_button() -> Rect2:
	return Rect2(230, 6, 24, 22)


func _site_box() -> Rect2:
	return Rect2((size * 0.5 - Vector2.ONE * 63).floor(), Vector2.ONE * 126)


func close_site_map() -> void:
	_site_open = false
	_site_drawn = false
	site_enabled = false


func site_tap(point: Vector2) -> bool:
	if not site_enabled:
		return false
	if not _site_drawn:
		return true
	if _site_button().has_point(point):
		_site_open = not _site_open
		_site_drawn = false
		queue_redraw()
		return true
	if not _site_open:
		return false
	var box := _site_box()
	if box.has_point(point):
		_site_open = false
		_site_drawn = false
		var cell := ((point - box.position) / box.size * Geo.CENTER).floor()
		site_focus_requested.emit(cell + Vector2.ONE * 0.5)
		queue_redraw()
	return true


func _draw_site_map() -> void:
	if _site_map == null:
		var image := Image.create(Geo.CENTER, Geo.CENTER, false, Image.FORMAT_RGB8)
		var bounds := Rect2(Vector2.ZERO, Vector2.ONE * Geo.CENTER)
		for page in _geo.visible_pages(_anchor_id, bounds):
			for y in Geo.PAGE:
				for x in Geo.PAGE:
					var cell: Vector2i = page.offset + Vector2i(x, y)
					if bounds.has_point(Vector2(cell)):
						image.set_pixel(cell.x, cell.y, _map_color(page.depth[y * Geo.PAGE + x], page.rows[y][x]))
		_site_map = ImageTexture.create_from_image(image)
	var box := _site_box()
	draw_rect(Rect2(0, 30, size.x, size.y - 60), Color("102237ee"))
	_draw_action(prompt_rect(), "点地图定位镜头 · 再点地面选仓口")
	draw_texture_rect(_site_map, box, false)
	draw_rect(box, Color("9ddfd0"), false)
	for depot in _site_depots:
		draw_circle(box.position + depot.pos * box.size / Geo.CENTER, 2.1, Color("8fdcfa"))
	for facility in _facilities:
		draw_circle(box.position + facility.position * box.size / Geo.CENTER, 2.5, Color("ffcf78"))
	if _font != null:
		draw_string(_font, Vector2(0, size.y - 11), "金点处理场 · 蓝点仓口 · 定位不扣费",
				HORIZONTAL_ALIGNMENT_CENTER, size.x, HUD_FONT, Color("effcea"))


func prompt_rect() -> Rect2:
	return Rect2(6, 6, 222, 22)


func detail_rect() -> Rect2:
	return Rect2(6, size.y - 30, 182, 24)


func confirm_rect() -> Rect2:
	return Rect2(size.x - 126, size.y - 30, 120, 24)


func cancel_rect() -> Rect2:
	return Rect2(size.x - 64, 6, 58, 22)


func planet_rect() -> Rect2:
	return _atlas.button(&"planet")


func _menu_rect(i: int) -> Rect2:
	return _atlas.button([&"sound", &"haptic", &"close", &"slots"][i])


func _draw_action(rect: Rect2, label: String, fill := Color("1b343d")) -> void:
	draw_rect(rect, fill)
	draw_rect(rect, Color("65988d"), false, 1)
	if _font != null:
		draw_string(_font, rect.position + Vector2(0, 15), label, HORIZONTAL_ALIGNMENT_CENTER,
			rect.size.x, HUD_FONT, Color("effcea"))


## D 在每次开图时传入 C 的站点与通行快照；浏览本身不查询快移或寻路。
func set_atlas_data(data: Dictionary) -> void:
	_atlas_data = data


func open_region_select(regions: Array, current: int, waypoints: Dictionary, visited: Dictionary, terrain: Dictionary) -> void:
	if current < 0 or current >= regions.size():
		return
	_region_list = regions
	_region_current = current
	_visited = visited
	_region_open = true
	_atlas.open(size, _font, regions, current, waypoints, visited, terrain, {
		"atlas": _atlas_data, "position": _robot_pos, "goal": destination, "dock": _to_dock,
		"path": _route_path, "water": _water, "cargo": _cargo_used, "items": field_items,
		"radar": _radar, "radar_origin": _radar_origin,
	})
	_atlas_data = {}
	queue_redraw()


## 与普通导航共用地图投影，但仅产生地名区、确认或关闭意图。
func open_zone_atlas(regions: Array, current: int, waypoints: Dictionary, visited: Dictionary,
		terrain: Dictionary, device_label: String) -> bool:
	return _open_sweeper_map(regions, current, waypoints, visited, terrain, device_label, false)


func open_field_sweep_atlas(regions: Array, current: int, waypoints: Dictionary, visited: Dictionary,
		terrain: Dictionary, device_label: String) -> bool:
	return _open_sweeper_map(regions, current, waypoints, visited, terrain, device_label, true)


func _open_sweeper_map(regions: Array, current: int, waypoints: Dictionary, visited: Dictionary,
		terrain: Dictionary, device_label: String, field: bool) -> bool:
	if _region_open or _geo == null or _geo._version != Geo.CONTINUITY \
			or current < 0 or current >= regions.size():
		return false
	open_region_select(regions, current, waypoints, visited, terrain)
	_atlas.open_zone_picker(device_label, field)
	queue_redraw()
	return true


func is_zone_atlas_open() -> bool:
	return _region_open and _atlas.is_zone_picker()


func zone_atlas_request() -> int:
	return _atlas.zone_request() if is_zone_atlas_open() else 0


func zone_atlas_region() -> int:
	return _atlas.zone_region() if is_zone_atlas_open() else 0


func zone_atlas_confirmed(request: int) -> bool:
	return is_zone_atlas_open() and _atlas.zone_confirmed(request)


func set_zone_atlas_preview(request: int, phase: StringName,
		route := PackedVector2Array(), detail := "", receipt := "") -> bool:
	if not is_zone_atlas_open() or not _atlas.set_zone_preview(request, phase, route, detail, receipt):
		return false
	queue_redraw()
	return true


func _close_zone_atlas() -> void:
	close_region_select()
	zone_map_closed.emit()


func close_region_select() -> void:
	_atlas.close()
	_region_open = false
	queue_redraw()


func atlas_input(event: InputEvent, local_pos: Vector2) -> void:
	if _region_open:
		var action := _atlas.input(event, local_pos)
		if action != &"" or not _atlas.interactive():
			_atlas_action(action)


func atlas_cancel_input() -> void:
	_atlas.invalidate_input()
	queue_redraw()


func atlas_back() -> void:
	if is_zone_atlas_open():
		_close_zone_atlas()
		return
	if _region_open and not _atlas.back():
		close_region_select()
	queue_redraw()


func _atlas_action(action: StringName) -> void:
	if is_zone_atlas_open():
		match action:
			&"zone_pick": zone_region_requested.emit(_atlas.zone_request(), _atlas.zone_region())
			&"zone_confirm": zone_confirm_requested.emit(_atlas.zone_request())
			&"zone_close": _close_zone_atlas()
		queue_redraw()
		return
	match action:
		&"planet": planet_requested.emit()
		&"slots": slots_requested.emit()
		&"sound": option_requested.emit(0)
		&"haptic": option_requested.emit(1)
		&"close": close_region_select()
		&"guide": route_requested.emit(_region_list[_atlas.selected].id, false)
		&"dock": route_requested.emit(1, true)
		&"travel": travel_requested.emit(_region_list[_atlas.selected].id)
		&"cancel": route_cancelled.emit()
	queue_redraw()


func atlas_interactive() -> bool:
	return _region_open and _atlas.interactive()


func is_region_open() -> bool:
	return _region_open


func toggle_stats(tel: Telemetry) -> void:
	_telemetry_ref = tel
	_stats_open = not _stats_open
	queue_redraw()


## 埋点面板：给报告提供可直接截图的数据
func _draw_stats_panel() -> void:
	if _telemetry_ref == null or _font == null:
		return
	var s: Dictionary = _telemetry_ref.summary()
	var c: Dictionary = s.get("counters", {})
	var w := 170.0
	var h := 132.0
	var origin := Vector2((size.x - w) * 0.5, (size.y - h) * 0.5)
	draw_rect(Rect2(origin, Vector2(w, h)), Color(0.06, 0.08, 0.11, 0.94), true)
	draw_rect(Rect2(origin, Vector2(w, h)), Color(0.45, 0.62, 0.80), false, 1.0)
	var elapsed := float(s.get("elapsed", 0.0))
	var collects := int(c.get("collects", 0))
	var per_min := 0.0
	if elapsed > 1.0:
		per_min = float(collects) / elapsed * 60.0
	var lines: Array = [
		"统计面板　Tab 关闭",
		"时长 %.0f 秒　拾取 %d 件" % [elapsed, collects],
		"每分钟 %.1f 件" % per_min,
		"区域 进入 %d / 清空 %d" % [int(c.get("regions_entered", 0)), int(c.get("regions_cleared", 0))],
		"卸载 %d 次　材料 %d" % [int(c.get("unloads", 0)), int(c.get("materials", 0))],
		"制造 %d　升级 %d" % [int(c.get("crafts", 0)), int(c.get("upgrades", 0))],
		"增益 %d　受击 %d" % [int(c.get("buffs", 0)), int(c.get("overloads", 0))],
	]
	for i in range(lines.size()):
		var col := Color(0.88, 0.94, 1.0) if i == 0 else Color(0.74, 0.82, 0.90)
		draw_string(_font, origin + Vector2(8.0, 15.0 + float(i) * 15.0), str(lines[i]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, col)


func set_geography(geo: Geo, id: int) -> void:
	if is_zone_atlas_open() and (geo != _geo or id != _anchor_id):
		close_region_select()
	_geo = geo
	_atlas.bind(geo)
	_anchor_id = id
	_site_map = null
	_radar = null
	_radar_job = {}
	_radar_retry_at = 0
	queue_redraw()


static func _map_color(code: int, glyph: String) -> Color:
	return Atlas.map_color(code, glyph)


func _draw_globe() -> void:
	_atlas.draw(self, feedback_options)


## 返回实际画出的图标或按钮；未显示、聚合或被遮挡时没有独立热区。
func region_rect(index: int) -> Rect2:
	return _atlas.pin_rect(index)


func route_action_rect(index: int) -> Rect2:
	return _atlas.button([&"guide", &"travel", &"dock", &"cancel"][index])


func region_labels(index: int) -> Array:
	var entry: Dictionary = _region_list[index]
	var status := "已到访" if _visited.get(entry.id, false) else "未到访"
	if index == _region_current:
		status = "所在地" if _visited.get(entry.id, false) else "路过未访"
	elif destination == entry.id:
		status = "水域站" if _to_dock else "目的地"
	elif hops.has(entry.id):
		status = "下一站" if hops.front() == entry.id else "途经"
	return [str(entry.name).replace("·", ""), status]


## 机体完整度条：贴在货舱面板下方，带数字，受击时闪红
func _draw_hp() -> void:
	if _hp_max <= 0:
		return
	var bar_pos := PANEL_ORIGIN + Vector2(0.0, 82.0)
	var bar_size := Vector2(86.0, 6.0)
	draw_rect(Rect2(bar_pos - Vector2(1, 16), Vector2(88, 23)), Color("131e2be6"))
	if _font != null:
		draw_string(_font, bar_pos + Vector2(2, -4), "机体", HORIZONTAL_ALIGNMENT_LEFT, -1, REGION_FONT, Color("b5decd"))
	draw_rect(Rect2(bar_pos, bar_size), Color(0.10, 0.12, 0.16, 0.88), true)
	var ratio: float = clampf(float(_hp) / float(_hp_max), 0.0, 1.0)
	var col := Color(0.45, 0.85, 0.55)
	if ratio < 0.3:
		col = Color(0.90, 0.35, 0.30)
	elif ratio < 0.6:
		col = Color(0.95, 0.78, 0.35)
	if _hp_flash > 0.0:
		col = Color(0.95, 0.30, 0.28)
	draw_rect(Rect2(bar_pos, Vector2(bar_size.x * ratio, bar_size.y)), col, true)
	draw_rect(Rect2(bar_pos, bar_size), Color(0.45, 0.50, 0.58), false, 1.0)
	if _font != null:
		var label := "%d/%d" % [_hp, _hp_max]
		var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(_font, bar_pos + Vector2(bar_size.x - lw, -3.0), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT,
			Color(0.95, 0.62, 0.55) if _hp_flash > 0.0 else Color(0.72, 0.78, 0.86))


## 底部中间三颗升级按钮：货舱 / 速度 / 磁力
func _draw_upgrades() -> void:
	if _font == null:
		return
	var total := UPGRADE_SIZE.x * float(UPGRADE_KINDS.size()) + UPGRADE_GAP * float(UPGRADE_KINDS.size() - 1)
	var x0 := (size.x - total) * 0.5
	var y := size.y - UPGRADE_SIZE.y - 6.0
	for i in range(UPGRADE_KINDS.size()):
		var kind: String = UPGRADE_KINDS[i]
		var rect := Rect2(Vector2(x0 + float(i) * (UPGRADE_SIZE.x + UPGRADE_GAP), y), UPGRADE_SIZE)
		var level := int(_upgrades.get(kind, 0))
		var cost: Dictionary = _upgrade_costs.get(kind, {})
		var maxed := cost.is_empty()
		var affordable := not maxed && _can_afford_cost(cost)

		var bg := Color(0.15, 0.17, 0.21, 0.88)
		if maxed:
			bg = Color(0.24, 0.20, 0.12, 0.88)
		elif affordable:
			bg = Color(0.16, 0.34, 0.26, 0.92)
		draw_rect(rect, bg, true)
		draw_rect(rect, Color(0.55, 0.82, 0.64) if affordable else Color(0.32, 0.36, 0.42), false, 1.0)

		var label := "%s%d" % [str(UPGRADE_CHARS.get(kind, "?")), level]
		if maxed:
			label = "%s满" % str(UPGRADE_CHARS.get(kind, "?"))
		draw_string(_font, rect.position + Vector2(4.0, 14.0), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT,
			Color(0.94, 0.96, 0.98) if (affordable || maxed) else Color(0.62, 0.66, 0.72))


func _can_afford_cost(cost: Dictionary) -> bool:
	if cost.is_empty():
		return false
	for mat_id in cost.keys():
		if int(_materials.get(mat_id, 0)) < int(cost[mat_id]):
			return false
	return true


func upgrade_rect(kind: String) -> Rect2:
	var total := UPGRADE_SIZE.x * float(UPGRADE_KINDS.size()) + UPGRADE_GAP * float(UPGRADE_KINDS.size() - 1)
	var x0 := (size.x - total) * 0.5
	var y := size.y - UPGRADE_SIZE.y - 6.0
	var idx := UPGRADE_KINDS.find(kind)
	if idx < 0:
		return Rect2()
	return Rect2(Vector2(x0 + float(idx) * (UPGRADE_SIZE.x + UPGRADE_GAP), y), UPGRADE_SIZE)


## 海图只标出当前可采的一株；方向和距离是直线提示，不代替航道或自动驾驶。
func kelp_rect() -> Rect2:
	if _water.has("tiles") and _water.form != WorldState.Water.LAND:
		return Rect2(size.x - 84, size.y - 33, 80, 24)
	if not kelp.is_empty() and _water.get("form", WorldState.Water.LAND) == WorldState.Water.LAND and _feedback.is_empty():
		return survey_rect()
	return Rect2()


func _bearing(offset: Vector2) -> String:
	return ["东", "东南", "南", "西南", "西", "西北", "北", "东北"][posmod(roundi(offset.angle() * 4.0 / PI), 8)]


func _draw_kelp() -> void:
	var box := kelp_rect()
	if not box.has_area():
		return
	if kelp.is_empty():
		_draw_action(box, "近海藻床 >")
		return
	var offset: Vector2 = kelp.target - _robot_pos
	var distance := "%s %.1f格" % [_bearing(offset), offset.length()]
	var label := "可采藻 >" if kelp.ready else ("藻床 >" if _water.has("tiles") else "藻床 · " + distance)
	if box.size.x == MINIMAP_SIZE:
		label = "可采藻 >" if kelp.ready else "藻床 >"
	_draw_action(box, label, Color("226655") if kelp.ready else Color("23506c"))


func survey_rect() -> Rect2:
	# 满载提示占用左上角时，快捷入口移到雷达和建造按钮之间，绘制与命中同步。
	if _cargo_ratio >= 1.0:
		return Rect2(size.x - MINIMAP_SIZE - MINIMAP_MARGIN, 97, MINIMAP_SIZE, 21)
	return Rect2(4, 29, 155, 21)


func _survey_active() -> bool:
	return not survey.is_empty() and _feedback.is_empty() and _water.get("form", WorldState.Water.LAND) == WorldState.Water.LAND


func _draw_survey() -> void:
	var offset: Vector2 = survey.target - _robot_pos
	var target := "%s %.1f格" % [_bearing(offset), offset.length()]
	var label := "勘测 %d/2 · %s >" % [survey.stage + 1, "到达，点此" if survey.ready else target]
	if _cargo_ratio >= 1.0:
		label = "已到达 >" if survey.ready else "勘测 >"
	_draw_action(survey_rect(), label, Color("226655") if survey.ready else Color("23506c"))
	# 仅标注真实位置，不把直线提示伪装成绕障路径。
	if Rect2(86, 59, size.x - 156, size.y - 100).has_point(survey_mark):
		draw_circle(survey_mark, 10.0, Color("132c40"), false, 4)
		draw_circle(survey_mark, 10.0, Color("8affd5"), false, 2)


## 新档教学复用地名计时与货舱提示栏；不要同时遮住工坊、水域提示与场地名称。
func cargo_hint() -> String:
	if not _feedback.is_empty():
		return _feedback
	if _cargo_ratio >= 1.0:
		return _hint
	if not kelp.is_empty() and _water.has("tiles") and _route_path.is_empty() and _water.hint.is_empty():
		var offset: Vector2 = kelp.target - _robot_pos
		return "点右下角查看采收" if kelp.ready else "藻床 · %s %.1f 格" % [_bearing(offset), offset.length()]
	if _banner_guide and _tutorial_hint == &"welcome" and tutorial_hint_rect().has_area():
		return ""
	return _banner_sub if _banner_guide and is_banner_playing() else _hint


func _draw_cargo() -> void:
	if _panel_tex != null:
		draw_texture_rect(_panel_tex, Rect2(PANEL_ORIGIN, Vector2(86.0, 24.0)), false)

	var bar_tex: Texture2D = _fill_tex
	if _cargo_ratio >= 1.0 && _fill_full_tex != null:
		bar_tex = _fill_full_tex
	if bar_tex != null && _cargo_ratio > 0.0:
		var w: float = maxf(1.0, FILL_MAX_WIDTH * _cargo_ratio)
		var src := Rect2(0.0, 0.0, 54.0 * _cargo_ratio, 3.0)
		draw_texture_rect_region(bar_tex, Rect2(PANEL_ORIGIN + FILL_OFFSET, Vector2(w, FILL_HEIGHT)), src)

	if _font == null:
		return
	draw_string(_font, PANEL_ORIGIN + Vector2(36.0, 16.0),
		("%d/%d" % [_cargo_used, _cargo_capacity]) + ("+" if _temp_capacity > 0 else ""),
		HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.94, 0.96, 0.99))

	if _survey_active():
		_draw_survey()
		if _cargo_ratio < 1.0:
			return
	if _cargo_ratio < 1.0 and not kelp.is_empty() and kelp_rect() == survey_rect():
		return
	# 提示：带底板，压在浅色地面上也看得清
	var tip := cargo_hint()
	if not tip.is_empty():
		var tip_pos := PANEL_ORIGIN + Vector2(0.0, 30.0)
		var tip_size := _font.get_string_size(tip, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
		draw_rect(Rect2(tip_pos + Vector2(-2.0, -1.0), tip_size + Vector2(6.0, 5.0)),
			Color(0.08, 0.10, 0.14, 0.78), true)
		var color := Color(1.0, 0.86, 0.48) if not _feedback.is_empty() else Color(0.86, 0.89, 0.94)
		draw_string(_font, tip_pos + Vector2(1.0, 11.0), tip,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, color)


func _draw_materials() -> void:
	var x := PANEL_ORIGIN.x
	var y := PANEL_ORIGIN.y + 58.0
	var plate_width := 0.0
	if _font != null:
		for id in ["metal", "plastic", "organic"]:
			var count := str(int(_materials.get(id, 0)))
			plate_width += ICON_SIZE + 9 + _font.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	draw_rect(Rect2(x - 1, y - 11, maxf(88, plate_width), 16), Color("131e2be6"))
	for mat_id in ["metal", "plastic", "organic"]:
		if _mat_tex.has(mat_id):
			var tex: Texture2D = _mat_tex[mat_id]
			draw_texture_rect(tex, Rect2(Vector2(x, y - 9.0), Vector2(ICON_SIZE, ICON_SIZE)), false)
			x += ICON_SIZE + 1.0
		if _font != null:
			var label := "%d" % int(_materials.get(mat_id, 0))
			draw_string(_font, Vector2(x, y + 2.0), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.90, 0.93, 0.97))
			x += _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 8.0


## 只提示原生废品已清；污染尾差、生态质量与全星目标仍由各自的真实读数判定。
func native_status() -> String:
	if _geo != null:
		if not _center_visited:
			return "野外 · 中心未访"
		return "中心已清" if not _waste_remaining else "中心余 %d 件" % _waste_remaining
	if _waste_initial > 0 and _waste_remaining == 0:
		return "陆地原废已清"
	var scope := "陆地" if _water.get("home", false) else "清理"
	return "%s %d%%  剩 %d 件" % [scope, floori(_restoration * 100.0), _waste_remaining]


func _level_caption() -> String:
	var caption := _level_name
	if _water.get("form", WorldState.Water.LAND) != WorldState.Water.LAND:
		caption = "水域剩 %d 件" % _water.remaining if _water.home else _level_name
	if not caption.is_empty() and _devices > 0:
		caption += "  ·  清扫机 %d" % _devices
	return caption


func _level_rect(caption: String) -> Rect2:
	var width := _font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	return Rect2(size.x - width - 12.0, 22.0, width + 8.0, 15.0)


## 世界层可能先于 HUD 绘制。按当前内容和安全区取视口矩形，不沿用上一帧的文字或坐标。
func level_plate() -> Rect2:
	if not is_visible_in_tree() or _region_open or placing or _font == null or size.x <= 0 or size.y <= 0:
		return Rect2()
	var caption := _level_caption()
	return Rect2() if caption.is_empty() else get_global_transform_with_canvas() * _level_rect(caption)


func _status_caption() -> String:
	if _water.get("diving", false):
		return _water.area + " · 潜航"
	if _water.get("form") == WorldState.Water.SURFACE:
		return ("深水" if _water.depth == WorldState.Water.DEEP else _water.area) + " · 浮航"
	if _water.get("terrain") == WorldState.Water.SHOAL:
		return "浅滩 · 涉水"
	if _water.has("tiles"):
		return _water.area + " · 步行"
	return native_status()


func _status_rect(text: String) -> Rect2:
	var width := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var left := maxf(live_slots_rect().end.x + 4.0, size.x - width - 12.0)
	return Rect2(left, 5.0, maxf(0.0, size.x - 4.0 - left), 16.0)


func status_plate() -> Rect2:
	return get_global_transform_with_canvas() * _status_rect(_status_caption())


func _draw_status() -> void:
	if _font == null:
		return
	var text := _status_caption()
	var plate := _status_rect(text)
	draw_rect(plate, Color(0.08, 0.10, 0.14, 0.80), true)
	draw_string(_font, plate.position + Vector2(4.0, 12.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, maxf(0.0, plate.size.x - 8.0), HUD_FONT, Color(0.86, 0.91, 0.96))

	var lv_text := _level_caption()
	if not lv_text.is_empty():
		var lv_rect := _level_rect(lv_text)
		draw_rect(lv_rect, Color(0.08, 0.10, 0.14, 0.66), true)
		draw_string(_font, lv_rect.position + Vector2(4.0, 11.5), lv_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.72, 0.78, 0.86))


func _draw_buffs() -> void:
	if _buff_rows.is_empty():
		return
	var x := PANEL_ORIGIN.x
	# 血条占 y=82~90，增益芯片放到它下面，避免两者叠在一起看着像一条进度条
	var y := PANEL_ORIGIN.y + 96.0
	for row in _buff_rows:
		var b: Dictionary = row
		var kind := str(b.get("kind", ""))
		var icon_path := str(b.get("icon", ""))
		if not _buff_icons.has(kind) && not icon_path.is_empty():
			_buff_icons[kind] = _load_tex(icon_path)
		var is_bad := bool(b.get("is_debuff", false))
		var bg := Color(0.35, 0.12, 0.12, 0.85) if is_bad else Color(0.12, 0.30, 0.22, 0.85)
		draw_rect(Rect2(Vector2(x, y), Vector2(CHIP_SIZE, CHIP_SIZE)), bg, true)
		draw_rect(Rect2(Vector2(x, y), Vector2(CHIP_SIZE, CHIP_SIZE)),
			Color(0.95, 0.55, 0.5) if is_bad else Color(0.55, 0.9, 0.7), false, 1.0)
		if _buff_icons.has(kind) && _buff_icons[kind] != null:
			var icon: Texture2D = _buff_icons[kind]
			draw_texture_rect(icon, Rect2(Vector2(x + 2.0, y + 2.0), Vector2(CHIP_SIZE - 4.0, CHIP_SIZE - 4.0)), false)
		# 倒计时条只对"按时间结束"的增益有意义。
		# 扩容这类卸货才失效的，画进度条会让人以为在倒数，改成角标。
		if bool(b.get("until_event", false)):
			var badge := Rect2(Vector2(x + CHIP_SIZE - 7.0, y + CHIP_SIZE - 8.0), Vector2(7.0, 7.0))
			draw_rect(badge, Color(0.96, 0.84, 0.42, 0.95), true)
			if _font != null:
				draw_string(_font, badge.position + Vector2(1.0, 6.0), "+",
					HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.14, 0.11, 0.05))
		else:
			var duration: float = maxf(0.001, float(b.get("duration", 1.0)))
			var left: float = clampf(float(b.get("remaining", 0.0)) / duration, 0.0, 1.0)
			draw_rect(Rect2(Vector2(x, y + CHIP_SIZE - 2.0), Vector2(CHIP_SIZE * left, 2.0)),
				Color(0.95, 0.8, 0.35), true)
		x += CHIP_SIZE + 3.0


## Sample the same composed terrain used by TerrainLayer. Areas outside the
## legacy polar bounds are a UI mask, not terrain or collision data.
func _new_radar_job(first: Vector2i) -> Dictionary:
	var image := Image.create(RADAR, RADAR, false, Image.FORMAT_RGB8)
	image.fill(Color("283642"))
	var start := _geo.anchor(_anchor_id) + first
	var finish := start + Vector2i.ONE * RADAR
	var height := _geo.world_size.y
	for y in RADAR:
		if start.y + y >= 0 and start.y + y < height:
			continue
		for x in RADAR:
			var tone := Color("364854") if ((x + y) % 6) < 2 else Color("24313d")
			image.set_pixel(x, y, tone)
	var keys: Array[Vector2i] = []
	for page_y in range(maxi(start.y, 0) >> 3, ((mini(finish.y, height) - 1) >> 3) + 1):
		for page_x in range(start.x >> 3, ((finish.x - 1) >> 3) + 1):
			keys.append(Vector2i(page_x, page_y))
	var center := start + Vector2i.ONE * (RADAR >> 1)
	var center_key := Vector2i(center.x >> 3, center.y >> 3)
	keys.sort_custom(func(a: Vector2i, b: Vector2i):
		return a.distance_squared_to(center_key) < b.distance_squared_to(center_key))
	return {"first": first, "start": start, "image": image, "keys": keys, "index": 0, "missing": false}


func _paint_radar_page(job: Dictionary) -> void:
	var key: Vector2i = job.keys[job.index]
	job.index += 1
	var cells := _geo.surface_page(key)
	if cells.size() != Geo.PAGE * Geo.PAGE:
		job.missing = true
		return
	var delta: Vector2i = key * Geo.PAGE - job.start
	for i in cells.size():
		var slot := delta + Vector2i(i % Geo.PAGE, i >> 3)
		if slot.x >= 0 and slot.x < RADAR and slot.y >= 0 and slot.y < RADAR:
			job.image.set_pixelv(slot, cells[i].color)


func _pump_radar() -> bool:
	var center := (_robot_pos / Geo.PAGE).round() * Geo.PAGE
	var first := Vector2i(center) - Vector2i.ONE * (RADAR >> 1)
	var now := Time.get_ticks_usec()
	if not _radar_job.is_empty():
		# Keep making progress while driving. Rebuild immediately only if a
		# relocation put the marker outside the in-flight pane's safe area.
		var pending := Rect2(Vector2(_radar_job.first), Vector2.ONE * RADAR)
		if not pending.grow(-4).has_point(_robot_pos):
			_radar_job = {}
	if _radar_job.is_empty():
		if _radar != null and first == _radar_origin and (_radar_retry_at == 0 or now < _radar_retry_at):
			return false
		_radar_job = _new_radar_job(first)
	for _i in RADAR_PAGES_PER_FRAME:
		if _radar_job.index >= _radar_job.keys.size() or (_i > 0 and Time.get_ticks_usec() - now >= RADAR_SLICE_USEC):
			break
		_paint_radar_page(_radar_job)
	if _radar_job.index < _radar_job.keys.size():
		return false
	var image: Image = _radar_job.image
	if _radar == null:
		_radar = ImageTexture.create_from_image(image)
	else:
		_radar.update(image)
	_radar_origin = _radar_job.first
	_radar_retry_at = Time.get_ticks_usec() + 500000 if _radar_job.missing else 0
	_radar_job = {}
	return true


func _draw_radar(origin: Vector2) -> void:
	var box := Rect2(origin, Vector2.ONE * MINIMAP_SIZE)
	if _radar == null:
		return
	draw_texture_rect(_radar, box, false)
	draw_rect(box, Color("739e95"), false)
	var window := Rect2(Vector2(_radar_origin), Vector2.ONE * RADAR)
	var ratio := MINIMAP_SIZE / RADAR
	var offset := origin - Vector2(_radar_origin) * ratio
	var player := offset + _robot_pos * ratio
	if not box.grow(-3.0).has_point(player):
		return
	var path := PackedVector2Array([player])
	for point in _route_path:
		if not window.has_point(point):
			break
		path.append(offset + point * ratio)
	if path.size() > 1:
		draw_polyline(path, Color("ffed85"), 1.4)
	for rows in [_wastes, field_items, _water.get("finds", []), _pickups, _device_rows, _facilities]:
		for row in rows:
			var pin: Vector2 = offset + row.position * ratio
			if not box.grow(-2.0).has_point(pin):
				continue
			if row.has("within_unload_range"):
				draw_circle(pin, 2.5, Color("2a2419"))
				draw_circle(pin, 1.8, Color("ffb74d"))
			elif row.has("is_debuff"):
				draw_circle(pin, 1.4, Color("ff7063") if row.is_debuff else Color("8affb2"))
			elif row.has("cargo_used"):
				draw_circle(pin, 1.3, Color("9ed7ff"))
			else:
				var deep: bool = row.get("layer", -1) == WorldState.Water.DEEP
				draw_circle(pin, 1.1, Color("c6c9ff") if deep else Color("ffcd74"))
	var sites := []
	if _water.get("home", false):
		sites.append([WorldState.Water.SHORE, Color("9affcc")])
	if not _auxiliary.is_empty():
		sites.append([_auxiliary.position, Color("7fd9ff")])
	if not _field_station.is_empty():
		sites.append([_field_station.position, WorldView.FIELD_TINT])
	if not _skimmer.is_empty():
		sites.append([_skimmer.position, Color("ff9c6a")])
	if not kelp.is_empty():
		sites.append([kelp.target, Color("8affd5")])
	if _survey_active():
		sites.append([survey.target, Color("8affd5")])
	for site in sites:
		var pin: Vector2 = offset + site[0] * ratio
		if box.grow(-3).has_point(pin):
			draw_circle(pin, 2.5, Color("102538"))
			draw_circle(pin, 1.8, site[1])
	draw_circle(player, 2.6, Color("112236"))
	draw_circle(player, 1.8, Color.WHITE)


func _draw_minimap() -> void:
	var origin := Vector2(size.x - MINIMAP_SIZE - MINIMAP_MARGIN, 40.0)
	draw_rect(Rect2(origin, Vector2(MINIMAP_SIZE, MINIMAP_SIZE)), Color(0.06, 0.08, 0.11, 0.82), true)

	if _geo != null:
		_draw_radar(origin)
		return
	if _water.has("tiles"):
		_chart.paint(self, origin, MINIMAP_SIZE, _water, _robot_pos, _route_path)
		if not _skimmer.is_empty():
			var craft := origin + _chart.project(_skimmer.position, MINIMAP_SIZE)
			draw_rect(Rect2(craft - Vector2(3, 3), Vector2(6, 6)), Color("11233f"), false, 2)
			draw_rect(Rect2(craft - Vector2(3, 3), Vector2(6, 6)), Color("ff9c6a"), false, 1)
		if not kelp.is_empty():
			var pin := origin + _chart.project(kelp.target, MINIMAP_SIZE)
			draw_circle(pin, 3.2, Color("132c40"), false, 2)
			draw_circle(pin, 3.2, Color("8affd5"), false, 1)
		return
	# 地形底色：32×32 混色缩略图，颜色直接由该块的地形占比算出
	if not _terrain_mini.is_empty():
		var cells: int = _terrain_mini.size()
		var cell_size := MINIMAP_SIZE / float(cells)
		for gy in range(cells):
			var line: Array = _terrain_mini[gy]
			for gx in range(line.size()):
				var col: Color = line[gx]
				draw_rect(Rect2(origin + Vector2(float(gx) * cell_size, float(gy) * cell_size),
					Vector2(cell_size + 0.4, cell_size + 0.4)), col, true)

	draw_rect(Rect2(origin, Vector2(MINIMAP_SIZE, MINIMAP_SIZE)), Color(0.40, 0.46, 0.55), false, 1.0)

	var scale := MINIMAP_SIZE / 64.0
	# 缩略图沿真实可通行地形标示相邻区域，不再将玩家引向固定路口。
	for side in roads:
		var dir := Vector2(side.dir)
		var ink := Color("82e2bc")
		var line_width := 1.0
		if not hops.is_empty() and side.target == hops.front():
			ink = Color("ffda63")
			line_width = 2.0
		for span in side.spans:
			var axis := Vector2.DOWN if dir.x else Vector2.RIGHT
			var start := origin + (dir + Vector2.ONE) * MINIMAP_SIZE * 0.5 - dir
			draw_line(start + axis * (span.x - 32) * scale,
				start + axis * (span.y - 31) * scale, ink, line_width)

	if not _route_path.is_empty():
		var route := PackedVector2Array([origin + _robot_pos * scale])
		for point in _route_path:
			if not Rect2(0, 0, 64, 64).has_point(point):
				break
			route.append(origin + point * scale)
		if route.size() > 1:
			draw_polyline(route, Color("ffed85"), 1.4)
	for row in _wastes:
		var w: Dictionary = row
		var p: Vector2 = w.get("position", Vector2.ZERO)
		draw_rect(Rect2(origin + p * scale, Vector2(1.2, 1.2)), Color(0.88, 0.75, 0.38, 0.95), true)

	for row in _pickups:
		var pk: Dictionary = row
		var pp: Vector2 = pk.get("position", Vector2.ZERO)
		var col := Color(0.95, 0.42, 0.36) if bool(pk.get("is_debuff", false)) else Color(0.42, 0.92, 0.62)
		# 增益画成带光圈的圆点，比方块更醒目
		draw_circle(origin + pp * scale, 2.6, Color(col.r, col.g, col.b, 0.28))
		draw_rect(Rect2(origin + pp * scale - Vector2(1.0, 1.0), Vector2(2.0, 2.0)), col, true)

	for row in _device_rows:
		var d: Dictionary = row
		var dp: Vector2 = d.get("position", Vector2.ZERO)
		draw_rect(Rect2(origin + dp * scale - Vector2(1.0, 1.0), Vector2(2.0, 2.0)),
			Color(0.62, 0.84, 1.0), true)

	if _water.get("home", false):
		var dock := origin + WorldState.Water.SHORE * scale
		draw_rect(Rect2(dock - Vector2(1.5, 1.5), Vector2(3, 3)), Color("9affcc"))
	if not _auxiliary.is_empty():
		var marker := Rect2(origin + _auxiliary.position * scale - Vector2(2, 2), Vector2(4, 4))
		draw_rect(marker.grow(1), Color("102538"))
		draw_rect(marker, Color("7fd9ff"))
	if not _field_station.is_empty():
		var center: Vector2 = (origin + _field_station.position * scale).round()
		draw_circle(center, 3, Color("102538"))
		draw_circle(center, 2, WorldView.FIELD_TINT)
	for row in _facilities:
		var f: Dictionary = row
		var fp: Vector2 = f.get("position", Vector2.ZERO)
		var box := Rect2(origin + fp * scale - Vector2(2.5, 2.5), Vector2(5.0, 5.0))
		draw_rect(box.grow(1.5), Color(0.20, 0.14, 0.06, 0.75), true)
		draw_rect(box, Color(1.0, 0.72, 0.30), true)

	if _survey_active():
		var pin: Vector2 = origin + survey.target * scale
		draw_circle(pin, 3.8, Color("132c40"), false, 3)
		draw_circle(pin, 3.8, Color("8affd5"), false, 1.5)

	draw_rect(Rect2(origin + _robot_pos * scale - Vector2(1.5, 1.5), Vector2(3.0, 3.0)),
		Color(1.0, 1.0, 1.0), true)


func _draw_buttons() -> void:
	var btn_tex: Texture2D = _btn_ready if _can_unload else _btn_blocked
	if btn_tex != null:
		draw_texture_rect(btn_tex, Rect2(size - BUTTON_SIZE - Vector2(BUTTON_MARGIN, BUTTON_MARGIN), BUTTON_SIZE), false)
	if _field_near and _can_unload:
		draw_rect(button_rect().grow(1), WorldView.FIELD_TINT, false, 1)

	if _font == null:
		return
	var rect := craft_rect()
	var bg := Color(0.15, 0.38, 0.28, 0.92) if _can_craft else Color(0.15, 0.17, 0.21, 0.86)
	draw_rect(rect, bg, true)
	draw_rect(rect, Color(0.55, 0.82, 0.64) if _can_craft else Color(0.32, 0.36, 0.42), false, 1.0)
	draw_string(_font, rect.position + Vector2(6.0, 14.0), "造清扫机",
		HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.94, 0.96, 0.98))

	# 造价单独一排，用材料图标配数字，缺料时数字变红
	var cost_rect := Rect2(rect.position + Vector2(0.0, -15.0), Vector2(rect.size.x, 13.0))
	draw_rect(cost_rect, Color(0.08, 0.10, 0.14, 0.82), true)
	var cx := cost_rect.position.x + 4.0
	var cy := cost_rect.position.y + 1.0
	for mat_id in ["metal", "plastic"]:
		if not _craft_cost.has(mat_id):
			continue
		if _mat_tex.has(mat_id):
			var mtex: Texture2D = _mat_tex[mat_id]
			draw_texture_rect(mtex, Rect2(Vector2(cx, cy), Vector2(11.0, 11.0)), false)
			cx += 12.0
		var need := int(_craft_cost[mat_id])
		var have := int(_materials.get(mat_id, 0))
		var col := Color(0.92, 0.95, 0.98) if have >= need else Color(0.95, 0.55, 0.50)
		var label := str(need)
		draw_string(_font, Vector2(cx, cy + 10.0), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, col)
		cx += _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 6.0


# ---------------------------------------------------------------- 命中测试

func button_rect() -> Rect2:
	return Rect2(size - BUTTON_SIZE - Vector2(BUTTON_MARGIN, BUTTON_MARGIN), BUTTON_SIZE)


func craft_rect() -> Rect2:
	return Rect2(size - CRAFT_SIZE - Vector2(BUTTON_MARGIN, BUTTON_SIZE.y + BUTTON_MARGIN * 2.0), CRAFT_SIZE)


func try_tap(local_pos: Vector2) -> bool:
	# 桌面命令等直接点按也只消费已画出的目标。实际触摸由主场景转入 atlas_input。
	if _region_open:
		_atlas_action(_atlas.tap(local_pos))
		return true
	if tutorial_hint_button(true).has_point(local_pos):
		var lesson: int = Guide.POPUP_HINTS[_tutorial_hint][3]
		_clear_tutorial_hint()
		tutorial_requested.emit(lesson)
		return true
	if tutorial_hint_button(false).has_point(local_pos):
		_clear_tutorial_hint()
		return true
	if tutorial_hint_rect().has_point(local_pos):
		return true
	if Rect2(PANEL_ORIGIN, Vector2(86, 24)).has_point(local_pos):
		cargo_requested.emit()
		return true
	if kelp_rect().has_point(local_pos):
		kelp_requested.emit()
		return true
	if _survey_active() and survey_rect().has_point(local_pos):
		survey_requested.emit()
		return true
	if live_slots_rect().has_point(local_pos):
		slots_requested.emit()
		return true
	if workshop_rect().has_point(local_pos):
		workshop_requested.emit()
		return true
	if Rect2(size.x - MINIMAP_SIZE - MINIMAP_MARGIN, 40, MINIMAP_SIZE, MINIMAP_SIZE).has_point(local_pos):
		map_requested.emit()
		return true
	if _drawn_layer != &"" and layer_rect().has_point(local_pos):
		# 一帧最多提交一个已画出的意图；另一根手指仍可控制摇杆。
		var action := _drawn_layer
		_drawn_layer = &""
		queue_redraw()
		if action == _layer_action():
			water_layer_requested.emit(action == &"dive")
		return true
	if _water.get("form", WorldState.Water.LAND) != WorldState.Water.LAND:
		return false
	# 升级按钮优先：它们排在底部中间，不和摇杆、卸载键重叠
	for kind in UPGRADE_KINDS:
		var rect := upgrade_rect(str(kind))
		if rect.size.x > 0.0 && rect.has_point(local_pos):
			upgrade_requested.emit(str(kind))
			return true
	if _can_craft && craft_rect().has_point(local_pos):
		craft_requested.emit()
		return true
	if _can_unload && button_rect().has_point(local_pos):
		unload_requested.emit()
		return true
	return false
