extends SceneTree

## G07 选址及路价，真实地图和隔离的遮挡边界，不读写玩家存档。
const FILE := "res://core/refinery_sites.gd"
const Cost := preload("res://data/automation_rules.gd")
const Base := preload("res://core/base_construction.gd")
const EXPECTED := 35
var passed := 0
var failed := 0
var sites
var sim: Simulation


func _check(label: String, ok: bool) -> bool:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)
	return ok


func _init() -> void:
	SaveManager.use_test_directory()
	if _check("再生加工站选址脚本存在", ResourceLoader.exists(FILE)):
		sites = load(FILE)
		_geometry()
		_routes()
		_catalog()
		_mutual()
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0 or passed != EXPECTED))


func _new(level_id := 1, seed_value := 38157) -> void:
	sim = Simulation.new()
	sim.setup(ConfigLoader.load_level_config(level_id - 1, seed_value))


func _first(base_too := false) -> Vector2:
	for y in range(6, 60):
		for x in range(4, 60):
			var pos := Vector2(x + 0.5, y + 0.5)
			if not sites.validate(sim.state, sim.map, pos):
				continue
			if not base_too or Base.validate_site(sim.state, sim.map, pos):
				return pos
	return Vector2.INF


func _geometry() -> void:
	_new()
	var w := sim.state
	var grid: TestMap = sites.terrain(w)
	var p := _first()
	if not _check("实际地面存在合法点，复原前后陆地相同", p.is_finite() and grid._blocked == sim.map._blocked
			and sites.validate(w, grid, p, false)):
		return
	print("01 示例下中格心：", p)
	var dock := p + Vector2.DOWN
	var box := Rect2(p - Vector2(1.5, 2.5), Vector2(3, 3))
	_check("3×3含下中格，取货口紧邻南侧", sites.footprint(p) == box and sites.port(p) == dock
		and not box.has_point(dock))
	var invalid := true
	for candidate in [Vector2(-1.5, 12.5), Vector2.ZERO, Vector2(22.5, 1.5), Vector2(62.5, 33.5),
			Vector2(31.5, 62.5), Vector2.INF, Vector2(NAN, 4), p + Vector2(0.001, 0), w.water.SHORE]:
		invalid = invalid and not sites.validate(w, grid, candidate)
	_check("拒绝水域、非格心、非有限值与跨区边界", invalid)
	var all_cells := true
	for i in 10:
		var cell := Vector2i(box.position) + Vector2i(i % 3, floori(i / 3.0)) if i < 9 else Vector2i(dock)
		grid._blocked["%d:%d" % [cell.x, cell.y]] = true
		all_cells = all_cells and not sites.validate(w, grid, p)
		grid._blocked.erase("%d:%d" % [cell.x, cell.y])
		var old: String = w.water.rows[cell.y][cell.x]
		w.water.rows[cell.y][cell.x] = "w"
		all_cells = all_cells and not sites.validate(w, grid, p, false)
		w.water.rows[cell.y][cell.x] = old
	_check("逐格复核九格和取货口，装备不能放宽水地", all_cells)
	w.water.open_land[Vector2i(dock) + Vector2i.DOWN] = true
	_check("额外保护跨区登陆邻格", not sites.validate(w, grid, p))
	w.water.open_land.erase(Vector2i(dock) + Vector2i.DOWN)
	var base: Vector2 = w.facilities.values()[0].pos
	var overlap := true
	for offset in [Vector2.ZERO, Vector2.RIGHT * 3, Vector2(4, -2), Vector2(0, 2)]:
		overlap = overlap and not sites.validate(w, grid, base + offset)
	_check("旧厂、闸口、附属台和返航点不覆盖", overlap)
	w.site_features.append({"x": p.x, "y": p.y, "sprite": "landmarks/abandoned_hoist.png"})
	_check("不得压住地标", not sites.validate(w, grid, p, false))
	w.site_features.pop_back()
	var origin: Vector2 = w.robot.pos
	w.robot.pos = dock
	_check("在场玩家仅影响当下建设，不使之后读档损坏", not sites.validate(w, grid, p)
		and sites.validate(w, grid, p, false))
	w.robot.pos = origin
	w.add_device("dev_1", p, 4)
	_check("机队站位也不应阻止原址读档", not sites.validate(w, grid, p)
		and sites.validate(w, grid, p, false))
	w.devices.clear()
	w.add_pickup("grab", "boost", p + Vector2.UP, 300)
	_check("新建时避开地面掉落物", not sites.validate(w, grid, p) and sites.validate(w, grid, p, false))
	w.pickups.clear()
	_check("临时占用解除即可落位", sites.validate(w, grid, p))


