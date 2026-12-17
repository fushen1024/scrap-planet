extends RefCounted

## 大地图只持有本次会话的只读地形和打开瞬间的投影，不持有模拟或落盘句柄。
const AtlasProjection := preload("res://scenes/game/atlas_projection.gd")
const Geo := preload("res://systems/world/world_geography.gd")
const Chart := preload("res://scenes/game/water_chart.gd")
const Water := preload("res://systems/world/waterways.gd")

const PANEL := Color("102630")
const CREAM := Color("e8f3dd")
const MINT := Color("8af0c0")
const GOLD := Color("ffdc79")
const BLUE := Color("87deed")
const DIM := Color("a7bbc4")
const TAP_SLOP := 4.0
const PIN_RADIUS := 7.0
const LABEL_FONT := 10
const LEGEND_PAD := 5.0
const ZONE_READY := [&"local_ready", &"dispatch_ready", &"field_ready", &"field_dispatch_ready"]
const ZONE_DETAIL_HEIGHT := 18.0
const FIELD_RECEIPT_HEIGHT := 15.0
const ZONE_LABELS := {
	&"pending": "核对陆路中", &"local_ready": "本区驻留", &"dispatch_ready": "可派遣",
	&"invalid": "无法派工", &"unvisited": "尚未到访", &"no_route": "无可通陆路",
	&"budget": "未能算完", &"stale": "请重新选择", &"busy": "暂不可派",
	&"unavailable": "地图未就绪", &"field_unavailable": "野外暂不可用",
	&"field_ready": "可启用野外清扫", &"field_dispatch_ready": "可跨区野外派工",
	&"field_no_work": "没有待清扫目标",
}

var projection := AtlasProjection.new()
var selected := -1
var _geo: Geo
var _font: Font
var _size := Vector2.ZERO
var _places := []
var _visited := {}
var _waypoints := {}
var _data := {}
var _current := 0
var _goal := 0
var _to_dock := false
var _route := PackedVector2Array()
var _cargo := 0
var _options := []
var _menu := false
var _dock_detail := false
var _buttons := {}
var _pins := []
var _captions: Array[Rect2] = []
var _painted := false
var _fingers := {}
var _down := Vector2.ZERO
var _tap := false
var _drag_enabled := false
var _zone_mode := false
var _zone_field := false
var _zone_device := ""
var _zone_sequence := 0
var _zone_request := 0
var _zone_region := 0
var _zone_phase: StringName = &""
var _zone_detail := ""
var _zone_receipt := ""
var _zone_trace := PackedVector2Array()
var _zone_painted_request := 0
var _zone_consumed := false
# 负 stride 是只用于衬底的地貌示意；正 stride 才是权威地表样本。
const MAX_WINDOW := 320
const MAX_TEXTURES := 384
const MAX_UPLOADS := 4
const UPDATE_USEC := 1400
var _pages := {}
var _resident: Array[Vector3i] = []
var _wanted := {}
var _pending: Array[Vector3i] = []
var _cold: Array[Vector3i] = []
var _window := Rect2()
var _next_prepare := 0
var _old_rows := {}
var _old_queue := []
var _attempts := {}
var _instant := Vector3i.ZERO
var _known_west := PackedByteArray()
var _legacy := {}
var _west: ImageTexture
var _radar: ImageTexture
var _radar_origin := Vector2.ZERO
var _debris := PackedVector2Array()


func bind(geo: Geo) -> void:
	if _geo != geo:
		_pages.clear()
		_resident.clear()
		_known_west = PackedByteArray()
		_window = Rect2()
		_legacy.clear()
		_west = null
		_geo = geo


## 旧世界的负坐标水域只有亲自进入后才有真实字节，离岸后不丢掉这条已知岸线。
func remember_west(water: Dictionary) -> void:
	if _geo == null and water.has("tiles") and _west == null:
		_known_west = water.tiles


func open(size: Vector2, font: Font, places: Array, current: int, waypoints: Dictionary,
		visited: Dictionary, terrain: Dictionary, snapshot: Dictionary) -> void:
	_size = size
	_font = font
	_places = places
	_current = current
	_waypoints = waypoints
	_visited = visited
	_zone_mode = false
	_zone_field = false
	_zone_device = ""
	_reset_zone_selection()
	_data = snapshot.atlas
	_goal = snapshot.goal
	_to_dock = snapshot.dock
	_cargo = snapshot.cargo
	selected = -1
	_menu = false
	_dock_detail = false
	_painted = false
	cancel_input()
	projection.setup(size, _geo, places, current, snapshot.position)
	var id: int = places[current].id
	_radar = snapshot.radar
	_radar_origin = projection.world(id, Vector2(snapshot.radar_origin))
	_route.clear()
	_route.append(projection.player)
	# 只合并方向完全相同的直行格，转角、折返与经线两侧的端点不丢失。
	for point in snapshot.path:
		var target := projection.world(id, point)
		var last := _route.size() - 1
		if last >= 1:
			var prev := _route[last] - _route[last - 1]
			var step := target - _route[last]
			if prev.cross(step) == 0.0 and prev.dot(step) > 0 and (prev + step).length_squared() <= 4096:
				_route[last] = target
				continue
		_route.append(target)
	_debris.clear()
	for row in snapshot.get("items", []):
		_debris.append(projection.world(id, row.position))
	if _geo == null:
		_read_legacy(terrain, snapshot.water)
	else:
		_schedule()
		# 首屏只有一张 8² 底色块，叠加当前雷达；不生成全图或任何冷中心。
		var stride := 1
		while stride < 32 and stride * Geo.PAGE < _window.size.x:
			stride *= 2
		var origin := Vector2i(projection.center.floor()) - Vector2i.ONE * (stride * (Geo.PAGE >> 1))
		_instant = Vector3i(posmod(origin.x, _geo.world_size.x), origin.y, -stride)
		_texture(_instant)
		if _radar == null:
			var first := Vector2i((projection.player / Geo.PAGE).floor()) * Geo.PAGE
			_texture(Vector3i(first.x, first.y, 1))


