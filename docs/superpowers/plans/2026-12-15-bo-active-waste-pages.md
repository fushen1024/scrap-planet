# BO · 04.1 活动区陆地废品索引分页 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**目标**：对当前模拟的陆地废品空间查询真正按页装卸细桶。原生物品只归 `WorldState.wastes`；不改变地形生成、生态区、吸附、设备、建筑、离线、远区或存档规则。
**基线**：BJ `355de3d9eaf62b0fe7cc73e2338066a4fa298308`，v40，Godot 4.7.2，Windows 隔离测试档。
**依据**：GDD G01 独立技术区块；TDD §03、§07 共用权威数据，远近分层；清单 04.1。8×8 为本项目技术页，不是地图尺寸要求。本项不代替活动区地形或所有实体流送。

### 1. 先复核基线
- [ ] 新增 `tests/test_active_waste_pages.gd` 与 UID。私有副本导入后以 `--headless --fixed-fps 60 --script res://tests/test_active_waste_pages.gd` 先跑原父版；应观察到首区实际预建 33 个非空桶而不是零，不把解析错误算红灯。
- [ ] 用独立 4 格桶顺序对照，验证乱序 ID、负数向下取整、真实圆形过滤、0 半径、超过 12 页、空页、查询后取走、删冷页、清空重用。旧版对照只用合法唯一 ID；另以异常输入单测冷、热重号必须跟随世界行覆盖，不保留孤件。
- [ ] 正式 38157 隔离空槽走到首次吸附，记录首件与时刻。复核同刻重开、同种不同模拟、邻区实体和驻留机。夹具压力与真实旅程分开。运行前后核验原存档镜像、沙盒配置及输入文件摘要。

### 2. 只改 `systems/world/waste_index.gd`
- [ ] 保留 insert/remove/clear/query/size。按 8 格页保留原插入顺序的 ID；原 O(1) 反查映射到 4 格桶坐标。每张热页只有 4 个结束偏移和本页 ID 的局部序号。两遍本页稳定分桶；不排序 ID、不扫描其余页，不复制实物。
- [ ] 每个索引最多保留最近使用的 12 张非空页；查空不分配页，增删仅失效对应页；冷删不唤醒，最后一件清理目录。依旧按 cy、cx、桶内插入序返回独立候选数组。距离筛选、同距规则、数量及预约等继续由原调用方负责。页不进快照、不跨世界复用。
- [ ] 同一红测转绿。检查原实现与候选在真行程、意外重开及驻留机路线上候选、事件、库存、污染、位置和档案逐项一致。不得更改共享脚本或注册器。

### 3. 交叉验证
- [ ] 量化父版和候选的构建、首次查询、热查与超过容量的混合读，分开记录物理热表、非空细桶和页内读取量。若构建或正常入口出现可复现的明显退化，先停下分析。不以表数推算设备内存或帧率。
- [ ] 原 `test_seed_journey`、`test_solar_placement_journey`、`test_pressure_seed`、`test_dispatch_live`、`test_fleet_field`、`test_fleet_replay`、`test_automation`、`test_pollution_chunks` 等不改，并单列 BL `slow_chunk_freight` 双进程测试。所有计数与全量分开，合入与提交由主线执行。
