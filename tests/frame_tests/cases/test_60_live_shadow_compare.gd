extends "res://tests/frame_tests/frame_test_case.gd"
## Live-shell switch step 1: PureSimCore shadow-steps alongside the
## live game and divergences are measured per system. Known systems
## (walk/jump/dash) must stay at zero divergence; ground/crouch
## normals, air attacks and super may only diverge on box
## centre/active timing (live boxes are idle-driven, so those counts
## vary run to run). Super modelling (step 2) includes its opening
## freeze profile, so state/position/hp must match frame for frame.

var shadow: Node = null
var results: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var s: Dictionary = shadow.summary()
	results[name] = s
	print("  SHADOW %-12s frames=%d divergences=%d by_field=%s" % [
		name, s.frames_compared, s.divergence_count, str(s.by_field)])
	if s.first_by_segment.has(name):
		print("    first: %s" % str(s.first_by_segment[name]))


func _settle(frames: int = 90) -> void:
	await await_frames(frames)


func run() -> bool:
	await await_frames(10)
	shadow = world.enable_shadow_compare()
	check(shadow != null, "shadow compare should enable")
	# A2: drive is on by default; this case measures raw shadow
	# divergence without write-back correction, so turn drive
	# off (compare-only) before the segments. Driven behaviour
	# is test_61; the default itself is test_63.
	world.disable_pure_drive_mode()
	check(not shadow.drive_live, "test_60 must run compare-only")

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

	for name in ["walk", "jump", "dash"]:
		check(int(results[name].divergence_count) == 0,
			"known system %s diverged: %s" % [name, str(results[name].by_field)])
	# st_lp: state/position/hp must match; only hitbox centre/active
	# timing may diverge (live box driver vs pure clock offset).
	for field in results.st_lp.by_field:
		check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active"],
			"st_lp unexpected divergence field %s" % field)
	# crouch (cr_lp modelled): same, plus hurtbox centre lag on the
	# crouch/idle transitions. State/position/hp must match.
	for field in results.crouch.by_field:
		check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
			"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active"],
			"crouch unexpected divergence field %s" % field)
	# air_attack (jump_mp modelled): state/position/hp must match;
	# only box centre/active timing may diverge, as with st_lp.
	for field in results.air_attack.by_field:
		check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
			"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active"],
			"air_attack unexpected divergence field %s" % field)
	# super (modelled incl. freeze): state/position/hp must match;
	# only box centre/active timing may diverge, as with st_lp.
	check(int(results.super.frames_compared) > 0,
		"super segment compared no frames")
	for field in results.super.by_field:
		check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
			"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active"],
			"super unexpected divergence field %s" % field)
	# hit/block (combat modelled, slice 4): position and combat
	# timers/flags must match, modulo bounded phase lag: live
	# applies a hit via Area2D one frame after pure resolves it
	# (state/hp/stun-timer, 1 frame each); proximity flags may
	# differ at compare time for a frame at attack edges (live
	# publishes from idle, pure at end of step; consumption
	# timing matches, see LiveShadowCompare header). Box timing
	# may diverge as in the other attack segments.
	# throw (slice 5): being-thrown/knockfly/layground, state,
	# position and hp must match; only box centre timing may
	# diverge, as in the other attack segments.
	check(int(results.throw.frames_compared) > 0,
		"throw segment compared no frames")
	for field in results.throw.by_field:
		check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
			"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active",
			"p2.hitbox_x", "p2.hitbox_y", "p2.hitbox_active",
			"p2.hurtbox_x", "p2.hurtbox_y", "p2.hurtbox_active"],
			"throw unexpected divergence field %s" % field)
	var phase_caps: Dictionary = {"p2.state": 1, "p2.hp": 1,
		"p2.hitstun_frames": 1, "p2.blockstun_frames": 1,
		"p2.is_opponent_proximity": 4, "p2.is_proximity_blocking": 4}
	for name in ["hit", "block", "proximity"]:
		check(int(results[name].frames_compared) > 0,
			"%s segment compared no frames" % name)
		for field in results[name].by_field:
			if field in phase_caps:
				check(int(results[name].by_field[field]) <= int(phase_caps[field]),
					"%s phase divergence %s x%d over cap %d" % [name, field,
						int(results[name].by_field[field]), int(phase_caps[field])])
			else:
				check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
					"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active",
					"p2.hitbox_x", "p2.hitbox_y", "p2.hitbox_active",
					"p2.hurtbox_x", "p2.hurtbox_y", "p2.hurtbox_active"],
					"%s unexpected divergence field %s" % [name, field])
	return not has_failures()
