class_name PureSimCore extends RefCounted
## Pure simulation core step (Issue #94).
##
## One physics frame: InputFrame dicts x2 + two PureFighterSnapshots +
## character JSON -> new snapshots + events. No scene tree, no Node
## instantiation: movement runs through the existing handlers/sims on
## snapshots, combat/throw/fireball/hitstop/proximity are modelled
## here from the same JSON data the live shell reads.
##
## Scope: the systems the golden trace exercises (walk, jump, landing,
## ground normals, cancel into projectile special, throw, hit/block
## stun, knockfly/layground/wakeup, proximity block, pushbox), plus
## dash, crouching normals and air attacks (live-shell switch step 2).
## Super is not modelled yet.

const FLOOR_Y: int = 550000
const GRAVITY: int = 7400000
const SIM_SCALE: float = 1000.0
const DELTA: float = 1.0 / 120.0
const HITSTOP_PHYSICS_FRAMES: int = 19 # remaining after the hit frame itself (20 frozen samples total)
const ARENA_LEFT: float = 0.0
const ARENA_RIGHT: float = 1600.0


class PureWorld:
	extends RefCounted
	const FLOOR_Y: int = 550000
	const GRAVITY: int = 7400000
	const SIMULATION_SCALE: int = 1000


class PureMoveState:
	extends RefCounted
	var active_move: RefCounted = null
	var has_jumped: bool = false
	var timer: int = 0


class PureMoveSet:
	extends RefCounted
	var is_spmove: bool = false
	var is_special_moving: bool = false
	var active_move_name: String = "none"
	var current_move_state: RefCounted = PureMoveState.new()

	func get_active_move_name() -> String:
		return active_move_name


class FighterRuntime:
	extends RefCounted
	var snap: PureFighterSnapshot
	var json: CharacterJsonData
	var clock: CombatClock = CombatClock.new()
	var dispatcher: JsonEventDispatcher
	var anim: String = "Walk"
	var anim_pos: float = 0.0
	var blend: float = 0.0
	var cancel_open: bool = false
	var cancel_allowed: Array = []
	var spmove_timer: int = 0
	var spmove_name: String = ""
	var throw_phase: String = "none"
	var throw_hold_start: int = -1
	var handlers: Dictionary = {}
	var melee_was_overlapping: bool = false
	var melee_hit_applied: bool = false
	var proximity_was_overlapping: bool = false
	var attack_movement: Dictionary = {}
	var attack_movement_elapsed: int = 0
	var was_landing: bool = false
	var anim_dir: float = 1.0
	var anim_lag_frames: int = 0


var fighters: Array = []
var frame: int = 0
var hitstop_frames_left: int = 0
var hitstop_exempt: int = -1
var fireballs: Array = []
var events: Array = []
var _world: PureWorld = PureWorld.new()
var _buffered_inputs: Array = [{}, {}]


func _init(char_a: String = "DAV", char_b: String = "DEN") -> void:
	fighters = [_make_fighter(char_a, "player_a", 550.0, 1.0),
		_make_fighter(char_b, "player_b", 1050.0, -1.0)]
	fighters[0].snap.opponent = fighters[1].snap
	fighters[1].snap.opponent = fighters[0].snap


func _make_fighter(char_id: String, seat: String, x: float, facing: float) -> FighterRuntime:
	var rt := FighterRuntime.new()
	var snap := PureFighterSnapshot.new()
	snap.name = "Player_A" if seat == "player_a" else "Player_B"
	snap.seat = seat
	snap.set_meta("player_seat", seat)
	snap.character_id = char_id
	snap.world = _world
	snap.player = snap
	snap.fixed_position = Vector2i(int(x * SIM_SCALE), FLOOR_Y)
	snap.facing_direction = facing
	snap.scale.x = facing
	snap.move_set = PureMoveSet.new()
	var defaults: Dictionary = {}
	rt.json = CharacterJsonData.load_for_character(char_id)
	if rt.json != null:
		defaults = rt.json.data.get("defaults", {}).get("boxes", {}).get("pushbox", {})
		var size: Array = defaults.get("size", [90, 270])
		snap.colbox_half_width = float(size[0]) / 2.0
		snap.colbox_half_height = float(size[1]) / 2.0
	snap.sync_global_position()
	snap.prev_position = snap.global_position
	rt.snap = snap
	rt.dispatcher = JsonEventDispatcher.new(rt.json)
	rt.clock.start("Walk", rt.json, "idle")
	rt.handlers = {
		"timer": TimerHandler.new(snap),
		"blocking": BlockingHandler.new(snap),
		"landing": LandingHandler.new(snap),
		"dash": DashHandler.new(snap),
		"walk": WalkHandler.new(snap),
		"jump": JumpHandler.new(snap),
		"knockfly": KnockflyHandler.new(snap),
		"gravity": GravityHandler.new(snap),
		"facing": FacingHandler.new(snap),
	}
	return rt


func _buffer_hitstop_inputs(inputs: Array) -> void:
	for i in 2:
		if str(inputs[i].get("attack_type", "none")) != "none":
			_buffered_inputs[i] = inputs[i].duplicate()


func _merge_buffered(i: int, input: Dictionary) -> Dictionary:
	if _buffered_inputs[i].is_empty():
		return input
	var merged: Dictionary = _buffered_inputs[i].duplicate()
	_buffered_inputs[i] = {}
	merged.merge(input, false)
	return merged


