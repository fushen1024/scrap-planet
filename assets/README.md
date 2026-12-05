# 废物星球像素素材

665 张 RGBA PNG。V0.1 有 70 张，V0.2 有 18 张，V0.3 有 18 张，V0.4 有 45 张，V0.5 有 18 张，V0.6 有 18 张，V0.7 有 13 张，V1.0 有 15 张，商人、建筑与装备补齐批次有 33 张，物品补齐批次有 248 张，野外与商城美术补充有 56 张，种子背包与播种美术补充有 4 张，选址、放归与施工样例补充有 9 张，建筑等级、作业、改造与迁拆补充有 31 张，水域地形与藻床补充有 7 张，陆地恢复与采后植被补充有 10 张，机器人形态与重载动作补充有 5 张，贸易交货与规则补充有 10 张，稚鱼与蝴蝶繁殖动作补充有 7 张，配方结果插图补充有 3 张，地图档案缩略图补充有 6 张，深海废品处理设施补充有 6 张，近海珊瑚群补充有 7 张，机械工坊商人补充有 3 张，河岸晨雾补充有 1 张，自动化采集器组装补充有 4 张。 [世界素材图鉴](../docs/ART_REVIEW_WORLD_ASSETS.md)

在 Godot 工程中按 F5 检查第一阶段，后续阶段可打开对应场景后按 F6。 [V0.1 美术验收](../docs/ART_REVIEW_V0_1.md) · [V0.2 美术验收](../docs/ART_REVIEW_V0_2.md) · [V0.3 美术验收](../docs/ART_REVIEW_V0_3.md) · [V0.4 美术验收](../docs/ART_REVIEW_V0_4.md) · [V0.5 美术验收](../docs/ART_REVIEW_V0_5.md) · [V0.6 美术验收](../docs/ART_REVIEW_V0_6.md) · [V0.7 美术验收](../docs/ART_REVIEW_V0_7.md) · [V1.0 美术验收](../docs/ART_REVIEW_V1_0.md)

初始场地、开放世界和河岸恢复地图均采用 16 × 16 px 瓦片。河岸 TileSet 包含 5 张新瓦片与 9 张复用瓦片。 [场地 TileSet](ground/outpost_ground.tres) · [开放世界 TileSet](ground/frontier_world_tiles.tres) · [河岸 TileSet](ground/eco_basin_tiles.tres)

