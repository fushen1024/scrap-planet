class_name Telemetry
extends RefCounted

## 本地埋点：把关键行为按 JSON 行写进 user://telemetry/，不联网。
##
## region_enter 用 via 区分快移和驶入。经线不等于经济区边界，按规范世界格另计。
## 字段只增不改，历史数据始终可比。

const FLUSH_EVERY := 40

var session_id := ""
var session_path := ""
var _file: FileAccess = null
var _buffer: Array = []
var _start_ms := 0

# Android 调试包或显式 --sample-frames 调试进程的前台玩法，时间戳使用单调时钟。
var _last_usec := -1
var _window_usec := 0
var _frames := PackedInt64Array()
var _peak_ms := {}
var _frame_peak_ms := {}
var _longest_usec := 0
var _longest_frame_peak_ms := {}
var _road_crossings := 0
var _player_collects := 0
var _sample_size := Vector2i.ZERO
var _first_interval_usec := 0
var _crossed_seam := false
var _seam_frames := 0
var _seam_max_usec := 0

## 帧行是相邻主循环入口间的聚合，不是合成器呈现时间。只在调试采样时生产。
## 每行 [区间结束微秒、间隔微秒、实际过界次数、是否穿经线、各段毫秒、计数、资源样本]。
## 批次跨越 performance_window 时靠单调时钟对齐，不能把两个中断区间接成一帧。
const TRACE_ROWS := 128
const COUNTER_COLUMNS := [
	"queue", "pages", "page_hits", "page_misses", "holes", "warmed", "arrival_hits",
	"arrival_misses", "visible_previews", "standby", "reused", "rebound", "created", "preview_missing",
]
var _trace: Array = []
var _frame_legs := 0
var _queue_peak := 0
var _next_memory := 0
var _over_50 := 0
var _over_100 := 0

## 面板用的累计值
var counters := {
	"regions_entered": 0,
	"regions_cleared": 0,
	"collects": 0,
	"unloads": 0,
	"crafts": 0,
	"upgrades": 0,
	"buffs": 0,
	"debuffs": 0,
	"overloads": 0,
	"materials": 0,
}
## region_id -> 累计停留秒数
var region_time: Dictionary = {}
## region_id -> { name, enters, clears, collects, started_ms }
var region_stats: Dictionary = {}
var _current_region := -1
var _current_region_start := 0


func start(extra: Dictionary = {}) -> void:
	_start_ms = Time.get_ticks_msec()
	reset_frames()
	_first_interval_usec = 0
	_sample_size = Vector2i.ZERO
	if OS.is_debug_build() and ConfigLoader.is_global(extra.get("generator_version")):
		for size: Vector2i in [ConfigLoader.DEFAULT_WORLD_SIZE, ConfigLoader.COMPACT_WORLD_SIZE]:
			if extra.get("world_size") == [size.x, size.y]:
				_sample_size = size
				break
	session_id = "%s-%d" % [Time.get_datetime_string_from_system().replace(":", "").replace("-", ""), randi() % 1000]
	var log_dir := SaveManager.path("telemetry")
	DirAccess.make_dir_recursive_absolute(log_dir)
	session_path = "%s/%s.jsonl" % [log_dir, session_id]
	_file = FileAccess.open(session_path, FileAccess.WRITE)
	var base := {
		"event": "session_start",
		"session": session_id,
		"t": 0.0,
	}
	for k in extra.keys():
		base[k] = extra[k]
	_write(base)


## 工坊重置后模拟仍可能推进。首个采样锚点之前的调用不属于任何区间。
func record_duration(stage: String, elapsed_usec: int) -> void:
	if _last_usec < 0:
		return
	var ms := elapsed_usec / 1000.0
	_peak_ms[stage] = maxf(_peak_ms.get(stage, 0.0), ms)
	_frame_peak_ms[stage] = maxf(_frame_peak_ms.get(stage, 0.0), ms)


## 只由前台驾驶的模拟批次调用。坐标仅用于判定，既不缓存也不落盘。
## 同帧合批只能量到两端之间的净跨越，不能据此推断同帧内反复穿越的总次数。
func record_crossing(before_cell: Vector2i, after_cell: Vector2i) -> void:
	if _last_usec < 0 or _sample_size == Vector2i.ZERO:
		return
	var bounds := Rect2i(Vector2i.ZERO, _sample_size)
	if bounds.has_point(before_cell) and bounds.has_point(after_cell) \
			and absi(before_cell.x - after_cell.x) * 2 > _sample_size.x:
		_crossed_seam = true


## 锚点差加本地换坐标偏移，普通换地名为 0，横向翻回才接近正负一周。
## 与批次首尾复核共用标记，同帧跨过再折返仍只计一个有实际跨缝的帧。
func record_seam_shift(dx: float) -> void:
	if _last_usec < 0 or _sample_size == Vector2i.ZERO or not is_finite(dx):
		return
	if absf(absf(dx) - _sample_size.x) < 0.01:
		_crossed_seam = true