func close() -> void:
	_zone_mode = false
	_zone_field = false
	_zone_device = ""
	_reset_zone_selection()
	cancel_input()
	_painted = false
	_data = {}
	_old_rows = {}
	_old_queue.clear()
	_window = Rect2()
	_pending.clear()
	_wanted.clear()
	_cold.clear()
	_attempts.clear()
	_pins.clear()
	_buttons.clear()
	_radar = null
	_debris.clear()
	_route.clear()


func _read_legacy(terrain: Dictionary, water: Dictionary) -> void:
	# 只复用本槽曾读过的实地图，不向冷区问路，不推测空白地貌。
	_old_rows = terrain
	_old_queue.clear()
	for index in terrain:
		if _legacy.has(index) or index < 0 or index >= _places.size():
			continue
		if index == _current:
			_legacy_texture(index)
		else:
			_old_queue.append(index)
	remember_west(water)
	if _west == null and not _known_west.is_empty():
		var chart := Chart.new().chart_image(_known_west)
		_west = ImageTexture.create_from_image(chart.get_region(Rect2i(0, 0, Water.WIDTH + 1, Chart.HEIGHT)))


static func map_color(code: int, glyph: String) -> Color:
	match code:
		Water.ROCK: return Chart.ROCK
		Water.REEF: return Chart.REEF
		Water.SHOAL: return Chart.SHOAL
		Water.SURFACE: return Chart.SURFACE
		Water.DEEP: return Chart.DEEP
		_:
			match glyph:
				"g": return Color("38634e")
				",": return Color("ba9d66")
				"u": return Color("736868")
				_: return Color("7f9154")


func _legacy_texture(index: int) -> void:
	var rows: Array = _old_rows.get(index, [])
	if rows.is_empty() or rows[0].is_empty():
		return
	var image := Image.create(rows[0].size(), rows.size(), false, Image.FORMAT_RGB8)
	for y in rows.size():
		for x in rows[y].size():
			image.set_pixel(x, y, rows[y][x])
	_legacy[index] = ImageTexture.create_from_image(image)


func interactive() -> bool:
	return _painted and not _buttons.is_empty()


func _request(first: Vector2i, stride: int) -> void:
	var key := Vector3i(posmod(first.x, _geo.world_size.x), first.y, stride)
	if _wanted.size() >= MAX_WINDOW or _wanted.has(key):
		return
	_wanted[key] = true
	if not _pages.has(key):
		_pending.append(key)


func _layer(stride: int) -> void:
	var step := Geo.PAGE * absi(stride)
	var first := Vector2i((_window.position / step).floor())
	var last := Vector2i((_window.end / step).ceil()) - Vector2i.ONE
	var middle := Vector2i((_window.get_center() / step).floor())
	# 从镜头附近向外排，避免玩家脚下等边角补完才更新。
	var span := last - first
	for radius in range(maxi(span.x, span.y) + 1):
		for y in range(maxi(first.y, middle.y - radius), mini(last.y, middle.y + radius) + 1):
			if y < 0 or y * step >= _geo.world_size.y:
				continue
			for x in range(maxi(first.x, middle.x - radius), mini(last.x, middle.x + radius) + 1):
				if maxi(absi(y - middle.y), absi(x - middle.x)) == radius:
					_request(Vector2i(x, y) * step, stride)


func _schedule() -> void:
	if _geo == null or not projection.frame.has_area():
		return
	var visible := projection.visible()
	if _window == visible:
		return
	_window = visible
	_pending.clear()
	_cold.clear()
	_attempts.clear()
	_wanted.clear()
	_next_prepare = Time.get_ticks_msec() + 250
	var stride := 1
	var limit := _geo.world_size.x >> 6
	while stride < limit:
		var columns := ceili(visible.size.x / (Geo.PAGE * stride)) + 1
		var rows := ceili(visible.size.y / (Geo.PAGE * stride)) + 1
		if stride * projection.scale >= 2.0 and columns * rows <= MAX_WINDOW - 64:
			break
		stride *= 2
	# 按图层顺序保留 8×4 块天然底色。先排当前窗口，剩余底色仅在其后分帧补，
	# 拖动、缩到全图时可直接复用；这里不生成任何样点或纹理。
	_layer(-limit)
	var ready := _pending.size()
	for y in 4:
		for x in 8:
			_request(Vector2i(x, y) * (Geo.PAGE * limit), -limit)
	var background := _pending.slice(ready)
	_pending.resize(ready)
	if stride * 8 < limit:
		_layer(-stride * 8)
	_layer(stride)
	_pending.append_array(background)


