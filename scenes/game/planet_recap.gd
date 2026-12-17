extends RefCounted

## 首达回顾只消费已确认的历史副本；地图为区域示意，不从今天的清理、生产反推过去。
const Geo := preload("res://systems/world/world_geography.gd")
var _columns: Dictionary[int, int] = {}
const Rules := preload("res://data/milestone_rules.gd")
const ICONS := {
	"salvage": preload("res://assets/ui/capability_salvage.png"),
	"mechanics": preload("res://assets/ui/capability_mechanics.png"),
	"industry": preload("res://assets/ui/capability_industry.png"),
	"ecology": preload("res://assets/ui/capability_ecology.png"),
	"rebirth": preload("res://assets/ui/planet_restored.png"),
}
const VISITED := Color("78bad5")
const LAND := Color("8ce9ba")
const DIMMED := Color("284157")
const INK := Color("102b37")
const WEST := 21
const FINISH_MS := 2400
var seed_value := -1
var frames: Array[Dictionary] = []
var elapsed := 0
var playing := false
var finished := false
var _span := 0
var _last := 0
var _levels := ConfigLoader.load_level_list()


func close() -> void:
	_columns.clear()
	frames.clear()
	playing = false
	finished = false
	seed_value = -1
	elapsed = 0


func start(seed_id: int, record: Dictionary, journal: Dictionary, geo: Geo = null) -> bool:
	close()
	if seed_id < 0 or record.is_empty() or record.regions.size() != WEST:
		return false
	seed_value = seed_id
	# 历史遮罩按地名 ID 读取，列顺序只用于绘制，不推断到访或清理先后。
	for place in _levels:
		if geo == null:
			_columns[place.id] = place.grid_x
			continue
		var anchor := geo.anchor(place.id)
		var column := 0
		for other in _levels:
			var at := geo.anchor(other.id)
			if at.y == anchor.y and at.x < anchor.x:
				column += 1
		_columns[place.id] = column
	if journal.get("world_seed") == seed_value and journal.get("archive") == record:
		# 首达与下一笔生意可在同一模拟步内发生；只看首达时封存的边界，不能以时间反推。
		var issued := int(journal.get("first_mask", 0))
		for pos in Rules.ORDER.size():
			if (issued & (1 << pos)) == 0:
				continue
			var id: String = Rules.ORDER[pos]
			var entry: Dictionary = journal.entries.get(id, {})
			if not entry.is_empty() and entry.tick <= record.tick:
				var frame := entry.duplicate()
				frame.id = id
				frames.append(frame)
		# 同一步仅按目录稳定排列，不给同一刻编造不同的时间。
		frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if a.tick == b.tick:
				return Rules.ORDER.find(a.id) < Rules.ORDER.find(b.id)
			return a.tick < b.tick)
	var ready := 0
	var individuals := 0
	for k in record.regions:
		var region: Dictionary = record.regions[k]
		var level := WEST if k == "west_water" else int(k.get_slice("_", 1))
		ready |= 1 << (level - 1)
		for count in region.populations.values():
			individuals += count
	frames.append({"id": "planet_restored", "level_id": 0, "tick": record.tick,
		"visited_mask": ready, "cleared_mask": ready, "area": record.area, "total": record.total,
		"individuals": individuals})
	_span = clampi(9600 / frames.size(), 1000, 1700)
	_toggle()
	return true


func _duration() -> int:
	return (frames.size() - 1) * _span + FINISH_MS


func index() -> int:
	return -1 if frames.is_empty() else mini(frames.size() - 1, elapsed / _span)


func _toggle() -> void:
	if frames.is_empty():
		return
	if finished:
		elapsed = 0
		finished = false
	_last = Time.get_ticks_msec()
	playing = not playing


func _skip() -> void:
	if frames.is_empty():
		return
	finished = true
	playing = false
	elapsed = _duration()


## 只在回顾页可见时推进。切后台或长帧不直接跨过整个片段。
func _advance(ms: int) -> void:
	if not playing:
		return
	elapsed += clampi(ms, 0, 500)
	if elapsed >= _duration():
		_skip()


