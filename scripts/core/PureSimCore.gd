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
## dash, crouching normals, air attacks and super (live-shell switch
## step 2), including super's opening freeze as a frame profile.
## AI-compat A3: every special move (powerkk/spnk/hdk/dp variants/
## 100p/214K/623K/fireball variants/AI direct variants) runs through
## the same generic start/step/stop as super, from the JSON smd_
## data; before this only super+fireball were modelled and drive
## write-back fought the live shell on every other special.

const FLOOR_Y: int = 550000
const GRAVITY: int = 7400000
const SIM_SCALE: float = 1000.0
const DELTA: float = 1.0 / 120.0
const HITSTOP_PHYSICS_FRAMES: int = 19 # remaining after the hit frame itself (20 frozen samples total)
# Super freeze (MoveSet.freeze_game): Engine.time_scale = 0 for
# super_freeze_time (0.3 s), then a tween ramps it back to 1.0 over
# 0.1 s. At 120 physics FPS that is 36 frozen frames plus a 12-frame
# ramp; frame timers keep counting throughout, only delta-scaled
# integration slows. Measured against the live shell in test_60.
const FREEZE_FRAMES: int = 36
const FREEZE_RAMP_FRAMES: int = 12
const ARENA_LEFT: float = 0.0
const ARENA_RIGHT: float = 1600.0


class PureWorld:
	extends RefCounted
	const FLOOR_Y: int = 550000
	const GRAVITY: int = 7400000
	const SIMULATION_SCALE: int = 1000


class PureActiveMove:
	## MoveSet.MoveData stand-in carrying the JSON special-move fields
	## the shared handlers read (gravity, caster jump).
	extends RefCounted
	var name: String = ""
	var gravity: float = 0.0
	var jump_speed: float = 0.0
	var jump_delay: float = 0.0
	var caster_jump_enabled: bool = false
	var penetrable: bool = false

	func is_caster_airborne_move() -> bool:
		return caster_jump_enabled or jump_speed != 0.0


class PureMoveState:
	extends RefCounted
	var active_move: RefCounted = null
	var has_jumped: bool = false
	var timer: int = 0
	var jump_timer: int = 0
	var total_duration: float = 0.0
	var initial_speed: float = 0.0


class PureMoveSet:
	extends RefCounted
	var is_spmove: bool = false
	var is_special_moving: bool = false
	var active_move_name: String = "none"
	var current_move_state: RefCounted = PureMoveState.new()

	func get_active_move_name() -> String:
		return active_move_name

	## LandingHandler ends an airborne-extended special on touchdown
	## through this call, exactly as it does on the live MoveSet.
	## Velocity/facing cleanup stays in PureSimCore._stop_special,
	## which notices is_spmove cleared while a super was running.
	func stop_special_move() -> void:
		is_spmove = false
		is_special_moving = false
		active_move_name = "none"
		current_move_state.active_move = null
		current_move_state.timer = 0
		current_move_state.jump_timer = 0
		current_move_state.has_jumped = false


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
	var spmove_data: Dictionary = {}
	var spmove_jump_timer: int = 0
	var spmove_has_jumped: bool = false
	var spmove_initial_speed: float = 0.0
	var throw_phase: String = "none"
	var throw_hold_start: int = -1
	var throw_start_frame: int = -1
	var handlers: Dictionary = {}
	var melee_was_overlapping: bool = false
	var melee_hit_applied: bool = false
	var proximity_was_overlapping: bool = false
	var attack_movement: Dictionary = {}
	var attack_movement_elapsed: int = 0
	var was_landing: bool = false
	var anim_dir: float = 1.0
	var anim_lag_frames: int = 0
	var crouch_entry_frames: int = 0


var fighters: Array = []
var frame: int = 0
## Hitstop length remaining after the hit frame. Live shell
## syncs this from HitStopController (world.tscn: 20 physics
## frames total) so editor tuning reaches the pure core (A2:
## test_38 sets 60); standalone default matches the scene.
var hitstop_physics_frames: int = HITSTOP_PHYSICS_FRAMES
var hitstop_frames_left: int = 0
var hitstop_exempt: int = -1
var fireballs: Array = []
var events: Array = []
var _world: PureWorld = PureWorld.new()
var _buffered_inputs: Array = [{}, {}]
var _freeze_frame: int = -1 # -1 inactive; else frames since freeze start
var _time_scale: float = 1.0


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