func _texture(key: Vector3i) -> bool:
	if _pages.has(key):
		return true
	var first := Vector2i(key.x, key.y)
	var tile := _geo.atlas_overview_page(first, -key.z) if key.z < 0 else _geo.atlas_page(first, key.z)
	if tile.is_empty():
		return false
	var colors: PackedColorArray = tile.get("colors", PackedColorArray())
	if colors.size() != Geo.PAGE * Geo.PAGE:
		return false
	var image := Image.create(Geo.PAGE, Geo.PAGE, false, Image.FORMAT_RGBA8)
	for y in Geo.PAGE:
		for x in Geo.PAGE:
			image.set_pixel(x, y, colors[y * Geo.PAGE + x])
	# 保留全部可见页；MAX_TEXTURES > MAX_WINDOW，必有不在当前窗口的旧页。
	while _resident.size() >= MAX_TEXTURES:
		var victim: Vector3i = _resident.pop_front()
		if _wanted.has(victim):
			_resident.append(victim)
		else:
			_pages.erase(victim)
	_pages[key] = ImageTexture.create_from_image(image)
	_resident.append(key)
	return true


## 在 HUD._process 中补图，不在 _draw / 触摸事件中展开经营中心。
## 滚动、缩放、换槽即弃用旧队列，缺页时保留底图。
func pump() -> bool:
	if not _painted:
		return false
	if _geo == null:
		if _old_queue.is_empty():
			return false
		_legacy_texture(_old_queue.pop_front())
		return true
	var changed := false
	var deadline := Time.get_ticks_usec() + UPDATE_USEC
	for _i in MAX_UPLOADS:
		if _pending.is_empty() or Time.get_ticks_usec() >= deadline:
			break
		var key: Vector3i = _pending.pop_front()
		if _texture(key):
			changed = true
		elif key.z > 0 and key.z <= 2:
			_cold.append(key)
	# 只有停在局部细图才准补冷中心，一次至多一处；看整颗星球不会预载 20 区。
	if not changed and _pending.is_empty() and not _cold.is_empty() and _fingers.is_empty() \
			and Time.get_ticks_msec() >= _next_prepare:
		var key: Vector3i = _cold.pop_front()
		if _texture(key):
			return true
		_next_prepare = Time.get_ticks_msec() + 200
		if _geo.prepare_atlas_page(Vector2i(key.x, key.y), key.z):
			_pending.push_front(key)
		elif _attempts.get(key, 0) < 3:
			_attempts[key] = int(_attempts.get(key, 0)) + 1
			_cold.push_front(key)
		return false
	return changed


func _draw_pages(canvas: CanvasItem, detail: bool) -> void:
	for key: Vector3i in _wanted:
		if (key.z > 0) != detail or not _pages.has(key):
			continue
		var step := absi(key.z) * Geo.PAGE
		projection.blit(canvas, _pages[key], Rect2(key.x, key.y, step, step))


func _ground(canvas: CanvasItem) -> void:
	if _geo != null:
		_schedule()
		if _pages.has(_instant):
			var side := -_instant.z * Geo.PAGE
			projection.blit(canvas, _pages[_instant], Rect2(_instant.x, _instant.y, side, side))
		_draw_pages(canvas, false)
		# 点开时先复用雷达里看见的真岸线，绝不用概览反推可走格。
		if _radar != null:
			projection.blit(canvas, _radar, Rect2(_radar_origin, _radar.get_size()))
		_draw_pages(canvas, true)
		return
	for index in _legacy:
		var origin: Vector2 = projection.origins[_places[index].id]
		projection.blit(canvas, _legacy[index], Rect2(origin, Vector2.ONE * Geo.CENTER))
	if _west != null:
		var west := projection.world(1, Vector2(-Water.WIDTH, 0))
		# 海图右侧的留白只用于雷达，不得盖住陆图实际的干岸。
		var rect := Rect2(west, Vector2(Water.WIDTH + 1, Chart.HEIGHT))
		projection.blit(canvas, _west, rect)
	for link in _data.get("links", []):
		var a: Vector2 = projection.origins[link.from]
		var b: Vector2 = projection.origins[link.to]
		var middle := Vector2.ONE * (Geo.CENTER * 0.5)
		var edge := a.direction_to(b) * (Geo.CENTER * 0.5 - 4)
		projection.segment(canvas, a + middle + edge, b + middle - edge, DIM, 1.0)


func _position(index: int) -> Vector2:
	var id: int = _places[index].id
	var center: Vector2 = _data.get("facilities", {}).get(id, Vector2.ONE * (Geo.CENTER * 0.5))
	return projection.world(id, center)


func _dock() -> Vector2:
	return projection.world(1, _data.get("dock", Water.SHORE))


func _marker(index: int, dock: bool) -> Vector2:
	return projection.project(_dock() if dock else _position(index))


