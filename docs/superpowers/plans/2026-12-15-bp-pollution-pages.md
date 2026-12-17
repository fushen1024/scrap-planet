# BP · 活动区与驻留区污染现值按页首次写入 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 04.1 的一项权威状态增量。正式 64×64 区按 8×8 格保存污染现值与开局基线的差异，采集、生态、重开和跨界结果不变。

**Architecture:** 限定 `systems/eco/pollution_field.gd`；新增 `tests/test_pollution_pages.gd` 与 UID。正式装配保留一份不可就地改写的污染基线，不再常驻第二份完整现值。初始同基线、全零和混合页明确区分；只给真正有差异的非零页分配 64 个 Float32，不能淘汰有效变化。AI 页版本只用于视图失效，与权威值分离。非 64² 尺寸（含 BC 的 10² 采样）保留原直线数组。显式导入可沿用一次性验证缓冲，不得让采集、生态评分、HUD、出档或视图暗中重建完整场。

**Tech Stack:** Windows Godot 4.7.2，父版 BO `14d0610ca6b22211758d0e9b72fa990390886b15`，v40。GDD 第 26 段；TDD 32–33、48、90；任务 78–80。仅为地块变化的一项，不承诺活动地形、原生清单或整个世界流送，不更改模拟时钟、存档格式或规则。

## 1. 先封存原版、再立红灯

- [ ] 固定原版污染源码 SHA-256 `23cfb6bbde25914acdc228c5262f2174c348f6b19a693598e39ba0c2c061d425`，核查读写者，旧场仅去掉全局类名作独立参考。正式旧入口另行记录拾取、驻留、存档、视图摘要。各进程只使用独立测试目录。
- [ ] 对父版运行 `godot --headless --fixed-fps 60 --path . --script res://tests/test_pollution_pages.gd`，要求旧数值成功、新内存与按页要求失败，不接受编译错误。测未改、初次跨页写、重复无效写、回到基线、全零、满图、非整页、误档、两候选和冻结后恢复。

## 2. 只更改污染场的可写现值

- [ ] 保留每格写后 Float32 舍入；基线 >0.02 判定、恢复和均值严格全图行序累加。稀疏键仍按线性下标升序，导入是绝对现值，缺键为零，错误不得改变状态。单独替换基线需保存原现值。
- [ ] 保留每次印迹版本前进，包括无效变化；页更新按真实变更矩形外扩一格、横向首尾跨行，源身份与订阅者游标独立。满图导入或重置不能沿用旧页。按页读取不修改存档也不膨胀现值。
- [ ] 以原始脚本分步逐字节核对 85 张生成图、边界/密集夹具、恢复、活动和驻留区；双宽窗口实绘与同一正式输入对照。测首件写页数、半程/末程及满图页和元数据，不用数组数量推断进程驻留内存。

## 3. 有界门控

- [ ] 复核原 17 组共 761 项：pollution_chunks、render_chunks、active_waste_pages、virgin_region_preview、persistence、seed_persistence、ecology、ecology_integration、idle_habitat、meadow_habitat、biome_ecology、planet_tracker、planet_integration、remote_power、fleet_replay、offline_storage、natural_offline_ending。独立专测另计。
- [ ] 控制比较顺序为父版 A / 候选 B / B / A。每进程顺序相同，先热 2 组，留 12 组，各侧合计 24 组。一个样本清理 38157 四区既有 78 件并做实际生态恢复读、视图取页和结尾有序快照；另测 64 页都有非零差异的满图夹具。独立记录装配、运行、存读及合计，保留全部原始样本，p50 用排序第 13 项，p95 用第 23 项。该局部测量不是手机帧率。
- [ ] 若真实首件超过 4 个写页、热路径整图副本、数据/键序/事件差异或总体及尾部有实质退化，保留实验不接入；不为达标加第二份完整值、不放宽旧断言。交父线独立验收决定注册及提交。
