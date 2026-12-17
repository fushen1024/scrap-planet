extends RefCounted

## 图纸版本只追加。队列持有明确的版号，生产期间预留原料与一个成品仓位。
const Work := preload("res://core/powered_work.gd")
const Recycling := preload("res://core/recycling.gd")
const M := preload("res://data/merchant_rules.gd")
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
const Catalog := preload("res://core/industrial_catalog.gd")
const Equivalence := preload("res://core/material_equivalence.gd")
# 满供电下 2.5 秒/件，首轮调参。只在新批次开始时生效。
const UPGRADED_TICKS := 75
var plans := {}
var serial := 0
var last := {}
var selected := {}
var job := {}
var running := false
var status := "未启用"
var _player_action := false
var _completion := {}
var _pending_owner: WeakRef
var _dispatch_tick := -1


static func duration(level: int, batch := {}) -> int:
	return UPGRADED_TICKS if level == 2 and not batch.has("pre_upgrade") else A.PRODUCTION_TICKS


func snapshot() -> Dictionary:
	return {"plans": plans.duplicate(true), "serial": serial, "last": last.duplicate(true),
		"selected": selected.duplicate(), "job": job.duplicate(true), "running": running}


func reserved(key: String) -> int:
	return int(job.get("cost", {}).get(key, 0)) + int(job.get("parts", {}).get(key, 0))


func reserved_slots() -> int:
	return int(not job.is_empty() and job.get("parts", {}).is_empty())


static func _payload(recipe: Dictionary) -> Dictionary:
	var payload := {"amounts": recipe.amounts, "target": recipe.product}
	if recipe.model == 3:
		payload.substitutions = recipe.substitutions
	if recipe.has("parts"):
		payload.line = "industrial"
		payload.parts = recipe.parts
	return payload


func plan_ref(payload: Dictionary) -> Dictionary:
	var id = payload.get("id")
	var rev = payload.get("rev")
	if not id is String or not plans.has(id) or not rev is int or rev < 1 or rev > plans[id].versions.size():
		return {}
	return {"id": id, "rev": rev}


func version(ref: Dictionary) -> Dictionary:
	return plans[ref.id].versions[ref.rev - 1]


static func _valid_name(label: Variant) -> bool:
	return label is String and label.length() <= 10 and label.strip_edges() == label \
		and not label.contains("\n") and not label.contains("\r") and not label.contains("\t")


func has_room() -> bool:
	return plans.size() < A.MAX_PLANS and serial < 99999 and not plans.is_read_only()


## 自制、复制和旧版中已有同一配比时，不让商人再收一次钱。
func has_formula(recipe: Dictionary) -> bool:
	for row in plans.values():
		for v in row.versions:
			if v == recipe:
				return true
	return false


func has_paid_sku(sku: String) -> bool:
	for row in plans.values():
		if row.get("source", {}).get("sku") == sku:
			return true
	return false


## 只接商会复核过的交易，先核整笔，不能走普通 edit 伪造来源或夹带配方。
func _purchase_bearing(world: WorldState, plan_id: String) -> bool:
	var item := M.UNION_BEARING
	if world.industry.production != self or not has_room() or plan_id != "plan_%d" % (serial + 1) \
			or world.industry.coins < item.price or not world.industry.discovered.has(item.recipe.product) \
			or has_formula(item.recipe) or plans.has(plan_id):
		return false
	serial += 1
	plans[plan_id] = {"name": item.name, "versions": [item.recipe.duplicate(true)],
		"source": {"sku": item.id, "tick": world.tick}}
	world.industry.coins -= item.price
	_manual_success()
	return true


## 不入存档。新恢复的候选以 false 开始，只有成功的手动操作置位。
## 自动生产会改变库存、工单和随机数，不能用这些动态字段代替手动操作的证据。
func has_player_action() -> bool:
	return _player_action


func _manual_success() -> StringName:
	_player_action = true
	return &""


