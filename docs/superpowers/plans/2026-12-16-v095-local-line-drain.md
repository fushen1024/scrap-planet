# V0.95 · 普通仓线停发排空 Implementation Plan

> **For agentic workers:** Follow the agreed project order: implement and review in isolation, then test only after the root freezes one combined candidate. Steps are marked independently from acceptance.

**Goal:** Allow players to safely disconnect a continuously supplied local processing-facility-to-warehouse line without discarding its last package.

**Architecture:** Keep the ordinary link connected while draining, include a strict persisted drain state, and let the existing delivery logic complete the original package only. Require a new current-session quote to disconnect an empty line or cancel a drain. Reserve the warehouse index and never change/refund an unrelated line.

**Tech Stack:** Windows · Godot 4.7.2 · GDScript · existing Simulation and SaveManager workshop transactions.

**Spec:** [DEVELOPMENT](../../DEVELOPMENT.md) G07; [ROADMAP](../../ROADMAP.md) V0.95; [WORLD_ACCEPTANCE](../../WORLD_ACCEPTANCE.md) W10/W15; [six-agent plan](2026-12-16-six-agent-development.md) F3; baseline 754a388.

## Constraints and implementation steps

- [ ] `core/logistics.gd`: add the dormant-by-default local drain state. Stop only new local packs after the existing delivery check; an empty pack never reappears. Keep connected, location, paid route and warehouse index while pending. Only the explicitly confirmed disconnect of an empty, unbound, draining line clears its ordinary local line; no refund or debit. Confirming resume only permits original local dispatch from the next ordinary step. Relocation does not silently cancel a drain. Protect the started state across normal SaveManager save, region sleep and cold restart. The final persistence representation is gated by coordinator review of the older-v42 executable compatibility boundary.
- [ ] `core/simulation.gd` and endpoint authorities: versioned active-session quote/confirm; no stale or cross-session confirmation, malformed grant, preview, unvisited center or competing route. Existing free/paid routes, refinery, sorting and associated receipts are untouched. Reject **new** external associations through authoritative hot and cold lookup: paid routes bind exact warehouse indices, free dispatch binds only its sending processing facility, and the two independent sorting and refinery systems bind their own warehouse indices. Existing dependencies cannot start an ordinary drain.
- [ ] `scenes/game/workshop.gd` and `game.gd`: add a reversible “停发等末包” action at the warehouse, show pending/arrived-full/ready state and what to do, and explicitly confirm disconnect/cancel. Preserve build and route-preview affordances; save through the established transaction path before success feedback and rollback on failed write.
- [ ] Ordinary processing facility relocation still rebases all its connected routes, so any warehouse in drain (including arrived-empty) blocks both the facility relocation quote and commit. A selected warehouse move checks only the selected warehouse. Keep funds and the old route on refusal; only an explicit cancel or disconnect makes the position eligible for a fresh quote. New placements unrelated to those routes are unchanged.
- [ ] Mark implemented/pending centrally in the development record. No tests, Godot startup, Android, real player saves or main checkout changes before combined freeze.

## Frozen-candidate acceptance

- Natural fixture of a continuously supplied ordinary link at a warehouse: one sent pack survives stop-drain, no next departure (including the very arrival tick), remaining output stays at the processor, exact stock/ledger online, offsite, cold reopen and offline. No payment, lost package or duplicate receipt.
- Arrived blocked pack at cap 99 waits accurately, offers a real consumption/sale instruction; no empty-disconnect while any pack waits. Free space, settle exactly once, confirm disconnection. Resume is explicit and preserves pending cargo.
- Refuse any paid endpoint (planned/in-flight), legacy free source dependency, sorting/refinery binding, stale/no-op/wrong-center/preview/cross-session quote, malformed storage, or failed write. Confirm old slots, old normal line behavior, and unrelated bound lines remain intact.
- Separately restore a raw in-memory Simulation.snapshot() while a different region contains a draining warehouse, with no intervening JSON, and verify its marker, remaining ticks and packet. Force a failed ordinary post-opt-in write with that same remote state; the rollback snapshot must directly restore without clearing the existing drain or advancing its clock. JSON cold reopen is a separate case and must not replace either check.

## Confirmed persistence and API contract

玩家已同意按需升级到 v43：只有玩家首次在工坊确认停发的档才升级。v42 的既有行为、文件格式和默认写入不变。v43 保留原来的世界生成器和所有其他账本；本地仓行唯一新增字段为 draining（必须是真且已连接，未停发时省略）。受支持的新程序正常恢复旧档；旧程序拒绝打开、回退或覆盖带 v43 主档或备份的存档槽。首次升级须先保护本槽原始 v42 字节，不替换手动归档；保存失败须复原旧运行态和版本，不展示成功。相互竞争的进程与断电另需验证。

Simulation 提供 storage_schema()，快照记录实际版本；depot_line_quote(index, action) 只在正式活动会话的已访本区内生成。depot_line 命令比对整张报价，动作仅为 start、cancel、disconnect，其中首次 start 报价带 upgrade=true；仅成功落盘后显示 depot_line_changed。本地末包保留其倒计时、材料和归属。工坊明确说明总库满时应消耗或出售相应材料；满仓或在途不能断线。取消停发不移动或重新计费。
