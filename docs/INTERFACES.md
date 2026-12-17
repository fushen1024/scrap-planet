# 废物星球模块接口契约

## v42 · 环形世界候选接口（静态合入）

- `SaveManager.start_slot(slot, "new", seed, generator_version, world_size)` 仅在明确指定且空槽时接受生成器 3；旧调用、旧档恢复不按种子猜测版本。环形快照根层记录尺寸、规范位置、实际到访和 `field_taken`；分区记录只持有该处实体进度，不复写野外账。
- `geo.visible_pages/visible_centers` 返回原始视野偏移，页键只环绕东西。`neighbor.region` 与 `field_items.region` 使用活动锚点的局部格范围，无到账副作用；同帧跨多处分界累计 `local_shift` 重新绑定一次视图。经线相邻可只走一格，但水深、地形和设施仍决定能否通过或建造。
- 付费仓间线只接受两个已接线实体仓，以实际干地路径按一币/格、六步/格计；预览不扣费，确认核对原报价。车次保存原端点和整包，以目的仓唯一入账；堵仓或中途改线不会销毁原包。旧免费货车不改变计价。
- Debug 帧样本记录世界尺寸、首个完整前台帧间隔及含真实跨经线的帧间隔；同帧多次只计一帧，不记录坐标，不作为 Android 冷启动、帧率、内存或温升的正式验收。

## V0.9.1 · 岸线、跨区和 v42 存档（旧地形生成器）

- `waypoints` 与 `visited` 分别返回可授权快移的键和已实际到访的键；`directions`、`water_route` 返回 `goal/hops/path/arrived/blocked/reason`。导航不移动玩家；`fast_travel {id}` 校验权限、货舱和安全落点后才发 `fast_traveled`。跨界成功发 `road_crossed`，局部平移由 `local_shift` 提供。
- `water_layer {diving: bool}` 由正式会话和实际装备、地形及机身检查；成功发 `water_layer_changed`。浮航可越过深水，但浮在上方不等于潜水打捞。原生水件只领取一次；水站在制是输入预留，不另算一份货。
- v42 根快照保存升序 `visited`、`waypoints` 和 `water.diving`；`unlocked_level` 只保留历史值。旧档继续按原地形恢复真实到访，不用历史解锁范围冒充到访。迁移提交前按槽存留受影响的旧文件原字节及 SHA-256；读取和预览不建迁移备份。环形生成器 v3 和野外账尚未启用。

## 连续世界 · 首轮整合时的接口记录

- `Roads.geographic_route(start, goal, seed, afloat, version)` 给出不含起点、含终点的相邻区域提示。它不发到访、快移或货运权益；无合法路线返回空数组。旧 `Roads.route` 保留历史编号和限载意义。`Roads.landing` 不夹取无效落点，返回 `Vector2.INF` 表示失败，完整机身和目标状态由模拟再核对。
- 显式生成器 v3 才能取得 `ConfigLoader.geography(seed, version, world_size)`。目前只接入 `2048×1024` 候选与 `512×256` 紧凑尺寸的地理坐标层。东西正模，半圈等距向东，越极定位失败。`geo.locate` 用当前经营锚点的局部坐标返回唯一世界格及目标归属；地理归属、实际到访、快移许可不能互推。当前未启用 v3 新档。
- `RemoteBases.stage_departure(region, force_open)` 只接收完整地区记录；失败不替换现有驻留状态。`Freight.configure_world/restore_world` 是未启用的新入口；正目标配 `network=0` 用独立地理路线，旧正编号记录及旧读写入口保留；在途车次的目标、货物和剩余步数不随计划改线。
- `WorldMigration.legacy` 为通过原存档版本解码的候选计算到访和通行权益，区分当前/有驻区记录与历史编号权限。此段记录最早接入时的状态；v42 联动见上文。

## STICK · 摇杆避开角色（07.3 / G12，关联 01.2 / G02）

- 世界视图用 `robot_viewport_rect()` 提供当前角色绘制矩形，坐标系为视口。预览或尚无位置时返回空矩形。游戏根节点把这个只读回调交给摇杆，摇杆在相机之后更新并将矩形换算到自己的局部坐标。
- `idle_center()` 是原始空闲位置。`display_center()` 是实际绘制位置，可能为避让而改变。`press` 保存的触点和手指编号不受影响，`drag` 仍以该触点计算方向与力度。回位多留 6 个局部像素，避免沿边界移动时反复跳动。
- 不新增模拟命令、存档字段或输入热区。安全区改变、开面板和系统取消沿用原有释放逻辑。

## KIT · 制造台套件拆解（05.1 / G05）

