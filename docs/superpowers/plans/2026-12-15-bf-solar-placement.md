# BF 自选太阳能场址 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在已到达区域的空机位上，用正式地图选点、确认扣料和存档完成一台实体太阳能的建造。

**Architecture:** 在现有区域机位行上扩展可选坐标，不另立电网、建筑清单或远区副账。空间合法性、资源和机位归核心；UI 只发请求并在持久化通过后显示成功。

**Tech Stack:** Godot 4.7.2，GDScript，现有 `tests/run_tests.py` 和独立测试档。

**Spec:** [BF 首次自选地块建太阳能](../specs/2026-12-15-bf-solar-placement.md)。此文仅是评审方案；未实现、未验收，不是运行授权。

## Global Constraints

- 以实现当天已验父线为准，先固定其版本号、文件摘要及旧读者副本。以下函数名为拟议接口；行号只定位到 AV v39。
- 每区共用唯一机位；太阳能额定 24，实扣 3 金属、2 塑料，按区域倍率并入同一电网，无币费、货运或新产线。不得降低现有测试门槛、扩大已有机型或挪用生产预留。
- 评审通过后按红测 → 最小实现 → 同一红测转绿 → 合并冻结验收执行。代码、UID、注册、证据和文档由主线统一封板，一阶段一次提交。没有真机或发布结论。

## Review Focus

1. 旧附场数据没有坐标，仍只占旧机位；同区换场不得带走新地面太阳能。
2. 先装再建、先建再装、异区同坐标、远区缓存命中都按本区实际布局核验。
3. 玩家选点时未付费；材料被图纸预留、换档旧报价、双触和保存失败不能扣第二次。
4. 热恢复、冷继续、暂停租约和相邻区域预览都不能手动安装，正常离线自动调度不受影响。
5. 新档必须阻止老版本误回退；未来顶层或锚点协议的主档、备份均不得被覆盖。

## 1. 先锁格位和交易语义

**改动边界：** `core/refinery_sites.gd`、`core/base_construction.gd`、`core/power_system.gd`、`core/simulation.gd`、`systems/progress/save_manager.gd`。新增 `tests/test_solar_placement.gd`。不改 `core/power_grid.gd` 的出力、燃料和余数算法。

- [ ] 写失败用例：`query({"kind":"solar_site_quote","position":p})` 对合法地块有报价，`submit({"type":"place_solar","payload":q})` 后同区只能有一台；旧三键 `power_install` 不得接受附加位置。固定与选址两个入口先后各试一次，不可双占。
- [ ] 拟由 `PowerSystem.position_for(level:int) -> Vector2` 返回当前机位的格心或 `Vector2.INF`。在 `RefinerySites.validate_solar(world,map,pos,live:=true)` 复用 `_validate_footprint` 及三个现有场址互斥；反向接入 `validate`、`validate_auxiliary`、`validate_field`、`BaseConstruction.valid_depot_site` 和 `validate_site`。静态验证不以临时角色、设备和拾取物位置拒绝旧存档，仍查废品与固定景物。
- [ ] 报价绑定已激活的当前世界、区域种子、机位修订、格心、材料成本和预留后可用量。提交只接受重新计算的同一单，检查成本后再一次性扣料、补锚点、走现有 `_changed`。单纯查询、切换候选点、不成功的提交均不得写标记或派成功事件。无须每一模拟步都使报价失效。
- [ ] 报价和安装入口拒绝 `_preview_level`、`pending_continue`、`resume_lock`。防模型直调：在会话绑定时验证所有者，或以成功装机的非持久标记让 `SaveManager._pending` 拒绝被污染候选；不得把正常电网调度误判为手动操作。覆盖冷、热两条有正时长的正式结算、直接越过 UI 调用、正常对照、取消租约、旧世界和跨档同坐标。保留 AV 生产及已有柜台和工作台保护。

## 2. 再锁存档、远区和回退

