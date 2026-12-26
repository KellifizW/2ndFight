extends "res://tests/frame_tests/frame_test_case.gd"
## Slice 6: HP must live on the fighter, not only on the healthbar node.
## If take_hit still writes healthbar.current_health as the only store,
## detaching the healthbar makes st_mp damage disappear.

func run() -> bool:
	await await_frames(10)
	teleport_x(p2, 680.0)
	await await_frames(5)

	check("current_health" in p2, "P2 fighter should own current_health")
	check(abs(float(p2.current_health) - 100.0) < 0.001,
		"P2 fighter HP should start at 100, got %s" % p2.current_health)
	check(world.get("round_sim") != null, "world should own RoundSim")
	if world.get("round_sim") != null:
		check(int(world.round_sim.remaining_seconds) == 99,
			"round timer should stay in wall-clock seconds starting at 99, got %s" % world.round_sim.remaining_seconds)

	# Lie on the display node, then detach it. Combat HP must still drop.
	if p2.healthbar:
		p2.healthbar.current_health = 50.0
	p2.healthbar = null

	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")

	var took_damage: bool = false
	for i in 300:
		await await_frames(1)
		if "current_health" in p2 and float(p2.current_health) < 100.0:
			took_damage = true
			break

	check(took_damage, "P2 fighter HP should drop after st_mp even with the healthbar detached")
	if "current_health" in p2:
		check(abs(float(p2.current_health) - 94.0) < 0.001,
			"P2 fighter HP should be 94.0 after st_mp, got %s" % p2.current_health)
	return not has_failures()
