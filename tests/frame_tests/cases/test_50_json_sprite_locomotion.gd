extends "res://tests/frame_tests/frame_test_case.gd"
## JSON sprite drive must follow locomotion clips, not only attack clips.
##
## AnimationTree idle/walk lives on the "Walk" blend node, whose name is
## not a JSON animation key. Dash / Jump_V likewise differ from dash /
## jump_v. If sprite lookup uses the raw tree node, the visible
## AnimatedSprite2D stays on the scene default (Reset / idle frame 0)
## even while the tree playhead advances.

const WALK_ANIMS: Array[String] = ["walkF", "WalkF", "walkB", "walk_bn"]
const JUMP_ANIMS: Array[String] = ["jumpV", "jump_v", "jumpF", "jump_F", "jumpB", "jump_B"]
const DASH_ANIMS: Array[String] = ["dash"]

func run() -> bool:
	await await_frames(10)
	var sprite := p1.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	check(sprite != null, "P1 should have AnimatedSprite2D")
	if sprite == null:
		return not has_failures()

	check(str(sprite.animation) != "Reset",
		"Idle sprite should leave the scene default Reset pose, got '%s'" % sprite.animation)
	var idle_anim: String = str(sprite.animation)
	var idle_frame: int = sprite.frame
	var cycled: bool = await wait_until(
		func(): return str(sprite.animation) != idle_anim or sprite.frame != idle_frame, 40)
	check(cycled,
		"Idle sprite should advance frames, stuck at %s:%d" % [sprite.animation, sprite.frame])

	await hold("move_right", 24)
	check(str(sprite.animation) in WALK_ANIMS,
		"Walk sprite should use a walk clip, got '%s:%d'" % [sprite.animation, sprite.frame])

	await await_frames(8)
	await tap("jump")
	var me = p1
	var reached_air: bool = await wait_until(func(): return not me.is_on_floor(), 120)
	check(reached_air, "P1 should leave the ground after jump")
	if reached_air:
		var jumped: bool = await wait_until(
			func(): return str(sprite.animation) in JUMP_ANIMS, 20)
		check(jumped,
			"Jump sprite should use a jump clip, got '%s:%d'" % [sprite.animation, sprite.frame])

	var landed: bool = await wait_until(func(): return me.is_on_floor(), 360)
	check(landed, "P1 should land after jump")
	await wait_until(func(): return not FighterState.is_landing_active(me), 240)
	await await_frames(8)

	await tap("move_right")
	await await_frames(1)
	Input.action_press("move_right")
	var dashed: bool = await wait_until(func(): return me.is_dashing, 10)
	Input.action_release("move_right")
	check(dashed, "Forward double-tap should start a dash")
	if dashed:
		var dash_pose: bool = await wait_until(
			func(): return str(sprite.animation) in DASH_ANIMS, 12)
		check(dash_pose,
			"Dash sprite should use the dash clip, got '%s:%d'" % [sprite.animation, sprite.frame])

	return not has_failures()
