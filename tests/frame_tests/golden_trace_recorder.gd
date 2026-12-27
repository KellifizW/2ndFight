extends "res://tests/frame_tests/frame_test_case.gd"
## Golden-trace recorder for DAV vs DEN.
##
## Plays one deterministic input script with AI off and snapshots both
## fighters every physics frame. The committed JSON is the behavior
## baseline that later boxes slices must leave unchanged.
##
## Recorded fields per fighter:
##   position (fixed_position / 1000), FighterState name, HP,
##   hitbox/hurtbox on-off and global position.
## Animation is read through animation_state, never AnimationPlayer.current_animation.

const TRACE_PATH: String = "res://tests/golden_traces/dav_vs_den_core.json"
const POS_EPS: float = 0.0001
const SIM_SCALE_F: float = 1000.0

var recorded_frames: Array = []
var scenario_error: String = ""


func run() -> bool:
	var trace: Dictionary = await capture_trace()
	check(scenario_error == "", "golden trace scenario failed: %s" % scenario_error)
	check(trace.get("frames", []).size() > 0, "golden trace should contain frames")
	return not has_failures()


func capture_trace() -> Dictionary:
	recorded_frames = []
	scenario_error = ""
	_force_ai_off()
	await await_frames(10)
	_record_frame()

	# Temporary probe: can P2 attack at spawn range?
	await _walk_forward()
	await _jump_and_land()
	await _st_lp_hit_then_cancel_fireball()
	await _throw_opponent()
	await _p1_gets_hit()
	await _p1_blocks()

	return {
		"schema_version": 1,
		"scenario": "dav_vs_den_core",
		"matchup": ["DAV", "DEN"],
		"physics_fps": 120,
		"ai": false,
		"recorded_fields": [
			"x", "y", "state", "hp",
			"hitbox_active", "hitbox_x", "hitbox_y",
			"hurtbox_active", "hurtbox_x", "hurtbox_y",
			"anim", "anim_pos",
		],
		"frame_count": recorded_frames.size(),
		"frames": recorded_frames,
	}


func compare_traces(expected: Dictionary, actual: Dictionary) -> Array[String]:
	var mismatches: Array[String] = []
	if int(expected.get("schema_version", -1)) != int(actual.get("schema_version", -2)):
		mismatches.append("schema_version expected %s actual %s" % [
			str(expected.get("schema_version")), str(actual.get("schema_version"))])
	if str(expected.get("scenario", "")) != str(actual.get("scenario", "")):
		mismatches.append("scenario expected %s actual %s" % [
			str(expected.get("scenario")), str(actual.get("scenario"))])

	var exp_frames: Array = expected.get("frames", []) as Array
	var act_frames: Array = actual.get("frames", []) as Array
	if exp_frames.size() != act_frames.size():
		mismatches.append("frame_count expected %d actual %d" % [exp_frames.size(), act_frames.size()])
		return mismatches

	for i in exp_frames.size():
		var exp_row: Dictionary = exp_frames[i] as Dictionary
		var act_row: Dictionary = act_frames[i] as Dictionary
		if int(exp_row.get("i", -1)) != int(act_row.get("i", -2)):
			mismatches.append("frame %d index expected %s actual %s" % [
				i, str(exp_row.get("i")), str(act_row.get("i"))])
		_compare_fighter(mismatches, i, "p1", exp_row.get("p1", {}), act_row.get("p1", {}))
		_compare_fighter(mismatches, i, "p2", exp_row.get("p2", {}), act_row.get("p2", {}))
		if mismatches.size() >= 12:
			mismatches.append("further mismatches omitted")
			break
	return mismatches