- 当前活动会话查询 `kit_reclaim_quote` 并给出 `id`，如 `factory_kit/3`。无资格时返回空字典。交易页按需在 `industry` 查询中传入 `kit_reclaim: true`，从 `kit_reclaim_offers` 读取各品质可用报价。
- 报价绑定世界、会话、库存、预留、制造随机状态和拆解序号。`available` 已扣预留，`price` 是放弃的售价。库存套件与回收转子均须已发现。满仓可等量置换。确认时以完整报价提交 `reclaim_kit`，校验失败不变更库存。退出、换档或库存变化后重新核对。
- 成功产生一次 `kit_reclaimed`，包含原货号 `id`、`quantity: 1` 及 `products: {"precision_rotor/0": 1}`。交易页保存成功后才展示回执，写入失败恢复原状态。此项不返星币、不操作已安装设施，也不推进制造随机数。转子继续拆解须另行核对 `salvage_rotor`。沿用存档 v41。

## 阶段 AB · 海藻余量自动出售

- 已装机的 `kelp_farm` 视图增加 `sale`，含 `enabled`、`keep`、`min_price`、`price`、`docked`、`available`、`room`、`next_ticks`。可用量已扣制造预留，钱包空间以可收款的整份数表示。预览只读，不锁定成交价。
- 在首区提交 `set_kelp_sale`，载荷为 `{world_seed: int, level_id: 1, enabled: bool, keep: int, min_price: int}`。留存为 0 至 99 份，底价为 3 或 4 币。仅在有效机组上修改。无效或重复配置拒绝且不改账。工坊先保存，失败回滚。成功事件为 `kelp_sale_changed`。
- v36 的 `kelp_farm.sale` 仅在开启时存在，保存 `keep` 与 `min_price`。旧档默认关闭。停采和配额归零不自动撤单。留存仅约束自动卖，手动出售、发电仍可使用这些海藻。
- 每 150 步按园艺商会当轮价格核算，跨区共享一笔库存。只卖可用量超过留存的部分，受钱包上限约束。成交发出 `traded`，其中 `automatic=true`，`quantity` 为份数，`price` 与 `coin_delta` 为总收入。原手动报价失效。常规货架和通用自动卖规则保持原范围。
- 离线期间有真实成交时，报告增加 `kelp_sold`、`kelp_revenue` 并各计入 `sold`、`sold_value` 一次。统计来自当次模拟的累计成交差额。报告只展示，不再次发钱。

## 阶段 AA · 全区集运

- 查询 `industry` 时传入 `station_network: true`，返回按区号升序排列的已建站列表。每行有区号、地名、驻留台数、正送站台数、站内占格和上限、在途占格及剩余步数、普通场入料及上限、堵塞和启停状态。普通工坊查询不生成此列表。
- 提交 `type: "station_dispatch"`，载荷必须是该行完整的 `toggle`。只能切换该站的发车状态。切区、读档、目标站装卸货或变更状态后，旧票失效。非法载荷或过期操作不会改变世界。建站、拆站及手动卸货仍通过现场接口执行。
- 本区、外区和原面板共用同一切换逻辑，回执 `field_station_toggled` 含目标区号和启停状态。停发只清除该区清扫机的送站路径，保留机舱和在途货包。界面保存失败时回滚。继续使用 v35，站网列表和操作票不写入存档。

## 阶段 Z · 清扫机就近交货

- 机队按设备 ID 排序。返航时比较两条陆地格心路线的长度，等长选普通场。集运站必须运行、未堵线，且至少能装下一整件。已驶向普通场的设备不会因站内空位变化反复改道。
- 在站口 1.6 格内且直线可达时再次核对余位。机队与玩家共用整件转移，按实际数量减舱。成功后旧报价失效，事件沿用 `device_deposit`，`payload.facility_id` 区分普通场与集运站。发车和送达沿用 Y 的专线。
- `industry.fleet[].to_field` 标记正在送站的设备。停发或拆站立即撤销本区送站路径，保留载货。驻留机使用所属区地图和全局站点表，离线与在线同序执行。
- v35 的 `devices` 和远区 `residents` 可保存 `task.target = "@field"`。仅允许有货的返航设备，工作进度为零，路径非空且连续，终点须是本区运行中的站口。缓存命中也复核站址。v34 及以前拒绝该目标，原有任务仍可读入。

## 阶段 Y · 野外集运站

