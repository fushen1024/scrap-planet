extends RefCounted

## G11 / 07.1 只读结算末态。没有时间累计，也不根据库存差额猜测停工原因。
## 全局设施只读一次，分区设施按编号排序。优先提示可同时影响多条生产线的原因。
static func _row(place: String, reason: String, action: String) -> Dictionary:
	return {"place": place, "reason": reason, "action": action}


## 不将本步跨区留位或旧 blocked 标记当成当前总库的余量。
static func _depot_row(world: WorldState, base: WorldState, index: int) -> Dictionary:
	var depot: Dictionary = base.logistics.depots[index]
	if not depot.connected:
		return {}
	var place := "%d区物流仓" % base.level_id
	if base.logistics.depots.size() > 1:
		place += str(index + 1)
	var draining := is_same(depot.get("draining"), true)
	if depot.remaining > 0:
		return _row(place, "停发·末包在途", "等待末包送达") if draining else {}
	if depot.packet.is_empty():
		return _row(place, "已停发排空", "查看断线选项") if draining else {}
	if not WorldState.Logistics.fits_stock(world, depot.packet):
		return _row(place, "总库位不足", "消耗库存原料")
	if draining:
		return _row(place, "末包待入库", "等待末包入库")
	if depot.blocked:
		return _row(place, "仓包待交接", "查看物流仓")
	return {}


static func collect(world: WorldState, running: Dictionary, lines: Array) -> Array:
	var rows := []
	var grid := world.power.view(world)
	if grid.demand > 0 and grid.efficiency < 1.0:
		var issue := "停电" if grid.supply_milli == 0 else "供电不足"
		rows.append(_row("全球电网", issue, "补充燃料" if grid.fuel_starved else "检查发电机"))
	var wet := world.water.station
	if wet.blocked:
		rows.append(_row("西岸水域站", "出料位不足", "领取水站出料"))
	var boat := world.skimmer.snapshot()
	if boat.get("phase") == "blocked" and not boat.cargo.is_empty():
		var space: int = wet.input_limit - world.facility_input_used(wet)
		if space < world.unit_of(boat.cargo.keys()[0]):
			rows.append(_row("西岸清扫机", "等待卸货", "疏通水域站"))
	match world.industry.production.pending_reason(world):
		&"products_full":
			rows.append(_row("自动制造", "成品仓满", "出售成品"))
		&"insufficient_parts":
			rows.append(_row("自动制造", "缺指定零件", "核对零件品质"))
		&"insufficient_materials":
			rows.append(_row("自动制造", "原料不足", "按图纸补料"))
		&"reserved_unavailable":
			rows.append(_row("自动制造", "批次待料", "检查仓位原料"))
	var bases := running.duplicate()
	bases[str(world.level_id)] = world
	var keys := bases.keys()
	keys.sort_custom(func(a, b): return int(a) < int(b))
	for key in keys:
		var base: WorldState = bases[key]
		for f in base.facilities.values():
			if f.blocked:
				rows.append(_row("%s区处理场" % key, "出料位不足", "领取处理场出料"))
				break
		for index in base.logistics.depots.size():
			var depot_row := _depot_row(world, base, index)
			if not depot_row.is_empty():
				rows.append(depot_row)
	var stations: Dictionary = world.field_station.snapshot().get("sites", {})
	for key in stations:
		var station: Dictionary = stations[key]
		if station.remaining == 0 and not station.packet.is_empty():
			rows.append(_row("%s区集运站" % key, "主场入料满", "疏通主场入料"))
		elif not station.enabled and not station.input.is_empty():
			rows.append(_row("%s区集运站" % key, "存货待发", "恢复集运专线"))
	var auxiliary: Dictionary = world.auxiliary.snapshot().sites
	for key in auxiliary:
		var link: Dictionary = auxiliary[key].get("link", {})
		if not link.is_empty():
			if link.back.remaining == 0 and not link.back.packet.is_empty():
				rows.append(_row("%s区辅台回运" % key, "主场位不足", "领取主场出料"))
			if link.feed.remaining == 0 and not link.feed.packet.is_empty():
				rows.append(_row("%s区辅台送料" % key, "入料位不足", "检查辅台加工"))
		if auxiliary[key].blocked:
			rows.append(_row("%s区辅助台" % key, "出料位不足", "到场领取出料"))
	for site in world.refineries.pending_sites(world):
		var place := "%d区精炼站" % site.level
		match site.reason:
			&"delivery_wait":
				rows.append(_row(place, "专线待交货", "消耗库存树脂"))
			&"output_full":
				rows.append(_row(place, "出料位不足", "领取树脂"))
			&"insufficient_materials":
				rows.append(_row(place, "可用纤维少", "补料或调留量"))
	var bins: Dictionary = world.ports.view(world, running).get("bins", {})
	for key in bins:
		var bin: Dictionary = bins[key]
		if bin.free == 0 and bin.used > 0:
			rows.append(_row("1区分拣仓%d" % (int(key) + 1), "无空位", "领取仓内材料"))
	for line in lines:
		if line.blocked:
			if line.get("paid", false):
				# 改线或停发后，仍按当前实车的收货仓提示，不根据下一班计划或处理场入料猜测。
				var destination := "%d区专线仓%d" % [line.target, line.to_depot + 1]
				match line.get("blocked_reason"):
					&"stock_full":
						rows.append(_row(destination, "总库位不足", "消耗库存原料"))
					&"depot_busy":
						rows.append(_row(destination, "仓内有包", "疏通目标仓"))
					&"target_unavailable":
						rows.append(_row(destination, "目标仓不可用", "检查仓位接线"))
					_:
						rows.append(_row(destination, "专线待接收", "查看目标仓"))
				continue
			var dest: WorldState = bases.get(str(line.target))
			if dest == null or dest.facilities.is_empty():
				continue
			var receiver: Dictionary = dest.facilities.values()[0]
			if receiver.input_limit - dest.facility_input_used(receiver) < line.units:
				rows.append(_row("%d区货车" % line.source, "到站待卸货", "疏通%d区入料" % line.target))
	return rows
