extends SceneTree

## 06.1/06.2 模块边界：真实区域/污染与货币入口；用隔离夹具准备清理和周转金。
## 不写玩家存档。真实拾取、交易与制造全流程由旅程用例另验。
const EXPECTED := 62
const Ecology := preload("res://systems/eco/ecology.gd")
const GRASS := "fiber_grass"
const FLOWER := "starflower"
const BUTTERFLY := "meadow_butterfly"
const SECOND := 30
var passed := 0
var failed := 0
var eco := Ecology.new()


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	_cycle()
	_boundaries()
	_regions()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _world(index := 0) -> WorldState:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(index))
	return w


func _clean(w: WorldState) -> void:
	for key in w.wastes.keys():
		w.take_one_waste(key)


func _request(w: WorldState, species: String, quantity: Variant = 1) -> Dictionary:
	return {"world_seed": w.world_seed, "level_id": w.level_id, "species": species, "quantity": quantity}


func _cmd(w: WorldState, name: StringName, species: String, quantity := 1) -> Dictionary:
	return eco.command(w, name, _request(w, species, quantity))


func _refused(w: WorldState, name: StringName, data: Dictionary, code := &"") -> bool:
	var original: Dictionary = eco.snapshot()
	var before := w.to_save()
	var result: Dictionary = eco.command(w, name, data)
	return not result.ok and result.events == [] and (code == &"" or result.code == code) \
		and original == eco.snapshot() and before == w.to_save()


func _cycle() -> void:
	var w := _world()
	eco.bind_active(w)
	_check("草地有三种报价，不自动解锁物种", eco.view(w).rows.size() == 3 and eco.populations(w).is_empty())
	_check("零币不得购种", _refused(w, &"buy_specimen", _request(w, GRASS), &"insufficient_coins"))
	w.industry.coins = 42
	_check("明确购买 1 草 1 花 2 蝶，扣 42 币", _cmd(w, &"buy_specimen", GRASS).ok
		and _cmd(w, &"buy_specimen", FLOWER).ok and _cmd(w, &"buy_specimen", BUTTERFLY, 2).ok
		and w.industry.coins == 0 and eco.view(w).stock == {GRASS: 1, FLOWER: 1, BUTTERFLY: 2})
	_check("脏地不扣种", _refused(w, &"introduce_species", _request(w, GRASS), &"unsuitable_habitat"))
	_clean(w)
	_check("清理后仍须主动播种", eco.advance(w, {}) and eco.populations(w).is_empty()
		and _cmd(w, &"introduce_species", GRASS).ok and _cmd(w, &"introduce_species", FLOWER).ok)
	_check("没有库存不增种", _refused(w, &"introduce_species", _request(w, GRASS), &"insufficient_specimens"))
	_check("没有花丛不得放归", _refused(w, &"introduce_species", _request(w, BUTTERFLY), &"host_missing"))
	w.tick += 120 * SECOND
	_check("足三朵花后实际放归两只", eco.advance(w, {}) and _cmd(w, &"introduce_species", BUTTERFLY, 2).ok)
	w.tick += 180 * SECOND - 1
	_check("蝶未达标，有草也不可收", eco.advance(w, {}) and _refused(w, &"harvest_fiber",
		_request(w, GRASS), &"ecology_incomplete"))
	w.tick += 1
	_check("满五分钟有五份真实余量", eco.advance(w, {}) and eco.populations(w) == {GRASS: 11, FLOWER: 6, BUTTERFLY: 4}
		and eco.view(w).harvestable == 5 and w.materials.is_empty())
	_check("超采整单拒绝", _refused(w, &"harvest_fiber", _request(w, GRASS, 6), &"no_surplus"))
	_check("采五份留六株，库存才增加", _cmd(w, &"harvest_fiber", GRASS, 5).ok
		and w.materials == {"plant_fiber": 5} and eco.populations(w)[GRASS] == 6)
	_check("无余量不可连采", _refused(w, &"harvest_fiber", _request(w, GRASS), &"no_surplus"))
	_check("真实纤维只加工一次", eco.command(w, &"refine_fiber", {"batches": 1}).ok
		and w.materials == {"plant_fiber": 2, "bio_resin": 3} and _refused(w, &"refine_fiber", {"batches": 1}))
	for i in 3:
		w.tick += 90 * SECOND - 1
		_check("再生不提前 %d" % i, eco.advance(w, {}) and eco.view(w).harvestable == 2)
		w.tick += 1
		_check("整周期循环收割 %d" % i, eco.advance(w, {}) and _cmd(w, &"harvest_fiber", GRASS, 3).ok
			and eco.populations(w)[GRASS] == 6 and w.material_count("plant_fiber") == 5 + i * 3)
	_check("循环不刷原生垃圾或虚增苗种", w.wastes.is_empty() and eco.view(w).stock.is_empty())


