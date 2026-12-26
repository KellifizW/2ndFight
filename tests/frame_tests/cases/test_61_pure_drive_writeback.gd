extends "res://tests/frame_tests/frame_test_case.gd"
## Live-shell switch step 3, slice 1: pure-drive write-back seam.
## PureSimCore steps alongside live play, divergences are measured
## before correction (same allowances as test_60), then the pure
## snapshot's position/velocity/facing/health is written back onto
## the live players so pure is authoritative for those fields and
## drift cannot accumulate. A deliberate live-position perturbation
## must be recorded as a divergence and then corrected by write-back.

var shadow: Node = null
var results: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var s: Dictionary = shadow.summary()
	results[name] = s
	print("  DRIVE %-12s frames=%d divergences=%d by_field=%s" % [
		name, s.frames_compared, s.divergence_count, str(s.by_field)])
	# After write-back, live position/health equal the pure snapshot.
	for i in 2:
		var live: Node = p1 if i == 0 else p2
		var snap: PureFighterSnapshot = shadow.sim.fighters[i].snap
		check(live.fixed_position == snap.fixed_position,
			"%s seat %d live position != pure after write-back" % [name, i])
		check(is_equal_approx(live.current_health, snap.current_health),
			"%s seat %d live health != pure after write-back" % [name, i])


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

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("st_lp")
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

	# No super segment yet: test_60's super segment still shows a
	# p1.x travel divergence locally (live 612.101 vs pure 610.819),
	# so driving super waits for that step-2 remainder to close.
	check(shadow.frames_written_back > 0, "write-back never ran")
	for name in ["walk", "jump", "dash"]:
		check(int(results[name].divergence_count) == 0,
			"driven system %s diverged: %s" % [name, str(results[name].by_field)])
	for name in ["st_lp"]:
		for field in results[name].by_field:
			check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
				"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active"],
				"%s unexpected divergence field %s" % [name, field])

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
	return not has_failures()
