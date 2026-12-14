class_name WorldView
extends Node2D

## 把权威状态画成画面。只读 Simulation 的 query()，不修改任何状态。
## 地面用字符地形层渲染，按相机可见范围裁剪，避免每帧画 4096 格。

const TILE := 16.0
const ROBOT_SPRITE := 24.0
const WASTE_SPRITE := 24.0
const DEPOT := preload("res://assets/industry/logistics_storehouse.png")
const CRATE := preload("res://assets/logistics/shipment_crate.png")
const LINK_BLOCKED := preload("res://assets/logistics/link_blocked.png")
const PLACE_OK := preload("res://assets/logistics/placement_clear.png")
const PLACE_NO := preload("res://assets/logistics/placement_blocked.png")
const AUTO_RULES := preload("res://data/automation_rules.gd")
var layout_preview := {}
var _coast := preload("res://scenes/game/water_view.gd").new()
const SKIMMER := preload("res://assets/equipment/water_skimmer.png")
const SKIMMER_BUBBLES := preload("res://assets/effects/dive_bubble_stamp.png")
const SKIMMING := [
	preload("res://assets/equipment/states/water_skimmer_work_1.png"),
	preload("res://assets/equipment/states/water_skimmer_work_2.png"),
	preload("res://assets/equipment/states/water_skimmer_work_3.png"),
]
const AUXILIARY := preload("res://assets/industry/advanced_recovery_plant.png")
const FIELD_HUB := preload("res://assets/industry/freight_transfer_hub.png")
const FIELD_TINT := Color("ff9db4")
const FIELD_RAIL := Vector2(5, -5)
const REFINERY := preload("res://assets/industry/renewable_refiner.png")
const RESIN := preload("res://assets/materials/bio_resin.png")
const Sites := preload("res://core/refinery_sites.gd")
const HARVESTER := preload("res://assets/industry/riparian_harvester.png")
const HabitatVisuals := preload("res://scenes/game/habitat_visuals.gd")
var _habitat := HabitatVisuals.new()
var _water_habitat := HabitatVisuals.new()
const BENCH := preload("res://assets/industry/fabrication_workbench.png")
const BENCH_II := preload("res://assets/industry/levels/fabrication_workbench_2.png")
const LIGHTS := preload("res://assets/industry/station_status.png")
const FACILITY_SPRITE := Vector2(64.0, 48.0)
const WALK_FPS := 8.0

const GROUND_DIR := "res://assets/ground/"
const WASTE_DIR := "res://assets/waste/"
const ROBOT_DIR := "res://assets/robot/"
const INDUSTRY_DIR := "res://assets/industry/"

var sim: Simulation

var _terrain_rows: Array = []
var _terrain_legend: Dictionary = {}
var _tile_tex: Dictionary = {}
var _waste_tex: Dictionary = {}
var _facility_tex: Texture2D
var _facility_tint := Color(1, 1, 1, 1)
## 整片地面的色调：雪区压冷、都市压灰、温室提亮
var _ground_tint := Color(1, 1, 1, 1)
## 地面叠色：雪区铺冷白、都市压灰，靠叠加而不是乘法才提得亮
var _ground_overlay := Color(1, 1, 1, 0)
var _weather := "clear"
var _weather_time := 0.0
var _blocked_cells: Dictionary = {}
## 每种地形的若干张变体贴图，按格子哈希取用
var _tile_variants: Dictionary = {}
var _robot_idle: Dictionary = {}
var _robot_walk: Dictionary = {}
var _robot_dir := "east"
var _robot_frame := 0
var _walk_time := 0.0
var _moving := false
var _last_pos := Vector2.ZERO
var _has_last := false

## 吸附闪光：每项 { pos: Vector2, t: float }
var _flash_tex: Texture2D
var _flashes: Array = []
const FLASH_FRAMES := 7
const FLASH_LIFE := 0.42

## 吸附拉扯：垃圾本体从原地飞到机器人身上，而不是瞬间消失
var _pulls: Array = []
var _clock := 0.0
const PULL_LIFE := 0.16
const PULL_PARTICLES := 5

## 污染驱动的瓦片替换：同一块沙地会随清理进度变成"恢复中"和"草地"
var _recovering_tex: Dictionary = {}
var _clean_tex: Dictionary = {}
var _pollution := PackedFloat32Array()
var _baseline := PackedFloat32Array()
var _pollution_version := -1

## 自动设备贴图
var _device_tex: Dictionary = {}
const DEVICE_SPRITE := 24.0

var _world_config: Dictionary = {}

## 世界坐标里要画的道具（地标 + 装饰），已按 y 排序
var _scenery: Array = []
var _buff_tex: Dictionary = {}
var _gate_tex: Texture2D
var _flora_tex: Array = []
var _wildlife_tex: Array = []
const PICKUP_SPRITE := 20.0


var preview_only := false
var preview_fleet := []
var navigation := []
const ROCKS := preload("res://assets/props/basalt_rocks.png")
const REEDS := preload("res://assets/props/river_reeds.png")
const BLOOM := preload("res://assets/props/meadow_flowers.png")
const SHRUB := preload("res://assets/props/dry_scrub.png")
const BOULDER := preload("res://assets/props/desert_boulder.png")
const TUFT := preload("res://assets/props/meadow_reeds.png")
const BANK_NORMALS := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const BANK_COLORS := [Color("60bcad"), Color("ace0b8"), Color("bc985e"), Color("e1c378")]
const BANK_HEIGHTS: Array[int] = [-5, -3, -2, 0, 4]

## 主视图和临时预览共享资源。所有视图销毁后自动释放，不持有模拟、场景节点或存档。
class ArtCache extends RefCounted:
	var textures := {}
	var landscapes := {}


const MAX_TEXTURES := 192
const MAX_LANDSCAPES := 4
static var _shared_art: WeakRef
var _art: ArtCache
var _frontier := []
var _banks := []

## 只缓存每块地表的选图和恢复比例；污染、种子和地图均以该视图的模拟为准。
## 8×8 格一块。427×192 长屏含裁剪余量最多约 5×3 块，另留回头路。
const CHUNK_SIZE := 8
const MAX_TERRAIN_CHUNKS := 24


class TerrainChunk extends RefCounted:
	var surfaces: Array[Texture2D] = []
	var underlays: Array[Texture2D] = []
	var recovery := PackedFloat64Array()

	func _init() -> void:
		surfaces.resize(CHUNK_SIZE * CHUNK_SIZE)
		underlays.resize(CHUNK_SIZE * CHUNK_SIZE)
		recovery.resize(CHUNK_SIZE * CHUNK_SIZE)
		recovery.fill(-1.0)  # 从未污染过，不叠脏污或恢复植被。


var _terrain_chunks: Dictionary[Vector2i, TerrainChunk] = {}


func _init() -> void:
	if _shared_art != null:
		_art = _shared_art.get_ref()
	if _art == null:
		_art = ArtCache.new()
		_shared_art = weakref(_art)


func setup(simulation: Simulation, world_config: Dictionary) -> void:
	sim = simulation
	_world_config = world_config
	_terrain_rows = sim.state.water.rows
	_terrain_legend = world_config.get("terrain_legend", {})
	_pollution_version = -1
	_terrain_chunks.clear()
	_flashes.clear()
	_pulls.clear()
	_tile_tex.clear()
	_waste_tex.clear()
	_buff_tex.clear()
	_has_last = false
	_load_textures()
	if _tile_variants.is_empty():
		_build_tile_variants()
	_prepare_frontier()
	var beds := sim.query({"kind": &"habitat_sites"})
	if world_config.get("map_id") in ["level_1", "level_2"]:
		_habitat.setup(world_config, _terrain_rows, _blocked_cells, _scenery)
	else:
		_habitat.bind_profile(beds.get("land", {}), sim.state.water, false)
	_water_habitat.bind_profile(beds.get("water", {}), sim.state.water, true)


func _build_blocked_set() -> void:
	_blocked_cells = {}
	for b in _world_config.get("blocked_cells", []):
		if b is Array && b.size() >= 2:
			_blocked_cells[Vector2i(int(b[0]), int(b[1]))] = true

	for cell in sim.state.water.open_land:
		_blocked_cells.erase(cell)