func teleport(rt: FighterRuntime, x: float) -> void:
	rt.snap.fixed_position.x = int(x * SIM_SCALE)
	rt.snap.sync_global_position()


func restore_facing() -> void:
	fighters[0].snap.facing_direction = 1.0
	fighters[0].snap.scale.x = 1.0
	fighters[1].snap.facing_direction = -1.0
	fighters[1].snap.scale.x = -1.0


## Advance one physics frame. inputs: [InputFrame dict, InputFrame dict].
func step(inputs: Array) -> Array:
	events = []
	frame += 1
	var in_hitstop: bool = hitstop_frames_left > 0
	if in_hitstop:
		_buffer_hitstop_inputs(inputs)
		hitstop_frames_left -= 1
		# Frozen: only push-manager lock timers would tick, and they are
		# hitstop-gated too. Combat resolve still runs (deferred idle).
		if hitstop_exempt >= 0:
			# Projectile hitstop freezes only the defender; the
			# attacker keeps stepping (golden trace f228-247).
			_update_anim(fighters[hitstop_exempt], inputs[hitstop_exempt])
		_resolve_combat()
		if hitstop_frames_left == 0:
			_apply_pending_hits()
			hitstop_exempt = -1
		return events

	_push_velocity_pass()
	for i in 2:
		_step_fighter(fighters[i], fighters[1 - i], _merge_buffered(i, inputs[i]))
	_separate_pushboxes()
	_resolve_combat()
	for rt in fighters:
		_update_anim(rt, inputs[fighters.find(rt)])
	return events