func _discovery(canvas: CanvasItem) -> void:
	var bounds := projection.map_box().grow(-3)
	if projection.scale >= 0.75:
		for entry in _data.get("landmarks", []):
			var footprint := Vector2(entry.get("footprint", Vector2i.ONE))
			var pin := projection.project(Vector2(entry.cell) + footprint * 0.5)
			if bounds.has_point(pin):
				canvas.draw_rect(Rect2(pin - Vector2(3, 2), Vector2(6, 4)), PANEL)
				canvas.draw_line(pin + Vector2(-2, -2), pin + Vector2(-2, 1), CREAM, 1)
				canvas.draw_line(pin + Vector2(-2, 1), pin + Vector2(2, 1), CREAM, 1)
	if projection.scale >= 1.8:
		var drawn := {}
		for item in _debris:
			var p := projection.project(item)
			var key := Vector2i(p / 5.0)
			if bounds.has_point(p) and not drawn.has(key):
				canvas.draw_circle(p, 1.4, PANEL)
				canvas.draw_circle(p, 0.9, GOLD)
				drawn[key] = true


func _zoom_box(plus: bool) -> Rect2:
	return Rect2(_size.x - 27, 29 if plus else 55, 24, 24)


func _over_zoom(box: Rect2) -> bool:
	return box.intersects(_zoom_box(true)) or box.intersects(_zoom_box(false))


func _clear_label(box: Rect2) -> bool:
	if not projection.frame.encloses(box) or _over_zoom(box):
		return false
	if box.grow(5).has_point(projection.project(projection.player)):
		return false
	for caption in _captions:
		if caption.intersects(box):
			return false
	for pin in _pins:
		if box.grow(PIN_RADIUS + 1).has_point(pin.pixel):
			return false
	return true


func _pins_and_route(canvas: CanvasItem) -> void:
	_pins.clear()
	_captions.clear()
	if not _zone_mode:
		for i in range(1, _route.size()):
			projection.segment(canvas, _route[i - 1], _route[i], GOLD, 1.5)
	var bounds := projection.map_box().grow(-PIN_RADIUS)
	# 站点、当前地和航线终点优先；拥挤时合并为放大标记，不替玩家选目的地。
	var order := [-1, _current]
	if _goal > 0 and _goal != _places[_current].id:
		order.append(_goal - 1)
	for index in _places.size():
		if not order.has(index):
			order.append(index)
	for index in order:
		var dock: bool = index == -1
		var pin := _marker(maxi(0, index), dock)
		var icon := Rect2(pin - Vector2.ONE * PIN_RADIUS, Vector2.ONE * PIN_RADIUS * 2)
		if not bounds.has_point(pin) or _over_zoom(icon):
			continue
		var merged := false
		for item in _pins:
			if pin.distance_to(item.pixel) < PIN_RADIUS * 2:
				item.count += 1
				merged = true
				break
		if not merged:
			_pins.append({"index": maxi(0, index), "dock": dock, "pixel": pin, "count": 1})
	for mark in _pins:
		var p: Vector2 = mark.pixel
		var index: int = mark.index
		var id: int = _places[index].id
		var dock: bool = mark.dock
		var known: bool = _visited.get(id, false)
		var ink := BLUE if dock else (MINT if known else DIM)
		if not dock and _data.get("facilities", {}).has(id):
			ink = GOLD
		if (selected == index and _dock_detail == dock) or (not _zone_mode and id == _goal and dock == _to_dock):
			canvas.draw_circle(p, PIN_RADIUS + 1, GOLD, false, 1.25)
		canvas.draw_circle(p, PIN_RADIUS, PANEL)
		if mark.count > 1:
			_label(canvas, Rect2(p - Vector2(7, 7), Vector2(14, 14)), str(mark.count), CREAM)
		elif dock:
			canvas.draw_line(p + Vector2(-4, 1), p + Vector2(4, 1), ink, 1.5)
			canvas.draw_line(p - Vector2(0, 4), p + Vector2(0, 3), ink, 2)
			canvas.draw_circle(p - Vector2(0, 3), 1.5, ink)
		elif known:
			canvas.draw_rect(Rect2(p - Vector2(3, 3), Vector2(6, 6)), ink)
			canvas.draw_rect(Rect2(p - Vector2(1, 0), Vector2(2, 3)), PANEL)
		else:
			canvas.draw_circle(p, 3, ink, false, 1.2)
		if projection.scale > 1.0 and mark.count == 1 and (dock or index == _current):
			var text := "水域站" if dock else ("处理场" if _data.get("facilities", {}).has(id) else "中心")
			var box := Rect2(p + Vector2(-19, -22 if dock else 9), Vector2(38, 13))
			if _clear_label(box):
				_captions.append(box)
				canvas.draw_rect(box, Color("102630dc"))
				_label(canvas, box, text, ink)
	var player := projection.project(projection.player)
	if projection.frame.grow(-4).has_point(player):
		canvas.draw_circle(player, 5, PANEL)
		canvas.draw_circle(player, 3.5, Color.WHITE)
		canvas.draw_circle(player, 1.5, Color("15827d"))


func _label(canvas: CanvasItem, box: Rect2, text: String, color: Color) -> void:
	var start := Vector2(box.position.x, floorf(box.get_center().y) + 4)
	canvas.draw_string(_font, start, text, HORIZONTAL_ALIGNMENT_CENTER, box.size.x, LABEL_FONT, color)


func _button(canvas: CanvasItem, key: StringName, box: Rect2, text: String,
		ink := CREAM, enabled := true) -> void:
	_buttons[key] = box
	canvas.draw_rect(box, Color("1c414a") if enabled else Color("182f39"))
	_label(canvas, box, text, ink if enabled else Color("8fa2ad"))