func _load_textures() -> void:
	_tile_tex["w"] = _try_load(GROUND_DIR + "channel_water.png")
	for ch in _terrain_legend.keys():
		var ground_name: String = str(_terrain_legend[ch])
		var tile := _try_load(GROUND_DIR + ground_name + ".png")
		if tile != null:
			_tile_tex[ch] = tile

	# 垃圾贴图从垃圾定义里读，种类增减不用改代码
	var waste_defs: Dictionary = _world_config.get("waste_defs", {}).duplicate()
	waste_defs.merge(WorldState.Water.GOODS)
	for item_id in waste_defs.keys():
		var def: Dictionary = waste_defs[item_id]
		var tex_path := str(def.get("texture", ""))
		if tex_path.is_empty():
			continue
		var waste := _try_load(tex_path)
		if waste != null:
			_waste_tex[str(item_id)] = waste

	# 处理场外观由地块配置决定，不同区域是不同的建筑
	var facility_path := str(_world_config.get("facility_sprite", ""))
	if facility_path.is_empty():
		facility_path = INDUSTRY_DIR + "starter_recycling_station.png"
	# 处理场：模型全区域统一，只有色调随区域变化
	_facility_tex = _try_load(facility_path)
	if _facility_tex == null:
		_facility_tex = _try_load(INDUSTRY_DIR + "starter_recycling_station.png")
	var tint: Array = _world_config.get("facility_tint", [1.0, 1.0, 1.0])
	if tint.size() >= 3:
		_facility_tint = Color(float(tint[0]), float(tint[1]), float(tint[2]), 1.0)
	_flash_tex = _try_load("res://assets/effects/collection_flash.png")

	# 恢复后的样子取决于区域主题：
	#   grass 长回植被，scrub 变成带草籽的沙地，clean 是整理干净的硬地而不是草地
	var theme := str(_world_config.get("recovery_theme", "grass"))
	_apply_recovery_theme(theme)
	_weather = str(_world_config.get("weather", "clear"))
	var gt: Array = _world_config.get("ground_tint", [1.0, 1.0, 1.0])
	var go: Array = _world_config.get("ground_overlay", [1.0, 1.0, 1.0, 0.0])
	if go.size() >= 4:
		_ground_overlay = Color(float(go[0]), float(go[1]), float(go[2]), float(go[3]))
	if gt.size() >= 3:
		_ground_tint = Color(float(gt[0]), float(gt[1]), float(gt[2]), 1.0)

	for dir_name in ["east", "north", "south", "west"]:
		var dev := _try_load("res://assets/automation/field_collector_" + dir_name + ".png")
		if dev != null:
			_device_tex[dir_name] = dev

	# 增益图标从配置里取，配置改图标不用改代码
	var buff_defs: Dictionary = _world_config.get("buff_defs", {})
	for kind in buff_defs.keys():
		var def: Dictionary = buff_defs[kind]
		var icon_path := str(def.get("icon", ""))
		if icon_path.is_empty():
			continue
		var tex := _try_load(icon_path)
		if tex != null:
			_buff_tex[str(kind)] = tex

	_gate_tex = _try_load("res://assets/automation/return_dock.png")

	if not _robot_idle.is_empty():
		return
	# 恢复后的地表点缀
	for n in ["dune_grass_loose", "fiber_grass_loose", "copper_pine_loose", "coastal_kelp_loose"]:
		var t := _try_load("res://assets/flora/" + n + ".png")
		if t != null:
			_flora_tex.append(t)
	var flower := _try_load("res://assets/props/flower_strip.png")
	if flower != null:
		_flora_tex.append(flower)
	for n in ["meadow_butterfly", "field_mouse", "hedgehog", "river_frog", "meadow_hare", "shore_crab", "dune_lizard", "forest_squirrel"]:
		var t2 := _try_load("res://assets/wildlife/" + n + ".png")
		if t2 != null:
			_wildlife_tex.append(t2)

	for dir_name in ["east", "north", "south", "west"]:
		var idle := _try_load(ROBOT_DIR + "collector_" + dir_name + ".png")
		if idle != null:
			_robot_idle[dir_name] = idle
		var walk := _try_load(ROBOT_DIR + "collector_drive_" + dir_name + ".png")
		if walk != null:
			_robot_walk[dir_name] = walk


## 按区域主题配置"变干净之后"的地表：
##   grass  → 长回植被（河岸、森林、湿地）
##   scrub  → 沙地返青但仍是干旱面貌（沙丘）
##   clean  → 硬地整理干净，只有零星绿缝（工业区、厂区）
## 为每种地形准备几张可互换的贴图，破掉大块纯色
func _build_tile_variants() -> void:
	_tile_variants.clear()
	var table := {
		".": ["sand_plain", "sand_cracked", "sand_worn"],
		",": ["sand_gravel", "sand_cracked"],
		"u": ["sand_ruts", "sand_worn"],
		"#": ["asphalt_plain", "asphalt_cracked"],
		"g": ["grassland_base", "grassland_detail"],
	}
	for ch in table.keys():
		var list: Array = []
		for name in table[ch]:
			var tex := _try_load(GROUND_DIR + str(name) + ".png")
			if tex != null:
				list.append(tex)
		if not list.is_empty():
			_tile_variants[ch] = list


func _apply_recovery_theme(theme: String) -> void:
	_recovering_tex.clear()
	_clean_tex.clear()

	if theme == "clean":
		_recovering_tex["#"] = _try_load(GROUND_DIR + "asphalt_cracked.png")
		_recovering_tex["."] = _try_load(GROUND_DIR + "sand_gravel.png")
		_recovering_tex[","] = _try_load(GROUND_DIR + "sand_gravel.png")
		_recovering_tex["u"] = _try_load(GROUND_DIR + "sand_worn.png")
		_recovering_tex["g"] = _try_load(GROUND_DIR + "meadow_corner.png")
		_clean_tex["#"] = _try_load(GROUND_DIR + "asphalt_loading_strip.png")
		_clean_tex["."] = _try_load(GROUND_DIR + "sand_gravel.png")
		_clean_tex[","] = _try_load(GROUND_DIR + "sand_worn.png")
		_clean_tex["u"] = _try_load(GROUND_DIR + "asphalt_plain.png")
		_clean_tex["g"] = _try_load(GROUND_DIR + "meadow_corner.png")
		return

	if theme == "paved":
		# 都市废墟：清干净之后要和周围地面同一个色系。
		# 之前用 ruin_base（灰色）会在地面上砸出一块块灰斑，非常跳。
		# 现在只用同色系的碎石/车辙，靠纹理变化而不是靠颜色变化表达"收拾过了"。
		_recovering_tex["."] = _try_load(GROUND_DIR + "sand_gravel.png")
		_recovering_tex[","] = _try_load(GROUND_DIR + "sand_gravel.png")
		_recovering_tex["u"] = _try_load(GROUND_DIR + "sand_worn.png")
		_recovering_tex["g"] = _try_load(GROUND_DIR + "sand_dry_grass.png")
		_clean_tex["."] = _try_load(GROUND_DIR + "sand_worn.png")
		_clean_tex[","] = _try_load(GROUND_DIR + "sand_cracked.png")
		_clean_tex["u"] = _try_load(GROUND_DIR + "sand_gravel.png")
		_clean_tex["g"] = _try_load(GROUND_DIR + "meadow_corner.png")
		return

	if theme == "scrub":
		_recovering_tex["."] = _try_load(GROUND_DIR + "sand_recovering_a.png")
		_recovering_tex[","] = _try_load(GROUND_DIR + "sand_recovering_b.png")
		_recovering_tex["u"] = _try_load(GROUND_DIR + "sand_recovering_a.png")
		_recovering_tex["#"] = _try_load(GROUND_DIR + "sand_recovering_b.png")
		_recovering_tex["g"] = _try_load(GROUND_DIR + "sand_dry_grass.png")
		_clean_tex["."] = _try_load(GROUND_DIR + "sand_dry_grass.png")
		_clean_tex[","] = _try_load(GROUND_DIR + "grassland_base.png")
		_clean_tex["u"] = _try_load(GROUND_DIR + "sand_dry_grass.png")
		_clean_tex["#"] = _try_load(GROUND_DIR + "sand_dry_grass.png")
		_clean_tex["g"] = _try_load(GROUND_DIR + "grassland_detail.png")
		return

	# grass：默认，沙地 → 稀疏草 → 茂密草
	_recovering_tex["."] = _try_load(GROUND_DIR + "sand_recovering_a.png")
	_recovering_tex[","] = _try_load(GROUND_DIR + "sand_recovering_b.png")
	_recovering_tex["u"] = _try_load(GROUND_DIR + "sand_recovering_a.png")
	_recovering_tex["#"] = _try_load(GROUND_DIR + "meadow_edge.png")
	_recovering_tex["g"] = _try_load(GROUND_DIR + "grassland_detail.png")
	_clean_tex["."] = _try_load(GROUND_DIR + "riparian_grass.png")
	_clean_tex[","] = _try_load(GROUND_DIR + "meadow_field.png")
	_clean_tex["u"] = _try_load(GROUND_DIR + "meadow_edge.png")
	_clean_tex["#"] = _try_load(GROUND_DIR + "meadow_corner.png")
	_clean_tex["g"] = _try_load(GROUND_DIR + "grassland_detail.png")


func _try_load(path: String) -> Texture2D:
	if _art.textures.has(path):
		return _art.textures[path]
	if not ResourceLoader.exists(path):
		push_warning("贴图缺失: " + path)
		return null
	var res: Resource = load(path)
	if res is Texture2D:
		if _art.textures.size() >= MAX_TEXTURES:
			_art.textures.erase(_art.textures.keys()[0])
		_art.textures[path] = res
		return res as Texture2D
	return null


func _process(delta: float) -> void:
	_clock += delta
	if preview_only:
		queue_redraw()
		return
	_update_robot_anim(delta)
	_update_flashes(delta)
	_update_pulls(delta)
	queue_redraw()