| 目录 | 内容 | 原始尺寸 |
| --- | --- | --- |
| `robot/` | 机器人四向静态帧、每方向四帧履带动作，以及朝东的沙地、浮航和潜水形态 | 每帧 24 × 24 px |
| `robot/terrain_motion/` | 沙地、浮航、潜水与重载抓取的四向动作，含设备展开、收回和潜水转向 | 地形动作每帧 24 × 24 px，重载抓取每帧 56 × 56 px。 [Godot SpriteFrames](robot/terrain_motion/collector_terrain_motion.tres) |
| `ground/` | 沙地、沥青、透明路缘、沟渠、恢复草地，以及草原、森林、荒漠、工业废墟、淡水、近海、岸线泡沫和播种苗床 | 瓦片 16 × 16 px，苗床与藻苗附着石 24 × 24 px |
| `ground/waterways/` | 湖岸内外角、河口水色过渡、近海潮线、沙底、沉积斑和岸边道具 | 瓦片 16 × 16 px，道具 24 × 24 px。 [水域地形 TileSet](ground/waterways/waterway_tiles.tres) |
| `ground/land_recovery/` | 草原、林地、荒漠和工业废墟的恢复底图，以及工业硬地、改良土壤与绿带过渡 | 固定镜头每格 304 × 112 px，过渡瓦片 16 × 16 px。 [工业复绿 TileSet](ground/land_recovery/industrial_recovery_tiles.tres) |
| `waste/` | 初始与跨区废品，以及森林家具、工业电子废品、水面漂浮物和海底打捞物 | 初始 16 × 16 px，V0.4 20 × 18 px，补齐批次 24 × 24 px |
| `industry/` | 处理场、制造设施、商城终端、仓储站、再生加工站、发电设施及净水站两种朝向的地基和架设图 | 按设施尺寸 |
| `industry/levels/` | 初始回收站、制造工作台与物流仓储站的二、三级外观 | 每张独立透明 PNG |
| `industry/operation/` | 仓储装卸、苗圃搬苗、动物出栏、水力与生物质发电、仓储站迁移与拆除及其运载车辆和组件 | 设施作业每组五帧，迁移与拆除包含完整站体、车板、吊架、屋顶、墙体、场地和地基等分层素材 |
| `industry/retrofit/` | 回收站与制造工作台安装净化管线和滤罐后的外观 | 每张独立透明 PNG |
| `industry/deep_sea/` | 水下收料口、转运管道、岸上平台、四帧滚筒、封装货盒和岸线剖面 | 收料口 88 × 56 px，平台 110 × 74 px，滚筒每帧 36 × 8 px，岸线 304 × 112 px |
| `props/` | 围栏、木箱、格栅、路障、岩石、草木、残墙、浮标和搁浅船骸 | 按道具尺寸 |
| `landmarks/` | 废弃抽水站、旧吊装区、侧翻货车、旧值守棚、倒塌木棚和废旧维修点 | 按地标尺寸 |
| `ui/` | 货舱、摇杆、卸载图标、品质徽记、图纸、自动化状态、基地标记、测试版报告、横屏界面、商城入口和种子背包图标 | 商城与种子背包图标 24 × 24 px，其余按界面元素尺寸 |
| `ui/trade/` | 最低价格、保留库存、优先商人、品质筛选 | 每张透明 PNG 为 24 × 24 px |
| `ui/recipe_results/` | 材料条件不足、发现新配方、进入定向研究 | 每张插图为 192 × 108 px |
| `ui/map_archive/` | 林地、工业用地、近海各一组区块生态恢复前后对照 | 每张缩略图为 144 × 96 px |
| `effects/` | 吸附闪光、废料入槽、卸载闪光、回收分拣带、自动装配活塞、沙地履带印、浮航尾波和潜水气泡 | 按动画帧尺寸 |
| `effects/river_mist_material.tres` | 河岸晨雾，使用岸线遮罩控制水渠和湿岸的雾带 | 循环雾纹为 64 × 64 px，岸线遮罩随演示场景生成 |
| `materials/` | 基础与地区材料、工业链产物、采样与拆解产物 | 16 × 16 px，补齐批次 24 × 24 px |
| `modules/` | 吸附、货舱、行走、沙地底盘、重载抓臂、浮航和潜水模块 | 20 × 20 px |
| `wildlife/` | 十二种小动物动画、陆地与水面运输箱开盖、水鸟短飞 | 三至四帧横排，每帧 16 × 16 或 24 × 24 px |
| `wildlife/life_cycle/` | 成鱼和稚鱼的八向尾摆、蝶类六行图集（含出蛹收翅、缓慢展翅、振翅）、空蛹壳、挂蛹植株和两张背景 | 成鱼 16 × 16 px、稚鱼 12 × 12 px、蝴蝶 40 × 44 px，背景 212 × 104 px |
| `flora/` | 九种种苗的各阶段、淡水藻床、近海海藻、纤维草和油荚灌木的采后外观及林下新生树组 | 种苗、藻类和采后植株每帧 24 × 24 px，林下树组每格 30 × 36 px |
| `flora/coral/` | 鹿角形、扇形、桌形、指形、团块形、层片形珊瑚及固定海床 | 珊瑚为 32 × 32 px 透明 PNG，海床为 304 × 110 px |
| `release/` | 荒废、种植和复绿三张对齐的标题底图、应用图标、发布横幅和三张展示图 | 标题底图 320 × 168 px，其余见 [V1.0 素材尺寸](../docs/ART_REVIEW_V1_0.md) |
| `trade/` | 星际币、两艘商船、停泊坪、两种商会徽记、三位商人的立绘和地图小人，以及机械工坊通讯头像 | 立绘 56 × 64 px，地图小人 24 × 32 px，通讯头像 32 × 32 px |
| `trade/handoff/` | 货运台、育苗交接台、密封货箱、苗盘和开盖后的运输箱 | 场地 212 × 104 px，货台 80 × 30 px，货品分格 24 × 24 px |
| `automation/` | 四向采集机、随车货包、返航泊位、协作废料 | 按设备尺寸 |
| `automation/collector_crafting/` | 履带底盘、控制芯、机壳和采集头 | 每张 20 × 20 px 透明 PNG，底盘、机壳和采集头叠合后与地图小人对齐 |
| `logistics/` | 放置可用与占用标记、链路预览、连通、堵塞和在途货箱 | 按图标尺寸 |
| `equipment/` | 自动设备、主机升级模块、工业装备、生态装备、贸易货品和候选物件 | 原有自动设备 38 × 30 px，原有物品 24 × 24 px，候选物件 28 × 24 px |
| `equipment/quality/` | 42 件物品的优秀至传说档独立 PNG，普通档使用原图或候选物件图 | 24 × 22 px 至 48 × 34 px |
| `equipment/states/` | 装机、安装、作业、开箱和打捞的独立帧 | 按画面尺寸 |

## Godot 4 导入

1. 将这些 PNG 放进 Godot 工程的 `res://assets/` 对应目录。导入压缩保持 `Lossless`，在 2D 场景根节点的 `Texture > Filter` 选 `Nearest`，让子节点继承。 [Godot 图像导入说明](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_images.html)
2. 地面使用 16 × 16 的方形 `TileSet`，把每张瓦片作为单格图集源加入。沙地变体和沥青变体可以各自混铺。将 `curb_*` 铺在上层，翻转或旋转以匹配其他方向。回绿沙地和有水沟渠可用于表现恢复状态。 [Godot TileSet 指南](https://docs.godotengine.org/en/stable/tutorials/2d/using_tilesets.html)
3. 场景里用 `Sprite2D` 放置机器人、垃圾和处理场。以左上角为原点，机器人四向共用落地点 `(12, 21)`，处理场的进料口底边中心约为 `(29, 45)`。若把节点原点设在这两个点，关闭精灵的 `Centered` 并填入对应的负偏移。垃圾可直接使用默认居中。

碰撞、通行和卸载区域由测试图数据及场景配置定义。

[货舱 HUD](../ui/collection_hud.tscn)可独立实例化。四向机器人帧可在[运动资源](robot/collector_motion.tres)中查看。使用 `collect` 和 `unload` 分别单次播放[吸附](effects/collection_flash.tres)与[卸载](effects/unload_burst.tres)的闪光。
