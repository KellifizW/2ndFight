class_name PushSim extends RefCounted
## Pure pushbox overlap, corner resolve, floor snap, arena clamp, and max gap.
##
## Callers gather Pushbox offsets, MoveSet penetrable / special-jump flags,
## and World floor Y. These functions do not walk the scene tree.

const SIMULATION_SCALE: float = 1000.0


class Collider:
	var center: Vector2i
	var size: Vector2i

	func _init(c: Vector2i, s: Vector2i):
		center = c
		size = s

	func is_overlapping(other: Collider, x_trigger: int, y_trigger: int) -> bool:
		@warning_ignore("integer_division")
		var left_a = center.x - (size.x / 2)
		@warning_ignore("integer_division")
		var right_a = center.x + (size.x / 2)
		@warning_ignore("integer_division")
		var left_b = other.center.x - (other.size.x / 2)
		@warning_ignore("integer_division")
		var right_b = other.center.x + (other.size.x / 2)
		var has_x_overlap = left_a <= right_b + x_trigger and right_a >= left_b - x_trigger

		@warning_ignore("integer_division")
		var up_a = center.y - (size.y / 2)
		@warning_ignore("integer_division")
		var down_a = center.y + (size.y / 2)
		@warning_ignore("integer_division")
		var up_b = other.center.y - (other.size.y / 2)
		@warning_ignore("integer_division")
		var down_b = other.center.y + (other.size.y / 2)
		var has_y_overlap = up_a <= down_b + y_trigger and down_a >= up_b - y_trigger

		return has_x_overlap and has_y_overlap


static func get_depth(a: Collider, b: Collider) -> Vector2i:
	var length = a.center - b.center
	@warning_ignore("integer_division")
	var depth = (a.size + b.size) / 2
	depth.x -= abs(length.x)
	depth.y -= abs(length.y)
	depth.x = max(0, depth.x)
	depth.y = max(0, depth.y)
	return depth


static func is_at_corner(
		fixed_pos_x: int,
		colbox_half_width: float,
		collision_epsilon: float,
		arena_left: float,
		arena_right: float,
		simulation_scale: float = SIMULATION_SCALE
	) -> bool:
	var epsilon_fixed = round(collision_epsilon * simulation_scale)
	var half_fixed = round(colbox_half_width * simulation_scale)
	var arena_left_fixed = round(arena_left * simulation_scale)
	var arena_right_fixed = round(arena_right * simulation_scale)
	var left_target = arena_left_fixed + half_fixed
	var right_target = arena_right_fixed - half_fixed
	var diff_left = abs(fixed_pos_x - left_target)
	var diff_right = abs(fixed_pos_x - right_target)
	return diff_left < epsilon_fixed or diff_right < epsilon_fixed


static func pushboxes_overlap_y(
		parent: Object,
		other: Object,
		pushbox_offset_a: Vector2,
		pushbox_offset_b: Vector2,
		simulation_scale: float = SIMULATION_SCALE
	) -> bool:
	if parent == null or other == null:
		return false
	var collider_a := _collider_for(parent, pushbox_offset_a, simulation_scale)
	var collider_b := _collider_for(other, pushbox_offset_b, simulation_scale)
	# X is ignored here: a legal jump-over can share X while the boxes miss on Y.
	return collider_a.is_overlapping(collider_b, 100000000, 0)


static func restore_if_tunneled(
		parent: Object,
		other: Object,
		prev_parent_x: int,
		prev_other_x: int,
		pushbox_offset_a: Vector2,
		pushbox_offset_b: Vector2,
		parent_in_spmove_jump: bool,
		other_in_spmove_jump: bool,
		floor_y: int,
		has_world: bool,
		collision_epsilon: float,
		arena_left: float,
		arena_right: float,
		ground_push_multiplier: float,
		jump_push_multiplier: float,
		simulation_scale: float = SIMULATION_SCALE
	) -> bool:
	if parent == null or other == null:
		return false
	var prev_parent_left: bool = prev_parent_x <= prev_other_x
	var now_parent_left: bool = parent.fixed_position.x <= other.fixed_position.x
	if prev_parent_left == now_parent_left:
		return false
	if not pushboxes_overlap_y(parent, other, pushbox_offset_a, pushbox_offset_b, simulation_scale):
		return false
	# They crossed while the pushboxes still overlapped on Y. Put the
	# previous left/right order back, then separate with the normal resolve.
	var parent_x: int = parent.fixed_position.x
	var other_x: int = other.fixed_position.x
	parent.fixed_position.x = other_x
	other.fixed_position.x = parent_x
	parent.global_position.x = float(parent.fixed_position.x) / simulation_scale
	other.global_position.x = float(other.fixed_position.x) / simulation_scale
	resolve_pair(
		parent,
		other,
		pushbox_offset_a,
		pushbox_offset_b,
		parent_in_spmove_jump,
		other_in_spmove_jump,
		floor_y,
		has_world,
		collision_epsilon,
		arena_left,
		arena_right,
		ground_push_multiplier,
		jump_push_multiplier,
		simulation_scale
	)
	return true


