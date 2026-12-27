extends "res://tests/frame_tests/frame_test_case.gd"
## Driven shadow divergence per system (B2 adaptation).
##
## Originally (live-shell switch step 1 / A3 audit) this case ran
## compare-only: the old live shell drove and PureSimCore
## shadowed it, proving pure modelled walk/jump/dash at zero
## divergence and everything else within one-frame phase caps.
## B2 retired the escape hatch and deleted the live shell, so
## compare-only no longer exists; segments now run driven and
## divergence is measured before write-back correction each
## frame. That measures adapter lag, not modelling error:
## live integrates from last frame's write-back velocity and
## live boxes are idle-driven, so position/box-centre/active
## fields may differ on any frame where velocity or clip
## changes (bounded in magnitude by max_pos_lag, same 45px cap
## as test_61). State/flag/attack_type/hp/stun/proximity
## fields are write-back authoritative and may only differ at
## transition edges (pure enters a state one frame before the
## live display catches up), so they keep small count caps.
## Exact frame-for-frame behaviour is locked by the golden
## trace (test_48/59), not by this case.
##
## C2 box phase: display pose is applied from the snapshot
## before compare, so the A3 one-frame box residual is gone.
## Locked below: box_pose_mismatches == 0, box active never
## diverges, and box centre divergence count never exceeds the
## position (x/y) adapter-lag count for the same seat (centre
## offset is identical; only origin lag remains). Baseline
## before C2: hitbox_x exceeded x by 2 per attack segment
## (st_lp 2 vs 0, powerkk 113 vs 111, super 324 vs 323) and
## hitbox_active diverged once in air/block/crouch_block.

var shadow: Node = null
var results: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var s: Dictionary = shadow.summary()
	results[name] = s
	print("  SHADOW %-12s frames=%d divergences=%d box_pose_mismatch=%d by_field=%s" % [
		name, s.frames_compared, s.divergence_count,
		int(s.get("box_pose_mismatches", -1)), str(s.by_field)])
	if s.first_by_segment.has(name):
		print("    first: %s" % str(s.first_by_segment[name]))


func _settle(frames: int = 90) -> void:
	await await_frames(frames)


