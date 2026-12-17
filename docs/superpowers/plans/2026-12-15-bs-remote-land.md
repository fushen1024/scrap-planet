# BS · 冷读远区与驻机重连 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 从存档菜单、继续游戏、自动保存校验、离线候选及驻机/货运重新开工时，不再为已访问但非当前的标准程序区预先构造或缓存 64×64 原始地表和叠边整图。

**Architecture:** 两处需要真正恢复远区的调用共用一个私有静态装配器。只借可信来源的原生布局和生态事实；每次新建世界、道路、场址和水路，仍走本次存档的原验证顺序。已选中的正式当前图、跨区和回望接口不变。

**Tech Stack:** Godot 4.7.2、GDScript、Windows 独立用户目录。父树 BR `88ce8cb725e52ddf8dd11c9157099c7eea012408`，仅在独立工作树开发。

**Spec:** 原设计 G01 ¶26、109，技术设计 ¶26、32–35、48、90，后续任务 04.1 ¶78–80；仓库 docs/V1_0_REQUIREMENT_MATRIX.md、docs/STAGE_BQ_ACCEPTANCE.md、docs/superpowers/plans/2026-12-15-br-active-land-surface.md 及 BR 验收记录。草案不作为已完成证据。

## 全局约束

- 保留 v40 与 v3–40 原迁移/拒绝行为，不加序列化字段，不变更 Mapper、玩家、命令、价格、场址规则、时序、轮换或失败保护。版本由顶层传入；普通驻机只读已迁移区域。
- 允许手绘 1–3、旧 test_map、兜底、已热图、非标准布局走原完整路径。只对有正确来源的 4–20 区、64²、非兜底、实际重试盐 (seed)、有 generator_attempt 的远区生效。
- SaveCodec.decode:554 当前地图仍返回完整 config；选档、历史复核和西水可能合法读取当前程序区或手绘区。不可要求「压根没有完整图查询」。按 (world_seed, generator_version, index) 和所在阶段分别计数。
- 不更改 Simulation._change_level、GameRoot、WorldView、SaveManager、编解码外部签名、活动地图配置/公开 Loader 接口、BC 邻区投影语义、原始本地或手机存档。不可提前提升或淘汰 pending，也不叫它替正式区域恢复状态。
- 独立测试只用私有 APPDATA、LOCALAPPDATA、TEMP、TMP、XDG_* 和 SaveManager.use_test_directory()，真实路径不触碰。保留原测试断言和历史发行清单。完整验收后由主线一次本地提交，不推送。

## BS2 复扫回归与边界

BS1 的 17 项上限只覆盖一个世界。独立三槽对照中，二次选档又生成并淘汰了 51 项，未插桩中位耗时由 BR 的 346360 μs 增至 1129828 μs。BS1 因此停用，保留该次归档与原门槛。BS2 对齐原 ConfigLoader.MAX_CACHED_LEVELS = 60 所容纳的三个完整世界，排除各自 1–3 手绘区，仅把全局静态收据上限改成 3 × 17，不另建槽位缓存，不改任何验证和登记路径。

- [ ] 在 BS1 的 17 项上限下，使用合法合成区域通过 RemoteBases.ensure / release 依次打开种子 2024、0、2147483647 各 17 区。验两世界共存、第三世界后有序 51 项、第二轮复用每项原计划实例、重触最早一项后由第四个种子 38157 的 16 区挤出另一项。要求失败来自容量而非语法或假档，现有磁盘重开、非法账、待过界预览、单独驻机和热图回退仍有效。
- [ ] 单改容量，复跑相同样本和三槽独立整段计时。验证世界替换后仍是全局最多 51 项，禁止预热；检查无完整地形、无常驻 lattice、抽样器与收据不别名。分列静态 mask 与其余配置/原生 profile 的序列化体积，仅用来比较储存内容，不代表进程堆占用。

## 复核重点

1. 行未变，但太阳能、辅台、精炼、野外站、生态或首区分拣单独改变：仍必须重新构造真实世界，不能跳过验证。
2. 单有滤芯账的程序区可能走 _verified_regions 快路，不能以缓存行或已迁址的站充当其原生身份。保留跨种子、版本、区域、盐与站名防护。
3. 恢复后立刻启动驻机、唤醒货运端点，必须使用新的 BO 索引、原图 TestMap、局部路线和独立动态状态。每轮产出、工作余量、事件与冻结次序一致。
4. 首通历史的星球复核可能独立读取 BQ 清单，不能把它冒报为零访问，也不能因有布局收据就跳过历史核验。
5. 多槽、多世界和显式旧行写入不得污染下一次恢复。静态源允许被淘汰；缓存回收不能中断已存在的驻机，也不能把未授权材料、污染或站址带给新局。

