extends RefCounted

const W := preload("res://systems/world/waterways.gd")
const MOTION := preload("res://assets/robot/terrain_motion/collector_terrain_motion.tres")
const SEA := preload("res://assets/ground/sea_base.png")
const RIVER := preload("res://assets/ground/river_base.png")
const BED := preload("res://assets/ground/waterways/seabed.png")
const SAND := preload("res://assets/ground/sand_plain.png")
const STONE := preload("res://assets/props/desert_boulder.png")
const PLANT := preload("res://assets/props/river_reeds.png")
const EDGE := preload("res://assets/ground/waterways/shore_details.png")
const STATION := preload("res://assets/industry/wet_recovery_station.png")
const BUBBLE := preload("res://assets/effects/dive_bubble_stamp.png")
const FONT := preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
const DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
var last_form := 0
var transition := ""
var switched := 0


## 静态底色和水纹分开。环形世界只传规范格，旧档使用旧图格，均不按 x/y 阈值切色。
static func draw_bottom(canvas: CanvasItem, tile: Rect2, code: int, n: int,
		palette := Color.TRANSPARENT) -> void:
	if code == W.ROCK:
		canvas.draw_texture_rect(SAND, tile, false, Color("706860"))
		canvas.draw_rect(tile, Color("312e3280"))
		canvas.draw_texture_rect(STONE, tile, false)
	elif code == W.LAND:
		canvas.draw_texture_rect(SAND, tile, false, Color("bdd1a9"))
		if n % 6 == 0:
			canvas.draw_texture_rect(PLANT, tile.grow(-1), false)
		elif n % 3 == 0:
			canvas.draw_texture_rect_region(EDGE, tile, Rect2(24 * (2 + n % 4), 0, 24, 24))
	elif code == W.REEF:
		canvas.draw_texture_rect(SEA, tile, false, Color("59779a"))
		canvas.draw_texture_rect(STONE, tile, false, Color("9da5bc"))
	elif code == W.SHOAL:
		# 可涉浅滩必须露出沙底，不与需要浮航的蓝水连成一块。
		canvas.draw_texture_rect(SAND, tile, false, Color("dee4bf"))
		var foam := Color(palette, 0.57) if palette.a > 0.0 else Color("59cecf73")
		canvas.draw_rect(tile, foam)
	elif code == W.DEEP:
		var tint := Color("617bbb")
		if palette.a > 0.0:
			canvas.draw_rect(tile, palette)
			tint.a = 0.36
		canvas.draw_texture_rect_region(BED, tile, Rect2(n % 8 * 16, 0, 16, 16), tint)
		if n % 9 == 0:
			canvas.draw_texture_rect_region(EDGE, tile, Rect2(72, 0, 24, 24), Color("6599b5b0"))
	elif palette.a > 0.0:
		canvas.draw_rect(tile, palette)
		if n % 6 == 0:
			canvas.draw_texture_rect(RIVER, tile, false, Color("92cfef24"))
	else:
		canvas.draw_texture_rect(RIVER, tile, false, Color("92cfef"))


static func has_ripple(code: int, n: int) -> bool:
	return (code == W.SHOAL and n % 5 < 3) or (code == W.SURFACE and n % 4 == 0) \
		or (code == W.DEEP and n % 37 == 0)


static func draw_ripple(canvas: CanvasItem, p: Vector2, code: int, n: int, tick: int) -> void:
	var phase := tick * 0.055 + n
	if code == W.SHOAL:
		canvas.draw_rect(Rect2(p + Vector2(3 + roundf(sin(phase) * 2), 4 + n % 8), Vector2(7, 1)), Color("e8fff5df"))
	else:
		var tint := Color("95c8e378") if code == W.DEEP else Color("c5ffff66")
		canvas.draw_rect(Rect2(p + Vector2(5 + roundf(sin(phase) * 3), 5 + n % 7), Vector2(5, 1)), tint)


func draw_tile(canvas: CanvasItem, tile: Rect2, seed_cell: Vector2i, code: int, tick: int) -> void:
	var n := absi(hash(seed_cell)) % 997
	draw_bottom(canvas, tile, code, n)
	if has_ripple(code, n):
		draw_ripple(canvas, tile.position, code, n, tick)


## 水中也有岸坡：清澈深水与沙底之间是断续的水色过渡，不是一个描边。
## 仅接触真实其他水深的方格有这些齐地角片；每笔最多延伸半格，中部保留明显深浅。
static func draw_depth_fringe(canvas: CanvasItem, p: Vector2, side: Vector2, n: int, sandy: bool) -> void:
	var along := side.orthogonal()
	var edge := p + Vector2(8, 8) + side * 8 - along * 8
	var ink := Color("7daea8d9") if sandy else Color("487a9ceb")
	var wash := Color("8bb7a658") if sandy else Color("4b8bb766")
	for i in 4:
		var salt := n * 31 + i * 47
		var reach := 1 + ((salt >> (i + 2)) & 3)
		var strip := edge + along * (i * 4)
		var span := 4 if (salt & 7) != 0 else 3
		canvas.draw_rect(Rect2(strip, along * span - side * reach).abs(), ink)
		if (salt & 3) != 0:
			var tail := strip - side * reach + along * (salt % 2)
			canvas.draw_rect(Rect2(tail, along * (3 if span == 4 else 2)
				- side * (1 + ((salt >> 6) & 3))).abs(), wash)