func _controls(canvas: CanvasItem) -> void:
	_buttons.clear()
	canvas.draw_rect(Rect2(0, 0, _size.x, 25), PANEL)
	var title := "↑北 · " + str(_places[_current].name)
	_label(canvas, Rect2(2, 1, _size.x - 205, 22), title, CREAM)
	var x := _size.x - 201
	for entry in [[&"fit", "全图"], [&"locate", "定位"], [&"planet", "星球"], [&"menu", "选项"], [&"close", "关闭"]]:
		_button(canvas, entry[0], Rect2(x, 1, 39, 22), entry[1])
		x += 40
	_button(canvas, &"plus", _zoom_box(true), "+")
	_button(canvas, &"minus", _zoom_box(false), "−")
	var y := _size.y - 25
	canvas.draw_rect(Rect2(0, y, _size.x, 25), PANEL)
	if _menu:
		var third := floorf(_size.x / 3.0)
		_button(canvas, &"sound", Rect2(1, y + 1, third - 2, 23), "声音 · 开" if _options[0] else "声音 · 关")
		_button(canvas, &"haptic", Rect2(third, y + 1, third - 1, 23), "振动 · 开" if _options[1] else "振动 · 关")
		_button(canvas, &"slots", Rect2(third * 2, y + 1, third - 1, 23), "存档")
	elif selected >= 0:
		var id: int = _places[selected].id
		var known: bool = _visited.get(id, false)
		var title_text := "西岸水域站" if _dock_detail else str(_places[selected].name)
		var status := "已访" if known else "未访"
		_button(canvas, &"prev", Rect2(1, y + 1, 24, 23), "<")
		_label(canvas, Rect2(25, y, _size.x - 218, 25), title_text + " · " + status, CREAM)
		_button(canvas, &"next", Rect2(_size.x - 193, y + 1, 24, 23), ">")
		_button(canvas, &"guide", Rect2(_size.x - 168, y + 1, 54, 23), "回水域站" if _dock_detail else "引路到此", GOLD)
		var travel := "快移到此"
		if _dock_detail:
			travel = "仅引路"
		elif selected == _current:
			travel = "所在地"
		elif not known and not _legacy_right(id):
			travel = "需先到访"
		elif _cargo > 0:
			travel = "需空舱"
		elif not _can_travel():
			travel = "不可快移"
		elif not known:
			travel = "旧档快移"
		_button(canvas, &"travel", Rect2(_size.x - 113, y + 1, 64, 23), travel, MINT, _can_travel())
		_button(canvas, &"dismiss", Rect2(_size.x - 48, y + 1, 47, 23), "收起")
	else:
		var slot := floorf(_size.x / 4.0)
		_button(canvas, &"places", Rect2(1, y + 1, slot - 2, 23), "地名")
		_button(canvas, &"base", Rect2(slot, y + 1, slot - 1, 23), "回处理场", GOLD)
		_button(canvas, &"dock", Rect2(slot * 2, y + 1, slot - 1, 23), "回水域站", BLUE)
		_button(canvas, &"cancel", Rect2(slot * 3, y + 1, slot - 1, 23),
				"取消路线" if _goal else "暂无路线", CREAM, _goal > 0)


func _legacy_right(id: int) -> bool:
	return not projection.wrap and _waypoints.get(id, false)


func _can_travel() -> bool:
	if _dock_detail or selected < 0 or selected == _current or _cargo != 0:
		return false
	var id: int = _places[selected].id
	return _waypoints.get(id, false) and (_visited.get(id, false) or _legacy_right(id)) \
			and _data.get("travel", {}).get(id, false)


func _legend_rect(text: String) -> Rect2:
	var text_width := ceilf(_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT).x) + 1.0
	var width := text_width + 2.0 * LEGEND_PAD
	# 图例不是控件，宁可不画，也不能裁字或压进安全区边缘。
	if width > projection.frame.size.x - 6.0:
		return Rect2()
	return Rect2(3, _size.y - 42, width, 14)


## 派工只选地名区。地表像素不决定落点，实际接收站和路线由模拟核验。
func open_zone_picker(device_label: String, field := false) -> void:
	_zone_mode = true
	_zone_field = field
	_zone_device = device_label
	projection.resize(_size - Vector2(0, _zone_footer_height()))
	_fit_zones()
	invalidate_input()


func _zone_footer_height() -> float:
	return ZONE_DETAIL_HEIGHT + (FIELD_RECEIPT_HEIGHT if _zone_field else 0.0)


func _fit_zones() -> void:
	projection.fit()
	# 以区界为全图切口，最西与最东的地形都完整可点。
	projection.center = projection.extent * 0.5


func is_zone_picker() -> bool:
	return _zone_mode


func zone_request() -> int:
	return _zone_request


func zone_region() -> int:
	return _zone_region


func zone_confirmed(request: int) -> bool:
	return request > 0 and _zone_consumed and _zone_phase in ZONE_READY \
			and request == _zone_request and request == _zone_painted_request


func zone_name() -> String:
	return str(_places[_zone_region - 1].name) if _zone_region > 0 else ""