## Super-freeze profile for this frame. The freeze starts during the
## super's start frame (after Movement already integrated), so the
## first scaled frame is the next step.
func _advance_freeze() -> void:
	if _freeze_frame < 0:
		_time_scale = 1.0
		return
	_freeze_frame += 1
	if _freeze_frame <= FREEZE_FRAMES:
		_time_scale = 0.0
	elif _freeze_frame <= FREEZE_FRAMES + FREEZE_RAMP_FRAMES:
		_time_scale = float(_freeze_frame - FREEZE_FRAMES) \
			/ float(FREEZE_RAMP_FRAMES)
	else:
		_freeze_frame = -1
		_time_scale = 1.0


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
	_advance_freeze()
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

	# PushManager captures frame-start x before movement so its
	# late pass can undo a same-frame air tunnel (test_52).
	var frame_start_x: Array = [fighters[0].snap.fixed_position.x,
		fighters[1].snap.fixed_position.x]
	_push_velocity_pass()
	for i in 2:
		_step_fighter(fighters[i], fighters[1 - i], _merge_buffered(i, inputs[i]))
	_separate_pushboxes(frame_start_x)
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
	# Mirror the running special into the move set the shared
	# handlers read (landing/gravity), as of the end of last frame's
	# process_move — the same values the live handlers see.
	if rt.spmove_name != "" and snap.move_set.is_spmove:
		snap.move_set.current_move_state.timer = rt.spmove_timer
		snap.move_set.current_move_state.has_jumped = rt.spmove_has_jumped
		snap.move_set.current_move_state.jump_timer = rt.spmove_jump_timer
	var special_moving: bool = snap.move_set.is_spmove
	rt.handlers.timer.handle_timers(DELTA * _time_scale)
	rt.handlers.blocking.handle_blocking(input_dir, special_moving)
	rt.handlers.landing.handle_landing(inp, FLOOR_Y, DELTA * _time_scale)
	# Movement AI direct-dash branch: AI cannot double-tap, so
	# dash_pressed/backdash_pressed trigger directly (test_35).
	# Missing here, default drive write-back cleared every AI
	# backdash the live shell started (A2).
	var has_dash_pressed: bool = snap.is_ai_controlled \
		and bool(inp.get("dash_pressed", false))
	var has_backdash_pressed: bool = snap.is_ai_controlled \
		and bool(inp.get("backdash_pressed", false))
	if (has_dash_pressed or has_backdash_pressed) \
			and FighterState.can_dash(snap, special_moving):
		MovementSim.try_ai_dash(snap, input_dir, SIM_SCALE,
			special_moving, has_dash_pressed, has_backdash_pressed)
	else:
		rt.handlers.dash.handle_dash(input_dir, SIM_SCALE, special_moving)
	rt.handlers.walk.handle_walk(input_dir, SIM_SCALE, special_moving)
	rt.handlers.jump.handle_jump(bool(inp.get("jump_pressed", false)), input_dir, SIM_SCALE, FLOOR_Y, special_moving)
	rt.handlers.knockfly.handle_knockfly_layground(DELTA * _time_scale, FLOOR_Y)
	rt.handlers.gravity.handle_gravity(DELTA * _time_scale, snap.move_set)
	_attack_movement_step(rt)
	MovementSim.integrate(snap, DELTA * _time_scale)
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
	if rt.spmove_name != "":
		_special_step(rt)
		return
	if rt.snap.move_set.is_spmove:
		# Never leave is_spmove stuck on: an unresolved clip
		# (timer 0 at start) would freeze the fighter forever
		# under drive. A2 found this via generic "fireball".
		rt.snap.move_set.is_spmove = false
		rt.snap.move_set.active_move_name = "none"


## MoveSet.process_move for any special, in live order: caster-jump
## timer, hit interruption, acceleration curve, the extra x
## integration process_move performs on top of Movement's, timer,
## airborne deferral. Runs at the player tail, after Movement
## integrated. (Was super-only until A3.)
func _special_step(rt: FighterRuntime) -> void:
	var snap: PureFighterSnapshot = rt.snap
	if not snap.move_set.is_spmove:
		# LandingHandler already ended it on touchdown this frame.
		_stop_special(rt)
		return
	var data: Dictionary = rt.spmove_data
	# _process_jump runs only for caster-airborne moves in live
	# (caster_jump_enabled or jump_speed != 0); jump_delay is logic
	# frames, converted x2 at start.
	var active: RefCounted = snap.move_set.current_move_state.active_move
	var caster_airborne: bool = active != null and active.is_caster_airborne_move()
	if caster_airborne and not rt.spmove_has_jumped:
		rt.spmove_jump_timer -= 1
		if rt.spmove_jump_timer <= 0:
			snap.fixed_velocity.y = int(active.jump_speed * SIM_SCALE)
			snap.fixed_position.y = FLOOR_Y - 1
			snap.is_jumping = true
			snap.just_jumped = true
			rt.spmove_has_jumped = true
			snap.sync_global_position()
	if FighterState.is_hit_active(snap) or FighterState.is_knockfly_active(snap):
		_stop_special(rt)
		return
	# Acceleration curve ("none" keeps the start velocity).
	var curve: String = _curve_name(data)
	var total: float = float(snap.move_set.current_move_state.total_duration)
	if curve != "none" and total > 0.0:
		var elapsed_ratio: float = (total - float(rt.spmove_timer)) / total
		match curve:
			"accelerate":
				snap.fixed_velocity.x = int(rt.spmove_initial_speed * elapsed_ratio * elapsed_ratio)
			"decelerate":
				var remaining: float = float(rt.spmove_timer) / total
				snap.fixed_velocity.x = int(rt.spmove_initial_speed * remaining * remaining)
			"three_phase":
				snap.fixed_velocity.x = _three_phase_velocity(rt, data, elapsed_ratio)
	snap.fixed_position.x += int(float(snap.fixed_velocity.x) * DELTA * _time_scale)
	snap.sync_global_position()
	rt.spmove_timer -= 1
	if rt.spmove_timer <= 0:
		# Caster-airborne move still in the air: hold the special
		# state until landing (MoveSet._should_defer_stop_while_airborne).
		if rt.spmove_has_jumped and not snap.is_on_floor():
			rt.spmove_timer = 1
		else:
			_stop_special(rt)


