extends TextureButton

const PURCHASE = preload("res://scenes/art_review/market_purchase_preview.gd")

@onready var _market: PURCHASE = $"../MarketPurchase"


func _ready() -> void:
	pressed.connect(_market.open_shop.bind(0))