## 在某个世界坐标播放一次吸附闪光
func flash_pickup(world_pos: Vector2) -> void:
	_flashes.append({"pos": world_pos, "t": 0.0})


## 垃圾被吸走时的拉扯动画：本体飞向机器人，带一串粒子
func pull_waste(item_id: String, from_pos: Vector2, to_pos: Vector2) -> void:
	if not _waste_tex.has(item_id):
		return
	_pulls.append({
		"tex": _waste_tex[item_id],
		"from": from_pos,
		"to": to_pos,
		"t": 0.0,
		"seed": float(_pulls.size() * 37 % 17) * 0.37,
	})


## 当前是否还有正在飞的垃圾，调试与截图用
func has_active_pull() -> bool:
	return not _pulls.is_empty()


func _update_pulls(delta: float) -> void:
	if _pulls.is_empty():
		return
	var kept: Array = []
	for item in _pulls:
		var p: Dictionary = item
		p["t"] = float(p["t"]) + delta / PULL_LIFE
		if float(p["t"]) < 1.0:
			kept.append(p)
	_pulls = kept


func _draw_pulls() -> void:
	for item in _pulls:
		var p: Dictionary = item
		var t: float = clampf(float(p["t"]), 0.0, 1.0)
		# 先慢后快再收尾，像被吸过去
		var ease_t: float = t * t * (3.0 - 2.0 * t)
		var from_pos: Vector2 = p["from"]
		var to_pos: Vector2 = p["to"]
		var pos: Vector2 = from_pos.lerp(to_pos, ease_t) * TILE
		var scale: float = lerpf(1.0, 0.45, ease_t)
		var size: float = WASTE_SPRITE * scale
		var alpha: float = 1.0 if t < 0.75 else (1.0 - (t - 0.75) / 0.25)
		var tex: Texture2D = p["tex"]
		draw_texture_rect(tex, Rect2(pos - Vector2(size, size) * 0.5, Vector2(size, size)),
			false, Color(1.0, 1.0, 1.0, alpha))

		# 沿路径拖出的小粒子
		var seed_v: float = float(p["seed"])
		for i in range(PULL_PARTICLES):
			var pt: float = maxf(0.0, ease_t - 0.06 * float(i + 1))
			var pp: Vector2 = from_pos.lerp(to_pos, pt) * TILE
			var wobble := Vector2(sin(seed_v + float(i) * 2.1), cos(seed_v + float(i) * 1.7)) * (2.0 + float(i))
			var dot_alpha: float = alpha * (0.75 - 0.12 * float(i))
			if dot_alpha > 0.0:
				draw_circle(pp + wobble, 1.6 - float(i) * 0.18,
					Color(1.0, 0.92, 0.62, dot_alpha))


func _update_flashes(delta: float) -> void:
	if _flashes.is_empty():
		return
	var kept: Array = []
	for fx in _flashes:
		var item: Dictionary = fx
		item["t"] = float(item["t"]) + delta
		if float(item["t"]) < FLASH_LIFE:
			kept.append(item)
	_flashes = kept


func _draw_pickups(pickups: Array, rect: Rect2) -> void:
	for row in pickups:
		var p: Dictionary = row
		var kind := str(p.get("kind", ""))
		if not _buff_tex.has(kind):
			continue
		var tex: Texture2D = _buff_tex[kind]
		var pos: Vector2 = p.get("position", Vector2.ZERO) * TILE
		var dest := Rect2(pos - Vector2(PICKUP_SPRITE, PICKUP_SPRITE) * 0.5,
			Vector2(PICKUP_SPRITE, PICKUP_SPRITE))
		if not rect.intersects(dest.grow(12.0)):
			continue
		var is_bad := bool(p.get("is_debuff", false))
		var core := Color(0.95, 0.32, 0.28) if is_bad else Color(0.45, 0.92, 0.62)
		# 呼吸光圈：让增益在地图上一眼能看见
		var pulse := 0.5 + 0.5 * sin(_clock * 4.0 + float(int(pos.x + pos.y)))
		draw_circle(pos, PICKUP_SPRITE * (0.95 + 0.35 * pulse), Color(core.r, core.g, core.b, 0.16))
		draw_circle(pos, PICKUP_SPRITE * 0.72, Color(core.r, core.g, core.b, 0.30))
		draw_arc(pos, PICKUP_SPRITE * (0.95 + 0.5 * pulse), 0.0, TAU, 20, Color(core.r, core.g, core.b, 0.85), 1.5)
		draw_texture_rect(tex, dest, false)
		# 减益额外加一个警示角标
		if is_bad:
			draw_rect(Rect2(pos + Vector2(-3.0, -PICKUP_SPRITE * 0.75), Vector2(6.0, 3.0)),
				Color(0.95, 0.55, 0.45, 0.95), true)


func _draw_gate(rect: Rect2) -> void:
	if sim == null or _gate_tex == null:
		return
	if not sim.is_gate_active():
		return
	var pos: Vector2 = sim.gate_position() * TILE
	var dest := Rect2(pos - Vector2(28.0, 28.0), Vector2(56.0, 56.0))
	if rect.intersects(dest):
		draw_texture_rect(_gate_tex, dest, false)


## 恢复土地上零星的草与动物
func _draw_recovery_decor(x: int, y: int, cell: Rect2) -> void:
	var h := _hash01(x * 17 + 5, y * 31 + 11)
	if h < 0.045 && not _flora_tex.is_empty():
		var idx := int(h * 20000.0) % _flora_tex.size()
		var ft: Texture2D = _flora_tex[idx]
		draw_texture_rect(ft, Rect2(cell.position - Vector2(4.0, 6.0), Vector2(24.0, 24.0)), false)
	elif h > 0.9975 && not _wildlife_tex.is_empty():
		var widx := int(h * 100000.0) % _wildlife_tex.size()
		var wt: Texture2D = _wildlife_tex[widx]
		draw_texture_rect(wt, Rect2(cell.position - Vector2(2.0, 2.0), Vector2(20.0, 20.0)), false)


func _draw_flashes() -> void:
	if _flash_tex == null or _flashes.is_empty():
		return
	for fx in _flashes:
		var item: Dictionary = fx
		var t := float(item["t"]) / FLASH_LIFE
		var frame := int(t * float(FLASH_FRAMES))
		frame = clampi(frame, 0, FLASH_FRAMES - 1)
		var pos: Vector2 = item["pos"] * TILE
		var dest := Rect2(pos - Vector2(WASTE_SPRITE, WASTE_SPRITE) * 0.5, Vector2(WASTE_SPRITE, WASTE_SPRITE))
		var src := Rect2(float(frame) * ROBOT_SPRITE, 0.0, ROBOT_SPRITE, ROBOT_SPRITE)
		draw_texture_rect_region(_flash_tex, dest, src)


func _update_robot_anim(delta: float) -> void:
	if sim == null:
		return
	var view := sim.query({"kind": &"collection"})
	var robot: Dictionary = view.get("robot", {})
	var pos: Vector2 = robot.get("position", Vector2.ZERO)

	if _has_last:
		var d: Vector2 = pos - _last_pos
		if d.length() > 0.001:
			_moving = true
			_walk_time += delta
			if absf(d.x) > absf(d.y):
				_robot_dir = "east" if d.x > 0.0 else "west"
			else:
				_robot_dir = "south" if d.y > 0.0 else "north"
			_robot_frame = int(_walk_time * WALK_FPS) % 4
		else:
			_moving = false
			_walk_time = 0.0
			_robot_frame = 0

	_last_pos = pos
	_has_last = true


func _draw() -> void:
	if sim == null:
		return
	var view := sim.query({"kind": &"collection"})
	_refresh_pollution(view)
	var rect := _visible_world_rect()
	_draw_terrain(rect)
	_draw_water_motion(rect)
	_draw_scenery(rect)
	if _habitat.active and _habitat.sites.is_empty():
		_habitat.draw_on(self, view.populations, rect, _clock)
	_coast.draw_coast(self, sim.state.water, rect, sim.state.tick)
	_water_habitat.draw_sites(self, view.get("water_populations", {}), rect)
	_draw_kelp_float(view.get("kelp_farm", {}), rect)
	_draw_wastes(view.water.finds, rect)
	if view.water.home:
		_draw_skimmer(view.get("skimmer", {}), rect)
	_draw_frontier(rect)
	_habitat.draw_sites(self, view.populations, rect)
	# 真实安装后的栖地附件，仅作地表标记；不增加实体碰撞，也不暗示正在运行。
	var harvester: Dictionary = view.get("harvester", {})
	if not harvester.is_empty():
		var anchor: Vector2 = harvester.site * TILE
		if rect.grow(32).has_point(anchor):
			draw_texture(HARVESTER, anchor - Vector2(23, 28))
	if not navigation.is_empty():
		for i in navigation.size():
			var dot: Vector2 = navigation[i] * TILE
			if rect.has_point(dot):
				draw_circle(dot, 3, Color("503b25"))
				draw_circle(dot, 2, Color("ffdd73"))
				if i > 0:
					draw_circle((dot + navigation[i - 1] * TILE) * 0.5, 1, Color("ffe68e"))
	_draw_auxiliary_line(view.get("auxiliary", {}).get("link", {}))
	_draw_sorting(view.get("sorting", {}))
	_draw_routes(view.get("depots", []))
	var field: Dictionary = view.get("field_station", {})
	if not field.is_empty():
		var color := Color("ff805e") if field.blocked else FIELD_TINT
		_route(field.path, color if field.enabled or field.blocked else Color("8c9ba9"), not field.enabled, FIELD_RAIL)
	_draw_station(view.get("refinery", {}))
	_draw_auxiliary(view.get("auxiliary", {}))
	var workbench := _bench_texture(view)
	_draw_facilities(view.get("facilities", []), rect, view.get("processing", {}), workbench)
	_draw_bins(view.get("sorting", {}))
	_draw_field_station(field, rect)
	_draw_wastes(view.get("waste", []), rect)
	_draw_pickups(view.get("pickups", []), rect)
	if preview_only:
		_draw_devices(preview_fleet, rect)
		return
	_draw_devices(view.get("devices", []), rect)
	_draw_gate(rect)
	_draw_robot(view.get("robot", {}))
	_draw_pulls()
	_draw_flashes()
	_draw_weather()
	_draw_layout(workbench)