## JSON smd_ acceleration_curve is an int enum in most entries and
## a string in a few (super/dp); live _smd_to_move_data maps the
## enum through the same table.
static func _curve_name(data: Dictionary) -> String:
	var raw: Variant = data.get("acceleration_curve", "none")
	if raw is String:
		return raw
	const CURVE_NAMES: Array = ["none", "accelerate", "decelerate", "three_phase"]
	return CURVE_NAMES[clampi(int(raw), 0, CURVE_NAMES.size() - 1)]


static func _three_phase_velocity(rt: FighterRuntime, data: Dictionary,
		elapsed_ratio: float) -> int:
	var stat_end: float = float(data.get("stationary_ratio", 0.0))
	var accel_end: float = stat_end + float(data.get("acceleration_ratio", 0.0))
	var decel_end: float = accel_end + float(data.get("deceleration_ratio", 0.0))
	if elapsed_ratio < stat_end:
		return 0
	if elapsed_ratio < accel_end:
		var progress: float = (elapsed_ratio - stat_end) \
			/ maxf(float(data.get("acceleration_ratio", 0.0)), 0.001)
		var remaining: float = 1.0 - progress
		return int(rt.spmove_initial_speed * (1.0 + remaining * remaining) * 3.5)
	if elapsed_ratio < decel_end:
		var progress2: float = (elapsed_ratio - accel_end) \
			/ maxf(float(data.get("deceleration_ratio", 0.0)), 0.001)
		var remaining2: float = 1.0 - progress2
		return int(rt.spmove_initial_speed * remaining2 * remaining2 * 2.0)
	return 0


## MoveSet.stop_special_move, minus display/AI hooks.
func _stop_special(rt: FighterRuntime) -> void:
	var snap: PureFighterSnapshot = rt.snap
	var ended_name: String = rt.spmove_name
	snap.move_set.is_spmove = false
	snap.move_set.is_special_moving = false
	snap.is_special_moving = false
	snap.move_set.active_move_name = "none"
	snap.move_set.current_move_state.active_move = null
	snap.is_facing_locked = false
	if rt.spmove_has_jumped:
		if snap.is_on_floor():
			snap.is_jumping = false
			snap.neutral_timer = 0
			snap.pending_dash_dir = 0
			snap.last_input_dir = 0
			snap.landing_facing_lock = false
		else:
			snap.is_jumping = true
	elif not FighterState.is_knockfly_active(snap):
		snap.fixed_velocity = Vector2i.ZERO
	rt.spmove_name = ""
	rt.spmove_data = {}
	rt.spmove_timer = 0
	rt.spmove_jump_timer = 0
	rt.spmove_has_jumped = false
	rt.spmove_initial_speed = 0.0
	events.append({"frame": frame, "seat": snap.seat,
		"method": "super_end" if ended_name == "super" else "special_end",
		"move": ended_name})


## MoveSet._start_special(move_name) from the JSON smd_ data,
## including super's opening freeze profile (see FREEZE_FRAMES).
## Returns false when the character has no such special (live
## _start_special push_errors and does nothing), so input routing
## can fall through exactly like live.
## External special entry (B1 slice 4): direct MoveSet.start_*
## calls (tests) and TouchControls quick-skill buttons bypass
## input routing; under pure drive they must start the special
## in pure too, or write-back mirror would clear the live
## special next frame. Guards mirror MoveSet._start_special
## (attacking / already in a special / dash commitment), since
## TouchControls now routes here directly without the live
## shell running first; character requirement is checked in
## _start_special from the JSON data.
func start_special_external(seat_index: int, move_name: String) -> bool:
	if seat_index < 0 or seat_index > 1:
		return false
	var rt: FighterRuntime = fighters[seat_index]
	if FighterState.is_attacking_active(rt.snap) or rt.snap.move_set.is_spmove:
		return false
	if FighterState.is_dashing_active(rt.snap) \
			or FighterState.is_backdashing_active(rt.snap):
		return false
	if move_name.begins_with("fireball"):
		for fb in fireballs:
			if fb.active and fb.owner == rt:
				return false
	return _start_special(rt, move_name)

