extends RefCounted

## 常驻商城图纸与商会独立；只展示核心提供的商品和原报价。
var active := false
var pending := {}
var expired := false


func open() -> void:
	close()
	active = true


func close() -> void:
	active = false
	_cancel()


func refresh(offer: Dictionary) -> bool:
	if pending.is_empty() or expired or pending == offer.get("quote", {}):
		return false
	expired = true
	return true


static func _hint(reason: StringName) -> String:
	match reason:
		&"not_discovered": return "先手动试制轴承，再来购买图纸"
		&"already_owned": return "已有同配方图纸，请在图纸库查看"
		&"library_full": return "图纸库已满，请先整理图纸"
		&"insufficient_coins": return "星际币不足"
		&"ok": return "仅购入图纸，不赠产品或材料"
		_: return "当前会话不能购买"


func _cancel() -> void:
	pending = {}
	expired = false


func _review(quote: Dictionary) -> void:
	pending = quote.duplicate(true)
	expired = false


func _submit(panel) -> void:
	var order := pending
	var valid := not expired and not order.is_empty()
	_cancel()
	if valid:
		panel._send("mall_blueprint_buy", order)


func paint(panel) -> String:
	var offer: Dictionary = panel.data.get("mall_blueprint_offer", {})
	if offer.is_empty():
		panel._text(10, 78, 292, "当前会话没有商城图纸报价", panel.DIM, true)
		return "请从有效存档进入"
	var reviewing := not pending.is_empty()
	var item := pending if reviewing else offer
	var recipe: Dictionary = item.recipe
	var price: int = item.price
	panel._icon(panel.PLAN_ICON, 17, 41, 35)
	panel._text(63, 56, 232, "%s · V1" % offer.name, panel.MINT, true)
	panel._text(63, 76, 232, "实际用量：金属 %d / 塑料 %d / 有机 %d" % recipe.amounts, panel.LIGHT, true, 10)
	panel._text(10, 102, 292, "%s %d 币  ·  持有 %d 币" % [
		"确认支付" if reviewing else "售价", price, panel.data.coins], panel.GOLD, true, 10)
	if reviewing:
		panel._button(10, 122, 140, "返回重选" if expired else "取消", _cancel)
		panel._button(160, 122, 141, "报价已失效" if expired else "确认购买",
			_submit.bind(panel), true, not expired)
		return "报价已变化，请返回重选" if expired else "支付后入图纸库，可继续试制"
	var quote: Dictionary = offer.get("quote", {})
	panel._button(160, 122, 141, "核对购买 >", _review.bind(quote), true, not quote.is_empty())
	return _hint(offer.reason)