- 读视图查询 kind=field_station。工坊 industry 视图附带 field_station_bound，按需传 field_station=true。地图 field_station 展示 position、port、path、enabled、used、count、remaining、blocked、within_range，未建为空。used 与 count 分别按站内和在途占格计数。
- kind=field_station_quote，request 含 action=build 和 position 格心。响应含 cells、ticks、price、path 和本次 quote_id，资金不足仍可预览。交货、暂停或恢复、拆除使用当前面板的 unload_quote、toggle_quote、remove_quote，统一提交 type=field_station、payload=完整报价。报价不可跨读档重用。
- 事件使用 field_station_ 前缀加 built、unloaded、toggled、removed、delivery。专线只向所属区普通场送货，主场本步开工、辅助台分流之后再交付。暂停仅阻止发车，站内或在途有货拒绝拆除。
- v34 可选 field_stations 仅在全局保存，子版本 1。sites 按区域编号保存站址、主场格、线路长度、建造步、启停、入料、在途货包和剩余步数。读档按原始地形复算路径，并核对精炼站、辅助台、物流仓占地。旧档默认无站。

## 阶段 X · 近海采藻机

- 查询 `sim.query({"kind":"kelp"}).farm` 或 `sim.query({"kind":"kelp_farm"})`。可跨区查看，安装与设置回第一区进行。
- 商会 `merchant_buy` 提交 `farm.blueprint.quote`，商会为 `growers_guild`，商品为 `kelp_harvester`。安装 `install_kelp_farm` 使用所选品质的完整报价，如 `farm.quotes["precision_rotor/2"]`。
- `set_kelp_farm` 的载荷包含 `world_seed`、`level_id=1`、`enabled`、`keep`（6–11）与 `quota`（3、6、12 或 -1 不限量）。
- v33 增加可选的 `harvester_license.kelp_tick`，安装后保存顶层 `kelp_farm`。电网 `power.kelp_lines` 记录采藻负载。自动事件 `kelp_harvested` 带 `automatic=true`。离线报告的可选 `kelp_harvested` 为设备累计产量差，库存净变动见 `material_delta.kelp_biomass`，燃料消耗见 `fuel_used`。

## 阶段 W · 辅助台专线

- 已建台后，`sim.query({"kind": "auxiliary"}).link` 提供 `connected`、`enabled`、`cells`、`ticks`、`coins`、`price`、`path`、`feed`、`back`、`quote`、`remove_quote`。两向视图各有 `count`、`remaining`、`blocked`。地图只显示已接线的路径与运输状态。
- 通过 `sim.submit({"type": "auxiliary", "payload": quote})` 提交当前完整报价。按状态执行 `connect`、`pause`、`resume`，拆线用独立的 `remove_quote`。成功事件为 `auxiliary_route`。运输步骤位于普通物流及辅助加工之后，交付事件 `auxiliary_delivery` 包含 `level_id`、`direction`、`items` 和 `automatic`。交付不直接入工坊库存。
- 预留成功时 `WorldState.reserve_batch` 附带 `quantity` 件数，不足整包先取消。存档 v32 的 `auxiliaries.sites[区号].link` 只在已接线时存在。每区仅存一份；在途也算库存，返回时提示实际待卸项。详见 [W 规则和验收](STAGE_W_ACCEPTANCE.md)。

本文件记录 V0.1 至 V0.4.3 单机玩法的模拟层、交互与存档约定。新增公共类型和字段时，维护该表及受影响的调用示例。[TDD](废物星球_TDD_技术设计文档_v0.1.docx) · [协作流程](COLLABORATION.md)

## 独立开发版 U / V · 水面机和离线状态

- U 沿用同一艘水面机。潜航改装通过水面机操作提交 `{"action":"upgrade", "rotor":"precision_rotor/品质编号"}`，先核对再确认。v31 持久化改装，V 不增加存档字段。
- V 调用 `sim.query({"kind": &"return_status"})`。预览和未开局返回空字典，正常返回 `{"rows": Array}`。每行有三个字符串 `place`、`reason`、`action`。查询不推进时间，不转移物资，不写存档。
- 有待处理项时离线报告带 `blockers` 数组。经校验的改装艇有实际拾取或卸货时才带 `deep_skimmer: true`。两项均可缺省，前端不将报告字段用作奖励凭据。详见 [U / V 验收](STAGE_UV_ACCEPTANCE.md)。

## 模块与状态归属

| 模块 | 持有的状态与职责 | 主要调用方 |
| --- | --- | --- |
| `core/` | `GameClock`、权威 `WorldState`、`CommandBus`、`Simulation`。统一固定步长、事务、事件顺序和快照 | 工程入口、子系统、存档 |
| `systems/world/` | 地图边界、碰撞或可通行规则、垃圾索引、机器人移动及吸附。提供初始测试图与稳定实体 ID | 核心模拟、场景桥接 |
| `systems/industry/` | 货舱、库存容量、处理场接收规则。后续维护回收、图纸、生产、运输和能源 | 核心模拟、库存面板 |
| `scenes/`、`ui/` | 摇杆、镜头、手势、画面、HUD、粒子、音效和震动 | 玩家、工程入口 |
| `systems/progress/` | 存档读写、暂停恢复。后续维护离线结算、能力解锁和历史档案 | 工程入口、核心模拟 |
| `data/` | 测试图布局、垃圾定义、容量等静态数据 | 模拟、资源验证、测试 |

