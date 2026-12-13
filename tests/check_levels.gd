extends SceneTree

## 检查所有区域：能不能加载、垃圾定义是否齐全、装饰素材是否存在，
## 以及两条容易悄悄出错的规则——天气要和地形说得通，垃圾不能堆成一坨。

## 每种地形允许的天气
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
## 半径 4 格内最多几件垃圾；超过就说明堆成了一坨
const MAX_LOCAL_DENSITY := 10


func _init() -> void:
	var list := ConfigLoader.load_level_list()
	print("==== 区域一览（共 %d 块）====" % list.size())
	var problems: Array = []

	for i in range(list.size()):
		var cfg := ConfigLoader.load_level_config(i)
		var sim := Simulation.new()
		sim.setup(cfg)
		var wastes := sim.state.wastes.size()
		var biome := str(list[i].get("biome", ""))
		var weather := str(cfg.get("weather", ""))
		var facility := str(cfg.get("facility_sprite", "")).split("/")[-1]

		# 1) 天气要和地形匹配
		var allowed: Array = WEATHER_BY_BIOME.get(biome, [])
		if not allowed.is_empty() && not allowed.has(weather):
			problems.append("第 %d 块（%s）天气 %s 与地形 %s 不符，应为 %s" %
				[i + 1, str(cfg.get("level_name", "")), weather, biome, str(allowed)])

		# 2) 垃圾不能堆成一坨
		var density := _max_local_density(cfg.get("wastes", []))
		if density > MAX_LOCAL_DENSITY:
			problems.append("第 %d 块（%s）垃圾过度聚集：半径 4 格内 %d 件" %
				[i + 1, str(cfg.get("level_name", "")), density])

		print("  %2d %-8s 垃圾%3d 货舱%2d 天气%-9s 地形%-10s 最密%2d 建筑%s" % [
			i + 1, str(cfg.get("level_name", "")), wastes, sim.state.cargo_capacity,
			weather, biome, density, facility])

		if wastes <= 0:
			problems.append("第 %d 块没有垃圾" % (i + 1))
		if bool(cfg.get("generator_fallback", false)):
			problems.append("第 %d 块回退了保底模板" % (i + 1))
		for row in sim.state.wastes.values():
			var iid := str(row["item_id"])
			if not sim.state.item_units.has(iid):
				problems.append("第 %d 块出现未定义垃圾 %s" % [i + 1, iid])
				break
		for d in cfg.get("decorations", []):
			var sprite := str(d["sprite"])
			if not ResourceLoader.exists("res://assets/" + sprite):
				problems.append("第 %d 块装饰缺失 %s" % [i + 1, sprite])
				break
		for d in cfg.get("landmarks", []):
			var sprite := str(d["sprite"])
			if not ResourceLoader.exists("res://assets/" + sprite):
				problems.append("第 %d 块地标缺失 %s" % [i + 1, sprite])
				break

	print("")
	if problems.is_empty():
		print("全部 %d 块区域检查通过" % list.size())
	else:
		for p in problems:
			print("  [问题] ", p)
	quit(0 if problems.is_empty() else 1)


func _max_local_density(wastes: Array) -> int:
	var points: Array = []
	for row in wastes:
		points.append(_as_vec2((row as Dictionary)["pos"]))
	var worst := 0
	for centre in points:
		var n := 0
		for other in points:
			if (centre as Vector2).distance_to(other as Vector2) <= 4.0:
				n += 1
		worst = maxi(worst, n)
	return worst


func _as_vec2(v) -> Vector2:
	if v is Vector2:
		return v
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2.ZERO