func edit(p: Dictionary) -> StringName:
	if p.has("source"):
		return &"invalid_payload"
	var action = p.get("action")
	var ref := plan_ref(p)
	if action == "stop":
		running = false
		status = "本批完成后停机" if not job.is_empty() else "已停机"
		return _manual_success()
	if action != "save" and ref.is_empty():
		return &"unknown_plan"
	if action == "start":
		selected = ref
		running = true
		status = "等待开工" if job.is_empty() else "加工中"
		return _manual_success()
	if action == "delete":
		if job.get("id") == ref.id or (running and selected.get("id") == ref.id):
			return &"plan_in_use"
		if selected.get("id") == ref.id:
			selected.clear()
		plans.erase(ref.id)
		return _manual_success()
	var label = p.get("name", "")
	if not _valid_name(label):
		return &"invalid_name"
	if action == "rename":
		if label.is_empty():
			return &"invalid_name"
		plans[ref.id].name = label
		return _manual_success()
	if action == "update":
		if last.is_empty() or last.product != version(ref).product:
			return &"different_product"
		if plans[ref.id].versions.size() >= A.MAX_VERSIONS:
			return &"library_full"
		plans[ref.id].versions.append(last.duplicate(true))
		return _manual_success()
	if action not in ["save", "copy"]:
		return &"invalid_payload"
	var source := last if action == "save" else version(ref)
	if source.is_empty():
		return &"no_sample"
	if not has_room():
		return &"library_full"
	serial += 1
	if label.is_empty():
		label = "%s%d" % [R.RECIPES[source.product].name, serial]
	plans["plan_%d" % serial] = {"name": label, "versions": [source.duplicate(true)]}
	return _manual_success()


func step(world) -> Dictionary:
	return consume(world, Work.SCALE) if prepare(world) else {}


## 只预览当前库存。最后一步可能刚刚到货或售出，不能沿用调度前的提示。
func pending_reason(world) -> StringName:
	if not job.is_empty():
		return &"" if _ready(world) else &"reserved_unavailable"
	if not running or plan_ref(selected).is_empty():
		return &""
	var plan: Dictionary = world.industry.preview(world, _payload(version(selected)))
	return &"" if plan.ok else plan.code


static func _waiting(code: StringName) -> String:
	if code == &"products_full":
		return "成品仓满"
	return "等待指定品质零件" if code == &"insufficient_parts" else "等待原料"


## G11 / 07.1：只判断当前图纸在库存不变的区间内能否静止。不能调用 prepare，
## 也不跨越物流、售卖、库存或排程的变化；模拟层须在这些边界后重新验证。
func can_idle_skip(world) -> bool:
	if world.industry.production != self or not job.is_empty():
		return false
	if not running:
		return status == ("未启用" if selected.is_empty() else "已停机")
	var ref := plan_ref(selected)
	if ref.is_empty():
		return false
	var plan: Dictionary = world.industry.preview(world, _payload(version(ref)))
	return not plan.ok and plan.code in [&"products_full", &"insufficient_parts", &"insufficient_materials"] \
		and status == _waiting(plan.code)


## 只约束离线结算中的候选，不改变前台及独立工序的供电接口。这些引用不入档。
func _bind_pending(sim) -> void:
	if _pending_owner != null or sim.state.industry.production != self:
		return
	_pending_owner = weakref(sim)
	_dispatch_tick = sim.state.tick


func _dispatched(world, phase: Variant) -> bool:
	if world.industry.production != self:
		return false
	if _pending_owner == null:
		return true
	var sim = _pending_owner.get_ref()
	if sim == null:
		return false
	if not sim.has_meta(&"pending_continue"):
		_pending_owner = null
		return true
	if sim.state != world or not is_same(sim._production_grant, phase):
		return false
	sim._production_grant = null
	if is_same(phase, &"reserve"):
		if world.tick <= _dispatch_tick:
			return false
		_dispatch_tick = world.tick
	return _dispatch_tick == world.tick