`core/` 负责协调跨模块写入。例如吸附成功必须在同一次提交中扣减地面垃圾并增加货舱；卸载同理。渲染节点跟随权威坐标，粒子动画结束只影响画面。存档模块从快照落盘，载入时由核心验证并一次性替换活动世界。

## 核心入口

| 入口 | 返回值 | 调用约定 |
| --- | --- | --- |
| `submit(command: Dictionary) -> Dictionary` | `{ ok: bool, code: StringName, data: Dictionary, events: Array[Dictionary] }` | 在主线程的模拟边界同步校验与提交。`ok` 表示命令已执行，移动输入只更新意图，位移在推进时结算。事件随成功提交返回一次。 |
| `advance_to(target_tick: int) -> Array[Dictionary]` | 新产生的已提交事件，顺序稳定 | 工程入口由 `GameClock` 驱动，`target_tick` 为绝对模拟步编号；目标小于或等于当前步时返回空数组。调用方消费返回事件一次。 |
| `query(view_filter: Dictionary) -> Dictionary` | 脱离原状态引用的只读副本 | 接受 `kind` 和可选 `region`，V0.1 返回 `kind = &"collection"` 对应视图。场景可缓存视图。 |
| `snapshot() -> Dictionary` | 版本化存档数据 | 在模拟边界取一致快照。存档 I/O 由存档模块负责。 |
| `restore(save_state: Dictionary) -> Dictionary` | 同命令结果结构，`events` 为空 | 加载入口校验结构、版本、配置和引用，再原子载入。失败保留当前状态，由存档模块尝试上一有效备份。 |

命令结构为 `{ type: StringName, payload: Dictionary }`，事件结构为 `{ type: StringName, tick: int, payload: Dictionary }`。`ok = true` 时 `code = &"ok"`。拒绝时 `data` 与 `events` 为空，权威状态保持一致。V0.1 统一错误码为 `invalid_command`、`invalid_payload`、`unknown_entity`、`out_of_range`、`empty_cargo`、`no_accepted_items`、`output_full`、`invalid_save`、`unsupported_save_version`。这里 `output_full` 表示卸载接收库存没有可用空间。空货舱、拒收和满仓按表中列出的语义分别处理，界面用 `code` 映射中文提示。

`tick` 是非负整数模拟步，步长由工程初始化固定，渲染帧率独立。运行期位置和区域分别用世界坐标 `Vector2` 和 `Rect2`，格坐标用 `Vector2i`。存档持久化坐标用明确的 `{ x, y }` 数值字段。运行时 ID 与静态配置 ID 分开，均以稳定字符串传递。数量、容量用整数。库存记录按 `item_id` 聚合，V0.1 物品无品质字段，后续引入品质时按 `(item_id, quality)` 聚合并保留迁移规则。`used_capacity = Σ(数量 × 单件容量)`。

## V0.1 命令与结果

| 命令 | `payload` | 行为 |
| --- | --- | --- |
| `set_move_input` | `{ direction: Vector2 }` | 输入须为有限数值，内部将长度限制到 1，保留摇杆轻推的幅度。摇杆释放、失焦或暂停时提交 `Vector2.ZERO`，载入后从零输入开始。 |
| `unload_cargo` | `{ facility_id: String }` | 校验设施存在且在可交互范围内。按确定的 `item_id` 顺序，将可接收且能放入的整件货物转入输入库存，保留拒收和放不下的货物。无转移时分别返回 `empty_cargo`、`no_accepted_items` 或 `output_full`。有转移即成功，`data.moved` 返回实际明细。 |

自动吸附由 `advance_to` 触发。模拟根据权威位置搜索候选，按距离、再按 `waste_id` 稳定排序。每次转移前重新核对目标存在、数量与剩余容量，跳过放不下的整件垃圾。拾取完成后才发事件。满载时移动继续，地面垃圾只在实际转移后扣减。

| V0.1 事件 | `payload` | 展示用途 |
| --- | --- | --- |
| `waste_collected` | `{ waste_id: String, item_id: String, quantity: int, position: Vector2 }` | 从原位置播放吸附反馈并刷新画面和 HUD |
| `cargo_unloaded` | `{ facility_id: String, moved: Array[Dictionary] }` | 显示卸载结果和播放反馈 |

`moved` 与库存视图里的 `stacks` 都使用 `{ item_id: String, quantity: int }`。读模型对齐后，场景按 ID 复用节点，视图移除时释放对应垃圾的展示节点。

## V0.1 只读视图与存档

`query({ kind = &"collection" })` 返回下列字段。场景组可先用同形状的假数据调试 HUD、吸附反馈和触控。带 `region` 时，只有 `waste` 与 `facilities` 按可视区域过滤。

