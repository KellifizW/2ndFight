extends "res://tests/frame_tests/frame_test_case.gd"
## Regression (Wan, 2026-12-27): advantage display was wrong,
## especially heavy attacks. Two causes, both display-only:
## 1. Clock mix: B1 slice 4 replay recorded attack_start_frame
##    on the Engine clock, while world hit_frame is a
##    FrameCounter frame. FrameCounter pauses through hitstop
##    (~19 physics frames per hit) and resets per round, so the
##    displayed advantage drifted ~9-10 logic frames more
##    negative after every hit (st_hp showed -3F, true +7F).
## 2. Formula vs multi-window moves: st_hk lands a second hit
##    in its second active window, extending hitstun past the
##    first hit's formula (displayed -9F, measured +2F).
## Fix: attack_start_frame back on the FrameCounter clock, and
## hit advantage now polls actual recovery frames like block
## advantage already did. This test measures recovery directly
## (attacker is_attacking end vs defender stun end) and asserts
## the label equals the measured value for light/heavy hit/block.
##
## Geometry: p1 x=550, p2 x=680 (as test_05). Scenarios are
## spaced 70+ frames so re-pressing back cannot read as a
## double-tap backdash (which cannot block).

func _scenario(action: String, block: bool, expected_logic: int) -> void:
	await await_frames(70)
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(10)
	if block:
		Input.action_press("move_right_p2")
		await await_frames(10)
	var start_engine: int = Engine.get_physics_frames()
	Input.action_press(action)
	await await_frames(1)
	Input.action_release(action)
	var atk_recover: int = -1
	var def_recover: int = -1
	var saw_attack: bool = false
	var saw_stun: bool = false
	for i in 600:
		await await_frames(1)
		var now: int = Engine.get_physics_frames()
		if p1.is_attacking:
			saw_attack = true
		elif saw_attack and atk_recover == -1:
			atk_recover = now
		var stun: int = p2.blockstun_frames if block else p2.hitstun_frames
		if stun > 0:
			saw_stun = true
		elif saw_stun and def_recover == -1:
			def_recover = now
		if atk_recover != -1 and def_recover != -1:
			break
	await await_frames(5)
	if block:
		Input.action_release("move_right_p2")
	check(saw_attack and saw_stun,
		"%s block=%s should attack and stun (atk=%s stun=%s)" % [
			action, block, saw_attack, saw_stun])
	var measured_logic: int = (def_recover - atk_recover) / 2
	check(measured_logic == expected_logic,
		"%s block=%s measured advantage should be %+dF, got %+dF (atk=+%d def=+%d)" % [
			action, block, expected_logic, measured_logic,
			atk_recover - start_engine, def_recover - start_engine])
	var expected_label: String = "P1 Adv: %+dF" % expected_logic \
		if expected_logic != 0 else "P1 Adv: 0F"
	check(world.p1_advantage_label.text.begins_with(expected_label),
		"%s block=%s label should start '%s', got '%s'" % [
			action, block, expected_label, world.p1_advantage_label.text])
	await await_frames(20)

func run() -> bool:
	await await_frames(10)
	await _scenario("st_hp", true, 0)
	await _scenario("st_lp", true, 3)
	await _scenario("st_hp", false, 7)
	await _scenario("st_lp", false, 5)
	await _scenario("st_hk", false, 2)
	await _scenario("st_hk", true, 4)
	return not has_failures()
