extends "res://tests/frame_tests/frame_test_case.gd"
## Slice 5 / C2: combat timing must keep moving with the
## AnimationTree inactive. Boxes, hit windows and attack length
## follow the pure snapshot pose; if anything still read the
## tree playhead, st_mp would stay on startup frame 0.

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
			and p1.display_anim_name == "st_mp", 12)
	check(started, "st_mp should start with the tree inactive")
	if not started:
		return not has_failures()

	check(not p1.has_node("AnimationTree") and not p2.has_node("AnimationTree")
		and not p1.has_node("AnimationPlayer") and not p2.has_node("AnimationPlayer"),
		"C2: AnimationTree must stay inactive")
	var frozen_box_frame: int = int(p1.json_box_logic_frame)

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

	check(box_advanced,
		"JSON box logic frame should advance with the tree inactive (started %d now %d)" % [
			frozen_box_frame, int(p1.json_box_logic_frame)])
	check(hitbox_opened, "st_mp hitbox should open from the snapshot pose")
	check(took_damage, "st_mp should still hit from the snapshot pose")
	if p2.healthbar:
		check(p2.healthbar.current_health < 100.0,
			"P2 HP should drop after the tree-inactive st_mp, got %s" % p2.healthbar.current_health)

	return not has_failures()
