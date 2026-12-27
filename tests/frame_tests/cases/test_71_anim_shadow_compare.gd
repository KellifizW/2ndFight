extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat C2: live display pose must follow the pure
## snapshot anim_name/anim_clip/anim_frame exactly across
## idle/walk/jump/crouch/attack/hit/block/fireball/super/throw,
## with the AnimationTree inactive. C1 measured the tree lag
## this replaced (98.8-100% name agreement, single-frame
## transition residuals, jump non-loop frame diff up to 11).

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

	check(not p1.has_node("AnimationTree") and not p2.has_node("AnimationTree")
		and not p1.has_node("AnimationPlayer") and not p2.has_node("AnimationPlayer"),
		"C2: AnimationTree must stay inactive")
	# Exact caps: pose is applied from the snapshot before
	# compare, so any mismatch is a display-drive bug.
	for name in totals:
		var a: Dictionary = totals[name]
		check(int(a.frames) > 0, "%s compared no anim frames" % name)
		check(int(a.name_match) == int(a.frames),
			"%s anim name match %d/%d pairs=%s" % [
				name, int(a.name_match), int(a.frames), str(a.mismatch_pairs)])
		check(int(a.clip_match) == int(a.frames),
			"%s anim clip match %d/%d" % [
				name, int(a.clip_match), int(a.frames)])
		check(int(a.frame_max_diff) == 0,
			"%s anim frame max diff %d hist=%s" % [
				name, int(a.frame_max_diff), str(a.frame_diff_hist)])
		check(int(a.get("box_pose_mismatches", -1)) == 0,
			"%s box pose mismatches %s first=%s" % [name,
				str(a.get("box_pose_mismatches", -1)),
				str(a.get("box_pose_first", ""))])
	return not has_failures()
