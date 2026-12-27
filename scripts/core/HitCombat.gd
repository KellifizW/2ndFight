class_name HitCombat extends Node
## Scene-tree shell for JSON-box combat overlap.
##
## Runs after fighters and fireballs have moved, matching the old Area2D
## flush. Character boxes come from CharacterJsonData. Fireball boxes come
## from the projectile CollisionShape2D sizes. Overlap itself is HitSim.

var world: Node = null
## Last physics-flush throw overlaps, keyed by attacker instance id.
var throw_targets: Dictionary = {}
## Previous-frame melee overlap, keyed by attacker instance id.
## Area2D area_entered was edge-triggered; a held overlap after cancel
## must not apply a second hit.
var melee_was_overlapping: Dictionary = {}
var melee_hit_applied: Dictionary = {}
var proximity_was_overlapping: Dictionary = {}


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
	# AI-compat B1 slice 1: live proximity resolution is retired
	# under pure drive. PureSimCore._resolve_proximity models the
	# same overlap (melee proximitybox + fireball proximity, A1
	# falling-edge timing) and both flags are write-back
	# authoritative, so the live write only fought write-back
	# within the frame. It still runs with PURE_DRIVE=0, keeping
	# the escape hatch a complete old shell; deleting the code
	# outright waits until the hatch itself is retired (stage B
	# end).
	# B1 slice 6 retires melee/fireball resolution the same way:
	# PureSimCore._resolve_melee/_resolve_fireballs book every
	# hit (hp/stun/knockback/corner/hitstop) and write-back is
	# authoritative, so the live take_hit only re-booked the
	# same hit a frame later. The shell side effects that hung
	# off it (hit/block sound, VFX, hitstop freeze, hurt grunt,
	# input-buffer clear, hit_detected/block_detected signals,
	# live fireball death) replay from the pure hit event in
	# LiveShadowCompare._replay_hit_feedback. Opposing fireballs
	# cancel in pure (PR #118 fireball_clash event); both live
	# nodes replay their impact death in _replay_fireball_clash.
	# Known visual delta, already authoritative-pure before this
	# slice: a blocked fireball now explodes at hitbox contact
	# instead of proximity-box contact. Throw overlap caching
	# stays: it is a read-only query for the throw path, not a
	# state write.
	if not _pure_drive_active():
		_resolve_proximity(p1, p2)
		_resolve_melee(p1, p2)
		_resolve_melee(p2, p1)
		_resolve_fireballs(p1, p2)
	_cache_throws(p1, p2)


func _pure_drive_active() -> bool:
	return world != null and world.has_method("pure_drive_active") \
		and world.pure_drive_active()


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


func _resolve_proximity(p1: Node, p2: Node) -> void:
	_set_proximity(p1, p2)
	_set_proximity(p2, p1)


func _set_proximity(fighter: Node, opponent: Node) -> void:
	var overlapping: bool = HitSim.any_overlap(
		fighter_hurt_boxes(fighter),
		[fighter_world_box(opponent, "proximitybox")]
	)
	if not overlapping:
		for fireball in _active_fireballs():
			if fireball.get("fireball_owner") == fighter:
				continue
			var prox: CollisionShape2D = fireball.get_node_or_null("Proximitybox/ProxShape") as CollisionShape2D
			if HitSim.any_overlap(fighter_hurt_boxes(fighter), [shape_world_box(prox)]):
				overlapping = true
				break
	var fighter_id: int = fighter.get_instance_id()
	var was_overlapping: bool = bool(proximity_was_overlapping.get(fighter_id, false))
	proximity_was_overlapping[fighter_id] = overlapping
	# Area2D proximity enter/exit landed on the following physics sample.
	fighter.is_opponent_proximity = was_overlapping
	if not was_overlapping:
		fighter.is_proximity_blocking = false


func _resolve_melee(attacker: Node, defender: Node) -> void:
	if attacker == null or defender == null:
		return
	var attacker_id: int = attacker.get_instance_id()
	if attacker.get("attack_type") in ["throw_enter", "throw_seq"]:
		melee_was_overlapping[attacker_id] = false
		melee_hit_applied[attacker_id] = false
		return
	var hit_box: Dictionary = fighter_world_box(attacker, "hitbox")
	var hurt_boxes: Array = fighter_hurt_boxes(defender)
	var overlapping: bool = HitSim.is_hittable(hit_box) and HitSim.any_overlap([hit_box], hurt_boxes)
	var was_overlapping: bool = bool(melee_was_overlapping.get(attacker_id, false))
	melee_was_overlapping[attacker_id] = overlapping
	if not overlapping:
		melee_hit_applied[attacker_id] = false
		return
	# First overlapping idle only arms the hit. Area2D flushed on the next
	# physics frame, which is when the golden recorder first sees the hit.
	if not was_overlapping:
		return
	var move_set = attacker.get("move_set")
	var is_multi_hit: bool = false
	if move_set and move_set.is_spmove and move_set.current_move_state.active_move:
		is_multi_hit = bool(move_set.current_move_state.active_move.is_multi_hit)
	if not is_multi_hit and bool(melee_hit_applied.get(attacker_id, false)):
		return
	melee_hit_applied[attacker_id] = true
	var handler: Node = attacker.get("hit_response_handler")
	if handler == null or not handler.has_method("handle_target_hit"):
		return
	var contact: Vector2 = HitSim.first_overlap_contact([hit_box], hurt_boxes)
	handler.handle_target_hit(defender, contact)


func _resolve_fireballs(p1: Node, p2: Node) -> void:
	var fireballs: Array = _active_fireballs()
	for fireball in fireballs:
		if fireball.has_method("resolve_json_box_combat"):
			fireball.resolve_json_box_combat(self, p1, p2, fireballs)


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


func _active_fireballs() -> Array:
	var result: Array = []
	if world == null or world.get_tree() == null:
		return result
	for node in world.get_tree().get_nodes_in_group("fireball"):
		if node != null and is_instance_valid(node) and bool(node.get("is_active")):
			result.append(node)
	return result
