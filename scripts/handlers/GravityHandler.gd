class_name GravityHandler extends RefCounted

## Unified gravity shell. Scene-tree reads (World, MoveSet) happen here;
## MovementSim.apply_gravity does the numeric step.

var movement_node: Object

func _init(movement: Object) -> void:
	movement_node = movement

func handle_gravity(delta: float, move_set) -> void:
	if "is_being_thrown" in movement_node and FighterState.is_being_thrown_active(movement_node):
		return
	var params: Dictionary = _gather_gravity_params(move_set)
	var in_special_jump: bool = _in_special_jump(move_set)
	MovementSim.apply_gravity(
		movement_node,
		delta,
		int(params.floor_y),
		int(params.world_gravity),
		bool(params.has_world),
		int(params.spmove_gravity),
		in_special_jump
	)

## Gravity-only entry (no floor snap), matching the old split.
func apply_gravity_unified(delta: float, move_set: Object = null) -> void:
	var params: Dictionary = _gather_gravity_params(move_set)
	MovementSim.apply_gravity_unified(
		movement_node,
		delta,
		int(params.floor_y),
		int(params.world_gravity),
		bool(params.has_world),
		int(params.spmove_gravity)
	)

func _gather_gravity_params(move_set) -> Dictionary:
	var has_world: bool = movement_node.world != null
	var floor_y: int = movement_node.world.FLOOR_Y if has_world else 200000
	var world_gravity: int = int(movement_node.world.GRAVITY) if has_world else 0
	var spmove_gravity: int = 0
	if move_set and move_set.is_spmove and move_set.current_move_state.active_move and move_set.current_move_state.active_move.gravity > 0:
		spmove_gravity = int(move_set.current_move_state.active_move.gravity)
	return {
		"has_world": has_world,
		"floor_y": floor_y,
		"world_gravity": world_gravity,
		"spmove_gravity": spmove_gravity,
	}

func _in_special_jump(move_set) -> bool:
	if move_set and move_set.is_spmove and move_set.current_move_state.active_move:
		var active = move_set.current_move_state.active_move
		var is_caster_air = false
		if active.has_method("is_caster_airborne_move"):
			is_caster_air = active.is_caster_airborne_move()
		else:
			is_caster_air = ("caster_jump_enabled" in active and active.caster_jump_enabled) or ("jump_speed" in active and active.jump_speed != 0.0)
		if is_caster_air and FighterState.is_jumping_active(movement_node):
			var floor_y: int = movement_node.world.FLOOR_Y if movement_node.world else 200000
			if not FighterState.is_knockfly_active(movement_node) and movement_node.jump_delay_timer <= 0 and MovementSim.is_on_floor(movement_node, floor_y) and not movement_node.just_jumped:
				Debug.log("[GRAVITY_SKIP] %s 在%s期間跳過速度清零 | velocity.y=%d" % [movement_node.name, active.name, movement_node.fixed_velocity.y])
			return true
	return false