## 1. 先冻父版样本，再复现真正的红

**Files:** 新增 tests/test_remote_land.gd 与 UID；另在忽略目录保留独立父版探针和日志。先锁 BR 父提交、Engine SHA、GDScript/场景资源校验与输入 SHA。

- [ ] 父版正式组用 `godot --headless --fixed-fps 60 --path . --script res://tests/test_remote_land.gd`。用 WorldState.setup + 原 config/region_save 造合成行；装配阶段不能调用 Simulation.setup(目标程序区) 预热目标。可用 catalog_land 的隔离副本临时展开**夹具**；正式冷成本与“无整图”另由独立进程验证，统计不混入造数。
- [ ] 样本 A：以种子 790、当前 1、非当前 12（实际盐 933259215、重试 4）和额外一个程序区，后者作为不活跃冻结行。12 号原处理场放一台有唯一 id、stationed=true、mode=return、合法容量并携一个 crushed_can 的驻机，初始负载/站址均按原规则。用合法 v40 规范快照及固定时钟。另做种子 38157、当前 4、远区 16 的城市样本，允许 4 在 _levels，拒绝因 16 进入 _levels。
- [ ] 在读取前核对目标区不在 ConfigLoader._levels、Codec._verified_regions、Sites._protected、Tracker._templates 或候选静态收据；测试全冷、命中 pending、已有不同两张 pending 三种情况。保存 pending 的键序、配置、原始页哈希，不把可变引用自身当隔离证据。
- [ ] 用 SaveManager.use_test_directory 与受控时钟写入合成槽，跑 `slots() → start_slot(1,"continue") → _remote.track / ensure → 正常工作 → save → 重开`。检查旧快照仍可读、设备确实启动、Worker 有原生态配置、活跃/冻结身份正确、生成区当前图仍完整，随后才检查远区无整图。红必须因旧版真实热图/储存行为而失败，不得因语法、假档、无设备、无效路线或找不到新增类而失败。

```gdscript
var key := Vector3i(790, 2, 11)
_check("首轮前远区不在完整缓存", not ConfigLoader._levels.has(key))
var opened := SaveManager.start_slot(1, "continue")
if not opened.ok or not opened.simulation._remote.running.has("12"):
    _check("驻机样本必须可恢复", false)
    return
var w: WorldState = opened.simulation._remote.running["12"]
_check("非当前区不缓存整图", not ConfigLoader._levels.has(key))
var src = w.water.get("_surface")
_check("规划态，没有原行或叠边行", src != null and src._raw.is_empty()
    and w.water._rows.is_empty() and src._legacy.is_empty() and not src._exposed)
```

- [ ] 所有语义/动态断言先在 BR 记录原始分布和有序摘要，再运行独立的真红。对比按 tick 的事件、工作量、设施产出、居民位置/任务与 snapshot（排序、全精度 JSON）及真实磁盘 checkpoint/备份摘要，不能只比较一个终值。

## 2. 同源静态装配器：局部消费，拒绝冒用

**Files:** 新增 systems/world/remote_land.gd 与 UID；core/config_loader.gd 仅新增只读的完整缓存存在检查；systems/world/region_generator.gd 仅抽取独立采样副本。独立文件需在当前 Python 运行时清单登记（主线负责），不能改历史白名单。

