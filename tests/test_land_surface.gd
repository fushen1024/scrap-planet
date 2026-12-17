extends "res://tests/test_seed_journey.gd"

## 38157 的历史与第三岸位置是夹具；越界、小地图、世界保存和回看使用正式路径。
const Sites := preload("res://core/refinery_sites.gd")
const Roads := preload("res://systems/world/region_roads.gd")
const Capacity := preload("res://data/collection_rules.gd")
const BQ := "f8f70cb865f970940ae2ca5849d258eb6b7f40ed28f81c27e44248d9ee1ac33a"


func _digest(value: Variant) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(value))
	return ctx.finish().hex_encode()


func _cross_surface() -> void:
	_boot()
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(2, SEED_A))
	var water := sim.state.water
	for edge in water.roads:
		if edge.target == 4:
			sim.state.robot.pos = edge.center - Vector2(edge.dir)
			water.path_to_edge(sim.map, sim.state.robot.pos, edge)
	game._start_session(sim)
	game._audio_enabled = false
	game._vibration_enabled = false
	game.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var key := Vector3i(SEED_A, 2, 3)
	if not _check("正式装配前没有热图，原邻区仍用 BC 空行预览", not ConfigLoader._levels.has(key)
			and game._neighbor_id == 4 and game._neighbor != null and game._neighbor.paged_terrain
			and game._neighbor._virgin.water.rows.is_empty()):
		return
	for i in 24:
		_step(Vector2.UP)
		if sim.state.level_id == 4:
			break
	_step(Vector2.ZERO)
	var view := game._world_view
	var cfg := game.world_config
	if not _check("过界保留同一水域实例与正式原图，盐和物资不变", is_same(water, sim.state.water)
			and sim.state.level_id == 4 and cfg.seed == 1803844358 and cfg.wastes.size() == 78
			and ConfigLoader._levels.has(key) and cfg.terrain_rows.size() == 64):
		return
	var before := sim.snapshot()
	# 当前为 v42；BQ 对照只反向投影原 v40 夹具拥有的预解锁历史。
	var historical := _historical(before, 40, 4)
	# 老格式的基础舱按所在区域决定；仅在兼容夹具还原这一历史语义。
	historical.base_capacity = cfg.cargo_capacity
	historical.cargo_capacity = cfg.cargo_capacity + Capacity.CAPACITY_PER_LEVEL * int(historical.upgrades.get("capacity", 0))
	var mini := game._hud._terrain_mini
	var fingerprint := _digest([cfg.terrain_rows, water.roads, water.edge_rocks, water.open_land,
			mini, JSON.stringify(historical, "", true, true)])
	print("BR fourth=", fingerprint, " mini=", hash(mini))
	_check("当前小地图、路岩和旧格式 v40 投影仍等于 BQ", mini.size() == 32
			and mini[0].size() == 32 and is_same(before.schema_version, 42) and fingerprint == BQ)
	var first := view._terrain_chunk(Vector2i(4, 7))
	_check("实际地表页命中、正式景物与精炼场址不强制整图", first.surfaces[0] != null
			and view._terrain_chunk(Vector2i(4, 7)) == first and not view._scenery.is_empty()
			and Sites.supported(sim.state, sim.map) and Sites._land(sim.state, sim.map, Vector2(8.5, 26.5)))
	var src = water.get("_surface")
	_check("当前图不留第二份整幅叠边，装配和小地图不提前展开", src != null
			and src._bands.size() == 1180 and src._wet.size() == 64 and not src._exposed
			and src._legacy.is_empty() and water.get("_rows").is_empty() and view.get("_dense_rows").is_empty()
			and is_same(src, view.get("_surface")) and not view._art.landscapes.has(4))
	# 仅专项验证超过上限后的重建，不把全页遍历当作正常视口。
	for i in 25:
		view._terrain_chunk(Vector2i(i % 8, i >> 3))
	_check("仍只保留 24 个材质页，淘汰重建不改快照", view._terrain_chunks.size() == 24
			and view._terrain_chunk(Vector2i(4, 7)) != first and sim.snapshot() == before)
	var reopened := Simulation.new()
	_check("按 v40 快照重开升级到 v42，仍使用独立静态来源", reopened.restore(historical).ok
			and is_same(reopened.snapshot().schema_version, 42) and reopened.state.region_save() == sim.state.region_save()
			and reopened.state.water.get("_surface") != null and reopened.state.water.get("_surface") != src)
	# 至此才允许读旧行。既有视图与水路应看见同一代数组，即使从视图先读。
	var legacy := view._terrain_rows
	_check("第一次兼容读取与旧版整幅叠边逐值相同且同一数组", hash(legacy) == 3447987579
			and is_same(legacy, water.rows) and is_same(legacy, view._terrain_rows))
	water.rows[26][8] = "w"
	var seen := view._terrain_chunk(Vector2i(1, 3))
	_check("兼容行取页仍复用原有材质缓存", seen.surfaces[16] != null
			and view._terrain_chunk(Vector2i(1, 3)) == seen)
	_check("同代旧接口改格同步水路、视图和机位，不污染正式原图", view._wet(Vector2i(8, 26))
			and water.terrain(Vector2i(8, 26)) == water.SURFACE
			and not Sites._land(sim.state, sim.map, Vector2(8.5, 26.5))
			and cfg.terrain_rows[26][8] == "#" and ConfigLoader._levels[key].terrain_rows[26][8] == "#")
	var alternate: Array = cfg.terrain_rows.duplicate()
	water.rows = alternate
	_check("赋值替换不重写旧视图，仍可按引用修改替换数组", is_same(water.rows, alternate)
			and is_same(legacy, view._terrain_rows) and view._wet(Vector2i(8, 26))
			and water.terrain(Vector2i(8, 26)) == water.LAND)
	water.bind_map(cfg)
	_check("重新绑定恢复原来源，旧视图不变", water.terrain(Vector2i(8, 26)) == water.LAND
			and view._wet(Vector2i(8, 26)) and not is_same(water.rows, legacy))