func _boundaries() -> void:
	var w := _world()
	w.industry.coins = 400
	eco = Ecology.new()
	eco.bind_active(w)
	var valid := true
	for number in [0, -1, 1.0, true, "3", 1.5, 2147483648, INF, NAN]:
		for kind in [&"buy_specimen", &"introduce_species", &"harvest_fiber"]:
			valid = valid and _refused(w, kind, _request(w, GRASS, number), &"invalid_payload")
	_check("恶意数量全部拒绝，不扣币、不改变库存", valid)
	var request := _request(w, GRASS)
	request["price"] = 0
	_check("伪造价格或未知物种不能购买", _refused(w, &"buy_specimen", request)
		and _refused(w, &"buy_specimen", _request(w, "reef_fish")))
	request.erase("price")
	request.world_seed += 1
	_check("旧世界报价不能跨档购买", _refused(w, &"buy_specimen", request, &"habitat_mismatch"))
	request = _request(w, GRASS)
	request.level_id = 2
	_check("旧区域不能跨岸播种或采收", _refused(w, &"introduce_species", request)
		and _refused(w, &"harvest_fiber", request))
	_check("苗种上限只够两岸完全投放", _cmd(w, &"buy_specimen", GRASS, 24).ok
		and _refused(w, &"buy_specimen", _request(w, GRASS), &"stock_full") and not eco.view(w).rows[0].can_buy)
	_check("清理门槛未达时禁采", _refused(w, &"harvest_fiber", _request(w, GRASS), &"cleanup_required"))
	var last := _world()
	for key in last.wastes.keys():
		if last.wastes.size() > 1:
			last.take_one_waste(key)
	# 模拟污染圈提前重叠清空，但仍有最后一份实物。去噪不能把它当满清。
	last.pollution.restore_sparse({})
	var almost := Ecology.new()
	almost.bind_active(last)
	_check("尚余一份原废时即使污染归零也不满清", last.wastes.size() == 1 and last.pollution.restoration() == 1.0
		and almost.view(last).quality < 10000 and almost.view(last).harvest_reason == &"cleanup_required")
	_clean(w)
	eco.advance(w, {})
	_check("真实清空后的浮点残尘不压低环境质量", eco.view(w).cleanliness == 10000 and eco.view(w).quality == 10000)
	_check("一次超出上限不动苗种", _refused(w, &"introduce_species", _request(w, GRASS, 13), &"population_limit"))
	_check("真实苗种补足花草蝶", _cmd(w, &"introduce_species", GRASS, 12).ok
		and _cmd(w, &"buy_specimen", FLOWER, 4).ok and _cmd(w, &"introduce_species", FLOWER, 4).ok
		and _cmd(w, &"buy_specimen", BUTTERFLY, 4).ok and _cmd(w, &"introduce_species", BUTTERFLY, 4).ok)
	_check("禁止割花或将动物采成纤维", _refused(w, &"harvest_fiber", _request(w, FLOWER))
		and _refused(w, &"harvest_fiber", _request(w, BUTTERFLY)))
	w.materials = {"plant_fiber": 2147483646}
	_check("容量剩一仅报一份，超量不扣草", eco.view(w).harvestable == 1
		and _refused(w, &"harvest_fiber", _request(w, GRASS, 2), &"output_full"))
	_check("最后一份可入库，满仓禁采", _cmd(w, &"harvest_fiber", GRASS).ok
		and w.material_count("plant_fiber") == 2147483647 and eco.view(w).harvest_reason == &"output_full"
		and _refused(w, &"harvest_fiber", _request(w, GRASS)))
	w.materials = {"plant_fiber": 3, "bio_resin": 2147483647}
	_check("树脂已满不扣纤维、拒绝夹带材料", not eco.view(w).can_refine
		and _refused(w, &"refine_fiber", {"batches": 1}, &"output_full")
		and _refused(w, &"refine_fiber", {"batches": 1, "plant_fiber": 0}, &"invalid_payload"))
	var view: Dictionary = eco.view(w)
	view.stock.clear()
	view.rows[0].quantity = 0
	eco.populations(w).clear()
	eco.snapshot().plots.clear()
	_check("查询、渲染和存档不泄露权威引用", eco.view(w).stock[GRASS] == 12 and eco.populations(w)[GRASS] == 11)
	var other := _world(2)
	other.industry.coins = 10
	eco.bind_active(other)
	_check("非河岸可买种，不可种植或收割", not eco.view(other).supported
		and _cmd(other, &"buy_specimen", FLOWER).ok and eco.populations(other).is_empty()
		and _refused(other, &"introduce_species", _request(other, FLOWER), &"habitat_mismatch")
		and _refused(other, &"harvest_fiber", _request(other, GRASS), &"habitat_mismatch"))


