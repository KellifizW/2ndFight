extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat B2: pure drive is the ONLY path. The escape hatch
## (PURE_DRIVE=0 / enable_pure_drive export / PURE_SHADOW) was
## retired with the old live shell, so a freshly spawned world
## must already be pure-driven with no opt-in and no way to
## turn drive off: shadow compare exists, drive_live is true,
## write-back is happening every frame, and live state equals
## the pure snapshot after a walk.

func run() -> bool:
	await await_frames(10)
	check(not ("enable_pure_drive" in world),
		"enable_pure_drive export should be retired (drive is unconditional)")
	check(not ("enable_pure_shadow" in world),
		"enable_pure_shadow export should be retired (compare-only is gone)")
	check(not world.has_method("disable_pure_drive_mode"),
		"disable_pure_drive_mode should be retired")
	var shadow: Node = world.get("shadow_compare")
	if not check(shadow != null,
			"world should have shadow compare (drive implies it)"):
		return false
	check(shadow.drive_live,
		"world should be pure-driven without opt-in")
	check(world.pure_drive_active(),
		"pure_drive_active() should report the only path")
	check(shadow.frames_written_back > 0,
		"write-back should already be running")

	# Driven walk: live ends exactly on the pure snapshot.
	var start_x: int = p1.fixed_position.x
	await hold("move_right", 24)
	await await_frames(12)
	check(p1.fixed_position.x > start_x, "driven walk should move p1")
	check(p1.fixed_position == shadow.sim.fighters[0].snap.fixed_position,
		"live position should equal pure snapshot under drive")
	check(is_equal_approx(p1.current_health,
		shadow.sim.fighters[0].snap.current_health),
		"live health should equal pure snapshot under drive")
	return not has_failures()