func set_zone_preview(request: int, phase: StringName,
		route: PackedVector2Array, detail: String, receipt := "") -> bool:
	if not _zone_mode or request <= 0 or request != _zone_request or not ZONE_LABELS.has(phase):
		return false
	if (phase in ZONE_READY or phase == &"pending") and (_zone_consumed or _zone_phase != &"pending"):
		return false
	var here: int = _places[_current].id
	if phase == &"local_ready" and (_zone_region != here or not route.is_empty()):
		return false
	if phase in [&"field_ready", &"field_dispatch_ready", &"field_unavailable", &"field_no_work"] and not _zone_field:
		return false
	if _zone_field and phase in [&"local_ready", &"dispatch_ready"]:
		return false
	if phase in [&"field_ready", &"field_dispatch_ready"] and receipt.is_empty():
		return false
	if phase == &"field_ready" and _zone_region != here:
		return false
	if phase in [&"dispatch_ready", &"field_dispatch_ready"] and (route.size() < 2 or _zone_region == here):
		return false
	if phase in [&"dispatch_ready", &"field_ready", &"field_dispatch_ready"]:
		var bounds := Rect2(Vector2.ZERO, projection.extent)
		for point in route:
			if not point.is_finite() or not bounds.has_point(point):
				return false
		if not route.is_empty() and _geo.owner(Vector2i(route[-1].floor())) != _zone_region:
			return false
		if phase == &"field_dispatch_ready" and _geo.owner(Vector2i(route[0].floor())) != here:
			return false
	_zone_phase = phase
	_zone_trace = route.duplicate() if phase in [&"dispatch_ready", &"field_ready", &"field_dispatch_ready"] else PackedVector2Array()
	_zone_detail = detail
	_zone_receipt = receipt if phase in [&"field_ready", &"field_dispatch_ready"] else ""
	# 手指必须在现有报价的确认键画出之后重新按下。
	_zone_painted_request = 0
	_painted = false
	_buttons.clear()
	cancel_input()
	return true


func _reset_zone_selection() -> void:
	_zone_request = 0
	_zone_region = 0
	_zone_phase = &""
	_zone_detail = ""
	_zone_receipt = ""
	_zone_trace.clear()
	_zone_painted_request = 0
	_zone_consumed = false


func _pick_zone(id: int) -> StringName:
	if id <= 0 or id > _places.size() or _places[id - 1].id != id or not _geo.district(id).has_area():
		return &""
	_reset_zone_selection()
	_zone_sequence += 1
	_zone_request = _zone_sequence
	_zone_region = id
	_zone_phase = &"pending"
	return &"zone_pick"


func _zone_action(action: StringName, point: Vector2) -> StringName:
	match action:
		&"fit": _fit_zones()
		&"zone_here":
			_fit_zones()
			return _pick_zone(_places[_current].id)
		&"zone_prev", &"zone_next":
			_fit_zones()
			var base := _zone_region - 1 if _zone_region > 0 else _current
			return _pick_zone(1 + posmod(base + (1 if action == &"zone_next" else -1), _places.size()))
		&"plus", &"minus":
			var pivot := projection.frame.get_center()
			projection.gesture(pivot, pivot, 2.0 if action == &"plus" else 0.5)
		&"zone_close":
			return action
		&"zone_confirm":
			if not _zone_consumed and _zone_painted_request == _zone_request \
					and _zone_request > 0 and _zone_phase in ZONE_READY:
				_zone_consumed = true
				return action
		&"":
			if not projection.map_box().has_point(point):
				return &""
			var world := projection.unproject(point)
			if world.is_finite() and Rect2(Vector2.ZERO, projection.extent).has_point(world):
				return _pick_zone(_geo.owner(Vector2i(world.floor())))
	return &""


## 同一地形可以横跨屏幕切口。按实际可见世界矩形裁剪，不连接两侧的屏幕边缘。
func _district_parts(id: int, window: Rect2) -> Array[Rect2]:
	var parts: Array[Rect2] = []
	var rect := Rect2(_geo.district(id))
	for turn in [-1, 0, 1]:
		var copy := Rect2(rect.position + Vector2(projection.extent.x * turn, 0), rect.size)
		if not window.intersects(copy):
			continue
		var visible := window.intersection(copy)
		var pos := projection.map_box().position + (visible.position - window.position) * projection.scale
		parts.append(Rect2(pos, visible.size * projection.scale))
	return parts


func _draw_zone_selection(canvas: CanvasItem) -> void:
	var window := projection.visible()
	for place: Dictionary in _places:
		var id: int = place.id
		var picked := id == _zone_region
		var ink := MINT if _zone_phase in ZONE_READY else GOLD
		var label_box := Rect2()
		for part in _district_parts(id, window):
			if picked:
				canvas.draw_rect(part, Color(ink, 0.25))
			if part.size.x > 2.0 and part.size.y > 2.0:
				canvas.draw_rect(part.grow(-0.65), ink if picked else Color(PANEL, 0.65), false, 1.3 if picked else 0.7)
			if part.get_area() > label_box.get_area():
				label_box = part
		if label_box.size.y < 14 or label_box.size.x < 16:
			continue
		var color := ink if picked else (CREAM if _visited.get(id, false) else DIM)
		_district_label(canvas, label_box, place, color, picked)
	for i in range(1, _zone_trace.size()):
		projection.segment(canvas, _zone_trace[i - 1], _zone_trace[i], MINT, 1.6)


