extends SceneTree

## 只在测试中注入时刻与阶段耗时；这是调试日志契约，不是设备跑分。
var passed := 0
var failed := 0


func _init() -> void:
	SaveManager.use_test_directory()
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	print("  [PASS] " if ok else "  [FAIL] ", label)
	if ok:
		passed += 1
	else:
		failed += 1


func _window() -> void:
	var tel := Telemetry.new()
	tel.start()
	var now := 0
	tel.sample_frame(now)
	var first := {}
	var early := false
	var peak_before := OS.get_static_memory_peak_usage()
	for i in 100:
		var duration := 10000 if i < 50 else 20000
		if i == 0:
			tel.record_duration("preview", 8700)
			tel.record_duration("simulation", 1200)
			tel.region_enter(1, "一区", Vector2i.ZERO, "menu")
			tel.region_collect(1, "test_item", 1)
			tel.log_event("skimmer_collected")
		if i >= 95:
			duration = 1700000
		if i == 96:
			duration = 1800000
			tel.record_duration("arrival_view", 8500)
			tel.record_duration("arrival_view", 3000)
			tel.record_duration("simulation", 700)
			tel.region_enter(2, "二区", Vector2i.RIGHT, "road", 1)
		if i == 99:
			tel.record_duration("save", 28000)
		now += duration
		first = tel.sample_frame(now)
		early = early or (i < 99 and not first.is_empty())
	_check("只在满十秒后输出一个完整窗", not early and first.get("frames") == 100
			and first.get("elapsed_ms") == 10000.0 and first.get("fps") == 10.0)
	_check("最近秩中位数不在第 50、51 项间插值", first.get("p50_ms") == 10.0)
	_check("原 P95 和最长帧仍按实际区间计算", first.get("p95_ms") == 20.0 and first.get("max_ms") == 1800.0)
	_check("全窗峰值保留每阶段最大值", first.get("stage_peak_ms") == {
		"arrival_view": 8.5, "simulation": 1.2, "preview": 8.7, "save": 28.0})
	_check("最长单帧单独取峰，不能混入前后帧", first.get("longest_frame_stage_peak_ms") == {
		"arrival_view": 8.5, "simulation": 0.7})
	_check("只计公路过界和玩家拾取", first.get("road_crossings") == 1 and first.get("player_collects") == 1)
	var current := int(first.get("godot_static_bytes", 0))
	var peak := int(first.get("godot_static_peak_bytes", 0))
	if OS.get_static_memory_usage() > 0 and peak_before > 0:
		_check("静态内存来自引擎，进程峰值落在前后读数之间", current > 0 and peak >= current
				and peak >= peak_before and peak <= OS.get_static_memory_peak_usage())
	else:
		_check("无有效内存计量时不报零值", not first.has("godot_static_bytes")
				and not first.has("godot_static_peak_bytes"))
	tel.record_duration("preview_view", 2500)
	_check("上窗终点作为下窗锚点", tel.sample_frame(now + 5000000).is_empty())
	tel.record_duration("save", 4000)
	var second := tel.sample_frame(now + 10000000)
	_check("等长取首帧，跨窗无污染", second.get("longest_frame_stage_peak_ms") == {"preview_view": 2.5}
			and second.get("stage_peak_ms") == {"preview_view": 2.5, "save": 4.0}
			and second.get("player_collects") == 0 and second.get("road_crossings") == 0)
	_check("窗计数不改会话统计", tel.counters.collects == 1 and tel.counters.regions_entered == 2)
	tel.finish()
	var rows := []
	for line in FileAccess.get_file_as_string(tel.session_path).split("\n", false):
		var row: Dictionary = JSON.parse_string(line)
		if row.event == "performance_window":
			for key in ["event", "session", "t"]:
				row.erase(key)
			rows.append(row)
	_check("隔离 JSONL 的两个窗口与返回值逐字段相同", tel.session_path.begins_with(SaveManager.directory + "/")
			and rows == JSON.parse_string(JSON.stringify([first, second])))


func _menu() -> void:
	var game: GameRoot = load("res://scenes/game/game.tscn").instantiate()
	root.add_child(game)
	game.set_process(false)
	game._sample_frames = true
	var tel := game._telemetry
	tel.sample_frame(0)
	tel.record_duration("preview", 4000)
	tel.sample_frame(8000000)
	tel.region_enter(2, "二区", Vector2i.RIGHT, "road", 1)
	tel.region_collect(2, "test_item", 1)
	game._open_workshop()
	var tick: int = game._status.tick
	game._process(0.04)
	_check("工坊重置采样但模拟仍推进", game._workshop.visible and game._status.tick > tick)
	game._exit_overlay()
	_check("返回后先重新建立锚点", not game._workshop.visible and tel.sample_frame(60000000).is_empty())
	var window := tel.sample_frame(70000000)
	_check("未满窗与工坊锚点前的阶段峰值都不漏入", window.get("stage_peak_ms") == {})
	_check("重置后无旧帧、拾取或过界残留", window.get("frames") == 1 and window.get("max_ms") == 10000.0
			and window.get("longest_frame_stage_peak_ms") == {} and window.get("player_collects") == 0
			and window.get("road_crossings") == 0)
	game.free()


func _run() -> void:
	_window()
	_menu()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
