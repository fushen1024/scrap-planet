# BR · 活动陆区的岸带与按页地表 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 进入标准程序区时，不再另存一整幅叠边地表。界面、小地图、碰撞、导航、场址及旧档仍使用同一张原生图的事实。

**Architecture:** 每次正式绑定建立独立的 LandSurface，借原图不可变字符串，用定长边带表达地表覆盖；按请求返回页、单格或一行。水路和旧数组的所有权有明确边界，不从投机预览继承可变状态。支持 4–20 区全部地貌，保留手工图、非标准布局、兜底、旧输入和实际的完整原图/整区生成缓存。

**Tech Stack:** Godot 4.7.2、GDScript、Windows 本地私有测试目录、存档 v40。父树 BQ `4c134342333567bfaccbb61c8ed5661b6d73aad7`。依据原设计 G01 ¶26、109，TDD ¶26、32–35、48、90、任务清单 04.1 ¶78–80、[进度矩阵](../../V1_0_REQUIREMENT_MATRIX.md)、[BC](../../STAGE_BC_ACCEPTANCE.md)、[BJ](../../STAGE_BJ_ACCEPTANCE.md)、[BQ](../../STAGE_BQ_ACCEPTANCE.md)。

## 设计边界

- 地貌叠边不是新路网。仍以 `RegionRoads.exits_for` 和 `TerrainBorder.apply` 为唯一来源。保留地貌外圈、巨石压水、硬化地、受保护原始点、四角最后覆盖及方向次序。视觉水与可航水不同；外圈水字形未必能航行。玩家开放路、TestMap 原图阻挡和西水全局账不能混用。
- 不改生成器、海湾和随机流，不保存 RegionPlan 或复制整个配置。计数只针对正式绑定生成区的叠边表示；生态仍独立核验原始配置，继续完整洪泛。小地图仍精确读取 4096 格，不以此宣称零扫描或整星球流送。
- 只有旧接口显式索取 Water.rows 才转为同一代可写数组，之后保留旧别名语义。赋值/切区建立另一代，不把旧视图的内容清空。BC 的无行投影保持空行，投影计划不供正式世界复用。
- 存档、解锁、命令、污染数值、缓存上限、正式配置键序、诊断与测试旧断言不动。所有运行仅用新的临时 APPDATA/LOCALAPPDATA/TEMP/XDG 目录和 SaveManager.use_test_directory()；不碰玩家目录或设备。

## 1. 冻结旧行为并先复现

**Files:** 新建 `tests/test_land_surface.gd` 和 UID；外部旧版对照、原始日志和计时只放忽略目录。

- [ ] 使用 `test_seed_journey.gd` 的场景入口、`test_land_pages.gd` 的 38157 第三区位置/解锁夹具和摇杆越界。入区前核对四区无整图，越界加载后保留正式原图；在任一旧行读取前检查 Water、WorldView、静态几何缓存、岸段及小地图，要求无第二幅叠边行。位置/解锁是夹具，不作为从空档自然游玩证据。
- [ ] 在父树记录完整地图、正式过界、32×32 色块、污染/岸线和 v40 规范快照，再运行 `godot --headless --fixed-fps 60 --path . --script res://tests/test_land_surface.gd`，要求真实存储断言失败、既有行为通过。编译错误、打开失效存档、空白视口都不算红。
- [ ] 补测旧数组同代读写、赋值替换、重新绑定、外部原配置破坏、跨区失败、手工和兜底路径。参考 `test_terrain`、`test_shore_pages` 和 `test_refinery_sites` 中已有动态写入。

## 2. 有界叠边与水路挂接

**Files:** 新建 `systems/world/land_surface.gd` 和 UID；修改 `core/config_loader.gd`（只读匹配）、`systems/world/waterways.gd`、`systems/world/virgin_region_preview.gd`、`core/simulation.gd`。

