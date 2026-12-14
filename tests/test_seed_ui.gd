extends SceneTree

## 直接轻触选档页。只在测试目录建立合成档；图形模式加 -- --capture 可留图。
const Slots := preload("res://scenes/game/save_slots.gd")
var menu
var picked
var selections := 0
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _tap(rect: Rect2) -> void:
	menu.tap(rect.get_center())


func _type_digits(value: String) -> void:
	for ch in value:
		_tap(menu.digit_rect(int(ch)))


func _shot(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var out := "res://dist/seed-ui-%dx%d-%s.png" % [frame.get_width(), frame.get_height(), key]
	DirAccess.make_dir_recursive_absolute("res://dist")
	if frame.save_png(out) != OK:
		push_error("无法保存截图：" + out)


func _fits() -> bool:
	var bounds := Rect2(Vector2.ZERO, menu.size)
	for id in [1, 2, 3]:
		var card: Rect2 = menu.slot_rect(id)
		var seed_area: Rect2 = menu.seed_rect(id)
		if not card.encloses(seed_area) or seed_area.has_point(card.get_center()):
			return false
	var keys := [menu.erase_rect(), menu.random_rect(), menu.seed_confirm_rect(), menu.seed_cancel_rect()]
	for number in 10:
		keys.append(menu.digit_rect(number))
	for i in keys.size():
		var key: Rect2 = keys[i]
		if key.size.x < 32 or key.size.y < 30 or not bounds.encloses(key):
			return false
		for j in i:
			if key.intersects(keys[j]):
				return false
	return true


func _exercise() -> void:
	var original_size: Vector2 = menu.size
	for shape in [Vector2(320, 180), Vector2(320, 192), Vector2(424, 192), Vector2(532, 240)]:
		menu.size = shape
		_check("选种触区不重叠且完整可达 " + str(shape), _fits())
	menu.size = original_size
	await _shot("blank")
	_tap(menu.seed_confirm_rect())
	_check("空种子不写盘、不开始", menu.visible and selections == 0 and not SaveManager.has_save())
	_type_digits("2147483648")
	_tap(menu.seed_confirm_rect())
	_check("超过最大种子不可提交", menu.visible and selections == 0 and not SaveManager.has_save())
	await _shot("invalid")
	_tap(menu.erase_rect())
	_type_digits("7")
	await _shot("max")
	_tap(menu.seed_confirm_rect())
	_check("修正为最大种子后创建一次", not menu.visible and selections == 1
		and picked.state.world_seed == 2147483647 and SaveManager.slots()[0].world_seed == 2147483647)
	var original := FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE))
	menu.open(true)
	await _shot("slots")
	_tap(menu.seed_rect(2))
	_tap(menu.random_rect())
	_tap(menu.seed_cancel_rect())
	_check("随机后取消不切档、不落盘", menu.visible and selections == 1
		and SaveManager.active_slot == 1 and SaveManager.slots()[1].status == "empty")
	_tap(menu.seed_rect(2))
	_tap(menu.seed_confirm_rect())
	_check("关闭后重开不残留随机值", selections == 1 and SaveManager.slots()[1].status == "empty")
	_type_digits("12345678901")
	_tap(menu.seed_confirm_rect())
	_check("不能将十一位输入截短为合法种子", selections == 1 and SaveManager.slots()[1].status == "empty")
	_check("系统返回只关闭选种，不离开存档页", menu.back() and menu.visible and selections == 1)
	_tap(menu.seed_rect(2))
	_type_digits("0")
	_tap(menu.seed_confirm_rect())
	_check("零是有效种子，不回退默认值", not menu.visible and selections == 2
		and SaveManager.active_slot == 2 and picked.state.world_seed == 0)
	menu.open(true)
	_tap(menu.slot_rect(3))
	_check("空位正文一键进入原版地图", not menu.visible and selections == 3
		and SaveManager.active_slot == 3 and picked.state.world_seed == 2024)
	menu.open(true)
	_tap(menu.slot_rect(1))
	_check("继续原档保留自选种子且不重写文件", selections == 4 and picked.state.world_seed == 2147483647
		and FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)) == original)
	menu.open(true)
	_tap(menu.manage_rect(1))
	await _shot("manage")
	_tap(menu.replace_rect())
	await _shot("replace")
	_check("已有档位仍须二次确认", menu.visible and selections == 4
		and FileAccess.get_file_as_string(SaveManager.path(SaveManager.SAVE)) == original)
	_tap(menu.confirm_rect())
	_check("重新开始保留旧档的自选种子", selections == 5 and picked.state.world_seed == 2024
		and SaveManager.slots()[0].previous.world_seed == 2147483647)
	menu.open(true)
	_tap(menu.manage_rect(1))
	_tap(menu.restore_rect())
	await _shot("restore")
	_tap(menu.confirm_rect())
	_check("恢复采用旧档种子，其他档位不变", selections == 6 and picked.state.world_seed == 2147483647
		and SaveManager.slots()[1].world_seed == 0 and SaveManager.slots()[2].world_seed == 2024)

	SaveManager.use_test_directory()
	menu.open()
	_tap(menu.seed_rect(1))
	_tap(menu.random_rect())
	_tap(menu.seed_confirm_rect())
	var actual: int = picked.state.world_seed
	_check("随机种子经确认才创建有效世界", selections == 7 and actual >= 0 and actual <= 2147483647
		and SaveManager.slots()[0].world_seed == actual)
	menu.open(true)
	_tap(menu.seed_rect(2))
	_type_digits("93")
	var occupied := SaveManager.start_slot(2, "new")
	_tap(menu.seed_confirm_rect())
	_check("选种期间已被占用的档位不会改种", occupied.ok and selections == 7 and menu.visible
		and SaveManager.slots()[1].world_seed == 2024)


func _run() -> void:
	menu = Slots.new()
	menu.selected.connect(func(simulation: Simulation):
		selections += 1
		picked = simulation
	)
	root.add_child(menu)
	menu.size = root.get_visible_rect().size
	menu.open()
	await _shot("new")
	var first: Rect2 = menu.slot_rect(1)
	menu.tap(Vector2(first.end.x - 28, first.get_center().y))
	_check("空档右侧仅打开选种页，不创建默认档", menu.visible and selections == 0 and not SaveManager.has_save())
	if failed == 0:
		await _exercise()
	menu.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
