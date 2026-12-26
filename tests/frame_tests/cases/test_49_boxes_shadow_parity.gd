extends "res://tests/frame_tests/frame_test_case.gd"
## Issue #78: JSON boxes shadow must match live .tscn tracks per frame.
## Shadow only records; .tscn tracks still drive collision.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 400.0)
	teleport_x(p2, 1000.0)
	await await_frames(5)
	p1.box_shadow_mismatches.clear()
	p1.box_shadow_checks = 0

	await tap("st_lp")
	await wait_until(func(): return p1.is_attacking, 60)
	await wait_until(func(): return not p1.is_attacking, 180)
	await await_frames(10)

	check(p1.box_shadow_checks > 100,
		"box shadow should run many checks, got %d" % p1.box_shadow_checks)
	check(p1.box_shadow_mismatches.is_empty(),
		"JSON boxes diverged from live tracks: %s" % str(p1.box_shadow_mismatches.slice(0, 5)))
	return not has_failures()
