extends RefCounted
## AI-compat D1: WOO vs DAV golden-trace scenario driver.
##
## Replays a deterministic core scenario against PureSimCore
## (no scene tree): walk, jump/land, 623K (42 logic frames,
## active + recovery), 214K, fireball, WOO gets hit, WOO blocks.
## Rows use the same snapshot_row() shape as the DAV vs DEN
## trace so both traces share one comparison format. The
## committed JSON is generated twice and written only if both
## runs match (tests/frame_tests/generate_woo_vs_dav_trace.gd);
## test_73 locks it. Wan has not visually confirmed this trace.

const TRACE_PATH: String = "res://tests/golden_traces/woo_vs_dav_core.json"
const EPS: float = 0.0001

var sim: RefCounted
var rows: Array = []
var scenario_error: String = ""
var FS: GDScript


func run() -> Dictionary:
	FS = load("res://scripts/core/FighterState.gd")
	sim = load("res://scripts/core/PureSimCore.gd").new("WOO", "DAV")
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
		"scenario": "woo_vs_dav_core",
		"matchup": ["WOO", "DAV"],
		"physics_fps": 120,
		"ai": false,
		"recorded_fields": [
			"x", "y", "state", "hp",
			"hitbox_active", "hitbox_x", "hitbox_y",
			"hurtbox_active", "hurtbox_x", "hurtbox_y",
			"anim", "anim_pos",
		],
		"frame_count": rows.size(),
		"frames": rows,
	}


## Sanity/coverage gate for a generated trace: every segment
## must actually happen, HP must move only downward within
## [0, 100], positions stay in the arena, no NaN, and 623K
## must leave the ground and land back at ground height.
func coverage_failures(trace_rows: Array) -> Array:
	var failures: Array = []
	if trace_rows.is_empty():
		return ["trace has no frames"]
	var saw_walk := false
	var saw_jump := false
	var saw_623k_air := false
	var saw_623k_land := false
	var saw_214k := false
	var saw_fireball := false
	var saw_dav_hit := false
	var saw_woo_hit := false
	var saw_block := false
	var prev_hp := [100.0, 100.0]
	var x0: float = float(trace_rows[0]["p1"]["x"])
	var in_623k := false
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
		if float(a["x"]) > x0 + 10.0:
			saw_walk = true
		if str(a["state"]) == "JUMP":
			saw_jump = true
		if str(a["anim"]) == "623K":
			in_623k = true
			if float(a["y"]) < 500.0:
				saw_623k_air = true
			if saw_623k_air and absf(float(a["y"]) - 550.0) < 1.0:
				saw_623k_land = true
		elif in_623k and absf(float(a["y"]) - 550.0) < 1.0:
			saw_623k_land = true
		if str(a["anim"]) == "214K":
			saw_214k = true
		if str(a["anim"]) == "fireball":
			saw_fireball = true
		if float(b["hp"]) < 100.0 - EPS:
			saw_dav_hit = true
		if str(a["state"]) == "HITSTUN":
			saw_woo_hit = true
		if str(a["state"]) in ["BLOCKSTUN", "PROXIMITY_BLOCK"]:
			saw_block = true
	if not saw_walk:
		failures.append("trace never showed WOO walking")
	if not saw_jump:
		failures.append("trace never showed WOO jumping")
	if not saw_623k_air:
		failures.append("623K never left the ground")
	if not saw_623k_land:
		failures.append("623K never landed back at ground height")
	if not saw_214k:
		failures.append("trace never showed 214K")
	if not saw_fireball:
		failures.append("trace never showed fireball")
	if not saw_dav_hit:
		failures.append("DAV never took damage")
	if not saw_woo_hit:
		failures.append("WOO never entered hitstun")
	if not saw_block:
		failures.append("WOO never blocked")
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


func _special_done(max_frames: int) -> bool:
	if not _wait(func(): return _p1().move_set.is_spmove, 30):
		return false
	return _wait(func(): return not _p1().move_set.is_spmove, max_frames)


func _run_scenario() -> void:
	for i in 10:
		sim.step([_input(), _input()])
	sim.frame = 0
	rows.append(sim.snapshot_row())

	# Walk forward 24 physics frames, idle 8.
	for i in 24:
		_step({"input_dir": 1})
	for i in 8:
		_step()

	# Jump and land.
	_step({"jump_pressed": true})
	if not _wait(func(): return not _p1().is_on_floor(), 120):
		scenario_error = "WOO did not leave ground"
		return
	if not _wait(func(): return _p1().is_on_floor() and not _p1().is_jumping \
			and not FS.is_landing_active(_p1()), 360):
		scenario_error = "WOO did not finish landing"
		return
	for i in 6:
		_step()

	# 623K into DAV at knee range: full 42-logic-frame move
	# (startup/active/recovery) must run to completion.
	_place(550.0, 700.0)
	var dav_hp: float = _p2().current_health
	_step({"sp623k_pressed": true})
	if not _special_done(240):
		scenario_error = "623K did not start/finish"
		return
	if _p2().current_health >= dav_hp - 0.001:
		scenario_error = "623K did not hit DAV"
		return
	for i in 8:
		_step()

	# 214K at mid range.
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable before 214K"
		return
	_place(500.0, 800.0)
	_step({"sp214k_pressed": true})
	if not _special_done(360):
		scenario_error = "214K did not start/finish"
		return
	for i in 8:
		_step()

	# Fireball from range; DAV takes the projectile hit.
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable before fireball"
		return
	_place(450.0, 950.0)
	dav_hp = _p2().current_health
	_step({"spm2_pressed": true})
	if not _wait(func(): return _p1().move_set.is_spmove, 30):
		scenario_error = "fireball did not start"
		return
	if not _wait(func(): return _p2().current_health < dav_hp - 0.001, 480):
		scenario_error = "fireball did not hit DAV"
		return
	if not _wait(func(): return not _p1().move_set.is_spmove, 240):
		scenario_error = "fireball special did not finish"
		return
	for i in 8:
		_step()

	# WOO gets hit by DAV st_lp.
	if not _wait(_both_actionable, 600):
		scenario_error = "not actionable before DAV attack"
		return
	_place(600.0, 720.0)
	var woo_hp: float = _p1().current_health
	_step({}, {"st_lp_pressed": true, "attack_type": "st_lp"})
	if not _wait(func(): return _p1().current_health < woo_hp - 0.001 \
			or FS.is_hit_active(_p1()), 180):
		scenario_error = "DAV st_lp did not hit WOO"
		return
	if not _wait(func(): return not FS.is_hit_active(_p1()) \
			and _p1().hitstun_frames == 0, 360):
		scenario_error = "WOO did not recover from hitstun"
		return
	for i in 6:
		_step()

	# WOO blocks DAV st_mp (hold back).
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable before block"
		return
	_place(600.0, 675.0)
	for i in 4:
		_step({"input_dir": -1})
	woo_hp = _p1().current_health
	_step({"input_dir": -1}, {"st_mp_pressed": true, "attack_type": "st_mp"})
	if not _wait(func(): return _p1().blockstun_frames > 0 \
			or FS.state_name(FS.resolve(_p1())) == "BLOCKSTUN",
			180, {"input_dir": -1}):
		scenario_error = "WOO did not block"
		return
	if _p1().current_health < woo_hp - 0.001:
		scenario_error = "blocked hit still damaged WOO"
		return
	_wait(func(): return _p1().blockstun_frames == 0 \
		and not FS.is_blocking_active(_p1()), 360, {"input_dir": -1})
	for i in 6:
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
