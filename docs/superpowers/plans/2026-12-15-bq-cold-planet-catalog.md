# BQ · 星球面板的冷陆区清单 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 第一次从地图打开星球进度，仍取得全星球真实清单和生态目标，但不构造或缓存 17 张未访问程序区的整幅地表；关窗后仍可走原来的冷邻区按页预览。

**Architecture:** 每区只选一次真实生成计划。清单校验与生态描述同步消费同一份临时数据，不用清单填满正式地图缓存，也不抢占相邻区的两个预览槽。只保留原有的星球事实模板；不改变进入地图后的正式地形加载。

**Tech Stack:** Windows、Godot 4.7.2、GDScript、v40；设计基线 BO `14d0610ca6b22211758d0e9b72fa990390886b15`。BP 若先合入，须在实际父树重新验证，不能用 BO 计数代替。

**Spec:** 原 GDD G01 ¶26、109，TDD ¶26、32–35、48、90，开发任务 ¶78–80；[04.1 复核](../../V1_0_EVIDENCE_REVIEW.md)、[现状](../../V1_0_REQUIREMENT_MATRIX.md)、[BB](../../STAGE_BB_ACCEPTANCE.md)、[BC](../../STAGE_BC_ACCEPTANCE.md)、[AP](../../STAGE_AP_ACCEPTANCE.md)。

## Global Constraints

- 20 个 64×64 陆区、独立西水；同种子、版本、实际重试盐、接壤、资源及位置不变。整区分位采样、可达性和完整洪泛仍然需要，不能把“没有地表行”称为零计算、整星球流送或手机达标。
- 不存计划、配置或可变模拟对象到模板，不把无行配置传进正式加载/存档，不改生产规则、触控、当前地图、污染模块、模板键/上限或旧断言。只用新进程、私有 APPDATA/LOCALAPPDATA/临时目录及 SaveManager.use_test_directory()，不读玩家目录。

## Review Focus

1. 新进程真冷打开；不靠先生成对照图或清缓存制造假冷。
2. 已有热图及等待提升的邻区不被改写、抢占或提前提升。
3. 有重试、巨石压水、岸边覆盖、孤岛的地图，草地、干地、水生池及锚点顺序保持。
4. 取样失败不发布半个模板；打开面板不推进生产、解锁、种群或重复首达。
5. 不把面板代价转移为接缝长帧或把整图换名放入其他常驻容器。

---

### 1. 先冻结旧结果，并从正式入口复现

**Files:** 新建 `tests/test_planet_land_catalog.gd` 及 Godot UID。外部对照、计时与原始日志留在隔离工程，不注册为生产依赖。

- [ ] 在单独的旧版进程冻结 0、2024、38157、790、2147483647 的 85 个程序区：map_id、实际盐/尝试、阻挡和废品有序记录、景物、Rules.profile 的全部 traits/anchors 和回退标记、污染基准字节与初始总量、星球报告。另以 test_planet_tracker 的首达临界夹具记录档案及同档再读。对照用旧算法，不从候选回填。
- [ ] `_cold_panel` 参考 test_seed_journey.gd:25–30,152–156，空槽按键选 38157；参考 test_planet_panel.gd:13–18,34–46，从地图实际按星球按钮，不能仅调用评分器。入前断言该种子程序区键、候选键和 PlanetTracker._templates 对应键均不存在；入后核对 live 与 sim.query({"kind":"planet"})，面积 84992、21 地、未访状态、原快照及再次打开一致。额外以默认种子核对 1335 件和 23 件西水。
- [ ] `_after_close` 关窗后同种子运行 test_land_pages.gd:23–49 的 3→4 接缝夹具：邻区无整行、无正式缓存、有计划；真实摇杆过界后盐 1803844358、78 件，叠边行 hash 3447987579，真实提升只发生一次。夹具不是从空槽自然解锁的证据。
- [ ] 先在旧树运行 `godot --headless --fixed-fps 60 --path . --script res://tests/test_planet_land_catalog.gd`。要求既有事实成功，未访整图增量应为 0 与仍可冷预览两项真实失败；不接受编译错误、无效前置或重放旧日志。

### 2. 不升格、不挤占的冷陆区读取

**Files:** `core/config_loader.gd`、`systems/world/region_generator.gd`、`data/biome_habitat_rules.gd` 及上述测试。

