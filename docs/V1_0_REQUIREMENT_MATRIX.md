# 《废物星球》1.0 需求与验收矩阵

后续世界设计见[开发总纲](DEVELOPMENT.md)和[验收清单](WORLD_ACCEPTANCE.md)。旧版的清场过闸、按编号开放等要求仅供复现历史版本。

最初核对基线：2026-12-14；证据已随本地集成更新至 STICK；[BK 证据核对](V1_0_EVIDENCE_REVIEW.md) 区分桌面、历史和发行。原始阶段 AB `9fe1834`，存档 v36，Godot 4.7.2。**暂不能按 1.0 发行。** [STICK 独立包](STAGE_STICK_ACCEPTANCE.md)已在一台 Android 16 设备上安装和启动。还缺完整 Android 验收、升级保档和公开分发许可；桌面也有待补的玩法和验收项。

## 判定口径

按同一提交内的[开发任务清单](废物星球_开发任务清单_v0.1.docx)逐条核对，共 27 项（P0 24 项，P1 3 项）。设计以 [GDD](废物星球_GDD_游戏设计文档_v0.1.docx)、[TDD](废物星球_TDD_技术设计文档_v0.1.docx) 为准，结合[独立开发路线图](ROADMAP.md)、[原设定对照](DESIGN_ALIGNMENT.md)及[阶段台账](RELEASE_TRACEABILITY.md)。任务编号和优先级沿用原件；暂定地图尺寸、游玩小时数等不直接作为硬性门槛。

- **桌面已验**：已有实际实现和针对该验收条件的桌面记录。只覆盖所列场景，不代表手机或正式发行通过。
- **部分**：已有实现，但缺一部分玩法、可靠性或必需的实测。**未实测**：缺当前构建的目标环境数据。**阻塞**：存在不能据此发布的前置条件。
- [AB 测试明细](ab/checks.json)记录 Windows 桌面 188/188 组、6,034 项计数断言，其中 5 组只有完成标记。下表的 `test_*` 对应 `tests/<名称>.gd`，新增用例见 [STICK 全量明细](stick/checks.json)。引用旧阶段时只采纳当时实测范围，不把不同批次的数字相加。[AC 独立全量](ac/checks.json)在同一玩法基线加验空档旅程后达 189/189 组、6,082 项。
- 主场景触点模拟、正常模拟命令旅程、预置资源的压力测试分别说明。桌面 `test_android`、签名验证、静态验包、预置试玩档都不能代替真机操作或空档开局。

## V0.1 至 V0.3：收集、制造与自动化

