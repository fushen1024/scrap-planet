extends Node2D

## 原生件与遗迹各一层。只持有 D 可视窗内的页面，不保留目录、模拟或跨档引用。
## F 每个 8×8 页内至多一个地点（三个部件、六件可捡废品）；不为物件创建独立节点。
const PAGE := 8
const TILE := 16
const ART := {
	"ruin_broken_wall": preload("res://assets/props/ruin_broken_wall.png"),
	"weathered_crates": preload("res://assets/props/weathered_crates.png"),
	"coastal_shipwreck": preload("res://assets/props/coastal_shipwreck.png"),
	"fence_broken": preload("res://assets/props/fence_broken.png"),
	"river_reeds": preload("res://assets/props/river_reeds.png"),
}
const BOLLARD := preload("res://assets/props/yard_bollard.png")
const SHADE := Color("49342156")

class Batch extends Node2D:
	var stamps := []

var _sites := {}
var _goods := {}
var _origin := Vector2i.ZERO
var _window := Rect2i()


func _init() -> void:
	# 高于恢复色、低于真实车辆、设备和吸附动画。遗迹没有碰撞或可进入的门。
	z_index = -2


func clear_pages() -> void:
	_window = Rect2i()
	_origin = Vector2i.ZERO
	_retire(_sites, {})
	_retire(_goods, {})


func sync(origin: Vector2i, window: Rect2i, dirty: bool, landmarks: Array, items: Array,
		textures: Dictionary) -> void:
	if not dirty and origin == _origin and window == _window:
		return
	_origin = origin
	_window = window
	_sync_batches(_sites, landmarks, true, ART)
	_sync_batches(_goods, items, false, textures)


func _retire(pool: Dictionary, keep: Dictionary) -> void:
	for key in pool.keys():
		if not keep.has(key):
			var old: Batch = pool[key]
			old.hide()
			old.stamps = []
			old.queue_free()
			pool.erase(key)


func _sync_batches(pool: Dictionary, rows: Array, scenery: bool, textures: Dictionary) -> void:
	var seen := {}
	var groups := {}
	var offsets := {}
	for row: Dictionary in rows:
		var cell: Vector2i = row.cell
		var key := Vector2i(cell.x >> 3, cell.y >> 3)
		var in_page := cell - key * PAGE
		# A 已投影到镜头这一侧。position 是左上格中心，而不是整个占地的中心。
		var at: Vector2 = row.position
		var offset := Vector2i(at.floor()) - in_page
		if not _window.has_point((_origin + offset) / PAGE) or seen.has(row.id):
			continue
		var tex: Texture2D = textures.get(row.visual if scenery else row.item_id)
		if tex == null:
			continue
		seen[row.id] = true
		if not groups.has(key):
			groups[key] = []
			offsets[key] = Vector2(offset * TILE)
		var stamp := {"tex": tex, "pos": Vector2(in_page * TILE)}
		if scenery:
			stamp.extent = Vector2(row.footprint * TILE)
			stamp.side = row.variant
			stamp.detail = row.detail
			stamp.visual = row.visual
			stamp.primary = row.primary
		groups[key].append(stamp)
	_retire(pool, groups)
	for key in groups:
		var batch: Batch = pool.get(key)
		if batch == null:
			batch = Batch.new()
			batch.z_index = 0 if scenery else 1
			batch.draw.connect(_paint.bind(batch, scenery))
			pool[key] = batch
			add_child(batch)
		batch.position = offsets[key]
		# 跨界只平移；清空一件不使相邻遗迹重画。
		if batch.stamps != groups[key]:
			batch.stamps = groups[key]
			batch.queue_redraw()


