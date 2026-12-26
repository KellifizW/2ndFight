extends RefCounted
## Pure golden-trace scenario driver (Issue #94): replays the
## golden_trace_recorder input script and wait conditions against
## PureSimCore (no scene tree) and compares all 599 frames at 0.0001.
## Shared by tests/pure_golden_trace_harness.gd (standalone) and
## frame test test_59.

const TRACE_PATH: String = "res://tests/golden_traces/dav_vs_den_core.json"
const EPS: float = 0.0001

var sim: RefCounted
var rows: Array = []
var scenario_error: String = ""
var FS: GDScript


func run() -> Dictionary:
	FS = load("res://scripts/core/FighterState.gd")
	sim = load("res://scripts/core/PureSimCore.gd").new("DAV", "DEN")
	_run_scenario()
	var expected: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TRACE_PATH))
	var mismatches: Array = _compare(expected.get("frames", []), rows)
	return {
		"frames": rows.size(),
		"expected": expected.get("frames", []).size(),
		"mismatches": mismatches,
		"scenario_error": scenario_error,
	}


func _input(overrides: Dictionary = {}) -> Dictionary:
	var d: Dictionary = load("res://scripts/input/InputFrame.gd").empty().to_dict()
	d.merge(overrides, true)
	return d


var _button_queue: Array = []


func _step(p1: Dictionary = {}, p2: Dictionary = {}) -> void:
	# Device button presses reach the fighter 2 physics frames later
	# (InputBuffer/PlayerController sampling in the live shell, as
	# recorded in the golden trace); direction/jump are immediate.
	var now: Array = [{}, {}]
	for i in 2:
		var src: Dictionary = p1 if i == 0 else p2
		var delayed: Dictionary = {}
		for key in src:
			if (key.ends_with("_pressed") and key != "jump_pressed" and key != "spm2_pressed") or (key == "attack_type" and src[key] != "fireballM"):
				delayed[key] = src[key]
			else:
				now[i][key] = src[key]
		if not delayed.is_empty():
			_button_queue.append([sim.frame + 2, i, delayed])
	var due: Array = []
	for entry in _button_queue:
		if int(entry[0]) <= sim.frame:
			now[int(entry[1])].merge(entry[2], true)
		else:
			due.append(entry)
	_button_queue = due
	sim.step([_input(now[0]), _input(now[1])])
	rows.append(sim.snapshot_row())


func _wait(cond: Callable, max_frames: int, p1: Dictionary = {}, p2: Dictionary = {}) -> bool:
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