- [ ] `ConfigLoader.matches_cached_generated_layout(cfg)` 只接受可核对来源的正式 64² 生成配置，版本、档种、地区、实际盐与非兜底身份不能混淆；检查不重新加载或挤掉缓存。其余走现有完整分支。
- [ ] `_raw` 仅浅复制原始行数组。原 Border.apply 的延迟坐标只作过渡，按相同的叠边规则将有效覆盖写入 `_bands`。宽度 D=REACH+1=5，顶/底各 5×64、左/右各 5×54，共 1180 字节，拐角由同一坐标定址；0 为无覆盖。不常驻补丁字典或第二套地表页。视觉 `_wet` 为 64 个 int64，供实际岸线复核。
- [ ] `glyph_at(x, y)`、`line(y)`、`page(key)`、`wet_at(x, y)` 共享单一来源；越界先拒绝，单页 8×8。旧数组索取前不拼全图，显式访问首次建立 `_legacy`，其后改格、清空也不重新生成。
- [ ] `Water.bind_map` 默认按支持条件建立一次来源；BC 的旧热预览显式沿用原路径。保留 `Water.terrain` 西水、边界、岩石优先级，内陆判断不再触发兼容读取。原 `rows` 的 setter 只替换本次实例的来源。
- [ ] `Simulation._change_level` 仍先在 next 上构造完整合法本区供迁址校验。通过区域记录、容量等全部失败点后，仅接管下一代静态本区地形、道路和阻挡，并按原绑定清空导航、停泊路线、路径、网格和提示；玩家全局水实例、模块、货物、采集、西水不替换。不支持路径继续原样。

## 3. 正常游戏不强制读取旧行

**Files:** `core/refinery_sites.gd`、`scenes/game/world_view.gd`、`scenes/game/game.gd`。

- [ ] 场址检查只读局部地表字形和高度，原图 TestMap 与已付路线不变。小地图逐对源行读取，保持 y/x 首见顺序、权重、完整 32×32 混色及跨档清理。不能通过拼 64 页生成缩略图。
- [ ] 正式视图绑定同一代静态来源。`WorldView._terrain_rows` 仅为显式兼容读取，内部访问 `_dense_rows` 或所绑来源；保留既有的各视图 24 项 8×8 材质页和 BJ 岸线索引；正式叠边不再进入 `_art.landscapes` 的整图几何。真实活动区立即装配已有景物，从 Simulation 读取污染；只有原 BC 才按预览规则延迟景物或使用投影污染。
- [ ] 视图在同代旧接口读写后看见同一组可变行，缺页时按当前数组重绘，已缓存页沿用原有失效规则，不另建针对旧接口的刷新机制；赋值和重新绑定不能替换旧视图持有的一代。正式道路、景物、岸线、颜色、资源、污染和存档必须与旧版一致。

## 4. 冻结与独立复核

- [ ] 复跑新组以及 test_land_pages、test_shore_pages、test_virgin_region_preview、test_planet_land_catalog、test_world_integration、test_terrain、test_seeded_world、test_refinery_sites、test_pollution_chunks、test_waterways、test_remote_power 等相关组；检查退出码、引擎/标准输出及 diff。生产源码与新测试一并冻结。
- [ ] 独立脚本对 0、2024、38157、790、2147483647 各 17 程序区对照 5440 页、348160 格、岸线、道路、通行和小地图；另做旧档冷读、驻留货运、实际 38157 行走和双宽 960×576、1272×576 实绘。完整拼页只在独立验证后段，不污染真冷计数。
- [ ] 预先锁定 ABBA 口径，按宽度比较预览、初绘、过界单步、正式到达、缩略图、回看与整体分布；计时镜像不插桩，不与全套验收争用算力。证据不足、统计过线或任何事实不符则停止合入，再命名单独候选，不能放宽门槛。
- [ ] 主线统一注册测试、复核精确父树、完成全量回归与验收文档后作一次本地阶段提交。Windows 结果不代替 Android 实机或正式发布。
