extends RefCounted

const MATERIALS := ["metal", "plastic", "organic"]
const NAMES := ["金属", "塑料", "有机"]
const GRADES := ["普通", "优秀", "稀有", "史诗", "传说"]
const BASIC := [0.62, 0.28, 0.08, 0.018, 0.002]
const BOOSTED := [0.08, 0.22, 0.40, 0.24, 0.06]
const MAX_STAGES := 3
const MAX_PART_BONUS := 0.4
const RECIPES := {
	"bearing": {"name": "精密轴承", "min": [2, 1, 0], "weights": [0.60, 0.30, 0.10]},
	"casing": {"name": "防水外壳", "min": [1, 2, 0], "weights": [0.30, 0.60, 0.10]},
	"filter": {"name": "净化滤芯", "min": [0, 1, 2], "weights": [0.10, 0.30, 0.60]},
	# parts 存在时使用工业产线，空表表示仅投入基础原料的第一级。
	"alloy_blank": {"name": "合金坯", "min": [3, 0, 0], "weights": [0.65, 0.25, 0.10], "parts": {}},
	"precision_rotor": {"name": "精密转子", "min": [2, 1, 0], "weights": [0.55, 0.35, 0.10],
		"parts": {"alloy_blank": 1}},
	"factory_kit": {"name": "制造台套件", "min": [1, 2, 1], "weights": [0.30, 0.45, 0.25],
		"parts": {"precision_rotor": 1}},
}
const BUY := [10, 9, 8]
const SELL := [3, 2, 2]
const FIBER_SELL := 2  # 仅回购，低于直接购买一株纤维草的成本。
const PRODUCT_PRICE := [10, 13, 16, 20, 24]
const UPGRADE_PRICE := [20, 45, 80]
const PRODUCT_LIMIT := 30
## G04：常驻生产图纸，不是成品、设备许可或商会库存。
const MALL_BEARING_SCHEMA := 41
const MALL_BEARING := {"id": "mall_bearing", "name": "商城节金轴承", "price": 10,
	"recipe": {"product": "bearing", "amounts": [2, 1, 1], "model": 1}}
# G05 单件精密转子至少净用 5 金属（合金坯 3 + 装配 2），拆解仅回收其中 2 份。
const ROTOR_RECOVERY_METAL := 2
const MAX_INPUT := 99
# 图纸 model 3 固定折算比例。基础三项及商城材料清单不扩容。
const SUBSTITUTIONS := {"bio_resin": {"material": "plastic", "input": 3, "output": 2}}
const REFINING_BATCH := {"plant_fiber": 3, "bio_resin": 3}
# 普通档覆盖前级普通零件与新增原料的直接售价，传说档低于整条链的购料成本。
const INDUSTRIAL_PRICES := {
	"alloy_blank": [10, 12, 14, 17, 20],
	"precision_rotor": [19, 22, 25, 29, 33],
	"factory_kit": [29, 32, 36, 41, 48],
}


static func product_price(id: String, grade: int) -> int:
	return INDUSTRIAL_PRICES.get(id, PRODUCT_PRICE)[grade]