- [ ] `_mixed_cache` 用另一种子先装一张热图、两张预览（其中一张已生成景物），保存各键次序及内容。故意修改外部投影，读取清单后核对热图与候选原样，清单不可反写它们。测 790 第 12 区重试 4 次获选 933259215；负索引、越界和非法种子拒绝。
- [ ] 增加 `ConfigLoader.catalog_land(i: int, seed_value: int, scenery: bool) -> Dictionary`，失败返回 {}，成功返回 {config, plan}。优先只取 _levels 深副本；手工图用 _build_level_config(i, seed_value) 读取原配置；冷生成图取 _pending_land 的独立 plan.copy() 或以 _generation_params 和 RegionGenerator.plan(params, true) 选一次盐，用 _build_level_config(i, seed_value, plan) 读规范元数据。需景物时复制既有完整景物，或 _add_scenery(cfg, plan) 用同一随机序列（config_loader.gd:455–602）。不得调用会淘汰/提升候选的 preview_land、preview_scenery 或正式程序区 loader。
- [ ] 手工/热图返回 null 计划；保底或非标准生成图只把当前计划 materialize 一次，补 terrain_rows、按旧逻辑处理景物并走原完整校验，不重选盐。保底单列，不混入普通冷图的零物化证据。
- [ ] `_ordered_profile` 先固定旧摘要，另测缺行无计划、错盐、错尺寸、孤岛、手工图和保底；原有 `Rules.profile(cfg)` 仍严格验证完整行。只有配对的合法程序图才接受可选的 `plan: RegionGenerator.RegionPlan = null`，校验 map_id、实际盐、尺寸和来源；原始入口不接受缺行伪配置。
- [ ] 增加 `RegionPlan.substrate(x: int, y: int) -> String`：复用 _window:152–171 优先级，先铺装（含覆盖水面的巨石），再水、平地，再同一 Float64 采样依次比较 q_asp 和 q_grass；其余干地仅在底物判断中等价为 "."。不分配持久全图分类表。
- [ ] 只在原 _survey 循环中区分读取来源。冷图用 Border.apply 的 deferred 补丁；内圈先以 plan.is_water 判邻水，仅给可落位格计算原底物，补丁不能覆盖水/铺装。双层均草才进 grass、均干才进 dry、bank 看最终地表。保持 DIRS、入队 visited、used 只跳落位、首次见水字典顺序、_covered 及 _build 的前 80 格抽取、pop_at 和随机序列。旧入口仍用真实行。复跑有序比对，禁止用排序掩盖锚点变化。

### 3. 一次消费清单和模板，失败不发布

**Files:** `systems/eco/planet_recovery.gd`、`systems/eco/planet_tracker.gd` 及上述测试。

- [ ] `_abort_and_retry` 让第 4 区回调返回 false，检查无 _catalog、_seed 未绑定、没有已发布模板，原实例重试成功。再切第三种子，模板至多 2 份；第一局进度、已开预览、存档仍独立。
- [ ] `PlanetRecovery.setup(world_seed: int, inspect: Callable = Callable()) -> bool` 保留旧调用，拒绝非空失效回调。原 31–55 行每次只取一份 catalog_land，清单检查通过才同步 `inspect.call(cfg, plan, item)`；严格 true 才继续，失败放弃局部结果。独立清单不需要景物。西水 WestPages、实际件数、负坐标面积与提交顺序保留。
- [ ] `PlanetTracker._prepare` 冷路径以 `_read_zone.bind(zones)` 取代二次加载；`_read_zone(cfg: Dictionary, plan: RegionGenerator.RegionPlan, item: Dictionary, zones: Dictionary) -> bool` 使用配对 profile、核对工业属性。首岸仍用 WorldState.setup 与 Rules.west_water；其余按 world_state.gd:193–206 的配置顺序构造一次临时 PollutionField，逐件 stamp(pos, 0.55, 2.0) 后 mark_baseline，沿用 copy_baseline 和 _dirty_total。仅全部成功才按原键发布；不改 _measure、_possible、历史档案或共享库存。
- [ ] 重跑新组，必须 0 失败。另在独立计数镜像监视 RegionGenerator.plan、RegionPlan.materialize、_window 与各缓存内容；普通冷面板每程序区选一次、零整图/地表页、重复打开无新生成。缓存为空本身不是证明。非计数镜像复核旧版 85 区、地图身份、存读及 960×576 和 1272×576 双宽实绘。

### 4. 独立验收后再决定是否合入

- [ ] BO 记录 `docs/bo/checks.json` 的以下 22 组计 824 项（非本轮运行结果）；新组另计。逐组运行 `godot --headless --fixed-fps 60 --path . --script res://tests/<name>.gd`，核对计数、退出码及错误日志。

  `test_planet_recovery test_planet_tracker test_planet_panel test_planet_integration test_planet_journey test_planet_recap test_natural_planet_recap test_lazy_west_water test_biome_habitats test_biome_ecology test_biome_integration test_biome_visuals test_land_pages test_shore_pages test_virgin_region_preview test_region_plan test_seeded_world test_world_integration test_terrain test_pollution_chunks test_active_waste_pages test_cold_region_precheck`
- [ ] 正式面板、原已采区清单和冷过界各测，计时不加插桩。先 A/B 各预热一次，按 ABBA 各段 6 个新进程，A/B 各 12 份，记录首次开窗、再次打开、关闭后预览、进入单步和总计，排序第 6、12 项分别报告 p50/p95，标明小样本 p95 为最大值。保留原始数据，若出现实质退化、计数不符或事实差异则停在实验分支，不降门槛。
- [ ] 主线统一核对实际父树、注册测试、冻结全回归，验收后只做一个本地阶段提交。不自动推送、签名、安装或发布。