func _start_special(rt: FighterRuntime, move_name: String) -> bool:
	var snap: PureFighterSnapshot = rt.snap
	if move_name.begins_with("fireball") \
			and _clip_physics_frames(rt, move_name) <= 0:
		# Live input resolves to generic "fireball" while DAV
		# only has fireballL/M/H clips; MoveSet.start_fireball
		# picks a variant (default strength M) the same way.
		# Resolving here matters beyond the timer: animation,
		# JSON events (_spawn_fireball) and smd_ data all key
		# off the variant name. Unresolved, the timer is 0,
		# is_spmove never clears and no projectile spawns —
		# hidden while drive was opt-in, fatal as default (A2).
		for candidate in ["fireballM", "fireballL", "fireballH", "fireball"]:
			if _clip_physics_frames(rt, candidate) > 0:
				move_name = candidate
				break
	var data: Dictionary = rt.json.get_special_move("smd_" + move_name)
	if data.is_empty() and _clip_physics_frames(rt, move_name) <= 0:
		return false
	var requirement: String = str(data.get("character_requirement", "*"))
	if requirement != "*" and requirement != snap.character_id:
		return false
	var duration_physics: int = int(data.get("duration_frames", 0)) * 2
	if duration_physics == 0:
		duration_physics = _clip_physics_frames(rt, move_name)
	if duration_physics <= 0:
		return false
	snap.move_set.is_spmove = true
	snap.move_set.is_special_moving = true
	snap.is_special_moving = true
	snap.move_set.active_move_name = move_name
	var active := PureActiveMove.new()
	active.name = move_name
	# caster_jump_gravity wins when set, else the gravity field.
	# (Legacy jump_delay_frames/jump_speed were migrated into the
	# caster_* fields in slice 2; JSON is the single source.)
	var caster_gravity: float = float(data.get("caster_jump_gravity", 0.0))
	active.gravity = caster_gravity if caster_gravity > 0.0 \
		else float(data.get("gravity", 0.0))
	active.jump_speed = float(data.get("caster_jump_vertical_speed", 0.0))
	active.jump_delay = float(data.get("caster_jump_delay_frames", 0))
	active.caster_jump_enabled = bool(data.get("caster_jump_enabled", false))
	active.penetrable = bool(data.get("penetrable", false))
	snap.move_set.current_move_state.active_move = active
	snap.move_set.current_move_state.total_duration = float(duration_physics)
	snap.is_facing_locked = true
	snap.is_attacking = false
	# MoveSet._start_special writes parent.attack_type = move_name;
	# the player tail clears it next frame (see _attack_step).
	snap.attack_type = move_name
	rt.cancel_open = false
	rt.spmove_name = move_name
	rt.spmove_data = data
	rt.spmove_timer = duration_physics
	rt.spmove_jump_timer = int(active.jump_delay) * 2
	rt.spmove_has_jumped = false
	var move_distance: float = float(data.get("move_distance", 0.0))
	if move_distance > 0.0:
		var base_speed: float = move_distance \
			/ maxf(float(duration_physics) / 120.0, 0.001) \
			* SIM_SCALE * snap.facing_direction
		rt.spmove_initial_speed = base_speed
		match _curve_name(data):
			"accelerate", "three_phase":
				snap.fixed_velocity.x = 0
			_:
				snap.fixed_velocity.x = int(base_speed)
	else:
		snap.fixed_velocity = Vector2i.ZERO
		rt.spmove_initial_speed = 0.0
	# Fireball cancel must not re-arm melee: the normal that
	# cancelled already applied its hit and the boxes are still
	# overlapping (golden trace f190; old _start_spmove did not
	# reset this, _start_super did).
	if not move_name.begins_with("fireball"):
		rt.melee_hit_applied = false
	if bool(data.get("is_freeze", false)):
		_freeze_frame = 0
	events.append({"frame": frame, "seat": snap.seat,
		"method": "super_start" if move_name == "super" else "special_start",
		"move": move_name})
	return true


## MoveSet._handle_input routing, in live order: AI direct variant,
## super, dp, 623K, 214K, spm2 fireball, fireball variants, 100p,
## spm1/spm3 per-character shortcuts. Returns the move name to
## start, or "" for none. Guards (attacking/dash/hit/knockfly/on
## floor) live in _attack_step, mirroring process_move.
func _special_input_name(rt: FighterRuntime, inp: Dictionary) -> String:
	var character_id: String = rt.snap.character_id
	var ai_variant: String = str(inp.get("ai_special_variant", ""))
	if ai_variant != "":
		if ai_variant.begins_with("fireball") or ai_variant.begins_with("dp") \
				or ai_variant in ["powerkk", "spnk", "hdk", "214K", "623K"]:
			return ai_variant
		if ai_variant == "100p" and character_id == "DAV":
			return "100p"
		return ""
	if bool(inp.get("super_pressed", false)):
		return "super"
	if bool(inp.get("dp_pressed", false)) \
			or (character_id == "DAV" and bool(inp.get("spm3_pressed", false))):
		# start_dp picks by buffered punch strength; the input
		# dict's punch flags are the same evidence live reads.
		var strength: String = "M"
		if bool(inp.get("st_hp_pressed", false)):
			strength = "H"
		elif bool(inp.get("st_lp_pressed", false)) \
				and not bool(inp.get("st_mp_pressed", false)):
			strength = "L"
		for candidate in ["dp" + strength, "dpM", "dpH", "dpL", "dp"]:
			if _clip_physics_frames(rt, candidate) > 0 \
					or not rt.json.get_special_move("smd_" + candidate).is_empty():
				return candidate
		return ""
	if bool(inp.get("sp623k_pressed", false)):
		return "623K"
	if bool(inp.get("sp214k_pressed", false)):
		return "214K"
	if bool(inp.get("spm2_pressed", false)):
		return "fireball"
	for variant in ["fireballL", "fireballM", "fireballH"]:
		if bool(inp.get(variant + "_pressed", false)):
			return variant
	if bool(inp.get("100p_pressed", false)) and character_id == "DAV":
		return "100p"
	if bool(inp.get("spm1_pressed", false)):
		match character_id:
			"DAV":
				return "powerkk"
			"DEN":
				return "spnk"
			"WOO", "FIREN": # TODO(Firen): placeholder specials cloned from WOO
				return "214K"
	if bool(inp.get("spm3_pressed", false)):
		match character_id:
			"DEN":
				return "hdk"
			"WOO", "FIREN": # TODO(Firen): placeholder specials cloned from WOO
				return "623K"
	return ""


