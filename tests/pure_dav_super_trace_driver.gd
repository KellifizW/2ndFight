extends RefCounted
## AI-compat D2: DAV super full-flow golden-trace driver.
##
## Replays a deterministic super scenario against PureSimCore
## (no scene tree): walk in, super hits DEN (opening freeze,
## multi-window active, hitstun, recovery), both actionable
## again, then a whiffed super at range running to completion.
## The game has no meter/gauge system (super has no resource
## cost in JSON or code), so there is no meter field to lock.
## Rows use the same snapshot_row() shape as the other traces.
## The committed JSON is generated twice and written only if
## both runs match (tests/generate_dav_super_trace.gd);
## test_74 locks it. Wan has not visually confirmed this trace.

const TRACE_PATH: String = "res://tests/golden_traces/dav_super_core.json"
const EPS: float = 0.0001

var sim: RefCounted
var rows: Array = []
var scenario_error: String = ""
var FS: GDScript


func run() -> Dictionary:
	FS = load("res://scripts/core/FighterState.gd")
	sim = load("res://scripts/core/PureSimCore.gd").new("DAV", "DEN")
	_run_scenario()
	var expected: Dictionary = {}
	if FileAccess.file_exists(TRACE_PATH):
		expected = JSON.parse_string(FileAccess.get_file_as_string(TRACE_PATH))
	var mismatches: Array = []
	if not expected.is_empty():
		mismatches = _compare(expected.get("frames", []), rows)
	return {
		"frames": rows.size(),
		"expected": expected.get("frames", []).size(),
		"mismatches": mismatches,
		"scenario_error": scenario_error,
		"rows": rows,
		"coverage": coverage_failures(rows),
	}


func trace_dict() -> Dictionary:
	return {
		"schema_version": 1,
		"scenario": "dav_super_core",
		"matchup": ["DAV", "DEN"],
		"physics_fps": 120,
		"ai": false,
		"meter": "none in game; super has no resource cost",
		"recorded_fields": [
			"x", "y", "state", "hp",
			"hitbox_active", "hitbox_x", "hitbox_y",
			"hurtbox_active", "hurtbox_x", "hurtbox_y",
			"anim", "anim_pos",
		],
		"frame_count": rows.size(),
		"frames": rows,
	}


## Sanity/coverage gate: super must actually run twice (hit +
## whiff), its hitbox must go active, DEN must take damage and
## enter hitstun during the first, take none during the whiff,
## HP only moves downward within [0, 100], positions stay in
## the arena, no NaN, and DAV must return to a non-super anim
## after each super (recovery completes).
func coverage_failures(trace_rows: Array) -> Array:
	var failures: Array = []
	if trace_rows.is_empty():
		return ["trace has no frames"]
	var super_runs := 0
	var in_super := false
	var saw_super_hitbox := false
	var saw_den_hitstun := false
	var den_hp_at_second_super := -1.0
	var den_hp_after_second_super := -1.0
	var prev_hp := [100.0, 100.0]
	for row in trace_rows:
		for seat_i in 2:
			var f: Dictionary = row["p1" if seat_i == 0 else "p2"]
			for key in ["x", "y", "hp", "hitbox_x", "hitbox_y",
					"hurtbox_x", "hurtbox_y", "anim_pos"]:
				if is_nan(float(f[key])) or is_inf(float(f[key])):
					failures.append("frame %d seat %d %s not finite" % [
						int(row["i"]), seat_i, key])
			if float(f["x"]) < -50.0 or float(f["x"]) > 1650.0:
				failures.append("frame %d seat %d x out of arena: %s" % [
					int(row["i"]), seat_i, str(f["x"])])
			if float(f["y"]) > 600.0 or float(f["y"]) < 0.0:
				failures.append("frame %d seat %d y out of bounds: %s" % [
					int(row["i"]), seat_i, str(f["y"])])
			if float(f["hp"]) > prev_hp[seat_i] + EPS or float(f["hp"]) < 0.0:
				failures.append("frame %d seat %d hp %s -> %s" % [
					int(row["i"]), seat_i, str(prev_hp[seat_i]), str(f["hp"])])
			prev_hp[seat_i] = float(f["hp"])
		var a: Dictionary = row["p1"]
		var b: Dictionary = row["p2"]
		if str(a["anim"]) == "super":
			if not in_super:
				super_runs += 1
				if super_runs == 2:
					den_hp_at_second_super = float(b["hp"])
			in_super = true
			if bool(a["hitbox_active"]):
				saw_super_hitbox = true
		elif in_super:
			in_super = false
			if super_runs == 2:
				den_hp_after_second_super = float(b["hp"])
		if str(b["state"]) == "HITSTUN":
			saw_den_hitstun = true
	if super_runs != 2:
		failures.append("expected 2 super runs, saw %d" % super_runs)
	if not saw_super_hitbox:
		failures.append("super hitbox never active")
	if not saw_den_hitstun:
		failures.append("DEN never entered hitstun")
	var last: Dictionary = trace_rows[trace_rows.size() - 1]
	if float(last["p2"]["hp"]) >= 100.0 - EPS:
		failures.append("DEN never took super damage")
	if den_hp_at_second_super >= 0.0 and den_hp_after_second_super >= 0.0 \
			and den_hp_after_second_super < den_hp_at_second_super - EPS:
		failures.append("whiffed super still damaged DEN")
	if str(last["p1"]["anim"]) == "super":
		failures.append("trace ends mid-super; recovery incomplete")
	return failures