func coverage_failures(trace: Dictionary) -> Array[String]:
	var failures: Array[String] = []
	var frames: Array = trace.get("frames", []) as Array
	if frames.is_empty():
		failures.append("trace has no frames")
		return failures

	var saw_walk: bool = false
	var saw_jump: bool = false
	var saw_p2_hit: bool = false
	var saw_fireball_cancel: bool = false
	var saw_throw: bool = false
	var saw_p1_hit: bool = false
	var saw_block: bool = false
	var p2_hp0: float = float(((frames[0] as Dictionary).get("p2", {}) as Dictionary).get("hp", 100.0))
	var p1_hp0: float = float(((frames[0] as Dictionary).get("p1", {}) as Dictionary).get("hp", 100.0))
	var x0: float = float(((frames[0] as Dictionary).get("p1", {}) as Dictionary).get("x", 0.0))

	for row_var: Variant in frames:
		var row: Dictionary = row_var as Dictionary
		var a: Dictionary = row.get("p1", {}) as Dictionary
		var b: Dictionary = row.get("p2", {}) as Dictionary
		if float(a.get("x", x0)) > x0 + 10.0:
			saw_walk = true
		if str(a.get("state", "")) == "JUMP" or float(a.get("y", 550.0)) < 540.0:
			saw_jump = true
		if float(b.get("hp", p2_hp0)) < p2_hp0 - 0.001:
			saw_p2_hit = true
		if str(a.get("state", "")) == "SPECIAL_MOVE":
			saw_fireball_cancel = true
		if str(a.get("state", "")) == "THROWING" or str(b.get("state", "")) == "BEING_THROWN":
			saw_throw = true
		if float(a.get("hp", p1_hp0)) < p1_hp0 - 0.001 or str(a.get("state", "")) == "HITSTUN":
			saw_p1_hit = true
		if str(a.get("state", "")) == "BLOCKSTUN" or str(a.get("state", "")) == "PROXIMITY_BLOCK":
			saw_block = true

	if not saw_walk:
		failures.append("trace never showed P1 walking forward")
	if not saw_jump:
		failures.append("trace never showed P1 jumping")
	if not saw_p2_hit:
		failures.append("trace never showed st_lp hitting P2")
	if not saw_fireball_cancel:
		failures.append("trace never showed P1 cancel into fireball")
	if not saw_throw:
		failures.append("trace never showed a throw")
	if not saw_p1_hit:
		failures.append("trace never showed P1 being hit")
	if not saw_block:
		failures.append("trace never showed P1 blocking")
	return failures


func _force_ai_off() -> void:
	p1.is_ai_controlled = false
	p2.is_ai_controlled = false
	var cpu = world.get_node_or_null("CPUController")
	if cpu != null and cpu.has_method("set_ai_enabled"):
		cpu.set_ai_enabled("player_a", false)
		cpu.set_ai_enabled("player_b", false)


func _walk_forward() -> void:
	Input.action_press("move_right")
	for i in 24:
		await _step()
	Input.action_release("move_right")
	for i in 8:
		await _step()


func _jump_and_land() -> void:
	Input.action_press("jump")
	await _step()
	Input.action_release("jump")
	var me = p1
	var left_ground: bool = await _wait_record(func(): return not me.is_on_floor(), 120)
	if not left_ground:
		scenario_error = "P1 did not leave the ground after jump"
		return
	var landed: bool = await _wait_record(
		func(): return me.is_on_floor() and not me.is_jumping and not FighterState.is_landing_active(me), 360)
	if not landed:
		scenario_error = "P1 did not finish jump landing"
		return
	for i in 6:
		await _step()


func _st_lp_hit_then_cancel_fireball() -> void:
	# Close enough for DAV st_lp (hitbox front ~172px) without overlapping pushboxes.
	teleport_x(p1, 550.0)
	teleport_x(p2, 670.0)
	await _step()
	await _step()

	var p2_hp_before: float = _hp(p2)
	Input.action_press("st_lp")
	await _step()
	Input.action_release("st_lp")

	var defender = p2
	var hit: bool = await _wait_record(func(): return _hp(defender) < p2_hp_before - 0.001, 180)
	if not hit:
		scenario_error = "st_lp did not hit P2"
		return

	var attacker = p1
	var window_open: bool = await _wait_record(
		func():
			return attacker.cancel_window_handler != null \
				and attacker.cancel_window_handler.is_window_open, 90)
	if not window_open:
		scenario_error = "st_lp hit did not open the cancel window"
		return

	Input.action_press("spmove2")
	await _step()
	Input.action_release("spmove2")

	var started_fireball: bool = await _wait_record(
		func(): return attacker.move_set != null and attacker.move_set.is_spmove, 30)
	if not started_fireball:
		scenario_error = "cancel into fireball did not start"
		return

	var fireball_done: bool = await _wait_record(
		func(): return attacker.move_set != null and not attacker.move_set.is_spmove, 240)
	if not fireball_done:
		scenario_error = "fireball special did not finish"
		return
	for i in 8:
		await _step()