func _historical(data: Dictionary, schema: int, legacy_limit: int) -> Dictionary:
	var result := data.duplicate(true)
	result.schema_version = schema
	result.unlocked_level = legacy_limit
	result.erase("visited")
	result.erase("waypoints")
	result.water.erase("diving")
	return result


func _drive_edge(sim: Simulation, id: int) -> bool:
	for edge in sim.state.water.roads:
		if edge.target != id:
			continue
		var direction := Vector2(edge.dir)
		sim.state.robot.pos = edge.center - direction
		sim.submit({"type": &"set_move_input", "payload": {"direction": direction}})
		for step in 24:
			sim.advance_to(sim.state.tick + 1)
			if sim.state.level_id == id:
				sim.reset_move_input()
				return true
		sim.reset_move_input()
	return false


func _ledger() -> void:
	var sim := Simulation.new()
	sim.setup(ConfigLoader.load_level_config(0, SEED_A))
	if not _check("通过历史 v41 夹具保留旧快移权，不伪造实际到访", sim.restore(_historical(sim.snapshot(), 41, 5)).ok
			and sim.query({"kind": &"waypoints"}).has(4) and not sim.query({"kind": &"visited"}).has(4)):
		return
	var water := sim.state.water
	water.equipment = 1
	water.taken[water.finds.keys()[0]] = true
	var old := _digest([water.equipment, water.station, water.tiles, water.finds, water.taken, water.lake_x])
	var cfg := ConfigLoader.load_level_config(3, SEED_A)
	var arrived: bool = sim.load_level(cfg).ok
	if not _check("进入程序区不重置玩家装备和西水全局账", arrived and is_same(sim.state.water, water)
			and not water.active and _digest([water.equipment, water.station, water.tiles, water.finds,
					water.taken, water.lake_x]) == old):
		return
	# 先实际驶过两个方向，给损坏远区记录这一组准备一份真实历史基线。
	if not _check("真实驶入并离开邻区，保存可被损坏的原历史", _drive_edge(sim, 5) and _drive_edge(sim, 4)):
		return
	var ref = water.get("_surface")
	var edge: Dictionary = {}
	for candidate in water.roads:
		if candidate.target == 5:
			edge = candidate
	if edge.is_empty():
		_check("找到真实 4→5 接边", false)
		return
	var normal := Vector2(edge.dir)
	sim.state.robot.pos = edge.center - normal
	water.navigation_map(sim.map)
	water.path_to_edge(sim.map, sim.state.robot.pos, edge)
	var nav := water._navigation
	var dock_grid := water._dock_grid
	var view := WorldView.new()
	view.setup(sim, cfg)
	sim.state.robot.pos = edge.center + normal * 0.75
	sim.state.cargo = {"scrap_metal": 999}
	var exact := sim.snapshot()
	var landing := Roads.landing(edge, sim.state.robot.pos, sim.state.robot.radius, true)
	var too_heavy := sim._change_level(5, landing)
	_check("合法过界的容量拒绝不提前换代或清掉导航", landing.is_finite() and too_heavy.code == &"landing_blocked"
			and exact == sim.snapshot() and is_same(water.get("_surface"), ref) and water._navigation == nav
			and water._dock_grid == dock_grid and not water._paths.is_empty())
	sim.state.cargo.clear()
	var intact: Dictionary = sim._regions["5"]
	sim._regions["5"] = {"map_id": "wrong"}
	_check("损坏的已访区域记录不提前接管水路", not sim._change_level(5, landing).ok and water._navigation == nav
			and is_same(water.get("_surface"), ref) and water._dock_grid == dock_grid and not water._paths.is_empty())
	sim._regions["5"] = intact
	var ok: bool = sim._change_level(5, landing).ok
	_check("成功后才换代、清除局部路径，旧视图仍可首次读取原图", ok and water._navigation == null
			and water._paths.is_empty() and water._dock_grid == null and hash(view._terrain_rows) == 3447987579
			and water.get("_surface") != null and not water.get("_surface")._exposed)
	view.free()