func _input(overrides: Dictionary = {}) -> Dictionary:
	var d: Dictionary = load("res://scripts/input/InputFrame.gd").empty().to_dict()
	d.merge(overrides, true)
	return d


func _step(p1: Dictionary = {}, p2: Dictionary = {}) -> void:
	sim.step([_input(p1), _input(p2)])
	rows.append(sim.snapshot_row())


func _wait(cond: Callable, max_frames: int, p1: Dictionary = {},
		p2: Dictionary = {}) -> bool:
	for i in max_frames:
		_step(p1, p2)
		if cond.call():
			return true
	return false


func _p1() -> RefCounted:
	return sim.fighters[0].snap


func _p2() -> RefCounted:
	return sim.fighters[1].snap


func _both_actionable() -> bool:
	return _p1().is_on_floor() and _p2().is_on_floor() \
		and not FS.is_input_locked(_p1()) \
		and not FS.is_input_locked(_p2()) \
		and not _p1().is_attacking and not _p2().is_attacking \
		and not FS.is_blocking_active(_p1()) \
		and not FS.is_blocking_active(_p2()) \
		and not _p1().move_set.is_spmove and not _p2().move_set.is_spmove


func _place(x1: float, x2: float) -> void:
	sim.teleport(sim.fighters[0], x1)
	sim.teleport(sim.fighters[1], x2)
	sim.restore_facing()
	_step()
	_step()


func _super_done(max_frames: int) -> bool:
	if not _wait(func(): return _p1().move_set.is_spmove, 60):
		return false
	return _wait(func(): return not _p1().move_set.is_spmove, max_frames)


func _run_scenario() -> void:
	for i in 10:
		sim.step([_input(), _input()])
	sim.frame = 0
	rows.append(sim.snapshot_row())

	# Walk in, idle.
	for i in 24:
		_step({"input_dir": 1})
	for i in 8:
		_step()

	# Super hits DEN at close range: freeze, active windows,
	# hitstun, full recovery.
	_place(600.0, 730.0)
	var den_hp: float = _p2().current_health
	_step({"super_pressed": true})
	if not _super_done(900):
		scenario_error = "super (hit) did not start/finish"
		return
	if _p2().current_health >= den_hp - 0.001:
		scenario_error = "super did not hit DEN"
		return
	if not _wait(_both_actionable, 900):
		scenario_error = "not actionable after super hit"
		return
	for i in 8:
		_step()

	# Whiffed super at range: full duration, no damage.
	_place(400.0, 1200.0)
	den_hp = _p2().current_health
	_step({"super_pressed": true})
	if not _super_done(900):
		scenario_error = "super (whiff) did not start/finish"
		return
	if _p2().current_health < den_hp - 0.001:
		scenario_error = "whiffed super damaged DEN"
		return
	if not _wait(_both_actionable, 900):
		scenario_error = "not actionable after super whiff"
		return
	for i in 8:
		_step()


func _compare(expected: Array, actual: Array) -> Array:
	var mismatches: Array = []
	if expected.size() != actual.size():
		mismatches.append("frame_count expected %d actual %d" % [
			expected.size(), actual.size()])
	for i in mini(expected.size(), actual.size()):
		for seat in ["p1", "p2"]:
			var e: Dictionary = expected[i][seat]
			var a: Dictionary = actual[i][seat]
			for key in ["state", "anim"]:
				if str(e[key]) != str(a[key]):
					mismatches.append("f%d %s.%s exp %s act %s" % [
						i, seat, key, e[key], a[key]])
			for key in ["hitbox_active", "hurtbox_active"]:
				if bool(e[key]) != bool(a[key]):
					mismatches.append("f%d %s.%s exp %s act %s" % [
						i, seat, key, e[key], a[key]])
			for key in ["x", "y", "hp", "hitbox_x", "hitbox_y",
					"hurtbox_x", "hurtbox_y", "anim_pos"]:
				if abs(float(e[key]) - float(a[key])) > EPS:
					mismatches.append("f%d %s.%s exp %s act %s" % [
						i, seat, key, e[key], a[key]])
	return mismatches