## 先锁定图纸版本、原料与指定品质零件，再让电网决定燃料和工作量。
func prepare(world) -> bool:
	if not _dispatched(world, &"reserve"):
		return false
	if job.is_empty():
		if not running:
			status = "已停机" if not selected.is_empty() else "未启用"
			return false
		var recipe := version(selected)
		var plan: Dictionary = world.industry.preview(world, _payload(recipe))
		if not plan.ok:
			status = _waiting(plan.code)
			return false
		job = {"id": selected.id, "rev": selected.rev, "remaining": duration(world.industry.bench_level),
			"cost": plan.cost}
		if plan.has("parts"):
			job.parts = plan.parts.duplicate()
	if not _ready(world):
		status = "等待仓位或原料"
		return false
	status = "加工中" if running else "本批完成后停机"
	return true


func _ready(world) -> bool:
	for key in job.cost:
		if world.material_count(key) < job.cost[key]:
			return false
	for key in job.get("parts", {}):
		if int(world.industry.products.get(key, 0)) < job.parts[key]:
			return false
	return reserved_slots() == 0 or Recycling.total(world.industry.products) < R.PRODUCT_LIMIT


## 交接只在 Work.advance 刚归零的同一调用栈内有效。真实对象只能领取一次；
## 复制批次、重放投入或传 true 均不能代替本次完工，也不依赖可能已切换的 selected。
func _take_completion(world, payload: Dictionary, receipt: Variant) -> Dictionary:
	if _completion.is_empty() or not is_same(receipt, _completion):
		return {}
	var paid := _completion
	_completion = {}
	var batch: Dictionary = paid.batch
	if paid.world != world.get_instance_id() or paid.tick != world.tick or world.industry.production != self \
			or not job.is_empty() or batch.remaining != 0 or plan_ref(batch).is_empty() \
			or payload != _payload(version(batch)):
		return {}
	return batch


func consume(world, work_units: Variant) -> Dictionary:
	if not work_units is int or not _dispatched(world, work_units) or job.is_empty() or not _ready(world):
		return {}
	# 若结算被拒绝，仍保留本步之前的确切余数。
	var credit: int = job.get("work_credit", 0)
	if Work.advance(job, work_units) != 0:
		return {}
	var finishing := job
	job = {}
	var recipe := version(finishing)
	_completion = {"world": world.get_instance_id(), "tick": world.tick, "batch": finishing}
	var result: Dictionary = world.industry.manufacture(world, _payload(recipe), _completion)
	_completion = {}
	if not result.ok:
		job = finishing
		job.remaining = 1
		if credit > 0:
			job.work_credit = credit
		status = "等待仓位或原料"
		return {}
	var data: Dictionary = result.data
	data.id = finishing.id
	data.rev = finishing.rev
	return data


static func _number(x: Variant, low: int, high: int) -> bool:
	return (x is float or x is int) and x >= low and x <= high and int(x) == x


static func _recipe(row: Variant, known: Dictionary) -> Dictionary:
	if not row is Dictionary or row.has("source") or not known.has(row.get("product")):
		return {}
	var industrial: bool = R.RECIPES[row.product].has("parts")
	var substituted: bool = row.get("model") == 3
	if not substituted and row.get("model") != (2 if industrial else 1):
		return {}
	if row.has("parts") != industrial or row.has("substitutions") != substituted or row.has("mapping") != substituted:
		return {}
	var inputs := Equivalence.resolve(row.get("amounts"), row.get("substitutions", {}), true)
	if inputs.is_empty():
		return {}
	for i in R.MATERIALS.size():
		if inputs.effective[i] < R.RECIPES[row.product].min[i]:
			return {}
	var decoded := {"product": row.product, "amounts": inputs.actual, "model": int(row.model)}
	if substituted:
		if inputs.substitutions.is_empty() or not row.mapping is Dictionary or row.mapping != inputs.mapping:
			return {}
		decoded.substitutions = inputs.substitutions
		decoded.mapping = inputs.mapping
	if industrial:
		var selection := Catalog.analyze(row.parts, true)
		if selection.is_empty() or selection.totals != R.RECIPES[row.product].parts:
			return {}
		for id in selection.totals:
			if not known.has(id):
				return {}
		decoded.parts = selection.parts
	return decoded


func _decode_ref(raw: Dictionary) -> Dictionary:
	if not _number(raw.get("rev"), 1, A.MAX_VERSIONS):
		return {}
	return plan_ref({"id": raw.get("id"), "rev": int(raw.rev)})


