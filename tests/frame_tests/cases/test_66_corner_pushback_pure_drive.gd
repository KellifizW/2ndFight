extends "res://tests/frame_tests/frame_test_case.gd"
## B1 slice 5: PushManager live writes retired under pure drive.
## Corner pushback was the one push behaviour pure did not model
## (live HitResponseHandler booked it, PushManager applied the
## velocity); gating PushManager without modelling it would have
## left the attacker unpushed in the corner. PureSimCore now
## books it in _apply_hit and applies it in _push_velocity_pass.
##
## Geometry: p2 pinned at the right corner (arena 1600 - half
## width 45 = 1555), p1 in st_mp range. After the hit lands and
## stun ends, p1 must have been pushed back (left) materially,
## and p2 must stay in the corner.

func run() -> bool:
	await await_frames(10)
	teleport_x(p2, 1555.0)
	teleport_x(p1, 1450.0)
	await await_frames(5)
	var p1_x_before: float = px(p1)
	check(px(p2) > 1540.0, "setup p2 should be cornered, x=%s" % px(p2))

	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")
	var landed: bool = await wait_until(
		func() -> bool: return p2.current_health < 100.0, 300)
	check(landed, "st_mp should land in corner, hp=%s" % p2.current_health)
	var saw_corner_push: bool = await wait_until(
		func() -> bool: return p1.corner_push_frames > 0, 120)
	check(saw_corner_push,
		"corner push should book on attacker, frames=%s" % p1.corner_push_frames)

	await wait_until(
		func() -> bool: return p2.hitstun_frames == 0 \
			and p1.corner_push_frames == 0 and not p1.is_attacking, 900)
	await await_frames(10)
	check(px(p1) < p1_x_before - 10.0,
		"attacker should be pushed back from corner, before=%s after=%s" % [
			p1_x_before, px(p1)])
	check(px(p2) > 1500.0,
		"defender should stay near corner, x=%s" % px(p2))

	return not has_failures()
