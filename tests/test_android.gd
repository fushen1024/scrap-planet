extends SceneTree

## 桌面注入触控与生命周期事件。真机帧时间和触感另行记录。
var game: GameRoot
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		print("  [PASS] ", label)
		passed += 1
	else:
		print("  [FAIL] ", label)
		failed += 1


func _touch(point: Vector2, finger: int, down := true, canceled := false) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.index = finger
	event.pressed = down
	event.canceled = canceled
	game._input(event)


func _drag(point: Vector2, finger: int) -> void:
	var event := InputEventScreenDrag.new()
	event.index = finger
	event.position = point
	game._input(event)


func _run() -> void:
	var scene: PackedScene = load("res://scenes/game/game.tscn")
	game = scene.instantiate()
	root.add_child(game)
	game.set_process(false)
	var hud := game._hud
	var joy := game._joystick
	var bounds := Rect2(28, 6, 280, 168)
	game._layout_controls(bounds)
	var transform := hud.get_transform()
	_check("安全区缩放后可容纳完整面板", hud.size == Vector2(320, 192)
		and (transform * hud.size).is_equal_approx(bounds.end))
	_touch(Vector2(5, 125), 0)
	_check("刘海区域不接收按下事件", not joy._active)
	var origin := transform * joy.idle_center()
	_touch(origin, 1)
	_drag(origin + Vector2(5.25, 0), 1)
	_check("缩放后半推", game.sim._move_input.is_equal_approx(Vector2(0.5, 0)))
	_touch(origin, 2)
	_drag(origin + Vector2(0, 12), 2)
	_touch(origin, 2, false)
	_check("第二指按下滑动松开都不抢占", game.sim._move_input.is_equal_approx(Vector2(0.5, 0)))
	_touch(origin, 1, false, true)
	_check("系统取消触摸后停步", not joy._active and game.sim._move_input == Vector2.ZERO)
	_touch(origin, 3)
	_drag(origin + Vector2(22, 0), 3)
	_touch(transform * Vector2(300, 60), 4)
	_check("第二指打开地图并释放摇杆", hud.is_region_open() and not joy._active)
	game._save_timer = 0.05
	var tick := int(game._status.tick)
	game._process(0.1)
	_check("地图中仍能完成延迟存档", SaveManager.has_save() and game._status.tick == tick)
	game.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_check("系统返回先关闭地图", not hud.is_region_open())
	game._on_craft_requested()
	_touch(transform * hud.cancel_rect().get_center(), 4)
	_check("缩放后取消放置", not game._placing)
	_touch(origin, 5)
	_drag(origin + Vector2(22, 0), 5)
	game._on_viewport_resized()
	_check("布局变化取消旧触点", not joy._active and game.sim._move_input == Vector2.ZERO)
	game._process(0.1)
	tick = game._status.tick
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_touch(joy.idle_center(), 6)
	game._process(15.0)
	_check("仅恢复焦点不推进", not joy._active and game._status.tick == tick)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(12.0)
	_check("恢复首帧不补算后台时间", game._status.tick == tick)
	game._process(0.04)
	_check("正常恢复后仅前进一步", game._status.tick == tick + 1)
	game.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	game.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._process(4.0)
	_check("恢复通知先于焦点时保持暂停", game._status.tick == tick + 1)
	game.free()
	game = scene.instantiate()
	root.add_child(game)
	_check("重建主场景续玩且没有残留输入", game._status.tick == tick + 1
		and game.sim._move_input == Vector2.ZERO)
	var metrics := game._telemetry
	metrics.sample_frame(0)
	metrics.sample_frame(8000000)
	metrics.reset_frames()
	_check("暂停切断计时窗口", metrics.sample_frame(60000000).is_empty())
	var now := 60000000
	var stats: Dictionary
	for i in 100:
		now += 50000 if i < 95 else 1050000
		stats = metrics.sample_frame(now)
	_check("长尾样本按最近秩计算 P95", stats.get("p95_ms") == 50.0 and stats.get("max_ms") == 1050.0)
	_check("平均 FPS 按总帧数除以时长", stats.get("frames") == 100 and stats.get("fps") == 10.0)
	game.free()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