func _run_scenario() -> void:
	for i in 10:
		sim.step([_input(), _input()])
	sim.frame = 0
	rows.append(sim.snapshot_row())

	# Walk forward 24 frames, idle 8.
	for i in 24:
		_step({"input_dir": 1})
	for i in 8:
		_step()

	# Jump and land.
	_step({"jump_pressed": true})
	if not _wait(func(): return not _p1().is_on_floor(), 120):
		scenario_error = "P1 did not leave ground"
		return
	if not _wait(func(): return _p1().is_on_floor() and not _p1().is_jumping \
			and not FS.is_landing_active(_p1()), 360):
		scenario_error = "P1 did not finish landing"
		return
	for i in 6:
		_step()

	# st_lp hit, cancel into fireball.
	sim.teleport(sim.fighters[0], 550.0)
	sim.teleport(sim.fighters[1], 670.0)
	_step()
	_step()
	var p2_hp: float = _p2().current_health
	_step({"st_lp_pressed": true, "attack_type": "st_lp"})
	if not _wait(func(): return _p2().current_health < p2_hp - 0.001, 180):
		scenario_error = "st_lp did not hit"
		return
	if not _wait(func(): return sim.fighters[0].cancel_open, 90):
		scenario_error = "cancel window did not open"
		return
	_step({"spm2_pressed": true, "attack_type": "fireballM"})
	if not _wait(func(): return _p1().move_set.is_spmove, 30):
		scenario_error = "fireball did not start"
		return
	if not _wait(func(): return not _p1().move_set.is_spmove, 240):
		scenario_error = "fireball did not finish"
		return
	for i in 8:
		_step()

	# Throw.
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable before throw"
		return
	sim.teleport(sim.fighters[0], 600.0)
	sim.teleport(sim.fighters[1], 680.0)
	sim.restore_facing()
	_step()
	_step()
	_step({"st_lp_pressed": true, "st_lk_pressed": true, "throw_pressed": true, "attack_type": "throw"})
	if not _wait(func(): return FS.state_name(FS.resolve(_p1())) == "THROWING" \
			or FS.state_name(FS.resolve(_p2())) == "BEING_THROWN", 60):
		scenario_error = "throw did not start"
		return
	if not _wait(func(): return FS.state_name(FS.resolve(_p1())) != "THROWING" \
			and FS.state_name(FS.resolve(_p2())) != "BEING_THROWN" \
			and not _p1().is_attacking, 480):
		scenario_error = "throw did not finish"
		return
	for i in 10:
		_step()

	# P1 gets hit.
	if not _wait(_both_actionable, 600):
		scenario_error = "not actionable before P2 attack"
		return
	sim.teleport(sim.fighters[0], 600.0)
	sim.teleport(sim.fighters[1], 720.0)
	sim.restore_facing()
	_step()
	_step()
	var p1_hp: float = _p1().current_health
	_step({}, {"st_lp_pressed": true, "attack_type": "st_lp"})
	if not _wait(func(): return _p1().current_health < p1_hp - 0.001 \
			or FS.is_hit_active(_p1()), 180):
		scenario_error = "P2 st_lp did not hit"
		return
	if not _wait(func(): return not FS.is_hit_active(_p1()) and _p1().hitstun_frames == 0, 360):
		scenario_error = "P1 did not recover"
		return
	for i in 6:
		_step()

	# P1 blocks (proximity).
	if not _wait(_both_actionable, 480):
		scenario_error = "not actionable before block"
		return
	sim.teleport(sim.fighters[0], 600.0)
	sim.teleport(sim.fighters[1], 720.0)
	sim.restore_facing()
	_step()
	_step()
	for i in 10:
		_step({"input_dir": -1})
	_step({"input_dir": -1}, {"st_mp_pressed": true, "attack_type": "st_mp"})
	if not _wait(func(): return FS.is_blocking_active(_p1()) or _p1().blockstun_frames > 0 \
			or FS.state_name(FS.resolve(_p1())) in ["BLOCKSTUN", "PROXIMITY_BLOCK"],
			180, {"input_dir": -1}):
		scenario_error = "P1 did not block"
		return
	_wait(func(): return _p1().blockstun_frames == 0 \
		and not FS.is_blocking_active(_p1()), 360, {"input_dir": -1})
	for i in 6:
		_step()


func _compare(expected: Array, actual: Array) -> Array:
	var mismatches: Array = []
	if expected.size() != actual.size():
		mismatches.append("frame_count expected %d actual %d" % [expected.size(), actual.size()])
	for i in mini(expected.size(), actual.size()):
		for seat in ["p1", "p2"]:
			var e: Dictionary = expected[i][seat]
			var a: Dictionary = actual[i][seat]
			for key in ["state", "anim"]:
				if str(e[key]) != str(a[key]):
					mismatches.append("f%d %s.%s exp %s act %s" % [i, seat, key, e[key], a[key]])
			for key in ["hitbox_active", "hurtbox_active"]:
				if bool(e[key]) != bool(a[key]):
					mismatches.append("f%d %s.%s exp %s act %s" % [i, seat, key, e[key], a[key]])
			for key in ["x", "y", "hp", "hitbox_x", "hitbox_y", "hurtbox_x", "hurtbox_y", "anim_pos"]:
				if abs(float(e[key]) - float(a[key])) > EPS:
					mismatches.append("f%d %s.%s exp %s act %s" % [i, seat, key, e[key], a[key]])
	return mismatches