static func _collider_for(fighter: Object, pushbox_offset: Vector2, simulation_scale: float) -> Collider:
	var fixed_position = Vector2i(round(fighter.global_position.x * simulation_scale), round(fighter.global_position.y * simulation_scale))
	var fixed_offset = Vector2i(round(pushbox_offset.x * simulation_scale), round(pushbox_offset.y * simulation_scale))
	var side = Vector2i(int(fighter.facing_direction), 1)
	var center = fixed_position + fixed_offset * side
	var size = Vector2i(round(fighter.colbox_half_width * 2 * simulation_scale), round(fighter.colbox_half_height * 2 * simulation_scale))
	return Collider.new(center, size)


static func resolve_pair(
		parent: Object,
		other: Object,
		pushbox_offset_a: Vector2,
		pushbox_offset_b: Vector2,
		parent_in_spmove_jump: bool,
		other_in_spmove_jump: bool,
		floor_y: int,
		has_world: bool,
		collision_epsilon: float,
		arena_left: float,
		arena_right: float,
		ground_push_multiplier: float,
		jump_push_multiplier: float,
		simulation_scale: float = SIMULATION_SCALE
	) -> void:
	if parent == null or other == null:
		return

	var fixed_position_a = Vector2i(round(parent.global_position.x * simulation_scale), round(parent.global_position.y * simulation_scale))
	var fixed_position_b = Vector2i(round(other.global_position.x * simulation_scale), round(other.global_position.y * simulation_scale))

	var fixed_offset_a = Vector2i(round(pushbox_offset_a.x * simulation_scale), round(pushbox_offset_a.y * simulation_scale))
	var fixed_offset_b = Vector2i(round(pushbox_offset_b.x * simulation_scale), round(pushbox_offset_b.y * simulation_scale))

	var side_a = Vector2i(int(parent.facing_direction), 1)
	var side_b = Vector2i(int(other.facing_direction), 1)

	var center_a = fixed_position_a + fixed_offset_a * side_a
	var size_a = Vector2i(round(parent.colbox_half_width * 2 * simulation_scale), round(parent.colbox_half_height * 2 * simulation_scale))
	var collider_a = Collider.new(center_a, size_a)

	var center_b = fixed_position_b + fixed_offset_b * side_b
	var size_b = Vector2i(round(other.colbox_half_width * 2 * simulation_scale), round(other.colbox_half_height * 2 * simulation_scale))
	var collider_b = Collider.new(center_b, size_b)

	if not collider_a.is_overlapping(collider_b, 0, 0):
		return

	var depth = get_depth(collider_a, collider_b)
	var overlap_fixed_x = depth.x
	var overlap_fixed_y = depth.y

	if overlap_fixed_x <= 0:
		return

	var push_distance_fixed = overlap_fixed_x
	var normal_x: int
	if fixed_position_a.x > fixed_position_b.x:
		normal_x = -1
	elif fixed_position_a.x < fixed_position_b.x:
		normal_x = 1
	else:
		normal_x = 1 if is_at_corner(parent.fixed_position.x, parent.colbox_half_width, collision_epsilon, arena_left, arena_right, simulation_scale) else -1

	var epsilon_fixed = round(collision_epsilon * simulation_scale)
	var arena_left_fixed = round(arena_left * simulation_scale)
	var arena_right_fixed = round(arena_right * simulation_scale)

	var half_a_fixed = size_a.x / 2
	var half_b_fixed = size_b.x / 2

	var self_at_left = abs(fixed_position_a.x - (arena_left_fixed + half_a_fixed)) < epsilon_fixed
	var self_at_right = abs(fixed_position_a.x - (arena_right_fixed - half_a_fixed)) < epsilon_fixed
	var other_at_left = abs(fixed_position_b.x - (arena_left_fixed + half_b_fixed)) < epsilon_fixed
	var other_at_right = abs(fixed_position_b.x - (arena_right_fixed - half_b_fixed)) < epsilon_fixed

	var unpush_self = (self_at_left and fixed_position_a.x >= fixed_position_b.x) or \
					  (self_at_right and fixed_position_a.x <= fixed_position_b.x)
	var unpush_other = (other_at_left and fixed_position_b.x >= fixed_position_a.x) or \
					   (other_at_right and fixed_position_b.x <= fixed_position_a.x)

	var push_vec_self = 0
	var push_vec_other = 0

	if unpush_self and overlap_fixed_y > 0:
		push_vec_self = 0
		var push_amount = push_distance_fixed * 1.2 + 1
		if self_at_left:
			push_vec_other = -push_amount
		elif self_at_right:
			push_vec_other = push_amount
	elif unpush_other and overlap_fixed_y > 0:
		push_vec_other = 0
		var push_amount = push_distance_fixed * 1.2 + 1
		if other_at_left:
			push_vec_self = -push_amount
		elif other_at_right:
			push_vec_self = push_amount
	else:
		var push_amount = push_distance_fixed * ground_push_multiplier + 1
		push_vec_self = normal_x * push_amount
		push_vec_other = -normal_x * push_amount

	if parent.just_jumped or other.just_jumped:
		push_vec_self = int(float(push_vec_self) * jump_push_multiplier)
		push_vec_other = int(float(push_vec_other) * jump_push_multiplier)
	elif FighterState.is_landing_active(parent) or FighterState.is_landing_active(other):
		pass

	var new_self_fixed_x = fixed_position_a.x - push_vec_self
	var new_other_fixed_x = fixed_position_b.x - push_vec_other

	if overlap_fixed_y > 0 and has_world:
		var parent_needs_snap = not parent.is_immune_to_floor_snap and abs(parent.fixed_position.y - floor_y) < round(collision_epsilon * simulation_scale)
		var other_needs_snap = not other.is_immune_to_floor_snap and abs(other.fixed_position.y - floor_y) < round(collision_epsilon * simulation_scale)

		if parent_needs_snap and not FighterState.is_jumping_active(parent):
			if parent.fixed_velocity.y != 0:
				Debug.vlog("[PUSH_SNAP] %s 地面吸附清零速度: velocity.y=%d → 0 | pos.y=%d | FLOOR_Y=%d" % [
					parent.name, parent.fixed_velocity.y, parent.fixed_position.y, floor_y
				])
			parent.fixed_position.y = floor_y
			parent.fixed_velocity.y = 0
		elif parent_needs_snap and FighterState.is_jumping_active(parent):
			if parent_in_spmove_jump:
				Debug.vlog("[PUSH_SNAP_SPMOVE_SKIP] %s DP/特殊招式跳躍，跳過Y吸附 | vel.y=%d | pos.y=%d" % [
					parent.name, parent.fixed_velocity.y, parent.fixed_position.y
				])
			else:
				Debug.vlog("[PUSH_SNAP_SKIP] %s 正在跳躍，跳過速度清零 | velocity.y=%d | is_jumping=%s" % [
					parent.name, parent.fixed_velocity.y, FighterState.is_jumping_active(parent)
				])
				parent.fixed_position.y = floor_y

		if other_needs_snap and not FighterState.is_jumping_active(other):
			if other.fixed_velocity.y != 0:
				Debug.vlog("[PUSH_SNAP] %s 地面吸附清零速度: velocity.y=%d → 0 | pos.y=%d | FLOOR_Y=%d" % [
					other.name, other.fixed_velocity.y, other.fixed_position.y, floor_y
				])
			other.fixed_position.y = floor_y
			other.fixed_velocity.y = 0
		elif other_needs_snap and FighterState.is_jumping_active(other):
			if other_in_spmove_jump:
				Debug.vlog("[PUSH_SNAP_SPMOVE_SKIP] %s DP/特殊招式跳躍，跳過Y吸附 | vel.y=%d | pos.y=%d" % [
					other.name, other.fixed_velocity.y, other.fixed_position.y
				])
			else:
				Debug.vlog("[PUSH_SNAP_SKIP] %s 正在跳躍，跳過速度清零 | velocity.y=%d | is_jumping=%s" % [
					other.name, other.fixed_velocity.y, FighterState.is_jumping_active(other)
				])
				other.fixed_position.y = floor_y

	parent.fixed_position.x = new_self_fixed_x
	other.fixed_position.x = new_other_fixed_x
	parent.global_position.x = new_self_fixed_x / simulation_scale
	other.global_position.x = new_other_fixed_x / simulation_scale