func _build_scenery() -> void:
	_scenery = []
	for kind in ["landmarks", "decorations", "buildings"]:
		for item: Dictionary in _world_config.get(kind, []):
			var rel := str(item.get("sprite", ""))
			if rel.is_empty():
				continue
			var tex := _try_load("res://assets/" + rel.trim_prefix("assets/"))
			if tex != null:
				_scenery.append({"tex": tex, "pos": Vector2(float(item.get("x", 0.0)), float(item.get("y", 0.0)))})
	_scenery.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["pos"].y) < float(b["pos"].y))


## 预览转为主区时复用静态景物。同一区号也要校验地形和边界，避免不同种子串图。
func _prepare_frontier() -> void:
	var id := sim.state.level_id
	var water := sim.state.water
	var cached: Dictionary = _art.landscapes.get(id, {})
	_art.landscapes.erase(id)
	var geometry := [_terrain_rows, water.edge_rocks, water.roads, water.open_land,
		_world_config.get("blocked_cells", []), _world_config.get("landmarks", []),
		_world_config.get("decorations", []), _world_config.get("buildings", [])]
	if not cached.is_empty() and cached.geometry == geometry:
		_blocked_cells = cached.blocked
		_scenery = cached.scenery
		_frontier = cached.frontier
		_banks = cached.banks
	else:
		_build_blocked_set()
		_build_scenery()
		_frontier = []
		_banks = []
		_build_frontier()
		cached = {"geometry": geometry.duplicate(true), "blocked": _blocked_cells,
			"scenery": _scenery, "frontier": _frontier, "banks": _banks}
	if _art.landscapes.size() >= MAX_LANDSCAPES:
		_art.landscapes.erase(_art.landscapes.keys()[0])
	_art.landscapes[id] = cached


## 以砾石标出实心山岩，开阔地只铺低矮草丛。
func _build_frontier() -> void:
	var water := sim.state.water
	for cell: Vector2i in water.edge_rocks:
		var h := _hash01(cell.x, cell.y)
		var size := 21 + int(h * 10)
		var foot := cell * int(TILE) + Vector2i(5 + int(h * 7), 12 + int(h * 6))
		var tex := ROCKS if h > 0.42 else BOULDER
		var box := Rect2i(foot - Vector2i(size >> 1, size - 2), Vector2i(size, size))
		_frontier.append([tex, box])
		if h > 0.53:
			_frontier.append([TUFT, Rect2i(foot - Vector2i(11, 7), Vector2i(12, 12))])
	for side in water.roads:
		var dir: Vector2i = side.dir
		var start := Vector2i(63 if dir.x > 0 else 0, 63 if dir.y > 0 else 0)
		var axis := Vector2i.DOWN if dir.x else Vector2i.RIGHT
		for k in range(1, 63):
			var cell := start + axis * k
			var h := _hash01(cell.x + 9, cell.y + 3)
			var rush: bool = side.kind[k] == "W"
			if h > (0.37 if rush else 0.22) or side.kind[k] == "R":
				continue
			var anchor := cell - dir * (1 if rush else int(h * 10))
			var tex := REEDS if rush else (BLOOM if side.ground[k] == "g" else SHRUB)
			if not rush and _terrain_rows[anchor.y][anchor.x] == "w":
				continue
			var pos := anchor * int(TILE) + Vector2i(int(h * 15), 2)
			var extent := 11 + int(h * 24)
			if not rush and h < 0.11:
				tex = TUFT
			_frontier.append([tex, Rect2i(pos, Vector2i(extent, extent))])
	_frontier.sort_custom(func(a, b): return a[1].end.y < b[1].end.y)
	# 湾口与内陆水面使用同一套岸线，接壤的水格不绘制边沿。
	for y in _terrain_rows.size():
		var row: String = _terrain_rows[y]
		var x := row.find("w")
		while x >= 0:
			var cell := Vector2i(x, y)
			for normal: Vector2i in BANK_NORMALS:
				var next := cell + normal
				if next.y >= 0 and next.y < _terrain_rows.size() and next.x >= 0 and next.x < row.length():
					if _terrain_rows[next.y][next.x] != "w":
						var along := Vector2i(absi(normal.y), absi(normal.x))
						var start := cell * 16 + normal.max(Vector2i.ZERO) * 16
						_banks.append([Rect2(start, along * 16).grow(8), start, normal, null])
			x = row.find("w", x + 1)


## 首次进入视野时才展开每段岸线的 16 个矩形，颜色按原绘制顺序循环。
func _bank_strips(start: Vector2i, normal: Vector2i) -> Array[Rect2]:
	var along := Vector2i(absi(normal.y), absi(normal.x))
	var strips: Array[Rect2] = []
	for i in range(0, 16, 4):
		var p := start + along * i
		var depth := roundi(2.5 * sin(p.x * 0.19 + p.y * 0.24) + sin(p.x * 0.44 + p.y * 0.38))
		for j in BANK_COLORS.size():
			var a := p + normal * (BANK_HEIGHTS[j] + depth)
			var b := p + along * 4 + normal * (BANK_HEIGHTS[j + 1] + depth)
			strips.append(Rect2(a, b - a).abs())
	return strips


func _draw_frontier(rect: Rect2) -> void:
	for bank in _banks:
		if not rect.intersects(bank[0]):
			continue
		if bank[3] == null:
			bank[3] = _bank_strips(bank[1], bank[2])
		var strips: Array[Rect2] = bank[3]
		for i in strips.size():
			draw_rect(strips[i], BANK_COLORS[i % BANK_COLORS.size()])
	for item in _frontier:
		var box := Rect2(item[1])
		if rect.intersects(box):
			draw_texture_rect(item[0], box, false)


## 天气层：不同区域有不同的天候，是区分"这是哪"最快的视觉信号
func _draw_weather() -> void:
	if _weather == "clear":
		return
	var view := get_viewport_rect().size
	var cam := get_viewport().get_camera_2d()
	var origin := Vector2.ZERO
	if cam != null:
		origin = cam.get_screen_center_position() - view * 0.5
	var area := Rect2(origin, view)

	match _weather:
		"overcast":
			draw_rect(area, Color(0.22, 0.26, 0.34, 0.14), true)
		"rain":
			# 雨要"下着"而不是"刷屏"：条数少、速度慢、透明度低
			draw_rect(area, Color(0.16, 0.24, 0.36, 0.20), true)
			# 每滴雨用哈希定横坐标与相位，再用各自的落速，
			# 避免等差取模导致所有雨丝挤在同一两条竖线上
			var drops := 26
			for i in range(drops):
				var hx := _hash01(i * 3 + 1, 17)
				var hy := _hash01(i * 5 + 2, 41)
				var hs := 90.0 + _hash01(i * 7 + 3, 73) * 70.0
				var x := origin.x + hx * view.x
				var y := origin.y + fmod(hy * view.y + _clock * hs, view.y)
				draw_line(Vector2(x, y), Vector2(x - 1.6, y + 6.0),
					Color(0.74, 0.86, 1.0, 0.22), 1.0)
			# 地面上浅浅的水痕，雨停时也不突兀
			for i in range(10):
				var px := origin.x + _hash01(i * 11 + 5, 91) * view.x
				var py := origin.y + _hash01(i * 13 + 7, 113) * view.y
				var phase := _hash01(i * 17 + 9, 137) * TAU
				draw_circle(Vector2(px, py), 3.0 + sin(_clock * 2.0 + phase) * 1.2,
					Color(0.72, 0.84, 0.96, 0.06))
		"sandstorm":
			draw_rect(area, Color(0.52, 0.38, 0.16, 0.22), true)
			# 横向沙尘条
			for i in range(34):
				var seed_s := float(i) * 7.331
				var y2 := origin.y + fmod(seed_s * 53.0, view.y)
				var x2 := origin.x + fmod(seed_s * 91.0 + _clock * 260.0, view.x + 120.0) - 60.0
				draw_line(Vector2(x2, y2), Vector2(x2 + 26.0, y2 + 1.0),
					Color(0.86, 0.72, 0.46, 0.20), 1.0)
		"snow":
			# 雪：小、慢、疏，靠下落速度差和左右轻摆出层次，不加任何雾态遮挡
			draw_rect(area, Color(0.72, 0.80, 0.92, 0.10), true)
			var flakes := 46
			for i in range(flakes):
				var fx := _hash01(i * 3 + 11, 19)
				var fy := _hash01(i * 5 + 13, 43)
				var fs := 16.0 + _hash01(i * 7 + 17, 79) * 22.0
				var sway := sin(_clock * (0.6 + _hash01(i * 9 + 19, 97)) + float(i)) * 3.0
				var x := origin.x + fx * view.x + sway
				var y := origin.y + fmod(fy * view.y + _clock * fs, view.y)
				var size := 1.0 + _hash01(i * 11 + 23, 131) * 1.2
				draw_rect(Rect2(Vector2(x, y), Vector2(size, size)),
					Color(0.96, 0.98, 1.0, 0.55))
			# 地面薄薄一层积雪的暗示
			draw_rect(area, Color(0.90, 0.94, 1.0, 0.05), true)


