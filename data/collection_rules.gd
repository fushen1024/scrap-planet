extends RefCounted

# ---------------------------------------------------------------- 参数
const STEPS_PER_SECOND := 30
const ROBOT_SPEED := 3.2          # 每秒移动的格数
const PICKUP_RADIUS := 1.1        # 机器人吸附半径（格），要开到跟前才吸得动
const DEVICE_PICKUP_RADIUS := 1.5 # 设备吸附半径
const DEVICE_SPEED := 2.6         # 设备移动速度
const UNLOAD_RANGE := 1.8         # 卸载交互距离（格）
const DEVICE_DEPOSIT_RANGE := 1.6
const GATE_RANGE := 1.7           # 站到闸口的判定距离
const DEVICE_IGNORE_NEAR_BASE := 9.0  # 优先外出，远处目标已领完时自动回收基地周边。

# ---------------------------------------------------------------- 升级
## 三条升级线，每级消耗材料、效果递增。这是"捡垃圾"的第一个去处。
const UPGRADE_KINDS := ["capacity", "speed", "magnet"]
const UPGRADE_NAMES := {"capacity": "货舱", "speed": "速度", "magnet": "磁力"}
const UPGRADE_MAX_LEVEL := 3
## 每级的材料成本：[metal, plastic, organic]
const UPGRADE_COSTS := {
	"capacity": [
		{"metal": 8, "plastic": 4},
		{"metal": 16, "plastic": 10, "organic": 6},
		{"metal": 26, "plastic": 18, "organic": 12},
	],
	"speed": [
		{"metal": 6, "plastic": 3},
		{"metal": 12, "plastic": 8, "organic": 4},
		{"metal": 20, "plastic": 14, "organic": 10},
	],
	"magnet": [
		{"metal": 5, "plastic": 4},
		{"metal": 11, "plastic": 9, "organic": 5},
		{"metal": 18, "plastic": 15, "organic": 11},
	],
}
const CAPACITY_PER_LEVEL := 4
const SPEED_PER_LEVEL := 0.13
const MAGNET_PER_LEVEL := 0.28

# ---------------------------------------------------------------- 配方
## 永久清扫机，造价按已有数量递增。
const RECIPE_SWEEPER := "field_collector"
const RECIPES := {
	"field_collector": {
		"name": "自动清扫机",
		"cost": {"metal": 6, "plastic": 4},
		"capacity": 4,
	},
}

const CRAFT_PRICE_STEP := 0.25
