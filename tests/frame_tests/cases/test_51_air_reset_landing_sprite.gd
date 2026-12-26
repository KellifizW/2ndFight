extends "res://tests/frame_tests/frame_test_case.gd"
## After an air reset, landing must show the landing clip and then return
## to an unflipped idle. air_reset writes rotation / flip_h; landing turns
## AnimationTree off, so sprite drive has to follow AnimationPlayer and
## clear those leftover pose properties.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 560.0)
	teleport_x(p2, 690.0)
	await await_frames(5)

	Input.action_press("jump_p2")
	await await_frames(4)
	Input.action_release("jump_p2")
	var airborne: bool = await wait_until(func(): return not p2.is_on_floor(), 90)
	check(airborne, "P2 should jump before the air hit")
	if not airborne:
		return not has_failures()

	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")

	var reset_seen: bool = await wait_until(
		func(): return FighterState.is_air_reset_active(p2), 240)
	check(reset_seen, "Airborne light/medium hit should start air reset")
	if not reset_seen:
		return not has_failures()

	var sprite := p2.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	check(sprite != null, "P2 should have AnimatedSprite2D")
	if sprite == null:
		return not has_failures()

	var landed: bool = await wait_until(func(): return p2.is_on_floor(), 360)
	check(landed, "P2 should land after air reset")
	if not landed:
		return not has_failures()

	var saw_landing_sprite: bool = false
	var me = p2
	for i in 40:
		await await_frames(1)
		if str(sprite.animation) in ["landing", "jumpV", "jump_v"]:
			saw_landing_sprite = true
			break
		if not FighterState.is_landing_active(me) and me.is_on_floor() \
				and me.animation_tree != null and me.animation_tree.active \
				and i > 8:
			break
	check(saw_landing_sprite,
		"Landing after air reset should show the landing sprite, got '%s:%d'"
		% [sprite.animation, sprite.frame])

	var recovered: bool = await wait_until(
		func(): return me.is_on_floor() and not FighterState.is_landing_active(me) \
			and not FighterState.is_air_reset_active(me), 240)
	check(recovered, "P2 should finish landing and recover")
	await await_frames(4)

	check(not sprite.flip_h,
		"After air-reset landing, sprite flip_h should be clear, got %s" % sprite.flip_h)
	check(abs(sprite.rotation) < 0.01,
		"After air-reset landing, sprite rotation should be 0, got %s" % sprite.rotation)
	check(str(sprite.animation) != "air_reset",
		"After landing, sprite should leave air_reset, got '%s'" % sprite.animation)
	check(sprite.scale.x > 0.0 and sprite.scale.y > 0.0,
		"Sprite scale should stay upright, got %s" % sprite.scale)

	return not has_failures()