## 污染场只在版本变化时拷一份，避免每帧复制 4096 个浮点
func _refresh_pollution(view: Dictionary) -> void:
	var pv := int(view.get("pollution_version", -1))
	if pv == _pollution_version:
		return
	_pollution_version = pv
	# 邻区拾取同样会改变污染。平滑核跨区块取样，版本变化后按需重建。
	_terrain_chunks.clear()
	_pollution = sim.copied_pollution()
	_baseline = sim.copied_pollution_baseline()


func _pollution_at(x: int, y: int) -> float:
	if _pollution.is_empty():
		return 0.0
	var w := int(_world_config.get("map_width", 64))
	var idx := y * w + x
	if idx < 0 || idx >= _pollution.size():
		return 0.0
	return _pollution[idx]


func _baseline_at(x: int, y: int) -> float:
	if _baseline.is_empty():
		return 0.0
	var w := int(_world_config.get("map_width", 64))
	var idx := y * w + x
	if idx < 0 || idx >= _baseline.size():
		return 0.0
	return _baseline[idx]


## 3x3 邻域平均：避免相邻格子各自切换瓦片造成棋盘格
func _smoothed_pollution(x: int, y: int) -> float:
	return (_pollution_at(x, y) * 4.0
		+ _pollution_at(x - 1, y) + _pollution_at(x + 1, y)
		+ _pollution_at(x, y - 1) + _pollution_at(x, y + 1)
		+ _pollution_at(x - 1, y - 1) + _pollution_at(x + 1, y - 1)
		+ _pollution_at(x - 1, y + 1) + _pollution_at(x + 1, y + 1)) / 12.0


## 稳定的伪随机，用于抖动过渡（同一格每帧结果一致，画面才不会闪）
func _hash01(x: int, y: int) -> float:
	var n: int = (x * 73856093) ^ (y * 19349663)
	n = (n ^ (n >> 13)) * 1274126177
	return float(n & 0xFFFF) / 65535.0


## 恢复程度 0~1：该格被清掉的比例
func _recovery_ratio(pollution_value: float, baseline: float) -> float:
	if baseline <= 0.02:
		return 0.0
	return clampf(1.0 - pollution_value / baseline, 0.0, 1.0)


func _tile_texture(ch: String, pollution_value: float, baseline: float, dither: float,
		blocked: bool = false, variant: int = 0) -> Texture2D:
	# 沥青硬地永不参与"恢复"：在硬化路面上捡走垃圾，地面还是硬化路面。
	# 阻挡格同理——它们的样子一变，玩家就会看到"能走的草地其实是空气墙"。
	if ch == "#" || blocked:
		return _variant_tex(ch, variant)

	# 从没脏过的格子保持原地貌，不参与"恢复"
	if baseline <= 0.02:
		var raw := _variant_tex(ch, variant)
		if raw != null:
			return raw
		return null

	var ratio := _recovery_ratio(pollution_value, baseline)
	# 抖动过渡：恢复得越多，翻成草的格子越多，边界不会是一条直线
	if ratio >= dither && _clean_tex.has(ch):
		var clean: Texture2D = _clean_tex[ch]
		if clean != null:
			return clean
	if ratio >= dither * 0.55 && _recovering_tex.has(ch):
		var mid: Texture2D = _recovering_tex[ch]
		if mid != null:
			return mid
	return _variant_tex(ch, variant)


## 同一地形来回换贴图，避免大片沙地像抹平的一块板
func _variant_tex(ch: String, variant: int) -> Texture2D:
	var variants: Array = _tile_variants.get(ch, [])
	if variants.is_empty():
		return _tile_tex.get(ch, null)
	return variants[variant % variants.size()]


func _visible_world_rect() -> Rect2:
	var size := get_viewport_rect().size
	var cam := get_viewport().get_camera_2d()
	var center := Vector2.ZERO
	if cam != null:
		center = cam.get_screen_center_position() - global_position
	else:
		center = size * 0.5
	var half := size * 0.5
	return Rect2(center - half - Vector2(TILE, TILE), size + Vector2(TILE, TILE) * 2.0)


## 按访问顺序淘汰；不要把依赖局部污染的区块放入主区和邻区共享的 ArtCache。
func _terrain_chunk(key: Vector2i) -> TerrainChunk:
	var chunk: TerrainChunk = _terrain_chunks.get(key)
	if chunk != null:
		_terrain_chunks.erase(key)
	else:
		chunk = _build_terrain_chunk(key * CHUNK_SIZE)
		if _terrain_chunks.size() >= MAX_TERRAIN_CHUNKS:
			_terrain_chunks.erase(_terrain_chunks.keys()[0])
	_terrain_chunks[key] = chunk
	return chunk


func _build_terrain_chunk(origin: Vector2i) -> TerrainChunk:
	var chunk := TerrainChunk.new()
	for y in range(origin.y, mini(origin.y + CHUNK_SIZE, _terrain_rows.size())):
		var row: String = _terrain_rows[y]
		for x in range(origin.x, mini(origin.x + CHUNK_SIZE, row.length())):
			var index := (y - origin.y) * CHUNK_SIZE + x - origin.x
			var ch := row[x]
			var baseline := _baseline_at(x, y)
			var blocked := _blocked_cells.has(Vector2i(x, y))
			var value := _smoothed_pollution(x, y) if baseline > 0.02 else 0.0
			var variant := int(_hash01(x * 7 + 3, y * 13 + 5) * 7.0)
			var tex := _tile_texture(ch, value, baseline, _hash01(x, y), blocked, variant)
			chunk.surfaces[index] = tex
			if baseline > 0.02:
				chunk.recovery[index] = _recovery_ratio(value, baseline)
				if ch != "#" and not blocked:
					chunk.underlays[index] = _tile_tex.get(ch, tex)
	return chunk


func _draw_terrain(rect: Rect2) -> void:
	if _terrain_rows.is_empty():
		return
	var x0 := maxi(0, floori(rect.position.x / TILE))
	var y0 := maxi(0, floori(rect.position.y / TILE))
	var x1 := mini(str(_terrain_rows[0]).length() - 1, ceili(rect.end.x / TILE))
	var y1 := mini(_terrain_rows.size() - 1, ceili(rect.end.y / TILE))
	if x1 < x0 or y1 < y0:
		return

	# 装饰会越过相邻格，保持原先逐行从左到右的覆盖顺序，不逐块绘制。
	var chunk: TerrainChunk
	for y in range(y0, y1 + 1):
		var offset := (y % CHUNK_SIZE) * CHUNK_SIZE
		for x in range(x0, x1 + 1):
			if x == x0 or x % CHUNK_SIZE == 0:
				chunk = _terrain_chunk(Vector2i(x, y) / CHUNK_SIZE)
			var index := offset + x % CHUNK_SIZE
			var tex := chunk.surfaces[index]
			if tex == null:
				continue
			var cell := Rect2(Vector2(x * TILE, y * TILE), Vector2(TILE, TILE))
			var ratio := chunk.recovery[index]
			var underlay := chunk.underlays[index]
			if underlay != null:
				draw_texture_rect(underlay, cell, false, _ground_tint)
				var blend := clampf(0.45 + ratio * 0.55, 0.0, 1.0)
				draw_texture_rect(tex, cell, false, Color(_ground_tint.r, _ground_tint.g, _ground_tint.b, blend))
			else:
				draw_texture_rect(tex, cell, false, _ground_tint)
			if _ground_overlay.a > 0.0:
				draw_rect(cell, _ground_overlay, true)
			if ratio >= 0.0 and ratio < 0.85:
				var a: float = (1.0 - ratio) * 0.30
				draw_rect(cell, Color(0.30, 0.22, 0.10, a), true)
			if ratio > 0.82 and not _habitat.active:
				_draw_recovery_decor(x, y, cell)


