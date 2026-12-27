extends "res://tests/frame_tests/frame_test_case.gd"
## Fireball vs fireball: opposing projectiles must cancel each
## other out (both go inactive, impact animation, no HP loss)
## instead of passing through and hitting the other fighter.
##
## Geometry: p1 (DAV) at 500, p2 (DEN) at 1100, both throw a
## fireball at the same time. They meet near the middle, well
## away from either fighter.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 500.0)
	teleport_x(p2, 1100.0)
	await await_frames(5)

	p1.move_set.start_fireball()
	p2.move_set.start_fireball()

	var both_spawned: bool = await wait_until(
		func() -> bool:
			return p1.active_fireball != null and is_instance_valid(p1.active_fireball) \
				and p2.active_fireball != null and is_instance_valid(p2.active_fireball),
		180)
	check(both_spawned, "both fireballs should spawn")
	if not both_spawned:
		return false
	var fb1 = p1.active_fireball
	var fb2 = p2.active_fireball
	print("[test_67] spawned fb1 x=%.1f dir=%s fb2 x=%.1f dir=%s" % [
		fb1.global_position.x, fb1.direction, fb2.global_position.x, fb2.direction])

	# Watch until both go inactive, someone takes damage, or the
	# fireballs have clearly passed each other.
	var clashed: bool = false
	for i in 600:
		await await_frames(1)
		if not is_instance_valid(fb1) or not is_instance_valid(fb2):
			clashed = true
			break
		if not fb1.is_active and not fb2.is_active:
			clashed = true
			break
		if p1.current_health < 100.0 or p2.current_health < 100.0:
			break
		if fb1.global_position.x > fb2.global_position.x + 40.0:
			break
	var fb1_state: String = "freed" if not is_instance_valid(fb1) else \
		"active=%s x=%.1f anim=%s" % [fb1.is_active, fb1.global_position.x,
			fb1.animation_player.current_animation]
	var fb2_state: String = "freed" if not is_instance_valid(fb2) else \
		"active=%s x=%.1f anim=%s" % [fb2.is_active, fb2.global_position.x,
			fb2.animation_player.current_animation]
	print("[test_67] fb1 %s | fb2 %s | hp %.0f/%.0f" % [
		fb1_state, fb2_state, p1.current_health, p2.current_health])

	check(clashed, "opposing fireballs should clash and both go inactive (%s | %s)" % [
		fb1_state, fb2_state])
	check(p1.current_health == 100.0 and p2.current_health == 100.0,
		"clash should not damage either fighter, hp %.0f/%.0f" % [
			p1.current_health, p2.current_health])
	if is_instance_valid(fb1):
		check(fb1.animation_player.current_animation == "fireball/ball_impact",
			"fb1 should play impact animation, got %s" % fb1.animation_player.current_animation)
	if is_instance_valid(fb2):
		check(fb2.animation_player.current_animation == "fireball/ball_impact",
			"fb2 should play impact animation, got %s" % fb2.animation_player.current_animation)

	# No delayed pure hit from behind the clash point.
	await await_frames(120)
	check(p1.current_health == 100.0 and p2.current_health == 100.0,
		"hp should stay 100 after clash settles, hp %.0f/%.0f" % [
			p1.current_health, p2.current_health])

	# A lone fireball still hits normally afterwards.
	await wait_until(
		func() -> bool:
			return not p1.move_set.is_spmove and p1.active_fireball == null, 300)
	p1.move_set.start_fireball()
	var landed: bool = await wait_until(
		func() -> bool: return p2.current_health < 100.0, 600)
	check(landed, "lone fireball should still hit p2, hp=%.0f" % p2.current_health)

	return not has_failures()
