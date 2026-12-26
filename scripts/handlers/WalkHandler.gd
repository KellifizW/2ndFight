class_name WalkHandler extends RefCounted

# Handles walking movement logic
var movement_node: Object
var debug_walk_blocked: bool = false  # 調試開關

func _init(movement: Object) -> void:
	movement_node = movement

func handle_walk(input_dir: int, scale_factor: float, is_special_moving: bool) -> void:
	# AttackMovementHandler is a child node; the shell looks it up so
	# MovementSim.apply_walk stays free of the scene tree.
	var attack_movement_handler = movement_node.get_node_or_null("AttackMovementHandler") if movement_node.has_method("get_node_or_null") else null
	var has_attack_movement = attack_movement_handler and attack_movement_handler.is_active()

	var can_walk: bool = FighterState.can_walk(movement_node, is_special_moving)
	if not can_walk and input_dir != 0:
		var reasons = []
		if not movement_node.is_on_floor(): reasons.append("not_on_floor")
		if FighterState.is_attacking_active(movement_node): reasons.append("is_attacking")
		if FighterState.is_dashing_active(movement_node): reasons.append("is_dashing")
		if FighterState.is_backdashing_active(movement_node): reasons.append("is_backdashing")
		if is_special_moving: reasons.append("is_special_moving")
		if FighterState.is_hit_active(movement_node): reasons.append("is_hit")
		if FighterState.is_knockfly_active(movement_node): reasons.append("is_knockfly")
		if FighterState.is_blocking_active(movement_node): reasons.append("is_blocking")
		if FighterState.is_layground_active(movement_node): reasons.append("is_layground")
		if FighterState.is_crouching_active(movement_node): reasons.append("is_crouching")
		if "has_air_attacked" in movement_node and FighterState.has_air_attacked_now(movement_node): reasons.append("has_air_attacked")
		if "is_air_attacking" in movement_node and FighterState.is_air_attacking_active(movement_node): reasons.append("is_air_attacking")
		if FighterState.is_landing_active(movement_node): reasons.append("is_landing")
		if debug_walk_blocked:
			Debug.log("[WALK BLOCKED] Seat: ", movement_node.seat if "seat" in movement_node else "?", " | Reasons: ", reasons)

	MovementSim.apply_walk(movement_node, input_dir, scale_factor, is_special_moving, has_attack_movement)