func _throw_opponent() -> void:
	var a = p1
	var b = p2
	var recovered: bool = await _wait_record(_both_actionable, 480)
	if not recovered:
		scenario_error = "fighters did not recover before throw"
		return

	teleport_x(p1, 600.0)
	teleport_x(p2, 680.0)
	_restore_facing()
	await _step()
	await _step()

	Input.action_press("st_lp")
	Input.action_press("st_lk")
	await _step()
	Input.action_release("st_lp")
	Input.action_release("st_lk")

	var thrown: bool = await _wait_record(
		func():
			return str(a.get_fighter_state_name()) == "THROWING" \
				or str(b.get_fighter_state_name()) == "BEING_THROWN" \
				or str(a.attack_type) in ["throw_enter", "throw_seq"], 60)
	if not thrown:
		scenario_error = "throw did not start"
		return

	var throw_done: bool = await _wait_record(
		func():
			return str(a.get_fighter_state_name()) != "THROWING" \
				and str(b.get_fighter_state_name()) != "BEING_THROWN" \
				and not a.is_attacking, 480)
	if not throw_done:
		scenario_error = "throw did not finish"
		return
	for i in 10:
		await _step()


func _p1_gets_hit() -> void:
	var recovered: bool = await _wait_record(_both_actionable, 600)
	if not recovered:
		scenario_error = "fighters did not recover before P2 attack"
		return

	teleport_x(p1, 600.0)
	teleport_x(p2, 720.0)
	_restore_facing()
	await _step()
	await _step()

	var p1_hp_before: float = _hp(p1)
	Input.action_press("st_lp_p2")
	await _step()
	Input.action_release("st_lp_p2")

	var attacker = p1
	var hit: bool = await _wait_record(
		func(): return _hp(attacker) < p1_hp_before - 0.001 or FighterState.is_hit_active(attacker), 180)
	if not hit:
		scenario_error = "P2 st_lp did not hit P1"
		return

	var recovered_hit: bool = await _wait_record(
		func(): return not FighterState.is_hit_active(attacker) and attacker.hitstun_frames == 0, 360)
	if not recovered_hit:
		scenario_error = "P1 did not recover from hitstun"
		return
	for i in 6:
		await _step()


func _p1_blocks() -> void:
	var recovered: bool = await _wait_record(_both_actionable, 480)
	if not recovered:
		scenario_error = "fighters did not recover before block"
		return

	teleport_x(p1, 600.0)
	teleport_x(p2, 720.0)
	_restore_facing()
	await _step()
	await _step()

	# P1 faces right, so back is move_left.
	Input.action_press("move_left")
	for i in 10:
		await _step()

	var p1_hp_before: float = _hp(p1)
	Input.action_press("st_mp_p2")
	await _step()
	Input.action_release("st_mp_p2")

	var defender = p1
	var blocked: bool = await _wait_record(
		func():
			return FighterState.is_blocking_active(defender) or defender.blockstun_frames > 0 \
				or str(defender.get_fighter_state_name()) in ["BLOCKSTUN", "PROXIMITY_BLOCK"], 180)
	if not blocked:
		Input.action_release("move_left")
		scenario_error = "P1 did not block P2 st_mp"
		return
	if _hp(p1) < p1_hp_before - 0.001:
		Input.action_release("move_left")
		scenario_error = "blocked hit still damaged P1"
		return

	var block_done: bool = await _wait_record(
		func(): return defender.blockstun_frames == 0 and not FighterState.is_blocking_active(defender), 360)
	Input.action_release("move_left")
	if not block_done:
		scenario_error = "P1 did not leave blockstun"
		return
	for i in 6:
		await _step()


func _step() -> void:
	await await_frames(1)
	_record_frame()


func _wait_record(cond_fn: Callable, max_frames: int) -> bool:
	for i in max_frames:
		await _step()
		if cond_fn.call():
			return true
	return false