## 水格独占岸边：同一边不从旱侧勾第二遍。断开高光，内角留出砾石和水色。
static func draw_bank(canvas: CanvasItem, p: Vector2, side: Vector2, n: int, shallow: bool) -> void:
	var along := side.orthogonal()
	var edge := p + Vector2(8, 8) + side * 8 - along * 8
	var wet := Color("b7b482") if shallow else Color("77b9a9")
	for i in 4:
		var strip := edge + along * (i * 4)
		var reach := 1 + ((n >> (i * 2)) & 3)
		canvas.draw_rect(Rect2(strip, along * 4 - side * reach).abs(), wet)
		if (n + i * 3) % 5 < 2:
			canvas.draw_rect(Rect2(strip - side * reach, along * 3 - side).abs(), Color("e2f6daae"))


func draw_coast(canvas: CanvasItem, sea, rect: Rect2, tick: int) -> void:
	if not sea.active or rect.position.x > 64:
		return
	# 环形地表的西岸和其他岸线共用地理页。这里不再用矩形盖掉已画好的新岸。
	if sea.geo == null:
		for y in range(maxi(0, floori(rect.position.y / 16)), mini(64, ceili(rect.end.y / 16))):
			for x in range(maxi(-W.WIDTH, floori(rect.position.x / 16)), mini(1, ceili(rect.end.x / 16))):
				var cell := Vector2i(x, y)
				var p := Vector2(cell) * 16
				var code: int = sea.terrain(cell)
				draw_tile(canvas, Rect2(p, Vector2(16, 16)), cell, code, tick)
				if code in [W.ROCK, W.LAND, W.REEF]:
					continue
				for dir: Vector2i in DIRS:
					if sea.terrain(cell + dir) in [W.ROCK, W.LAND]:
						draw_bank(canvas, p, Vector2(dir), absi(hash(cell)), code == W.SHOAL)
	var origin := W.SHORE * 16
	canvas.draw_texture_rect(STATION, Rect2(origin - Vector2(22, 31), Vector2(44, 33)), false)
	canvas.draw_rect(Rect2(origin + Vector2(-20, -41), Vector2(40, 13)), Color("123543"))
	canvas.draw_string(FONT, origin + Vector2(-20, -31), "水域站", HORIZONTAL_ALIGNMENT_CENTER, 40, 11, Color("a0fce3"))


func draw_vehicle(canvas: CanvasItem, mode: int, rect: Rect2, direction: String, moving: bool, tick: int) -> bool:
	if mode != last_form:
		transition = "float_exit" if mode == W.LAND else ("dive_down" if mode == W.DEEP else ("dive_up" if last_form == W.DEEP else "float_enter"))
		switched = tick
		last_form = mode
	var elapsed := tick - switched
	var changing := not transition.is_empty() and elapsed >= 0 and elapsed < 12
	if mode == W.LAND and not changing:
		return false
	var clip := transition if changing else ("dive_swim" if mode == W.DEEP else "float_sail")
	var name := StringName(clip + "_" + direction)
	var frame := floori(elapsed * 0.5) if changing else (floori(tick / 4.0) % 6 if moving else 0)
	frame = clampi(frame, 0, MOTION.get_frame_count(name) - 1)
	var axis: Vector2 = {"west": Vector2.LEFT, "east": Vector2.RIGHT, "north": Vector2.UP, "south": Vector2.DOWN}[direction]
	var center := rect.get_center()
	if moving and mode == W.SURFACE:
		for i in 4:
			var aft := center - axis * (9 + i * 3)
			for sign_side in [-1, 1]:
				var mark: Vector2 = aft + axis.orthogonal() * (4 + i * 2) * sign_side
				canvas.draw_line(mark, mark + axis * 3, Color(0.8, 1, 1, 0.85 - i * 0.18), 1)
	if mode == W.DEEP:
		for i in 4:
			var rise := posmod(tick + i * 12, 48)
			var at := center - axis * 8 + Vector2(sin(rise / 6.0) * 4, -rise * 0.6)
			canvas.draw_texture_rect(BUBBLE, Rect2(at, Vector2(7, 7)), false, Color(1, 1, 1, 1.0 - rise / 48.0))
	canvas.draw_texture_rect(MOTION.get_frame_texture(name, frame), rect, false)
	return true