## 水面流动：在静水格上叠两道缓慢横移的亮线，
## 代价只是一格两条细线，但整片水域会"活"起来
func _draw_water_motion(rect: Rect2) -> void:
	if _terrain_rows.is_empty():
		return
	var row_count: int = _terrain_rows.size()
	var col_count: int = str(_terrain_rows[0]).length()
	var x0: int = maxi(0, int(floor(rect.position.x / TILE)))
	var y0: int = maxi(0, int(floor(rect.position.y / TILE)))
	var x1: int = mini(col_count - 1, int(ceil(rect.end.x / TILE)))
	var y1: int = mini(row_count - 1, int(ceil(rect.end.y / TILE)))

	for y in range(y0, y1 + 1):
		var row: String = str(_terrain_rows[y])
		for x in range(x0, x1 + 1):
			if x >= row.length():
				continue
			var ch := row[x]
			if ch != "w" and ch != "~":
				continue
			# 只用一部分格子画波纹，密度够看又不至于糊成一片
			var h := _hash01(x * 3 + 7, y * 5 + 11)
			if h > 0.55:
				continue
			var cell := Rect2(Vector2(x * TILE, y * TILE), Vector2(TILE, TILE))
			var phase := _clock * (0.22 + h * 0.35) + h * 10.0
			for i in range(2):
				var t := fmod(phase + float(i) * 0.5, 1.0)
				var ry := cell.position.y + TILE * (0.30 + 0.34 * float(i)) + sin(t * TAU) * 1.2
				var rx := cell.position.x + TILE * (t * 1.2 - 0.1)
				var length := TILE * 0.34
				var alpha: float = 0.10 + 0.10 * sin(t * PI)
				draw_line(Vector2(rx, ry), Vector2(rx + length, ry),
					Color(0.86, 0.95, 1.0, alpha), 1.0)


## 地标与装饰：以底部中心对齐到世界坐标，超出视野的直接跳过
func _draw_scenery(rect: Rect2) -> void:
	for item in _scenery:
		var row: Dictionary = item
		var tex: Texture2D = row["tex"]
		var pos: Vector2 = row["pos"] * TILE
		var dest := Rect2(pos - Vector2(tex.get_width() * 0.5, float(tex.get_height())),
			Vector2(tex.get_width(), tex.get_height()))
		if rect.intersects(dest):
			draw_texture_rect(tex, dest, false)


## 只有真实首区有这台升级设备。用同一帧的只读视图为现场和迁址虚影选择贴图。
func _bench_texture(collection: Dictionary) -> Texture2D:
	return BENCH_II if collection.get("bench_here", false) and collection.get("bench_level", 1) == 2 else BENCH


static func bench_rect(pos: Vector2) -> Rect2:
	return Rect2(pos + Vector2(34, -60), Vector2(48, 36))


static func bench_tag(pos: Vector2) -> Rect2:
	return Rect2(pos + Vector2(82, -39), Vector2(38, 12))


## 右侧小地图会压住旧的长名称。只缩短二级铭牌，保留完整点按范围。
func _bench_badge(pos: Vector2) -> Rect2:
	return Rect2(bench_tag(pos).position, Vector2(15, 12))


static func plant_rect(pos: Vector2) -> Rect2:
	return Rect2(pos - Vector2(FACILITY_SPRITE.x * 0.5, FACILITY_SPRITE.y), FACILITY_SPRITE)


## 分拣两源各自错开 3 像素，中心仍留给普通场直送和树脂专线；格长只取真实线路。
func _draw_sorting(board: Dictionary) -> void:
	for line in board.get("lines", []):
		var wet: bool = line.source == "wet"
		var offset := Vector2.ONE * (3.0 if wet else -3.0)
		var tint := Color("73b9ff") if wet else Color("ffc15c")
		if not line.enabled:
			tint = Color("84919e")
		elif line.reason == &"full":
			tint = Color("ff805e")
		_route(line.path, tint, false, offset)
		if line.packet > 0:
			var progress: float = line.length * (1.0 - float(line.remaining) / line.ticks)
			var i := clampi(floori(progress), 0, line.path.size() - 2)
			var point: Vector2 = line.path[i].lerp(line.path[i + 1], progress - i)
			var box := Rect2(point * TILE + offset - Vector2(5, 5), Vector2(10, 10))
			draw_rect(box.grow(1), tint)
			draw_texture_rect(CRATE, box, false)


func _draw_bins(board: Dictionary) -> void:
	for bin in board.get("bins", {}).values():
		var box := Rect2(bin.position * TILE - Vector2(13, 11), Vector2(26, 12))
		var filled: bool = bin.used > 0
		draw_rect(box, Color("132437"))
		draw_rect(box, Color("ffcf78") if filled else Color("77a5b0"), false, 1)
		draw_texture_rect(CRATE, Rect2(box.position + Vector2(1, 1), Vector2(11, 10)), false)
		draw_string(ThemeDB.fallback_font, box.position + Vector2(12, 9), str(bin.used),
			HORIZONTAL_ALIGNMENT_CENTER, 13, 10, Color("ffdd91") if filled else Color("c2d2dc"))


func _route(path: Array, color: Color, preview: bool, offset := Vector2.ZERO) -> void:
	for i in range(1, path.size()):
		var a: Vector2 = path[i - 1] * TILE + offset
		var b: Vector2 = path[i] * TILE + offset
		if preview:
			draw_dashed_line(a, b, Color("422c21"), 4, 4)
			draw_dashed_line(a, b, color, 2, 4)
		else:
			draw_line(a, b, Color("152535"), 4)
			draw_line(a, b, color, 2)
			var middle := (a + b) / 2
			var dir := (b - a).normalized()
			for side in [-1, 1]:
				draw_line(middle - dir * 2 + dir.orthogonal() * side * 2, middle + dir, color, 1)


func _draw_routes(rows: Array) -> void:
	for d in rows:
		if d.connected:
			_route(d.path, Color("ff805e") if d.blocked else Color("6dedde"), false)
	# 重叠段让新线虚线盖在旧线之上，间隙仍能看到旧线。
	_route(layout_preview.get("path", []), Color("ffd076"), true)
	for line in layout_preview.get("routes", []):
		_route(line.path, Color("ffd076"), true)
	for d in rows:
		var pos: Vector2 = d.pos * TILE
		draw_texture_rect(DEPOT, _depot_rect(pos), false)
		if d.blocked:
			draw_texture_rect(LINK_BLOCKED, Rect2(pos - Vector2(7, 35), Vector2(14, 14)), false)
		if not d.packet.is_empty():
			var progress := float(d.path.size() - 1) - float(d.remaining) / AUTO_RULES.TICKS_PER_CELL
			var index := clampi(floori(progress), 0, d.path.size() - 2)
			var at: Vector2 = d.path[index].lerp(d.path[index + 1], progress - index)
			draw_texture_rect(CRATE, Rect2(at * TILE - Vector2(6, 6), Vector2(12, 12)), false)


static func _depot_rect(pos: Vector2) -> Rect2:
	return Rect2(pos - Vector2(16, 25), Vector2(32, 28))


func _site_frame(box: Rect2, tint: Color) -> void:
	for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2.ONE]:
		var point: Vector2 = box.get_center() + box.size * 0.5 * corner
		var edges := PackedVector2Array([point - Vector2(corner.x * 6, 0), point, point - Vector2(0, corner.y * 6)])
		draw_polyline(edges, Color("122237"), 4)
		draw_polyline(edges, tint, 2)


static func refinery_rect(position_tiles: Vector2) -> Rect2:
	var box := Sites.footprint(position_tiles)
	return Rect2(Vector2(box.position.x * TILE, box.end.y * TILE - 34), Vector2(48, 34))


static func auxiliary_rect(position_tiles: Vector2) -> Rect2:
	var box := Sites.footprint(position_tiles)
	return Rect2(Vector2(box.position.x * TILE, box.end.y * TILE - 29), Vector2(48, 29))


## 首株属于固定保护范围，浮台系在该锚点。只渲染，不改变水面、通航和触控。
func _draw_kelp_float(row: Dictionary, visible_rect: Rect2) -> void:
	if row.is_empty():
		return
	var pos: Vector2 = (row.site * TILE).round()
	if not visible_rect.grow(32).has_point(pos):
		return
	var lit: bool = row.enabled and row.running
	var phase := sim.state.tick
	var origin := pos + Vector2(-10, -13 + roundi(sin(float(phase) * 0.09)))
	var ink := Color("152e42")
	var lamp := Color("72ffc1") if lit else (Color("ffbd63") if row.enabled else Color("96a7b8"))
	draw_rect(Rect2(pos + Vector2(-11, 0), Vector2(22, 3)), Color("122f5377"))
	draw_rect(Rect2(origin + Vector2(1, 9), Vector2(18, 5)), ink)
	draw_rect(Rect2(origin + Vector2(2, 10), Vector2(16, 2)), Color("3895a6"))
	for dx in [0, 15]:
		draw_rect(Rect2(origin + Vector2(dx, 7), Vector2(5, 8)), ink)
		draw_rect(Rect2(origin + Vector2(dx + 1, 8), Vector2(3, 6)), Color("ed9945"))
		draw_rect(Rect2(origin + Vector2(dx + 1, 9), Vector2(3, 2)), Color("ffeaab"))
	draw_rect(Rect2(origin + Vector2(5, 4), Vector2(10, 8)), ink)
	draw_rect(Rect2(origin + Vector2(6, 5), Vector2(8, 5)), Color("46768b"))
	draw_rect(Rect2(origin + Vector2(7, 6), Vector2(6, 3)), ink)
	draw_rect(Rect2(origin + Vector2(8, 1), Vector2(4, 4)), ink)
	draw_rect(Rect2(origin + Vector2(9, 2), Vector2(2, 2)), lamp)
	for i in 3:
		var tooth := posmod(i * 2 + (floori(phase / 4.0) if lit else 0), 6)
		draw_rect(Rect2(origin + Vector2(7 + tooth, 6), Vector2(1, 2)), Color("aff3dc"))
	if lit:
		draw_rect(Rect2(origin + Vector2(-1, 16), Vector2(22, 3)), ink)
		draw_rect(Rect2(origin + Vector2(0, 17), Vector2(floori(row.progress * 20), 1)), lamp)


