extends RefCounted

## 所有地貌、标记、路线和指尖反投影共用这一组参数。像素/格始终等比。
const Geo := preload("res://systems/world/world_geography.gd")
const Water := preload("res://systems/world/waterways.gd")
const BAND := 25.0
const MAX_SCALE := 12.0

var frame := Rect2()
var center := Vector2.ZERO
var extent := Vector2.ZERO
var scale := 1.0
var wrap := false
var origins := {}
var player := Vector2.ZERO


func setup(size: Vector2, geo: Geo, places: Array, current: int, local: Vector2) -> void:
	wrap = geo != null
	origins.clear()
	extent = Vector2(geo.world_size) if wrap else Vector2.ZERO
	for place in places:
		if wrap:
			origins[place.id] = Vector2(geo.anchor(place.id))
		else:
			# 原地名图里 1 与 10 之间没有路。给负横坐标的西水单留一条带，
			# 其他纬度只按已知连接画线，不把未知空白伪装成陆地或海面。
			var offset := Vector2(place.grid_x, place.grid_y) * Geo.CENTER
			if place.grid_x >= places[0].grid_x:
				offset.x += Water.WIDTH
			origins[place.id] = offset
			extent = extent.max(offset + Vector2.ONE * Geo.CENTER)
	player = world(places[current].id, local)
	resize(size)
	locate()


func resize(size: Vector2) -> void:
	frame = Rect2(0, BAND, size.x, size.y - 2.0 * BAND)
	if frame.has_area() and extent.x > 0:
		scale = clampf(scale, minimum(), MAX_SCALE)
		constrain()


func minimum() -> float:
	return minf(frame.size.x / extent.x, frame.size.y / extent.y)


func locate() -> void:
	center = player
	# 以当前机器人而非技术区域为中心；西河、站口与陆地基地可以同框。
	scale = clampf(frame.size.y / 48.0, minimum(), MAX_SCALE)


func fit() -> void:
	scale = minimum()
	center = extent * 0.5
	if wrap:
		center.x = player.x


func world(id: int, local: Vector2) -> Vector2:
	var result: Vector2 = origins[id] + local
	if wrap:
		result.x = fposmod(result.x, extent.x)
	return result


func constrain() -> void:
	center.x = fposmod(center.x, extent.x) if wrap else clampf(center.x, 0.0, extent.x)
	center.y = clampf(center.y, 0.0, extent.y)
	if scale * extent.y <= frame.size.y:
		center.y = extent.y * 0.5
	if not wrap and scale * extent.x <= frame.size.x:
		center.x = extent.x * 0.5


## 屏幕宽于星球时只绘一圈；横向拖动仍可让经线落在图中任意位置。
func map_box() -> Rect2:
	var width := minf(frame.size.x, extent.x * scale)
	var left := frame.get_center().x - width * 0.5
	var top := frame.get_center().y - center.y * scale
	return frame.intersection(Rect2(left, top, width, extent.y * scale))


func project(point: Vector2) -> Vector2:
	var delta := point - center
	if wrap:
		delta.x = fposmod(delta.x, extent.x)
		if delta.x > extent.x * 0.5:
			delta.x -= extent.x
	return frame.get_center() + delta * scale


## 不裁整数，双指缩放锚定在手指之间；跨经线可在松手前平滑通过 0。
func unproject(pixel: Vector2) -> Vector2:
	var point := center + (pixel - frame.get_center()) / scale
	if wrap:
		point.x = fposmod(point.x, extent.x)
	return point


func gesture(previous: Vector2, current: Vector2, ratio: float) -> void:
	var anchor := unproject(previous)
	scale = clampf(scale * ratio, minimum(), MAX_SCALE)
	center = anchor - (current - frame.get_center()) / scale
	constrain()


func visible() -> Rect2:
	var rect := map_box()
	var first := center + (rect.position - frame.get_center()) / scale
	return Rect2(first, rect.size / scale)


## 纹理可见副本按列裁剪；不会把东西两侧排成两个世界，南北不循环。
func blit(canvas: CanvasItem, texture: Texture2D, world_rect: Rect2) -> void:
	if texture == null:
		return
	var box := map_box()
	var pixel := frame.get_center() + (world_rect.position - center) * scale
	var rect := Rect2(pixel, world_rect.size * scale)
	var period := extent.x * scale
	if wrap:
		rect.position.x = box.position.x + fposmod(pixel.x - box.position.x, period)
		if rect.end.x > box.position.x + period:
			_part(canvas, texture, Rect2(rect.position - Vector2(period, 0), rect.size), box)
	_part(canvas, texture, rect, box)


func _part(canvas: CanvasItem, texture: Texture2D, rect: Rect2, box: Rect2) -> void:
	if not box.intersects(rect):
		return
	var dst := box.intersection(rect)
	var ratio := texture.get_size() / rect.size
	var src := Rect2((dst.position - rect.position) * ratio, dst.size * ratio)
	canvas.draw_texture_rect_region(texture, dst, src)


## 按相邻格的最短有向距离拆开接缝；两段分别裁进可见画幅。
func segment(canvas: CanvasItem, a: Vector2, b: Vector2, ink: Color, width: float) -> void:
	var p := project(a)
	var q := project(b)
	var period := extent.x * scale
	if wrap and absf(q.x - p.x) > period * 0.5:
		var offset := Vector2(period * signf(p.x - q.x), 0)
		_line(canvas, p - offset, q, ink, width)
		q += offset
	_line(canvas, p, q, ink, width)


func _line(canvas: CanvasItem, a: Vector2, b: Vector2, ink: Color, width: float) -> void:
	var box := map_box()
	var delta := b - a
	var start := 0.0
	var stop := 1.0
	for axis in 2:
		if is_zero_approx(delta[axis]):
			if a[axis] < box.position[axis] or a[axis] > box.end[axis]:
				return
			continue
		var lo: float = (box.position[axis] - a[axis]) / delta[axis]
		var hi: float = (box.end[axis] - a[axis]) / delta[axis]
		start = maxf(start, minf(lo, hi))
		stop = minf(stop, maxf(lo, hi))
		if stop <= start:
			return
	canvas.draw_line(a + delta * start, a + delta * stop, ink, width)
