extends RefCounted

## 每座处理场只有一条生产线。job 是独占预留，完成前仍计入输入占用。
const BATCH_UNITS := 6
const DURATION := 60
const OUTPUT_LIMIT := 36


static func total(stock: Dictionary) -> int:
	var sum := 0
	for count in stock.values():
		sum += int(count)
	return sum


static func _yield_for(world, items: Dictionary, mult: int) -> Dictionary:
	var output := {}
	for id in items:
		for key in world.item_materials[id]:
			output[key] = int(output.get(key, 0)) + int(items[id]) * int(world.item_materials[id][key]) * mult
	return output


static func plan(world, f: Dictionary) -> Dictionary:
	var space := BATCH_UNITS
	var ids: Array = f.input.keys()
	ids.sort()
	var items := {}
	for id in ids:
		var unit: int = world.unit_of(id)
		var count := mini(int(f.input[id]), floori(float(space) / unit))
		if count > 0:
			items[id] = count
			space -= unit * count
	if items.is_empty():
		return {}
	var mult := roundi(world.buff_mult("yield"))
	var output := _yield_for(world, items, mult)
	if total(f.output) + total(output) > OUTPUT_LIMIT:
		return {}
	return {"items": items, "mult": mult, "remaining": DURATION}


static func step(world, f: Dictionary) -> Dictionary:
	if f.input.is_empty():
		return {}
	if f.job.is_empty():
		if f.blocked:
			return {}
		f.job = plan(world, f)
		if f.job.is_empty():
			f.blocked = true
			return {}
	f.job.remaining -= 1
	if f.job.remaining > 0:
		return {}
	var output := _yield_for(world, f.job.items, f.job.mult)
	for id in f.job.items:
		f.input[id] -= f.job.items[id]
		if f.input[id] == 0:
			f.input.erase(id)
	for key in output:
		f.output[key] = int(f.output.get(key, 0)) + int(output[key])
	f.job = {}
	return output


static func view(world, f: Dictionary) -> Dictionary:
	return {
		"id": f.id, "input": world.facility_input_used(f), "limit": f.input_limit,
		"capacity": OUTPUT_LIMIT, "batch": BATCH_UNITS, "duration": DURATION,
		"remaining": f.job.get("remaining", 0), "blocked": f.blocked,
		"output": f.output.duplicate(), "used": total(f.output),
	}


static func _count(value: Variant, limit: int) -> bool:
	return (value is int or value is float) and value >= 1 and value <= limit and int(value) == value


static func restore(world, f: Dictionary, row: Dictionary) -> bool:
	if not row.get("output") is Dictionary or not row.get("job") is Dictionary:
		return false
	for key in row.output:
		if key not in ["metal", "plastic", "organic"] or not _count(row.output[key], OUTPUT_LIMIT):
			return false
		f.output[key] = int(row.output[key])
	if total(f.output) > OUTPUT_LIMIT:
		return false
	for id in f.input:
		if not world.item_materials.has(id) or world.unit_of(id) > BATCH_UNITS:
			return false
	var job: Dictionary = row.job
	if job.is_empty():
		return true
	if not _count(job.get("remaining"), DURATION) or not job.get("items") is Dictionary or job.items.is_empty():
		return false
	var bonus: int = int(world.buff_defs.get("yield", {}).get("mult_yield", 1))
	if not _count(job.get("mult"), bonus) or int(job.mult) not in [1, bonus]:
		return false
	var units := 0
	var items := {}
	for id in job.items:
		if not _count(job.items[id], int(f.input.get(id, 0))):
			return false
		items[id] = int(job.items[id])
		units += items[id] * world.unit_of(id)
	if units > BATCH_UNITS or total(f.output) + total(_yield_for(world, items, int(job.mult))) > OUTPUT_LIMIT:
		return false
	f.job = {"items": items, "mult": int(job.mult), "remaining": int(job.remaining)}
	return true