func _attack_step(rt: FighterRuntime, opp: FighterRuntime, inp: Dictionary) -> void:
	var snap: PureFighterSnapshot = rt.snap
	if snap.move_set.is_spmove:
		# Player._physics_process tail: while a special runs, the
		# normal-attack flags stay cleared. This is what makes the
		# attack_type = move_name written by _start_special visible
		# for exactly one frame (the start frame) in live play.
		snap.is_attacking = false
		snap.attack_type = "none"
		return
	# Special move start (cancel or neutral), routed like live
	# MoveSet._handle_input. Guards mirror process_move (on
	# floor, dash commitment) and _start_special (not attacking,
	# not dashing); landing lock is bypassed.
	var special_name: String = _special_input_name(rt, inp)
	if special_name != "" \
			and (not FighterState.is_attacking_active(snap) or rt.cancel_open) \
			and snap.is_on_floor() \
			and not FighterState.is_dashing_active(snap) \
			and not FighterState.is_backdashing_active(snap) \
			and not FighterState.is_hit_active(snap) \
			and not FighterState.is_knockfly_active(snap):
		if _start_special(rt, special_name):
			return
	# AttackExecutor: throw does not come out while crouching.
	if bool(inp.get("throw_pressed", false)) and not snap.is_crouching \
			and not FighterState.is_attacking_active(snap):
		if FighterState.can_initiate_throw(snap):
			snap.is_attacking = true
			snap.attack_type = "throw_enter"
			snap.attack_duration_timer = _clip_physics_frames(rt, "throw_enter")
			if snap.attack_duration_timer <= 0:
				# WOO has no throw_enter clip yet (E2 finding):
				# default to DAV/DEN timing so startup can end.
				snap.attack_duration_timer = 60
			snap.fixed_velocity.x = 0
			rt.throw_phase = "startup"
			rt.throw_start_frame = frame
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
				# Mutual throw (E2): live ThrowHandler design is
				# throw escape when both are in startup — neither
				# grabs, both reset with corner-push knockback.
				# Without this both seats ping-pong re-locking and
				# stick in THROWING forever (E1 WOO mirror).
				if opp.throw_phase == "startup":
					_throw_escape(rt, opp)
				else:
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


func _throw_escape(rt: FighterRuntime, opp: FighterRuntime) -> void:
	for fighter in [rt, opp]:
		var data: Dictionary = fighter.json.get_throw_data()
		var escape_frames: int = int(data.get("throw_escape_knockback_frames", 20))
		var escape_distance: float = float(data.get("throw_escape_knockback_distance", 50.0))
		fighter.throw_phase = "none"
		fighter.snap.is_attacking = false
		fighter.snap.attack_type = "none"
		fighter.snap.attack_duration_timer = 0
		fighter.snap.is_being_thrown = false
		fighter.snap.corner_push_velocity = _required_knockback_velocity(
			int(escape_distance * SIM_SCALE), escape_frames)
		fighter.snap.corner_push_frames = escape_frames
		fighter.snap.initial_corner_push_frames = escape_frames
	events.append({"frame": frame, "seat": rt.snap.seat,
		"method": "throw_escape"})


func _lock_throw(rt: FighterRuntime, opp: FighterRuntime) -> void:
	rt.throw_phase = "hold"
	rt.throw_hold_start = frame
	opp.throw_phase = "none"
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
	if a.json.get_animation("throw_enter").is_empty():
		# Missing throw clip (WOO): mirror DAV/DEN throw_hit
		# (logic 3-6 active, pos 50,0 size 100x300) by elapsed
		# startup frames so the grab can still resolve/escape.
		var elapsed: int = frame - a.throw_start_frame
		if a.throw_phase == "startup" and elapsed >= 6 and elapsed <= 12:
			raw = {"position": Vector2(50, 0), "size": Vector2(100, 300),
				"active": true}
	var hit: Dictionary = HitSim.make_world_box(a.snap.global_position,
		a.snap.facing_direction, raw.get("position", Vector2.ZERO),
		raw.get("size", Vector2.ZERO), bool(raw.get("active", false)))
	if not HitSim.is_hittable(hit):
		return false
	var opp_boxes: Array = [_world_box(b, "throw_hit"),
		_world_box(b, "throw_hurt")]
	if not HitSim.is_hittable(opp_boxes[0]) \
			and not HitSim.is_hittable(opp_boxes[1]):
		# Missing throw clips (WOO): body-sized hurt fallback.
		opp_boxes = [HitSim.make_world_box(b.snap.global_position,
			b.snap.facing_direction, Vector2.ZERO,
			Vector2(100, 300), true)]
	return HitSim.any_overlap([hit, _world_box(a, "throw_hurt")],
		opp_boxes)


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
		# Air reset owns horizontal velocity; PushManager zeroes the
		# push timers instead of rewriting velocity (B1 slice 5).
		if FighterState.is_air_reset_active(snap):
			snap.knockback_frames = 0
			snap.hit_push_velocity = 0.0
			snap.block_knockback_frames = 0
			snap.corner_push_frames = 0
			continue
		if snap.knockback_frames > 0:
			var total: int = maxi(snap.initial_knockback_frames, 1)
			var ratio: float = float(snap.knockback_frames) / float(total)
			snap.fixed_velocity.x = int(-snap.hit_push_velocity * _knockback_multiplier(ratio) * snap.facing_direction)
		if snap.block_knockback_frames > 0:
			var total_b: int = maxi(snap.initial_block_knockback_frames, 1)
			var ratio_b: float = float(snap.block_knockback_frames) / float(total_b)
			snap.fixed_velocity.x = int(-snap.block_push_initial_velocity * _knockback_multiplier(ratio_b) * snap.facing_direction)
		if snap.corner_push_frames > 0:
			# Corner pushback (B1 slice 5): booked in _apply_hit when
			# the defender is cornered; same curve/order as live
			# PushManager (after block knockback, before knockfly).
			var total_c: int = maxi(snap.initial_corner_push_frames, 1)
			var ratio_c: float = float(snap.corner_push_frames) / float(total_c)
			snap.fixed_velocity.x = int(-snap.corner_push_velocity * _knockback_multiplier(ratio_c) * snap.facing_direction)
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