- [ ] `ConfigLoader.has_loaded_land(i:int, world_seed:int) -> bool` 只查 _levels.has(Vector3i(...))，不建立/提升/刷新任何条目。`RemoteLand.prepare(world:WorldState, id:int, world_seed:int) -> Dictionary` 只收新建的目标对象及可信 id、世界种子，不接收调用方任意 plan、配置、存档行或 callback；新鲜的返回 config 只用于 apply_region 与 _activate。
- [ ] 对手绘、既热及非适配地图走原分支；非热程序区仅在调用点实际需要重建时取 ConfigLoader.catalog_land(id - 1, world_seed, true)，内部核对 level_id/index、world_seed/generator_version、map_id、actual seed、attempt、64²、原始 blocked、三组景物齐全、无 terrain_rows 且 plan.matches_layout(cfg)。兜底/非 64 已由 catalog_land 返回完整结果，直接用该结果，不能另掷一次盐。内部不一致明确失败，不把伪造来源降成通行无障碍空图。
- [ ] 静态缓存采用单一扁平 LRU，BS2 最多 51 项，键 Vector3i(world_seed, generator_version, level_index)，不按槽位再扩容，命中移尾，只在上述实际请求时准入；完整图已存在优先用原 BR，遇到该键移除冗余静态副本。不能由菜单查询或星球清单顺手预建 17 项。不得替代 _verified_regions 的存档验证。明确度量跨槽重读的淘汰和收益，若预算不合格，冻结后单独立候选。
- [ ] 每项仅保留一套静态事实：规范 cfg 中装配和验证需要的键（世界/区域/盐/尺寸/静态物品定义、地标建筑、原设施/出生/废品/阻挡及 worker 所需 buff_config、slippery 等），一个只读地表采样核，和按需的原生 profile。禁留第二份 plan._cfg 或预览/正式完整行、世界、场址状态、污染、设施动态账、订单、居民、玩家数据、可变 Water/Surface 或 closure。不要把初始模板中不可变的原生废品和存档 remaining 混淆。
- [ ] 在内部匹配成立后，私有 plan 仅保留原 _level_key、原 map_id、重试号、与该 cfg 同一只读 blocked_cells 引用等最小匹配字段，清掉其余重型 _cfg 和常驻 lattice。按需用原选择的四个分位点、mask、盐、宽高复现采样；必要时为 profile 临时恢复相同精度的 NoiseLattice。只在第一次确需生态时一次 Rules.profile(原 cfg, 同源 plan)，存其原生描述后可释放不再被远区消费的 decorations（不能释放建筑/地标）。只读匹配字段必须来自初次交叉核对通过的官方 pair，不接受外部字段拼凑来源。
- [ ] `RegionPlan.sampler_copy() -> RegionPlan` 只复制 mask、盐、宽高、flat 和四个 Float64 分位点，不带原 _cfg、跨世界 provenance 或常驻 lattice，不作为 catalog 或可 materialize 正式配置的计划使用。留存的原生 cfg、sampler 和 profile 不以可写别名交给 caller；动态侧只拿独立副本，原 copy()/metadata()/generate()/page() 对外仍保真。

## 3. 只给远区装配承诺的地表

**Files:** systems/world/waterways.gd、systems/world/land_surface.gd、systems/progress/save_codec.gd、systems/world/remote_bases.gd。

- [ ] 只改 SaveCodec.decode 旧 :718–721 及 RemoteBases._open 旧 :70–74：创建新的 WorldState，调用 RemoteLand.prepare，若失败原样拒绝，然后原样调用 apply_region。decode 仍传 (other, row, false, old_input, other_cfg, version)，_open 仍传 (base, region, false, false, cfg)，之后才决定是否创建 worker。_activate(base,cfg) 仍绑定生态，不传 true 偷跳验证。
- [ ] 推荐不动 WorldState.setup 公开签名。冷启动时先在同一私有同步调用里 setup(规范无行 cfg)，其 Water.bind_map 因无行不铺道路；其后 WorldState:182–215 仅初始化物品表/时钟/污染/原始站点。随即在世界对外可见和 apply_region 之前 `Waterways._bind_remote_land(cfg, plan)` 仅一次生成正式道路、edge_rocks/open_land/_edge_water 和延迟覆盖，_blocked 仍为原始值。前提是全程确无提前读取；如后续发现该前提不成立，退回经评审的内部构造器方案，禁止双铺边。不可开放无校验任意 plan 替换正常活动地表。
- [ ] LandSurface 原始行路径照旧；增加私有 sampler 支持原生无行分支。_wet 的 64 个 int64 从 blocked_cells 中原 plan.is_water 重建（原生 w 必在阻挡，巨石盖水是 #），rim 按实际最后落笔改写，内圈仅非水且非硬化格可覆盖。沿用 1180 字节 _bands，禁止重算边界 RNG 或整幅原字形。精确 glyph_at 用同一 _window 单点，_part 按需取单横段，再叠同一套边；不能用 substrate 把砾石或车辙误当沙。显式 rows 首次展开后也释放 sampler，兼容修改、清空、跨代隔离与旧 BR 相同。
- [ ] `RemoteLand.habitat(world) -> Dictionary` 用可信身份核对 *原生* 范围，给指定重建世界返回深拷贝。Meadow.setup:44–49 保留 world/map/seed/version/原始件数检查，仍从实际污染、清理数量、全局工业负荷和 tick 重新采样；Sites._habitat:71–89 仍使用 40 项边界、原 species 顺序与 fiber_grass 特例。工业空物种 profile 不是无效空字典。活动图保留完整路径。远区显式 rows 写入不得改原生生态。如收据被淘汰，已在运行的世界仍可读其独立地表；确需再取静态事实时按原生键重建。
- [ ] `RemoteLand.identity(id, world_seed) -> Dictionary` 只用于 IndustrialRemediation._matches:48 的静态来源，返回正式 map_id、seed、原生唯一 facility_starter 的独立值；保持既有 _identity、_sources、_exists 与版本门。尤其仅有滤芯账时 _verified_regions 可早退，无静态收据则只为核身份使用 catalog_land(i,seed,false)，不强制景物或完整图。当前区和手绘仍走原配置。不得信任存档行给出的身份。

