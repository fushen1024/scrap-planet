extends "res://tests/test_renewable_industry.gd"

## 06.2 采购成本实跑。复用 D 阶段摇杆路径，原生垃圾及回收原料耗尽后才开始治理。
## 只证明一个真实世界的正常路线可负担，不代表任意提前花光库存也能恢复。
const INDUSTRIAL_ZONES := [3, 13, 14, 15, 16]
const H := preload("res://data/biome_habitat_rules.gd")


func _filter() -> String:
	var before := sim.state.industry.coins
	if not _command("trade", {"action": "buy", "id": "plastic"}).ok \
			or not _command("trade", {"action": "buy", "id": "organic", "quantity": 2}).ok:
		return ""
	var result := _command("manufacture", {"amounts": [0, 1, 2]})
	if not result.ok or result.data.product != "filter" or result.data.cost != {"plastic": 1, "organic": 2} \
			or sim.state.industry.coins != before - 25 or sim.state.material_count("plastic") != 0 \
			or sim.state.material_count("organic") != 0 or sim.state.material_count("metal") != 0:
		return ""
	return "filter/%d" % result.data.grade


func _move() -> bool:
	var original: Dictionary = sim.query({"kind": "remediation"})
	for y in range(4, sim.map.height):
		for x in sim.map.width:
			var site := Vector2(x + 0.5, y + 0.5)
			var offer := sim.query({"kind": "relocation", "target": "facility", "position": site})
			if offer.is_empty():
				continue
			if not _command("move_facility", offer).ok:
				return false
			var current := sim.query({"kind": "remediation"})
			return current.site == site and current.site != original.site and current.filter == original.filter \
				and current.installed and current.industrial_load == 0
	return false


func _stock_budget() -> int:
	# 假设所有物种一次买到目标，不把自然增长作为额外折扣。
	var total := 0
	for i in range(-1, ConfigLoader.load_level_list().size()):
		var spec: Dictionary = H.west_water(sim.state) if i == -1 else H.profile(ConfigLoader.load_level_config(i))
		if spec.is_empty():
			return -1
		for id in spec.species:
			total += int(H.TYPES[id].price) * int(H.TYPES[id].goal)
	return total


func _verify_sites() -> bool:
	sim.setup(ConfigLoader.load_level_config(0))
	if not _check(sim.query({"kind": "remediation"}).get("supported", false),
			"正式查询已提供可治理场址") or not _exhaust():
		return false
	var start := sim.state.industry.coins
	var plants := _stock_budget()
	var expense := 25 * INDUSTRIAL_ZONES.size()
	print("FILTER_BUDGET initial=", start, " all_species=", plants, " retrofit=", expense)
	if not _check(plants == 3088 and start >= plants + expense and expense == 125
			and _reject("trade", {"id": "filter/0", "action": "buy"}), "清空并卖尽后可承担五站滤芯和全图直接引种，不可直接购买成品"):
		return false
	var installed := {}
	for level in INDUSTRIAL_ZONES:
		if not sim.load_level(ConfigLoader.load_level_config(level - 1)).ok:
			return false
		var initial := sim.query({"kind": "remediation"})
		var key := _filter()
		var q := sim.query({"kind": "remediation_quote", "filter": key})
		if not _check(initial.sources == ["industrial"] and initial.industrial_load == 1 and initial.quotes.is_empty()
				and not key.is_empty() and q.get("available") == 1 and q == sim.query({"kind": "remediation"}).quotes[key],
				"%02d 区花 25 币买料试制，选择实得品质 %s" % [level, key]):
			return false
		if level == 3:
			var clone := Simulation.new()
			if not clone.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok:
				return false
			sim = clone
			if not _check(_reject("install_filter", q), "同种同库存重开后拒绝旧确认并保留成品"):
				return false
			q = sim.query({"kind": "remediation_quote", "filter": key})
		var before := sim.state.industry.coins
		var receipt := _command("install_filter", q)
		installed[str(level)] = key
		var after := sim.query({"kind": "remediation"})
		if not _check(receipt.ok and receipt.data.filter == key and after.installed and after.industrial_load == 0
				and after.quotes.is_empty() and sim.state.industry.products.is_empty() and before == sim.state.industry.coins
				and _reject("install_filter", q) and _reject("trade", {"action": "sell", "id": key}),
				"%02d 区滤芯不可重复安装或变卖，安装无附加费用" % level):
			return false
		if level == 3 and not _check(_move(), "无物流链时真实迁址，治理结果随站保留"):
			return false
	var clone := Simulation.new()
	if not _check(clone.restore(JSON.parse_string(JSON.stringify(sim.snapshot()))).ok
			and clone.snapshot().remediation.sites == installed and clone.state.industry.coins == start - expense,
			"五厂总支出仅 125，JSON 重开保留五个真实品质和余额"):
		return false
	sim = clone
	for level in INDUSTRIAL_ZONES:
		if not sim.load_level(ConfigLoader.load_level_config(level - 1)).ok:
			return false
		var status := sim.query({"kind": "remediation"})
		if status.filter != installed[str(level)] or status.industrial_load != 0:
			return false
	return _depleted() and sim.state.industry.products.is_empty() and sim.state.industry.coins >= plants


func _init() -> void:
	_check(_verify_sites(), "耗尽后不增加原生废品，不拆站、不注资，重访五站仍合规")
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