## 与面板同色，实线去辅台，另一侧反向回主场。停发时已有包仍按实际进度移动。
func _draw_auxiliary_line(link: Dictionary) -> void:
	if link.is_empty() or link.path.size() < 2:
		return
	for feed in [true, false]:
		var lane: Dictionary = link.feed if feed else link.back
		var path: Array = link.path
		if not feed:
			path = path.duplicate()
			path.reverse()
		var offset := Vector2.ONE * (2.5 if feed else -2.5)
		var tint := Color("8ce9ba") if feed else Color("ffca75")
		if lane.blocked:
			tint = Color("ff805e")
		_route(path, tint if link.enabled or lane.blocked else Color("788793"), not link.enabled, offset)
		if lane.count <= 0:
			continue
		var progress := (path.size() - 1) * clampf(1.0 - float(lane.remaining) / link.ticks, 0.0, 1.0)
		var i := clampi(floori(progress), 0, path.size() - 2)
		var point: Vector2 = path[i].lerp(path[i + 1], progress - i)
		var box := Rect2((point * TILE + offset).round() - Vector2(5, 5), Vector2(10, 10))
		draw_rect(box.grow(1), tint)
		draw_texture_rect(LINK_BLOCKED if lane.blocked else CRATE, box, false)


func _draw_auxiliary(row: Dictionary) -> void:
	if row.is_empty():
		return
	var rect := auxiliary_rect(row.position)
	draw_texture_rect(AUXILIARY, rect, false)
	# 独立铭牌与下沿交领口。灯只标本台在制、堵仓和可取状态，不显示虚构物流。
	var badge := Rect2(rect.position + Vector2(4, -15), Vector2(40, 15))
	draw_rect(badge, Color("102538"))
	draw_rect(badge, Color("7fd9ff"), false, 1)
	draw_string(ThemeDB.fallback_font, badge.position + Vector2(3, 11), "辅台", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("b1e6ff"))
	var lamp := Color("77879a")
	if row.blocked:
		lamp = Color("ff826f")
	elif row.used > 0:
		lamp = Color("ffcf78")
	elif row.remaining > 0:
		lamp = Color("7fd9ff")
	draw_rect(Rect2(badge.position + Vector2(29, 5), Vector2(6, 6)), lamp)
	var port := Rect2(row.port * TILE - Vector2(7, 7), Vector2(14, 14))
	draw_rect(port, Color("1025389a"))
	_site_frame(port, Color("94ffba") if row.within_range else Color("7fd9ff"))


static func field_station_rect(position_tiles: Vector2) -> Rect2:
	var site := Sites.footprint(position_tiles)
	return Rect2(site.position * TILE, site.size * TILE)


## 屋顶显示专线，站前进度条只计站内货。暂停后末班包仍按实际剩余步数行驶。
func _draw_field_station(row: Dictionary, visible_rect: Rect2) -> void:
	if row.is_empty():
		return
	if row.count > 0 and row.path.size() >= 2:
		var progress: float = (row.path.size() - 1) * clampf(1.0 - float(row.remaining) / row.ticks, 0.0, 1.0)
		var i := clampi(floori(progress), 0, row.path.size() - 2)
		var point: Vector2 = row.path[i].lerp(row.path[i + 1], progress - i)
		var box := Rect2((point * TILE + FIELD_RAIL).round() - Vector2(5, 5), Vector2(10, 10))
		draw_rect(box.grow(2), Color("172538"))
		draw_rect(box.grow(1), Color("ff805e") if row.blocked else FIELD_TINT)
		draw_texture_rect(LINK_BLOCKED if row.blocked else CRATE, box, false)
	var rect := field_station_rect(row.position)
	if not visible_rect.intersects(rect.grow(TILE)):
		return
	var origin := rect.position
	var ink := Color("152537")
	var plate := Rect2(origin + Vector2(2, 2), Vector2(44, 14))
	draw_rect(plate, ink)
	draw_rect(plate, FIELD_TINT, false, 1)
	draw_string(ThemeDB.fallback_font, plate.position + Vector2(3, 11), "集运",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("ffcfda"))
	if row.blocked:
		draw_texture_rect(LINK_BLOCKED, Rect2(origin + Vector2(29, 3), Vector2(12, 12)), false)
	elif not row.enabled:
		for x in [31, 36]:
			draw_rect(Rect2(origin + Vector2(x, 6), Vector2(3, 6)), Color("ffd888"))
	else:
		for i in 3:
			var active: bool = row.count > 0 and floori(sim.state.tick / 4.0) % 3 == i
			draw_rect(Rect2(origin + Vector2(28 + i * 5, 7), Vector2(3, 4)),
				Color("93ffd8") if active else Color("9b6379"))
	draw_texture_rect(FIELD_HUB, Rect2(origin + Vector2(0, 15), Vector2(48, 25)), false)
	draw_rect(Rect2(origin + Vector2(7, 22), Vector2(34, 2)), FIELD_TINT)
	if row.used > 0:
		draw_texture_rect(CRATE, Rect2(origin + Vector2(9, 26), Vector2(12, 12)), false)
	var gauge := Rect2(origin + Vector2(6, 39), Vector2(36, 5))
	draw_rect(gauge, ink)
	if row.used > 0:
		var filled := ceili(34.0 * row.used / row.capacity)
		draw_rect(Rect2(gauge.position + Vector2.ONE, Vector2(filled, 3)),
			Color("ff8268") if row.used == row.capacity else FIELD_TINT)
	var port := Rect2(Sites.port(row.position) * TILE - Vector2(7, 7), Vector2(14, 14))
	draw_rect(port, Color("102538bb"))
	_site_frame(port, Color("94ffba") if row.within_range else FIELD_TINT)


func _station_preview() -> void:
	var pos: Vector2 = layout_preview.position
	var valid: bool = layout_preview.valid
	var tint := Color("83ffcb") if valid else Color("ff7766")
	var site := Sites.footprint(pos)
	var area := Rect2(site.position * TILE, site.size * TILE)
	draw_rect(area, Color(tint, 0.24))
	if layout_preview.target == "field_station":
		_route(layout_preview.get("path", []), FIELD_TINT if valid else tint, true, FIELD_RAIL)
		draw_texture_rect(FIELD_HUB, Rect2(area.position + Vector2(0, 15), Vector2(48, 25)), false, Color(tint, 0.73))
	else:
		var aux: bool = layout_preview.target == "auxiliary"
		draw_texture_rect(AUXILIARY if aux else REFINERY, auxiliary_rect(pos) if aux else refinery_rect(pos), false, Color(tint, 0.63))
	for i in 3:
		for j in 3:
			draw_rect(Rect2(area.position + Vector2(i, j) * TILE, Vector2.ONE * TILE), Color(tint, 0.7), false, 1)
	_site_frame(area, tint)
	draw_texture_rect(PLACE_OK if valid else PLACE_NO, Rect2(Sites.port(pos) * TILE - Vector2(8, 8), Vector2(16, 16)), false)


func _draw_station(row: Dictionary) -> void:
	if row.is_empty():
		return
	var route: Dictionary = row.route
	if not route.is_empty():
		_route(route.path, Color("ff805e") if row.blocked else Color("d8a4ff"), false)
		if row.packet > 0:
			var progress: float = route.length * (1.0 - float(row.remaining) / route.ticks)
			var i := clampi(floori(progress), 0, route.path.size() - 2)
			var at: Vector2 = route.path[i].lerp(route.path[i + 1], progress - i)
			var box := Rect2(at * TILE - Vector2(7, 7), Vector2(14, 14))
			draw_rect(box, Color("291b39"))
			draw_rect(box, Color("d8a4ff"), false, 1)
			draw_texture_rect(LINK_BLOCKED if row.blocked else RESIN, box, false)
	var rect := refinery_rect(row.position)
	draw_texture_rect(REFINERY, rect, false)
	# 树脂铭牌只跟随真站。小灯指示开关，不把“已开”画成“正在产出”。
	var badge := rect.position + Vector2(0, -8)
	draw_rect(Rect2(badge, Vector2(25, 14)), Color("121e30"))
	draw_rect(Rect2(badge, Vector2(25, 14)), Color("d8a4ff"), false, 1)
	draw_texture_rect(RESIN, Rect2(badge + Vector2.ONE, Vector2(12, 12)), false)
	draw_rect(Rect2(badge + Vector2(16, 4), Vector2(6, 6)), Color("6cf6ba") if row.enabled else Color("8193a6"))


