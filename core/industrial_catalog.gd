extends RefCounted

## 静态配方只指定零件种类；图纸与在制批次必须锁定确切的品质堆栈。
const R := preload("res://data/industry_rules.gd")


static func valid(recipes: Dictionary) -> bool:
	for id in recipes:
		if not _valid_branch(recipes, id, 1):
			return false
	return true


static func _valid_branch(recipes: Dictionary, id: Variant, depth: int) -> bool:
	# 每条依赖路径都有限长，循环引用同样会被深度上限拒绝。
	if depth > R.MAX_STAGES or not id is String or not recipes.get(id) is Dictionary:
		return false
	var needs = recipes[id].get("parts", {})
	if not needs is Dictionary:
		return false
	for part in needs:
		if not needs[part] is int or needs[part] <= 0 or needs[part] > R.PRODUCT_LIMIT:
			return false
		if not _valid_branch(recipes, part, depth + 1):
			return false
	return true


## 返回标准化堆栈、各类总量与有界加成。仅反序列化允许 JSON 的整数型浮点数。
static func analyze(raw: Variant, from_save := false) -> Dictionary:
	if not raw is Dictionary or raw.size() > R.PRODUCT_LIMIT:
		return {}
	var parts := {}
	var totals := {}
	var count := 0
	var points := 0
	for key in raw:
		if not key is String or key.get_slice_count("/") != 2:
			return {}
		var id: String = key.get_slice("/", 0)
		var grade := int(key.get_slice("/", 1))
		if not R.RECIPES.has(id) or grade < 0 or grade >= R.GRADES.size() or key != "%s/%d" % [id, grade]:
			return {}
		var qty = raw[key]
		if not qty is int and not (from_save and qty is float and is_finite(qty) and qty == floorf(qty)):
			return {}
		if qty < 1 or qty > R.PRODUCT_LIMIT - count:
			return {}
		parts[key] = int(qty)
		totals[id] = int(totals.get(id, 0)) + int(qty)
		count += int(qty)
		points += grade * int(qty)
	var bonus := R.MAX_PART_BONUS * points / maxi(1, count * (R.GRADES.size() - 1))
	return {"parts": parts, "totals": totals, "bonus": bonus}