| 编号 | 优先级 / 对应设计 | 判定 | 实现及现有证据 | 仍需核对 |
|---|---|---|---|---|
| 01.1 | P0 / G01 | 桌面已验 | `core/simulation.gd`、`scenes/game/game.gd`；`test_core`、`test_scene` 覆盖 64×64 地图移动、障碍与镜头跟随限位。 | 目标机贴边走、连续过界，观察抖动和长帧。 |
| 01.2 | P0 / G02 | 部分 | `scenes/game/joystick.gd`、`systems/world/waste_index.gd`；`test_scene`、`test_core`、`test_android` 覆盖半推、松手、第二指和吸附去重。[STICK](STAGE_STICK_ACCEPTANCE.md) 加验摇杆移位时持续拖动和半速移动。 | 真机保持拖动时点菜单，验证释放、失焦及连续吸附。 |
| 01.3 | P0 / G02–03 | 桌面已验 | `core/simulation.gd`、`systems/progress/save_manager.gd`；`test_regions`、`test_persistence`、`test_core`。[20 区记录](V01_ACCEPTANCE.md)有第三区 127 格分批卸空、满载仍可移动、重启回访无重复。 | 当前 Android 版本跨区后杀进程再开，复核货舱、设备和地面余额。 |
| 01.4 | P1 / G12 | 部分 | `scenes/game/world_view.gd`、`scenes/game/game.gd` 有吸附粒子、音效和震动；`test_scene` 校验开关保存。 | 真机分别关闭和恢复两种反馈，实听、实触并记录连续采集帧耗。 |
| 02.1 | P0 / G03 | 桌面已验 | `core/recycling.gd`；`test_industry`、`test_auxiliary_recycling`。[加工记录](V02_ACCEPTANCE.md)覆盖满电基础批次最多 6 格、60 步、36 份出料上限和收取续作。 | 真机堵仓前后切后台，确认只交付一次。 |
| 02.2 | P0 / G04–05 | 桌面已验 | `core/industry.gd`；`test_industry` 覆盖最低量、等距稳定决胜、定向拒绝、概率归一、随机状态与重载。 | 在小屏上验证玩家能辨认实际扣料、产物与概率差异。 |
| 02.3 | P0 / G10 | 桌面已验 | `core/industry.gd`；`test_industry`、`test_merchant_economy`。[首区空档实跑](V02_ACCEPTANCE.md)做两件轴承、卖得 20 币、货舱 12→16 格；核对基础回购价。 | 不外推为所有商会及再生组合无套利，完整经济见 10.1。 |
| 03.1 | P0 / G04 | 桌面已验 | `core/production.gd`；`test_automation`、`test_automation_ui`。[图纸切版](V03_ACCEPTANCE.md)验证配方复用、在制快照、原料和仓位预留、重开续产。 | 手机中文命名与软键盘遮挡待验；[AV](STAGE_AV_ACCEPTANCE.md)已有一条能实际购买、定向改版并量产的轴承配方；其他设备许可仍与生产图纸区分。  [MALL](STAGE_MALL_ACCEPTANCE.md)新增可研究的常驻商城原图，原批仍按原版本；商会来源保留。 |
| 03.2 | P0 / G06 | 桌面已验 | `core/simulation.gd`、`core/field_station.gd`；`test_automation`、`test_fleet_field`、`test_fleet_replay`。[就近交货](STAGE_Z_ACCEPTANCE.md)覆盖永久设备、取消不扣料、预约、返航、满站回场和载货重开。 | 真机多机争抢、站点停发与重启在同一局连续复测。 |
| 03.3 | P0 / G07 | 部分 | `core/base_construction.gd`、`core/logistics.gd`、`core/sorting_network.gd`；`test_automation`、`test_sorting_network`、`test_field_station_journey`。已验选址、长度收费、过期报价、取消及堵塞保货。 | [双口分拣](STAGE_O_ACCEPTANCE.md)和[集运站](STAGE_Y_ACCEPTANCE.md)有设施及区域限制；[AF](STAGE_AF_ACCEPTANCE.md)补验本区空集运站付费迁址，[AJ](STAGE_AJ_ACCEPTANCE.md)和[AN](STAGE_AN_ACCEPTANCE.md)补验已拆线空辅助台、空精炼站的重新选址。[AS](STAGE_AS_ACCEPTANCE.md)补首区可建贸易柜台及实际售货。[BF](STAGE_BF_ACCEPTANCE.md) 补第一台太阳能合法地面选址、扣料、跨区供电和保留旧机位。[BU](STAGE_BU_ACCEPTANCE.md)补 38157 第四区仓线绕障定价、取消、堵塞跨区冷开及一次到账。仍未覆盖所有建筑迁拆、设备选址或其他区分拣。  [BV1](STAGE_BVA_ACCEPTANCE.md)验收辅助台当前游戏会话才可手动操作；不包含整台拆除。  [BV2](STAGE_BVB_ACCEPTANCE.md)补本区已断线空辅助台拆除和原址实做套件重建；不覆盖其他建筑的全部拆迁或 Android。 |

## V0.4 至 V0.6：世界、工业与生态