func _separate_pushboxes(frame_start_x: Array = []) -> void:
	var a: FighterRuntime = fighters[0]
	var b: FighterRuntime = fighters[1]
	if _in_throw(a) or _in_throw(b):
		return
	# Penetrable specials (DAV dp/fireball) and skip_pushbox pass
	# through, mirroring PushManager's per-pair skip (B1 slice 5).
	# skip_pushbox is never set true live today; kept for parity.
	if _push_penetrable(a) or _push_penetrable(b) \
			or a.snap.skip_pushbox or b.snap.skip_pushbox:
		for rt in fighters:
			PushSim.clamp_to_arena(rt.snap, ARENA_LEFT, ARENA_RIGHT, SIM_SCALE)
			rt.snap.sync_global_position()
		return
	var offset_a: Vector2 = _pushbox_offset(a)
	var offset_b: Vector2 = _pushbox_offset(b)
	# Mirror PushManager.resolve_pushboxes_after_move: if the
	# fighters crossed this frame while pushboxes still overlapped
	# on Y, restore the previous order before separating. Without
	# it, resolve_pair's normal flips and pushes them further
	# through each other (A2, test_52).
	var restored: bool = false
	if frame_start_x.size() == 2:
		restored = PushSim.restore_if_tunneled(a.snap, b.snap,
			int(frame_start_x[0]), int(frame_start_x[1]),
			offset_a, offset_b, _spmove_jumped(a), _spmove_jumped(b),
			FLOOR_Y, true, 5.0, ARENA_LEFT, ARENA_RIGHT, 0.6, 0.6, SIM_SCALE)
	if not restored:
		PushSim.resolve_pair(a.snap, b.snap, offset_a, offset_b,
			_spmove_jumped(a), _spmove_jumped(b),
			FLOOR_Y, true, 5.0, ARENA_LEFT, ARENA_RIGHT, 0.6, 0.6, SIM_SCALE)
	var left: FighterRuntime = a if a.snap.fixed_position.x < b.snap.fixed_position.x else b
	var right: FighterRuntime = b if left == a else a
	PushSim.enforce_max_distance(left.snap, right.snap, 5.0, SIM_SCALE)
	for rt in fighters:
		PushSim.clamp_to_arena(rt.snap, ARENA_LEFT, ARENA_RIGHT, SIM_SCALE)
		rt.snap.sync_global_position()


func _push_penetrable(rt: FighterRuntime) -> bool:
	var active: RefCounted = rt.snap.move_set.current_move_state.active_move
	return rt.snap.move_set.is_spmove and active != null and active.penetrable


func _spmove_jumped(rt: FighterRuntime) -> bool:
	return rt.snap.move_set.is_spmove and rt.spmove_has_jumped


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
	# Live HitCombat publishes last frame's overlap from idle;
	# entry still lands on the same physics frame pure does
	# (attack start offsets the lag), but exit lands one frame
	# later. Measured in test_60 proximity segment: entry exact,
	# pure exit one frame early, walk-back resumed a frame early
	# (2px persistent offset). Delay only the falling edge:
	# publish current-or-previous overlap.
	var published: bool = overlapping or rt.proximity_was_overlapping
	rt.proximity_was_overlapping = overlapping
	rt.snap.is_opponent_proximity = published
	if not published:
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
	var contact: Vector2 = HitSim.first_overlap_contact([hit_box],
		_hurt_boxes(defender))
	if attacker.spmove_name != "" \
			and not attacker.spmove_name.begins_with("fireball"):
		# Special hitbox windows come from the clip; stats from
		# the JSON smd_ data (live HitResponseHandler reads the
		# same MoveData). melee_hit_applied resets whenever the
		# boxes separate, as with normals.
		var data: Dictionary = attacker.spmove_data
		_apply_hit(attacker, defender,
			int(data.get("hitstun_frames", 18)),
			int(data.get("blockstun_frames", 10)),
			float(data.get("damage", 0.0)),
			float(data.get("knockback", 0.0)), false,
			bool(data.get("penetrable", false)), contact)
		return
	var normals: Dictionary = attacker.json.get_normal_moves()
	var move: String = attacker.snap.attack_type
	_apply_hit(attacker, defender,
		int(normals.get(move + "_hitstun_frames", 14)),
		int(normals.get(move + "_blockstun_frames", 12)),
		float(normals.get(move + "_damage", 3.0)),
		float(normals.get(move + "_knockback", 60.0)), false, false,
		contact)


