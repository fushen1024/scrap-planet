class_name GameHud
extends Control

## 收集界面 HUD：货舱、材料、增益状态、小地图、制造与卸载按钮。
## 只读 Simulation 的 query() 视图，点击按钮发命令，不直接改状态。

signal workshop_requested
signal cargo_requested
signal unload_requested
signal craft_requested
signal upgrade_requested(kind: String)
signal region_chosen(index: int)
signal map_requested
signal planet_requested
signal survey_requested
signal kelp_requested
signal slots_requested
signal option_requested(index: int)

var feedback_options := [true, true]
var placing := false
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
var finished := false

## HUD 正文统一字号：12 在 320 宽的画布上偏大，收到 11
const HUD_FONT := 11
## 区域面板要放 5 列，名字用小一号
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
var _gate_active := false
var _gate_pos := Vector2.ZERO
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

## 区域选择面板：清完一块地后不自动跳，由玩家选去哪
## 小地图的地形缩略图（16 行，每行 16 个地形字符）
var _terrain_mini: Array = []
## 埋点面板（Tab 开关）
var _stats_open := false
var _telemetry_ref: Telemetry = null
var _region_open := false
var _region_list: Array = []
var _region_current := 0
var _region_unlocked := 0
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
	if clear_land:
		cx = (100.0 + size.x - 62.0) * 0.5
	var top := 46.0 if clear_land else 32.0
	var title_baseline := top + 17.0
	var sub_baseline := top + 33.0
	var line_bottom := top + 40.0

	# 背后压一层柔和的暗色，保证在任何地形上都读得清
	var plate_w: float = maxf(maxf(tw, sw) + 40.0, 136.0)
	if clear_land:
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
var open_until := 1
var destination := 0
var hops := []
var _water := {}
var _chart := preload("res://scenes/game/water_chart.gd").new()
var water_path := []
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