| 编号 | 优先级 / 对应设计 | 判定 | 实现及现有证据 | 仍需核对 |
|---|---|---|---|---|
| 04.1 | P0 / G01 | 部分 | `systems/world/region_generator.gd`、`scenes/game/world_view.gd`；`test_seeded_world`、`test_seed_journey`、`test_render_chunks`。[选种与连续世界](V044_ACCEPTANCE.md)验证旧图指纹、三个种子的 180 个边界方向及 8×8 显示缓存。 | [AI](STAGE_AI_ACCEPTANCE.md)完成污染数据按页更新与像素对照；[AP](STAGE_AP_ACCEPTANCE.md)完成西水冷清单按需取页；[AT](STAGE_AT_ACCEPTANCE.md)减少少数陆区冷生成失败尝试的浪费；[AX](STAGE_AX_ACCEPTANCE.md) 未访问程序邻区只构造只读预览，自然过界及双宽像素对照通过；[BB](STAGE_BB_ACCEPTANCE.md) 冻结五种子的 85 张程序图及 5,440 页，重构后与旧版一致；[BC](STAGE_BC_ACCEPTANCE.md) 在未探索冷邻区按页生成陆地显示，保持过界结果和双宽画面；[BJ](STAGE_BJ_ACCEPTANCE.md) 补实际视野岸线页与进入复用；[BO](STAGE_BO_ACCEPTANCE.md) 增加活动陆废查询细桶的按需装卸和同种采集/读盘对照。[BP](STAGE_BP_ACCEPTANCE.md)让活动与驻留污染权威现值在首次改变时按页分配，实走、存读和双宽实绘同值。[BQ](STAGE_BQ_ACCEPTANCE.md)首次星球面板不再预建 17 张未探索程序图，保留真实清单并通过双宽过界。[BR](STAGE_BR_ACCEPTANCE.md)正式程序区改用紧凑边带叠加，不在正常游玩中常驻第二幅叠边行；双宽回访、存读与移动结果不变。[BS](STAGE_BS_ACCEPTANCE.md)冷读非当前区和驻机恢复不再展开远区整图，旧档、首次完工、三槽与多种子独立对照通过。[BTb1](STAGE_BTB_ACCEPTANCE.md)补选档、暂存校验和正式继续共用的当前区按需地表，v40 保持不变，小地图仍实扫；[BTb2](STAGE_BTC_ACCEPTANCE.md)补正式跨区、选区及已访邻区的按需路径，实走、双宽画面与存档对照通过。显式整图兼容、小地图实扫和正式热图仍保留；不外推为全星球流式、整区内存或 Android 已验。  [COLD](STAGE_COLD_ACCEPTANCE.md)补证种子 42 空槽走完 20 陆区与西水的正式选区路径；不宣称无需整区扫描。 |
| 04.2 | P0 / G02–03 | 桌面已验 | `systems/world/waterways.gd`、`core/water_skimmer.gd`；`test_waterways`、`test_water_navigation`、`test_skimmer_deep_journey`。[首区河湖海](V04_ACCEPTANCE.md)与[西岸潜航](STAGE_UV_ACCEPTANCE.md)验证缺装禁入、换形、上岸和专属交料。 | [AD](STAGE_AD_ACCEPTANCE.md)补验合法侧移返航与地图缓存；不把西水 15 浅件、8 深件外推为每个水域都有专属作业。实机验收下水、满载返航与重开。 |
| 04.3 | P0 / G06–07 | 桌面已验 | `systems/world/remote_bases.gd`、`systems/world/freight.gd`；`test_freight`、`test_station_network`、`test_station_network_offline`、`test_field_station_journey`。[全区集运](STAGE_AA_ACCEPTANCE.md)覆盖驻留、远停、在途照送、空站拆除及 20 区预置负载对照。 | 分清跨区货运和集运站本区回送。[BL](STAGE_BL_ACCEPTANCE.md) 另验真实冷启动跨区单次到货、已清页和机位状态；20 区 340 台为合成压力场景，非自然开局或手机长测。 |
| 05.1 | P0 / G05 | 桌面已验 | `core/industrial_catalog.gd`、`core/auxiliary_recycling.gd`；`test_multistage`、`test_workbench_journey`、`test_auxiliary_journey`。三级无环制造、品质加成、实际扣套件的[升台](STAGE_F_ACCEPTANCE.md)和[建台](STAGE_S_ACCEPTANCE.md)。 | [BA](STAGE_BA_ACCEPTANCE.md) 验证闲置精密转子按指定品质实拆并回收两份金属，[KIT](STAGE_KIT_ACCEPTANCE.md) 补验库存制造台套件逐件拆回普通转子。其他成品仍按各自规则处理。现有建筑样本也不等于所有可制造建筑；分布式扩建另见 03.3。 |
| 05.2 | P0 / G04/G09 | 桌面已验 | `core/material_equivalence.gd`、`core/production.gd`；`test_substitutions`、`test_renewable_industry`。[纤维精制](STAGE_D_ACCEPTANCE.md)验证 3 树脂替 2 塑料、图纸实扣与原废耗尽后的再生产。 | 只证明已有等效映射；不推断关键原料都可直接替代，长期购买力见 10.1。 |
| 05.3 | P0 / G08 | 桌面已验 | `core/power_system.gd`、`core/powered_work.gd`；`test_power_grid`、`test_power_journey`、`test_biomass_journey`。已验零需求、停电可移动、统一降速、恢复余量与[按实际燃料点火](STAGE_P_ACCEPTANCE.md)。 | 当前构建真机多区域混合负载下检查功率、瓶颈提示和温升。 |
| 05.4 | P0 / G10 | 桌面已验 | `core/merchants.gd`；`test_trade_journey`、`test_trade_contracts`、`test_kelp_sale`。[商会](STAGE_E_ACCEPTANCE.md)和[海藻](STAGE_AB_ACCEPTANCE.md)覆盖到访、阶梯价、可选订单、底价、保留、预留、钱包上限和旧报价失效。 | [AC](STAGE_AC_ACCEPTANCE.md)补验四种子空档首笔自动成交，各实收 3 币；成就归类另见 10.2。  [MALL](STAGE_MALL_ACCEPTANCE.md)验证常驻商城图纸的独立付款、取消和失败回滚。 |
| 06.1 | P0 / G09 | 桌面已验 | `systems/eco/ecology.gd`、`systems/eco/meadow_habitat.gd`；`test_biome_habitats`、`test_biome_journey`。[生境记录](STAGE_H1_ACCEPTANCE.md)覆盖 15 个自然陆区与西水的适配、购买投放、繁殖上限与持久化。 | 与五个工业区的治理区分；不把装饰物或局部画面当全图物种验证。 |
| 06.2 | P0 / G09 | 桌面已验 | `systems/eco/fiber_harvesters.gd`、`systems/eco/kelp_farm.gd`、`systems/eco/industrial_remediation.gd`；`test_renewable_industry`、`test_harvester_journey`、`test_kelp_sale`、`test_industrial_remediation`。已验无原废生产、留株、库存留量、真实发电消耗和环保治理。 | [AC](STAGE_AC_ACCEPTANCE.md)补验非预置路线攒料、装机及首笔收入；长期回本和配方替代边界另验。 |
| 06.3 | P0 / G09/G11 | 桌面已验 | `systems/eco/planet_recovery.gd`、`systems/eco/planet_tracker.gd`；`test_planet_journey`、`test_planet_recovery`、`test_ending_storage`。[首达记录](STAGE_H2_ACCEPTANCE.md)验证 20 陆区加西水按面积汇总；默认种子无注资流程验了真实首达、落盘、回落复治和继续经营。精确 99.999% 舍入与写盘失败属于单独构造的边界态；[AK](STAGE_AK_ACCEPTANCE.md)已补默认种子无注资、自然繁殖的桌面冷续玩首达、取消与通关后贸易。 | 真机分别在首达前、落盘后、回顾中切后台并重开，核对同一份档案，不将显示值当达标。 |

