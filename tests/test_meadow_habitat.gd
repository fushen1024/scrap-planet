extends SceneTree

## 06.1 单元边界：真实区域配置和污染场；清理、苗种库存、工业负荷与时钟用内存夹具。
## 不写玩家存档，不代替主场景的获得、种植、放归和生产验收。
const EXPECTED := 51
const Meadow := preload("res://systems/eco/meadow_habitat.gd")
const TICKS := preload("res://data/collection_rules.gd").STEPS_PER_SECOND
const GRASS := "fiber_grass"
const FLOWER := "starflower"
const BUTTERFLY := "meadow_butterfly"
const STOCK := {"fiber_grass": 15, "starflower": 5, "meadow_butterfly": 2}
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


func _init() -> void:
	_boundaries()
	_neighbor()
	_cycles()
	_persistence()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _world(index := 0, world_seed := 2024) -> WorldState:
	var world := WorldState.new()
	world.setup(ConfigLoader.load_level_config(index, world_seed))
	return world


func _clean(world: WorldState) -> void:
	for id in world.wastes.keys():
		world.take_one_waste(id)


func _request(id: String, quantity: Variant = 1) -> Dictionary:
	return {"region": "region_1", "species": id, "quantity": quantity,
		"action": "release" if id == BUTTERFLY else "plant"}


func _rejected(h: RefCounted, w: WorldState, request: Dictionary, stock: Dictionary) -> bool:
	var original := stock.duplicate(true)
	var before: Dictionary = h.snapshot()
	var result: Dictionary = h.introduce(w, request, stock)
	return not result.ok and stock == original and h.snapshot() == before


func _boundaries() -> void:
	var w := _world()
	var h: RefCounted = Meadow.new()
	var stock := STOCK.duplicate()
	_check("旧工业区即使有绿色贴图也不是草地栖息地", not h.setup(_world(2), 0))
	_check("负数和非整数负荷拒绝", not h.setup(w, -1) and not h.setup(w, 0.5))
	_check("首区有适宜草地，初始没有自动解锁物种", h.setup(w, 0)
		and h.view().facts.populations.is_empty() and h.view().facts.quality == 0)
	_check("污染未治理不能播种", _rejected(h, w, _request(GRASS), stock))
	_clean(w)
	_check("清理后刷新环境但不凭空生成植物", h.advance(w, 0)
		and h.view().facts.quality >= 9900 and h.view().facts.populations.is_empty())
	var bad := _request(GRASS)
	bad.region = "region_2"
	_check("投放区域错配拒绝且不扣种", _rejected(h, w, bad, stock))
	bad = _request(GRASS)
	bad.action = "release"
	_check("植物不能通过动物放归入口引入", _rejected(h, w, bad, stock))
	_check("未知物种不能投放", _rejected(h, w, _request("reef_fish"), {"reef_fish": 2}))
	for quantity in [0, -1, 1.5, 1.0, true, "3", 2147483648]:
		_check("无效投放数量 %s 不改变状态" % str(quantity), _rejected(h, w, _request(GRASS, quantity), stock))
	_check("苗种不足或库存非整数不发放", _rejected(h, w, _request(GRASS), {})
		and _rejected(h, w, _request(GRASS), {"fiber_grass": 1.5}))
	_check("蝴蝶需要成片星点花", _rejected(h, w, _request(BUTTERFLY, 2), stock))
	_check("一次投放超过上限，整批拒绝", _rejected(h, w, _request(GRASS, 13), stock))
	_check("合法批量种植只扣相应苗种", h.introduce(w, _request(GRASS, 12), stock).ok
		and stock[GRASS] == 3 and h.view().facts.populations[GRASS] == 12)
	_check("满载后不可重复扣种", _rejected(h, w, _request(GRASS), stock))
	var before: Dictionary = h.snapshot()
	_check("异区、异世界和异常负荷不能推进", not h.advance(_world(1), 0)
		and not h.advance(_world(0, 0), 0) and not h.advance(w, INF) and h.snapshot() == before)
	var leaked: Dictionary = h.view()
	leaked.facts.populations.clear()
	leaked.goals.species.clear()
	_check("返回视图不暴露权威引用", h.view().facts.populations[GRASS] == 12
		and h.view().goals.species.has(BUTTERFLY))


func _neighbor() -> void:
	var w := _world(1)
	var h := Meadow.new()
	var stock := STOCK.duplicate()
	_clean(w)
	var cmd := _request(GRASS, 2)
	cmd.region = "region_2"
	_check("东岸与西岸具有独立区域标识", h.setup(w, 0) and h.view().region == cmd.region)
	var read_only := stock.duplicate()
	read_only.make_read_only()
	_check("只读库存不能被当成可用苗种", _rejected(h, w, cmd, read_only))
	_check("东岸实际投放后只消耗两颗草种", h.introduce(w, cmd, stock).ok
		and stock[GRASS] == 13 and h.snapshot().populations[GRASS] == 2)
	var dirty := _world(1)
	var reloaded := Meadow.new()
	_check("原生废品从未清理的区域不能凭记录冒出植物", reloaded.setup(dirty, 0)
		and not reloaded.restore(h.snapshot()) and reloaded.view().facts.populations.is_empty())
	w.map_id = "test_map_64"
	_check("同级同种子但地图身份错配不投放", _rejected(h, w, cmd, stock) and not h.advance(w, 0))