func record_legs(legs: int) -> void:
	if _last_usec >= 0:
		_frame_legs += legs


## 在 sample_frame 更新锚点之前封口。初始化和暂停后第一帧的旧计数不并入下一帧。
func record_stream(now_usec: int, counts: Array, tree_nodes: int) -> void:
	if _last_usec < 0 or now_usec <= _last_usec or not OS.is_debug_build():
		return
	var elapsed_usec := now_usec - _last_usec
	var resources := {}
	if now_usec >= _next_memory:
		_next_memory = now_usec + 1000000
		resources["scene_nodes"] = tree_nodes
		var current := OS.get_static_memory_usage()
		if current > 0:
			resources["godot_static_bytes"] = current
	_queue_peak = maxi(_queue_peak, counts[0])
	_over_50 += int(elapsed_usec > 50000)
	_over_100 += int(elapsed_usec > 100000)
	_trace.append([now_usec, elapsed_usec, _frame_legs, _crossed_seam, _frame_peak_ms.duplicate(), counts, resources])
	_frame_legs = 0
	if _trace.size() >= TRACE_ROWS:
		_buffer_trace()


func _buffer_trace() -> void:
	if _trace.is_empty():
		return
	# 只入本地批量日志缓冲，不为单帧打开文件或强制刷盘。
	log_event("stream_trace", {"counter_columns": COUNTER_COLUMNS, "queue_peak": _queue_peak,
		"over_50ms": _over_50, "over_100ms": _over_100, "rows": _trace})
	_trace.clear()
	_queue_peak = 0
	_over_50 = 0
	_over_100 = 0


func reset_frames() -> void:
	_buffer_trace()
	_frame_legs = 0
	_next_memory = 0
	_last_usec = -1
	_clear_window()


func _clear_window() -> void:
	_window_usec = 0
	_frames.clear()
	_peak_ms.clear()
	_frame_peak_ms.clear()
	_longest_usec = 0
	_longest_frame_peak_ms.clear()
	_road_crossings = 0
	_player_collects = 0
	_crossed_seam = false
	_seam_frames = 0
	_seam_max_usec = 0


func sample_frame(now_usec: int) -> Dictionary:
	var interval := now_usec - _last_usec
	var first := _last_usec < 0
	_last_usec = now_usec
	var crossed := _crossed_seam
	_crossed_seam = false
	if first or interval <= 0:
		return {}
	# 首个完整前台帧间隔，不是冷启动到屏幕出图时间。跨线采样与帧时间使用同一对锚点。
	if _first_interval_usec == 0:
		_first_interval_usec = interval
	if crossed:
		_seam_frames += 1
		_seam_max_usec = maxi(_seam_max_usec, interval)
	# 仅取相邻采样间实际记录的各段峰值，等长取首帧，不推断卡顿原因。
	if interval > _longest_usec:
		_longest_usec = interval
		_longest_frame_peak_ms = _frame_peak_ms.duplicate()
	_frame_peak_ms.clear()
	_frames.append(interval)
	_window_usec += interval
	if _window_usec < 10000000:
		return {}
	_frames.sort()
	var n := _frames.size()
	var stats := {
		"frames": n,
		"elapsed_ms": _window_usec / 1000.0,
		"fps": snappedf(n * 1000000.0 / _window_usec, 0.01),
		"p50_ms": _frames[ceili(n * 0.50) - 1] / 1000.0,
		"p95_ms": _frames[ceili(n * 0.95) - 1] / 1000.0,
		"max_ms": _frames[n - 1] / 1000.0,
		"stage_peak_ms": _peak_ms.duplicate(),
		"longest_frame_stage_peak_ms": _longest_frame_peak_ms.duplicate(),
		"road_crossings": _road_crossings,
		"player_collects": _player_collects,
	}
	if _sample_size != Vector2i.ZERO:
		stats["world_size"] = [_sample_size.x, _sample_size.y]
		stats["session_first_interval_ms"] = _first_interval_usec / 1000.0
		stats["seam_crossing_frames"] = _seam_frames
		if _seam_frames > 0:
			stats["seam_max_interval_ms"] = _seam_max_usec / 1000.0
	# Godot 静态分配器的当前值与进程历史峰值，不是本窗峰值或系统 PSS。
	var current := OS.get_static_memory_usage()
	var peak := OS.get_static_memory_peak_usage()
	if current > 0 and peak >= current:
		stats["godot_static_bytes"] = current
		stats["godot_static_peak_bytes"] = peak
	_buffer_trace()
	_clear_window()
	log_event("performance_window", stats)
	flush()
	print("SCRAP_PERF ", JSON.stringify(stats))
	return stats


