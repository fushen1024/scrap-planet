class_name TouchJoystick
extends Control

## 虚拟摇杆的显示与状态。输入由 GameRoot 统一分发（见 game.gd 的 _input），
## 这样卸载按钮和摇杆不会抢同一根手指。
## 只输出方向，不直接改模拟状态。

signal direction_changed(direction: Vector2)

const BASE_SIZE := 36.0
const THUMB_SIZE := 16.0
const DEAD_ZONE := 2.0
const MAX_TRAVEL := 12.0
const IDLE_MARGIN := 8.0
const DRAW_RADIUS := maxf(BASE_SIZE * 0.5, MAX_TRAVEL + THUMB_SIZE * 0.5)
const CLEARANCE := 2.0
const RETURN_GAP := 6.0

var robot_bounds: Callable
var _alternate := Vector2.ZERO

var _base_tex: Texture2D
var _thumb_tex: Texture2D
var _active := false
var _touch_index := -1
var _center := Vector2.ZERO
var _thumb_offset := Vector2.ZERO


func _ready() -> void:
	_base_tex = _load_tex("res://assets/ui/joystick_base.png")
	_thumb_tex = _load_tex("res://assets/ui/joystick_thumb.png")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func _notification(what: int) -> void:
	# 尺寸变化后必须重绘，否则控件在 size 为 0 时首次绘制后不会再更新
	if what == NOTIFICATION_RESIZED || what == NOTIFICATION_VISIBILITY_CHANGED:
		_alternate = Vector2.ZERO
		queue_redraw()


func _load_tex(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		push_warning("摇杆贴图缺失: " + path)
		return null
	var res: Resource = load(path)
	if res is Texture2D:
		return res as Texture2D
	return null


## 左下角的默认起点。按住期间不因角色避让而改写起点。
func idle_center() -> Vector2:
	return Vector2(BASE_SIZE * 0.5 + IDLE_MARGIN, size.y - BASE_SIZE * 0.5 - IDLE_MARGIN)


## 判断某个屏幕点是否落在摇杆的起始区域内（左下角一大片，方便拇指盲按）
func accepts_press(local_pos: Vector2) -> bool:
	if _active:
		return false
	var area := Rect2(Vector2(0.0, size.y * 0.45), Vector2(size.x * 0.55, size.y * 0.55))
	return area.has_point(local_pos)


func press(local_pos: Vector2, index: int) -> void:
	if _active:
		return
	_active = true
	_touch_index = index
	_center = local_pos
	_thumb_offset = Vector2.ZERO
	direction_changed.emit(Vector2.ZERO)
	queue_redraw()


func drag(local_pos: Vector2, index: int) -> void:
	if not _active || index != _touch_index:
		return
	var delta := local_pos - _center
	if delta.length() > MAX_TRAVEL:
		delta = delta.normalized() * MAX_TRAVEL
	_thumb_offset = delta

	direction_changed.emit(drive_vector())
	queue_redraw()


## 预取只能读取当前实际推力。镜头过界或摇杆图案避让都不重建触点。
func drive_vector() -> Vector2:
	if not _active or _thumb_offset.length() < DEAD_ZONE:
		return Vector2.ZERO
	return (_thumb_offset / MAX_TRAVEL).limit_length(1.0)


func release(index: int) -> void:
	if not _active or index != _touch_index:
		return
	_active = false
	_touch_index = -1
	_thumb_offset = Vector2.ZERO
	direction_changed.emit(Vector2.ZERO)
	queue_redraw()


func release_all() -> void:
	release(_touch_index)


## 只调整图案。按下、拖动和释放始终根据原手指与 _center 计算。
func display_center() -> Vector2:
	if _alternate != Vector2.ZERO:
		return _alternate
	return _visual_center()


## 靠近安全区边缘按下时只内收图案；原触点和轻推幅度仍按 _center 计算。
func _visual_center() -> Vector2:
	if not _active:
		return idle_center()
	var inset := Vector2.ONE * DRAW_RADIUS
	return _center.clamp(inset, (size - inset).max(inset))


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or not robot_bounds.is_valid():
		return
	var rect: Rect2 = robot_bounds.call()
	var next := Vector2.ZERO
	if rect.has_area():
		var local := get_global_transform_with_canvas().affine_inverse() * rect
		next = _avoid(local.grow(DRAW_RADIUS + CLEARANCE))
	if next != _alternate:
		_alternate = next
		queue_redraw()


func _avoid(blocked: Rect2) -> Vector2:
	var home := idle_center()
	var anchor := _visual_center()
	# 退出避让多留少许间距，沿边界移动时不会反复切换。
	if _alternate == Vector2.ZERO:
		if not blocked.has_point(anchor):
			return Vector2.ZERO
	elif not blocked.grow(RETURN_GAP).has_point(anchor):
		return Vector2.ZERO
	elif not blocked.has_point(_alternate) and _alternate != anchor:
		return _alternate
	# 左侧第二排留在血条下方，避开底部升级按钮。优先保持原来的横向位置。
	if not blocked.has_point(home):
		return home
	var above := home - Vector2(0, 50)
	if not blocked.has_point(above):
		return above
	var side := Vector2(floorf(size.x * 0.45), above.y)
	return side if not blocked.has_point(side) else Vector2.ZERO


func _draw() -> void:
	var center := display_center()

	var base_rect := Rect2(center - Vector2(BASE_SIZE, BASE_SIZE) * 0.5, Vector2(BASE_SIZE, BASE_SIZE))
	if _base_tex != null:
		draw_texture_rect(_base_tex, base_rect, false)

	var thumb_center := center + _thumb_offset
	var thumb_rect := Rect2(thumb_center - Vector2(THUMB_SIZE, THUMB_SIZE) * 0.5, Vector2(THUMB_SIZE, THUMB_SIZE))
	if _thumb_tex != null:
		draw_texture_rect(_thumb_tex, thumb_rect, false)
