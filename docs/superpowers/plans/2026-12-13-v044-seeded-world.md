# V0.4.4 Implementation Plan

> **For agentic workers:** Use test-driven changes and independent review. Track tasks with checkboxes.

**Goal:** Ship selectable new-world seeds and naturally connected terrain with legacy save compatibility.
**Architecture:** Pass immutable world_seed through creation, configuration, transitions, previews and persistence. Render cached visible terrain without changing simulation.
**Tech Stack:** Godot 4.7.2 / GDScript, Python test launcher.
**Spec:** [V0.4.4 design](../specs/2026-12-13-v044-seeded-world.md)

## Global constraints
Do not touch the original checkout, any live player save, Android device, or GitHub. No dependencies, format changes outside v11 or unrelated mechanics.
Contract: world_seed:int, legacy default 2024, generated map field seed remains effective retry seed; generator mapping 2024→1, custom→2. ConfigLoader.load_level_config(index, world_seed:=2024). SaveManager.start_slot(slot,action,world_seed:=2024). Validate ranges top-level and per-region; legacy recovers 2024.

## Review focus
1. Save with a newer unknown generator and an older legal backup cannot silently roll back (saves test).
2. Compare A/B/A generation and reversed edge order; old starter/water fixtures must stay unchanged (world test).
3. Invalid, blank and boundary seed entries; continue/replace and compact layout interactions stay predictable (UI test).
4. Render equality near seams and after pollution changes, no unbounded pages; maintain headless vs graphical distinction (render test).
5. One flow new slot → traverse seeded border naturally → pause/save/reopen → revisit without duplication; old slot remains intact (QA/integration).
 
## Work packages
- [ ] World: write deterministic legacy, natural paired crossing and seeded water tests; implement seeded ConfigLoader and world path; verify call order/cache separation.
- [ ] UI: test seed controls, create only on an empty slot, keep occupied slots unchanged; wire save_slots.gd handler and safe layout, test graphical flow where possible.
- [ ] Persistence: failing synthetic v3–10/v11/unknown-version cases; implement in save_manager.gd, save_codec.gd and scope-owned tests.
- [ ] Game integration: link world identity across WorldState, Simulation, RemoteBases and game.gd; make preview caches slot-safe; coordinate contracts with saves/world.
- [ ] Render: write isolated cache test; implement bounded world_view terrain cache and verify visual regressions. Do not modify simulation.
- [ ] QA: rerun known V0.4.3 regressions and new end-to-end tests on a clean test environment. Report exact evidence, coverage gaps and screenshot.
- [ ] Lead: review diffs together, validate no original writes, record version and only then hand over copy.
