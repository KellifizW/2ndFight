extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat C1: pure snapshot anim_name/anim_clip/anim_frame
## shadow-compared against the live AnimationTree node + combat
## clock across idle/walk/jump/crouch/attack/hit/block/fireball/
## super/throw. Display is still tree-driven (C2 flips it);
## this case locks the measured agreement so C2 starts from a
## known-bounded phase difference, not a guess.

var shadow: Node = null
var totals: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var a: Dictionary = shadow.anim_shadow_summary()
	totals[name] = a
	var rate: float = 100.0 * float(a.name_match) / maxf(1.0, float(a.frames))
	print("  ANIM %-12s frames=%d name_match=%d (%.1f%%) clip_match=%d max_nonloop_diff=%d hist=%s pairs=%s" % [
		name, a.frames, a.name_match, rate, a.clip_match,
		a.frame_max_diff_nonloop, str(a.frame_diff_hist), str(a.mismatch_pairs)])


func run() -> bool:
	await await_frames(10)
	shadow = world.enable_shadow_compare()
	check(shadow != null, "shadow compare should enable")

	_segment("idle_walk")
	await await_frames(60)
	await hold("move_right", 48)
	await hold("move_left", 48)
	await await_frames(30)
	_finish_segment("idle_walk")

	_segment("jump")
	await tap("jump")
	await await_frames(240)
	_finish_segment("jump")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("crouch_attack")
	Input.action_press("crouch")
	await await_frames(40)
	await tap("st_lp")
	await await_frames(80)
	Input.action_release("crouch")
	await await_frames(40)
	await tap("st_hp")
	await await_frames(120)
	_finish_segment("crouch_attack")

	_segment("air_attack")
	await tap("jump")
	await await_frames(20)
	await tap("st_mp")
	await await_frames(240)
	_finish_segment("air_attack")

	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	_segment("hit")
	await tap("st_mp")
	await await_frames(360)
	_finish_segment("hit")
	check(p2.current_health < 100.0, "hit segment should connect")

	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	_segment("block")
	Input.action_press("move_right_p2")
	await await_frames(10)
	await tap("st_mp")
	await await_frames(360)
	Input.action_release("move_right_p2")
	await await_frames(30)
	_finish_segment("block")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("fireball")
	await tap("spmove2")
	await await_frames(360)
	_finish_segment("fireball")

	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	_segment("super")
	await tap("super")
	await await_frames(420)
	_finish_segment("super")

	teleport_x(p1, 600.0)
	teleport_x(p2, 680.0)
	await await_frames(4)
	_segment("throw")
	Input.action_press("st_lp")
	Input.action_press("st_lk")
	await await_frames(1)
	Input.action_release("st_lp")
	Input.action_release("st_lk")
	await await_frames(720)
	_finish_segment("throw")

	# Caps locked from the C1 measurement (see PR body): name
	# agreement is near-total; residual pairs are transition
	# phase (tree travel lands a physics frame after the pure
	# state flips) plus the cr_down crouch-entry transition.
	for name in totals:
		var a: Dictionary = totals[name]
		check(int(a.frames) > 0, "%s compared no anim frames" % name)
		var rate: float = float(a.name_match) / maxf(1.0, float(a.frames))
		check(rate >= 0.95,
			"%s anim name agreement %.3f below cap 0.95 pairs=%s" % [
				name, rate, str(a.mismatch_pairs)])
		check(int(a.frame_max_diff_nonloop) <= 12,
			"%s anim frame max diff %d over cap 12 hist=%s" % [
				name, int(a.frame_max_diff_nonloop), str(a.frame_diff_hist)])
	return not has_failures()