func _apply_hit(attacker: FighterRuntime, defender: FighterRuntime,
		hitstun_logic: int, blockstun_logic: int, damage: float, knockback: float,
		projectile: bool = false, penetrable: bool = false,
		contact: Vector2 = Vector2.ZERO) -> void:
	var snap: PureFighterSnapshot = defender.snap
	# Combo continuation is judged on the pre-hit stun state, exactly
	# like the live handlers captured it before take_hit (B1 slice 6:
	# the hit event below is what the shell replays feedback from).
	var was_in_stun: bool = FighterState.is_combo_stunned(snap)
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
		# Air reset (B1 slice 6): live take_hit applied it via
		# AirReset and write-back then overwrote the timer with
		# pure 0, so under drive an airborne light/medium hit
		# never reset (test_44). Model it here with the same
		# AirReset rule the shell used; knockfly itself (damage
		# > 10 / KO / force-knockfly specials, whose flag is not
		# in the JSON smd_ data) stays unmodelled as before.
		var should_knockfly: bool = damage > 10.0 \
			or snap.is_health_depleted()
		var air_reset: bool = AirReset.should_air_reset(snap,
			should_knockfly)
		# Hitstop starts now; knockback applies when it ends.
		# Hitstun is booked immediately like the live shell (which
		# sets hitstun_frames on hit and freezes it through
		# hitstop); _apply_pending_hits re-books the same value.
		# Air reset owns velocity, so no knockback is pending.
		snap.hitstun_frames = physics_hitstun
		snap.waiting_for_hit_stop_end = true
		snap.pending_hit_params = {
			"hit_frames": physics_hitstun,
			"velocity": 0.0 if air_reset else _required_knockback_velocity(int(knockback * SIM_SCALE), physics_hitstun),
			"air_reset": air_reset,
		}
		snap.hit_lock_frames = physics_hitstun
		if air_reset:
			snap.jump_delay_timer = 0
			AirReset.apply(snap, physics_hitstun,
				snap.get_facing_multiplier())
			defender.spmove_name = ""
			defender.spmove_data = {}
		else:
			snap.fixed_velocity.y = 0
	# Corner pushback (B1 slice 5): live HitResponseHandler books
	# it on the attacker when the defender is cornered (melee
	# only, not penetrable, not projectile — fireball.gd has no
	# corner path). Distance is the move knockback, else the
	# 250px corner_push_distance default; duration is the stun.
	if not projectile and not penetrable and PushSim.is_at_corner(
			snap.fixed_position.x, snap.colbox_half_width, 5.0,
			ARENA_LEFT, ARENA_RIGHT, SIM_SCALE):
		var push_frames: int = physics_blockstun if blocking else physics_hitstun
		var push_distance: float = knockback if knockback > 0.0 else 250.0
		attacker.snap.corner_push_velocity = _required_knockback_velocity(
			int(push_distance * SIM_SCALE), push_frames)
		attacker.snap.corner_push_frames = push_frames
		attacker.snap.initial_corner_push_frames = push_frames
	hitstop_frames_left = hitstop_physics_frames
	hitstop_exempt = fighters.find(attacker) if projectile else -1
	events.append({"frame": frame, "seat": attacker.snap.seat, "method": "hit",
		"blocked": blocking, "damage": 0.0 if blocking else damage,
		"move_damage": damage,
		"stun_logic": blockstun_logic if blocking else hitstun_logic,
		"was_in_stun": was_in_stun, "projectile": projectile,
		"contact": contact, "attack_type": attacker.snap.attack_type,
		"spmove_name": attacker.spmove_name})


