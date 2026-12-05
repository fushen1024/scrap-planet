extends ColorRect

const MINT := Color("#93dac3")
const AMBER := Color("#edb467")
const WARN := Color("#eb9b78")
const MUTED := Color("#b5c4c6")
const PURCHASE = preload("res://scenes/art_review/market_purchase_preview.gd")
const TRADE_ART := preload("res://scenes/art_review/trade_handoff_art_review.tscn")
const QUALITY_SAMPLES := [[58, 28, 10, 3, 1], [31, 34, 22, 10, 3]]
const POWER_COLORS := [MINT, AMBER, WARN, MUTED]
const POWER_STATES := ["供电充足", "供电不足", "零供给", "无生产负载"]
const POWER_READINGS := ["供给 120 / 需求 96", "供给 48 / 需求 96", "供给 0 / 需求 96", "供给 120 / 需求 0"]
const POWER_EFFICIENCIES := ["生产效率 100%", "生产效率 50%", "生产效率 0%", "生产效率 —"]
const POWER_FILL := [91.0, 45.0, 0.0, 0.0]
const ROTOR_SPEED := [1.35, 0.52, 0.0, 1.05]
const SHIPS := [
	preload("res://assets/trade/salvage_freighter.png"),
	preload("res://assets/trade/greenhouse_courier.png"),
]
const MERCHANT_BADGES := [
	preload("res://assets/trade/salvage_union_badge.png"),
	preload("res://assets/trade/growers_guild_badge.png"),
]
const MERCHANT_PORTRAITS := [
	preload("res://assets/trade/salvage_union_portrait.png"),
	preload("res://assets/trade/growers_guild_portrait.png"),
]
const MERCHANT_SPRITES := [
	preload("res://assets/trade/salvage_union_merchant.png"),
	preload("res://assets/trade/growers_guild_merchant.png"),
]
const OFFER_ICONS := [
	preload("res://assets/materials/precision_rotor.png"),
	preload("res://assets/materials/bio_resin.png"),
]
const OFFER_NAMES := ["精密转子", "生物树脂"]
const OFFER_PRICES := [["24 / 件", "18 / 件"], ["28 / 件", "17 / 件"]]
const ORDER_SAMPLES := ["订单交付  3 / 5", "订单交付  2 / 4"]
const SHIP_AT_PIER := Vector2(40, 30)
const SHIP_DEPARTED := Vector2(168, 4)

var _power_mode := 0
var _merchant := 0
var _docked := true
var _dock_tween: Tween
var _yard_time := 0.0

@onready var _tabs: TabContainer = $ArtTabs
@onready var _chain: Control = $ArtTabs/IndustrialChain
@onready var _materials: Control = $ArtTabs/RenewableMaterials
@onready var _power: Control = $ArtTabs/GlobalPower
@onready var _trade: Control = $ArtTabs/InterstellarTrade
@onready var _power_rotor: Sprite2D = $ArtTabs/GlobalPower/Rotor
@onready var _yard_rotor: Sprite2D = $ArtTabs/IndustrialYard/Rotor
@onready var _yard_crate: TextureRect = $ArtTabs/IndustrialYard/InTransit
@onready var _ship: TextureRect = $ArtTabs/InterstellarTrade/DockStage/DockedShip
@onready var _dock_merchant: TextureRect = $ArtTabs/InterstellarTrade/DockStage/DockMerchant
@onready var _seed_shelf: Button = $ArtTabs/InterstellarTrade/SeedShelf
@onready var _purchase: PURCHASE = $ArtTabs/InterstellarTrade/MarketPurchase


func _ready() -> void:
	_chain.get_node("Standard").pressed.connect(_show_quality.bind(0))
	_chain.get_node("Better").pressed.connect(_show_quality.bind(1))
	_materials.get_node("Plastic").pressed.connect(_show_material.bind(false))
	_materials.get_node("Resin").pressed.connect(_show_material.bind(true))
	for mode in range(POWER_STATES.size()):
		_power.get_node("PowerMode%d" % mode).pressed.connect(_show_power.bind(mode))
	_trade.get_node("Freighter").pressed.connect(_show_merchant.bind(0))
	_trade.get_node("Growers").pressed.connect(_show_merchant.bind(1))
	_trade.get_node("Departure").pressed.connect(_toggle_dock)
	_trade.get_node("Demand").toggled.connect(_show_demand)
	_trade.get_node("TradeArt").pressed.connect(_open_trade_art)
	_seed_shelf.pressed.connect(_purchase.open_shop.bind(1))
	_show_merchant(0)


