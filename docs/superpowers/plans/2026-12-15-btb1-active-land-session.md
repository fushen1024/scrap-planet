# BTb1 · 存档进入的当前程序区按静态源显示（04.1 部分）

**起点**：BS `1f3a43f96040d8621148a2731b833b0e71769539`。从版本 3–40 的真实读写校验到重新回到现场，不改 v40 字段、场景样式、世界规则和发布口径。仅从存档进入的标准冷程序区 4–20；过界、菜单跳转、已访邻区、旧完整调用、手绘区、热图与保底仍走原来的路。这不是全世界流式加载。

## 拒收上一版的依据

BTa1 独立计时 P/B/H 未过、R 通过（报告 SHA256 `8bb971c695a7dce917befd06249a4f978ef1d19617333be47bffbf6d26458684`）。P 的点击到小地图中位 140.225→174.453 ms，首帧 167.877→202.492 ms，施加真实 FIFO 压力、拒写、重试后直接重开 33.686→53.193 ms。菜单省下的工作不应转到进入游戏时补做。只改写盘仍会拖慢重开。不能采信存档成功盐或只凭 attempt 略过原生成校验。

## 文件与边界

- `systems/world/remote_land.gd` 复用 BS 受信任的 51 个静态布局，世界种子、版本和索引仍由官方来源配对。对验档和正式读入的当前区额外保留最多 6 个显示差集（3 槽主备择一 + 前代），不得持有动态世界、原行、叠边行、第二份 plan/配置或格点。普通远区不主动填入。调用方只得独立副本，逐出后在场实例不失效。原核的 _cfg 只含三项，禁止把它当完整字典 materialize。
- `core/config_loader.gd` 只从匹配布局和官方条目补回显示字段。首份景物已有则复用；从 BS 已剥离景物的驻机事实或已淘汰显示差集回来时只补布景，对照 landmark、building 不改挡位和先后。绝不重抽布局或从存档、公开邻图、外部字典取晋升凭据。不挤占 BC 两个待过界名额。
- `systems/progress/save_codec.gd` 内部会话/验档入口与公开 decode 走同一解析器。只在原版本、种子和区域校验后选择静态来源。保留完整公开解码、test_map_64 与非标准分支，逐次验 apply_region、角色、库存、太阳能落位、设施、工业、生态、历史、运单、六类 needs_* 和 _verified_regions。命中静态事实不授予动态凭据。
- `systems/progress/save_manager.gd` 只替换原 :405/412/678/680/730/739 的临时解析入口。保留版本、主备及前代选择、复读与暂存、_revision、_checked、墙钟、防重、切槽和文件轮换。
- `core/simulation.gd` 仅为管理器 _open_continue:190、start_slot:444（继续、手动恢复）在 _restore_session 验证成功后交接本次正式显示配置；公开 restore、load_into:358 与太阳能回滚 :507 仍取正式整图，显式区分驻机 worker 也会调用的 _activate。外部 setup/load_level、越界和回看不变。旧活动实例、临时副本和别的同种子世界不可互相改静态来源。
- `scenes/game/game.gd` 私有现场读不带原图的显示配置；显式 world_config getter 才取正式含原图、原键序的可变配置。天气、地名、增益和首帧均不能误触。WorldView、Waterways 与 LandSurface 用既有湿格、岸带和按窗口取样，不把它标为未访。小地图允许扫描 64 行，最多一对行暂存；旧 water.rows 和同代 view._terrain_rows 第一次显式访问才交付可变叠边，旧视图及重绑沿用 BR 语义。

## 测试先行

1. 在原 BS 隔离 APPDATA、XDG、TMP 和 SaveManager.use_test_directory 下运行新增 `tests/test_active_land_session.gd`（Godot 4.7.2 --headless --fixed-fps 60 --script res://tests/test_active_land_session.gd）。旧父版必须在真实菜单/当前正式来源上红，不能靠未知方法或解析错误。夹具由已核实的 BS Simulation.setup + SaveManager.save 独立进程逐字节冻结；合成槽不是自然通关。
2. 38157/4、坏盐主档+790/12 四次重试备份、38157/16 锈城+0/6 前代，二扫、错站位、错废品、坏前代、未来备份、替换和恢复。冷断言先观测 _levels、_records 和 _pending_land；测量阶段不得提前用兼容 getter。
3. 真实触摸走 SaveSlots→OfflineSettlement→prepare_continue→sim._restore_session。核对 78 个原生废品、正式材质页、minimap hash 3619794378、现场快照。自动拾取 2 货物，公开读取其它世界 60 张手绘图施加 FIFO 压力（候选原本就冷，不称逐出）。真实延迟保存第 138 步主档 SHA256 `f3a0cce126a244e8deec5df3260a1ab29d7b48aa9082df258059ed602634137b`，备份原主档；伪容量拒绝、恢复合法重试、同槽直接重开、迟到旧会话拒写。显式兼容读放最后，对照原图、叠边、公开解码和别名。
4. 用真实静态访问逐出六项显示差集、已有远区暗核补景、互相修改投影/来源副本、旧视图迟读和真实完整路径回退。原 BS/BQ/BR、选槽/离线/历史、设备/物流/生态断言保持。独立计数镜像和未插桩计时分离；图像与正式配置对照在计时后或另进程取。沿用 P/B/H/R 分量，重点检查点击/首帧 +16.667 ms、重开 p50 >10% 且 >4.167 ms 与 p95 >15% 且 >4.167 ms。独立桌面两宽渲染和全量回归通过后才交阶段，不声称手机结果。