func _paint(batch: Batch, scenery: bool) -> void:
	for stamp: Dictionary in batch.stamps:
		if scenery:
			_ruin(batch, stamp)
		else:
			# 可吸附物保持本色和原有 24 像素轮廓，独有短亮标；清空后不再画此物。
			var p: Vector2 = stamp.pos
			batch.draw_rect(Rect2(p + Vector2(2, 13), Vector2(12, 2)), SHADE)
			batch.draw_texture_rect(stamp.tex, Rect2(p - Vector2(4, 4), Vector2(24, 24)), false)
			batch.draw_rect(Rect2(p + Vector2(11, 0), Vector2(4, 1)), Color("e5ff9f"))
			batch.draw_rect(Rect2(p + Vector2(14, 1), Vector2(1, 2)), Color("e5ff9f"))


## 只在 F 预留的格内铺低地基，路迹断在缺口；不借无碰撞遗迹画立墙。
func _ruin(canvas: CanvasItem, mark: Dictionary) -> void:
	var p: Vector2 = mark.pos
	var size: Vector2 = mark.extent
	var right: bool = mark.side == 1
	var x := size.x - 10 if right else 2.0
	var foot := p + Vector2(0, size.y - 4)
	var ink := Color("dbceb8e5") if mark.primary else Color("c8bcaeda")
	canvas.draw_rect(Rect2(foot + Vector2(1, 0), Vector2(size.x - 2, 3)), SHADE)
	match mark.detail:
		"pier":
			for i in 5:
				var y := 6 + ((i + int(right)) % 3)
				canvas.draw_rect(Rect2(p + Vector2(2 + 6 * i, y), Vector2(5, 7)), Color("956843"))
			ink = Color("f9d188e9")
		"pipe":
			canvas.draw_rect(Rect2(foot + Vector2(3, -2), Vector2(26, 3)), Color("836c5b"))
			canvas.draw_rect(Rect2(p + Vector2(x, 6), Vector2(5, 22)), Color("a49882"))
			ink = Color("e7d7c9ed")
		"shed":
			canvas.draw_rect(Rect2(p + Vector2(2, 9), Vector2(28, 15)), Color("6c63375c"))
			canvas.draw_rect(Rect2(foot + Vector2(x - 1, -3), Vector2(9, 3)), Color("9d7244"))
			ink = Color("d2dc99e1")
		"hull":
			canvas.draw_rect(Rect2(foot + Vector2(3, -3), Vector2(41, 4)), Color("60795ba6"))
			ink = Color("e9dfc3ef")
	var art_height := size.y - (7 if mark.primary and size.y > 16 else 3)
	canvas.draw_texture_rect(mark.tex, Rect2(foot + Vector2(0, 2 - art_height), Vector2(size.x, art_height)), false, ink)
	match mark.detail:
		"pier":
			canvas.draw_rect(Rect2(p + Vector2(x, 3), Vector2(4, 9)), Color("63462f"))
			canvas.draw_rect(Rect2(p + Vector2(x, 3), Vector2(4, 2)), Color("daba86"))
		"bollard":
			if mark.visual != "river_reeds":
				canvas.draw_texture_rect(BOLLARD, Rect2(p + Vector2(x, 3), Vector2(9, 12)), false)
		"pipe":
			canvas.draw_rect(Rect2(foot + Vector2(x, -5), Vector2(8, 6)), Color("a75836"))
			canvas.draw_rect(Rect2(foot + Vector2(x + 2, -4), Vector2(4, 4)), Color("493834"))
		"shoulder", "threshold", "shed":
			canvas.draw_rect(Rect2(foot + Vector2(x, 1), Vector2(7, 2)), Color("deb880"))
			canvas.draw_rect(Rect2(foot + Vector2(x + 1, 3), Vector2(4, 1)), Color("765336"))
		"hull", "tackle":
			var loop := foot + Vector2(x + 4, -1)
			canvas.draw_circle(loop, 3, Color("cfad73"), false, 1.0)
			canvas.draw_rect(Rect2(loop + Vector2(-4, 2), Vector2(5, 1)), Color("ecd9a6"))