func _process(delta: float) -> void:
	if _tabs.get_current_tab_control() == _power:
		_power_rotor.rotation += delta * ROTOR_SPEED[_power_mode]
	elif _tabs.get_current_tab_control().name == &"IndustrialYard":
		_yard_rotor.rotation += delta * ROTOR_SPEED[0]
		_yard_time = fposmod(_yard_time + delta, 4.5)
		_yard_crate.position.x = roundf(135.0 + _yard_time * 23.0)


func _open_trade_art() -> void:
	var preview := TRADE_ART.instantiate()
	add_child(preview)
	preview.select_section(_merchant)
	preview.exit_requested.connect(_close_trade_art.bind(preview))
	_tabs.hide()


func _close_trade_art(preview: Control) -> void:
	preview.hide()
	preview.queue_free()
	_tabs.show()


func _show_quality(sample: int) -> void:
	_chain.get_node("Standard").set_pressed_no_signal(sample == 0)
	_chain.get_node("Better").set_pressed_no_signal(sample == 1)
	var chances: Array = QUALITY_SAMPLES[sample]
	for index in chances.size():
		var bar: ColorRect = _chain.get_node("Grade%d" % index)
		var label: Label = _chain.get_node("Chance%d" % index)
		bar.size.x = maxf(1.0, roundf(chances[index] * 34.0 / 60.0))
		label.text = "%d%%" % chances[index]


func _show_material(use_resin: bool) -> void:
	_materials.get_node("Plastic").set_pressed_no_signal(not use_resin)
	_materials.get_node("Resin").set_pressed_no_signal(use_resin)
	_materials.get_node("ChosenInput").text = "树脂 ×9" if use_resin else "塑料 ×6"


func _show_power(mode: int) -> void:
	_power_mode = mode
	var state: Label = _power.get_node("PowerState")
	var fill: ColorRect = _power.get_node("EfficiencyFill")
	state.text = POWER_STATES[mode]
	state.add_theme_color_override("font_color", POWER_COLORS[mode])
	_power.get_node("StateMark").color = POWER_COLORS[mode]
	_power.get_node("DemandValue").text = POWER_READINGS[mode]
	_power.get_node("EfficiencyValue").text = POWER_EFFICIENCIES[mode]
	fill.size.x = POWER_FILL[mode]
	fill.color = POWER_COLORS[mode]
	for index in range(POWER_STATES.size()):
		_power.get_node("PowerMode%d" % index).set_pressed_no_signal(index == mode)
		_power.get_node("Lamp%d" % index).color = POWER_COLORS[mode]


func _show_merchant(merchant: int) -> void:
	_merchant = merchant
	_trade.get_node("Freighter").set_pressed_no_signal(merchant == 0)
	_trade.get_node("Growers").set_pressed_no_signal(merchant == 1)
	_seed_shelf.visible = merchant == 1
	_trade.get_node("MerchantBadge").texture = MERCHANT_BADGES[merchant]
	_trade.get_node("OfferPortrait").texture = MERCHANT_PORTRAITS[merchant]
	_dock_merchant.texture = MERCHANT_SPRITES[merchant]
	_trade.get_node("OfferIcon").texture = OFFER_ICONS[merchant]
	_trade.get_node("OfferPart").text = OFFER_NAMES[merchant]
	_trade.get_node("OrderStatus").text = ORDER_SAMPLES[merchant]
	_ship.texture = SHIPS[merchant]
	if _dock_tween:
		_dock_tween.kill()
	_ship.position = SHIP_AT_PIER
	_docked = true
	_show_dock_status()
	_trade.get_node("Demand").set_pressed_no_signal(false)
	_show_demand(false)


func _toggle_dock() -> void:
	if _dock_tween:
		_dock_tween.kill()
	_docked = not _docked
	_show_dock_status()
	var destination := SHIP_AT_PIER if _docked else SHIP_DEPARTED
	_dock_tween = create_tween().set_trans(Tween.TRANS_CUBIC)
	_dock_tween.tween_property(_ship, "position", destination, 0.8)


func _show_dock_status() -> void:
	var label: Label = _trade.get_node("DockState")
	_dock_merchant.visible = _docked
	label.text = "靠港中" if _docked else "远程报价"
	label.add_theme_color_override("font_color", MINT if _docked else AMBER)
	_trade.get_node("Departure").text = "演示离港" if _docked else "演示靠港"


func _show_demand(low: bool) -> void:
	var offer: Label = _trade.get_node("OfferPrice")
	var sale: Label = _trade.get_node("AutoSaleStatus")
	offer.text = OFFER_PRICES[_merchant][int(low)]
	sale.text = "自动销售  低于最低价" if low else "自动销售  待匹配"
	sale.add_theme_color_override("font_color", WARN if low else MINT)
	_trade.get_node("Demand").text = "还原初始需求" if low else "演示需求回落"
