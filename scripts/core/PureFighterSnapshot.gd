class_name PureFighterSnapshot extends RefCounted
## Pure fighter state snapshot (Issue #94).
##
## Mirrors the field surface Movement/Fighter/Player expose to the
## handler + sim layer, so FighterState / MovementSim / PushSim and the
## movement handlers can run on this RefCounted without a scene tree.
## Display/audio shell hooks are no-ops here; the Godot shell keeps them.

var name: String = ""
var seat: String = "player_a"
var character_id: String = "UNKNOWN"
var world: RefCounted = null
var player: RefCounted = null
var is_ai_controlled: bool = false

var fixed_position: Vector2i = Vector2i.ZERO
var fixed_velocity: Vector2i = Vector2i.ZERO
var global_position: Vector2 = Vector2.ZERO
var prev_position: Vector2 = Vector2.ZERO
var facing_direction: float = 1.0
var scale: Vector2 = Vector2.ONE
var colbox_half_width: float = 45.0
var colbox_half_height: float = 135.0
var current_health: float = RoundSim.DEFAULT_MAX_HEALTH
var max_health: float = RoundSim.DEFAULT_MAX_HEALTH

var walk_speed: float = 360.0
var back_speed: float = 240.0
var jump_vertical_speed: float = -2500.0
var jump_horizontal_speed: float = 470.0
var jump_dir: float = 0.0
var jump_delay_timer: int = 0
var jump_delay_duration: float = 0.1
var just_jumped: bool = false
var is_jumping: bool = false
var was_in_air: bool = false

var is_dashing: bool = false
var is_backdashing: bool = false
var dash_speed: float = 2100.0
var backdash_speed: float = 1000.0
var dash_time: float = 0.35
var backdash_time: float = 0.35
var dash_timer: int = 0
var double_tap_window_seconds: float = 0.3
var last_input_dir: int = 0
var pending_dash_dir: int = 0
var neutral_timer: int = 0
var dash_initial_speed: float = 0.0
var dash_total_time: float = 0.0

var landing_duration: float = 0.2
var layground_duration: float = 0.2
var landing_lock_frames: int = 0
var _landing_checkpoint_executed: bool = false
var _landing_forced_frames: int = 0
var landing_facing_lock: bool = false
var is_layground: bool = false
var layground_timer: int = 0
var wakeup_timer: int = 0

var is_crouching: bool = false
var was_crouching_last_frame: bool = false
var was_hit_while_crouching: bool = false
var is_holding_back: bool = false
var is_crouch_blocking: bool = false
var is_proximity_blocking: bool = false
var is_opponent_proximity: bool = false
var block_type: String = "none"

var is_attacking: bool = false
var is_air_attacking: bool = false
var has_air_attacked: bool = false
var attack_type: String = "none"
var attack_duration_timer: int = 0
var attack_start_frame: int = -1
var attack_instance_id: int = 0
var last_executed_attack: String = ""
var last_executed_attack_frame: int = -999
var is_special_moving: bool = false
var is_facing_locked: bool = false

var hitstun_frames: int = 0
var blockstun_frames: int = 0
var knockback_frames: int = 0
var initial_knockback_frames: int = 0
var block_knockback_frames: int = 0
var initial_block_knockback_frames: int = 0
var corner_push_frames: int = 0
var initial_corner_push_frames: int = 0
var corner_push_velocity: float = 0.0
var hit_lock_frames: int = 0
var block_lock_frames: int = 0
var block_push_frames: int = 0
var hit_push_velocity: float = 0.0
var hit_push_initial_velocity: float = 0.0
var block_push_initial_velocity: float = 0.0
var knockback_start_time: float = 0.0
var hit_push_distance: float = 250.0
var block_push_distance: float = 250.0
var waiting_for_hit_stop_end: bool = false
var pending_hit_params: Dictionary = {}

