# 废物星球美术待办清单

原清单的素材制作已交付。2026-12-12 试玩发现部分画面只在美术样片中出现。以下单独跟踪已有资源在[正式玩法](../scenes/game/game.tscn)中的使用情况，优先复用，缺少合适资源时再列制作需求。[原设定对照](DESIGN_ALIGNMENT.md) · [物品美术验收](ART_REVIEW_WORLD_ASSETS.md#物品美术验收)

## 正式玩法接入与复核

V0.4.0 复用浮航、潜航四方向动画与形态切换帧，接入[河面](v04/river.png)、[湖面](v04/lake.png)、[近海深度分界](v04/estuary.png)、[海床与气泡](v04/sea.png)、[水域站](v04/dock.png)和[模块图标](v04/gear.png)。首区岸线仍用格边绘制，水生生物和海藻目前仅作为环境装饰。下一轮复核岸边过渡、不同缩放下的礁石碰撞和旧区水格的可读性。

V0.3 已在正式场景检查[图纸库](v03/book.png)、[制造台与进度](v03/line.png)、[清扫机](v03/fleet.png)、[虚线报价](v03/route.png)和[物流仓](v03/depot.png)。仓库与线路显示层级已调整，预览不遮挡处理场名称。采集器分步装配与双机合搬大件仍在美术样片中，待多级制造与大件规则接入。下列项目仍需真机复核。已引用的资源复核实际出现的时机和含义。每项在[进度表](PROGRESS.md)附任务号、构建、操作步骤、状态变化前后截图及真机复测结果，注明暂缓使用的资源和原因。

| 任务 | 可复用资源 | 正常游玩时检查什么 |
| --- | --- | --- |
| 01.1、01.4 · 现有区域 | [河道](../assets/ground/river_base.png)、[水边](../assets/ground/waterline_edge.png)、[海面](../assets/ground/sea_base.png)、[岸边细节](../assets/ground/waterways/shore_details.png) | 同一缩放下能分辨干渠、河水、海岸和硬障碍。岸线与移动边界一致，装饰不会遮挡废品。 |
| 02.1–02.3 · 回收与制造 | [普通场](../assets/industry/starter_recycling_station.png)、[制造台](../assets/industry/fabrication_workbench.png)、[状态灯](../assets/industry/station_status.png)、[材料](../assets/materials)、[产品](../assets/equipment) | 从卸载到取料、制造、出售，核对物品身份、品质和数量。状态灯随工作、堵塞、恢复切换。 |
| 03.1–03.3 · 图纸与设备 | [自动化素材](../assets/automation)、[图纸和设备样片](ART_REVIEW_V0_3.md) | 选图、放置、取消、作业、返航和等待均与真实设备状态一致。 |
| 04.1 · 河湖与海洋 | [开放世界图块](../assets/ground/frontier_world_tiles.tres)、[湖岸、河口、近海和海床图块](../assets/ground/waterways/waterway_tiles.tres)、[沉船](../assets/props/coastal_shipwreck.png) | 沿河至海和湖岸行驶，查看岸线转角、区块接缝、深浅变化与水下地标。小地图和主画面位置一致。 |
| 04.2 · 机器人 | [浮航模块](../assets/modules/float_module.png)、[潜水模块](../assets/modules/dive_module.png)、[地形动作](../assets/robot/terrain_motion/collector_terrain_motion.tres)、[尾波](../assets/effects/float_wake_stamp.png)、[气泡](../assets/effects/dive_bubble_stamp.png) | 由已装模块和所在格触发入水、转向、下潜、上浮、上岸。停止时不持续产生移动尾波，水纹不越岸。 |
| 04.2 · 专属废品 | [渔网](../assets/waste/tangled_net.png)、[残骸](../assets/waste/wreck_fragment.png)、[水域处理场](../assets/industry/wet_recovery_station.png) | 采集点、货舱与交料界面能认出同一件废品，拒收和接收反馈与实际转移一致。 |
| 05.1–05.4 · 工业贸易 | [设施作业](../assets/industry/operation)、[商人和交易](../assets/trade)、[贸易样片](ART_REVIEW_V0_5.md) | 核对设施开停、商品品质、到访商人和成交反馈，交易失败不播放交货成功动作。 |
| 06.1–06.3 · 水域生态 | [淡水藻床](../assets/flora/lake_algae_bed.png)、[海藻](../assets/flora/kelp_sway.png)、[珊瑚](../assets/flora/coral)、[礁鱼](../assets/wildlife/reef_fish.png) | 用同一地点的清理前、恢复后、采收后画面对照真实生态状态，读档后保持一致。 |

**02.1 · 基础拾取源稿（待审，未接入）**：新增四份独立原创 [16×16 陆地废品像素源稿](art-source/common-ground-waste/README.md)，对照首局压扁罐、玻璃瓶、橡胶软管和废铁片。源稿留在文档目录；旧图和正式玩法不变，暂不渲染或测试。下一轮分别看四种轮廓在地表、背包和教程里的识别度，再决定是否替换。

美术对照入口见[水域地形与藻床](ART_REVIEW_WORLD_ASSETS.md#水域地形与藻床)及[机器人形态动作](ART_REVIEW_V0_4.md#机器人形态动作)。测试时另开主场景走完[水域路线](DESIGN_ALIGNMENT.md#水域验收用例)。仅在样片中播放过的效果仍列为待接入。

[游戏设计文档](废物星球_GDD_游戏设计文档_v0.1.docx) · [素材目录](../assets/README.md) · [世界素材图鉴验收](ART_REVIEW_WORLD_ASSETS.md) · [阶段进度与验收记录](PROGRESS.md)
