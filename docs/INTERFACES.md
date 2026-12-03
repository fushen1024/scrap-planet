# 废物星球模块接口契约

本文件给 V0.1 的两条开发线提供联调约定。签名为拟实现的 GDScript API，任务清单保留各版本的功能范围。新增公共类型和字段时，维护该表及受影响的调用示例。[TDD](废物星球_TDD_技术设计文档_v0.1.docx) · [协作流程](COLLABORATION.md)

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
