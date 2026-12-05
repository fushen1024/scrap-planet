extends ColorRect

const CATALOG = preload("res://scenes/art_review/world_asset_catalog_data.gd")
const CARD_COUNT := 8
const WIND_TEXTURE := "industry/wind_turbine_base"
const PORTRAITS := [
	preload("res://assets/trade/salvage_union_portrait.png"),
	preload("res://assets/trade/growers_guild_portrait.png"),
	preload("res://assets/trade/mechanical_workshop_portrait.png"),
]
const MERCHANTS := [
	preload("res://assets/trade/salvage_union_merchant.png"),
	preload("res://assets/trade/growers_guild_merchant.png"),
	preload("res://assets/trade/mechanical_workshop_merchant.png"),
]
const SHIPS := [
	preload("res://assets/trade/salvage_freighter.png"),
	preload("res://assets/trade/greenhouse_courier.png"),
]
const OFFERS := [
	preload("res://assets/materials/precision_rotor.png"),
	preload("res://assets/flora/copper_pine_pack.png"),
]
const GROUPS := ["货运同盟", "园艺商会", "机械工坊"]
const ROLES := ["货运采购代表", "园艺采购代表", "零件和重型设备商人"]
const TRADE_SAMPLES := ["交易样例 · 精密转子", "货架样品 · 铜枝松种"]
const IDENTITY := ["护目镜、工装与通讯天线", "植材徽记与绿篷防护衣"]
const PORTRAIT_BACKGROUNDS := [Color("#5d564e"), Color("#395e54"), Color("#3f555f")]
const WORKSHOP := 2

var _selection: Dictionary = {}

@onready var _merchants: Control = $ArtTabs/MerchantSamples
@onready var _buildings: Control = $ArtTabs/BuildingSamples
@onready var _equipment: Control = $ArtTabs/EquipmentSamples


func _ready() -> void:
	for index in GROUPS.size():
		_merchants.get_node("Merchant%d" % index).pressed.connect(_select_merchant.bind(index))
	_select_merchant(0)
	_bind_grid(_buildings, CATALOG.BUILDINGS)
	_bind_grid(_equipment, CATALOG.EQUIPMENT)
	_buildings.get_node("OpenFacilities").pressed.connect(_open_facilities)


func _open_facilities() -> void:
	get_tree().change_scene_to_file("res://scenes/art_review/facility_art_review.tscn")


func _select_merchant(index: int) -> void:
	for choice in GROUPS.size():
		_merchants.get_node("Merchant%d" % choice).set_pressed_no_signal(choice == index)
	_merchants.get_node("Portrait").texture = PORTRAITS[index]
	_merchants.get_node("MerchantBody").texture = MERCHANTS[index]
	_merchants.get_node("MerchantName").text = GROUPS[index]
	_merchants.get_node("MerchantRole").text = ROLES[index]
	_merchants.get_node("PortraitBacking").color = PORTRAIT_BACKGROUNDS[index]
	var workshop := index == WORKSHOP
	_merchants.get_node("Ship").visible = not workshop
	_merchants.get_node("WorkshopPress").visible = workshop
	_merchants.get_node("WorkshopMerchandise").visible = workshop
	_merchants.get_node("OfferIcon").visible = not workshop
	_merchants.get_node("Offer").visible = not workshop
	_merchants.get_node("IdentityHint").visible = not workshop
	_merchants.get_node("MerchantState").text = "工坊装卸坪" if workshop else "停泊坪 · 靠港"
	if not workshop:
		_merchants.get_node("Ship").texture = SHIPS[index]
		_merchants.get_node("OfferIcon").texture = OFFERS[index]
		_merchants.get_node("Offer").text = TRADE_SAMPLES[index]
		_merchants.get_node("IdentityHint").text = IDENTITY[index]


func _bind_grid(page: Control, groups: Array) -> void:
	for index in groups.size():
		page.get_node("Category%d" % index).pressed.connect(_select_group.bind(page, groups, index))
	for index in CARD_COUNT:
		page.get_node("Item%d" % index).pressed.connect(_select_item.bind(page, index))
	_select_group(page, groups, 0)


func _select_group(page: Control, groups: Array, selected: int) -> void:
	var entries: Array = groups[selected]
	_selection[page] = entries
	for index in groups.size():
		page.get_node("Category%d" % index).set_pressed_no_signal(index == selected)
	for index in CARD_COUNT:
		var button: Button = page.get_node("Item%d" % index)
		var thumbnail: TextureRect = page.get_node("Thumb%d" % index)
		var label: Label = page.get_node("ItemName%d" % index)
		var rotor: TextureRect = page.get_node("Rotor%d" % index)
		var present := index < entries.size()
		button.visible = present
		thumbnail.visible = present
		label.visible = present
		if present:
			var item: Array = entries[index]
			thumbnail.texture = load("res://assets/%s.png" % item[1]) as Texture2D
			label.text = item[2]
		_place_rotor(thumbnail, rotor, present and entries[index][1] == WIND_TEXTURE)
	_select_item(page, 0)


func _select_item(page: Control, index: int) -> void:
	var item: Array = _selection[page][index]
	var thumb: TextureRect = page.get_node("Thumb%d" % index)
	var detail: TextureRect = page.get_node("DetailSprite")
	var native_size := thumb.texture.get_size()
	detail.texture = thumb.texture
	page.get_node("DetailName").text = item[0]
	page.get_node("DetailCue").text = item[3]
	page.get_node("DetailSize").text = "%d × %d px" % [int(native_size.x), int(native_size.y)]
	_place_rotor(detail, page.get_node("DetailRotor"), item[1] == WIND_TEXTURE)
	for choice in CARD_COUNT:
		page.get_node("Item%d" % choice).set_pressed_no_signal(choice == index)


func _place_rotor(tower: TextureRect, rotor: TextureRect, show_rotor: bool) -> void:
	rotor.visible = show_rotor
	if not show_rotor:
		return
	var ratio := tower.size / tower.texture.get_size()
	var scale := minf(ratio.x, ratio.y)
	rotor.size = (rotor.texture.get_size() * scale).round()
	rotor.position = (tower.get_rect().get_center() + Vector2(0, -10.5) * scale - rotor.size / 2.0).round()
