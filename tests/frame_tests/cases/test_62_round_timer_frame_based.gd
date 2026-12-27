extends "res://tests/frame_tests/frame_test_case.gd"
## Live-shell switch step 5: round countdown is frame-based.
## RoundSim advances one physics frame per tick_frame() at
## 120 frames per displayed second, preserving the old wall-clock
## display semantics: 99 shows for the first second, counts down
## once per second to 0, and finishes after one extra second at 0.
## The live CountdownTimer node must drive it from physics frames,
## with no wall-clock Timer node left in the scene.

func run() -> bool:
	# Unit: exact frame boundaries on a fresh RoundSim.
	var sim: RoundSim = RoundSim.new()
	check(sim.remaining_seconds == 99,
		"countdown should start displaying 99, got %s" % sim.remaining_seconds)
	check(sim.total_frames() == 100 * RoundSim.FRAMES_PER_SECOND,
		"total frames should be 100 seconds of frames, got %s" % sim.total_frames())
	for i in RoundSim.FRAMES_PER_SECOND - 1:
		check(not sim.tick_frame(), "finished early at frame %d" % (i + 1))
	check(sim.remaining_seconds == 99,
		"99 should show for the whole first second, got %s" % sim.remaining_seconds)
	sim.tick_frame()
	check(sim.remaining_seconds == 98,
		"should display 98 after exactly one second of frames, got %s" % sim.remaining_seconds)
	# Run to the frame where 0 first displays (99 seconds elapsed).
	while sim.elapsed_frames < 99 * RoundSim.FRAMES_PER_SECOND:
		check(not sim.tick_frame(), "finished before 0 displayed")
	check(sim.remaining_seconds == 0 and not sim.timer_finished,
		"0 should display for a full second before finishing")
	for i in RoundSim.FRAMES_PER_SECOND - 1:
		check(not sim.tick_frame(), "finished during the 0 second")
	check(sim.tick_frame(), "should finish after one extra second at 0")
	check(sim.timer_finished and sim.remaining_seconds == 0,
		"finished state should hold 0")
	check(not sim.tick_frame(), "finish should report exactly once")
	check(sim.remaining_frames() == 0, "no frames should remain after finish")
	sim.reset()
	check(sim.elapsed_frames == 0 and sim.remaining_seconds == 99
		and not sim.timer_finished, "reset should restore the countdown")

	# Live: world RoundSim advances with physics frames, driven by
	# the CountdownTimer display node; no Timer node remains.
	await await_frames(10)
	var countdown: Node = world.get_node_or_null("UI/CountdownTimer")
	check(countdown != null, "CountdownTimer display node should exist")
	if countdown != null:
		check(countdown.get_node_or_null("CountdownTimer") == null,
			"wall-clock Timer node should be gone from countdown scene")
	var before: int = world.round_sim.elapsed_frames
	check(before > 0, "live countdown should already be ticking, elapsed=%s" % before)
	await await_frames(30)
	var advanced: int = world.round_sim.elapsed_frames - before
	check(advanced >= 29 and advanced <= 31,
		"countdown should advance one frame per physics frame, advanced %s in 30" % advanced)
	check(world.round_sim.remaining_seconds == 99,
		"live countdown should still display 99 in the first second, got %s"
		% world.round_sim.remaining_seconds)
	return not has_failures()
