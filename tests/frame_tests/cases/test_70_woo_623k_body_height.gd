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
	var spmove_end_logic := -1
	for physics_i in 130:
		await await_frames(1)
		var logic := physics_i / 2
		if spmove_end_logic < 0 and physics_i > 4 and not p1.move_set.is_spmove:
			spmove_end_logic = logic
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
	# Landing/kneel display segment (logic 25-41, remapped into 42f total): displayed feet must
	# be near ground. Body height minus body_offset compensation and
	# sprite offset lift must stay small.
	for logic in [29, 31, 33, 35, 39, 41]:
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
	# Wan 2026-12-27: total 42 logic frames @60FPS (movement/active
	# phase 22f + 20f recovery). Actual end may vary a frame by start
	# alignment; must not end at old ~33f landing truncation.
	print("SPMOVE_END logic=%d" % spmove_end_logic)
	check(spmove_end_logic >= 40 and spmove_end_logic <= 44,
		"623K total duration should end ~42 logic frames, ended %d" % spmove_end_logic)
	return not has_failures()
