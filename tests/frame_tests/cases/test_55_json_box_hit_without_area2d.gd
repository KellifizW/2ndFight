extends "res://tests/frame_tests/frame_test_case.gd"
## Slice 4: melee hits must land from JSON box overlap even when Area2D
## monitoring is off. Before combat stopped using Hitbox.area_entered,
## disabling monitoring made this same st_mp whiff.

func run() -> bool:
	await await_frames(10)
	teleport_x(p2, 680.0)
	await await_frames(5)

	_disable_area_monitoring(p1)
	_disable_area_monitoring(p2)
	check(p1.get_node("Hitbox").monitoring == false, "P1 Hitbox monitoring should be off")
	check(p2.get_node("Hurtbox").monitoring == false, "P2 Hurtbox monitoring should be off")

	var hit_box: Dictionary = HitSim.make_world_box(
		Vector2(550.0, 550.0), 1.0, Vector2(75.0, -70.0), Vector2(145.0, 40.0), true)
	var hurt_box: Dictionary = HitSim.make_world_box(
		Vector2(680.0, 550.0), -1.0, Vector2.ZERO, Vector2(120.0, 290.0), true)
	check(HitSim.overlaps(hit_box, hurt_box), "JSON st_mp hitbox should overlap DEN hurtbox at 130px")

	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")

	var took_damage: bool = false
	for i in 300:
		await await_frames(1)
		if p2.healthbar and p2.healthbar.current_health < 100.0:
			took_damage = true
			break

	check(took_damage, "P2 should take st_mp damage from JSON boxes with Area2D monitoring off")
	if p2.healthbar:
		check(abs(p2.healthbar.current_health - 94.0) < 0.001,
			"P2 HP should be 94.0 after st_mp, got %s" % p2.healthbar.current_health)
	return not has_failures()


func _disable_area_monitoring(fighter: Node) -> void:
	for path in ["Hitbox", "Hurtbox", "Proximitybox", "ThrowBox"]:
		var area: Area2D = fighter.get_node_or_null(path) as Area2D
		if area == null:
			continue
		area.monitoring = false
		area.monitorable = false
