extends Control

const DATA = preload("res://scenes/art_review/field_art_data.gd")
const PLANTING = preload("res://scenes/art_review/seed_planting_preview.gd")
const COIN := preload("res://assets/trade/star_coin.png")
const SELLERS := ["星际商城", "园艺商会"]
const CATEGORIES := ["种子种苗", "装备", "图纸"]
const EQUIPMENT := [
	["货舱模块", "modules/cargo_module", 90, 3],
	["播种器", "equipment/seed_spreader", 42, 3],
	["净水浮筒", "equipment/water_filter_float", 64, 2],
]
const BLUEPRINTS := [
	["自动采集机图纸", "ui/automation_blueprint", 35, 1],
	["河岸采收机图纸", "ui/automation_blueprint", 50, 1],
]
const BG := Color("#293642")
const PANEL := Color("#324853")
const EDGE := Color("#678084")
const INK := Color("#f1e5c4")
const MUTED := Color("#bbcbc9")
const MINT := Color("#9bd4bc")
const AMBER := Color("#f0bf79")

var _seller := 0
var _balance := 120
var _quantity := 1
var _category := 0
var _offer: Array = []
var _offers: Array = []
var _spent_stock: Dictionary = {}
var _art: Texture2D
var _message := ""
var _confirming := false
var _delivery_tween: Tween

@onready var _seller_choice: OptionButton = $Seller
@onready var _category_choice: OptionButton = $Category
@onready var _product_choice: OptionButton = $Product
@onready var _buy: Button = $Buy
@onready var _decrement: Button = $Decrement
@onready var _increment: Button = $Increment
@onready var _confirm: Button = $Confirm
@onready var _back: Button = $Back
@onready var _backpack: Button = $Backpack
@onready var _delivery_seed: TextureRect = $DeliverySeed
@onready var _planting: PLANTING = $Planting


func _ready() -> void:
	for text in SELLERS:
		_seller_choice.add_item(text)
	_seller_choice.item_selected.connect(_select_seller)
	_category_choice.item_selected.connect(_select_category)
	_product_choice.item_selected.connect(_select_offer)
	_increment.pressed.connect(_change_quantity.bind(1))
	_decrement.pressed.connect(_change_quantity.bind(-1))
	_buy.pressed.connect(_set_confirming.bind(true))
	_confirm.pressed.connect(_preview_delivery)
	_back.pressed.connect(_set_confirming.bind(false))
	_backpack.pressed.connect(_planting.open_backpack)
	_planting.backpack_changed.connect(_show_backpack_count)
	_planting.visibility_changed.connect(_show_market_controls)
	$Close.pressed.connect(_close_shop)
	_select_seller(0)
	_set_confirming(false)


func open_shop(seller: int = 0, seed_key: String = "") -> void:
	_stop_delivery()
	_planting.reset()
	_backpack.disabled = true
	_balance = 120
	_spent_stock.clear()
	_select_seller(seller)
	if not seed_key.is_empty():
		var requested := DATA.seed_path(seed_key, "pack")
		for index in _offers.size():
			if _offers[index][1] == requested:
				_select_offer(index)
				break
	_set_confirming(false)
	show()


func _close_shop() -> void:
	_stop_delivery()
	hide()


func _select_seller(seller: int) -> void:
	_seller = seller
	_seller_choice.select(seller)
	_category_choice.clear()
	var available := CATEGORIES if seller == 0 else CATEGORIES.slice(0, 1)
	for category in available:
		_category_choice.add_item(category)
	_select_category(0)


func _select_category(category: int) -> void:
	_category = category
	_category_choice.select(category)
	match _category:
		1:
			_offers = EQUIPMENT
		2:
			_offers = BLUEPRINTS
		_:
			_offers = []
			var entries := DATA.MALL_SEEDS if _seller == 0 else DATA.GROWER_SEEDS
			for entry_index in entries:
				var seed: Array = DATA.SEEDS[entry_index]
				var stock := 1 if entry_index == 8 else 3
				_offers.append([seed[0], DATA.seed_path(seed[1], "pack"), seed[3], stock, entry_index])
	_product_choice.clear()
	for offer: Array in _offers:
		_product_choice.add_item(offer[0])
	_select_offer(0)


func _select_offer(index: int) -> void:
	_product_choice.select(index)
	_offer = _offers[index]
	_art = DATA.texture(_offer[1])
	_quantity = 1
	_message = ""
	_refresh()


func _change_quantity(delta: int) -> void:
	_quantity = clampi(_quantity + delta, 1, 5)
	_message = ""
	_refresh()


func _set_confirming(confirming: bool) -> void:
	_confirming = confirming
	_show_market_controls()
	_refresh()


