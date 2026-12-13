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
const FISH := preload("res://assets/wildlife/reef_fish.png")
const KELP := preload("res://assets/flora/coastal_kelp_loose.png")
const STATION := preload("res://assets/industry/wet_recovery_station.png")
const BUBBLE := preload("res://assets/effects/dive_bubble_stamp.png")
const FONT := preload("res://assets/fonts/fusion-pixel-12px-zh_hans.ttf")
const DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
var last_form := 0
var transition := ""
var switched := 0


func draw_coast(canvas: CanvasItem, sea, rect: Rect2, tick: int) -> void:
	if not sea.active or rect.position.x > 64:
		return
	for y in range(maxi(0, floori(rect.position.y / 16)), mini(64, ceili(rect.end.y / 16))):
		for x in range(maxi(-W.WIDTH, floori(rect.position.x / 16)), mini(1, ceili(rect.end.x / 16))):
			var cell := Vector2i(x, y)
			var p := Vector2(cell) * 16
			var tile := Rect2(p, Vector2(16, 16))
			var code: int = sea.terrain(cell)
			var n := absi(hash(cell)) % 997
			var phase := tick * 0.055 + n
			if code == W.ROCK:
				canvas.draw_texture_rect(SAND, tile, false, Color("bdd1a9"))
				if n % 6 == 0:
					canvas.draw_texture_rect(PLANT, tile.grow(2), false)
				elif n % 3 == 0:
					canvas.draw_texture_rect_region(EDGE, tile, Rect2(24 * (2 + n % 4), 0, 24, 24))
				continue
			if code == W.REEF:
				canvas.draw_texture_rect(SEA, tile, false, Color("59779a"))
				canvas.draw_texture_rect(STONE, tile.grow(3), false, Color("9da5bc"))
				continue
			if code == W.DEEP:
				canvas.draw_texture_rect_region(BED, tile, Rect2(n % 8 * 16, 0, 16, 16), Color("617bbb"))
				if n % 9 == 0:
					canvas.draw_texture_rect(KELP, tile.grow(2), false, Color("6fc7ba"))
				if n % 37 == 0:
					canvas.draw_texture_rect_region(FISH, Rect2(p + Vector2(sin(phase * 0.5) * 4, cos(phase)), Vector2(18, 18)), Rect2((tick / 6 + n) % 4 * 24, 0, 24, 24))
			else:
				canvas.draw_texture_rect(SEA if x < -20 else RIVER, tile, false, Color("83c5e9") if y < 20 else Color.WHITE)
				if n % 4 == 0:
					canvas.draw_rect(Rect2(p + Vector2(5 + sin(phase) * 3, 5 + n % 7), Vector2(5, 1)), Color("c5ffff66"))
			for dir in DIRS:
				var other: int = sea.terrain(cell + dir)
				if other != W.ROCK and not (other == W.DEEP and code == W.SURFACE):
					continue
				var side := Vector2(dir)
				var edge := p + Vector2(8, 8) + side * 7
				var half := side.orthogonal() * 8
				canvas.draw_line(edge - half, edge + half, Color("cfbe88") if other == W.ROCK else Color("60c6d3"), 2)
				canvas.draw_line(edge - half - side * 2, edge + half - side * 2, Color("e7fff9c4"), 1)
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
