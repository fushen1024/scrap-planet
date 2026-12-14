extends SceneTree

## 06.2 / G09。域边界试验；种子、厂址与原料转化使用正式配置，恶意输入只对内存夹具施加。
const PATH := "res://systems/eco/industrial_remediation.gd"
const KEY := "filter/2"
var passed := 0
var failed := 0


func _check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  [PASS] " if ok else "  [FAIL] ", label)
	return ok


func _make(level := 3, seed_value := 2024) -> WorldState:
	var w := WorldState.new()
	w.setup(ConfigLoader.load_level_config(level - 1, seed_value))
	w.industry.discovered = {"filter": true}
	w.industry.products = {KEY: 2, "filter/4": 1}
	return w


func _power(w: WorldState, kind: String) -> bool:
	w.add_materials({"metal": 5, "plastic": 3})
	return w.power.install(w, {"world_seed": w.world_seed, "level_id": w.level_id, "kind": kind}).ok


func _reject(w, payload: Variant) -> bool:
	var before: Dictionary = w.to_save()
	var result: Dictionary = w.remediation.install(w, payload)
	return not result.ok and result.events.is_empty() and result.data.is_empty() and w.to_save() == before


func _origins() -> void:
	var land := true
	for level in range(1, 21):
		var w := _make(level, 38157)
		var plant: Variant = w.get("remediation")
		var info: Dictionary = plant.view(w)
		var regulated := level in [3, 13, 14, 15, 16]
		land = land and info.supported and info.level_id == level and info.site == w.facilities.facility_starter.pos \
			and info.regulated == regulated and info.industrial_load == int(regulated) and not info.installed \
			and info.sources == (["industrial"] if regulated else []) and info.quotes.size() == (2 if regulated else 0)
	_check(land, "20 个真实场址只按既定五区工业地登记，不按清理率或站体贴图猜测")
	for kind in ["solar", "hydro", "wind"]:
		var w := _make(1)
		var plant: Variant = w.get("remediation")
		_check(_power(w, kind) and plant.load_for(w, 1) == 0 and plant.view(w).quotes.is_empty(),
			kind + " 被动电源不造治理需求")
	var bank := _make(1)
	var service: Variant = bank.get("remediation")
	var installed := _power(bank, "biomass")
	var off: bool = bank.power.set_enabled(bank, {"source_id": "region_01", "enabled": false}).ok
	var quote: Dictionary = service.quote(bank, {"filter": KEY})
	_check(installed and off and service.load_for(bank, 1) == 1 and not quote.is_empty()
		and service.view(bank).sources == ["biomass"], "生物质机组关机不洗掉治理义务，未声称正在发电")
	bank.industry.bench_level = 2
	bank.industry.discovered["factory_kit"] = true
	_check(service.view(bank).sources == ["workbench", "biomass"] and service.load_for(bank, 1) == 2
		and service.load_for(bank, 2) == 0 and _reject(bank, quote), "II 台归首区，新增来源后旧报价作废")
	quote = service.quote(bank, {"filter": KEY})
	var grid := bank.power.snapshot()
	_check(service.install(bank, quote).ok and service.load_for(bank, 1) == 0 and bank.power.snapshot() == grid
		and bank.industry.bench_level == 2, "共址一套滤组覆盖两项，供电账和 II 级不变")
	var test := _make()
	test.setup(ConfigLoader.load_test_map())
	var dummy: Variant = test.get("remediation")
	_check(not dummy.view(test).supported and dummy.quote(test, {"filter": KEY}).is_empty(), "测试图无工业资质")