func _cycles() -> void:
	var w := _world()
	_clean(w)
	var h: RefCounted = Meadow.new()
	var stock := STOCK.duplicate()
	_check("工业负荷未处理，清理完也不能投放", h.setup(w, 1) and _rejected(h, w, _request(GRASS), stock))
	_check("改造后显式引种", h.advance(w, 0) and h.introduce(w, _request(GRASS), stock).ok
		and h.introduce(w, _request(FLOWER, 2), stock).ok)
	w.tick = 30 * TICKS - 1
	_check("播种后的第一周期未满，不提前繁殖", h.advance(w, 0) and h.view().facts.populations[GRASS] == 1)
	w.tick += 1
	_check("按物种间隔增长，重复同一步不重入", h.advance(w, 0) and h.advance(w, 0)
		and h.view().facts.populations == {"fiber_grass": 2, "starflower": 2})
	w.tick = 60 * TICKS
	_check("异步命令不追溯补繁殖，达成花丛后也不自动放归", _rejected(h, w, _request(BUTTERFLY), stock)
		and h.advance(w, 0) and h.view().facts.populations == {"fiber_grass": 3, "starflower": 3})
	_check("单只蝴蝶可放归", h.introduce(w, _request(BUTTERFLY), stock).ok)
	w.tick += 90 * TICKS
	_check("未配对不繁殖", h.advance(w, 0) and h.view().facts.populations[BUTTERFLY] == 1)
	_check("投放第二只后用完库存", h.introduce(w, _request(BUTTERFLY), stock).ok
		and stock.get(BUTTERFLY, 0) == 0)
	w.tick += 90 * TICKS - 1
	_check("半途污染，保留不足一周期的进度", h.advance(w, 2) and h.view().facts.populations[BUTTERFLY] == 2)
	w.tick += 3600 * TICKS
	_check("污染期间不积攒生长奖励", h.advance(w, 0) and h.view().facts.populations[BUTTERFLY] == 2)
	w.tick += 1
	_check("治理后续上待完成的周期", h.advance(w, 0) and h.view().facts.populations[BUTTERFLY] == 3)
	var before: Dictionary = h.snapshot()
	w.tick -= 1
	_check("时间回拨不改变种群", not h.advance(w, 0) and h.snapshot() == before)
	w.tick = 2147483647
	_check("极长推进有上限，未接入采收前不增库存", h.advance(w, 0)
		and h.view().facts.populations == {"fiber_grass": 12, "starflower": 8, "meadow_butterfly": 6}
		and w.materials.is_empty())


func _persistence() -> void:
	var w := _world(0, 97)
	_clean(w)
	var h: RefCounted = Meadow.new()
	var stock := STOCK.duplicate()
	h.setup(w, 0)
	h.introduce(w, _request(FLOWER, 3), stock)
	h.introduce(w, _request(BUTTERFLY, 2), stock)
	w.tick = 744
	h.advance(w, 0)
	var data: Dictionary = JSON.parse_string(JSON.stringify(h.snapshot()))
	var other: RefCounted = Meadow.new()
	other.setup(w, 0)
	var pristine: Dictionary = other.snapshot()
	for key in ["seed", "area", "tick", "version", "ghost", "overflow", "orphan", "elapsed", "negative"]:
		var bad := data.duplicate(true)
		match key:
			"seed": bad.world_seed = 0
			"area": bad.region = "region_2"
			"tick": bad.tick = 0
			"version": bad.version = 2
			"ghost": bad.populations["ghost"] = 1
			"overflow": bad.populations[BUTTERFLY] = 7
			"orphan": bad.populations.erase(FLOWER)
			"elapsed": bad.elapsed[BUTTERFLY] = 90 * TICKS
			"negative": bad.elapsed[FLOWER] = -1
		_check("拒绝异常存档且保留现场 " + key, not other.restore(bad) and other.snapshot() == pristine)
	_check("跨 JSON 保存恢复未完成周期", other.restore(data) and other.snapshot() == h.snapshot())
	data.populations.clear()
	for i in range(745, 744 + 100 * TICKS + 1):
		w.tick = i
		h.advance(w, 0)
	_check("逐步推进与同条件批量推进一致，入档不泄露引用", other.advance(w, 0)
		and h.snapshot() == other.snapshot() and h.view().facts.populations[BUTTERFLY] == 3)
