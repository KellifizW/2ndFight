extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat A2: pure drive is ON by default. A freshly spawned
## world (no test enabling anything) must already be pure-driven:
## shadow compare exists, drive_live is true, write-back is
## happening every frame, and live state equals the pure
## snapshot after a walk. The only way this case sees drive off
## is the documented escape hatch PURE_DRIVE=0, which must then
## leave the old live shell in charge (no write-back); running
## the suite with PURE_DRIVE=0 exercises that branch.

func run() -> bool:
	await await_frames(10)
	var drive_env: String = OS.get_environment("PURE_DRIVE")
	if drive_env == "0":
		# Escape hatch: no drive, and no write-back corrections.
		var shadow: Node = world.get("shadow_compare")
		check(shadow == null or not shadow.drive_live,
			"PURE_DRIVE=0 must disable pure drive")
		if shadow != null:
			check(shadow.frames_written_back == 0,
				"PURE_DRIVE=0 must not write back")
		return not has_failures()

	# Default (or PURE_DRIVE=1): drive already on, untouched by
	# this case.
	check(world.enable_pure_drive,
		"enable_pure_drive export should default true")
	var shadow: Node = world.get("shadow_compare")
	if not check(shadow != null,
			"default world should have shadow compare (drive implies it)"):
		return false
	check(shadow.drive_live,
		"default world should be pure-driven without opt-in")
	check(shadow.frames_written_back > 0,
		"write-back should already be running by default")

	# Driven walk: live ends exactly on the pure snapshot.
	var start_x: int = p1.fixed_position.x
	await hold("move_right", 24)
	await await_frames(12)
	check(p1.fixed_position.x > start_x, "driven walk should move p1")
	check(p1.fixed_position == shadow.sim.fighters[0].snap.fixed_position,
		"live position should equal pure snapshot under default drive")
	check(is_equal_approx(p1.current_health,
		shadow.sim.fighters[0].snap.current_health),
		"live health should equal pure snapshot under default drive")
	return not has_failures()