## 来源只附在付费原图上，改名或追加版本不改首版；复制得到的是普通图。
static func _source(row: Dictionary, first: Dictionary, tick: int, version_id: int) -> Dictionary:
	var src = row.source
	if version_id < 39 or not src is Dictionary or src.size() != 2 \
			or not src.get("sku") is String \
			or not _number(src.get("tick"), 0, tick) or row.versions[0].size() != 3 \
			or not row.versions[0].product is String or not _number(row.versions[0].model, 1, 1):
		return {}
	# 只认该 SKU 在此版本起可用的固定首版；已校验的 JSON 整数已规范化。
	if src.sku == M.UNION_BEARING.id and first == M.UNION_BEARING.recipe:
		return {"sku": src.sku, "tick": int(src.tick)}
	if version_id >= R.MALL_BEARING_SCHEMA and src.sku == R.MALL_BEARING.id and first == R.MALL_BEARING.recipe:
		for key in src:
			if not key is String:
				return {}
		return {"sku": src.sku, "tick": int(src.tick)}
	return {}


func restore(d: Variant, world, allow_partial := false, version_id := WorldState.SCHEMA_VERSION) -> bool:
	if not d is Dictionary or d.has("source") or not _number(d.get("serial"), 0, 99999) or not d.get("running") is bool:
		return false
	for key in ["plans", "last", "job", "selected"]:
		if not d.get(key) is Dictionary:
			return false
	if d.selected.has("source") or d.job.has("source") or d.plans.size() > A.MAX_PLANS:
		return false
	var known: Dictionary = world.industry.discovered
	var paid := {}
	serial = int(d.serial)
	for id in d.plans:
		var row = d.plans[id]
		if not id is String or not row is Dictionary or not _valid_name(row.get("name")) or row.name.is_empty():
			return false
		var n := int(str(id).trim_prefix("plan_"))
		if n < 1 or n > serial or id != "plan_%d" % n:
			return false
		if row.size() != 2 + int(row.has("source")) or not row.get("versions") is Array \
				or row.versions.is_empty() or row.versions.size() > A.MAX_VERSIONS:
			return false
		var versions := []
		for v in row.versions:
			var decoded := _recipe(v, known)
			if decoded.is_empty() or (not versions.is_empty() and decoded.product != versions[0].product):
				return false
			versions.append(decoded)
		var book := {"name": row.name, "versions": versions}
		if row.has("source"):
			var src := _source(row, versions[0], world.tick, version_id)
			if src.is_empty() or paid.has(src.sku):
				return false
			book.source = src
			paid[src.sku] = true
		plans[id] = book
	if not d.last.is_empty():
		last = _recipe(d.last, known)
		if last.is_empty():
			return false
	running = d.running
	selected = _decode_ref(d.selected)
	if selected.is_empty() and (running or not d.selected.is_empty()):
		return false
	if not d.job.is_empty():
		var ref := _decode_ref(d.job)
		var level: int = world.industry.bench_level
		# 只有从 I 改至 II 时仍在制的那一批可保留原上限；新批从不继承此标记。
		if d.job.has("pre_upgrade") and (level != 2 or not d.job.pre_upgrade is bool or not d.job.pre_upgrade):
			return false
		var progress := Work.decode(d.job, duration(level, d.job), allow_partial)
		if ref.is_empty() or progress.is_empty():
			return false
		var recipe := version(ref)
		var plan: Dictionary = world.industry.preview(world, _payload(recipe))
		if not plan.ok or not d.job.get("cost") is Dictionary or d.job.cost.size() != plan.cost.size():
			return false
		for key in plan.cost:
			if d.job.cost.get(key) != plan.cost[key]:
				return false
		if d.job.has("parts") != plan.has("parts"):
			return false
		job = {"id": ref.id, "rev": ref.rev, "cost": plan.cost}
		job.merge(progress)
		if d.job.has("pre_upgrade"):
			job["pre_upgrade"] = true
		if plan.has("parts"):
			var selection := Catalog.analyze(d.job.parts, true)
			if selection.is_empty() or selection.parts != plan.parts:
				return false
			job.parts = plan.parts.duplicate()
	return true
