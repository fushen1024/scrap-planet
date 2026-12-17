extends RefCounted

## 到访轮次取自全局模拟时钟；离港的商会仍接受远程交货。
const VISIT_TICKS := 1800
const MERCHANTS := ["salvage_union", "growers_guild"]
const NAMES := {"salvage_union": "货运同盟", "growers_guild": "园艺商会"}
const PREFERENCES := {
	"salvage_union": ["metal", "plastic", "bearing", "casing", "alloy_blank", "precision_rotor"],
	"growers_guild": ["organic", "filter", "factory_kit"],
}

## 每个货号（含品质）分三档收购；偏好品的每档容量翻倍。
const DEMAND_PERCENT := [100, 75, 50]
const MATERIAL_BAND := 2
const PRODUCT_BAND := 1
const FAVORED_MATERIAL_PERCENT := 200
const FAVORED_PRODUCT_PERCENT := 125
const REMOTE_PERCENT := 90

## 西水藻材单件回收。远程保底价也是救助估值；不进入常规分档、供货、订单或自动目录。
const KELP := {"merchant_id": "growers_guild", "id": "kelp_biomass", "docked": 4, "remote": 3}

## 商会限量整包入库。本轮还可以买几包与商会的收购需求分开记账。
const AUTO_TICKS := 150
const HARVESTER := {"merchant_id": "growers_guild", "id": "riparian_harvester", "name": "河岸采收机图纸", "price": 50}
const KELP_HARVESTER := {"merchant_id": "growers_guild", "id": "kelp_harvester", "name": "近海采藻机图纸", "price": 40}
## 购买的是可修改配比的生产图纸，不进入货包、成品或安装许可目录。
const UNION_BEARING := {"merchant_id": "salvage_union", "id": "union_bearing", "name": "同盟轴承", "price": 10,
	"recipe": {"product": "bearing", "amounts": [3, 1, 0], "model": 1}}
const PACK_SIZE := 4
const SUPPLIES := {
	"salvage_union": {"metal": {"price": 39, "packs": 2}, "plastic": {"price": 35, "packs": 1}},
	"growers_guild": {"organic": {"price": 31, "packs": 2}},
}
const ORDER_BONUS := 3
const ORDERS := {
	"salvage_union": [{"metal": 2, "plastic": 1}, {"bearing/0": 1, "metal": 1}],
	"growers_guild": [{"organic": 2, "plastic": 1}, {"filter/0": 1, "organic": 1}],
}
