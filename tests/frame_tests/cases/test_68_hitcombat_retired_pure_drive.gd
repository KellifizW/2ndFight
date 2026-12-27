extends "res://tests/frame_tests/frame_test_case.gd"
## B1 slice 6: HitCombat melee/fireball resolution retired under
## pure drive. PureSimCore books every hit; the shell feedback
## (hit_detected/block_detected signals -> world combo/advantage,
## sound/VFX/hitstop freeze, live fireball death) replays from
## the pure hit event in LiveShadowCompare._replay_hit_feedback.
##
## Locks: hits still land exactly once with the same damage,
## combo tracking still fires, a blocked hit still books
## blockstun with no damage, the live fireball still dies on
## contact — and the live HitResponseHandler never registers a
## hit (debug_hit_registered_count stays 0), proving the live
## resolution path no longer runs under drive.

func _handler_hits() -> int:
	return p1.hit_response_handler.debug_hit_registered_count

func _settle() -> void:
	await wait_until(
		func() -> bool: return p2.hitstun_frames == 0 \
			and p2.blockstun_frames == 0 and not p1.is_attacking, 900)
	await await_frames(10)

func run() -> bool:
	await await_frames(10)
	teleport_x(p2, 680.0)
	await await_frames(5)
	check(_handler_hits() == 0, "setup: live handler should have no hits")

	# --- Melee hit: pure books, signal replays, live path silent.
	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")
	var saw_combo: bool = false
	var landed: bool = false
	for i in 300:
		await await_frames(1)
		if world.current_combo >= 1:
			saw_combo = true
		if p2.current_health < 100.0:
			landed = true
			break
	check(landed, "st_mp should land under drive, hp=%s" % p2.current_health)
	# Combo signal may land the same frame as the hp drop; give it
	# a few frames before judging.
	for i in 10:
		if world.current_combo >= 1:
			saw_combo = true
			break
		await await_frames(1)
	check(saw_combo, "hit_detected replay should start combo tracking")
	check(world.hit_frame >= 0,
		"advantage tracking should record hit_frame, got %s" % world.hit_frame)
	await _settle()
	check(is_equal_approx(p2.current_health, 94.0),
		"melee hit should deduct exactly once, hp=%s" % p2.current_health)
	check(_handler_hits() == 0,
		"live melee resolution must not run under drive, registered=%s"
		% _handler_hits())

	# --- Blocked hit: blockstun, no damage, combo reset.
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(5)
	Input.action_press("move_right_p2")
	await await_frames(10)
	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")
	var saw_blockstun: bool = await wait_until(
		func() -> bool: return p2.blockstun_frames > 0, 300)
	check(saw_blockstun, "blocked st_mp should book blockstun")
	check(is_equal_approx(p2.current_health, 94.0),
		"blocked hit must not deduct, hp=%s" % p2.current_health)
	check(world.current_combo == 0,
		"block should reset combo, combo=%s" % world.current_combo)
	await _settle()
	Input.action_release("move_right_p2")
	check(_handler_hits() == 0,
		"live blocked resolution must not run under drive, registered=%s"
		% _handler_hits())

	# --- Fireball hit: pure books, live node dies on contact.
	teleport_x(p1, 550.0)
	teleport_x(p2, 950.0)
	await await_frames(5)
	var hp_before: float = p2.current_health
	p1.move_set.start_fireball()
	var fb_landed: bool = await wait_until(
		func() -> bool: return p2.current_health < hp_before, 600)
	check(fb_landed, "fireball should land under drive, hp=%s" % p2.current_health)
	var fb_gone: bool = await wait_until(
		func() -> bool: return p1.active_fireball == null \
			or not is_instance_valid(p1.active_fireball) \
			or not p1.active_fireball.is_active, 120)
	check(fb_gone, "live fireball should die on pure-booked contact")
	await _settle()
	var hp_after: float = p2.current_health
	await await_frames(30)
	check(is_equal_approx(p2.current_health, hp_after),
		"fireball should deduct exactly once, hp=%s then %s"
		% [hp_after, p2.current_health])
	check(_handler_hits() == 0,
		"live fireball resolution must not run under drive, registered=%s"
		% _handler_hits())

	return not has_failures()