## 竖窄地形分两行写地名。只有拖到画幅边缘、文字已放不下时才退成编号。
func _district_label(canvas: CanvasItem, box: Rect2, place: Dictionary, color: Color, picked: bool) -> void:
	var title := str(place.name)
	var lines := PackedStringArray([title])
	var width := _font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT).x
	if width + 3.0 > box.size.x and box.size.y >= 23:
		lines = title.split("·", false)
		if lines.size() == 1:
			var cut := 3 if title.begins_with("旧工业") else 2
			lines = PackedStringArray([title.left(cut), title.substr(cut)])
		width = 0.0
		for line in lines:
			width = maxf(width, _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT).x)
	if width + 2.0 > box.size.x or lines.size() > 2:
		lines = PackedStringArray(["%02d" % place.id])
		width = 13.0
	var extent := Vector2(ceilf(width) + 2.0, 22 if lines.size() > 1 else 13)
	var tag := Rect2((box.get_center() - extent * 0.5).round(), extent)
	canvas.draw_rect(tag, PANEL if picked else Color("102630cf"))
	var row := Rect2(tag.position, Vector2(extent.x, extent.y / lines.size()))
	for line in lines:
		_label(canvas, row, line, color)
		row.position.y += row.size.y


func _zone_controls(canvas: CanvasItem) -> void:
	_buttons.clear()
	_zone_painted_request = 0
	canvas.draw_rect(Rect2(0, 0, _size.x, 25), PANEL)
	_label(canvas, Rect2(2, 1, _size.x - 171, 22),
			"整区野外清扫 · " + _zone_device if _zone_field else _zone_device + " · " + str(_places[_current].name), CREAM)
	var x := _size.x - 166
	for entry in [[&"fit", "全图"], [&"zone_here", "本区"], [&"plus", "+"], [&"minus", "−"], [&"zone_close", "取消"]]:
		_button(canvas, entry[0], Rect2(x, 1, 32, 22), entry[1])
		x += 33
	var y := _size.y - 25
	var footer := _zone_footer_height()
	canvas.draw_rect(Rect2(0, y - footer, _size.x, 25 + footer), PANEL)
	var note := "点地图选择地形 · 到站后清扫该区野外" if _zone_field else "点地图选整片地形，或用左右键切换"
	var name_text := "选择地形"
	var status := "尚未选择"
	if _zone_request > 0:
		name_text = "%02d · %s" % [_zone_region, zone_name()]
		if not _visited.get(_zone_region, false):
			name_text += " · 未访"
		status = ZONE_LABELS[_zone_phase]
		note = _zone_detail if not _zone_detail.is_empty() else status
	if _zone_consumed and _zone_phase in ZONE_READY:
		status = "正在保存"
	if _zone_field:
		var receipt := _zone_receipt if not _zone_receipt.is_empty() else "仅预览 · 不会升级存档"
		_label(canvas, Rect2(2, y - footer, _size.x - 4, ZONE_DETAIL_HEIGHT), note, CREAM)
		_label(canvas, Rect2(2, y - FIELD_RECEIPT_HEIGHT, _size.x - 4, FIELD_RECEIPT_HEIGHT),
				receipt, GOLD if not _zone_receipt.is_empty() else DIM)
	else:
		_label(canvas, Rect2(2, y - footer, _size.x - 4, ZONE_DETAIL_HEIGHT), note, CREAM)
	_button(canvas, &"zone_prev", Rect2(1, y + 1, 36, 23), "<")
	_label(canvas, Rect2(38, y, _size.x - 174, 25), name_text, GOLD)
	_button(canvas, &"zone_next", Rect2(_size.x - 135, y + 1, 36, 23), ">")
	var endpoint := Rect2(_size.x - 96, y + 1, 94, 23)
	if not _zone_consumed and _zone_request > 0 and _zone_phase in ZONE_READY:
		var caption: String = {&"dispatch_ready": "确认派遣", &"field_ready": "确认野外清扫",
			&"field_dispatch_ready": "确认跨区派工"}.get(_zone_phase, "确认驻留")
		_button(canvas, &"zone_confirm", endpoint, caption, MINT)
		_zone_painted_request = _zone_request
	else:
		_label(canvas, endpoint, status, DIM)


func draw(canvas: Control, options: Array) -> void:
	if _size != canvas.size:
		_size = canvas.size
		projection.resize(_size - Vector2(0, _zone_footer_height()) if _zone_mode else _size)
		cancel_input()
		if _zone_mode:
			_reset_zone_selection()
	_options = options
	canvas.draw_rect(Rect2(Vector2.ZERO, _size), Color("0c1d25"))
	if _places.is_empty() or _font == null or not projection.frame.has_area():
		return
	_ground(canvas)
	if _zone_mode:
		_draw_zone_selection(canvas)
		_zone_controls(canvas)
		_painted = true
		return
	_discovery(canvas)
	_pins_and_route(canvas)
	var legend := "白点 自己 · 金线 引路" if projection.wrap else "旧图 · 空白为未知"
	if _goal > 0:
		legend = "引路 · " + ("西岸水域站" if _to_dock else str(_places[_goal - 1].name))
	var note := _legend_rect(legend)
	if note.has_area() and _clear_label(note):
		canvas.draw_rect(note, Color("102630dc"))
		var label_box := Rect2(note.position + Vector2(LEGEND_PAD, 0), note.size - Vector2(2.0 * LEGEND_PAD, 0))
		_label(canvas, label_box, legend, GOLD if _goal else CREAM)
	_controls(canvas)
	_painted = true