func _routes() -> void:
	_new()
	var w := sim.state
	var pos := _first()
	var loc := Vector2(4.5, 28.5)
	w.add_materials(Cost.DEPOT_COST)
	if not _check("原仓库建立成功", w.logistics.build(w, sim.map, loc) == &""):
		return
	var before := sim.snapshot()
	var q: Dictionary = sites.route(w, sim.map, pos, 0)
	if not _check("原仓独立口报价有实际路径，长度按边数计", not q.is_empty() and q.index == 0
			and q.from == pos + Vector2.DOWN and q.to == loc and q.path[0] == q.from
			and q.path.back() == loc and q.length == q.path.size() - 1):
		return
	var good := true
	for i in range(1, q.path.size()):
		good = good and q.path[i].distance_to(q.path[i - 1]) == 1 and sim.map.can_stand(q.path[i], 0.4)
	_check("全程四邻可行，按真实格数计价和时长", good and q.price == Cost.PRICE_PER_CELL * q.length
		and q.ticks == Cost.TICKS_PER_CELL * q.length)
	_check("相同起终点、同费、同路，取消不扣款", q == sites.route(w, sim.map, pos, 0) and before == sim.snapshot())
	q.path.clear()
	_check("篡改路径不影响下一次询价", sites.route(w, sim.map, pos, 0).path.size() > 1)
	_check("不存在的仓号无报价", sites.route(w, sim.map, pos, -1).is_empty()
		and sites.route(w, sim.map, pos, 1).is_empty())
	var blocked: TestMap = sites.terrain(w)
	for dir in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		var neighbor: Vector2i = Vector2i(loc) + dir
		blocked._blocked["%d:%d" % [neighbor.x, neighbor.y]] = true
	_check("端口不可达无报价", sites.route(w, blocked, pos, 0).is_empty())


func _catalog() -> void:
	for seed_value in [38157, 2024]:
		var legal := 0
		var offered := 0
		for i in range(1, 21):
			_new(i, seed_value)
			var pos := _first()
			if sim.query({"kind": "refinery"}).get("supported", false):
				offered += 1
			if pos.is_finite() and sites.validate(sim.state, sites.terrain(sim.state), pos, false):
				legal += 1
			else:
				print("无合法点：", i, " / ", seed_value)
		_check("实际20区有合法选址并可静态恢复，种子 %d" % seed_value, legal == 20)
		_check("所有生成区与固定图均开放真实建设视图，种子 %d" % seed_value, offered == 20)


func _mutual() -> void:
	_new()
	var w := sim.state
	if not _check("主世界具备独立的再生站账", w.get("refineries") != null):
		return
	var current := _first(true)
	var depot := Vector2(4.5, 28.5)
	var move_to := Vector2(4.5, 31.5)
	var output: Vector2 = sites.port(current)
	w.add_materials({"metal": 30, "plastic": 20})
	if not _check("选取施工前两类建筑均能使用的真实地块", current.is_finite()
			and w.logistics.build(w, sim.map, depot) == &"" and sites.validate(w, sim.map, current)):
		return
	var old_move := Base.quote(w, sim.map, current)
	var store_move := w.logistics.relocation(w, sim.map, 0, current)
	var free_move := w.logistics.relocation(w, sim.map, 0, move_to)
	if not _check("确认普通场仓的旧迁址和出货口建仓报价有效", not old_move.is_empty()
			and not store_move.is_empty() and not free_move.is_empty() and not w.logistics.preview(w, sim.map, output).is_empty()):
		return
	# 隔离准备已发现的套件与线费；选址、覆位、绑定和断线使用实际交易。
	w.industry.coins = 500
	w.industry.discovered["factory_kit"] = true
	w.industry.products["factory_kit/2"] = 1
	var build := sim.query({"kind": "refinery_build_quote", "position": current, "kit": "factory_kit/2"})
	if not _check("真实落位，避免用伪造台账代替互斥事实", not build.is_empty()
			and sim.submit({"type": "build_refinery", "payload": build}).ok
			and not w.industry.products.has("factory_kit/2") and sim.query({"kind": "refinery"}).position == current):
		return
	var before := w.materials.duplicate()
	var wallet := w.industry.coins
	var origin: Vector2 = w.facilities.values()[0].pos
	_check("反向互斥：旧场不能搬进新站，确认旧报价也无效", Base.quote(w, sim.map, current).is_empty()
		and Base.move_facility(w, sim.map, old_move) != &"" and w.facilities.values()[0].pos == origin)
	_check("反向互斥：原仓不能迁入新站", w.logistics.relocation(w, sim.map, 0, current).is_empty()
		and w.logistics.move_depot(w, sim.map, store_move) != &"" and w.logistics.depots[0].pos == depot)
	_check("反向互斥：取货口不能建仓，不误扣材料", w.logistics.build(w, sim.map, output) != &""
		and w.materials == before and w.industry.coins == wallet)
	_check("无绑定的原仓仍可迁到合法位置", not w.logistics.relocation(w, sim.map, 0, move_to).is_empty())
	var cable := sim.query({"kind": "refinery_route", "index": 0})
	if not _check("专线按实际路径扣费，不改原仓接入", not cable.is_empty()
			and sim.submit({"type": "connect_refinery", "payload": cable}).ok
			and w.industry.coins == wallet - cable.price and not w.logistics.depots[0].connected):
		return
	_check("已接再生站的仓即使空载也不能迁", w.logistics.relocation(w, sim.map, 0, move_to).is_empty()
		and w.logistics.move_depot(w, sim.map, free_move) != &"" and w.logistics.depots[0].pos == depot)
	var disconnect: Dictionary = sim.query({"kind": "refinery"}).disconnect_quote
	_check("真实空线确认断开，不退原线路费用", not disconnect.is_empty()
		and sim.submit({"type": "disconnect_refinery", "payload": disconnect}).ok
		and w.industry.coins == wallet - cable.price)
	_check("空线断开后普通仓可独立迁移", w.logistics.move_depot(w, sim.map, free_move) == &""
		and w.logistics.depots[0].pos == move_to)