static func enforce_max_distance(
		left_player: Object,
		right_player: Object,
		collision_epsilon: float,
		simulation_scale: float = SIMULATION_SCALE
	) -> void:
	if left_player == null or right_player == null:
		return
	var dist_pixels = abs(left_player.global_position.x - right_player.global_position.x)
	if dist_pixels > 1000.0 + collision_epsilon:
		var target_dist_fixed = round(1000.0 * simulation_scale)
		if right_player.fixed_velocity.x > 0:
			right_player.fixed_velocity.x = 0
			right_player.fixed_position.x = left_player.fixed_position.x + target_dist_fixed
			right_player.global_position.x = right_player.fixed_position.x / simulation_scale
		if left_player.fixed_velocity.x < 0:
			left_player.fixed_velocity.x = 0
			left_player.fixed_position.x = right_player.fixed_position.x - target_dist_fixed
			left_player.global_position.x = left_player.fixed_position.x / simulation_scale


static func clamp_to_arena(
		player: Object,
		arena_left: float,
		arena_right: float,
		simulation_scale: float = SIMULATION_SCALE
	) -> void:
	if player == null:
		return
	var arena_left_fixed = round(arena_left * simulation_scale)
	var arena_right_fixed = round(arena_right * simulation_scale)
	var half_fixed = round(player.colbox_half_width * simulation_scale)
	player.fixed_position.x = clampi(player.fixed_position.x, arena_left_fixed + half_fixed, arena_right_fixed - half_fixed)
	player.global_position.x = player.fixed_position.x / simulation_scale
	player.skip_pushbox = false