func elapsed() -> float:
	return float(Time.get_ticks_msec() - _start_ms) / 1000.0


func log_event(event_name: String, data: Dictionary = {}) -> void:
	var row := {"event": event_name, "session": session_id, "t": snappedf(elapsed(), 0.01)}
	for k in data.keys():
		row[k] = data[k]
	_write(row)


# ---------------------------------------------------------------- 区域

## via: "menu"（快移）或 "road"（实际驶入另一归属地）。
func region_enter(region_id: int, region_name: String, grid: Vector2i, via: String, from_region: int = -1) -> void:
	# 离开上一块时先结算
	if _current_region >= 0 and _current_region != region_id:
		region_exit(_current_region, "switch")

	if _last_usec >= 0 and via == "road":
		_road_crossings += 1
	_current_region = region_id
	_current_region_start = Time.get_ticks_msec()
	if not region_stats.has(region_id):
		region_stats[region_id] = {
			"name": region_name, "enters": 0, "clears": 0, "collects": 0,
		}
	var st: Dictionary = region_stats[region_id]
	st["enters"] = int(st["enters"]) + 1
	counters["regions_entered"] = int(counters["regions_entered"]) + 1

	log_event("region_enter", {
		"region": region_id,
		"name": region_name,
		"grid": [grid.x, grid.y],
		"via": via,
		"from": from_region,
	})


func region_exit(region_id: int, reason: String) -> void:
	if _current_region != region_id:
		return
	var dwell := float(Time.get_ticks_msec() - _current_region_start) / 1000.0
	region_time[region_id] = float(region_time.get(region_id, 0.0)) + dwell
	log_event("region_exit", {
		"region": region_id,
		"dwell": snappedf(dwell, 0.1),
		"reason": reason,
	})
	_current_region = -1


func region_clear(region_id: int, duration: float, collects: int, remaining: int) -> void:
	counters["regions_cleared"] = int(counters["regions_cleared"]) + 1
	if region_stats.has(region_id):
		(region_stats[region_id] as Dictionary)["clears"] = int((region_stats[region_id] as Dictionary)["clears"]) + 1
	log_event("region_clear", {
		"region": region_id,
		"duration": snappedf(duration, 0.1),
		"collects": collects,
		"remaining": remaining,
	})


func region_abandon(region_id: int, duration: float, remaining: int) -> void:
	log_event("region_abandon", {
		"region": region_id,
		"duration": snappedf(duration, 0.1),
		"remaining": remaining,
	})


# ---------------------------------------------------------------- 玩法

func count(key: String, amount: int = 1) -> void:
	counters[key] = int(counters.get(key, 0)) + amount


func region_collect(region_id: int, item_id: String, cargo_used: int) -> void:
	if _last_usec >= 0:
		_player_collects += 1
	count("collects")
	if region_stats.has(region_id):
		var st: Dictionary = region_stats[region_id]
		st["collects"] = int(st["collects"]) + 1
	log_event("item_collect", {
		"region": region_id, "item": item_id, "cargo": cargo_used,
	})


func region_unload(region_id: int, items: int, gained: Dictionary) -> void:
	count("unloads")
	var total := 0
	for k in gained.keys():
		total += int(gained[k])
	count("materials", total)
	log_event("unload", {"region": region_id, "items": items, "gained": gained})


func craft(device_id: String, cost: Dictionary) -> void:
	count("crafts")
	log_event("craft", {"device": device_id, "cost": cost})


func upgrade(kind: String, level: int) -> void:
	count("upgrades")
	log_event("upgrade", {"kind": kind, "level": level})


func buff(kind: String, is_debuff: bool) -> void:
	count("debuffs" if is_debuff else "buffs")
	log_event("buff_gain", {"kind": kind, "debuff": is_debuff})


func overload(hp: int) -> void:
	count("overloads")
	log_event("overload", {"hp": hp})


# ---------------------------------------------------------------- 汇总

func summary() -> Dictionary:
	return {
		"session": session_id,
		"elapsed": snappedf(elapsed(), 0.1),
		"counters": counters.duplicate(),
		"regions": region_stats.duplicate(true),
		"region_time": region_time.duplicate(),
	}


func finish() -> void:
	_buffer_trace()
	if _current_region >= 0:
		region_exit(_current_region, "quit")
	log_event("session_end", {"summary": summary()})
	flush()
	if _file != null:
		_file.close()
		_file = null


# ---------------------------------------------------------------- 落盘

func _write(row: Dictionary) -> void:
	_buffer.append(JSON.stringify(row))
	if _buffer.size() >= FLUSH_EVERY:
		flush()


func flush() -> void:
	if _file == null or _buffer.is_empty():
		return
	for line in _buffer:
		_file.store_line(str(line))
	_file.flush()
	_buffer.clear()
