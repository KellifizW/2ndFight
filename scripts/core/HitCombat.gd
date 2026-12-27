class_name HitCombat extends Node
## Scene-tree shell for JSON-box combat overlap.
##
## Runs after fighters and fireballs have moved, matching the old Area2D
## flush. Character boxes come from CharacterJsonData. Fireball boxes come
## from the projectile CollisionShape2D sizes. Overlap itself is HitSim.

var world: Node = null
## Last physics-flush throw overlaps, keyed by attacker instance id.
var throw_targets: Dictionary = {}


func _ready() -> void:
	world = get_parent()
	process_priority = 100
	add_to_group("hit_combat")


func _process(_delta: float) -> void:
	# Run after AnimationTree idle + JsonBoxDriver. Area2D then flushed on
	# the following physics frame, which is what the golden recorder samples.
	call_deferred("_resolve_combat_frame")


func _resolve_combat_frame() -> void:
	if world == null:
		world = get_parent()
	if world == null:
		return
	var p1: Node = world.get("player_a")
	var p2: Node = world.get("player_b")
	if p1 == null or p2 == null:
		return
	if p1.has_method("drive_json_boxes_from_animation_state"):
		p1.drive_json_boxes_from_animation_state()
	if p2.has_method("drive_json_boxes_from_animation_state"):
		p2.drive_json_boxes_from_animation_state()
	# Melee/fireball/proximity resolution is pure-core only
	# (B1 slices 1+6 retired the live writes; B2 deleted them).
	# Shell side effects replay from pure hit events in
	# LiveShadowCompare. Throw overlap caching stays: it is a
	# read-only query for the throw path, not a state write.
	_cache_throws(p1, p2)


func cached_throw_target(attacker: Node) -> Node:
	return live_throw_target(attacker)


func live_throw_target(attacker: Node) -> Node:
	if attacker == null or world == null:
		return null
	var defender: Node = world.get("player_b") if attacker == world.get("player_a") else world.get("player_a")
	if defender == null:
		return null
	if _throw_boxes_overlap(attacker, defender):
		return defender
	return null


func fighter_hurt_boxes(fighter: Node) -> Array:
	var boxes: Array = []
	var hurt: Dictionary = fighter_world_box(fighter, "hurtbox")
	if HitSim.is_hittable(hurt):
		boxes.append(hurt)
	var attack_hurt: Dictionary = fighter_world_box(fighter, "attack_hurtbox")
	if HitSim.is_hittable(attack_hurt):
		boxes.append(attack_hurt)
	return boxes


func fighter_world_box(fighter: Node, box_name: String) -> Dictionary:
	if fighter == null:
		return {}
	var json_data: CharacterJsonData = null
	if fighter.has_method("get_character_json"):
		json_data = fighter.get_character_json()
	if json_data == null:
		return {}
	var anim_name: String = str(fighter.get("json_box_anim")) if "json_box_anim" in fighter else ""
	var logic_frame: int = int(fighter.get("json_box_logic_frame")) if "json_box_logic_frame" in fighter else 0
	if anim_name == "" and fighter.has_method("drive_json_boxes_from_animation_state"):
		fighter.drive_json_boxes_from_animation_state()
		anim_name = str(fighter.get("json_box_anim")) if "json_box_anim" in fighter else ""
		logic_frame = int(fighter.get("json_box_logic_frame")) if "json_box_logic_frame" in fighter else 0
	if anim_name == "":
		return {}
	var raw: Dictionary = json_data.get_box_at_frame(anim_name, box_name, logic_frame)
	var origin: Vector2 = fighter.global_position
	var facing: float = float(fighter.scale.x)
	return HitSim.make_world_box(
		origin,
		facing,
		raw.get("position", Vector2.ZERO),
		raw.get("size", Vector2.ZERO),
		bool(raw.get("active", false))
	)


func shape_world_box(shape: CollisionShape2D) -> Dictionary:
	if shape == null or shape.disabled or shape.shape == null:
		return {"active": false, "center": Vector2.ZERO, "size": Vector2.ZERO}
	var rect: RectangleShape2D = shape.shape as RectangleShape2D
	if rect == null:
		return {"active": false, "center": Vector2.ZERO, "size": Vector2.ZERO}
	var scale: Vector2 = shape.global_scale.abs()
	return {
		"active": true,
		"center": shape.global_position,
		"size": Vector2(rect.size.x * scale.x, rect.size.y * scale.y),
	}


func _cache_throws(p1: Node, p2: Node) -> void:
	throw_targets.clear()
	_cache_throw_pair(p1, p2)
	_cache_throw_pair(p2, p1)


func _cache_throw_pair(attacker: Node, defender: Node) -> void:
	if attacker == null or defender == null:
		return
	if _throw_boxes_overlap(attacker, defender):
		throw_targets[attacker.get_instance_id()] = defender.get_instance_id()


func _throw_boxes_overlap(attacker: Node, defender: Node) -> bool:
	if attacker == null or defender == null:
		return false
	if not attacker.has_node("ThrowBox"):
		return false
	var hit_box: Dictionary = fighter_world_box(attacker, "throw_hit")
	if not HitSim.is_hittable(hit_box):
		return false
	var attacker_shapes: Array = [
		hit_box,
		fighter_world_box(attacker, "throw_hurt"),
	]
	var defender_shapes: Array = [
		fighter_world_box(defender, "throw_hit"),
		fighter_world_box(defender, "throw_hurt"),
	]
	return HitSim.any_overlap(attacker_shapes, defender_shapes)