func _show_market_controls() -> void:
	var market_visible := not _planting.visible
	var browsing := market_visible and not _confirming
	$Close.visible = market_visible
	for control: Control in [_backpack, _seller_choice, _category_choice,
			_product_choice, _buy, _decrement, _increment]:
		control.visible = browsing
	_confirm.visible = market_visible and _confirming
	_back.visible = _confirm.visible


func _preview_delivery() -> void:
	if not _confirming or _buy.disabled:
		return
	_balance -= _offer[2] * _quantity
	_spent_stock[_stock_key()] = int(_spent_stock.get(_stock_key(), 0)) + _quantity
	if _category == 0:
		_planting.receive_seed(_offer[4], _quantity)
		_backpack.disabled = false
		_message = "已放入背包 ×%d" % _quantity
		_show_delivery()
	else:
		_message = "已购入样品 ×%d" % _quantity
	_quantity = 1
	_set_confirming(false)


func _show_backpack_count(total: int) -> void:
	_backpack.text = "背包 %d" % total


func _show_delivery() -> void:
	_stop_delivery()
	_delivery_seed.texture = _art
	_move_delivery(0.0)
	_delivery_seed.show()
	_delivery_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_delivery_tween.tween_method(_move_delivery, 0.0, 1.0, 0.64)
	_delivery_tween.finished.connect(_delivery_seed.hide)


func _move_delivery(progress: float) -> void:
	var point := Vector2(65, 82).lerp(Vector2(199, 17), progress)
	point.y -= sin(progress * PI) * 23.0
	_delivery_seed.position = (point - Vector2(12, 12)).round()
	_delivery_seed.modulate.a = 1.0 - smoothstep(0.78, 1.0, progress)


func _stop_delivery() -> void:
	if _delivery_tween:
		_delivery_tween.kill()
	_delivery_seed.hide()


func _stock_key() -> String:
	return "%d/%s" % [_seller, _offer[0]]


func _stock() -> int:
	return int(_offer[3]) - int(_spent_stock.get(_stock_key(), 0))


func _refresh() -> void:
	var cost: int = _offer[2] * _quantity
	_decrement.disabled = _quantity <= 1
	_increment.disabled = _quantity >= 5
	_buy.disabled = _quantity > _stock() or cost > _balance
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(6, 6, 308, 158), EDGE, false)
	if _offer.is_empty():
		return
	var title := "确认购买" if _confirming else "%s · 购买" % SELLERS[_seller]
	_caption(Vector2(14, 21), title, 12)
	draw_rect(Rect2(14, 28, 290, 1), EDGE)
	if _confirming:
		_draw_confirmation()
		return
	_draw_offer()


func _draw_offer() -> void:
	draw_rect(Rect2(14, 59, 109, 74), PANEL)
	draw_rect(Rect2(131, 59, 173, 74), PANEL)
	_draw_art(Vector2(67, 88))
	_caption(Vector2(22, 123), _offer[0], 10)
	_caption(Vector2(140, 75), "单价 %d   库存 %d" % [_offer[2], _stock()], 9, MUTED)
	_caption(Vector2(140, 97), "数量", 9)
	_caption(Vector2(240, 98), str(_quantity), 10, MINT)
	draw_texture(COIN, Vector2(140, 109))
	_caption(Vector2(161, 121), "余额 %d" % _balance, 9)
	_caption(Vector2(236, 121), "合计 %d" % (_offer[2] * _quantity), 9, AMBER)
	var note := _message
	if note.is_empty():
		if _quantity > _stock():
			note = "示例库存不足"
		elif _offer[2] * _quantity > _balance:
			note = "示例余额不足"
		else:
			note = "价格与库存为演示数据"
	_caption(Vector2(15, 151), note, 9, MUTED if _message.is_empty() else MINT)


func _draw_confirmation() -> void:
	var cost: int = _offer[2] * _quantity
	draw_rect(Rect2(14, 38, 290, 88), PANEL)
	_draw_art(Vector2(65, 82))
	_caption(Vector2(107, 62), "%s ×%d" % [_offer[0], _quantity], 12)
	_caption(Vector2(107, 84), "%s   支出 %d 星际币" % [SELLERS[_seller], cost], 9, AMBER)
	_caption(Vector2(107, 105), "示例余额 %d → %d" % [_balance, _balance - cost], 9, MUTED)


func _draw_art(center: Vector2) -> void:
	var pixels := _art.get_size()
	var scale := maxf(1, floorf(minf(86 / pixels.x, 51 / pixels.y)))
	var dimensions := pixels * scale
	draw_texture_rect(_art, Rect2((center - dimensions / 2.0).floor(), dimensions), false)


func _caption(point: Vector2, message: String, font_size: int, color: Color = INK) -> void:
	draw_string(get_theme_default_font(), point, message, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, color)