func refresh(view: Dictionary) -> void:
	roads = view.get("roads", [])
	open_until = view.get("unlocked", 1)
	_water = view.get("water", {})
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
	_gate_active = bool(view.get("gate_active", false))
	_gate_pos = view.get("gate_pos", Vector2.ZERO)
	_hp_max = int(view.get("hp_max", 100))
	_temp_capacity = int(view.get("temp_capacity", 0))
	_craft_cost = view.get("craft_cost", {})
	_pickups = view.get("pickups", [])
	_wastes = view.get("waste", [])
	_facilities = view.get("facilities", [])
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
			and not _water.get("near", false) and not aux_near and _water.get("form", 0) == 0
	_can_unload = (_near_facility or _water.get("near", false) or aux_near or _field_near) && _cargo_used > 0

	if _waste_initial > 0 && _waste_remaining <= 0:
		if _cargo_used > 0:
			_hint = "闸口要空货舱才能过，先卸货"
		else:
			_hint = "去闸口进下一块"
	elif _cargo_used <= 0:
		_hint = "货舱空"
	elif _near_facility:
		_hint = "卸货送加工"
	else:
		_hint = "回处理场卸货"
	if destination > 0 and _cargo_used > 0:
		_hint = "送往 %02d 区 · 经 %02d 区" % [destination, hops.front()] if not hops.is_empty() else "已抵达 · 前往处理场卸货"
	elif _cargo_used > 0 and open_until > 1 and not _near_facility:
		_hint = "点小地图可导航送货"
	if line.get("blocked", false):
		_hint = "出料仓满 · 工坊领取"
	for side in roads:
		if (side.edge - _robot_pos).dot(Vector2(side.dir)) < 3.0 and _robot_pos.x >= 0:
			_hint = "前方 · " + side.name if side.target <= open_until else "清理后过闸解锁邻区"
	if not _water.is_empty():
		if not _water.hint.is_empty():
			_hint = _water.hint
		elif _water.near and _water.form == 0:
			_hint = "水域站 · 点击卸货" if _water.wet_count > 0 else "点水域站查看装备与出料"
		elif not _water.home and _water.form > 0:
			_hint = "满载 · 靠岸后前往处理场" if _cargo_ratio >= 1.0 else "浮航中 · 靠岸自动切换履带"
		elif not water_path.is_empty():
			_hint = "沿金线返航 · 上岸后卸货" if _water.wet_count > 0 else "沿金线返回西岸水域站"
		elif _water.wet_count > 0:
			_hint = ("满载" if _cargo_ratio >= 1.0 else "水域货") + " · 点小地图选 01 返航"
		elif _water.form > 0:
			if _robot_pos.x >= 1 or _cargo_ratio >= 1.0:
				_hint = "载普通货 · 靠岸后前往处理场" if _cargo_used else "浮航中 · 靠岸自动切换履带"
			elif _water.area == "镜湖":
				_hint = "向南出湖 · 点小地图选 01 返航"
			elif _water.area == "外海":
				_hint = "向东上浮 · 点小地图选 01 返航"
			else:
				_hint = "向西入海 · 岔口向北进湖"
		elif _water.home and _cargo_used == 0 and not _gate_active and _robot_pos.x < 11 and absf(_robot_pos.y - 26.5) < 5:
			_hint = "浮航模块在工坊 > 回收 > 水域装备" if _water.gear == 0 else "从水域站向西入河"

	if aux_near and _water.get("form", 0) == 0:
		_hint = "点卸货打开辅助台" if _cargo_used > 0 else "点辅助台查看出料"
		if _water.get("wet_count", 0) > 0:
			_hint = "辅助台只收普通废品"
	elif _field_near:
		_hint = "点卸货打开集运站" if _cargo_used > 0 else "点集运站查看运输"
		if _field_station.blocked:
			_hint = "主场暂满 · 货包等待卸车"
		elif _water.get("wet_count", 0) > 0:
			_hint = "集运站只收普通废品"
	queue_redraw()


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
	if size.x <= 0.0 || size.y <= 0.0:
		return
	if _region_open:
		_draw_region_select()
		return
	if placing:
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
	_draw_materials()
	_draw_hp()
	_draw_status()
	_draw_buffs()
	_draw_minimap()
	if _water.get("form", 0) == 0:
		_draw_upgrades()
		_draw_buttons()
	_draw_kelp()
	_draw_region_banner()
	if _stats_open:
		_draw_stats_panel()


func workshop_rect() -> Rect2:
	return Rect2(96, 4, 63, 22)


func prompt_rect() -> Rect2:
	return Rect2(6, 6, 222, 22)


func detail_rect() -> Rect2:
	return Rect2(6, size.y - 30, 182, 24)


func confirm_rect() -> Rect2:
	return Rect2(size.x - 126, size.y - 30, 120, 24)


func cancel_rect() -> Rect2:
	return Rect2(size.x - 64, 6, 58, 22)


func planet_rect() -> Rect2:
	return Rect2(floorf(size.x * 0.5) - 93, floorf(size.y * 0.5) - 87, 53, 21)


func _menu_rect(i: int) -> Rect2:
	var offset := [-37, 12, 110, 61]
	return Rect2(floorf(size.x * 0.5) + offset[i], floorf(size.y * 0.5) - 87, 46, 21)


func _draw_action(rect: Rect2, label: String, fill := Color("1b343d")) -> void:
	draw_rect(rect, fill)
	draw_rect(rect, Color("65988d"), false, 1)
	if _font != null:
		draw_string(_font, rect.position + Vector2(0, 15), label, HORIZONTAL_ALIGNMENT_CENTER,
			rect.size.x, HUD_FONT, Color("effcea"))


func open_region_select(regions: Array, current: int, unlocked: int) -> void:
	_region_list = regions
	_region_current = current
	_region_unlocked = unlocked
	_region_open = true
	queue_redraw()


func close_region_select() -> void:
	finished = false
	_region_open = false
	queue_redraw()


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


func region_rect(index: int) -> Rect2:
	if index < 0 or index >= _region_list.size():
		return Rect2()
	var entry: Dictionary = _region_list[index]
	var cell := Vector2(entry.get("grid_x", index % 5), entry.get("grid_y", index / 5))
	var origin := ((size - Vector2(318, 179)) * 0.5).floor()
	return Rect2(origin + Vector2(8, 26) + cell * Vector2(61, 37), Vector2(58, 34))


