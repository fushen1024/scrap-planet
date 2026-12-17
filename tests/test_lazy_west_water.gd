extends SceneTree

## 04.1 / 04.2：以 9fe1834 原始 Water.generate 的输出为准，不用新版两条路径互相背书。
const Water := preload("res://systems/world/waterways.gd")
const Planet := preload("res://systems/eco/planet_recovery.gd")
const Pages := Water.WestPages
const GOLDEN := {
	0: "074582ebc87ad57e934653fa121115df90eb2d346091bac64ee33574a8bfd9f8",
	2024: "b3374f519c4e4a81afd2094c61e6ff04c762aea59e86bc1b8bd33ae8d3206849",
	38157: "950b419d75da3cbfe379c39a7f12439fa4d63dd3fb0ab7452e8acc6a91162f16",
	2147483647: "cdd5d14d1e9172af397e18f9c25e580b74d0b8ccd85f69bace4952c594094cbb",
}
var passed := 0
var failed := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		passed += 1
		print("  [PASS] ", label)
	else:
		failed += 1
		print("  [FAIL] ", label)


## 整张 49×64 深度字节、湖心、实体顺序、内外 ID、品类与两个浮点坐标。
func _signature(lake_x: int, tiles: PackedByteArray, finds: Dictionary) -> String:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	# 旧签名的 ROCK 合并了内陆干岸和浅滩。这是唯一历史兼容投影；
	# SURFACE、DEEP、REEF、外圈与实体字节均直接进入原冻结摘要。
	var historical := tiles.duplicate()
	for i in historical.size():
		if historical[i] in [Water.LAND, Water.SHOAL]:
			historical[i] = Water.ROCK
	sha.update(historical)
	sha.update(str(lake_x).to_utf8_buffer())
	for id in finds:
		var row: Dictionary = finds[id]
		sha.update(("|%s|%s|%s|" % [id, row.id, row.item_id]).to_utf8_buffer())
		sha.update(PackedFloat32Array([row.position.x, row.position.y]).to_byte_array())
	return sha.finish().hex_encode()


func _catalog() -> void:
	var planet := Planet.new()
	var ok := planet.setup(2024)
	var water := Water.new()
	water.generate(2024)
	var expected := {}
	var keys := {}
	for id in water.finds:
		var cell := Vector2i(water.finds[id].position.floor())
		keys[Vector2i((-cell.x) >> 3, cell.y >> 3)] = true
		expected[id] = water.tiles[cell.y * (Water.WIDTH + 1) - cell.x]
	_check("正式冷目录面积不重计第 0 列，逐件深度等于旧图", ok and planet._area == 84992
			and planet._water_ids == expected and expected.size() == 23)
	var count := planet._west_page_count
	print("CHUNKS cold seed=2024 pages=", count, " native=", expected.size())
	_check("正式目录只展开 23 个原生点所在的 13–14 页", count == keys.size() and count in [13, 14])
	_check("原生件目录保留顺序和水深", planet._water_ids.keys() == expected.keys()
			and planet._water_ids.values() == expected.values())
	_check("重复 setup 失败时不破坏原清单", not planet.setup(0) and planet._water_ids == expected
			and planet._west_page_count == count)


func _pages(source: Pages, n: int, old: Dictionary) -> void:
	var prefix := "%d " % n
	_check(prefix + "空源、闭合西界与越界不生成水深页", source.page_count() == 0
			and source.depth(Vector2i(-48, 26)) == Water.ROCK and source.depth(Vector2i(1, 26)) == Water.ROCK
			and source.depth(Vector2i(-49, 31)) == Water.ROCK and source.depth(Vector2i(-5, -1)) == Water.ROCK
			and source.depth(Vector2i(-9, 64)) == Water.ROCK and source.page_count() == 0)
	var keys := {}
	var same: bool = source.finds.size() == 23
	for id in source.finds:
		var cell := Vector2i(source.finds[id].position.floor())
		keys[Vector2i((-cell.x) >> 3, cell.y >> 3)] = true
		var depth: int = source.depth(cell)
		same = same and depth == old[id] and depth == source.depth(cell) and source.page_count() == keys.size()
	print("CHUNKS seed=", n, " pages=", keys.size(), " tile_bytes=", keys.size() * 64)
	_check(prefix + "逐件寻址与重复读取不多建页面", same and keys.size() in [13, 14])

	# 977 与 49×64 互素；按乱序遍历守卫、河口与整张图，每格一次。
	var copied := PackedByteArray()
	copied.resize(49 * 64)
	for k in copied.size():
		var i := (k * 977 + 1025) % copied.size()
		copied[i] = source.depth(Vector2i(-(i % 49), i / 49))
	_check(prefix + "乱序完整展开与原始字节、坐标和顺序一致", source.page_count() == 48
			and _signature(source.lake_x, copied, source.finds) == GOLDEN[n])


## 新岸分类独立核对，不能由上面的历史投影代替。
func _bank_contract(water: RefCounted, n: int) -> void:
	var dry := 0
	var shallows := 0
	var rocks := 0
	var valid := true
	for y in Pages.HEIGHT:
		for x in range(-Pages.WIDTH, 1):
			var code: int = water.terrain(Vector2i(x, y))
			if x == -Pages.WIDTH or y == 0 or y == Pages.HEIGHT - 1:
				valid = valid and code == Water.ROCK
			match code:
				Water.LAND: dry += 1
				Water.SHOAL: shallows += 1
				Water.REEF: rocks += 1
	_check("%d 岸、可涉浅滩、真礁与外圈没有合并" % n, valid and dry > 0 and shallows > 0 and rocks > 0
			and Pages.can_cross(Water.LAND, false) and Pages.can_cross(Water.SHOAL, false)
			and not Pages.can_cross(Water.SURFACE, false) and Pages.can_cross(Water.DEEP, true)
			and not Pages.can_cross(Water.REEF, true) and not Pages.can_cross(Water.ROCK, true))


func _init() -> void:
	SaveManager.use_test_directory()
	_catalog()
	var water := Water.new()
	var first: Pages
	for n in GOLDEN:
		water.active = true
		water.generate(n)
		_bank_contract(water, n)
		_check("%d 活动图完整旧版摘要" % n, water.tiles.size() == 3136 and water.finds.size() == 23
				and _signature(water.lake_x, water.tiles, water.finds) == GOLDEN[n])
		var old := {}
		for id in water.finds:
			var p := Vector2i(water.finds[id].position.floor())
			old[id] = water.tiles[p.y * 49 - p.x]
		var source := Pages.new(n)
		if first == null:
			first = source
		_pages(source, n, old)
		# 活动图必须仍可独立改动，不能污染下个种子、已读页或先前源。
		water.tiles.fill(Water.REEF)
		water.finds.clear()
	var copied := PackedByteArray()
	first.write_full(copied)
	_check("跨种复用及活动区改动不串页", _signature(first.lake_x, copied, first.finds) == GOLDEN[0])
	print("通过 %d 项，失败 %d 项" % [passed, failed])
	quit(int(failed > 0))