func _identity() -> void:
	var water := WorldState.Water.new()
	var cfg := ConfigLoader.load_level_config(11, 790)
	water.bind_map(cfg)
	var src = water.get("_surface")
	if _check("重试四次后的程序区启用定长边带", cfg.seed == 933259215 and cfg.generator_attempt == 4
			and src != null and src._raw == cfg.terrain_rows and src._bands.size() == 1180):
		var line: String = src.line(26)
		var page: Array = src.page(Vector2i(1, 3))
		page.clear()
		_check("取页副本不能反写，越界拒绝不回绕", src.page(Vector2i(1, 3))[2] == line.substr(8, 8)
				and src.page(Vector2i(-1, 0)).is_empty() and src.page(Vector2i(8, 0)).is_empty()
				and src.page(Vector2i(536870912, 0)).is_empty() and not src._exposed)
		cfg.terrain_rows.fill("w".repeat(64))
		_check("原输入数组替换不改变已绑定来源", src.line(26) == line)
		var legacy := water.rows
		legacy.clear()
		_check("兼容数组即使清空也不自动再生", water.rows.is_empty() and is_same(legacy, water.rows))
	cfg = ConfigLoader.load_level_config(11, 790)
	var good := true
	for field in ["terrain_rows", "blocked_cells", "robot_pos", "wastes", "facilities", "generator_fallback", "generator_attempt", "generator_version"]:
		var forged := cfg.duplicate(true)
		match field:
			"terrain_rows": forged.terrain_rows[26][8] = "w"
			"blocked_cells": forged.blocked_cells.append([9, 28])
			"robot_pos": forged.robot_pos += Vector2.RIGHT
			"wastes": forged.wastes.pop_back()
			"facilities": forged.facilities[0].pos += Vector2.DOWN
			"generator_fallback": forged.generator_fallback = true
			"generator_attempt": forged.generator_attempt -= 1
			"generator_version": forged.generator_version = float(cfg.generator_version)
		water.bind_map(forged)
		good = good and water.get("_surface") == null and water.rows.size() == 64
	_check("改写原图、保护点、阻挡、重试或保底走原整行", good)
	var missing := Vector3i(91571, 2, 6)
	var cold := ConfigLoader._build_level_config(6, missing.x)
	water.bind_map(cold)
	_check("未缓存来源只走旧路，不加载或插入热图", water.get("_surface") == null and water.rows.size() == 64
			and not ConfigLoader._levels.has(missing))
	water.bind_map(ConfigLoader.load_level_config(0, 790))
	_check("首岸仍用原行与真实西水", water.get("_surface") == null and water.rows.size() == 64
			and water.active and water.tiles.size() > 0)


func _run() -> void:
	_cross_surface()
	_ledger()
	_identity()
	game.queue_free()
	await process_frame
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
