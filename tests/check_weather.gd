extends SceneTree

## 天气与地名的一致性审查
## 除了"地形和天气要配套"，再检查两件事：
##   1. 带水的地名（河/湾/滩/湿/芦）不该配沙尘
##   2. 干旱地名（沙丘/河床/盐碱）不该配雨雪
## 另外检查同一天气是否在地图上连成片，避免相邻两格突变。

const WEATHER_BY_BIOME := {
	"river": ["clear", "overcast", "rain"],
	"coast": ["rain", "overcast", "clear"],
	"tidal": ["rain", "overcast"],
	"wetland": ["rain", "overcast", "snow"],
	"reedmarsh": ["rain", "overcast", "snow"],
	"forest": ["snow", "overcast", "rain"],
	"hills": ["snow", "overcast", "clear"],
	"desert": ["sandstorm", "clear"],
	"drybed": ["sandstorm", "clear"],
	"saltflat": ["sandstorm", "clear"],
	"industrial": ["overcast", "rain"],
	"factory": ["overcast", "rain"],
	"dock": ["overcast", "rain"],
	"snowforest": ["snow", "overcast"],
	"snowridge": ["snow", "overcast"],
	"urban": ["rain", "overcast", "clear"],
	"greenhouse": ["clear", "overcast"],
}
const WET_NAME_CHARS := "河湾滩湿芦港"
const WET_OK := ["rain", "overcast", "snow", "clear"]
const DRY_NAME_CHARS := "沙碱床"
const DRY_OK := ["sandstorm", "clear"]


func _init() -> void:
	var list := ConfigLoader.load_level_list()
	var problems: Array = []
	print("==== 天气一致性审查（共 %d 块）====" % list.size())

	for i in range(list.size()):
		var entry: Dictionary = list[i]
		var name := str(entry.get("name", ""))
		var biome := str(entry.get("biome", ""))
		var weather := str(entry.get("weather", ""))

		# 1) 地形白名单
		var allowed: Array = WEATHER_BY_BIOME.get(biome, [])
		if not allowed.is_empty() && not allowed.has(weather):
			problems.append("%s：天气 %s 不属于地形 %s 的允许范围 %s" % [name, weather, biome, str(allowed)])

		# 2) 水边地名不配沙尘
		if _contains_any(name, WET_NAME_CHARS) && not name.contains("干涸") && not WET_OK.has(weather):
			problems.append("%s：地名带水，不该是 %s" % [name, weather])

		# 3) 干旱地名不配雨雪
		if _contains_any(name, DRY_NAME_CHARS) && not DRY_OK.has(weather):
			problems.append("%s：地名偏干旱，不该是 %s" % [name, weather])

		print("  %2d %-8s (%d,%d) %-10s %-9s %s" % [
			i + 1, name, int(entry.get("grid_x", 0)), int(entry.get("grid_y", 0)),
			biome, weather, _verdict(name, biome, weather)])

	# 4) 同一天气是否成片
	print("")
	var by_grid: Dictionary = {}
	for entry in list:
		by_grid[Vector2i(int(entry.get("grid_x", 0)), int(entry.get("grid_y", 0)))] = str(entry.get("weather", ""))
	for entry in list:
		var here := Vector2i(int(entry.get("grid_x", 0)), int(entry.get("grid_y", 0)))
		var w := str(entry.get("weather", ""))
		for step in [Vector2i(1, 0), Vector2i(0, 1)]:
			var nb: Vector2i = here + step
			if not by_grid.has(nb):
				continue
			var nw := str(by_grid[nb])
			if _is_harsh_shift(w, nw):
				problems.append("%s(%s) 与相邻格(%s) 天气跨度大" % [str(entry.get("name", "")), w, nw])

	print("")
	if problems.is_empty():
		print("天气与地形、地名全部对得上")
	else:
		for p in problems:
			print("  [问题] ", p)
	quit(0 if problems.is_empty() else 1)


func _contains_any(text: String, chars: String) -> bool:
	for i in range(chars.length()):
		if text.contains(chars[i]):
			return true
	return false


func _verdict(name: String, biome: String, weather: String) -> String:
	var allowed: Array = WEATHER_BY_BIOME.get(biome, [])
	if not allowed.is_empty() && not allowed.has(weather):
		return "×"
	if _contains_any(name, WET_NAME_CHARS) && not name.contains("干涸") && not WET_OK.has(weather):
		return "×"
	if _contains_any(name, DRY_NAME_CHARS) && not DRY_OK.has(weather):
		return "×"
	return "ok"


## 沙尘与雨雪相邻会显得突兀，其余组合可以接受
func _is_harsh_shift(a: String, b: String) -> bool:
	var harsh := {"sandstorm": ["rain", "snow"], "rain": ["sandstorm"], "snow": ["sandstorm"]}
	return (harsh.get(a, []) as Array).has(b)
