extends SceneTree

## 仅驱动真实工坊的控件和信号，不改玩家存档或模拟进度。
const Workshop := preload("res://scenes/game/workshop.gd")
var panel := Workshop.new()
var passed := 0
var failed := 0
var commands := []
var view := {
	"production": {"plans": {}}, "depots": [], "coins": 56, "products": [], "remote": [],
	"fleet": [{"id": "dev_5", "mode": "collect", "used": 2, "capacity": 5, "paused": false,
		"grade": 1, "zone": {"x": 18, "y": 54}, "stationed": false}],
	"current_region": 1, "outposts": [], "freight": {"target": 0, "connected": false, "lines": []}
}


func _init() -> void:
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _frame() -> void:
	panel.refresh(view)
	await process_frame
	await process_frame


func _tap(x: int, y: int) -> void:
	panel.tap(panel._origin() + Vector2(x, y))
	await _frame()


func _capture(name: String) -> void:
	if DisplayServer.get_name() != "headless" and OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://dist/android/v043-" + name + ".png")


func _fits() -> bool:
	var buttons: Array = panel._buttons
	var bounds := Rect2(Vector2.ZERO, panel.size)
	for i in buttons.size():
		var box: Rect2 = buttons[i].rect
		if not bounds.encloses(Rect2(box.position + panel._origin(), box.size)):
			return false
		for j in i:
			if box.intersects(buttons[j].rect):
				return false
	return not buttons.is_empty()


func _run() -> void:
	root.add_child(panel)
	panel.size = root.get_visible_rect().size
	panel.requested.connect(func(cmd): commands.append(cmd))
	var levels := ConfigLoader.load_level_list()
	for i in 5:
		view.outposts.append({"id": i + 1, "name": levels[i].name,
			"stationed": i + 1, "remaining": 36 - i * 9, "blocked": i == 2})
	panel.tab = 7
	await _frame()
	_check("机队触区独立", _fits())
	var station := panel._origin() + Vector2(250, 76)
	panel.tap(station)
	panel.tap(station)
	_check("驻留开关同帧防重", commands == [{"type": "device", "payload": {"id": "dev_5", "action": "station"}}])
	view.fleet[0].stationed = true
	await _frame()
	await _capture("station")
	await _tap(250, 76)
	_check("可切回随行", commands.size() == 2 and commands[1].payload.action == "station")
	for i in range(1, 17):
		var machine: Dictionary = view.fleet[0].duplicate(true)
		machine.id = "dev_%d" % (i + 5)
		view.fleet.append(machine)
	view.fleet[16].grade = 4
	view.fleet[16].used = 9
	view.fleet[16].capacity = 9
	view.fleet[16].mode = "return"
	panel.robot = 15
	await _frame()
	await _tap(184, 46)
	_check("大机队翻页和满级触区", panel.robot == 16 and _fits())
	await _capture("fleet17")
	await _tap(43, 104)
	_check("机队进入基地调度", panel.tab == 10 and panel.selected_base == 2 and _fits())
	await _tap(236, 133)
	_check("缺少接线返回物流页", panel.tab == 8 and commands.size() == 2 and _fits())
	await _tap(43, 104)
	_check("物流进入调度", panel.tab == 10)
	view.freight.connected = true
	await _frame()
	await _tap(236, 133)
	_check("指定收货场", commands.back() == {"type": "freight", "payload": {"target": 2}})
	view.freight.target = 2
	view.freight.lines = [{"source": 1, "target": 2, "planned": 2, "remaining": 28,
		"duration": 60, "units": 5, "stopping": false, "blocked": false}]
	await _frame()
	await _capture("dispatch")
	await _tap(236, 133)
	_check("停止发货使用目标零", commands.size() == 4 and commands.back().payload.target == 0)
	view.freight.target = 0
	view.freight.lines[0].planned = 0
	view.freight.lines[0].stopping = true
	await _tap(147, 16)
	await _tap(43, 104)
	_check("停运再打开仍选中旧车目的地", panel.selected_base == 2 and _fits())
	await _capture("stopping")
	view.freight.target = 2
	view.freight.lines[0].planned = 2
	view.freight.lines[0].stopping = false
	await _tap(144, 46)
	_check("下一页选中首个外区", panel.selected_base == 4 and _fits())
	await _tap(73, 100)
	await _tap(236, 133)
	_check("跨页指定新目标", commands.size() == 5 and commands.back().payload.target == 5)
	view.freight.target = 5
	view.freight.lines[0].planned = 5
	view.freight.lines[0].stopping = true
	await _tap(147, 16)
	await _tap(43, 104)
	_check("在途改线后优先选中计划目标", panel.selected_base == 5 and _fits())
	await _capture("retarget")
	await _tap(21, 46)
	await _tap(236, 133)
	_check("本区查看发货进度并停运", panel.selected_base == 1 and commands.size() == 6 and commands.back().payload.target == 0)
	view.freight.target = 0
	view.freight.lines[0].source = 2
	view.freight.lines[0].target = 1
	view.freight.lines[0].planned = 1
	view.freight.lines[0].stopping = false
	view.freight.lines[0].blocked = true
	view.freight.lines[0].remaining = 0
	await _tap(66, 98)
	await _capture("blocked")
	await _tap(236, 133)
	_check("收货基地不可同时发货", commands.size() == 6)
	view.freight.lines[0].target = 3
	view.freight.lines[0].planned = 3
	await _tap(66, 98)
	await _frame()
	await _tap(236, 133)
	_check("不能发到已发货的区域", commands.size() == 6)
	view.freight.lines = []
	for i in range(5, 20):
		view.outposts.append({"id": i + 1, "name": levels[i].name,
			"stationed": 17, "remaining": 120, "blocked": true})
	view.current_region = 20
	view.freight.target = 19
	await _tap(147, 16)
	await _tap(43, 104)
	_check("20区自动定位尾页", panel.selected_base == 19 and _fits())
	await _capture("tail")
	await _tap(143, 46)
	_check("尾页不越界", panel.selected_base == 19)
	view.current_region = 1
	view.freight.target = 0
	view.outposts.resize(1)
	await _frame()
	await _tap(236, 133)
	_check("单区不能发往本区", commands.size() == 6 and _fits())
	for span in [Vector2(320, 192), Vector2(448, 192)]:
		panel.size = span
		await _frame()
		_check("调度页视口可达 %d" % span.x, _fits())
	view.erase("outposts")
	view.erase("current_region")
	view.erase("freight")
	await _frame()
	await _tap(170, 108)
	_check("旧视图安全退到物流", panel.tab == 8)
	view.fleet = []
	await _tap(110, 16)
	await _tap(43, 104)
	_check("无机队也能查看调度", panel.tab == 10)
	panel.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
