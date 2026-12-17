extends "res://tests/test_merchant_ui.gd"

## 走完首区得到真实原料，经制造按钮制备套件。模拟只控制等待时间及并发售出。
func _picture(key: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var filename := "res://dist/workbench-ui-" + key + "-" + str(DisplayServer.window_get_size().x) + ".png"
	print("CAPTURE ", filename, " ", root.get_texture().get_image().save_png(filename))


func _advance(count: int) -> void:
	sim.advance_to(sim.state.tick + count)
	game._refresh_workshop()
	await _frame()


func _flow() -> void:
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(62, 16)
	await _tap(190, 135)
	await _tap(254, 167)
	var bench = panel.get("bench")
	var ready: bool = bench != null and bench.active and panel.data.get("bench_level") == 1
	_check(ready, "工业链页进入首区 I 级工作台")
	if not ready:
		return
	var before := sim.snapshot()
	await _tap(248, 135)
	_check(bench.pending.is_empty() and panel.data.bench_quotes.is_empty()
		and before == sim.snapshot(), "未获得套件时只显示制作途径")
	_check(panel.has_method("_bench_icon") and panel._bench_icon().resource_path.ends_with("/fabrication_workbench.png"),
		"首区 I 级使用原制造台像素图")
	await _picture("empty")
	await _tap(284, 16)
	var visited_second := await _clean_visit_second()
	_check(visited_second, "正常领取首区材料，沿可见路线首次驾驶到二区，再从地图返回")
	if not visited_second:
		return
	game._hud.refresh(sim.query())
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(62, 16)
	await _tap(190, 135)
	for i in 3:
		for x in [51, 154, 253]:
			await _tap(x, 45)
			await _tap(240, 134)
	var kits: Array = panel.data.bench_quotes.keys()
	kits.sort()
	_check(kits.size() >= 2 and panel.data.used == 3, "三次真实装配获得不同品质的制造台套件")
	if kits.size() < 2:
		print(panel.data.products, " ", panel.data.bench_quotes)
		return
	await _picture("entry")
	await _tap(254, 167)
	var key: String = kits.back()
	var grade := int(key.get_slice("/", 1))
	before = sim.snapshot()
	_check(bench.selected == int(str(kits[0]).get_slice("/", 1)), "默认选择可用的最低档，不以高档替代")
	await _tap(38 + 59 * grade, 104)
	await _picture("selection")
	game._press(panel._origin() + Vector2(248, 135), 1)
	game._press(panel._origin() + Vector2(140, 135), 2)
	await _frame()
	_check(bench.pending == panel.data.bench_quotes[key] and bench.pending.get("kit") == key
		and sim.snapshot() == before, "核对锁定指定档，同帧二指不能提前确认")
	await _tap(248, 135)
	_check(bench.pending.is_empty() and sim.snapshot() == before, "取消升级未消耗套件")
	await _tap(248, 135)
	await _tap(42, 167)
	_check(not bench.active and bench.pending.is_empty() and panel._stage == 2
		and sim.snapshot() == before, "返回原工业配方，保留当前工序但丢弃确认")
	await _tap(254, 167)
	await _tap(248, 135)
	await _tap(109, 16)
	_check(not bench.active and bench.pending.is_empty() and panel.tab == 2, "换页清理核对，原交易页仍可达")
	await _tap(151, 16)
	await _tap(254, 167)
	await _tap(248, 135)
	await _tap(284, 16)
	_check(not bench.active and bench.pending.is_empty() and not panel.visible, "改装页也可进入；关闭工坊作废确认")
	game._press(game._hud.workshop_rect().get_center(), 1)
	await _frame()
	await _tap(190, 16)
	await _tap(62, 16)
	await _tap(254, 167)
	await _tap(248, 135)
	var moved := _change_under_open_panel(2)
	before = sim.snapshot()
	game._refresh_workshop()
	game._press(panel._origin() + Vector2(140, 135), 2)
	_check(moved and sim.state.level_id == 2 and not bench.active and bench.pending.is_empty()
		and sim.snapshot() == before, "换区清除待确认交易及旧热区")
	await _frame()
	await _tap(254, 167)
	await _tap(248, 135)
	_check(bench.active and panel.data.current_region == 2 and panel.data.bench_quotes.is_empty()
		and bench.pending.is_empty() and sim.snapshot() == before, "外区可看共享产线但不允许远程升级")
	await _picture("remote")
	_change_under_open_panel(1)
	game._refresh_workshop()
	await _frame()
	await _tap(254, 167)
	await _tap(38 + 59 * grade, 104)
	await _tap(248, 135)
	var held: Dictionary = bench.pending.duplicate(true)
	var restored := sim.restore(sim.snapshot())
	before = sim.snapshot()
	game._refresh_workshop()
	game._press(panel._origin() + Vector2(140, 135), 3)
	_check(restored.ok and not held.is_empty() and panel.data.bench_quotes[key] != held
		and bench.pending.is_empty() and panel.notice.contains("变化") and sim.snapshot() == before,
		"同种子同库存读档，作废此前确认和旧触点")
	await _frame()
	await _tap(248, 135)
	var sold := sim.submit({"type": "trade", "payload": {"action": "sell", "id": key}})
	before = sim.snapshot()
	await _tap(140, 135)
	_check(sold.ok and bench.pending.is_empty() and panel.notice.contains("变化")
		and bench.selected == grade and sim.snapshot() == before, "库存改变时旧确认拒绝，不暗换品质")
	await _tap(42, 167)
	await _tap(190, 16)
	await _tap(62, 16)
	await _tap(190, 135)
	await _tap(240, 134)
	await _tap(190, 16)
	await _tap(218, 46)
	await _tap(225, 131)
	await _advance(20)
	_check(panel.tab == 6 and panel.data.bench_ticks == 90 and panel.data.next_bench_ticks == 90
		and panel.data.production.job.get("remaining") == 70, "从真实图纸启动自动生产，满速每批 90 步")
	if panel.data.production.job.is_empty():
		return
	await _tap(254, 167)
	var chosen: String = kits[0]
	await _tap(248, 135)
	_check(bench.pending.get("kit") == chosen and bench.pending == panel.data.bench_quotes[chosen], "产线入口重新核对当前实际套件")
	await _picture("review")
	var expected: Dictionary = sim.state.industry.products.duplicate()
	expected[chosen] -= 1
	if expected[chosen] == 0:
		expected.erase(chosen)
	var raw := sim.state.materials.duplicate()
	var coins: int = panel.data.coins
	game._press(panel._origin() + Vector2(140, 135), 1)
	game._press(panel._origin() + Vector2(140, 135), 2)
	await _frame()
	_check(bench.pending.is_empty() and panel.data.bench_level == 2 and sim.state.industry.products == expected
		and panel.data.coins == coins and sim.state.materials == raw, "二指确认只扣所选品质一件，不另扣原料和币")
	_check(panel.data.bench_ticks == 90 and panel.data.next_bench_ticks == 75
		and panel.data.production.job.remaining == 70 and panel.notice.contains("II"), "升级后在制时长及进度不变，新批改为 75 步")
	_check(panel.has_method("_bench_icon") and panel._bench_icon().resource_path.ends_with("/levels/fabrication_workbench_2.png")
		and bench.line_status(panel.data).contains("90 步") and bench.line_status(panel.data).contains("75 步"),
		"工作台与产线沿用地图 II 级像素图，区分在制和下批步数")
	await _picture("installed")
	before = sim.snapshot()
	await _tap(248, 135)
	await _tap(140, 135)
	_check(panel.data.bench_quotes.is_empty() and before == sim.snapshot(), "II 级封顶，余下套件不重复扣除")
	var clone := Simulation.new()
	# 实驾计时器经 JSON 往返有一位浮点尾差；只投影这一项，其余类型和完整状态仍精确比较。
	var persisted := before.duplicate(true)
	persisted.buff_timer = JSON.parse_string(JSON.stringify(before.buff_timer, "", true, true))
	_check(SaveManager.load_into(clone) and clone.snapshot() == persisted, "正式升级落盘，重开保留等级和旧批进度")
	await _tap(42, 167)
	await _picture("line-current")
	await _advance(71)
	_check(panel.data.bench_ticks == 75 and panel.data.production.job.get("remaining") == 74,
		"旧批完成后下一批按新时长开始")
	_check(bench.line_status(panel.data).contains("2.5 秒") and not bench.line_status(panel.data).contains("90 步"),
		"新批提示满速 2.5 秒，不再误标原时长")
	await _picture("line-next")
	moved = _change_under_open_panel(2)
	game._refresh_workshop()
	await _frame()
	_check(moved and panel.data.current_region == 2 and panel.data.bench_level == 2
		and panel.data.bench_ticks == 75, "其他区域沿用首区实际安装等级")