| 字段 | 内容 |
| --- | --- |
| `tick: int` | 当前模拟步 |
| `robot: Dictionary` | `id`、`position: Vector2`、`cargo` |
| `waste: Array[Dictionary]` | 每项含 `id`、`item_id`、`position: Vector2`、`remaining: int` |
| `facilities: Array[Dictionary]` | 每项含 `id`、`position: Vector2`、`within_unload_range: bool`、`input_inventory` |
| `cargo`、`input_inventory` | 库存视图，含 `used_capacity`、`capacity` 及 `stacks` |

初版存档至少包含 `schema_version`、`tick`、测试图标识、机器人位置、地面垃圾变更或剩余量、货舱和处理场输入库存。静态配置再生时须保留稳定的垃圾 ID，载入后已清理的垃圾保持清除。摇杆状态、界面、粒子和音效由当前会话重新初始化。写盘使用 `user://` 的临时文件与上一有效备份，确认新档有效后再替换。V0.1 载入恢复模拟状态，V0.7 接入离线推进。

## V0.1 实装补充（2026-12-12）

- `query({kind = &"status"})` 返回当前步、所在区域、位置、容量、剩余件数、设备数量、恢复度和机体状态。`collection` 的 `region: Rect2` 仅筛选废品与设施。命令与事件接口仍按上表。数值统一见 [collection_rules.gd](../data/collection_rules.gd)。
- `unload_cargo` 和清扫机交付共用 `transfer_batch`。按物品 ID 排序，只转移剩余空间允许的整件。内部 reserve_batch 同时预留来源件数和目标格数。cancel_batch 释放预留。commit_batch 在扣货前复查全部来源与容量，失败时整批取消，票号不可复用。预留在同步命令内结束，不跨步。V0.1 立即拆解并释放本批格子。成功时 `data` 与唯一事件载荷等值，含 `facility_id`、`moved: [{item_id, quantity}]`、`materials`。埋点仅在消费事件时记录件数。失败不扣货、不发事件。定时批次及输出预留在 V0.2 扩展。
- `craft_device` 接收 `recipe_id` 和可选 `position: Vector2`。玩家在处理场附近选址，拒绝无效、占用或不可达位置，返回 `invalid_placement`。取消不发命令。无坐标仅兼容原有自动测试。成功事件含设备 ID、配方和实际成本。清扫机永久保留，旧次数字段停用。
- `load_level(config)` 返回标准结果。带货返回 `cargo_not_empty`，锁定区域返回 `level_locked`，均保留原世界。站在闸口只触发一次，离开可再进入。末区 `level_gate_reached.payload.final` 为真。调试参数 `--level=N`、`--autotest`、`--show-map` 仅调试构建启用，使用独立目录。
- 存档版本 4 的顶层包含全局玩家、材料、永久升级、设备及其货物、解锁上限和当前区。其他区域在 `regions` 中以区域编号字符串索引，每区保存地图 ID、种子、生成版本、剩余废品、非零污染格、设施输入与拾取物。区域未激活时不推进。基础容量取当前地图配置，永久升级和临时扩容分别计算。静态产出表、增益定义、碰撞和污染基线从该区配置重建。
- 读档时先验证全部区域及全局数据，成功才替换模拟状态。v3 的累计输入只释放，不重复拆解。迁移保留旧设备编号和载货，纠正重复叠加的永久容量，已装超额货物临时保留至卸空。遇未知版本禁止覆盖，正式档损坏可尝试有效备份。设置、日志和测试存档随运行目录隔离。详见[实测记录](V01_ACCEPTANCE.md)。

## 后续阶段的依赖

| 首个阶段 | 提供方 → 使用方 | 接入约定 |
| --- | --- | --- |
| V0.2 | 工业库存 → 回收、制造、商城 | 共用可用库存与容量检查。批次开工预留输入与输出空间，完成时一并消费和入库，取消时释放。 |
| V0.3 | 世界垃圾索引 → 自动设备，工业库存 → 物流 | 预约归属绑定任务，取消或失效后释放。运输扣费、库存转移与在途队列由统一模拟结算。 |
| V0.4 | 地图生成 → 远区、生态区域 | `seed` 与生成器版本重建地形，运行期保存区块增量，生态区域 ID 与技术区块 ID 独立。 |
| V0.5–V0.6 | 能源、贸易、生态 → 工业与进度 | 能源统一提供效率，贸易走库存和币的事务，生态用未舍入值或确切完成条件触发一次结局。 |
| V0.7 | 核心推进器 → 离线结算 | 持久化任务、预约、在途货物和随机数状态。同状态和同事件条件下等时在线与离线结果一致，离线最多推进 12 小时。 |

