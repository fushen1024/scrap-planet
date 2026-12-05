extends RefCounted

const TURBINE := "industry/wind_turbine_base"
const SOLAR_FARM := "industry/solar_farm_array"
const ROTOR := preload("res://assets/industry/wind_turbine_rotor.png")
const MAX_BODY := Vector2(74, 41)
const FRAME_COLOR := Color("#293b43")
const FRAME_TOP := Color("#647b7b")
const FRAME_EDGE := Color("#a0aaa0")
const ROOF_ANCHORS := {
	"industry/alloy_foundry": [0.18, 0.51],
	"industry/market_terminal": [0.19, 0.52],
	"industry/module_assembly_lab": [0.19, 0.58],
	"industry/interstellar_trade_office": [0.19, 0.54],
}

var texture: ImageTexture
var lift_points := PackedVector2Array()
var strap_points: Array[PackedVector2Array] = []


func _init(source: Texture2D, path: String) -> void:
	var body := source.get_image()
	body.convert(Image.FORMAT_RGBA8)
	# Ground shadows in the catalog art are translucent. The opaque structure rides on its own frame.
	for y in body.get_height():
		for x in body.get_width():
			if body.get_pixel(x, y).a < 0.99:
				body.set_pixel(x, y, Color(0, 0, 0, 0))
	var is_turbine := path == TURBINE
	if is_turbine:
		# Use the same hub placement as the catalog detail view.
		var combined := Image.create_empty(body.get_width(), body.get_height() + 5, false, Image.FORMAT_RGBA8)
		var rotor := ROTOR.get_image()
		rotor.convert(Image.FORMAT_RGBA8)
		combined.blit_rect(body, Rect2i(Vector2i.ZERO, body.get_size()), Vector2i(0, 5))
		combined.blit_rect_mask(rotor, rotor, Rect2i(Vector2i.ZERO, rotor.get_size()), Vector2i(2, 1))
		body = combined
	body = body.get_region(body.get_used_rect())
	var ratio := minf(1.0, minf(MAX_BODY.x / body.get_width(), MAX_BODY.y / body.get_height()))
	if ratio < 1.0:
		var fitted := (Vector2(body.get_size()) * ratio).round()
		body.resize(int(fitted.x), int(fitted.y), Image.INTERPOLATE_NEAREST)

	var width := body.get_width()
	var height := body.get_height()
	var platform := Image.create_empty(width + 6, height + 4, false, Image.FORMAT_RGBA8)
	var depth := 22 if path == SOLAR_FARM else 3
	platform.fill_rect(Rect2i(3, height - depth, width, depth + 1), FRAME_TOP)
	platform.fill_rect(Rect2i(4, height - depth, width - 2, 1), FRAME_EDGE)
	platform.fill_rect(Rect2i(0, height, width + 6, 4), FRAME_COLOR)
	platform.fill_rect(Rect2i(1, height, width + 4, 1), FRAME_EDGE)
	for x in [3, width + 1]:
		platform.fill_rect(Rect2i(x, height + 2, 2, 1), Color("#d5a866"))
	platform.blit_rect_mask(body, body, Rect2i(Vector2i.ZERO, body.get_size()), Vector2i(3, 0))
	texture = ImageTexture.create_from_image(platform)

	var fractions: Array = ROOF_ANCHORS.get(path, [0.25, 0.71])
	for fraction: float in fractions:
		var x := roundi((width - 1) * fraction)
		var front_y := _top_at(body, x)
		var back_x := mini(x + 4, width - 1)
		var back_y := _top_at(body, back_x)
		if is_turbine:
			x = floori(width * 0.5) + (-3 if fraction < 0.5 else 1)
			front_y = roundi(height * 0.58)
			back_x = x + 2
			back_y = front_y - 4
		var front := Vector2(x + 3, minf(front_y + 5, height))
		var back := Vector2(back_x + 3, back_y)
		if path == SOLAR_FARM:
			# The array travels on a shared frame. Hook and tie down the frame clear of the panels.
			front = Vector2(3 if fraction < 0.5 else width + 2, height)
			back = front - Vector2(0, depth - 1)
		strap_points.append(PackedVector2Array([Vector2(front.x, height + 3), front, back]))
		lift_points.append(back)


static func _top_at(body: Image, x: int) -> int:
	for y in body.get_height():
		if body.get_pixel(x, y).a > 0.99:
			return y
	return body.get_height() - 1
