extends RefCounted

## 西岸海图：原点在西北，站台在水陆边界东侧。所有标记和航线沿用同一投影。
const W := preload("res://systems/world/waterways.gd")
const HEIGHT := 64
const CHART_WIDTH := W.WIDTH + 4
const MARK_RADIUS := 2.0
const LAND := Color("374e46")
const SHOAL := Color("9fcec0")
const ROCK := Color("252334")
const SURFACE := Color("348e9f")
const DEEP := Color("214575")
const REEF := Color("afab91")
var _texture: ImageTexture
var _seed := -1
var _world_size := Vector2i.ZERO


func project(point: Vector2, side: float) -> Vector2:
	var scale := (side - MARK_RADIUS * 2.0) / HEIGHT
	var padding := (Vector2.ONE * side - Vector2(CHART_WIDTH, HEIGHT) * scale) * 0.5
	return padding + (point + Vector2(W.WIDTH, 0)) * scale


func chart_image(tiles: PackedByteArray) -> Image:
	var image := Image.create(CHART_WIDTH, HEIGHT, false, Image.FORMAT_RGBA8)
	image.fill(LAND)
	for y in HEIGHT:
		for x in W.WIDTH + 1:
			# 地形按距岸距离保存，西侧负坐标对应递增的列号。
			var code := tiles[y * (W.WIDTH + 1) + W.WIDTH - x]
			if code == W.ROCK:
				image.set_pixel(x, y, ROCK)
			elif code == W.SHOAL:
				image.set_pixel(x, y, SHOAL)
			elif code == W.SURFACE:
				image.set_pixel(x, y, SURFACE)
			elif code == W.DEEP:
				image.set_pixel(x, y, DEEP)
			elif code == W.REEF:
				image.set_pixel(x, y, REEF)
	return image


func paint(canvas: CanvasItem, origin: Vector2, side: float, sea: Dictionary, pos: Vector2, path: Array) -> void:
	var world_size: Vector2i = sea.get("world_size", Vector2i.ZERO)
	if _texture == null or sea.seed != _seed or world_size != _world_size:
		_world_size = world_size
		_texture = ImageTexture.create_from_image(chart_image(sea.tiles))
		_seed = sea.seed
	var inset := project(Vector2(-W.WIDTH, 0), side)
	var box := Rect2(origin + inset, Vector2.ONE * side - inset * 2)
	canvas.draw_texture_rect(_texture, box, false)
	canvas.draw_rect(box.grow(0.5), Color("739e95"), false, 1)
	for row in sea.finds:
		var center := origin + project(row.position, side)
		var color := Color("ffcd74") if row.layer == W.SURFACE else Color("b4b7fb")
		if row.layer == W.DEEP:
			canvas.draw_rect(Rect2(center - Vector2.ONE, Vector2(2, 2)), color)
		else:
			canvas.draw_circle(center, 1.1, color)
		if row.interactive:
			canvas.draw_circle(center, 2.1, Color("e8f7ab"), false, 0.9)
	var player := origin + project(pos, side)
	if not path.is_empty():
		var points := PackedVector2Array([player])
		for p in path:
			if not Rect2(-W.WIDTH, 0, CHART_WIDTH, HEIGHT).has_point(p):
				break
			points.append(origin + project(p, side))
		if points.size() > 1:
			canvas.draw_polyline(points, Color("ffed85"), 1.4)
	var dock := origin + project(W.SHORE, side)
	canvas.draw_rect(Rect2(dock - Vector2(2, 2), Vector2(4, 4)), Color("9affcc"))
	canvas.draw_circle(player, MARK_RADIUS + 0.6, Color("17242e"))
	canvas.draw_circle(player, MARK_RADIUS, Color.WHITE)