func region_labels(index: int) -> Array:
	var title := str(_region_list[index].name).replace("·", "")
	var status := "当前" if index == _region_current else ("可前往" if index <= _region_unlocked else "未解锁")
	if _cargo_used and index <= _region_unlocked:
		status = "取消" if destination == index + 1 else ("本区" if index == _region_current else "导航")
	if can_return_to_dock() and index <= _region_unlocked:
		if index == _region_current:
			status = "返航" if water_path.is_empty() else "取消"
		elif _water.wet_count > 0:
			status = "先卸货"
	return [title, "%02d %s" % [index + 1, status]]


func can_return_to_dock() -> bool:
	return _water.get("home", false) and (_water.wet_count > 0 or (_water.has("tiles") and _cargo_used == 0))


## 区域选择：五列四行，已解锁的可点，未解锁的灰掉
func _draw_region_select() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.05, 0.62), true)
	if _region_list.is_empty():
		return
	var panel := Rect2((size - Vector2(318, 179)) * 0.5, Vector2(318, 179))
	draw_rect(panel, Color(0.10, 0.12, 0.16, 0.96), true)
	draw_rect(panel, Color(0.45, 0.62, 0.78), false, 1.0)
	if _font != null:
		draw_string(_font, panel.position + Vector2(8.0, 17.0), "载货导航" if _cargo_used else ("末区闸口" if finished else "选择区域"),
			HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.92, 0.95, 0.98))

	_draw_action(planet_rect(), "星球 >", Color("256a59"))
	_draw_action(_menu_rect(0), "声 开" if feedback_options[0] else "声 关")
	_draw_action(_menu_rect(1), "振 开" if feedback_options[1] else "振 关")
	_draw_action(_menu_rect(2), "返回")
	_draw_action(_menu_rect(3), "存档")
	for i in range(_region_list.size()):
		var rect := region_rect(i)
		var entry: Dictionary = _region_list[i]
		var unlocked := i <= _region_unlocked
		var is_current := i == _region_current
		var bg := Color(0.16, 0.20, 0.26, 0.95)
		if is_current:
			bg = Color(0.20, 0.42, 0.30, 0.95)
		elif unlocked:
			bg = Color(0.18, 0.30, 0.24, 0.95)
		else:
			bg = Color(0.12, 0.13, 0.16, 0.95)
		draw_rect(rect, bg, true)
		var border := Color(0.40, 0.46, 0.54)
		if is_current:
			border = Color(0.55, 0.90, 0.65)
		elif unlocked:
			border = Color(0.45, 0.70, 0.55)
		draw_rect(rect, border, false, 1.0)
		if _font == null:
			continue
		var labels := region_labels(i)
		var col := Color("e3fff1") if unlocked else Color("a4b0bf")
		draw_string(_font, rect.position + Vector2(0, 14), labels[0],
			HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, REGION_FONT, col)
		draw_string(_font, rect.position + Vector2(0, 28), labels[1],
			HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, REGION_FONT, Color("9ee3cd") if unlocked else Color("8291a5"))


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
	if not kelp.is_empty() and _water.get("form", 0) == 0 and _feedback.is_empty():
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
	_draw_action(box, label, Color("226655") if kelp.ready else Color("23506c"))


func survey_rect() -> Rect2:
	return Rect2(4, 29, 155, 21)


func _survey_active() -> bool:
	return not survey.is_empty() and _feedback.is_empty() and _water.get("form", 0) == 0


func _draw_survey() -> void:
	var offset: Vector2 = survey.target - _robot_pos
	var target := "%s %.1f格" % [_bearing(offset), offset.length()]
	var label := "勘测 %d/2 · %s >" % [survey.stage + 1, "到达，点此" if survey.ready else target]
	_draw_action(survey_rect(), label, Color("226655") if survey.ready else Color("23506c"))
	# 仅标注真实位置，不把直线提示伪装成绕障路径。
	if Rect2(86, 59, size.x - 156, size.y - 100).has_point(survey_mark):
		draw_circle(survey_mark, 10.0, Color("132c40"), false, 4)
		draw_circle(survey_mark, 10.0, Color("8affd5"), false, 2)


