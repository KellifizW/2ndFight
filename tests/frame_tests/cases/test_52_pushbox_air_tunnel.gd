extends "res://tests/frame_tests/frame_test_case.gd"
## Airborne pushboxes must not tunnel.
##
## PushManager sits earlier in the World tree than the spawned fighters, so
## it used to resolve overlap before this frame's movement. Two jumping
## fighters closing on each other could enter Y-overlap and swap sides in
## one step. The next resolve then treated the new order as correct and
## pushed them further apart on the wrong sides.
##
## Legal jump-overs stay allowed: crossing is only a tunnel when the
## pushboxes also overlap on Y.

func run() -> bool:
	await await_frames(8)
	teleport_x(p1, 700.0)
	teleport_x(p2, 980.0)
	await await_frames(4)

	check(px(p1) < px(p2), "P1 should start left of P2")

	Input.action_press("move_right")
	await await_frames(1)
	Input.action_press("jump")
	await await_frames(2)
	Input.action_release("jump")
	await await_frames(30)
	Input.action_press("move_left_p2")
	await await_frames(1)
	Input.action_press("jump_p2")
	await await_frames(2)
	Input.action_release("jump_p2")

	var tunneled := false
	var tunnel_frame := -1
	var legal_cross := false
	var p1_was_left := px(p1) <= px(p2)
	for i in 160:
		await await_frames(1)
		var p1_is_left := px(p1) <= px(p2)
		if p1_was_left and not p1_is_left:
			if _pushboxes_overlap_y():
				tunneled = true
				tunnel_frame = i
				break
			legal_cross = true
		p1_was_left = p1_is_left

	Input.action_release("move_right")
	Input.action_release("move_left_p2")

	check(not tunneled,
		"Fighters tunneled through overlapping pushboxes at frame %d (p1=%.1f p2=%.1f)" % [
			tunnel_frame, px(p1), px(p2)
		])
	if not legal_cross:
		check(px(p1) < px(p2),
			"P1 should remain left of P2 when the approach never cleared on Y (p1=%.1f p2=%.1f)" % [px(p1), px(p2)])

	# Legal jump-over stays covered by test_27_crossup_facing_after_landing.
	return not has_failures()


func _pushboxes_overlap_y() -> bool:
	var box1: CollisionShape2D = p1.get_node("Pushbox")
	var box2: CollisionShape2D = p2.get_node("Pushbox")
	var c1y: float = float(p1.fixed_position.y) / 1000.0 + box1.position.y
	var c2y: float = float(p2.fixed_position.y) / 1000.0 + box2.position.y
	return abs(c1y - c2y) < (p1.colbox_half_height + p2.colbox_half_height)
