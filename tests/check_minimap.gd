extends SceneTree

## 小地图配色自检：确保"什么地形画成什么颜色"不是靠肉眼确认。
## 规则：若某个小格 90% 以上是同一种地形，它的混色必须接近该地形的主色。
## 差的太远说明采样错位或色表写错，直接报错。

const TOLERANCE := 0.06


func _init() -> void:
	var palette := GameRoot.MINI_PALETTE
	var problems: Array = []
	var list := ConfigLoader.load_level_list()
	var checked := 0

	for idx in range(list.size()):
		var cfg := ConfigLoader.load_level_config(idx)
		var rows: Array = cfg.get("terrain_rows", [])
		if rows.is_empty():
			continue
		var src_h: int = rows.size()
		var src_w: int = str(rows[0]).length()
		var target := 32

		for gy in range(target):
			for gx in range(target):
				var x0: int = int(float(gx) * float(src_w) / float(target))
				var x1: int = clampi(int(float(gx + 1) * float(src_w) / float(target)), 0, src_w)
				var y0: int = int(float(gy) * float(src_h) / float(target))
				var y1: int = clampi(int(float(gy + 1) * float(src_h) / float(target)), 0, src_h)
				var counts: Dictionary = {}
				var total := 0
				for y in range(y0, y1):
					var line := str(rows[y])
					for x in range(x0, x1):
						if x < line.length():
							counts[line[x]] = int(counts.get(line[x], 0)) + 1
							total += 1
				if total == 0:
					continue
				# 找到绝对主导的地形
				var best := ""
				var best_n := 0
				for ch in counts.keys():
					if int(counts[ch]) > best_n:
						best_n = int(counts[ch])
						best = str(ch)
				if float(best_n) / float(total) < 0.9:
					continue
				if not palette.has(best):
					continue
				checked += 1
				var expected: Color = palette[best][0]
				var blended := _blend(counts, total, palette)
				var diff: float = abs(expected.r - blended.r) + abs(expected.g - blended.g) + abs(expected.b - blended.b)
				if diff > TOLERANCE:
					problems.append("区域 %d 格(%d,%d) 地形 %s 期望 %s 实际 %s" %
						[idx + 1, gx, gy, best, str(expected), str(blended)])

	print("检查了 %d 个纯色小格" % checked)
	if problems.is_empty():
		print("小地图配色与地形一致")
		quit(0)
	else:
		for p in problems.slice(0, 10):
			print("  [问题] ", p)
		quit(1)


func _blend(counts: Dictionary, total: int, palette: Dictionary) -> Color:
	var acc := Color(0, 0, 0, 1)
	var weight_sum := 0.0
	for ch in counts.keys():
		var entry = palette.get(str(ch), null)
		if entry == null:
			continue
		var col: Color = entry[0]
		var w: float = float(counts[ch]) * float(entry[1])
		acc.r += col.r * w
		acc.g += col.g * w
		acc.b += col.b * w
		weight_sum += w
	if weight_sum <= 0.0:
		return Color(0.45, 0.40, 0.30)
	return Color(acc.r / weight_sum, acc.g / weight_sum, acc.b / weight_sum)