func _record_frame() -> void:
	recorded_frames.append({
		"i": recorded_frames.size(),
		"p1": _snapshot(p1),
		"p2": _snapshot(p2),
	})


func _snapshot(player: Node) -> Dictionary:
	var hit: Dictionary = _box_snapshot(player, "Hitbox/HitShape")
	var hurt: Dictionary = _box_snapshot(player, "Hurtbox/HurtShape")
	var anim_name: String = ""
	var anim_pos: float = 0.0
	if player.animation_state != null:
		anim_name = str(player.animation_state.get_current_node())
		anim_pos = float(player.animation_state.get_current_play_position())
	return {
		"x": float(player.fixed_position.x) / SIM_SCALE_F,
		"y": float(player.fixed_position.y) / SIM_SCALE_F,
		"state": str(player.get_fighter_state_name()),
		"hp": _hp(player),
		"hitbox_active": bool(hit.get("active", false)),
		"hitbox_x": float(hit.get("x", 0.0)),
		"hitbox_y": float(hit.get("y", 0.0)),
		"hurtbox_active": bool(hurt.get("active", false)),
		"hurtbox_x": float(hurt.get("x", 0.0)),
		"hurtbox_y": float(hurt.get("y", 0.0)),
		"anim": anim_name,
		"anim_pos": anim_pos,
	}


func _box_snapshot(player: Node, shape_path: String) -> Dictionary:
	var shape: Node = player.get_node_or_null(shape_path)
	if shape == null:
		return {"active": false, "x": 0.0, "y": 0.0}
	var disabled: bool = bool(shape.disabled) if "disabled" in shape else false
	return {
		"active": not disabled,
		"x": float(shape.global_position.x),
		"y": float(shape.global_position.y),
	}


func _both_actionable() -> bool:
	return p1.is_on_floor() and p2.is_on_floor() \
		and not FighterState.is_input_locked(p1) \
		and not FighterState.is_input_locked(p2) \
		and not p1.is_attacking and not p2.is_attacking \
		and not FighterState.is_blocking_active(p1) and not FighterState.is_blocking_active(p2) \
		and (p1.move_set == null or not p1.move_set.is_spmove) \
		and (p2.move_set == null or not p2.move_set.is_spmove)


func _restore_facing() -> void:
	p1.facing_direction = 1.0
	p2.facing_direction = -1.0
	if p1.has_method("force_update_facing_direction"):
		p1.force_update_facing_direction()
	if p2.has_method("force_update_facing_direction"):
		p2.force_update_facing_direction()
	# A2 default drive: setup facing must reach the pure sim or
	# write-back restores the pre-teleport facing (block segment
	# then reads move_left as forward and never blocks).
	if world != null and world.get("shadow_compare") != null:
		world.shadow_compare.sync_live_placement()


func _hp(player: Node) -> float:
	if player != null and "current_health" in player:
		return float(player.current_health)
	if player.healthbar == null:
		return -1.0
	return float(player.healthbar.current_health)


func _compare_fighter(mismatches: Array[String], frame_i: int, seat: String, expected: Variant, actual: Variant) -> void:
	if typeof(expected) != TYPE_DICTIONARY or typeof(actual) != TYPE_DICTIONARY:
		mismatches.append("frame %d %s is not a fighter snapshot" % [frame_i, seat])
		return
	var exp: Dictionary = expected as Dictionary
	var act: Dictionary = actual as Dictionary
	for key in ["state", "hitbox_active", "hurtbox_active", "anim"]:
		if str(exp.get(key, null)) != str(act.get(key, null)):
			mismatches.append("frame %d %s.%s expected %s actual %s" % [
				frame_i, seat, key, str(exp.get(key)), str(act.get(key))])
	for key in ["x", "y", "hp", "hitbox_x", "hitbox_y", "hurtbox_x", "hurtbox_y", "anim_pos"]:
		var ev: float = float(exp.get(key, 0.0))
		var av: float = float(act.get(key, 0.0))
		if abs(ev - av) > POS_EPS:
			mismatches.append("frame %d %s.%s expected %s actual %s (eps %s)" % [
				frame_i, seat, key, str(ev), str(av), str(POS_EPS)])