## 接口联调验收

- 同一堆垃圾被多次检测时，货舱和地面数量只发生实际拾取对应的变更。容量不够的大件被跳过，满载后仍可移动。
- 处理场部分可接收时，转移前后数量守恒。满仓、距离不足或错误设施 ID 时，库存与事件均保持原样。
- 吸附和卸载后保存并重开，核对机器人位置、地面垃圾、货舱和处理场输入库存。损坏档可从上次有效备份恢复。
- 场景使用只读视图完成一次真机收集闭环，多点触控、释放摇杆及暂停恢复都可复现。记录设备、构建版本和操作步骤。

## Android 前台与采样

- 屏幕安全区转为视口坐标后约束 HUD 与摇杆。两者共享平移、缩放及触点逆变换。世界放置使用原始视口坐标。尺寸变化或系统取消触摸时，释放相应输入。
- 失焦和系统暂停分别记录。首次离开前台时释放摇杆、清零移动与积时、存档并刷新日志。两者均恢复后跳过首帧，后台时间不推进 V0.1 模拟。选区和放置期间停止推进世界，已排队的存档仍按时写入。
- Android 调试构建在连续玩法中每约 10 秒写入本地 `performance_window` 事件，同时输出 `SCRAP_PERF`。单调时钟记录相邻主循环帧间隔，暂停或进入面板后清空未完成的窗口。字段为帧数 `frames`、总毫秒 `elapsed_ms`、平均 `fps`、最近秩法 `p95_ms` 和最大值 `max_ms`。这些数据不代表显示器实际呈现时间。正式包关闭采样。

## V0.2 当前契约（取代 V0.1 的即时拆解）

- `unload_cargo` 与清扫机只把可容纳的整件放入本区输入库存。原交付事件 `materials` 为空。单线开工锁定输入、产出空间和收益倍率，60 步后原子扣除在制品并将材料放入出料仓，发出 `batch_completed`。容量不足则等待。
- `collect_output {facility_id}` 将该场全部产出转入全局材料并发出 `output_collected`。空仓报 `empty_output`。回收与制造可从本区工坊操作，卸货和升级仍要求靠近处理场。
- `query({kind: "industry", amounts: [金属, 塑料, 有机], target: ""})` 返回不含随机状态的库存、入料、在制、设备进度、余额、升级和配方预览副本。`manufacture` 接受相同配方字段，每项为 0–99 的整数。定向目标为已发现 ID。成品键由产品 ID、斜线和 0–4 的品质索引组成。成功发出 `manufactured`。
- `trade {action, id, quantity}` 的 action 取 buy 或 sell，数量默认 1，范围 1–999。成品只卖不买。成功发出 `traded`。价格由模拟层确定，拒绝缺货、缺币与溢出。`upgrade` 增加可选 payment 字段，默认 materials，coins 共用原等级上限和事件。
- v5 在顶层 industry 保存 coins、products、discovered 和独立随机状态 rng。设施的 stacks 含正在加工的份额，job 保存原料、剩余步数及收益倍率，output 保存未领取产出。离区冻结，回访续作。v3、v4 已结算输入只释放。无效快照拒绝替换当前世界。

## V0.3 自动化与 v6 存档

- `blueprint {action, id, rev, name}` 支持 save、copy、rename、update、delete、start、stop。save 和 update 取最近一次成功的手动制造。版本从 1 开始，每张图纸最多 32 版，共 32 张。名字最多 10 字。start 指定下一批，stop 不取消在制批次。在用图纸不可删除。
- `device {action, id, position}` 支持 upgrade、zone、clear_zone、pause。zone 需要可达陆地中心，pause 在召回和恢复间切换。清扫机升级费用依次为 10、20、35、55 币，划区半径依次为 8、12、16、20、24 格。改区或召回释放原预约。设备等级和暂停状态跨区保留。
- `query({kind: "placement", position})` 与 `query({kind: "zone", id, position})` 只做预览，选址失败返回空字典。`depot {position}` 建仓。`query({kind: "route", index})` 返回零基序号、路径及价格。调用 `connect_depot` 时提交整个报价，模拟层重新核对路径与费用后扣币。取消时无需提交。
- 四类设置成功后返回 automation_changed。固定步内依次推进处理场、物流、生产。freight_arrived 记录仓号和入库材料，auto_finished 带图纸 ID、版本和成品结果。industry 视图的 materials 已扣除预留量，另有 production、fleet、depots 副本。
- v6 顶层 production 保存图纸、最近样本、下一批、开关、在制配方及剩余步数。区域 depots 存仓位、连接、在途包与倒计时，路径按地图重算。设备存 grade、paused、zones，预约在加载后重建。v3–v5 空缺自动化数据按未建仓、未排产、普通设备初始化。未知版本仍受保护。详见 [回归和迁移](V03_ACCEPTANCE.md)。