func run() -> bool:
	await await_frames(10)
	shadow = world.enable_shadow_compare()
	check(shadow != null, "shadow compare should enable")
	# B2: compare-only retired with the escape hatch; segments
	# run driven and divergence is measured before write-back
	# correction each frame (adapter lag caps below).
	check(shadow.drive_live, "test_60 must run driven")

	# Known system: walk.
	_segment("walk")
	await hold("move_right", 24)
	await _settle(12)
	_finish_segment("walk")

	# Known system: jump and land.
	_segment("jump")
	await tap("jump")
	await _settle(180)
	_finish_segment("jump")

	# Known system: ground normal (whiff, far from opponent).
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("st_lp")
	await tap("st_lp")
	await _settle(90)
	_finish_segment("st_lp")

	# Dash (double-tap forward).
	_segment("dash")
	await tap("move_right")
	await await_frames(1)
	Input.action_press("move_right")
	await await_frames(60)
	Input.action_release("move_right")
	await _settle(30)
	_finish_segment("dash")

	# Crouch + crouching attack (cr_lp).
	_segment("crouch")
	Input.action_press("crouch")
	await await_frames(30)
	await tap("st_lp")
	await await_frames(60)
	Input.action_release("crouch")
	await _settle(30)
	_finish_segment("crouch")

	# Air attack (jump_mp).
	_segment("air_attack")
	await tap("jump")
	await await_frames(20)
	await tap("st_mp")
	await _settle(180)
	_finish_segment("air_attack")

	# Hit (slice 4): st_mp connects at 130px (test_05 geometry);
	# hitstun/knockback/hp must match frame for frame.
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	_segment("hit")
	await tap("st_mp")
	await _settle(360)
	_finish_segment("hit")
	check(p2.current_health < 100.0,
		"hit segment: p2 should have taken damage, hp=%s" % p2.current_health)

	# Block (slice 4): p2 holds back, st_mp is blocked;
	# blockstun/proximity stance must match, hp unchanged.
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	var hp_before_block: float = p2.current_health
	_segment("block")
	Input.action_press("move_right_p2")
	await await_frames(10)
	await tap("st_mp")
	await _settle(360)
	Input.action_release("move_right_p2")
	await _settle(30)
	_finish_segment("block")
	check(is_equal_approx(p2.current_health, hp_before_block),
		"block segment: p2 hp should not drop, %s -> %s" % [hp_before_block, p2.current_health])

	# Proximity whiff (A1): DAV st_mk proximity box reaches
	# 200px, its hitbox only 175px and it has no forward
	# movement. At ~255px separation p2 holding back must
	# enter proximity block (walk-back stops)
	# without taking a hit; entry/exit edges measure the
	# live-vs-pure proximity flag phase difference.
	teleport_x(p1, 425.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	var hp_before_prox: float = p2.current_health
	_segment("proximity")
	# Idle past the 0.3s double-tap dash window so holding
	# back cannot be read as a backdash on either side.
	await _settle(60)
	Input.action_press("move_right_p2")
	await await_frames(2)
	await tap("st_mk")
	var saw_proximity_block: bool = false
	for i in 90:
		await await_frames(1)
		if p2.is_proximity_blocking:
			saw_proximity_block = true
	Input.action_release("move_right_p2")
	await _settle(30)
	_finish_segment("proximity")
	check(saw_proximity_block,
		"proximity segment: p2 never entered proximity block")
	check(is_equal_approx(p2.current_health, hp_before_prox),
		"proximity segment: st_mk should whiff, hp %s -> %s" % [hp_before_prox, p2.current_health])
	check(not p2.is_proximity_blocking and not p2.is_opponent_proximity,
		"proximity segment: flags should clear after the whiff")

	# Throw (slice 5): st_lp+st_lk at 80px (golden-trace geometry);
	# being-thrown/knockfly/layground must match frame for frame.
	teleport_x(p1, 600.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	var hp_before_throw: float = p2.current_health
	_segment("throw")
	Input.action_press("st_lp")
	Input.action_press("st_lk")
	await await_frames(1)
	Input.action_release("st_lp")
	Input.action_release("st_lk")
	await _settle(720)
	_finish_segment("throw")
	check(p2.current_health < hp_before_throw,
		"throw segment: p2 should have taken throw damage, hp=%s" % p2.current_health)
	check(not p2.is_knockfly and not p2.is_layground and not p2.is_being_thrown,
		"throw segment: p2 should have recovered by segment end")

	# Super (freeze, travel, caster jump, airborne-extended end).
	# Teleport apart first: the throw leaves p2 in super range,
	# and this segment measures the whiff travel, not a hit.
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("super")
	await tap("super")
	await _settle(360)
	_finish_segment("super")

	# A3 audit segments (previously uncovered systems): walk-back,
	# backdash, powerkk whiff, fireball hit, dp whiff, crouch block.
	teleport_x(p1, 640.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("walk_back")
	await hold("move_left", 24)
	await _settle(12)
	_finish_segment("walk_back")

	_segment("backdash")
	await _settle(60)
	await tap("move_left")
	await await_frames(1)
	Input.action_press("move_left")
	await await_frames(60)
	Input.action_release("move_left")
	await _settle(30)
	_finish_segment("backdash")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("powerkk")
	await tap("spmove1")
	await _settle(360)
	_finish_segment("powerkk")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("fireball")
	await tap("spmove2")
	await _settle(360)
	_finish_segment("fireball")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("dp")
	await tap("spmove3")
	await _settle(360)
	_finish_segment("dp")

	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	var hp_before_cblock: float = p2.current_health
	_segment("crouch_block")
	Input.action_press("crouch_p2")
	Input.action_press("move_right_p2")
	await await_frames(10)
	await tap("st_mp")
	await _settle(360)
	Input.action_release("crouch_p2")
	Input.action_release("move_right_p2")
	await _settle(30)
	_finish_segment("crouch_block")
	check(is_equal_approx(p2.current_health, hp_before_cblock),
		"crouch_block segment: p2 hp should not drop, %s -> %s" % [hp_before_cblock, p2.current_health])

	# Driven caps (see header): position/box fields are adapter
	# lag, bounded by magnitude; authoritative fields only at
	# transition edges, bounded by count.
	for name in results:
		check(int(results[name].frames_compared) > 0,
			"%s segment compared no frames" % name)
		check(int(results[name].get("box_pose_mismatches", -1)) == 0,
			"%s box pose mismatches %s first=%s" % [name,
				str(results[name].get("box_pose_mismatches", -1)),
				str(results[name].get("box_pose_first", ""))])
		# C2 box phase caps (see header): active exact, centre
		# divergence bounded by origin adapter lag alone.
		for seat in ["p1", "p2"]:
			var bf: Dictionary = results[name].by_field
			for box_name in ["hitbox", "hurtbox"]:
				check(int(bf.get(seat + "." + box_name + "_active", 0)) == 0,
					"%s %s.%s_active diverged x%d (C2 cap 0)" % [name, seat,
						box_name, int(bf.get(seat + "." + box_name + "_active", 0))])
				check(int(bf.get(seat + "." + box_name + "_x", 0)) <= int(bf.get(seat + ".x", 0)),
					"%s %s.%s_x x%d exceeds x lag x%d (box phase residual)" % [name, seat,
						box_name, int(bf.get(seat + "." + box_name + "_x", 0)),
						int(bf.get(seat + ".x", 0))])
				check(int(bf.get(seat + "." + box_name + "_y", 0)) <= int(bf.get(seat + ".y", 0)),
					"%s %s.%s_y x%d exceeds y lag x%d (box phase residual)" % [name, seat,
						box_name, int(bf.get(seat + "." + box_name + "_y", 0)),
						int(bf.get(seat + ".y", 0))])
		check(float(results[name].max_pos_lag) <= 45.0,
			"%s max_pos_lag %.3f over cap 45" % [
				name, float(results[name].max_pos_lag)])
		for field in results[name].by_field:
			var count: int = int(results[name].by_field[field])
			if field.ends_with(".x") or field.ends_with(".y") \
					or field.contains("box_"):
				continue
			if field.ends_with(".hp") or field.contains("stun_frames"):
				check(count <= 2,
					"%s booking divergence %s x%d over cap 2" % [
						name, field, count])
			else:
				check(count <= 8,
					"%s transition divergence %s x%d over cap 8" % [
						name, field, count])
	return not has_failures()
