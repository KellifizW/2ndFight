class_name AISnapshotCapture extends RefCounted
## Scene-tree adapter. Reads live fighters once per AI tick and returns
## a pure snapshot. Decision code must not call this; only the AI shell.


static func capture(self_fighter: Node, opponent: Node, world: Node) -> AIMatchSnapshot:
	var match_snap := AIMatchSnapshot.new()
	var arena_left: float = 0.0
	var arena_right: float = 1600.0
	if world != null:
		if "arena_left" in world:
			arena_left = float(world.arena_left)
		if "arena_right" in world:
			arena_right = float(world.arena_right)
	match_snap.arena_left = arena_left
	match_snap.arena_right = arena_right
	match_snap.self_fighter = capture_fighter(self_fighter, arena_left, arena_right)
	match_snap.opponent = capture_fighter(opponent, arena_left, arena_right)
	match_snap.projectiles = capture_projectiles(world)
	return match_snap


static func capture_fighter(fighter: Node, arena_left: float, arena_right: float) -> AIFighterSnapshot:
	var snap := AIFighterSnapshot.new()
	snap.arena_left = arena_left
	snap.arena_right = arena_right
	if fighter == null:
		return snap

	snap.name = str(fighter.name)
	if "seat" in fighter:
		snap.seat = str(fighter.seat)
	if "character_id" in fighter:
		snap.character_id = str(fighter.character_id)
	snap.global_position = fighter.global_position
	if "facing_direction" in fighter:
		snap.facing_direction = float(fighter.facing_direction)
	if "current_health" in fighter:
		snap.current_health = float(fighter.current_health)
	if fighter.has_method("is_health_depleted"):
		snap.health_depleted = bool(fighter.is_health_depleted())
	else:
		snap.health_depleted = RoundSim.is_defeated(snap.current_health)
	if "attack_type" in fighter:
		snap.attack_type = str(fighter.attack_type)
	if "attack_start_frame" in fighter:
		snap.attack_start_frame = int(fighter.attack_start_frame)
	if "blockstun_frames" in fighter:
		snap.blockstun_frames = int(fighter.blockstun_frames)
	if "hitstun_frames" in fighter:
		snap.hitstun_frames = int(fighter.hitstun_frames)

	if fighter.has_method("sync_combat_clock"):
		fighter.sync_combat_clock(false)
	if "combat_clock" in fighter and fighter.combat_clock != null:
		var clock: CombatClock = fighter.combat_clock
		snap.clip = str(clock.clip)
		snap.logic_frame = float(clock.logic_frame)
		snap.length_logic_frames = float(clock.length_logic_frames)

	snap.is_attacking = FighterState.is_attacking_active(fighter)
	snap.is_blocking = FighterState.is_blocking_active(fighter)
	snap.is_hit = FighterState.is_hit_active(fighter)
	snap.is_knockfly = FighterState.is_knockfly_active(fighter)
	snap.is_dashing = FighterState.is_dashing_active(fighter)
	snap.is_backdashing = FighterState.is_backdashing_active(fighter)
	snap.is_air_attacking = FighterState.is_air_attacking_active(fighter)
	snap.can_dash = FighterState.can_dash(fighter, false)
	snap.can_start_ground_attack = FighterState.can_start_ground_attack(fighter)
	snap.can_jump = FighterState.can_jump(fighter, false, false)
	snap.can_start_air_attack = FighterState.can_start_air_attack(fighter)
	if fighter.has_method("is_on_floor"):
		snap.on_floor = bool(fighter.is_on_floor())

	var move_set: Node = null
	if "move_set" in fighter:
		move_set = fighter.move_set
	if move_set == null:
		move_set = fighter.get_node_or_null("MoveSet")
	snap.has_move_set = move_set != null
	snap.is_spmove = move_set != null and bool(move_set.get("is_spmove"))
	return snap


static func capture_projectiles(world: Node) -> Array:
	var projectiles: Array = []
	if world == null:
		return projectiles
	_collect_projectiles(world, projectiles)
	return projectiles


static func _collect_projectiles(node: Node, projectiles: Array) -> void:
	if node == null:
		return
	if _is_projectile(node):
		projectiles.append(_projectile_dict(node))
	for child in node.get_children():
		_collect_projectiles(child, projectiles)


static func _is_projectile(node: Node) -> bool:
	return "owner_character_id" in node and "is_active" in node and "speed" in node and "direction" in node


static func _projectile_dict(node: Node) -> Dictionary:
	var velocity := Vector2(300, 0)
	if "velocity" in node:
		velocity = node.velocity
	return {
		"owner_character_id": str(node.get("owner_character_id")),
		"is_active": bool(node.get("is_active")),
		"global_position": node.global_position,
		"velocity": velocity,
		"speed": float(node.get("speed")),
		"direction": node.get("direction"),
	}
