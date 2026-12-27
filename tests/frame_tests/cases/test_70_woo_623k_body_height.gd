extends "res://tests/frame_tests/frame_test_case.gd"
## WOO 623K body/sprite height sync: landing/kneel display frames must
## not float above the ground (Wan 2026-12-27: animation already doing
## landing pose while whole character still airborne).

func case_characters() -> Array:
	return ["res://characters/WOO.character.tres", "res://characters/DEN.character.tres"]

func run() -> bool:
	await await_frames(10)
	check(p1.character_id == "WOO", "P1 should be WOO")
	teleport_x(p1, 400.0)
	teleport_x(p2, 1100.0)
	await await_frames(2)
	var floor_y := float(p1.fixed_position.y) / 1000.0
	var sprite: Node = p1.get_node_or_null("AnimatedSprite2D")
	check(sprite != null, "AnimatedSprite2D exists")
	p1.move_set.start_623K()
	var samples := {}
	for physics_i in 130:
		await await_frames(1)
		var logic := physics_i / 2
		if physics_i % 2 == 0 and logic <= 56:
			var body_y := float(p1.fixed_position.y) / 1000.0
			samples[logic] = {
				"body_y": body_y,
				"height": floor_y - body_y,
				"offset_y": float(sprite.offset.y),
				"pos_y": float(sprite.position.y),
				"frame": int(sprite.frame),
				"anim": str(sprite.animation),
			}
			print("SAMPLE logic=%d body_y=%.1f height=%.1f offset_y=%.1f pos_y=%.1f frame=%d anim=%s" % [
				logic, body_y, floor_y - body_y, sprite.offset.y, sprite.position.y, sprite.frame, sprite.animation])
	# Landing/kneel display segment (logic 29-38): displayed feet must
	# be near ground. Body height minus body_offset compensation and
	# sprite offset lift must stay small.
	for logic in [32, 35, 38, 41, 47, 53]:
		if samples.has(logic):
			var s: Dictionary = samples[logic]
			var lift: float = float(s["height"]) - float(s["pos_y"]) \
				- maxf(0.0, -10.0 - float(s["offset_y"])) * 0.5
			print("LANDING logic=%d lift=%.1f" % [logic, lift])
			check(lift <= 30.0,
				"623K logic %d landing lift %.1fpx should be <=30 (height=%.1f pos_y=%.1f offset_y=%.1f)" % [
					logic, lift, s["height"], s["pos_y"], s["offset_y"]])
	# Kneel display frames (sprite >=12) must not float: body height
	# compensated by body_offset, no extra sprite offset lift.
	for logic in samples:
		var s: Dictionary = samples[logic]
		if str(s["anim"]) == "623K" and int(s["frame"]) >= 12:
			var lift2: float = float(s["height"]) - float(s["pos_y"]) \
				- maxf(0.0, -10.0 - float(s["offset_y"])) * 0.5
			check(lift2 <= 30.0 and float(s["offset_y"]) >= -10.0,
				"623K kneel logic %d lift %.1f offset_y %.1f" % [logic, lift2, s["offset_y"]])
	return not has_failures()