**改动边界：** `core/world_state.gd`、`core/power_system.gd`、`systems/progress/save_codec.gd`。新增 `tests/test_solar_placement_storage.gd`。只扩全局 `power.sites` 的太阳能行。

- [ ] 先在旧读者复验高一个版本的主备双向锁槽；再写新读者失败用例。按规范启用新顶层版本和 `solar_anchor` 协议 v1。拒绝旧版行夹带位置、放错账本、区域别名、重复行、其他机型、非整格或失效地形；未知协议进入现有未来档保护分支。切勿只把 `row.size()` 放宽。
- [ ] 远区缓存不能跳过新增锚点：参考 `save_codec.gd:685–717` 的 `needs_station`，只对有锚点的区域强制重建真实布局。先恢复全局电网及站点，再用本次已恢复的精炼站、辅助台和集运站做一次最终对照，不能只依赖临时区域世界里的空全局账。只改锚点、不改已经缓存的区域行，造一个重叠坏档验证必须拒绝。
- [ ] 同一受控档比较迁场、区域往返、同刻二次重开、离线和在线；坐标和机组 ID 保持，功率只计一次。旧父版隐式太阳能对照：AV 的 `test_power_journey` 真实旅程在 7748 步留下主备同摘要 `4bdff1cd3019c6f14b9c30511647b9d9a7c28f2e4858da98585165b8f2e32a3d`，首区只含 `kind=solar, enabled=true`。若父线更新，另留其真实旧档。
- [ ] 用新代码实际写出的选址档跑旧二进制对应的**旧游戏源码**，而不是把新读者常量临时改低。正常父版测试档和新档交换主备，两次检查拒绝继续、拒绝自动保存、文件字节不变；新读者相反方向验证真正旧档，留取前后摘要。不得读任何玩家目录。

## 3. 接地图与触控，最后跑真实旅程

**改动边界：** `scenes/game/power_panel.gd`、`scenes/game/game.gd`、`scenes/game/world_view.gd`，必要时仅增加 `workshop.gd` 的选址请求转发。新增 `tests/test_solar_placement_ui.gd`、`tests/test_solar_placement_journey.gd`。不重排其他面板。

- [ ] 先验 UI 无入口的失败。新增独立 `solar_site` 布局状态，接 `_start_layout / _layout_tap / _confirm_layout / _cancel_overlay`。复用已有 `solar_array.png` 和格位提示；虚影不能画成仓、站或线路。标示唯一机位、费用和无电缆，原“安装预览”触点与行为不变。
- [ ] 在 `layout_confirm_drawn` 生效后才允许提交。提交前保存完整快照；UI 在保存成功后才派发回执和刷新机位。复用 `SaveManager.rollback_unwritten` 恢复失败事务，清旧单、重新绑定现场视图。只在临时测试档阻塞 TEMP，核对主备摘要、供电、材料、预留、进度、治理和历史不变；重试一次成功。触控测 960×576、1272×576 的失焦、返回、同帧误触、关页及切档。
- [ ] 真旅程继承 `test_power_journey.gd` 的 `_grid_story`，覆盖 `_install` 的选择与确认，勿跳过原后续的基础电关闭、太阳能关闭和工坊退出。用 HUD 和按钮选地，若区域太远，先用摇杆行至附近，不平移镜头冒充玩家。自然过闸后沿已开道路返程复核实体位置。日志分开记录种子、模拟步、坐标、扣料、三线出力、跨区与重开。夹具不代替旅程。
- [ ] 每组在独立导入的临时副本、独立测试配置中执行 `godot --headless --path . --fixed-fps 60 --script res://tests/<上述脚本名>.gd`。先红后绿，实测后才由主线登记准确项数和 UID，旧套件不删不改。全量复核含旧电源、全部建造及迁址、远区缓存、图纸、贸易、离线和首达归档，再按同一冻结文件清单验收。同步范围、接口、证据和遗留，不宣称全建筑已自由放置。