func _step_fighter(rt: FighterRuntime, opp: FighterRuntime, input: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	snap.current_input = _effective_input(rt, input)
	var inp: Dictionary = snap.current_input
	var input_dir: int = int(inp.get("input_dir", 0))
	var crouch: bool = bool(inp.get("crouch_pressed", false))
	snap.is_crouching = crouch

	_poll_events(rt)
	_fighter_timers(rt)
	_throw_step(rt, opp, inp)

	# Movement._physics_process order.
	snap.was_crouching_last_frame = snap.is_on_floor() and crouch \
		and not FighterState.is_blocking_active(snap)
	rt.handlers.timer.handle_timers(DELTA)
	rt.handlers.blocking.handle_blocking(input_dir, false)
	rt.handlers.landing.handle_landing(inp, FLOOR_Y, DELTA)
	rt.handlers.dash.handle_dash(input_dir, SIM_SCALE, false)
	rt.handlers.walk.handle_walk(input_dir, SIM_SCALE, false)
	rt.handlers.jump.handle_jump(bool(inp.get("jump_pressed", false)), input_dir, SIM_SCALE, FLOOR_Y, false)
	rt.handlers.knockfly.handle_knockfly_layground(DELTA, FLOOR_Y)
	rt.handlers.gravity.handle_gravity(DELTA, snap.move_set)
	_attack_movement_step(rt)
	MovementSim.integrate(snap, DELTA)
	snap.sync_global_position()
	if snap.just_jumped and snap.fixed_velocity.y > 0:
		snap.just_jumped = false
	if snap.floor_snap_immunity_timer > 0:
		snap.floor_snap_immunity_timer -= 1
		if snap.floor_snap_immunity_timer <= 0:
			snap.is_immune_to_floor_snap = false
	var landing: bool = FighterState.is_landing_active(snap)
	if not (FighterState.is_attacking_active(snap) or snap.landing_facing_lock or landing):
		rt.handlers.facing.update_facing_direction()
	snap.was_in_air = not snap.is_on_floor()
	snap.prev_position = snap.global_position

	# Player air-attack landing branch (after super._physics_process):
	# an air attack still flagged on the floor outside the landing
	# lock clears the air flags and re-enters the landing state.
	if FighterState.is_air_attacking_active(snap) and snap.is_on_floor() \
			and not FighterState.is_landing_active(snap):
		snap.is_air_attacking = false
		snap.has_air_attacked = false
		snap.is_jumping = false
		snap.just_jumped = false
		snap.is_attacking = false
		snap.attack_type = "none"
		snap.fixed_position.y = FLOOR_Y
		snap.sync_global_position()
		snap.fixed_velocity.y = 0
		_enter_landing_state(rt, inp)

	# Player._physics_process tail: cancel, special, ground attack.
	_cancel_check(rt, inp)
	_spmove_step(rt)
	_attack_step(rt, opp, inp)
	if snap.wakeup_timer > 0:
		snap.wakeup_timer -= 1
		if snap.wakeup_timer <= 0:
			snap.landing_lock_frames = 0
			snap.attack_duration_timer = 0
			rt.handlers.facing.update_facing_direction()
	if FighterState.is_attacking_active(snap) and snap.attack_duration_timer > 0:
		snap.attack_duration_timer -= 1
		if snap.attack_duration_timer <= 0:
			_reset_attack(rt)


## Player._enter_landing_state, minus display hooks: actionable input
## at touchdown skips the landing lock entirely, otherwise the forced
## lock runs and TimerHandler finishes it.
func _enter_landing_state(rt: FighterRuntime, inp: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	snap.landing_facing_lock = false
	snap._landing_checkpoint_executed = false
	snap._landing_forced_frames = 0
	if TimeFrames.has_actionable_input(inp):
		snap.landing_lock_frames = 0
		snap.is_air_attacking = false
		snap.has_air_attacked = false
	else:
		snap.landing_lock_frames = TimeFrames.LANDING_FORCED_LOCK_FRAMES


func _effective_input(rt: FighterRuntime, input: Dictionary) -> Dictionary:
	if FighterState.is_input_locked(rt.snap):
		var locked: Dictionary = InputFrame.empty().to_dict()
		locked["attack_type"] = "none"
		locked["character_id"] = rt.snap.character_id
		# Direction still sampled for blocking stance in live shell via
		# get_input in fighter; locked path returns neutral. Keep neutral.
		return locked
	return input


func _poll_events(rt: FighterRuntime) -> void:
	# CombatClock sync + event dispatch, mirroring player order:
	# apply clip change, poll on current logic frame, then advance.
	if rt.clock.clip != rt.anim:
		rt.clock.start(rt.anim, rt.json, _json_clip_for_node(rt))
	for ev in rt.dispatcher.poll(rt.anim, rt.clock.logic_frame):
		_dispatch_event(rt, ev)
	rt.clock.advance(0.5)
	rt.snap.json_box_anim = rt.anim
	rt.snap.json_box_logic_frame = int(floor(rt.clock.logic_frame))


func _dispatch_event(rt: FighterRuntime, ev: Dictionary) -> void:
	var method: String = str(ev.get("method", ""))
	events.append({"frame": frame, "seat": rt.snap.seat, "method": method})
	match method:
		"_open_cancel_window":
			rt.cancel_open = true
			var args: Array = ev.get("args", [])
			rt.cancel_allowed = args[0] if args.size() > 0 and args[0] is Array else []
		"_close_cancel_window":
			rt.cancel_open = false
		"_spawn_fireball":
			_spawn_fireball(rt)


func _fighter_timers(rt: FighterRuntime) -> void:
	var snap: PureFighterSnapshot = rt.snap
	if snap.hitstun_frames > 0:
		snap.hitstun_frames -= 1
		if snap.knockback_frames > 0:
			snap.knockback_frames -= 1
		if snap.hitstun_frames <= 0 and not FighterState.is_air_reset_active(snap):
			snap.was_hit_while_crouching = false
		if snap.knockback_frames <= 0:
			snap.knockback_frames = 0
	else:
		if not FighterState.is_air_reset_active(snap):
			snap.was_hit_while_crouching = false
		snap.knockback_frames = 0
	if snap.blockstun_frames > 0:
		snap.blockstun_frames -= 1
		if snap.block_knockback_frames > 0:
			snap.block_knockback_frames -= 1
		if snap.blockstun_frames <= 0:
			snap.block_type = "none"
			snap.block_knockback_frames = 0
	else:
		snap.block_knockback_frames = 0
	if snap.corner_push_frames > 0:
		snap.corner_push_frames -= 1
		if snap.corner_push_frames <= 0:
			snap.corner_push_frames = 0
			snap.corner_push_velocity = 0.0
			snap.fixed_velocity.x = 0


func _cancel_check(rt: FighterRuntime, inp: Dictionary) -> void:
	if not FighterState.is_attacking_active(rt.snap) or not rt.cancel_open:
		return
	var move: String = str(inp.get("attack_type", "none"))
	if move == "none" or move == "":
		return
	# CancelWindowHandler.check_cancel: allowed list contains move family.
	for allowed in rt.cancel_allowed:
		if move.begins_with(str(allowed)) or str(allowed).begins_with(move):
			_reset_attack(rt)
			events.append({"frame": frame, "seat": rt.snap.seat, "method": "cancel"})
			return


func _spmove_step(rt: FighterRuntime) -> void:
	if rt.spmove_timer <= 0:
		return
	rt.spmove_timer -= 1
	if rt.spmove_timer <= 0:
		rt.snap.move_set.is_spmove = false
		rt.snap.move_set.active_move_name = "none"
		rt.spmove_name = ""


func _attack_step(rt: FighterRuntime, opp: FighterRuntime, inp: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	if snap.move_set.is_spmove:
		return
	var attack_type: String = str(inp.get("attack_type", "none"))
	# Special move start (cancel or neutral).
	if attack_type.begins_with("fireball") and not FighterState.is_attacking_active(snap):
		if FighterState.can_start_ground_attack(snap) or rt.cancel_open:
			_start_spmove(rt, attack_type)
			return
	# AttackExecutor: throw does not come out while crouching.
	if bool(inp.get("throw_pressed", false)) and not snap.is_crouching \
			and not FighterState.is_attacking_active(snap):
		if FighterState.can_initiate_throw(snap):
			snap.is_attacking = true
			snap.attack_type = "throw_enter"
			snap.attack_duration_timer = _clip_physics_frames(rt, "throw_enter")
			snap.fixed_velocity.x = 0
			rt.throw_phase = "startup"
			return
	# AttackExecutor.BUTTON_PRIORITY (heavy > medium > light). The
	# prefix comes from stance: jump_mp in the air, cr_lp while
	# crouching, else st_lp. Ground and air guards are mutually
	# exclusive (on floor vs not), so order between them is moot.
	var suffix: String = ""
	for button in ["st_hp", "st_hk", "st_mp", "st_mk", "st_lp", "st_lk"]:
		if bool(inp.get(button + "_pressed", false)):
			suffix = button.trim_prefix("st_")
			break
	if suffix == "" or FighterState.is_attacking_active(snap):
		return
	if FighterState.can_start_air_attack(snap):
		# AttackExecutor.try_execute_air_attack + Player._execute_attack:
		# one air attack per jump, horizontal velocity is kept (the
		# ground path's vel.x = 0 does not apply in the air).
		var air_move: String = "jump_" + suffix
		snap.is_air_attacking = true
		snap.has_air_attacked = true
		snap.is_attacking = true
		snap.attack_type = air_move
		snap.attack_instance_id += 1
		snap.attack_duration_timer = _clip_physics_frames(rt, air_move)
		var air_normals: Dictionary = rt.json.get_normal_moves()
		var air_movement: Variant = air_normals.get(air_move + "_movement", null)
		rt.attack_movement = air_movement if air_movement is Dictionary else {}
		rt.attack_movement_elapsed = 0
		rt.melee_hit_applied = false
		return
	var pressed: String = ("cr_" if snap.is_crouching else "st_") + suffix
	var landing_cancel: bool = FighterState.is_landing_active(snap) and snap._landing_forced_frames >= 2
	if landing_cancel:
		snap.landing_lock_frames = 0
		snap.landing_facing_lock = false
	if not FighterState.can_start_ground_attack(snap):
		return
	snap.is_attacking = true
	snap.attack_type = pressed
	snap.attack_instance_id += 1
	snap.attack_duration_timer = _clip_physics_frames(rt, pressed)
	snap.fixed_velocity.x = 0
	var normals: Dictionary = rt.json.get_normal_moves()
	var movement: Variant = normals.get(pressed + "_movement", null)
	rt.attack_movement = movement if movement is Dictionary else {}
	rt.attack_movement_elapsed = 0
	rt.melee_hit_applied = false


func _start_spmove(rt: FighterRuntime, move_name: String) -> void:
	rt.snap.move_set.is_spmove = true
	rt.snap.move_set.active_move_name = move_name
	rt.spmove_name = move_name
	rt.spmove_timer = _clip_physics_frames(rt, move_name)
	rt.snap.is_attacking = false
	rt.snap.attack_type = "none"
	rt.snap.fixed_velocity.x = 0
	rt.cancel_open = false


func _clip_physics_frames(rt: FighterRuntime, clip: String) -> int:
	return rt.json.get_animation_length_logic_frames(clip) * 2


func _reset_attack(rt: FighterRuntime) -> void:
	rt.snap.is_attacking = false
	rt.snap.attack_type = "none"
	rt.snap.attack_duration_timer = 0
	rt.cancel_open = false
	rt.attack_movement = {}


func _attack_movement_step(rt: FighterRuntime) -> void:
	# AttackMovementHandler.process_movement + AttackMovement curve,
	# verbatim from JSON movement data.
	if rt.attack_movement.is_empty() or not FighterState.is_attacking_active(rt.snap):
		return
	var m: Dictionary = rt.attack_movement
	if not bool(m.get("enabled", false)):
		return
	var duration: float = float(m.get("duration", 0.0))
	var distance: float = float(m.get("distance", 0.0))
	if duration <= 0.0 or distance <= 0.0:
		return
	var delay_frames: int = int(round(float(m.get("start_delay", 0.0)) * 120.0))
	if rt.attack_movement_elapsed < delay_frames:
		rt.attack_movement_elapsed += 1
		return
	var effective: int = rt.attack_movement_elapsed - delay_frames
	if effective >= int(round(duration * 120.0)):
		return
	var direction: float = rt.snap.facing_direction if bool(m.get("use_facing_direction", true)) else 1.0
	if bool(m.get("reverse_direction", false)):
		direction *= -1.0
	var mult: float = _movement_curve_multiplier(m, float(effective) / 120.0)
	rt.snap.fixed_velocity.x = int(distance / duration * mult * direction * SIM_SCALE)
	rt.attack_movement_elapsed += 1


static func _movement_curve_multiplier(m: Dictionary, elapsed_time: float) -> float:
	var duration: float = float(m.get("duration", 0.0))
	var t: float = elapsed_time - float(m.get("start_delay", 0.0))
	if t < 0.0 or t > duration or duration <= 0.0:
		return 0.0
	var nt: float = t / duration
	var accel_ratio: float = float(m.get("acceleration_ratio", 0.5))
	var peak: float = float(m.get("peak_speed_multiplier", 1.41))
	match int(m.get("curve_type", 0)):
		1:
			return 1.0
		2:
			return 4.0 * nt * nt * nt if nt < 0.5 else 0.5 * pow(2.0 * nt - 2.0, 3.0) + 1.0
		3:
			return nt * nt * nt
		4:
			return pow(nt - 1.0, 3.0) + 1.0
		5:
			if nt < accel_ratio:
				var at: float = nt / accel_ratio
				return at * (2.0 - at) * peak
			var dt: float = (nt - accel_ratio) / (1.0 - accel_ratio)
			return (1.0 - dt * dt * dt) * peak
		6:
			if nt < accel_ratio:
				var at2: float = nt / accel_ratio
				return at2 * at2
			var dt2: float = (nt - accel_ratio) / (1.0 - accel_ratio)
			return 1.0 - (1.0 if dt2 >= 1.0 else 1.0 - pow(2.0, -10.0 * dt2))
	return 0.0


func _throw_step(rt: FighterRuntime, opp: FighterRuntime, _inp: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	match rt.throw_phase:
		"startup":
			if not (FighterState.is_attacking_active(snap) and snap.attack_type == "throw_enter"):
				rt.throw_phase = "none"
				return
			if _throw_boxes_overlap(rt, opp) and FighterState.can_be_thrown(opp.snap):
				_lock_throw(rt, opp)
		"hold":
			var throw_data: Dictionary = rt.json.get_throw_data()
			var hold_physics: int = int(throw_data.get("hold_duration_frames", 30)) * 2
			if frame - rt.throw_hold_start >= hold_physics:
				_release_throw(rt, opp)
				return
			snap.fixed_velocity.x = 0
			var pivot_x: float = float(throw_data.get("pivot_offset_x", 120.0))
			var pivot_y: float = float(throw_data.get("pivot_offset_y", -10.0))
			opp.snap.fixed_position = snap.fixed_position + Vector2i(
				int(pivot_x * SIM_SCALE * snap.facing_direction), int(pivot_y * SIM_SCALE))
			opp.snap.fixed_velocity = Vector2i.ZERO
			opp.snap.sync_global_position()
		"recovery":
			if snap.attack_type != "throw_seq" or not FighterState.is_attacking_active(snap):
				rt.throw_phase = "none"
				opp.snap.is_being_thrown = false


func _lock_throw(rt: FighterRuntime, opp: FighterRuntime) -> void:
	rt.throw_phase = "hold"
	rt.throw_hold_start = frame
	opp.snap.is_being_thrown = true
	opp.snap.is_attacking = false
	opp.snap.is_proximity_blocking = false
	opp.snap.blockstun_frames = 0
	rt.snap.fixed_velocity = Vector2i.ZERO
	rt.snap.is_attacking = true
	rt.snap.attack_type = "throw_seq"
	rt.snap.attack_duration_timer = int(round(rt.json.get_animation_length_seconds("throw_seq") * 120.0))


func _release_throw(rt: FighterRuntime, opp: FighterRuntime) -> void:
	rt.throw_phase = "recovery"
	var throw_data: Dictionary = rt.json.get_throw_data()
	opp.snap.apply_health_damage(float(throw_data.get("throw_damage", 10.0)))
	var total_horizontal: float = float(throw_data.get("throw_knockback_horizontal", 120.0)) \
		+ float(throw_data.get("throw_launch_horizontal_speed", 1000.0))
	opp.snap.fixed_velocity.x = int(total_horizontal * SIM_SCALE * rt.snap.facing_direction)
	opp.snap.fixed_velocity.y = int(float(throw_data.get("throw_launch_vertical_speed", -1000.0)) * SIM_SCALE)
	opp.snap.fixed_position.y = FLOOR_Y - 10000
	opp.snap.hitstun_frames = int(throw_data.get("throw_hitstun_frames", 36)) * 2
	opp.snap.is_knockfly = true
	opp.snap.is_being_thrown = false
	opp.snap.just_thrown = true
	opp.snap.knockfly_gravity = float(throw_data.get("throw_gravity", 6000000.0))
	opp.snap.knockfly_velocity_x = float(opp.snap.fixed_velocity.x)
	opp.snap.start_knockfly_timer(maxf(0.4, float(opp.snap.hitstun_frames) / 120.0))
	opp.snap.sync_global_position()
	events.append({"frame": frame, "seat": rt.snap.seat, "method": "throw_release"})


func _throw_boxes_overlap(a: FighterRuntime, b: FighterRuntime) -> bool:
	# Grab check runs after the combat clock advance in the live shell.
	var raw: Dictionary = a.json.get_box_at_frame(a.anim, "throw_hit",
		int(floor(a.clock.logic_frame - 0.5)))
	var hit: Dictionary = HitSim.make_world_box(a.snap.global_position,
		a.snap.facing_direction, raw.get("position", Vector2.ZERO),
		raw.get("size", Vector2.ZERO), bool(raw.get("active", false)))
	if not HitSim.is_hittable(hit):
		return false
	return HitSim.any_overlap([hit, _world_box(a, "throw_hurt")],
		[_world_box(b, "throw_hit"), _world_box(b, "throw_hurt")])


func _world_box(rt: FighterRuntime, box_name: String) -> Dictionary:
	var logic_frame: int = int(floor(rt.clock.logic_frame))
	var raw: Dictionary = rt.json.get_box_at_frame(rt.anim, box_name, logic_frame)
	return HitSim.make_world_box(rt.snap.global_position, rt.snap.facing_direction,
		raw.get("position", Vector2.ZERO), raw.get("size", Vector2.ZERO),
		bool(raw.get("active", false)))


func _hurt_boxes(rt: FighterRuntime) -> Array:
	var boxes: Array = []
	for box_name in ["hurtbox", "attack_hurtbox"]:
		var box: Dictionary = _world_box(rt, box_name)
		if HitSim.is_hittable(box):
			boxes.append(box)
	return boxes


func _push_velocity_pass() -> void:
	# PushManager velocity application + lock timers, then separation.
	for rt in fighters:
		var snap: PureFighterSnapshot = rt.snap
		if snap.knockback_frames > 0:
			var total: int = maxi(snap.initial_knockback_frames, 1)
			var ratio: float = float(snap.knockback_frames) / float(total)
			snap.fixed_velocity.x = int(-snap.hit_push_velocity * _knockback_multiplier(ratio) * snap.facing_direction)
		if snap.block_knockback_frames > 0:
			var total_b: int = maxi(snap.initial_block_knockback_frames, 1)
			var ratio_b: float = float(snap.block_knockback_frames) / float(total_b)
			snap.fixed_velocity.x = int(-snap.block_push_initial_velocity * _knockback_multiplier(ratio_b) * snap.facing_direction)
		if snap.hit_lock_frames > 0 and FighterState.is_hit_active(snap):
			snap.hit_lock_frames -= 1
		if snap.block_lock_frames > 0:
			snap.block_lock_frames -= 1
			if snap.block_push_frames > 0:
				snap.block_push_frames -= 1
			if snap.block_lock_frames <= 0:
				snap.is_crouch_blocking = false
				snap.block_type = "none"
				snap.block_push_frames = 0
		if snap.knockfly_frames > 0:
			snap.knockfly_frames -= 1
			var duration: int = maxi(snap.knockfly_duration_frames, 1)
			var ratio_k: float = float(snap.knockfly_frames) / float(duration)
			snap.fixed_velocity.x = int(snap.knockfly_velocity_x * pow(ratio_k, 2.0))
			var delta_x: float = abs(snap.global_position.x - snap.prev_position.x)
			snap.knockfly_accumulated_distance += delta_x
			if snap.knockfly_accumulated_distance >= snap.knockfly_max_distance:
				snap.fixed_velocity.x = 0
				snap.knockfly_velocity_x = 0.0
			if snap.knockfly_frames <= 0 and FighterState.is_knockfly_active(snap) \
					and not snap.is_health_depleted():
				snap.fixed_velocity.x = 0
				snap.knockfly_velocity_x = 0.0
				snap.knockfly_accumulated_distance = 0.0


func _separate_pushboxes() -> void:
	var a: FighterRuntime = fighters[0]
	var b: FighterRuntime = fighters[1]
	if _in_throw(a) or _in_throw(b):
		return
	var offset_a: Vector2 = _pushbox_offset(a)
	var offset_b: Vector2 = _pushbox_offset(b)
	PushSim.resolve_pair(a.snap, b.snap, offset_a, offset_b, false, false,
		FLOOR_Y, true, 5.0, ARENA_LEFT, ARENA_RIGHT, 0.6, 0.6, SIM_SCALE)
	var left: FighterRuntime = a if a.snap.fixed_position.x < b.snap.fixed_position.x else b
	var right: FighterRuntime = b if left == a else a
	PushSim.enforce_max_distance(left.snap, right.snap, 5.0, SIM_SCALE)
	for rt in fighters:
		PushSim.clamp_to_arena(rt.snap, ARENA_LEFT, ARENA_RIGHT, SIM_SCALE)
		rt.snap.sync_global_position()


func _in_throw(rt: FighterRuntime) -> bool:
	return (rt.snap.is_being_thrown or FighterState.is_throw_attack_id(rt.snap.attack_type)) \
		and not FighterState.is_knockfly_active(rt.snap)


func _pushbox_offset(rt: FighterRuntime) -> Vector2:
	var defaults: Dictionary = rt.json.data.get("defaults", {}).get("boxes", {}).get("pushbox", {})
	var pos: Array = defaults.get("position", [0, 0])
	return Vector2(float(pos[0]), float(pos[1]))


func _resolve_combat() -> void:
	_resolve_proximity(fighters[0], fighters[1])
	_resolve_proximity(fighters[1], fighters[0])
	_resolve_melee(fighters[0], fighters[1])
	_resolve_melee(fighters[1], fighters[0])
	_resolve_fireballs()


func _resolve_proximity(rt: FighterRuntime, opp: FighterRuntime) -> void:
	var overlapping: bool = HitSim.any_overlap(_hurt_boxes(rt), [_world_box(opp, "proximitybox")])
	if not overlapping:
		for fb in fireballs:
			if fb.owner == rt:
				continue
			if HitSim.any_overlap(_hurt_boxes(rt), [fb.proximity_box()]):
				overlapping = true
				break
	rt.proximity_was_overlapping = overlapping
	rt.snap.is_opponent_proximity = overlapping
	if not overlapping:
		rt.snap.is_proximity_blocking = false


func _resolve_melee(attacker: FighterRuntime, defender: FighterRuntime) -> void:
	if attacker.snap.attack_type in ["throw_enter", "throw_seq"]:
		attacker.melee_was_overlapping = false
		attacker.melee_hit_applied = false
		return
	var hit_box: Dictionary = _world_box(attacker, "hitbox")
	var overlapping: bool = HitSim.is_hittable(hit_box) \
		and HitSim.any_overlap([hit_box], _hurt_boxes(defender))
	var was: bool = attacker.melee_was_overlapping
	attacker.melee_was_overlapping = overlapping
	if not overlapping:
		attacker.melee_hit_applied = false
		return
	if not was or attacker.melee_hit_applied:
		return
	attacker.melee_hit_applied = true
	var normals: Dictionary = attacker.json.get_normal_moves()
	var move: String = attacker.snap.attack_type
	_apply_hit(attacker, defender,
		int(normals.get(move + "_hitstun_frames", 14)),
		int(normals.get(move + "_blockstun_frames", 12)),
		float(normals.get(move + "_damage", 3.0)),
		float(normals.get(move + "_knockback", 60.0)))


func _apply_hit(attacker: FighterRuntime, defender: FighterRuntime,
		hitstun_logic: int, blockstun_logic: int, damage: float, knockback: float,
		projectile: bool = false) -> void:
	var snap: PureFighterSnapshot = defender.snap
	var physics_hitstun: int = hitstun_logic * 2
	var physics_blockstun: int = blockstun_logic * 2
	snap.was_hit_while_crouching = FighterState.is_crouching_active(snap)
	if FighterState.is_attacking_active(snap):
		snap.is_attacking = false
		snap.attack_type = "none"
		snap.attack_duration_timer = 0
	var blocking: bool = (snap.is_holding_back or snap.is_crouch_blocking) and snap.is_on_floor() \
		and not snap.move_set.is_spmove and not snap.is_dashing and not snap.is_backdashing
	if blocking:
		snap.blockstun_frames = physics_blockstun
		snap.block_lock_frames = physics_blockstun
		snap.fixed_velocity = Vector2i.ZERO
		snap.fixed_position.y = FLOOR_Y
		snap.block_push_initial_velocity = _required_knockback_velocity(
			int(knockback * SIM_SCALE), physics_blockstun)
		snap.block_knockback_frames = physics_blockstun
		snap.initial_block_knockback_frames = physics_blockstun
		snap.block_push_frames = physics_blockstun
	else:
		snap.apply_health_damage(damage)
		# Hitstop starts now; hitstun/knockback apply when it ends.
		snap.waiting_for_hit_stop_end = true
		snap.pending_hit_params = {
			"hit_frames": physics_hitstun,
			"velocity": _required_knockback_velocity(int(knockback * SIM_SCALE), physics_hitstun),
		}
		snap.hit_lock_frames = physics_hitstun
		snap.fixed_velocity.y = 0
	hitstop_frames_left = HITSTOP_PHYSICS_FRAMES
	hitstop_exempt = fighters.find(attacker) if projectile else -1
	events.append({"frame": frame, "seat": attacker.snap.seat, "method": "hit",
		"blocked": blocking, "damage": 0.0 if blocking else damage})


func _apply_pending_hits() -> void:
	for rt in fighters:
		var snap: PureFighterSnapshot = rt.snap
		if not snap.waiting_for_hit_stop_end:
			continue
		snap.waiting_for_hit_stop_end = false
		var hit_frames: int = int(snap.pending_hit_params.get("hit_frames", 0))
		snap.hitstun_frames = hit_frames
		snap.hit_lock_frames = hit_frames
		snap.knockback_frames = hit_frames
		snap.initial_knockback_frames = hit_frames
		snap.hit_push_velocity = float(snap.pending_hit_params.get("velocity", 0.0))
		snap.pending_hit_params = {}


static func _knockback_multiplier(remaining_ratio: float) -> float:
	# world.tscn sets PushManager knockback_deceleration_mode = 2
	# (EASE_IN_OUT, strength 1.5).
	if remaining_ratio < 0.5:
		return 0.5 * pow(remaining_ratio * 2.0, 1.5)
	var t: float = (remaining_ratio - 0.5) * 2.0
	return 0.5 + 0.5 * (1.0 - pow(1.0 - t, 1.5))


func _required_knockback_velocity(target_units: int, total_frames: int) -> float:
	if total_frames <= 0:
		return 0.0
	var sum: float = 0.0
	for i in total_frames:
		var ratio: float = float(total_frames - i) / float(total_frames)
		sum += _knockback_multiplier(ratio)
	return float(target_units) * 120.0 / sum


class PureFireball:
	extends RefCounted
	var owner: FighterRuntime
	var x: float
	var y: float
	var direction: float
	var speed: float = 800.0
	var active: bool = true
	var was_overlapping: bool = false
	var damage: float = 7.0
	var hitstun: int = 18
	var blockstun: int = 10
	var knockback: float = 40.0

	func hit_box() -> Dictionary:
		return {"active": active, "center": Vector2(x, y), "size": Vector2(80, 60)}

	func proximity_box() -> Dictionary:
		return {"active": active, "center": Vector2(x, y), "size": Vector2(160, 100)}


func _spawn_fireball(rt: FighterRuntime) -> void:
	var fb := PureFireball.new()
	fb.owner = rt
	fb.direction = rt.snap.facing_direction
	fb.x = rt.snap.global_position.x + 40.0 * fb.direction
	fb.y = rt.snap.global_position.y - 40.0
	var special: Dictionary = rt.json.get_special_move("smd_" + rt.spmove_name)
	if not special.is_empty():
		fb.damage = float(special.get("damage", fb.damage))
		fb.hitstun = int(special.get("hitstun_frames", fb.hitstun))
		fb.blockstun = int(special.get("blockstun_frames", fb.blockstun))
		fb.knockback = float(special.get("knockback", fb.knockback))
		var ps: float = float(special.get("projectile_speed", 0.0))
		if ps > 0.0:
			fb.speed = ps
	fireballs.append(fb)
	events.append({"frame": frame, "seat": rt.snap.seat, "method": "fireball_spawned"})


func _resolve_fireballs() -> void:
	for fb in fireballs:
		if not fb.active:
			continue
		fb.x += fb.speed * fb.direction * DELTA
		var defender: FighterRuntime = fighters[1] if fb.owner == fighters[0] else fighters[0]
		var overlapping: bool = HitSim.any_overlap([fb.hit_box()], _hurt_boxes(defender))
		var was: bool = fb.was_overlapping
		fb.was_overlapping = overlapping
		if overlapping and was:
			fb.active = false
			_apply_hit(fb.owner, defender, fb.hitstun, fb.blockstun, fb.damage, fb.knockback, true)


func _json_clip_for_node(rt: FighterRuntime) -> String:
	match rt.anim:
		"Walk":
			if rt.blend >= 0.5:
				return "move_f"
			if rt.blend <= -0.5:
				return "move_b"
			return "idle"
		"Dash":
			return "dash"
		"Backdash":
			return "backdash"
		"Jump_F":
			return "jump_f"
		"Jump_B":
			return "jump_b"
		"Jump_V":
			return "jump_v"
		_:
			return rt.anim


func _is_special_anim(rt: FighterRuntime) -> bool:
	return rt.anim.begins_with("fireball") or rt.anim in ["dp", "super", "100p", "214k", "623k", "powerkk"]


func _update_anim(rt: FighterRuntime, input: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	var crouch: bool = bool(snap.current_input.get("crouch_pressed", false))
	var target: String = FighterState.animation_for(snap, crouch, snap.is_on_floor(), snap.jump_dir)
	if FighterState.is_landing_active(snap):
		# Landing plays on AnimationPlayer; tree node stays Walk at 0.
		rt.anim = "Walk"
		rt.anim_pos = 0.0
		rt.blend = 0.0
		rt.was_landing = true
		return
	if rt.was_landing:
		rt.was_landing = false
		rt.anim = "Walk"
		rt.anim_pos = 0.0
		return
	if target != rt.anim:
		# Leaving a special/wakeup: tree travel lands one frame
		# after the state flips (trace f303 fireballM, f508 wakeup).
		if target == "Walk" and rt.anim_lag_frames == 0 and \
				(rt.anim == "wakeup" or rt.snap.move_set.active_move_name != "none" or _is_special_anim(rt)):
			rt.anim_lag_frames = 1
			rt.anim_pos = minf(rt.anim_pos + DELTA,
				rt.json.get_animation_length_seconds(_json_clip_for_node(rt)))
			return
		rt.anim_lag_frames = 0
		rt.anim = target
		rt.anim_pos = 0.0
		rt.anim_dir = 1.0
		rt.blend = float(int(snap.current_input.get("input_dir", 0))) * snap.facing_direction if target == "Walk" else 0.0
		return
	if rt.anim == "Walk":
		var new_blend: float = float(int(snap.current_input.get("input_dir", 0))) * snap.facing_direction
		if new_blend != rt.blend:
			if new_blend == 0.0:
				rt.anim_pos = maxf(0.0, rt.anim_pos - 13.0 / 120.0)
			else:
				rt.anim_pos = DELTA
			rt.blend = new_blend
			return
	rt.anim_pos += DELTA * rt.anim_dir
	var clip: String = _json_clip_for_node(rt)
	var length: float = rt.json.get_animation_length_seconds(clip)
	var loop_mode: String = str(rt.json.get_animation(clip).get("loop_mode", "none"))
	if loop_mode == "linear" and length > 0.0 and rt.anim_pos >= length:
		rt.anim_pos -= length
	elif loop_mode == "pingpong" and length > 0.0:
		if rt.anim_pos >= length:
			rt.anim_pos = 2.0 * length - rt.anim_pos
			rt.anim_dir = -1.0
		elif rt.anim_pos <= 0.0:
			rt.anim_pos = -rt.anim_pos
			rt.anim_dir = 1.0
	elif loop_mode == "none" and length > 0.0:
		rt.anim_pos = minf(rt.anim_pos, length)


func snapshot_row() -> Dictionary:
	return {"i": frame, "p1": _fighter_row(fighters[0]), "p2": _fighter_row(fighters[1])}


func _fighter_row(rt: FighterRuntime) -> Dictionary:
	var hit: Dictionary = _world_box(rt, "hitbox")
	var hurt: Dictionary = _world_box(rt, "hurtbox")
	# Recorder reads CollisionShape2D global position: box centre as
	# driven from JSON (position offset, facing-flipped), active =
	# not disabled, regardless of shape size.
	var hit_raw: Dictionary = rt.json.get_box_at_frame(rt.anim, "hitbox", int(floor(rt.clock.logic_frame)))
	var hurt_raw: Dictionary = rt.json.get_box_at_frame(rt.anim, "hurtbox", int(floor(rt.clock.logic_frame)))
	return {
		"x": float(rt.snap.fixed_position.x) / SIM_SCALE,
		"y": float(rt.snap.fixed_position.y) / SIM_SCALE,
		"state": FighterState.state_name(FighterState.resolve(rt.snap)),
		"hp": rt.snap.current_health,
		"hitbox_active": bool(hit_raw.get("active", false)),
		"hitbox_x": float(hit.center.x),
		"hitbox_y": float(hit.center.y),
		"hurtbox_active": bool(hurt_raw.get("active", false)),
		"hurtbox_x": float(hurt.center.x),
		"hurtbox_y": float(hurt.center.y),
		"anim": rt.anim,
		"anim_pos": rt.anim_pos,
	}