func paint(panel, back: Callable) -> void:
	if frames.is_empty():
		return
	var now := Time.get_ticks_msec()
	_advance(now - _last)
	_last = now
	var i := index()
	var frame := frames[i]
	var final: bool = frame.id == "planet_restored"
	var title := "回顾  %d/%d" % [i + 1, frames.size()]
	panel._text(10, 20, 85, title, panel.MINT, false, 13)
	panel._text(98, 19, 129, "种子 %d" % seed_value, panel.DIM)
	panel._button(232, 4, 70, "已抵达" if finished else "跳到结局", _skip, false, not finished)
	panel.draw_rect(Rect2(9, 30, 294, 3), DIMMED)
	panel.draw_rect(Rect2(9, 30, roundi(294.0 * elapsed / _duration()), 3), panel.GOLD)
	var phase := (elapsed - i * _span) / float(FINISH_MS if final else _span)
	_thumbnail(panel, frame, final, phase)
	_caption(panel, frame, final, phase)
	panel._button(9, 156, 92, "返回档案", back)
	var label := "重新播放" if finished else ("暂停" if playing else "继续播放")
	panel._button(110, 156, 92, label, _toggle, true)


func _thumbnail(panel, frame: Dictionary, final: bool, phase: float) -> void:
	panel.draw_rect(Rect2(9, 39, 120, 110), Color("192f41"))
	# 陆地严格按真实世界拓扑排列；西部水道是独立的负横坐标区，不能挤占陆地。
	for id in range(1, WEST + 1):
		var code := "西部水域"
		var cell := Rect2(14, 111, 110, 15)
		if id != WEST:
			var level: Dictionary = _levels[id - 1]
			cell = Rect2(14 + _columns[id] * 22, 44 + level.grid_y * 16, 21, 15)
			code = "%02d" % id
		var bit := 1 << (id - 1)
		var visited: bool = frame.visited_mask & bit != 0
		var clean: bool = frame.cleared_mask & bit != 0
		var bg := LAND if clean else (VISITED if visited else DIMMED)
		# 亮带扫过首通图只是转场，不是虚构的区域达成先后。
		if final and phase < 1.0:
			var wave := maxf(0.0, 1.0 - absf((cell.position.x + cell.position.y * 0.4) / 180.0 - phase) * 7.0)
			bg = bg.lerp(Color("fff1a8"), wave)
		panel.draw_rect(cell, bg)
		if id == frame.level_id:
			panel.draw_rect(cell.grow(1), panel.GOLD, false, 2)
		panel._text(int(cell.position.x), int(cell.position.y) + 11, int(cell.size.x), code,
			INK if visited else panel.DIM, true, 10)
	if final:
		panel._text(12, 142, 114, "首达地图 · 21/21", LAND, true, 10)
	else:
		panel.draw_rect(Rect2(18, 134, 7, 7), VISITED)
		panel._text(29, 142, 35, "到访", panel.DIM, false, 10)
		panel.draw_rect(Rect2(68, 134, 7, 7), LAND)
		panel._text(79, 142, 46, "已清空", panel.DIM, false, 10)


func _caption(panel, frame: Dictionary, final: bool, phase: float) -> void:
	var rule: Dictionary = Rules.RULES[frame.id]
	var rise := roundi(sin(phase * PI) * 3)
	panel._icon(ICONS[rule.category], 139, 43 - rise, 36)
	panel._text(181, 56, 122, rule.name, panel.GOLD, false, 13)
	panel._text(181, 73, 122, "第 %d 步" % frame.tick, panel.LIGHT)
	if final:
		panel._text(140, 96, 163, "%d 格全部达标" % frame.area, LAND)
		panel._text(140, 117, 163, "清除原生废品 %d 件" % frame.total, panel.LIGHT)
		panel._text(140, 138, 163, "动植物 %d · 负荷为零" % frame.individuals, panel.LIGHT)
		return
	var location := "全局经营"
	if frame.id == "waste_collected" and frame.level_id == 0:
		location = "野外"
	elif frame.level_id == WEST:
		location = "西部水域"
	elif frame.level_id > 0:
		location = "%02d %s" % [frame.level_id, _levels[frame.level_id - 1].name]
	panel._text(140, 96, 163, location, panel.MINT)
	panel._text(140, 117, 163, rule.description, panel.LIGHT, false, 10)
	panel._text(140, 138, 163, "清空原废品不等于生态达标", panel.DIM, false, 10)
