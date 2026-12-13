extends RefCounted

const MATERIALS := ["metal", "plastic", "organic"]
const NAMES := ["金属", "塑料", "有机"]
const GRADES := ["普通", "优秀", "稀有", "史诗", "传说"]
const BASIC := [0.62, 0.28, 0.08, 0.018, 0.002]
const BOOSTED := [0.08, 0.22, 0.40, 0.24, 0.06]
const RECIPES := {
	"bearing": {"name": "精密轴承", "min": [2, 1, 0], "weights": [0.60, 0.30, 0.10]},
	"casing": {"name": "防水外壳", "min": [1, 2, 0], "weights": [0.30, 0.60, 0.10]},
	"filter": {"name": "净化滤芯", "min": [0, 1, 2], "weights": [0.10, 0.30, 0.60]},
}
const BUY := [10, 9, 8]
const SELL := [3, 2, 2]
const PRODUCT_PRICE := [10, 13, 16, 20, 24]
const UPGRADE_PRICE := [20, 45, 80]
const PRODUCT_LIMIT := 30
const MAX_INPUT := 99
