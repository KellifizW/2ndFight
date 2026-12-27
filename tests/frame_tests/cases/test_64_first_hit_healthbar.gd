extends "res://tests/frame_tests/frame_test_case.gd"
## Regression (Wan, 2026-12-27): first normal attack did not
## deduct enemy HP on screen. Internal HP dropped correctly
## (pure books the hit, write-back sets current_health) but the
## healthbar never synced: under pure drive the live hit path
## may skip apply_health_damage (defender already in hitstun
## from write-back), so its sync_healthbar_display never ran.
## Write-back now syncs the healthbar every frame.
##
## Geometry as test_05: DAV st_mp, p2 at x=680, damage 6.0.
## First hit: hp and healthbar both 94. Second hit: both 88
## (no double-apply, no swallowed hit).

func _st_mp_and_wait(expected_hp: float) -> void:
	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")
	var landed: bool = await wait_until(
		func() -> bool: return p2.current_health <= expected_hp, 300)
	check(landed, "st_mp should land, hp=%s expected<=%s" % [
		p2.current_health, expected_hp])
	# Let hitstop/hitstun finish so the next attack is clean.
	await wait_until(
		func() -> bool: return p2.hitstun_frames == 0 \
			and not p1.is_attacking, 600)
	await await_frames(10)

func run() -> bool:
	await await_frames(10)
	teleport_x(p2, 680.0)
	await await_frames(5)
	check(is_equal_approx(p2.current_health, 100.0),
		"setup hp should be 100, hp=%s" % p2.current_health)

	await _st_mp_and_wait(94.0)
	check(is_equal_approx(p2.current_health, 94.0),
		"first hit hp should be exactly 94, hp=%s" % p2.current_health)
	check(p2.healthbar != null \
			and is_equal_approx(p2.healthbar.current_health, 94.0),
		"first hit healthbar should be exactly 94, bar=%s" % (
			p2.healthbar.current_health if p2.healthbar else -1))

	await _st_mp_and_wait(88.0)
	check(is_equal_approx(p2.current_health, 88.0),
		"second hit hp should be exactly 88, hp=%s" % p2.current_health)
	check(p2.healthbar != null \
			and is_equal_approx(p2.healthbar.current_health, 88.0),
		"second hit healthbar should be exactly 88, bar=%s" % (
			p2.healthbar.current_health if p2.healthbar else -1))

	return not has_failures()
