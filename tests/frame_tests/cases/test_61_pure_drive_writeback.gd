extends "res://tests/frame_tests/frame_test_case.gd"
## Live-shell switch step 3, slice 1: pure-drive write-back seam.
## PureSimCore steps alongside live play, divergences are measured
## before correction (same allowances as test_60), then the pure
## snapshot's position/velocity/facing/health is written back onto
## the live players so pure is authoritative for those fields and
## drift cannot accumulate. A deliberate live-position perturbation
## must be recorded as a divergence and then corrected by write-back.
##
## Slice 4: write-back also covers combat timers/flags, proven by
## driven hit/block segments. Slice 5: being-thrown/knockfly/
## layground join write-back, proven by the driven throw segment.
## Slice 6 (A1): proximity flags join write-back, proven by the
## driven proximity-whiff segment. B1 slice 3: live movement
## handler chain retired under drive; movement timers/flags join
## write-back, compare-time position/state lag is capped adapter
## lag (see allowance block below). B1 slice 4: live attack
## orchestration retired under drive; attack fields + MoveSet
## mirror asserted pure-authoritative in _finish_segment.
## Slice 3: write-back also covers the modelled FighterState.resolve
## flags + attack_type (compared every frame, so any flag
## divergence fails the segment allowances below), and a deliberate
## live flag perturbation must likewise be recorded and corrected.

