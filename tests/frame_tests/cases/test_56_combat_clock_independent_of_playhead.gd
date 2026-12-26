extends "res://tests/frame_tests/frame_test_case.gd"
## Slice 5: combat timing must keep moving when the AnimationTree playhead
## is frozen. If boxes, hit windows, or attack length still read the
## playhead, st_mp stays on startup frame 0 and never hits.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(5)

	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")

	var started: bool = await wait_until(
		func(): return p1.is_attacking and p1.attack_type == "st_mp" \
			and str(p1.animation_state.get_current_node()) == "st_mp", 12)
	check(started, "st_mp should start before the playhead is frozen")
	if not started:
		return not has_failures()

	var frozen_pos: float = float(p1.animation_state.get_current_play_position())
	var frozen_box_frame: int = int(p1.json_box_logic_frame)
	p1.animation_tree.process_mode = Node.PROCESS_MODE_DISABLED
	p2.animation_tree.process_mode = Node.PROCESS_MODE_DISABLED

	var box_advanced: bool = false
	var hitbox_opened: bool = false
	var took_damage: bool = false
	for i in 40:
		await await_frames(1)
		p1.drive_json_boxes_from_animation_state()
		if int(p1.json_box_logic_frame) > frozen_box_frame:
			box_advanced = true
		var hit_shape: CollisionShape2D = p1.get_node("Hitbox/HitShape") as CollisionShape2D
		if hit_shape != null and not hit_shape.disabled:
			hitbox_opened = true
		if p2.healthbar and p2.healthbar.current_health < 100.0:
			took_damage = true
			break

	var live_pos: float = float(p1.animation_state.get_current_play_position())
	check(abs(live_pos - frozen_pos) < 0.0001,
		"AnimationTree playhead should stay frozen, started %.4f now %.4f" % [frozen_pos, live_pos])
	check(box_advanced,
		"JSON box logic frame should advance while the playhead is frozen (started %d now %d)" % [
			frozen_box_frame, int(p1.json_box_logic_frame)])
	check(hitbox_opened, "st_mp hitbox should open from the JSON clock while the playhead is frozen")
	check(took_damage, "st_mp should still hit from the JSON clock while the playhead is frozen")
	if p2.healthbar:
		check(p2.healthbar.current_health < 100.0,
			"P2 HP should drop after the frozen-playhead st_mp, got %s" % p2.healthbar.current_health)

	p1.animation_tree.process_mode = Node.PROCESS_MODE_INHERIT
	p2.animation_tree.process_mode = Node.PROCESS_MODE_INHERIT
	return not has_failures()
