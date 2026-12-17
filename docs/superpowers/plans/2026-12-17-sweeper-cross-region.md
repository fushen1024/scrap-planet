# 大地图跨区清扫派工 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax.

**Goal:** 既修清扫机全区接单，又能从大地图发起真实可达的跨区陆机派工。
**Architecture:** 新增可中断的世界陆路计算，单账持有跨区设备；到站后交还现有机队。UI 与寻路不改玩家位置；兼容迁移单独冻结验收。
**Tech Stack:** Godot/GDScript、现有可移植测试与 Windows 真机回归。
**Spec:** docs/superpowers/specs/2026-12-17-sweeper-cross-region-design.md

## 全局约束与测试
- 基线 bb54203；测试44 b0f5008 不替换。每阶段按独立测试或评审提交；有用户改动不覆盖。勿触及实际游戏槽、已登录发布或旧包。
- 保留现有 v42/v43 行为及旧世界本地作业。兼容策略确认前不实现迁移承诺。
- 自然玩法与合成边界分开；走不到不能用传送、假任务、假卸货或改验收门槛补齐。

## 任务
1. **测试层／全区首拾，独立交付。** core/simulation.gd、tests 的清扫机测试。先锁 Test44 同状态 A/B（全区、划区、清除划区），读取真实位移和首拾。独立验证半舱可装近货／装不下远货。发现确定根因后小范围修正，守住机队远距政策、预约、卸货和旧图。
   - [ ] 基线复现并存证。  [ ] 修复后验同态、添加回归、提交。
2. **陆路查询与移动。** systems/world/world_geography.gd 及独立派工路径模块；测试规范环绕、陆地、机身半径、预算戳、取消和阻塞。与货物计费路线只共享规范地图，不复用运输时间来伪装移动。
   - [ ] 先红测再实现预算化查询和逐段确认。  [ ] 合法边界、绕障和无路证据、提交。
3. **跨区账与编解码。** core/simulation.gd、core/world_state.gd、systems/world/remote_bases.gd 和独立派工账；systems/progress/save_codec.gd、world_migration.gd 及 SaveManager 在确认格式后纳入。先审所有权原子交接、活跃步／远区／离线同序，再做迁移故障和旧档拒绝边界。
   - [ ] 权威所有权、实际行走和入区的测试提交。  [ ] 格式准确且冷存档可续后独立提交。
4. **地图与机队操作。** scenes/game/game.gd、hud.gd、world_atlas.gd、workshop.gd；复用投影、预览区分 pending/no_route/budget/stale、明确可提交的当次报价；测试取消／无效手势无副作用与老入口。
   - [ ] UI 红测并实现。  [ ] 教程与开发文档随阶段提交。
5. **冻结验收。** 自然首造机→派遣→真实跨界→首拾→卸货；在途冷重开、离线、并发归属、满仓、热机／Android、旧版本与回归。分别记录证据和不能证明的范围。
   - [ ] 证据独立复核和回归。  [ ] 稳定才本地合入；不发布。