## 新档教学复用地名计时与货舱提示栏；不要同时遮住工坊、水域提示与场地名称。
func cargo_hint() -> String:
	if not _feedback.is_empty():
		return _feedback
	if not kelp.is_empty() and _water.has("tiles") and water_path.is_empty() and _water.hint.is_empty():
		var offset: Vector2 = kelp.target - _robot_pos
		return "点右下角查看采收" if kelp.ready else "藻床 · %s %.1f 格" % [_bearing(offset), offset.length()]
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
		return
	if not kelp.is_empty() and kelp_rect() == survey_rect():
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
	if _waste_initial > 0 and _waste_remaining == 0:
		return "陆地原废已清"
	var scope := "陆地" if _water.get("home", false) else "清理"
	return "%s %d%%  剩 %d 件" % [scope, floori(_restoration * 100.0), _waste_remaining]


func _draw_status() -> void:
	if _font == null:
		return
	var text := native_status()
	if _water.get("form", 0) > 0:
		text = _water.area + (" · 潜航" if _water.form == 2 else " · 浮航")
		_level_name = "水域剩 %d 件" % _water.remaining if _water.home else "水面航行"
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var plate := Rect2(size.x - w - 12.0, 5.0, w + 8.0, 16.0)
	draw_rect(plate, Color(0.08, 0.10, 0.14, 0.80), true)
	draw_string(_font, plate.position + Vector2(4.0, 12.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, HUD_FONT, Color(0.86, 0.91, 0.96))

	if not _level_name.is_empty():
		var lv_text := _level_name
		if _devices > 0:
			lv_text += "  ·  清扫机 %d" % _devices
		var lw := _font.get_string_size(lv_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var lv_rect := Rect2(size.x - lw - 12.0, 22.0, lw + 8.0, 15.0)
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


func _draw_minimap() -> void:
	var origin := Vector2(size.x - MINIMAP_SIZE - MINIMAP_MARGIN, 40.0)
	draw_rect(Rect2(origin, Vector2(MINIMAP_SIZE, MINIMAP_SIZE)), Color(0.06, 0.08, 0.11, 0.82), true)

	if _water.has("tiles"):
		_chart.paint(self, origin, MINIMAP_SIZE, _water, _robot_pos, water_path)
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
		var ink := Color("82e2bc") if side.target <= open_until else Color("687684")
		var line_width := 1.0
		if not hops.is_empty() and side.target == hops.front():
			ink = Color("ffda63")
			line_width = 2.0
		for span in side.spans:
			var axis := Vector2.DOWN if dir.x else Vector2.RIGHT
			var start := origin + (dir + Vector2.ONE) * MINIMAP_SIZE * 0.5 - dir
			draw_line(start + axis * (span.x - 32) * scale,
				start + axis * (span.y - 31) * scale, ink, line_width)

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
	# 区域选择面板打开时，其它按钮全部让位
	if _region_open:
		if planet_rect().has_point(local_pos):
			planet_requested.emit()
			return true
		if _menu_rect(3).has_point(local_pos):
			slots_requested.emit()
			return true
		if _menu_rect(2).has_point(local_pos):
			close_region_select()
			return true
		for option in range(2):
			if _menu_rect(option).has_point(local_pos):
				option_requested.emit(option)
				return true
		for i in range(_region_list.size()):
			if i <= _region_unlocked && region_rect(i).has_point(local_pos):
				region_chosen.emit(i)
				return true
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
	if workshop_rect().has_point(local_pos):
		workshop_requested.emit()
		return true
	if Rect2(size.x - MINIMAP_SIZE - MINIMAP_MARGIN, 40, MINIMAP_SIZE, MINIMAP_SIZE).has_point(local_pos):
		map_requested.emit()
		return true
	if _water.get("form", 0) != 0:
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
