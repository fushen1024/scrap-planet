extends RefCounted

## 图纸版本只追加。队列持有明确的版号，生产期间预留原料与一个成品仓位。
const A := preload("res://data/automation_rules.gd")
const R := preload("res://data/industry_rules.gd")
var plans := {}
var serial := 0
var last := {}
var selected := {}
var job := {}
var running := false
var status := "未启用"


func snapshot() -> Dictionary:
	return {"plans": plans.duplicate(true), "serial": serial, "last": last.duplicate(true),
		"selected": selected.duplicate(), "job": job.duplicate(true), "running": running}


func reserved(key: String) -> int:
	return int(job.get("cost", {}).get(key, 0))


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


func edit(p: Dictionary) -> StringName:
	var action = p.get("action")
	var ref := plan_ref(p)
	if action == "stop":
		running = false
		status = "本批完成后停机" if not job.is_empty() else "已停机"
		return &""
	if action != "save" and ref.is_empty():
		return &"unknown_plan"
	if action == "start":
		selected = ref
		running = true
		status = "等待开工" if job.is_empty() else "加工中"
		return &""
	if action == "delete":
		if job.get("id") == ref.id or (running and selected.get("id") == ref.id):
			return &"plan_in_use"
		if selected.get("id") == ref.id:
			selected.clear()
		plans.erase(ref.id)
		return &""
	var label = p.get("name", "")
	if not _valid_name(label):
		return &"invalid_name"
	if action == "rename":
		if label.is_empty():
			return &"invalid_name"
		plans[ref.id].name = label
		return &""
	if action == "update":
		if last.is_empty() or last.product != version(ref).product:
			return &"different_product"
		if plans[ref.id].versions.size() >= A.MAX_VERSIONS:
			return &"library_full"
		plans[ref.id].versions.append(last.duplicate(true))
		return &""
	if action not in ["save", "copy"]:
		return &"invalid_payload"
	var source := last if action == "save" else version(ref)
	if source.is_empty():
		return &"no_sample"
	if plans.size() >= A.MAX_PLANS or serial >= 99999:
		return &"library_full"
	serial += 1
	if label.is_empty():
		label = "%s%d" % [R.RECIPES[source.product].name, serial]
	plans["plan_%d" % serial] = {"name": label, "versions": [source.duplicate(true)]}
	return &""


func step(world) -> Dictionary:
	var industry = world.industry
	if job.is_empty():
		if not running:
			status = "已停机" if not selected.is_empty() else "未启用"
			return {}
		var recipe := version(selected)
		var plan: Dictionary = industry.preview(world, {"amounts": recipe.amounts, "target": recipe.product})
		if not plan.ok:
			status = "成品仓满" if plan.code == &"products_full" else "等待原料"
			return {}
		job = {"id": selected.id, "rev": selected.rev, "remaining": A.PRODUCTION_TICKS, "cost": plan.cost}
	job.remaining -= 1
	status = "加工中" if running else "本批完成后停机"
	if job.remaining > 0:
		return {}
	var finishing := job
	job = {}
	var recipe := version(finishing)
	var result: Dictionary = industry.manufacture(world, {"amounts": recipe.amounts, "target": recipe.product}, true)
	if not result.ok:
		job = finishing
		job.remaining = 1
		status = "等待仓位或原料"
		return {}
	var data: Dictionary = result.data
	data.id = finishing.id
	data.rev = finishing.rev
	return data


static func _number(x: Variant, low: int, high: int) -> bool:
	return (x is float or x is int) and x >= low and x <= high and int(x) == x


static func _recipe(row: Variant, known: Dictionary) -> Dictionary:
	if not row is Dictionary or not known.has(row.get("product")) or row.get("model") != 1:
		return {}
	if not row.get("amounts") is Array or row.amounts.size() != 3:
		return {}
	var amounts := []
	for i in 3:
		if not _number(row.amounts[i], R.RECIPES[row.product].min[i], R.MAX_INPUT):
			return {}
		amounts.append(int(row.amounts[i]))
	return {"product": row.product, "amounts": amounts, "model": 1}


func _decode_ref(raw: Dictionary) -> Dictionary:
	if not _number(raw.get("rev"), 1, A.MAX_VERSIONS):
		return {}
	return plan_ref({"id": raw.get("id"), "rev": int(raw.rev)})


func restore(d: Variant, world) -> bool:
	if not d is Dictionary or not _number(d.get("serial"), 0, 99999) or not d.get("running") is bool:
		return false
	for key in ["plans", "last", "job", "selected"]:
		if not d.get(key) is Dictionary:
			return false
	if d.plans.size() > A.MAX_PLANS:
		return false
	var known: Dictionary = world.industry.discovered
	serial = int(d.serial)
	for id in d.plans:
		var row = d.plans[id]
		if not id is String or not row is Dictionary or not _valid_name(row.get("name")) or row.name.is_empty():
			return false
		var n := int(str(id).trim_prefix("plan_"))
		if n < 1 or n > serial or id != "plan_%d" % n:
			return false
		if not row.get("versions") is Array or row.versions.is_empty() or row.versions.size() > A.MAX_VERSIONS:
			return false
		var versions := []
		for v in row.versions:
			var decoded := _recipe(v, known)
			if decoded.is_empty() or (not versions.is_empty() and decoded.product != versions[0].product):
				return false
			versions.append(decoded)
		plans[id] = {"name": row.name, "versions": versions}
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
		if ref.is_empty() or not _number(d.job.get("remaining"), 1, A.PRODUCTION_TICKS):
			return false
		var recipe := version(ref)
		var plan: Dictionary = world.industry.preview(world, {"amounts": recipe.amounts, "target": recipe.product})
		if not plan.ok or not d.job.get("cost") is Dictionary or d.job.cost.size() != plan.cost.size():
			return false
		for key in plan.cost:
			if d.job.cost.get(key) != plan.cost[key]:
				return false
		job = {"id": ref.id, "rev": ref.rev, "remaining": int(d.job.remaining), "cost": plan.cost}
	return true
