class_name Telemetry
extends RefCounted

## 本地埋点：把关键行为按 JSON 行写进 user://telemetry/，不联网。
##
## 事件表按"大世界"设计：region_enter 带 via 字段，
## 现在只有 menu（选关进入），将来做成边界无缝换区会出现 boundary。
## 字段只增不改，历史数据始终可比。

const FLUSH_EVERY := 40

var session_id := ""
var session_path := ""
var _file: FileAccess = null
var _buffer: Array = []
var _start_ms := 0

# 只在 Android 调试包的前台玩法中采样，时间戳使用单调时钟。
var _last_usec := -1
var _window_usec := 0
var _frames := PackedInt64Array()
var _peak_ms := {}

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


## 只记录窗口内每个阶段的峰值，避免逐帧写日志干扰被测时长。
func record_duration(stage: String, elapsed_usec: int) -> void:
	_peak_ms[stage] = maxf(_peak_ms.get(stage, 0.0), elapsed_usec / 1000.0)


func reset_frames() -> void:
	_peak_ms.clear()
	_last_usec = -1
	_window_usec = 0
	_frames.clear()


func sample_frame(now_usec: int) -> Dictionary:
	var interval := now_usec - _last_usec
	var first := _last_usec < 0
	_last_usec = now_usec
	if first or interval <= 0:
		return {}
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
		"p95_ms": _frames[ceili(n * 0.95) - 1] / 1000.0,
		"max_ms": _frames[n - 1] / 1000.0,
		"stage_peak_ms": _peak_ms.duplicate(),
	}
	_peak_ms.clear()
	_window_usec = 0
	_frames.clear()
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

## via: "menu"（选关瞬移）或 "boundary"（走到边界，将来的大世界）
func region_enter(region_id: int, region_name: String, grid: Vector2i, via: String, from_region: int = -1) -> void:
	# 离开上一块时先结算
	if _current_region >= 0 and _current_region != region_id:
		region_exit(_current_region, "switch")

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
