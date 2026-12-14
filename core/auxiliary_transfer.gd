extends RefCounted

## 每区两条独立单包线。主场、辅助台和在途包三者中只有一方持有同一件货。
const A := preload("res://data/automation_rules.gd")
const Recycling := preload("res://core/recycling.gd")


static func lane_view(lane: Dictionary) -> Dictionary:
	var count := Recycling.total(lane.packet)
	return {"count": count, "remaining": lane.remaining, "blocked": count > 0 and lane.remaining == 0}


## 先交付上一步已有的包，再派新包。停运不截停在途货，不占用本步刚完成的运输时间。
static func step(world: WorldState, main: Dictionary, site: Dictionary, link: Dictionary, events: Array) -> bool:
	if events.is_read_only():
		return false
	var changed := false
	for direction in ["feed", "back"]:
		var lane: Dictionary = link[direction]
		var feed: bool = direction == "feed"
		if not lane.packet.is_empty():
			if lane.remaining > 0:
				lane.remaining -= 1
			if lane.remaining > 0:
				continue
			var goods: Dictionary = lane.packet.duplicate()
			if feed:
				if not _unload_input(world, lane.packet, site):
					continue
			elif not _unload_output(world, lane.packet, main):
				continue
			events.append({"type": &"auxiliary_delivery", "tick": world.tick,
				"payload": {"level_id": link.level, "direction": direction, "items": goods, "automatic": true}})
			changed = true
		if not link.enabled:
			continue
		var stock: Dictionary = main.input if feed else site.output
		if stock.is_empty():
			continue
		var keep := _reserved(world, main) if feed else {}
		_load(world, stock, lane.packet, keep, feed)
		if not lane.packet.is_empty():
			lane.remaining = link.ticks
			# 新库存可能改变下一批的用料或可放空间，由下一步重新判定是否堵塞。
			if feed:
				main.blocked = false
			else:
				site.blocked = false
			changed = true
	return changed


## 刚完工时下一批尚未锁定。按主场实际选料顺序保留一批，不让支线抢空主场。
static func _reserved(world: WorldState, main: Dictionary) -> Dictionary:
	if not main.job.is_empty():
		return main.job.items
	if main.blocked:
		return {}
	if world.facility_input_used(main) <= Recycling.BATCH_UNITS:
		return main.input
	var next := Recycling.plan(world, {"input": main.input, "output": {}}, false)
	return next.get("items", {})


static func _load(world: WorldState, stock: Dictionary, packet: Dictionary, keep: Dictionary, feed: bool) -> void:
	var left := A.PACKET
	var ids := stock.keys()
	ids.sort()
	for id in ids:
		if feed and (WorldState.Water.GOODS.has(id) or not world.item_materials.has(id)):
			continue
		var unit := world.unit_of(id) if feed else 1
		var free := int(stock[id]) - int(keep.get(id, 0))
		var n := mini(free, floori(float(left) / unit))
		if n <= 0:
			continue
		packet[id] = n
		stock[id] -= n
		if stock[id] == 0:
			stock.erase(id)
		left -= n * unit
		if left == 0:
			break


## 手交与线路共享入料预留。只能挤下部分货时，撤回整张票据，整包继续等候。
static func _unload_input(world: WorldState, packet: Dictionary, site: Dictionary) -> bool:
	if world.facility_input_used(site) >= site.input_limit:
		return false
	var held := world.reserve_batch(packet, site)
	if not held.ticket:
		return false
	if held.quantity != Recycling.total(packet):
		world.cancel_batch(held.ticket)
		return false
	var moved := world.commit_batch(held.ticket)
	if moved.is_empty():
		return false
	for row in moved:
		site.input[row.item_id] = int(site.input.get(row.item_id, 0)) + row.quantity
	site.blocked = false
	return true


## 主场在制批次已经锁定产出倍率。回运不得挤占其成品格，亦不能直达工坊总库。
static func _unload_output(world: WorldState, packet: Dictionary, main: Dictionary) -> bool:
	var free := Recycling.OUTPUT_LIMIT - Recycling.total(main.output)
	if not main.job.is_empty():
		free -= Recycling.total(Recycling._yield_for(world, main.job.items, main.job.mult))
	if free < Recycling.total(packet):
		return false
	for id in packet:
		main.output[id] = int(main.output.get(id, 0)) + int(packet[id])
	packet.clear()
	return true