## V0.7 至 V1.0：可靠性、体验与发行

| 编号 | 优先级 / 对应设计 | 判定 | 实现及现有证据 | 仍需核对 |
|---|---|---|---|---|
| 07.1 | P0 / G11 | 部分 | `systems/progress/offline_policy.gd`、`systems/progress/offline_settlement.gd`；`test_offline_policy`、`test_offline_journey`、`test_live_resume_journey`、`test_kelp_sale`。有 0、12、超 12 小时与回拨边界、[历史长测](STAGE_G_ACCEPTANCE.md)、[桌面热恢复](STAGE_Q_ACCEPTANCE.md)及 AB 90 秒在线离线对照。 | [AW](STAGE_AW_ACCEPTANCE.md) 对 v39 的两区集运、供电、制造、海带收售做 12 小时桌面对照，45 字段一致；更广货运和商人组合仍需继续覆盖；Android 冷热恢复、取消与再开不重复、报告可读性待验。 |
| 07.2 | P0 / 全局 | 部分 | `systems/progress/save_codec.gd`、`systems/progress/save_manager.gd`；`test_slots`、`test_persistence`、`test_resume_storage`、`test_kelp_sale`。已有损坏回退、未来版本拒写、写盘冲突、旧档迁移和 v36 默认停卖。 | [AY](STAGE_AY_ACCEPTANCE.md) 在冻结 AO、AV 独立盘各通过 12 组主备轮换边界回放。Windows 文件占用阻止第一次改名时，当前主档字节保留但旧备份可能丢失；[BG](STAGE_BG_PROOF.md) 在冻结 AV 证明事先独立保留的上一代可显式恢复到空测试槽；并未启用旁路或修复原保存。[BI](STAGE_BI_ACCEPTANCE.md) 只按实际来源复核区分重试和重新选档；[BM](STAGE_BM_ACCEPTANCE.md) 对三个确定边界中断自建 Windows 测试进程并冷开，均未重结；不推论强停任意内部时刻、断电、并发或 Android。  [BV1](STAGE_BVA_ACCEPTANCE.md)验收辅助台手动权限不混入自动继续，归档恢复和回滚后可再次操作；并非跨进程互斥。  [MALL](STAGE_MALL_ACCEPTANCE.md)附原生 v40→v41 显式保存与旧程序锁档检查，主备文件不变；非真机证据。 |
| 07.3 | P1 / G12 | 部分 | `scenes/game/hud.gd`、`scenes/game/joystick.gd`；`test_preview_safe_area`、`test_live_resume_input`、`test_kelp_sale_ui`。已有安全区、第二指与 960×576、1272×576 部分面板记录。[STICK](STAGE_STICK_ACCEPTANCE.md) 在两种画幅复测了[阶段 A](STAGE_A_ACCEPTANCE.md)的西南海图遮挡，停船与半推时角色区域和隐藏摇杆的对照画面一致。 | Android 实测持按及回位，关注手指是否妨碍观察。[美术清单](ART_ASSET_BACKLOG.md)要用正式场景而非样片核对，覆盖刘海、长屏、软键盘及管理菜单。  [HUD](STAGE_HUD_ACCEPTANCE.md)补常规 960 宽制造台铭牌避让，1272 保持原样；极窄安全区限制和真机触控仍单列。 |
| 07.4 | P0 / 全局 | 未实测 | `systems/progress/telemetry.gd`、`bench_frontier`、`test_fleet_replay` 有桌面入口；[V0.1 的 90 秒旧机短测](V01_ACCEPTANCE.md)仅说明当时构建。[BE](STAGE_BE_ACCEPTANCE.md) 扩展调试帧统计、验证桌面记录链，不启用正式包采集。 | 当前 APK 在目标 Android 机持续运行，记录机型、系统、构建摘要、平均 FPS、P95、最长帧、内存、温升、加载与过界耗时；30 FPS 只是初测目标。 |
| 10.1 | P0 / G04–10 | 部分 | `test_planet_journey`、`test_second_seed`、`test_resilience_journey`、`test_merchant_economy`。默认与 38157 两条正常指令路线都清完 20 陆区和西水；前者经主场景落盘，后者是 JSON 快照恢复。0 与 2147483647 为[阶段 I](STAGE_I_ACCEPTANCE.md)额外运行；[阶段 J](STAGE_J_ACCEPTANCE.md)验证一种清空后零余额救援。 | [AC 四种子首笔实际收入](STAGE_AC_ACCEPTANCE.md)已验证；这不是全图通关。[AG](STAGE_AG_ACCEPTANCE.md)验证没造水域模块时的真实破产自救；[AL](STAGE_AL_ACCEPTANCE.md)补验双岸停用生物质机仍有工业负荷时的零资产恢复；[AU](STAGE_AU_ACCEPTANCE.md)补验救援后升二级工作台导致的另一条真破产路线；[AR](PRESSURE_SEED.md)比较 12 个候选的第 4 区自筹压力，胜者 4096 另从隔离空槽真实达标和继续经营；其余 11 个不作全程结论。[BK](V1_0_EVIDENCE_REVIEW.md) 列五个已达标的不同种子与不同存档入口。[BH](STAGE_BH_ACCEPTANCE.md) 补验 2024 真实 100% 后海带专项自动回本及异区冷继续，只覆盖西水专项，不代表全星球投入回收。  [COLD](STAGE_COLD_ACCEPTANCE.md)补证种子 42 的 88 格对照样本、实收、首达 100%、冷继续与再经营；不外推所有种子或实机。 |
| 10.2 | P1 / G11 | 桌面已验 | `scenes/game/tutorial_guide_panel.gd`、`systems/progress/milestone_journal.gd`、`scenes/game/planet_recap.gd`；`test_guide_panel`、`test_history_journey`、`test_planet_recap`。[阶段 I](STAGE_I_ACCEPTANCE.md)有可跳过三步教学、五类能力、十二项首遇、首达地图和可继续的回顾。 | [AE](STAGE_AE_ACCEPTANCE.md)已验海藻手卖、自动、离线首卖；[AM](STAGE_AM_ACCEPTANCE.md)把规则写明为首造陆地清扫机；[AO](STAGE_AO_ACCEPTANCE.md)补了可跳过的首台陆机教学；[BD](STAGE_BD_ACCEPTANCE.md) 用真实空槽跑完首次达标、九帧回顾、跳过、重播，并在原星球继续经营；移动端触控仍待验。 |
| 10.3 | P0 / 全局 | 阻塞 | [STICK](STAGE_STICK_ACCEPTANCE.md) 仅在 V2302A 独立安装、设备端验包并启动。未验证旧包升级。[阶段 Y](STAGE_Y_ACCEPTANCE.md)只有独立预览包 preview.3（v34）签名及静态验包；不是 AB 或正式升级包。[来源清单](ASSET_PROVENANCE.md)列出 668 张图、5 段声音缺公开分发依据。 | 逐件或按批取得授权依据或替换并复核；确认渠道、签名、权限和包名。在有备份的授权设备上验证正式安装、同签名升级及保档。不能以预览包或卸载重装代替。 |