## V0.4 水域、远区与 v7 存档

- `water_module {module}` 按 float、dive 的顺序永久安装，用全局可用材料结算，不能挪用自动生产预留。成功发出 module_installed。级别 0 是履带，1 可浮航，2 可下潜。进入何种形态取决于坐标，读档时重新判断。
- [Waterways](../systems/world/waterways.gd) 负责种子水道、礁石、通行、吸附与专属回收。首区西侧使用非正横坐标，通过第 26 行附近的河口连接原始地图。旧区内部 w 格按浮航能力开放，清扫机、选址和物流仍走陆地碰撞。原始陆地闸口保留。
- collection 和 industry 视图新增 water，含 gear、form、area、finds、remaining、wet_count、near、hint 与 station。专属件 wet_drum、wet_net、wet_wreck 只送 facility_wet，沿用 unload_cargo 和 collect_output。普通场仅收普通件，只有专属件时返回 wet_only。水域站 6 格，出料上限 36 份，每批 60 步。
- [远区调度](../systems/world/remote_bases.gd) 仅推进有已接通物流且有货的普通场，当前区域优先，随后按区域编号推进。远区 batch_completed 和 freight_arrived 带 payload.level_id。industry.remote 列出正在供料的远区。未接线普通场保留旧版冻结规则。
- v7 顶层 water 保存生成版本、种子、模块等级、已取 ID 和水域站的输入、批次与出料。区域快照保存远区最新状态，加载时重建调度。v3 至 v6 旧档默认未安装模块，保留已清理的陆地与自动化。详见 [迁移验收](V04_ACCEPTANCE.md)。

## V0.4.2 地貌、导航与 v9 存档

- G01 / 04.1 的[路网](../systems/world/region_roads.gd)读取区域网格和基础容量。普通地图每边 64 格，`kind` 的 L、W、R 对应陆地、浮航浅水、岩石。`spans` 为旱地闭区间，`approaches` 用于两侧陆地导航。旧 `center` 只保留兼容语义。玩家碰撞层允许四角先跨线，中心越线才换区。陆地清扫机、建筑和收费管线沿用原碰撞与寻路。
- G06–G07 / 04.3 的 collection 视图新增 roads 和 unlocked。以整数区域 ID 请求 `query({"kind":"directions","id":2})`，返回 goal、后续区号 hops 和当前区格心 path。优先最少过界次数，再按当前区四邻接格导航。锁区返回空字典，已开放但载重不允许时返回 blocked。区内目标是普通处理场。
- `query({"kind":"neighbor","id":2})` 仅为开放的邻区构造独立 simulation 与 config。场景预览不推进时钟，不渲染重复的机器人。邻区切为当前区时重新读取最新的远区生产进度。
- 过界只由 advance_to 的移动步骤触发。成功后 road_crossed 包含 tick 及 payload 的 from、level_id、carried（已占容量）。保留输入、普通货物、永久与临时加成。目标容量不足、专属件或锁区时停在原区并提示。菜单 load_level 仍要求空仓。
- v9 扩展玩家合法坐标。可读入 v3–v8。路径、邻区预览和设备寻路缓存不写盘。版本回退需使用升级前副本。
- 01.3 的 `SaveManager.slots()` 返回 3 条已校验摘要。状态为 `empty`、`ready`、`backup`、`future` 或 `damaged`。`start_slot(slot, action)` 接受 1–3 及 `new`、`continue`、`replace`、`restore`。成功返回模拟并更新当前档位，失败返回错误且保留当前会话。选档页暂停推进与自动保存，旧模拟不能覆盖新会话。
- 1 号位沿用 `user://`，2、3 号位使用 `slot_2/`、`slot_3/`。主档 `save_v1.json`、轮换备份 `save_v1.bak.json` 和重新开始前的 `previous.json` 按槽隔离。设置共享，日志按槽隔离。
- G06 / 03.2 的自由作业优先领取远处目标，无合适远处任务后就近收尾。手动划区和暂停优先。满载、剩余空间不足或无可领任务时返场，输入满时携货等待。设备共用基地连通范围内的寻路网格，换区后重建。

## V0.4.3 驻留与定向配送

### 命令与查询