func _apply_pending_hits() -> void:
	for rt in fighters:
		var snap: PureFighterSnapshot = rt.snap
		if not snap.waiting_for_hit_stop_end:
			continue
		snap.waiting_for_hit_stop_end = false
		var hit_frames: int = int(snap.pending_hit_params.get("hit_frames", 0))
		snap.hitstun_frames = hit_frames
		snap.hit_lock_frames = hit_frames
		if bool(snap.pending_hit_params.get("air_reset", false)):
			# Air reset trajectory owns velocity; booking knockback
			# here would overwrite the reset vector (test_44).
			snap.knockback_frames = 0
			snap.initial_knockback_frames = 0
			snap.hit_push_velocity = 0.0
		else:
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
		if fb.active:
			fb.x += fb.speed * fb.direction * DELTA * _time_scale
	# Opposing projectiles cancel each other out (same rule as
	# live fireball.gd resolve_json_box_combat clash; no strength
	# tiers are defined in the data, so any opposing pair trades).
	# Pure had no clash at all: both kept flying and booked hits
	# on the fighters behind the clash point (test_67).
	for i in fireballs.size():
		var a = fireballs[i]
		if not a.active:
			continue
		for j in range(i + 1, fireballs.size()):
			var b = fireballs[j]
			if not b.active or b.owner == a.owner:
				continue
			if HitSim.overlaps(a.hit_box(), b.hit_box()):
				a.active = false
				b.active = false
				events.append({"frame": frame, "seat": a.owner.snap.seat,
					"method": "fireball_clash",
					"contact": Vector2((a.x + b.x) / 2.0, a.y)})
				break
	for fb in fireballs:
		if not fb.active:
			continue
		var defender: FighterRuntime = fighters[1] if fb.owner == fighters[0] else fighters[0]
		var overlapping: bool = HitSim.any_overlap([fb.hit_box()], _hurt_boxes(defender))
		var was: bool = fb.was_overlapping
		fb.was_overlapping = overlapping
		if overlapping and was:
			fb.active = false
			_apply_hit(fb.owner, defender, fb.hitstun, fb.blockstun,
				fb.damage, fb.knockback, true, false,
				HitSim.first_overlap_contact([fb.hit_box()],
					_hurt_boxes(defender)))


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


## AI-compat C1/C2: publish the pure-derived pose onto the
## snapshot; since C2 the live display follows it and the
## AnimationTree is inactive. Landing is the one place rt.anim
## deliberately differs from the displayed clip (combat identity
## stays Walk, sprite shows landing), so the snapshot reports
## the landing sprite pose instead: frame counts up as
## landing_lock_frames counts down. anim_node / anim_box_frame
## always carry the combat identity (rt.anim + clock frame)
## boxes and JSON events resolve with.
func _sync_snapshot_anim(rt: FighterRuntime) -> void:
	var snap: PureFighterSnapshot = rt.snap
	snap.anim_node = rt.anim
	snap.anim_pos = rt.anim_pos
	snap.anim_box_frame = int(floor(rt.clock.logic_frame)) \
			if rt.clock.clip == rt.anim else 0
	if rt.was_landing or FighterState.is_landing_active(snap):
		snap.anim_name = "landing"
		snap.anim_clip = "landing"
		var total: int = TimeFrames.LANDING_FORCED_LOCK_FRAMES
		snap.anim_frame = maxi(0, (total - snap.landing_lock_frames) / 2)
		snap.anim_blend = 0.0
		return
	if rt.anim == "cr_idle" and rt.crouch_entry_frames > 0:
		# Crouch entry shows the cr_down transition clip (8 logic
		# frames) while animation_for only reports cr_idle.
		snap.anim_name = "cr_down"
		snap.anim_clip = "cr_down"
		snap.anim_frame = (17 - rt.crouch_entry_frames) / 2
		snap.anim_blend = 0.0
		rt.crouch_entry_frames -= 1
		return
	snap.anim_name = rt.anim
	snap.anim_clip = _json_clip_for_node(rt)
	# Frame from the pure CombatClock (same semantics/loop rules
	# as the live display clock it replaced), not anim_pos:
	# anim_pos emulates the tree playhead for the golden trace
	# and resets on Walk blend changes the clock does not.
	snap.anim_frame = snap.anim_box_frame
	snap.anim_blend = rt.blend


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
		_sync_snapshot_anim(rt)
		return
	if rt.was_landing:
		rt.was_landing = false
		rt.anim = "Walk"
		rt.anim_pos = 0.0
		_sync_snapshot_anim(rt)
		return
	if target != rt.anim:
		# Leaving a special/wakeup: tree travel lands one frame
		# after the state flips (trace f303 fireballM, f508 wakeup).
		if target == "Walk" and rt.anim_lag_frames == 0 and \
				(rt.anim == "wakeup" or rt.snap.move_set.active_move_name != "none" or _is_special_anim(rt)):
			rt.anim_lag_frames = 1
			rt.anim_pos = minf(rt.anim_pos + DELTA,
				rt.json.get_animation_length_seconds(_json_clip_for_node(rt)))
			_sync_snapshot_anim(rt)
			return
		rt.anim_lag_frames = 0
		if target == "cr_idle" and rt.anim == "Walk":
			rt.crouch_entry_frames = 17
		rt.anim = target
		rt.anim_pos = 0.0
		rt.anim_dir = 1.0
		rt.blend = float(int(snap.current_input.get("input_dir", 0))) * snap.facing_direction if target == "Walk" else 0.0
		_sync_snapshot_anim(rt)
		return
	if rt.anim == "Walk":
		var new_blend: float = float(int(snap.current_input.get("input_dir", 0))) * snap.facing_direction
		if new_blend != rt.blend:
			if new_blend == 0.0:
				rt.anim_pos = maxf(0.0, rt.anim_pos - 13.0 / 120.0)
			else:
				rt.anim_pos = DELTA
			rt.blend = new_blend
			_sync_snapshot_anim(rt)
			return
	rt.anim_pos += DELTA * _time_scale * rt.anim_dir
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
	_sync_snapshot_anim(rt)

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