func _draw_layout(workbench: Texture2D) -> void:
	if layout_preview.is_empty():
		return
	if layout_preview.get("target") in ["refinery", "auxiliary", "field_station"]:
		_station_preview()
		return
	var facility: bool = layout_preview.get("target", "") == "facility"
	if layout_preview.has("from"):
		var original: Vector2 = layout_preview["from"] * TILE
		var old := plant_rect(original) if facility else _depot_rect(original)
		_site_frame(old.grow(1), Color("ffcf78"))
	if layout_preview.has("position"):
		var pos: Vector2 = layout_preview.position * TILE
		if layout_preview.has("radius"):
			var radius: float = layout_preview.radius * TILE
			draw_circle(pos, radius, Color("67dab62a"))
			draw_arc(pos, radius, 0, TAU, 96, Color("8bffdd"), 1.5)
		elif layout_preview.get("valid", true):
			var ghost := Color(0.8, 1, 0.93, 0.78)
			if facility:
				if _facility_tex:
					draw_texture_rect(_facility_tex, plant_rect(pos), false, ghost)
				draw_texture_rect(workbench, bench_rect(pos), false, ghost)
				_site_frame(plant_rect(pos), Color("8fffd2"))
			else:
				draw_texture_rect(DEPOT, _depot_rect(pos), false, ghost)
				if layout_preview.has("from"):
					_site_frame(_depot_rect(pos), Color("8fffd2"))
		var marker := PLACE_OK if layout_preview.get("valid", true) else PLACE_NO
		draw_texture_rect(marker, Rect2(pos - Vector2(8, 8), Vector2(16, 16)), false)


func _draw_facilities(facilities: Array, rect: Rect2, line: Dictionary, workbench: Texture2D) -> void:
	if _facility_tex == null:
		return
	for row in facilities:
		var f: Dictionary = row
		var pos: Vector2 = f.get("position", Vector2.ZERO) * TILE
		var dest := plant_rect(pos)
		if not rect.intersects(dest.merge(bench_rect(pos)).grow(24.0)):
			continue
		# 地面光晕：远处也能一眼看到基地在哪
		var pulse := 0.5 + 0.5 * sin(_clock * 2.0)
		draw_circle(pos + Vector2(0.0, -6.0), 26.0 + 3.0 * pulse,
			Color(0.42, 0.80, 0.96, 0.10 + 0.04 * pulse))
		draw_texture_rect(_facility_tex, dest, false, _facility_tint)
		var bench := bench_rect(pos)
		draw_texture_rect(workbench, bench, false)
		var light := 0
		if line.get("blocked", false):
			light = 0
		elif int(line.get("remaining", 0)) > 0:
			light = 2
		elif int(line.get("used", 0)) > 0:
			light = 3
		elif int(line.get("input", 0)) > 0:
			light = 1
		var lamp := Rect2(pos + Vector2(20, -39), Vector2(9, 12))
		draw_texture_rect_region(LIGHTS, lamp, Rect2(light * 6, 0, 6, 8))
		if line.get("blocked", false):
			draw_rect(Rect2(lamp.position + Vector2(2, 2), Vector2(5, 4)), Color("ff6944"))
		if not sim.is_gate_active() and not layout_preview.has("from"):
			if workbench == BENCH_II:
				# 像素罗马数字 II，避免不同平台回退字体改变窄牌字宽。
				var badge := _bench_badge(pos)
				draw_rect(badge, Color("162736ed"))
				for x in [4, 9]:
					draw_rect(Rect2(badge.position + Vector2(x, 2), Vector2(2, 8)), Color("ffdd73"))
				for y in [2, 9]:
					draw_rect(Rect2(badge.position + Vector2(3, y), Vector2(9, 1)), Color("ffdd73"))
			else:
				var tag := bench_tag(pos)
				draw_rect(tag, Color("162736db"))
				draw_string(ThemeDB.fallback_font, tag.position + Vector2(4, 9), "制造台", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("acf2cf"))
		# 名字条：玩家不用再找哪个是处理场
		var label := "处理场"
		var fnt := ThemeDB.fallback_font
		var lw: float = fnt.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 8.0
		var plate := Rect2(pos + Vector2(-lw * 0.5, -4.0), Vector2(lw, 12.0))
		draw_rect(plate, Color(0.06, 0.09, 0.13, 0.78), true)
		draw_rect(plate, Color(0.42, 0.62, 0.80, 0.85), false, 1.0)
		draw_string(fnt, plate.position + Vector2(4.0, 9.5), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.88, 0.94, 1.0))


func _draw_wastes(wastes: Array, rect: Rect2) -> void:
	for row in wastes:
		var w: Dictionary = row
		var item_id := str(w.get("item_id", ""))
		if not _waste_tex.has(item_id):
			continue
		var tex: Texture2D = _waste_tex[item_id]
		var pos: Vector2 = w.get("position", Vector2.ZERO) * TILE
		var dest := Rect2(pos - Vector2(WASTE_SPRITE, WASTE_SPRITE) * 0.5, Vector2(WASTE_SPRITE, WASTE_SPRITE))
		if rect.intersects(dest):
			draw_texture_rect(tex, dest, false)


static func skimmer_rect(position_tiles: Vector2) -> Rect2:
	return Rect2(position_tiles * TILE - Vector2(12, 9), Vector2(24, 18))


func _draw_skimmer(row: Dictionary, visible_area: Rect2) -> void:
	if row.is_empty():
		return
	var box := skimmer_rect(row.position)
	if not visible_area.intersects(box.grow(10)):
		return
	var hull: Texture2D = SKIMMING[sim.state.tick % SKIMMING.size()] if row.phase == "picking" else SKIMMER
	draw_texture_rect(hull, box, false, Color("91dfff") if row.submerged else Color.WHITE)
	if row.submerged:
		# 只在实际深水格冒泡，浅水的去程与带货返河都恢复浮航图。
		for i in 3:
			var rise := posmod(sim.state.tick + i * 12, 36)
			var corner := box.position + Vector2(17 + roundf(sin(rise * 0.25) * 2), 3 - floorf(rise * 0.6))
			draw_texture_rect(SKIMMER_BUBBLES, Rect2(corner, Vector2(8, 8)), false, Color(1, 1, 1, 1.0 - rise / 36.0))
	# 船上金条仅随实货，红条表示泊口堵塞，蓝框为空舱。
	var meter := Rect2(box.position + Vector2(5, -4), Vector2(14, 4))
	draw_rect(meter, Color("152f44"))
	draw_rect(meter, Color("9cd8e9"), false, 1)
	if not row.cargo.is_empty():
		draw_rect(meter.grow(-1), Color("ff7856") if row.phase == "blocked" else Color("ffcf78"))


func _draw_devices(devices: Array, rect: Rect2) -> void:
	if _device_tex.is_empty():
		return
	for row in devices:
		var d: Dictionary = row
		var pos: Vector2 = d.get("position", Vector2.ZERO) * TILE
		var dest := Rect2(pos - Vector2(DEVICE_SPRITE, DEVICE_SPRITE) * 0.5, Vector2(DEVICE_SPRITE, DEVICE_SPRITE))
		if not rect.intersects(dest):
			continue
		var tex: Texture2D = _device_tex.get("east", null)
		if tex != null:
			draw_texture_rect(tex, dest, false)
		# 满仓时在头顶加一个小提示，让玩家看出它要回去了
		var capacity := int(d.get("capacity", 0))
		var used := int(d.get("cargo_used", 0))
		if capacity > 0 && used >= capacity:
			draw_rect(Rect2(dest.position + Vector2(8.0, -5.0), Vector2(8.0, 3.0)),
				Color(1.0, 0.78, 0.30, 0.9), true)


func _draw_robot(robot: Dictionary) -> void:
	if robot.is_empty():
		return
	var pos: Vector2 = robot.get("position", Vector2.ZERO) * TILE
	var rect := Rect2(pos - Vector2(ROBOT_SPRITE, ROBOT_SPRITE) * 0.5, Vector2(ROBOT_SPRITE, ROBOT_SPRITE))

	if _coast.draw_vehicle(self, sim.state.water.form(robot.position), rect, _robot_dir, _moving, sim.state.tick):
		return
	var sheet: Texture2D = null
	if _robot_walk.has(_robot_dir):
		sheet = _robot_walk[_robot_dir]
	var idle: Texture2D = null
	if _robot_idle.has(_robot_dir):
		idle = _robot_idle[_robot_dir]

	if _moving and sheet != null:
		var src := Rect2(float(_robot_frame) * ROBOT_SPRITE, 0.0, ROBOT_SPRITE, ROBOT_SPRITE)
		draw_texture_rect_region(sheet, rect, src)
	elif idle != null:
		draw_texture_rect(idle, rect, false)
	elif sheet != null:
		draw_texture_rect_region(sheet, rect, Rect2(0.0, 0.0, ROBOT_SPRITE, ROBOT_SPRITE))
