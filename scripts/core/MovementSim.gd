class_name MovementSim extends RefCounted
## Pure walk / jump / dash / gravity / integrate step.
##
## Callers pass numeric frame-step values (`delta`, scale, floor, gravity).
## These functions read and write fighter fields only. They do not look up
## World, MoveSet, AttackMovementHandler, or any other scene-tree node.
## Smoke, sound, and sprite playback stay in the Movement / handler shell.

const DASH_NONE: String = ""
const DASH_FORWARD: String = "dash"
const DASH_BACK: String = "backdash"


static func is_on_floor(f: Object, floor_y: int) -> bool:
	if f == null:
		return true
	if int(f.get("jump_delay_timer")) > 0 or bool(f.get("just_jumped")):
		return false
	var pos: Vector2i = f.get("fixed_position")
	return pos.y >= floor_y


static func apply_walk(
		f: Object,
		input_dir: int,
		scale_factor: float,
		is_special_moving: bool,
		has_attack_movement: bool
	) -> void:
	if f == null:
		return
	# Throw owns position; knockfly owns horizontal velocity.
	if FighterState.is_being_thrown_active(f) or FighterState.is_knockfly_active(f):
		var seat = f.get("seat") if "seat" in f else "?"
		Debug.log("[WALK_HANDLER] %s: Skipping walk (is_being_thrown=%s is_knockfly=%s vel_x=%d)" % [
			seat, FighterState.is_being_thrown_active(f), FighterState.is_knockfly_active(f), f.fixed_velocity.x
		])
		return

	var is_in_knockback: bool = "knockback_frames" in f and int(f.knockback_frames) > 0
	var is_in_corner_push: bool = "corner_push_frames" in f and int(f.corner_push_frames) > 0
	var is_in_block_knockback: bool = "block_knockback_frames" in f and int(f.block_knockback_frames) > 0
	var can_walk: bool = FighterState.can_walk(f, is_special_moving)

	if can_walk:
		if input_dir != 0:
			if FighterState.is_proximity_blocking_active(f) and input_dir * float(f.facing_direction) < 0:
				f.fixed_velocity.x = 0
			else:
				var move_speed: float = float(f.walk_speed) if input_dir * float(f.facing_direction) > 0 else float(f.back_speed)
				f.fixed_velocity.x = int(move_speed * scale_factor * input_dir)
		else:
			f.fixed_velocity.x = 0
	else:
		if not has_attack_movement and not is_in_knockback and not is_in_corner_push and not is_in_block_knockback and not (
				FighterState.is_jumping_active(f)
				or FighterState.is_dashing_active(f)
				or FighterState.is_backdashing_active(f)
				or FighterState.is_hit_active(f)
				or FighterState.is_knockfly_active(f)
				or FighterState.is_blocking_active(f)
				or int(f.jump_delay_timer) > 0
				or is_special_moving
				or FighterState.is_layground_active(f)
			):
			f.fixed_velocity.x = 0


static func try_start_jump(
		f: Object,
		jump_pressed: bool,
		input_dir: int,
		scale_factor: float,
		floor_y: int,
		is_special_moving: bool
	) -> bool:
	if f == null:
		return false
	if not FighterState.can_jump(f, jump_pressed, is_special_moving):
		return false

	f.jump_dir = input_dir
	f.is_jumping = true
	f.landing_facing_lock = true
	f.jump_delay_timer = TimeFrames.seconds_to_frames_nearest(float(f.jump_delay_duration))
	f.fixed_position.y = floor_y - 1
	f.fixed_velocity.y = 0

	if int(f.jump_dir) != 0:
		var jump_speed: float = float(f.jump_horizontal_speed) if float(f.jump_dir) * float(f.facing_direction) > 0 else float(f.jump_horizontal_speed) * 0.75
		f.fixed_velocity.x = int(jump_speed * scale_factor * float(f.jump_dir))
	else:
		f.fixed_velocity.x = 0
	return true