**Files（消费者）:** systems/eco/meadow_habitat.gd、core/refinery_sites.gd、systems/eco/industrial_remediation.gd。禁止给 SaveCodec 注入动态回执、跳过六项 needs_*、改污染或改原始历史重算。

## 4. 验证顺序、拒绝与成本

- [ ] 保持 SaveCodec:677–738 的非法字段、世界、版本、所有驻机 ID 去重、六个 needs_*（habitat/refinery/home/auxiliary/station/solar）、v6+ 版本与行匹配、重建后 _verified_regions 赋值顺序。后续顺序仍为西水/艇、二级工坊、power、remediation、ecology、freight、planet、journal、recovery、kelp、harvesters、refineries、auxiliary、field_station、solar、field_routes、ports。可复用的是原生事实，不是上一次的报表或验证结论。
- [ ] 先载合法样本暖验证行，再逐项只改一个字段：异种子、盐、地图、初始件数、原生废品位置、撞名居民、机位移入阻挡、迁址与物流端点冲突、未核实生态、错配滤芯；任何拒绝保持原模拟与磁盘不变，不得有 worker、额度、账户或事件副作用。校验全部 v3–40 原迁移边界，重点 v11/12、14/15、19/20、34/35、39/40；未知 schema/太阳能协议仍保护槽。
- [ ] 验证 0、2024、38157、790、2147483647 × 17 区独立旧/新对照。计数窗口结束后才按需采样 5440 页、348160 格，逐字形、外圈水与通行区别、路岩、导航、原生站址、锚点、有序动态事件、污染、受控磁盘内容和显式旧行，包含 790 重试与 38157 城市。静态服役期间改一份 worker 的 rows、blocked、profile、消耗一个任务，不得回写另一候选/缓存或未来重开。
- [ ] 阈值前置锁定。独立进程 A 写同一父版测试槽；B 验证 _levels 与静态收据真正冷、菜单/读入/瞬时重连、写盘与重新读入；C 冷进程从 B 写入的同一字节重开。每次只把固定的测试槽字节送进新的 test directory，不读用户槽。另测真实具备历史的 20 区旧档及受控低资源样本，不以合成居民情形宣称玩家自然全流程。
- [ ] 计数镜像单独统计目标键的 plan、materialize、_window 总格数/尺寸、profile、新建水面、LRU 命中淘汰和整图首次公开读取。计时镜像不插桩。分别测首次进程、热重存、驻机重连、端点唤醒、20 区历史、跨槽回读。按 ABBA 同输入/同种子串行交替，统计中位数、p95 和最坏项，冷热分开，禁止更换门槛或把某个阶段移出合计。
- [ ] 成本模型：设 G 为本次真正冷的程序远区数，B 为临时恢复和随后唤醒次数，H 为实际需要原生栖地的不同远区数。BR 首次约 G ×（选盐+布局+4096 原字形+景物）+ B ×（独立世界+边界）+ 各消费者的整区洪泛；BS 目标 G ×（选盐+布局+景物）+ B ×（独立世界+边界+被阻挡格湿位/有效岸带判定）+ H × 首次洪泛。热批次仍全量验证真实动态账与地形，目标 G=0、不重复 H 或 4096 字形；BS2 最多 51 份静态 mask 共 52224 B，另计派生元数据、profile、每个活世界独立 sampler 和边带，不将该数冒充总内存。历史复核若触发 PlanetTracker._prepare→BQ 整星球清单，单列额外开销并计入整段；如门槛失败另立冻结方案，不能绕过验证。
- [ ] 复跑新组与 test_seed_persistence、test_remote_power、test_world_integration、test_land_surface、test_planet_land_catalog、test_land_pages、test_shore_pages、test_solar_placement_storage、test_refinery_sites、test_auxiliary_storage、test_field_station_relocation、test_ecology_integration、test_offline_storage；最终全套 Godot + Python + 独立审计 + diff/UID/文件清单。任何候选改动后重新冻结 SHA。主线按最终断言登记 run_tests 与 Python 当前运行时库存，不改历史基线。

**不宣称：** 本阶段不解决正式当前图和活动跨区的原始整图、星球原生布局/生态的全局扫描、Android 真机或发布；也不在没有计量证据时声称总内存或帧率改善。