func button(key: StringName) -> Rect2:
	return _buttons.get(key, Rect2())


func pin_rect(index: int) -> Rect2:
	for item in _pins:
		if not item.dock and item.index == index and item.count == 1:
			return Rect2(item.pixel - Vector2.ONE * PIN_RADIUS, Vector2.ONE * PIN_RADIUS * 2)
	return Rect2()


func cancel_input() -> void:
	_fingers.clear()
	_tap = false
	_drag_enabled = false


## 缩放安全区或焦点切换时，下一次真正重绘前不允许沿用旧热区。
func invalidate_input() -> void:
	cancel_input()
	if _zone_mode:
		_reset_zone_selection()
	_painted = false
	_pins.clear()
	_buttons.clear()


func back() -> bool:
	cancel_input()
	if _menu:
		_menu = false
	elif selected >= 0:
		selected = -1
	else:
		return false
	_painted = false
	return true


func _control_at(point: Vector2) -> StringName:
	for key in _buttons:
		if _buttons[key].has_point(point):
			return key
	return &""


func _select_place(index: int) -> void:
	selected = posmod(index, _places.size())
	_dock_detail = false
	projection.center = _position(selected)
	projection.scale = maxf(1.0, projection.scale)
	projection.constrain()


## 命令只来自已画出的按钮。空地只收起详情，点位只预览，绝不隐式传送。
func tap(point: Vector2) -> StringName:
	if not _painted:
		return &""
	_painted = false
	var action := _control_at(point)
	if _zone_mode:
		return _zone_action(action, point)
	match action:
		&"fit", &"locate":
			if action == &"fit":
				projection.fit()
			else:
				projection.locate()
			selected = -1
			_menu = false
		&"plus", &"minus":
			var pivot := projection.frame.get_center()
			projection.gesture(pivot, pivot, 2.0 if action == &"plus" else 0.5)
		&"menu": _menu = not _menu
		&"places": _select_place(_current)
		&"prev": _select_place(selected - 1)
		&"next": _select_place(selected + 1)
		&"dismiss": selected = -1
		&"base":
			selected = _current
			return &"guide"
		&"guide": return &"dock" if _dock_detail else &"guide"
		&"travel": return &"travel" if _can_travel() else &""
		&"cancel": return &"cancel" if _goal > 0 else &""
		&"":
			_menu = false
			selected = -1
			for mark in _pins:
				if point.distance_to(mark.pixel) > PIN_RADIUS:
					continue
				if mark.count > 1:
					projection.gesture(mark.pixel, projection.frame.get_center(), 2.5)
				else:
					selected = mark.index
					_dock_detail = mark.dock
				break
		_: return action
	return &""


func input(event: InputEvent, point: Vector2) -> StringName:
	if event is InputEventScreenTouch:
		if event.canceled:
			cancel_input()
		elif event.pressed:
			_press(event.index, point)
		else:
			return _release(event.index, point)
	elif event is InputEventScreenDrag:
		_drag(event.index, point)
	elif event is InputEventMouseButton:
		if event.canceled:
			cancel_input()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_press(-1, point)
			else:
				return _release(-1, point)
		elif _painted and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] \
				and projection.frame.has_point(point) and _fingers.is_empty():
			projection.gesture(point, point, 1.5 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.5)
			_painted = false
	elif event is InputEventMouseMotion:
		_drag(-1, point)
	return &""


func _press(index: int, point: Vector2) -> void:
	if _fingers.is_empty():
		if not _painted:
			return
		_down = point
		_tap = true
		_drag_enabled = projection.frame.has_point(point) and _control_at(point) == &""
	else:
		_tap = false
		if not projection.frame.has_point(point) or _control_at(point) != &"":
			_drag_enabled = false
	_fingers[index] = point


func _drag(index: int, point: Vector2) -> void:
	if not _fingers.has(index):
		return
	var previous: Vector2 = _fingers[index]
	_fingers[index] = point
	if not _drag_enabled and point.distance_to(_down) > TAP_SLOP:
		_tap = false
	if not _drag_enabled or _fingers.size() > 2:
		return
	if _fingers.size() == 1:
		if _tap and point.distance_to(_down) <= TAP_SLOP:
			return
		projection.gesture(_down if _tap else previous, point, 1.0)
	else:
		var keys := _fingers.keys()
		var other: Vector2 = _fingers[keys[1] if keys[0] == index else keys[0]]
		var ratio := maxf(4.0, point.distance_to(other)) / maxf(4.0, previous.distance_to(other))
		projection.gesture((other + previous) * 0.5, (other + point) * 0.5, ratio)
	_tap = false
	_painted = false


func _release(index: int, point: Vector2) -> StringName:
	if not _fingers.has(index):
		return &""
	_fingers.erase(index)
	if not _fingers.is_empty():
		return &""
	var commit := _tap and point.distance_to(_down) <= TAP_SLOP and _control_at(point) == _control_at(_down)
	cancel_input()
	return tap(_down) if commit else &""
