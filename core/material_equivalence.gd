extends RefCounted

## Model 3: 原始投入用于扣库存与图纸重放，等效量只参与匹配和品质计算。
const R := preload("res://data/industry_rules.gd")


static func _count(value: Variant, from_save: bool) -> bool:
	if not value is int and not (from_save and value is float and is_finite(value) and value == floorf(value)):
		return false
	return value >= 0 and value <= R.MAX_INPUT


static func resolve(raw: Variant, substitutes: Variant, from_save := false) -> Dictionary:
	if not raw is Array or raw.size() != R.MATERIALS.size() or not substitutes is Dictionary:
		return {}
	if substitutes.size() > R.SUBSTITUTIONS.size():
		return {}
	var cost := {}
	var actual := []
	for i in raw.size():
		if not _count(raw[i], from_save):
			return {}
		actual.append(int(raw[i]))
		if raw[i] > 0:
			cost[R.MATERIALS[i]] = int(raw[i])
	var effective := actual.duplicate()
	var quantities := {}
	var mapping := {}
	for id in substitutes:
		if not id is String or not R.SUBSTITUTIONS.has(id) or not _count(substitutes[id], from_save):
			return {}
		var rule: Dictionary = R.SUBSTITUTIONS[id]
		var count := int(substitutes[id])
		if count <= 0 or count % rule.input != 0:
			return {}
		var i := R.MATERIALS.find(rule.material)
		effective[i] += floori(float(count) / rule.input) * int(rule.output)
		if effective[i] > R.MAX_INPUT:
			return {}
		cost[id] = count
		quantities[id] = count
		mapping[id] = rule.material
	return {"actual": actual, "effective": effective, "cost": cost,
		"substitutions": quantities, "mapping": mapping}