static func handle_dash(f: Object, input_dir: int, scale_factor: float, is_special_moving: bool) -> String:
	if f == null:
		return DASH_NONE
	if not FighterState.can_dash(f, is_special_moving):
		return DASH_NONE

	var started: String = DASH_NONE
	if int(f.neutral_timer) > 0 and input_dir != 0 and int(f.pending_dash_dir) == input_dir:
		if input_dir * float(f.facing_direction) > 0:
			started = _begin_dash(f, false, scale_factor, input_dir)
		elif not (
				FighterState.is_blocking_active(f)
				and bool(f.is_opponent_proximity)
				and str(f.block_type) == "proximity"
			):
			started = _begin_dash(f, true, scale_factor, input_dir)
		f.neutral_timer = 0
		f.pending_dash_dir = 0
		f.last_input_dir = 0
		f.landing_facing_lock = true
	elif input_dir != int(f.last_input_dir):
		if int(f.last_input_dir) != 0 and input_dir == 0:
			f.neutral_timer = TimeFrames.seconds_to_frames_nearest(float(f.double_tap_window_seconds))
			f.pending_dash_dir = int(f.last_input_dir)
		f.last_input_dir = input_dir
	return started


static func try_ai_dash(
		f: Object,
		input_dir: int,
		scale_factor: float,
		is_special_moving: bool,
		dash_pressed: bool,
		backdash_pressed: bool
	) -> String:
	if f == null:
		return DASH_NONE
	if not FighterState.can_dash(f, is_special_moving):
		return DASH_NONE
	if dash_pressed:
		if input_dir * float(f.facing_direction) > 0:
			return _begin_dash(f, false, scale_factor, input_dir)
		return _begin_dash(f, true, scale_factor, input_dir)
	if backdash_pressed:
		return _begin_dash(f, true, scale_factor, -int(f.facing_direction))
	return DASH_NONE


static func apply_gravity(
		f: Object,
		delta: float,
		floor_y: int,
		world_gravity: int,
		has_world: bool,
		spmove_gravity: int,
		in_special_jump: bool
	) -> void:
	if f == null:
		return
	if FighterState.is_being_thrown_active(f):
		return

	apply_gravity_unified(f, delta, floor_y, world_gravity, has_world, spmove_gravity)

	if not FighterState.is_knockfly_active(f) and int(f.jump_delay_timer) <= 0 and is_on_floor(f, floor_y):
		if not bool(f.just_jumped):
			if not in_special_jump:
				f.fixed_velocity.y = 0
				f.fixed_position.y = floor_y


static func integrate(f: Object, delta: float) -> void:
	if f == null:
		return
	f.fixed_position += Vector2i(roundi(f.fixed_velocity.x * delta), roundi(f.fixed_velocity.y * delta))


static func _begin_dash(f: Object, backdash: bool, scale_factor: float, dir: int) -> String:
	if backdash:
		f.is_backdashing = true
		f.dash_timer = TimeFrames.seconds_to_frames_nearest(float(f.backdash_time))
		f.dash_total_time = f.dash_timer
		f.dash_initial_speed = float(f.backdash_speed) * scale_factor * dir
		f.fixed_velocity.x = int(f.dash_initial_speed)
		return DASH_BACK
	f.is_dashing = true
	f.dash_timer = TimeFrames.seconds_to_frames_nearest(float(f.dash_time))
	f.dash_total_time = f.dash_timer
	f.dash_initial_speed = float(f.dash_speed) * scale_factor * dir
	f.fixed_velocity.x = int(f.dash_initial_speed)
	return DASH_FORWARD


static func apply_gravity_unified(
		f: Object,
		delta: float,
		floor_y: int,
		world_gravity: int,
		has_world: bool,
		spmove_gravity: int
	) -> void:
	if not has_world:
		return
	if FighterState.is_layground_active(f):
		return
	if FighterState.is_air_reset_active(f):
		return

	var should_apply_gravity: bool = false
	var gravity_to_apply: int = 0

	if FighterState.is_knockfly_active(f):
		should_apply_gravity = true
		gravity_to_apply = int(f.knockfly_gravity)
	elif int(f.jump_delay_timer) <= 0 and not is_on_floor(f, floor_y):
		should_apply_gravity = true
		if spmove_gravity > 0:
			gravity_to_apply = spmove_gravity
		else:
			gravity_to_apply = world_gravity

	if should_apply_gravity and gravity_to_apply != 0:
		# Reproduce the live `int(float(gravity) * delta)` step so jump arcs
		# stay frame-identical to the golden trace.
		f.fixed_velocity.y += int(float(gravity_to_apply) * delta)