## 后续如何更新

1. 在隔离档跑 [AB 复测入口](STAGE_AB_ACCEPTANCE.md)和对应专项。新记录注明代码提交、引擎、种子、是否预置、真实操作入口、断言数和失败项。使用边界种子时单独记录 `test_second_seed.gd` 的 `--audit-zero` 或 `--audit-max`，不将额外运行混入 AB 总数。
2. 把 [AC 及后续实际结果](PROGRESS.md)按任务编号补到本表，未验项保留。每一阶段验收后单独提交，标明涉及的存档版本。桌面绿灯不自动关闭真机项。
3. 正式发行前按[真机手测清单](PREVIEW_ANDROID_MANUAL.md)逐项记录结果，另核正式包与目标渠道要求。不得以覆盖玩家原始档、卸载旧包或跳过许可核查换取通过。
## 当前环形候选验收补充（v42）

本轮运行基线 `9b25a32` 的增量证据见[环形世界集中测试记录](WORLD_CANDIDATE_QA.md)。以下是当前候选证据，不覆盖上表的历史事实或发行状态。

- **10.1**：2024、38157、4096 三个种子都在 2048×1024 的隔离空档实际驾驶、经营和治理，20 处真实到访、原生废品归零、精确恢复值 10000/10000；冷重开后继续生产出售，首通不重复。是桌面无头正常命令，不是手机触控、所有种子或每一种难度的承诺。
- **03.3、04.1、W15**：付费跨缝仓线实际派送和重开已核；仍需独立核对经线附近真实选址、设备路线与驻留归属。不能把装配夹具当作两侧从新档建站的旅程。
- **07.1–07.4、10.3**：桌面有追加离线和候选保护证据。当前候选的目标手机真机长测、W16 两尺寸对照、同签名升级与保档、正式签名和分发许可仍未关闭。较早 STICK 的独立包不是 v42 的升级证据。

### 最新 Windows 证据收口

`96359fe` 的正式桌面回归 **259/259**、Python **129/129**，证据见[集中测试记录](WORLD_CANDIDATE_QA.md)。01.4 补了普通处理场出料动效实帧；03.3 实测堵仓退包及保存后才反馈；07.1 分开仓口交接和真正入库；07.2 补了 Windows 普通保存与两种主档条件的手动归档单一占用。10.1 的 4096 冷续整链在最新运行码复验，通过；原规范要求多个种子通关并避免明显经济死局，不要求证明所有种子或绝对极端路线。仍不得关闭真实 Android 体验、同签名升级与分发门槛，也不得把跨缝物流当作清扫机可跨经济区借道。