func _regions() -> void:
	var w := _world()
	var east := _world(1)
	_clean(w)
	_clean(east)
	w.industry.coins = 26
	eco = Ecology.new()
	eco.bind_active(w)
	_check("西岸种草，花种随身", _cmd(w, &"buy_specimen", GRASS, 2).ok
		and _cmd(w, &"buy_specimen", FLOWER).ok and _cmd(w, &"introduce_species", GRASS).ok)
	w.tick = 30 * SECOND - 1
	_check("生长边界前一步离开", eco.advance(w, {}) and eco.populations(w)[GRASS] == 1)
	east.tick = w.tick + 1
	eco.bind_active(east)
	_check("换区当步西岸长一株，东岸不复制", eco.advance(east, {})
		and eco.populations(east).is_empty() and eco.snapshot().plots["1"].populations[GRASS] == 2)
	_check("另一岸可用同一库存引种", _cmd(east, &"introduce_species", FLOWER).ok and eco.view(east).stock == {GRASS: 1})
	east.tick += 42 * SECOND + 17
	_check("外驻区以主时钟为准", eco.advance(east, {"1": w})
		and eco.snapshot().plots["1"].elapsed[GRASS] == 12 * SECOND + 17)
	# v16 两岸存档仅识别第 1 版生态账；新版写出第 2 版，按真实旧档构造迁移夹具。
	var saved: Dictionary = JSON.parse_string(JSON.stringify(eco.snapshot().merged({"version": 1}, true)))
	var loaded = Ecology.new()
	_check("JSON 恢复不提前发放半周期", loaded.restore(east, saved, 16, {"1": w}) and loaded.snapshot() == eco.snapshot())
	east.tick += 18 * SECOND - 17
	_check("活跃与休眠推进一致", loaded.advance(east, {}) and eco.advance(east, {"1": w})
		and loaded.snapshot() == eco.snapshot() and loaded.populations(east)[FLOWER] == 2)
	w.tick = east.tick
	loaded.bind_active(w)
	_check("返回西岸保留真实草种群", loaded.populations(w) == {GRASS: 4} and loaded.view(w).stock[GRASS] == 1)
	saved = JSON.parse_string(JSON.stringify(eco.snapshot().merged({"version": 1}, true)))
	var before: Dictionary = loaded.snapshot()
	for key in ["record", "prices", "clock", "quality", "stock", "float", "foreign", "unvisited", "downgrade", "rate", "future"]:
		var bad := saved.duplicate(true)
		var adjacent := {"1": w}
		var schema := 16
		match key:
			"record": bad.plots["1"].populations.clear()
			"prices": bad.prices = {GRASS: 0}
			"clock": bad.plots["1"].tick += 1
			"quality": bad.plots["2"].quality = 10000
			"stock": bad.stock[GRASS] = 25
			"float": bad.stock[GRASS] = 1.5
			"foreign": bad.plots["2"].world_seed += 1
			"unvisited": adjacent = {}
			"downgrade": schema = 15
			"rate": bad.plots["1"].elapsed[GRASS] = 30 * SECOND
			"future": schema = WorldState.SCHEMA_VERSION + 1
		_check("拒绝失真记录不覆盖现有世界 " + key, not loaded.restore(east, bad, schema, adjacent) and loaded.snapshot() == before)
	var old = Ecology.new()
	_check("旧版缺账本仅还原空状态", old.restore(east, null, 15, {}) and old.snapshot() == {"version": 2, "stock": {}, "plots": {}})
	var legacy: Dictionary = JSON.parse_string(JSON.stringify(old.snapshot()))
	_check("旧版显式空账本经 JSON 整数变浮点仍可还原", old.restore(east, legacy, 10, {}) and old.snapshot().plots.is_empty())
	legacy.stock[GRASS] = 1.0
	_check("旧版非空苗种不可借版本降级混入", not old.restore(east, legacy, 15, {}))
	_check("新版缺账本不视为未开垦", not old.restore(east, null, 16, {}))
	var before_tick: Dictionary = eco.snapshot()
	east.tick += 1
	_check("伪造远区样本不能部分推进", not eco.advance(east, {"1": east}) and eco.snapshot() == before_tick)
	east.tick = 2147483648
	_check("超界时钟拒绝", not eco.advance(east, {}) and eco.snapshot() == before_tick)
