extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat E2 follow-up: mutual throw resolves as throw
## escape (live ThrowHandler design) instead of both seats
## sticking in THROWING. WOO has no throw_enter clip, so the
## pure core mirrors DAV/DEN throw timing/box as fallback.


func run() -> bool:
	var sim: RefCounted = load(
		"res://scripts/core/PureSimCore.gd").new("WOO", "WOO")
	var empty: Dictionary = load(
		"res://scripts/input/InputFrame.gd").empty().to_dict()
	var throw_input: Dictionary = empty.duplicate()
	throw_input.merge({"throw_pressed": true, "attack_type": "throw"}, true)
	sim.fighters[0].snap.fixed_position.x = 700000
	sim.fighters[1].snap.fixed_position.x = 780000
	for rt in sim.fighters:
		rt.snap.sync_global_position()
	var saw_escape: bool = false
	for frame in 600:
		var inputs: Array = [throw_input, throw_input] if frame == 0 \
			else [empty, empty]
		for e in sim.step(inputs):
			if String(e.get("method", "")) == "throw_escape":
				saw_escape = true
	check(saw_escape, "mutual throw did not trigger throw_escape")
	for seat_i in 2:
		var snap: RefCounted = sim.fighters[seat_i].snap
		check(snap.current_health == 100.0,
			"seat %d took damage in throw escape: %.1f" % [
				seat_i, snap.current_health])
		check(not snap.is_being_thrown,
			"seat %d stuck being thrown after escape" % seat_i)
	return not has_failures()