| 调用 | 语义 |
| --- | --- |
| `submit({"type":"device","payload":{"action":"station","id":"dev_0"}})` | 切换本区该设备驻留或随行，保留暂停、作业范围、载货及当前任务。设备离区后只能在驻留区改派。 |
| `submit({"type":"freight","payload":{"target":2}})` | 以当前区为源，向已解锁且到访的目标区送普通废品。目标 0 停运。拒绝自送、未接仓、未访问、收发冲突。失败不改计划和在途货物。 |
| `query({"kind":"industry"})` | `current_region`、`fleet[].stationed`、`outposts[]`（区号、名称、驻留数、垃圾数、堵仓）、`freight`（本区计划、接线、各线当前与下一目的地、剩余步数、格数、堵塞）。 |
| `query({"kind":"neighbor_fleet","id":1})` | 主模拟返回邻区驻机 `devices[]`（`id`、区内 `position`、`capacity`、`cargo_used`）。可见邻景每帧整表替换，包括空表；热驻地优先于冻结记录，同 ID 只画一次，排除活动区和在途机，不合并同位置的不同机器。查询本区或从预览模拟查询一律返回空机队。西岸水面机仍单独返回 `skimmer` 和 `taken`。`device_collected` 按区域号和物品实例 ID 更新垃圾预览，不在预览中推进机队。 |

每步先移动和拾取，再推进本区及驻留机队。调度器按发货区号处理到达和发车，然后各场加工、物流仓和制造继续推进。每个发货区同时最多一车，载量 6 格，每跨一区耗时 60 步。已被本地加工预留的输入不可装车。接收方空间不足时整车等候，尚未发出的输入仍可供本地加工。改线后新计划与当前车次独立。跨区送达事件 `dispatch_arrived` 和本区物流仓送达事件 `freight_arrived` 分开处理。

### 存档和恢复

- v10 兼容 v3–v9。旧设备默认随行。当前区设备只出现在顶层 `devices`，离区设备只保存在对应区域 `residents`。恢复前校验全局唯一编号、载货、作业区、采集进度、剩余路线和预约，重复编号与非法路线拒绝载入。
- `freight[]` 保存源区、计划目的地、线路解锁范围以及独立的在途目标、剩余步数和货物。恢复时验证端点、接线、路网、载量及收发冲突。已到达但仓满的货物保留为剩余 0 步的车次。
- 只有游戏内时钟推进时，驻留设备、接线产线和运输端点才会运行。没有驻留或接线的普通区在末车送达后冻结，回访再加工。远区不替玩家过闸，不触发本区音效。存档和自动化事件合并时保留最早写入期限。
- Android 调试包在前台性能窗口记录 `stage_peak_ms`，包括模拟、邻区数据、邻区视图、到达视图、存档的峰值。各峰值来自不同帧，不能直接相加。

## 测试42后续：连续地表、流送、大图与野外内容

- **地表 → 画面 / 地图 / 布点。** `WorldGeography.surface_page(key)` 为规范世界格的 8×8 只读序列，含实际水深、地貌、材料及过渡权重、R/D/L/U 掩码与保护标记。渲染用实际水深，材质不能反推碰撞。`can_warm_surface(key)` 只准许不触发冷中心的可选预热，不能阻塞必需的可见地表。`atlas_overview_page(first, stride)` 为概览，`atlas_page(first, stride)` 热读真实细节；`prepare_atlas_page(first, stride)` 单次最多准备一个冷中心，不能在绘制回调调用。
- **模拟 → 场景调度。** `arrival_prepare` 接收局部视口、运动方向和微秒软预算；每会话至多四槽、一项纯数据工作。结果按会话和世界生成身份验证，正式过界单次消费空壳，再读当步最新驻机、货物、预留和落点。失败使用原裁决或同步权威回退，不登记到访、不提前生产、不改存档。`arrival_cancel` 作废准备；`arrival_metrics` 仅显式诊断启用时返回分段聚合。`road_crossed/local_shift` 仍为权威位移。
- **模拟 → 大图。** `atlas` 提供已知设施、岸站、发现地标、实际已访、现有快移资格和旧图的真实可通边。浏览只投影，不生成虚构地表，不变更到访；`directions/water_route/fast_travel` 保留由模拟当步判定。地图投影与路径共用横向环绕，极地不借对岸图。
- **野外 → 拾取 / 渲染 / 存档。** `field_items` 分离真货与配景。规范 `cell`、所属 `owner`、视图局部 `position`、`kind/item_id/visual/footprint` 不受摄像机或取样次序影响。仅正式手动拾取核验原生 ID、归属、真实位置、距离和容量，然后登记顶层 `field_taken`；设备与远区不索引野外副本，读档拒绝区域夹带第二份账。发现地标从实际领取推导，不额外发放资产或增加持久化字段。
- **兼容与诊断。** v3 原几何、原生 ID 与恢复分母不换代；新空档用生成器 v4、存档外层继续 v42，旧读取流程恢复原生成版本。无浮航的 v4 复育兜底仅放开尚未可登的野外原生件门槛，不降低 100% 恢复条件。调试内部的主循环间隔、渲染回调、保存编码和写入分段不是 Android Surface 外部呈现数据，不写玩家档案或设备身份。
