# V0.4.5 Implementation Plan

> Use test-driven changes in the isolated Windows copy; preserve baseline and independently verify each package.

**Goal:** Deliver depot relocation and ordinary processing facility relocation with transactional quotes, safe result and predictable UI.
**Spec:** [V0.4.5 design](../specs/2026-12-14-v045-construction.md)
**Baseline:** V0.4.4, 30/30 desktop suites. No live saves or APK use.

**Contracts:** Simulation.query({kind:"relocation", target:"depot"|"facility", index:int, position:Vector2}) returns {} if invalid; on valid offer a dictionary with at least level_id, target, index (facility may use 0), from, position, price, and path for depot or routes for facility. Submit type move_depot or move_facility with the unaltered offer; recompute equality and balance before committing. Empty/no-cost changes still require confirmation. Agree exact extra fields among module owners. Save schema version 12 supports moved facility coordinates in current and remote regions.

- [ ] Build: test stale, repeat, busy/blocked, unaffordable, capacity 6, time/price, free unconnected, preservation of index and path. Own core/logistics.gd and core/simulation.gd. Coordinate with sites for facility domain logic and UI for read-only quotes. Keep automation events and invalidation.
- [ ] Sites: test facility selection, stationary footprints and natural movement. Own a new core/base_construction.gd (or agreed path) and focused tests. Quote all path replacements from new base and apply transaction atomically; coordinate derived task/renderer caches in simulation with build.
- [ ] UI: test workshop entry, current and candidate previews, two-step tap/confirm, cancel, user-visible invalid/busy/cost text on normal and wide dimensions. Own workshop.gd, game.gd, world_view.gd and targeted new UI tests.
- [ ] Persistence: test preexisting formats, v12 default/custom seed, remote reload, corrupt site refusal/immutability. Own world_state, save_codec (remote only if necessary), and related tests.
- [ ] Freight: independent integration regression across both relocation targets; keep truck schedules/packets/resources exact, block busy local line, keep reachable routes. Own test only.
- [ ] QA: register counts, run clean baseline and integrated full suite, collect default/long-screen graphics, verify exact results. Only QA owns the runner and integrated imports.
