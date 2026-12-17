extends RefCounted

## Test-only on-topic helper; caller owns any origin fixture. No mutation of pose, cargo,
## visit permissions, saves or target configuration. Uses only public Simulation steps.
static func drive(sim: Simulation, heading: Vector2, steps: int, stop_at := 0) -> Array:
	var events := []
	if steps <= 0 or not heading.is_finite() \
			or not sim.submit({"type": &"set_move_input", "payload": {"direction": heading}}).ok:
		return events
	for step in steps:
		events.append_array(sim.advance_to(sim.state.tick + 1))
		if stop_at > 0 and sim.state.level_id == stop_at:
			break
	sim.submit({"type": &"set_move_input", "payload": {"direction": Vector2.ZERO}})
	return events