var shadow: Node = null
var results: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var s: Dictionary = shadow.summary()
	results[name] = s
	print("  DRIVE %-12s frames=%d divergences=%d max_pos_lag=%.3f by_field=%s" % [
		name, s.frames_compared, s.divergence_count, s.max_pos_lag,
		str(s.by_field)])
	if s.first_by_segment.has(name):
		print("    first: %s" % str(s.first_by_segment[name]))
	# After write-back, live position/health equal the pure snapshot.
	for i in 2:
		var live: Node = p1 if i == 0 else p2
		var snap: PureFighterSnapshot = shadow.sim.fighters[i].snap
		check(live.fixed_position == snap.fixed_position,
			"%s seat %d live position != pure after write-back" % [name, i])
		check(is_equal_approx(live.current_health, snap.current_health),
			"%s seat %d live health != pure after write-back" % [name, i])
		# Slice 3: state flags + attack_type are pure-authoritative.
		for field in LiveShadowCompare.STATE_FLAG_FIELDS:
			check(bool(live.get(field)) == bool(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		for field in LiveShadowCompare.COMBAT_FLAG_FIELDS:
			check(bool(live.get(field)) == bool(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		for field in LiveShadowCompare.COMBAT_INT_FIELDS:
			check(int(live.get(field)) == int(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		check(str(live.get("attack_type")) == snap.attack_type,
			"%s seat %d live attack_type != pure after write-back" % [name, i])
		# B1 slice 3: movement-chain timers/flags pure-authoritative.
		for field in LiveShadowCompare.MOVEMENT_INT_FIELDS:
			check(int(live.get(field)) == int(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		for field in LiveShadowCompare.MOVEMENT_FLOAT_FIELDS:
			check(is_equal_approx(float(live.get(field)),
				float(snap.get(field))),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		for field in LiveShadowCompare.MOVEMENT_BOOL_FIELDS:
			check(bool(live.get(field)) == bool(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		# B1 slice 4: attack-orchestration fields pure-authoritative,
		# live MoveSet mirror tracks pure special state.
		for field in LiveShadowCompare.ATTACK_INT_FIELDS:
			check(int(live.get(field)) == int(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		for field in LiveShadowCompare.ATTACK_BOOL_FIELDS:
			check(bool(live.get(field)) == bool(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		check(live.move_set.is_spmove == snap.move_set.is_spmove,
			"%s seat %d live move_set.is_spmove != pure" % [name, i])
		check(live.move_set.get_active_move_name()
			== shadow.sim.fighters[i].spmove_name,
			"%s seat %d live active move != pure spmove" % [name, i])


func run() -> bool:
	await await_frames(10)
	shadow = world.enable_pure_drive_mode()
	check(shadow != null and shadow.drive_live,
		"pure drive mode should enable write-back")

	_segment("walk")
	await hold("move_right", 24)
	await await_frames(12)
	_finish_segment("walk")

	_segment("jump")
	await tap("jump")
	await await_frames(180)
	_finish_segment("jump")

	# Teleport, then resync in the same frame: awaiting frames
	# first would let write-back restore the pre-teleport pure
	# position and the segment would start from the wrong place.
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	_segment("st_lp")
	await await_frames(4)
	await tap("st_lp")
	await await_frames(90)
	_finish_segment("st_lp")

	_segment("dash")
	await tap("move_right")
	await await_frames(1)
	Input.action_press("move_right")
	await await_frames(60)
	Input.action_release("move_right")
	await await_frames(30)
	_finish_segment("dash")

	# Crouch + crouching attack (cr_lp), driven.
	_segment("crouch")
	Input.action_press("crouch")
	await await_frames(30)
	await tap("st_lp")
	await await_frames(60)
	Input.action_release("crouch")
	await await_frames(30)
	_finish_segment("crouch")

	# Air attack (jump_mp), driven.
	_segment("air_attack")
	await tap("jump")
	await await_frames(20)
	await tap("st_mp")
	await await_frames(180)
	_finish_segment("air_attack")

	# Hit, driven (slice 4): st_mp connects; pure authoritative
	# for hitstun/knockback/hp. Teleport+resync same frame, as
	# with st_lp above.
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	_segment("hit")
	await await_frames(4)
	await tap("st_mp")
	await await_frames(360)
	_finish_segment("hit")
	check(is_equal_approx(p2.current_health, 94.0),
		"driven hit: p2 hp should be exactly 94 (single st_mp), hp=%s" % p2.current_health)

	# Block, driven (slice 4): p2 holds back, st_mp blocked.
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	_segment("block")
	await await_frames(4)
	var hp_before_block: float = p2.current_health
	Input.action_press("move_right_p2")
	await await_frames(10)
	await tap("st_mp")
	await await_frames(360)
	Input.action_release("move_right_p2")
	await await_frames(30)
	_finish_segment("block")
	check(is_equal_approx(p2.current_health, hp_before_block),
		"driven block: p2 hp should not drop, %s -> %s" % [hp_before_block, p2.current_health])

	# Proximity whiff, driven (A1): st_mk proximity reaches
	# 200px, hitbox 175px, no forward movement; p2 holding
	# back enters proximity block without a hit, pure
	# authoritative for both flags.
	teleport_x(p1, 425.0)
	teleport_x(p2, 680.0)
	_segment("proximity")
	await await_frames(4)
	var hp_before_prox: float = p2.current_health
	# Idle past the 0.3s double-tap dash window so holding
	# back cannot be read as a backdash on either side.
	await await_frames(60)
	Input.action_press("move_right_p2")
	await await_frames(2)
	await tap("st_mk")
	var saw_proximity_block: bool = false
	for i in 90:
		await await_frames(1)
		if p2.is_proximity_blocking:
			saw_proximity_block = true
	Input.action_release("move_right_p2")
	await await_frames(30)
	_finish_segment("proximity")
	check(saw_proximity_block,
		"driven proximity: p2 never entered proximity block")
	check(is_equal_approx(p2.current_health, hp_before_prox),
		"driven proximity: st_mk should whiff, hp %s -> %s" % [hp_before_prox, p2.current_health])
	check(not p2.is_proximity_blocking and not p2.is_opponent_proximity,
		"driven proximity: flags should clear after the whiff")

	# Throw, driven (slice 5): st_lp+st_lk at 80px; pure
	# authoritative for being-thrown/knockfly/layground.
	# Teleport+resync same frame, as with hit above.
	teleport_x(p1, 600.0)
	teleport_x(p2, 680.0)
	_segment("throw")
	await await_frames(4)
	var hp_before_throw: float = p2.current_health
	Input.action_press("st_lp")
	Input.action_press("st_lk")
	await await_frames(1)
	Input.action_release("st_lp")
	Input.action_release("st_lk")
	await await_frames(720)
	_finish_segment("throw")
	check(p2.current_health < hp_before_throw,
		"driven throw: p2 should have taken throw damage, hp=%s" % p2.current_health)
	check(not p2.is_knockfly and not p2.is_layground and not p2.is_being_thrown,
		"driven throw: p2 should have recovered by segment end")

	# Super (freeze, travel, caster jump), driven. Earlier local
	# runs showed a p1.x travel divergence (live 612.101 vs pure
	# 610.819) in the shadow-only segment; under write-back any
	# such drift is measured before correction and cannot
	# accumulate, and state/position/hp must still match.
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	_segment("super")
	await await_frames(4)
	await tap("super")
	await await_frames(360)
	_finish_segment("super")

	# Powerkk + dp driven (A3 generic specials): under drive
	# these used to fight write-back every frame because pure
	# did not model them; now only box phase may diverge.
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("powerkk")
	await tap("spmove1")
	await await_frames(360)
	_finish_segment("powerkk")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("dp")
	await tap("spmove3")
	await await_frames(360)
	_finish_segment("dp")

	# Round reset under drive: reset_players teleports live
	# fighters and must resync the pure sim, or write-back would
	# undo the reset on the next frame.
	_segment("reset")
	await hold("move_right", 24)
	# Isolate the reset itself from the walk-in transition.
	shadow.clear_divergences()
	world.reset_players()
	await await_frames(30)
	_finish_segment("reset")
	check(px(p1) == 550.0 and px(p2) == 1050.0,
		"reset positions not held under drive: p1=%s p2=%s" % [px(p1), px(p2)])

	check(shadow.frames_written_back > 0, "write-back never ran")
	# B1 slice 4: live attack orchestration is likewise retired,
	# so attack start/end edges (is_attacking/attack_type/air
	# flags, 2 frames each) and attack-movement velocity-curve
	# x lag (magnitude capped, count uncapped like gravity)
	# join the expected adapter lag below.
	# B1 slice 3: the live movement handler chain is retired under
	# drive, so at compare time live holds last frame's pure state
	# integrated with last frame's velocity. Compare-time x/y/box
	# divergence on velocity-change frames (gravity, dash decay,
	# knockback decay) and one transition frame per state/flag
	# edge are therefore expected adapter lag, not drift: the
	# rendered/end-of-frame state is write-back exact (asserted in
	# _finish_segment for position/hp/flags/movement timers), and
	# test_60 shadow mode still proves pure == old shell strictly.
	# Lock the lag magnitude (measured max 39.9px, jump velocity
	# step) and transition counts so real drift fails loudly.
	var lag_fields: Array = ["p1.x", "p1.y", "p2.x", "p2.y",
		"p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
		"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active",
		"p2.hitbox_x", "p2.hitbox_y", "p2.hitbox_active",
		"p2.hurtbox_x", "p2.hurtbox_y", "p2.hurtbox_active"]
	var transition_caps: Dictionary = {"p1.state": 6, "p2.state": 12,
		"p1.is_jumping": 2, "p2.is_jumping": 2,
		"p1.is_dashing": 2, "p1.is_backdashing": 2,
		"p2.is_dashing": 2, "p2.is_backdashing": 2,
		"p1.is_attacking": 4, "p2.is_attacking": 4,
		"p1.is_air_attacking": 2, "p1.has_air_attacked": 2,
		"p1.attack_type": 6, "p2.attack_type": 6,
		"p2.is_being_thrown": 6, "p2.is_knockfly": 4,
		"p2.is_layground": 4}
	for name in results:
		check(float(results[name].max_pos_lag) <= 45.0,
			"driven %s max_pos_lag %.3f over cap 45" % [
				name, float(results[name].max_pos_lag)])
		for field in results[name].by_field:
			if field in lag_fields:
				continue
			if field in transition_caps:
				check(int(results[name].by_field[field])
					<= int(transition_caps[field]),
					"driven %s transition divergence %s x%d over cap %d" % [
						name, field, int(results[name].by_field[field]),
						int(transition_caps[field])])
			elif name in ["hit", "block", "proximity", "throw"]:
				# Combat booking phase caps stay strict: hp/stun/
				# proximity are pure-booked one frame before the
				# live Area2D path (A3), stance edges lag one
				# frame each way (B1 slice 2).
				var phase_caps: Dictionary = {"p2.hp": 2,
					"p2.hitstun_frames": 1, "p2.blockstun_frames": 1,
					"p2.is_holding_back": 2, "p2.is_crouch_blocking": 2,
					"p2.is_opponent_proximity": 4,
					"p2.is_proximity_blocking": 4}
				check(field in phase_caps
					and int(results[name].by_field[field])
						<= int(phase_caps[field]),
					"driven %s unexpected/over-cap divergence %s x%d" % [
						name, field, int(results[name].by_field[field])])
			else:
				check(false,
					"driven %s unexpected divergence field %s" % [name, field])

	# Perturbation: shove live p1 50px; the next comparison must
	# record the drift, and write-back must restore pure position.
	_segment("perturb")
	await await_frames(10)
	var before: int = shadow.divergence_count
	p1.fixed_position.x += 50000
	await await_frames(3)
	check(shadow.divergence_count > before,
		"perturbation was not recorded as a divergence")
	check(p1.fixed_position == shadow.sim.fighters[0].snap.fixed_position,
		"write-back did not correct perturbed live position")

	# Flag perturbation (slice 3): flip a live state flag pure does
	# not have; the next comparison must record it, and write-back
	# must restore the pure flag. has_air_attacked is only cleared
	# live on landing/reset, so grounded idle will not mask it.
	_segment("perturb_flag")
	await await_frames(10)
	before = shadow.divergence_count
	p1.has_air_attacked = true
	await await_frames(3)
	check(shadow.divergence_count > before,
		"flag perturbation was not recorded as a divergence")
	check(p1.has_air_attacked == shadow.sim.fighters[0].snap.has_air_attacked,
		"write-back did not correct perturbed live flag")
	return not has_failures()
