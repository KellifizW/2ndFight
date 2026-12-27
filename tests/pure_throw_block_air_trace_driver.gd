extends RefCounted
## AI-compat D3: throw / block / air-attack golden-trace driver.
##
## Replays a deterministic scenario against PureSimCore
## (no scene tree): DAV throws DEN (throwing + being-thrown
## through completion), DAV blocks DEN's st_mp (proximity
## block + blockstun, no damage), then DAV jump-in air attack
## hits DEN and lands. Known gap, recorded not covered:
## throw escape / mutual-throw are not modeled in pure core,
## so this trace locks only the modeled throw path.
## Rows use the same snapshot_row() shape as the other traces.
## The committed JSON is generated twice and written only if
## both runs match (tests/generate_throw_block_air_trace.gd);
## test_75 locks it. Wan has not visually confirmed this trace.

const TRACE_PATH: String = "res://tests/golden_traces/throw_block_air_core.json"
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
		"scenario": "throw_block_air_core",
		"matchup": ["DAV", "DEN"],
		"physics_fps": 120,
		"ai": false,
		"known_gaps": "throw escape / mutual-throw not modeled in pure core; not covered",
		"recorded_fields": [
			"x", "y", "state", "hp",
			"hitbox_active", "hitbox_x", "hitbox_y",
			"hurtbox_active", "hurtbox_x", "hurtbox_y",
			"anim", "anim_pos",
		],
		"frame_count": rows.size(),
		"frames": rows,
	}


## Sanity/coverage gate: THROWING and BEING_THROWN must both
## appear, DEN must take throw damage, DAV must enter
## BLOCKSTUN/PROXIMITY_BLOCK without losing HP in that phase,
## an air-attack anim must appear while DAV is airborne and
## DEN must take air-attack damage, HP only moves downward
## within [0, 100], positions stay in the arena, no NaN, and
## the trace ends with both grounded.
func coverage_failures(trace_rows: Array) -> Array:
	var failures: Array = []
	if trace_rows.is_empty():
		return ["trace has no frames"]
	var saw_throwing := false
	var saw_being_thrown := false
	var saw_block := false
	var saw_air_anim := false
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
		if str(a["state"]) == "THROWING":
			saw_throwing = true
		if str(b["state"]) == "BEING_THROWN":
			saw_being_thrown = true
		if str(a["state"]) in ["BLOCKSTUN", "PROXIMITY_BLOCK"]:
			saw_block = true
		if str(a["anim"]).begins_with("jump_") and float(a["y"]) < 500.0:
			saw_air_anim = true
	if not saw_throwing:
		failures.append("DAV never entered THROWING")
	if not saw_being_thrown:
		failures.append("DEN never entered BEING_THROWN")
	if not saw_block:
		failures.append("DAV never blocked")
	if not saw_air_anim:
		failures.append("no airborne air-attack anim")
	var last: Dictionary = trace_rows[trace_rows.size() - 1]
	if float(last["p1"]["hp"]) < 100.0 - EPS:
		failures.append("DAV lost HP; block phase should take no damage")
	if float(last["p2"]["hp"]) >= 100.0 - EPS:
		failures.append("DEN never took damage")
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


func _state(snap: RefCounted) -> String:
	return FS.state_name(FS.resolve(snap))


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


func _run_scenario() -> void:
	for i in 10:
		sim.step([_input(), _input()])
	sim.frame = 0
	rows.append(sim.snapshot_row())

	# Throw: DAV throws DEN at close range, full sequence.
	_place(600.0, 680.0)
	var den_hp: float = _p2().current_health
	_step({"st_lp_pressed": true, "st_lk_pressed": true,
		"throw_pressed": true, "attack_type": "throw"})
	if not _wait(func(): return _state(_p1()) == "THROWING" \
			or _state(_p2()) == "BEING_THROWN", 60):
		scenario_error = "throw did not start"
		return
	if not _wait(func(): return _state(_p1()) != "THROWING" \
			and _state(_p2()) != "BEING_THROWN" \
			and not _p1().is_attacking, 720):
		scenario_error = "throw did not finish"
		return
	if _p2().current_health >= den_hp - 0.001:
		scenario_error = "throw did not damage DEN"
		return
	if not _wait(_both_actionable, 720):
		scenario_error = "not actionable after throw"
		return
	for i in 8:
		_step()

	# Block: DAV holds back, DEN st_mp is blocked, no damage.
	_place(600.0, 720.0)
	var dav_hp: float = _p1().current_health
	for i in 10:
		_step({"input_dir": -1})
	_step({"input_dir": -1}, {"st_mp_pressed": true, "attack_type": "st_mp"})
	if not _wait(func(): return _p1().blockstun_frames > 0 \
			or _state(_p1()) == "BLOCKSTUN",
			180, {"input_dir": -1}):
		scenario_error = "DAV did not block"
		return
	if not _wait(func(): return _p1().blockstun_frames == 0 \
			and not FS.is_blocking_active(_p1()), 360, {"input_dir": -1}):
		scenario_error = "blockstun did not end"
		return
	if _p1().current_health < dav_hp - 0.001:
		scenario_error = "blocked attack still damaged DAV"
		return
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable after block"
		return
	for i in 8:
		_step()

	# Air attack: DAV jumps in, air st_mp hits DEN, lands.
	_place(620.0, 720.0)
	den_hp = _p2().current_health
	_step({"jump_pressed": true})
	if not _wait(func(): return not _p1().is_on_floor(), 120):
		scenario_error = "DAV did not leave ground"
		return
	# Press late on the descent: jump_mp active window is
	# logic 8-12, so pressing near the ground connects.
	for i in 60:
		_step()
	_step({"st_mp_pressed": true})
	if not _wait(func(): return _p2().current_health < den_hp - 0.001, 240):
		scenario_error = "air attack did not hit DEN"
		return
	if not _wait(func(): return _p1().is_on_floor() \
			and not _p1().is_jumping \
			and not FS.is_landing_active(_p1()), 480):
		scenario_error = "DAV did not finish landing"
		return
	if not _wait(_both_actionable, 720):
		scenario_error = "not actionable after air attack"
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