func _purchase() -> void:
	var w := _make()
	var plant: Variant = w.get("remediation")
	var before := w.to_save()
	var q: Dictionary = plant.quote(w, {"filter": KEY})
	if not _check(q.get("available") == 2 and q.site == w.facilities.facility_starter.pos
			and q.filter == KEY and q == plant.view(w).quotes[KEY], "精确品质、余量与本区坐标报价"):
		return
	var info: Dictionary = plant.view(w)
	info.quotes[KEY].available = 91
	info.sources.clear()
	var valid := true
	for i in 50:
		valid = valid and q == plant.quote(w, {"filter": KEY}) and plant.view(w).sources == ["industrial"]
	_check(valid and before == w.to_save(), "反复预览及篡改视图不产生负荷、扣料或改变报价")
	for bad in ["filter", "filter/0", "filter/02", "filter/5", "bearing/2", &"filter/2", null, 2]:
		valid = valid and plant.quote(w, {"filter": bad}).is_empty()
	_check(valid, "无货、越档或伪类型查询不隐式替换")
	valid = _reject(w, null) and _reject(w, {}) and _reject(w, q.merged({"price": 0}))
	for key in q:
		var changed := q.duplicate(true)
		changed.erase(key)
		valid = valid and _reject(w, changed)
		changed = q.duplicate(true)
		changed[key] = float(q[key]) if q[key] is int else "bad"
		valid = valid and _reject(w, changed)
	_check(valid and _reject(w, q.merged({"filter": "filter/4"}, true)), "缺字段、等值浮点、伪价格和偷换品质均拒绝")
	var alien := _make()
	_check(plant.quote(alien, {"filter": KEY}).is_empty() and not plant.install(alien, q).ok and _reject(alien, q)
		and _reject(_make(13), q) and _reject(_make(3, 38157), q), "同种同货异实例、异区与异种不可串单")
	w.facilities.facility_starter.pos += Vector2.RIGHT
	_check(_reject(w, q) and plant.quote(w, {"filter": KEY}).site == q.site + Vector2.RIGHT, "迁场前旧报价过期")
	q = plant.quote(w, {"filter": KEY})
	w.industry.production.job = {"parts": {KEY: 2}}
	_check(plant.quote(w, {"filter": KEY}).is_empty() and _reject(w, q)
		and not plant.quote(w, {"filter": "filter/4"}).is_empty(), "不挪用精确保留件，不替换其他品质")
	w.industry.production.job = {}
	_check(w.industry.trade(w, {"action": "sell", "id": KEY}).ok and _reject(w, q),
		"在报价后售出一件即使还有货也须重新确认")
	q = plant.quote(w, {"filter": KEY})
	before = w.to_save()
	var result: Dictionary = plant.install(w, q)
	_check(result.ok and result.events.size() == 1 and result.events[0].type == &"filter_installed"
		and result.events[0].payload == result.data and result.data.site == q.site and result.data.filter == KEY
		and w.industry.products == {"filter/4": 1}, "成交只扣所选单件，事件与返回一致")
	info = plant.view(w)
	_check(info.installed and info.filter == KEY and info.industrial_load == 0 and info.quotes.is_empty()
		and _reject(w, q) and w.industry.coins == before.industry.coins and w.industry.rng == before.industry.rng
		and w.to_save().materials == before.materials, "无二次收费、额外抽奖或重复安装")
	w.facilities.facility_starter.pos += Vector2.UP
	_check(_power(w, "biomass") and plant.view(w).site == q.site + Vector2.UP
		and plant.view(w).sources == ["industrial", "biomass"] and plant.load_for(w, 3) == 0
		and not plant.installed_for(1) and plant.installed_for(3), "整站搬迁保留原滤芯，后接同站机组也纳入治理")
	var dump: Dictionary = plant.snapshot()
	dump.sites.clear()
	_check(plant.installed_for(3) and plant.snapshot().sites == {"3": KEY} and not plant.restore(w, dump, 21, {}),
		"快照不能反写，已安装对象不能用空账卸下滤组")


func _restore() -> void:
	var w := _make(2)
	var remote := _make()
	var ledger := {"version": 1, "sites": {"3": KEY}}
	var service: Variant = w.get("remediation")
	var areas := {"3": remote.region_save()}
	var valid := true
	for old in range(3, 21):
		var candidate: Variant = _make(2)
		valid = valid and candidate.remediation.restore(candidate, null, old, {}) \
			and not candidate.remediation.restore(candidate, ledger, old, areas)
	_check(valid, "旧档缺省无治理，不允许低版本夹带滤芯")
	for bad in [null, {}, false, {"version": 2, "sites": {}}, ledger.merged({"load": 0}), {"version": true, "sites": {}},
			{"version": 1, "sites": []}, {"version": 1, "sites": {"03": KEY}}, {"version": 1, "sites": {"2": KEY}},
			{"version": 1, "sites": {"3": "filter/5"}}, {"version": 1, "sites": {"3": "filter/02"}},
			{"version": 1, "sites": {"3": "bearing/0"}}, {"version": 1, "sites": {"3": 3}}]:
		valid = valid and not service.restore(w, bad, 21, areas)
	_check(valid and service.snapshot().sites.is_empty(), "坏版本、越权区号、假装未受管制区已治理或非法 SKU 全部拒绝")
	var wrong := areas.duplicate(true)
	wrong["3"].facilities[0].id = "facility_other"
	_check(not service.restore(w, ledger, 21, {}) and not service.restore(w, ledger, 21, wrong)
		and not service.restore(w, ledger, 21, {"3": _make(3, 38157).region_save()}), "不接受未访问、错站和异种场址")
	w.industry.discovered.clear()
	_check(not service.restore(w, ledger, 21, areas) and service.snapshot().sites.is_empty(), "必须真实发现过净化滤芯")
	w.industry.discovered["filter"] = true
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(ledger))
	_check(service.restore(w, parsed, 21, areas) and service.snapshot() == ledger
		and service.load_for(w, 3) == 0 and service.load_for(w, 13) == 1, "远区按真实账本恢复，本区数据不相互覆盖")
	parsed.sites.clear()
	_check(service.installed_for(3), "已恢复数据不持有输入引用")


func _init() -> void:
	var w := _make()
	var grid: Variant = w.power
	var req := {"world_seed": w.world_seed, "level_id": w.level_id, "kind": "filter"}
	var exists: bool = grid.has_method("kind_at")
	var before := w.power.snapshot()
	_check(exists and not grid.install(w, req).ok and grid.kind_at(3) == "" and grid.kind_at(30) == ""
		and w.power.snapshot() == before, "未知供电类型不伪造机位")
	var made := _power(w, "biomass")
	before = w.power.snapshot()
	_check(exists and made and grid.kind_at(3) == "biomass" and grid.kind_at(2) == "" and before == w.power.snapshot(),
		"只读机组类型查询不改变调度、炉时和配置")
	if _check(ResourceLoader.exists(PATH) and _make().get("remediation") != null, "权威治理账本已装入世界"):
		_origins()
		_purchase()
		_restore()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(0 if failed == 0 else 1)