var is_knockfly: bool = false
var knockfly_frames: int = 0
var knockfly_duration_frames: int = 0
var knockfly_gravity: float = 1700000.0
var knockfly_vertical_speed: float = -400.0
var knockfly_horizontal_speed: float = 6000.0
var knockfly_velocity_x: float = 0.0
var knockfly_accumulated_distance: float = 0.0
var knockfly_max_distance: float = 150.0
var air_friction: float = 200.0
var default_knockfly_gravity: float = 6000000.0
var default_knockfly_vertical_speed: float = -1000.0
var default_knockfly_horizontal_speed: float = 700.0
var default_knockfly_duration: float = 0.4
var is_knockfly_animation_finished: bool = false
var just_thrown: bool = false
var is_being_thrown: bool = false
var air_hit_backjump_timer: int = 0
var is_immune_to_floor_snap: bool = false
var floor_snap_immunity_timer: int = 0
var floor_snap_immunity_duration: float = 0.1

var rotation_degrees: float = 0.0
var skip_pushbox: bool = false
var current_input: Dictionary = {}
var opponent: PureFighterSnapshot = null
var move_set: RefCounted = null
var animation_conditions: Array = []
var json_box_anim: String = ""
var json_box_logic_frame: int = 0
## AI-compat C1/C2: pure-derived animation pose. Since C2 the
## live display follows these fields and the AnimationTree is
## inactive. anim_name is the displayed state name
## FighterState.animation_for derives (landing / cr_down
## transition included); anim_clip is the JSON clip holding
## sprite_tracks (Walk blend and case aliases resolved);
## anim_frame is the logic frame (60 FPS) inside the clip;
## anim_blend is the Walk blend. anim_node / anim_box_frame are
## the combat identity the pure core itself resolves boxes and
## JSON events with (rt.anim + combat clock): during landing
## the sprite shows the landing clip while boxes/events stay
## on Walk, and during the cr_down entry sprite transition
## boxes/events already use cr_idle. anim_pos is the
## tree-playhead emulation the golden trace records (frozen at
## 0 through landing).
var anim_name: String = "Walk"
var anim_clip: String = "idle"
var anim_frame: int = 0
var anim_pos: float = 0.0
var anim_blend: float = 0.0
var anim_node: String = "Walk"
var anim_box_frame: int = 0

# Display-shell references stay null in the pure core.
var animation_tree: RefCounted = null
var animation_state: RefCounted = null
var animation_player: RefCounted = null
var sprite: RefCounted = null
var healthbar: RefCounted = null


func is_on_floor() -> bool:
	return MovementSim.is_on_floor(self, world.FLOOR_Y if world else 550000)


func get_facing_multiplier() -> float:
	return facing_direction


func get_input() -> Dictionary:
	return current_input


func get_node_or_null(path: String) -> Variant:
	if path == "MoveSet":
		return move_set
	return null


func has_node(_path: String) -> bool:
	return false


func get_tree() -> Variant:
	return null


func is_health_depleted() -> bool:
	return RoundSim.is_defeated(current_health)


func apply_health_damage(damage: float) -> float:
	current_health = RoundSim.apply_damage(current_health, damage, max_health)
	return current_health


func update_facing_direction() -> void:
	if opponent == null or is_facing_locked or landing_facing_lock:
		return
	if opponent.fixed_position.x > fixed_position.x:
		facing_direction = 1.0
	elif opponent.fixed_position.x < fixed_position.x:
		facing_direction = -1.0
	scale.x = facing_direction


func force_update_facing_direction() -> void:
	var locked: bool = landing_facing_lock
	landing_facing_lock = false
	update_facing_direction()
	landing_facing_lock = locked


func start_knockfly_timer(duration_seconds: float) -> void:
	knockfly_frames = TimeFrames.seconds_to_lock_frames(duration_seconds)
	knockfly_duration_frames = knockfly_frames


func sync_global_position() -> void:
	global_position = Vector2(float(fixed_position.x) / 1000.0, float(fixed_position.y) / 1000.0)


# Shell hooks: no-ops in the pure core.
func spawn_dash_smoke() -> void:
	pass


func spawn_bdash_smoke() -> void:
	pass


func spawn_landing_smoke() -> void:
	pass


func spawn_vjump_smoke() -> void:
	pass


func play_dash_sound(_is_backdash: bool) -> void:
	pass


func update_hitbox_position() -> void:
	pass


func _update_animation_state(_dir_x: float, _crouch_input: bool) -> void:
	pass


func json_clip_length_seconds(_clip_name: String) -> float:
	return 0.5 if _clip_name == "wakeup" else 0.0
