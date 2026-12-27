class_name MoveSet extends Node

# 【Frame-based 計時系統】
static var PHYSICS_FPS: int = 120  # 動態設置為實際物理 FPS（由 _ready 更新）
const LOGIC_FPS: int = 60  # 遊戲邏輯基準 FPS（用於動畫時長轉換）

# ============================================================
# MOVE DATA STRUCTURE - Single source of truth
# ============================================================

class MoveData:
	var name: String
	var character_requirement: String  # "DAV", "DEN", or "*"
	var damage: float
	var knockback: float
	var hitstun: int = 18  # 🟢 新增: 被击中後的參數(邏輯幀)，預設 18
	var blockstun: int = 10  # 🟢 新增: 被格擋後的參数(邏輯幀)，預設 10
	var duration: float
	var move_distance: float
	var jump_delay: float
	var jump_speed: float
	## 出招者是否會升空（SpecialMoveData.caster_jump_enabled）。
	## 為 true 時：升空期間鎖定招式動畫，timer 結束若仍在空中也不提前結束招式。
	var caster_jump_enabled: bool = false
	var is_freeze: bool
	var is_projectile: bool
	var gravity: float = 0.0
	var sound_type: String  # "special" or "fireball"
	var penetrable: bool = false  # For pushbox penetration
	var acceleration_curve: String = "none"  # "none", "decelerate", "accelerate", "three_phase"
	# Three-phase movement parameters (for three_phase curve)
	var stationary_ratio: float = 0.0  # 不動階段的時間比例 (0.0-1.0)
	var acceleration_ratio: float = 0.0  # 加速階段的時間比例 (0.0-1.0)
	var deceleration_ratio: float = 0.0  # 減速階段的時間比例 (0.0-1.0)
	# Projectile-specific parameter (pixels per second)
	var projectile_speed: float = 0.0
	# Knockfly-specific parameters (for DP and similar moves)
	var knockfly_force_enable: bool = false  # 強制啟用 knockfly（需顯式設置）
	var knockfly_gravity: float = 0.0
	var knockfly_vertical_speed: float = 0.0
	var knockfly_horizontal_speed: float = 0.0
	# Multi-hit parameters (for moves like 100p)
	var is_multi_hit: bool = false
	var hit_phases: Array = []  # Array of Dictionaries: {frame, damage, hitstun, blockstun, knockback}

	## 此招是否會令出招者離地（Inspector 勾選 caster_jump，或舊資料 jump_speed≠0）。
	func is_caster_airborne_move() -> bool:
		return caster_jump_enabled or jump_speed != 0.0

	func _init(
		p_name: String,
		p_char: String,
		p_damage: float,
		p_knockback: float,
		p_duration: float,
		p_move_distance: float,
		p_jump_delay: float = 0.0,
		p_jump_speed: float = 0.0,
		p_is_freeze: bool = false,
		p_is_projectile: bool = false,
		p_gravity: float = 0.0,
		p_sound: String = "special",
		p_penetrable: bool = false,
		p_acceleration_curve: String = "none",
		p_stationary_ratio: float = 0.0,
		p_acceleration_ratio: float = 0.0,
		p_deceleration_ratio: float = 0.0,
		p_knockfly_gravity: float = 0.0,
		p_knockfly_vertical_speed: float = 0.0,
		p_knockfly_horizontal_speed: float = 0.0,
		p_hitstun: int = 18,  # 🟢 新增: 預設 18
		p_blockstun: int = 10,  # 🟢 新增: 預設 10
		p_is_multi_hit: bool = false,  # 🔴 新增: 多段hit支援
		p_hit_phases: Array = []  # 🔴 新增: hit phases 數組
	):
		name = p_name
		character_requirement = p_char
		damage = p_damage
		knockback = p_knockback
		hitstun = p_hitstun  # 🟢 新增
		blockstun = p_blockstun  # 🟢 新增
		duration = p_duration
		move_distance = p_move_distance
		jump_delay = p_jump_delay
		jump_speed = p_jump_speed
		is_freeze = p_is_freeze
		is_projectile = p_is_projectile
		gravity = p_gravity
		sound_type = p_sound
		penetrable = p_penetrable
		acceleration_curve = p_acceleration_curve
		stationary_ratio = p_stationary_ratio
		acceleration_ratio = p_acceleration_ratio
		deceleration_ratio = p_deceleration_ratio
		knockfly_gravity = p_knockfly_gravity
		knockfly_vertical_speed = p_knockfly_vertical_speed
		knockfly_horizontal_speed = p_knockfly_horizontal_speed
		is_multi_hit = p_is_multi_hit  # 🔴 新增
		hit_phases = p_hit_phases  # 🔴 新增

# ============================================================
# RUNTIME STATE - Only track active move states
# ============================================================

class MoveState:
	var active_move: MoveData
	var timer: int = 0  # Frame-based timer
	var jump_timer: int = 0  # Frame-based timer
	var has_jumped: bool = false
	var initial_facing: float = 0.0
	var initial_parent_scale_x: float = 0.0
	var initial_sprite_scale_x: float = 0.0
	# Acceleration curve tracking
	var initial_speed: float = 0.0
	var total_duration: float = 0.0
	
	func reset() -> void:
		active_move = null
		timer = 0
		jump_timer = 0
		has_jumped = false

# ============================================================
# MOVE DEFINITIONS
# ============================================================

var move_library: Dictionary = {}
var current_move_state: MoveState = MoveState.new()
# Special-move data source of truth: data/json/<character>.json
# moves.specials (slice 2 of the special-data JSON migration; the
# .tres files and per-character MoveSet subclasses are deleted).
# Wan edits it through the frame_data_editor plugin, AI edits the
# JSON directly — same place, no second copy to drift.

@export var fireball_y_offset: float = -40.0
@export var fireball_x_offset: float = 40.0
@export var super_freeze_time: float = 0.3
# 📌 招式資料由角色 JSON 管理（見上）；三個角色場景共用本腳本。

# Global state flags
var is_spmove: bool = false
var is_special_moving: bool = false
var is_spmove_animation_playing: bool = false

@onready var parent = get_parent()
@onready var hitbox = parent.get_node("Hitbox/HitShape") if parent.has_node("Hitbox/HitShape") else null
@onready var animation_player = parent.get_node("AnimationPlayer") if parent.has_node("AnimationPlayer") else null
@onready var sprite = parent.get_node("Sprite2D") if parent.has_node("Sprite2D") else null

func _ready() -> void:
	_initialize_move_library()
	
	# 【初始化物理 FPS】
	PHYSICS_FPS = Engine.physics_ticks_per_second
	
	if not parent or not hitbox or not animation_player or not sprite:
		push_warning("MoveSet initialization failed: missing required nodes")
	
	if animation_player and not animation_player.animation_finished.is_connected(_on_spmove_animation_finished):
		animation_player.animation_finished.connect(_on_spmove_animation_finished)
	
	if parent.has_signal("hit_detected"):
		parent.hit_detected.connect(_on_hit_detected)
	
	var special_player = parent.get_node_or_null("SpecialCallPlayer")
	var fireball_player = parent.get_node_or_null("FireballCallPlayer")
	if special_player: special_player.volume_db = 0.0
	if fireball_player: fireball_player.volume_db = 0.0

# ============================================================
# JSON SPECIAL DATA -> MoveData
# ============================================================

## Convert one JSON moves.specials entry (the single source of
## truth) into the MoveData wrapper the live shell mirrors read.
## Field mapping is exactly what _smd_to_move_data did from the
## .tres resources, including caster_jump_gravity winning over
## the legacy gravity field when set.
func _json_to_move_data(data: Dictionary) -> MoveData:
	var curve_raw: Variant = data.get("acceleration_curve", 0)
	var curve_str: String
	if curve_raw is String:
		curve_str = curve_raw
	else:
		const CURVE_NAMES = ["none", "accelerate", "decelerate", "three_phase"]
		curve_str = CURVE_NAMES[clampi(int(curve_raw), 0, CURVE_NAMES.size() - 1)]
	var caster_gravity: float = float(data.get("caster_jump_gravity", 0.0))
	var md = MoveData.new(
		str(data.get("move_id", "")),
		str(data.get("character_requirement", "*")),
		float(data.get("damage", 0.0)),
		float(data.get("knockback", 0.0)),
		float(data.get("duration_frames", 0)),
		float(data.get("move_distance", 0.0)),
		float(data.get("caster_jump_delay_frames", 0)),
		float(data.get("caster_jump_vertical_speed", 0.0)),
		bool(data.get("is_freeze", false)),
		bool(data.get("is_projectile", false)),
		caster_gravity if caster_gravity > 0.0 else float(data.get("gravity", 0.0)),
		str(data.get("sound_type", "special")),
		bool(data.get("penetrable", false)),
		curve_str,
		float(data.get("stationary_ratio", 0.0)),
		float(data.get("acceleration_ratio", 0.0)),
		float(data.get("deceleration_ratio", 0.0)),
		float(data.get("knockfly_gravity", 0.0)),
		float(data.get("knockfly_vertical_speed", 0.0)),
		float(data.get("knockfly_horizontal_speed", 0.0)),
		int(data.get("hitstun_frames", 18)),
		int(data.get("blockstun_frames", 10)),
		bool(data.get("is_multi_hit", false)),
		data.get("hit_phases", [])
	)
	md.projectile_speed = float(data.get("projectile_speed", 0.0))
	md.knockfly_force_enable = bool(data.get("knockfly_force_enable", false))
	md.caster_jump_enabled = bool(data.get("caster_jump_enabled", false))
	return md

func _initialize_move_library() -> void:
	# Generic fireball fallback (DAV resolves fireballL/M/H; the
	# generic entry keeps start_fireball's candidate list working
	# exactly as the old base-class registration did). DEN/WOO
	# JSON smd_fireball overwrites it below.
	move_library["fireball"] = MoveData.new(
		"fireball", "*", 10.0, 80.0, 18.0, 0.0, 0.0, 0.0, false, true, 0.0, "fireball", true, "none", 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 24, 14
	)
	move_library["fireball"].projectile_speed = 800.0
	var json: CharacterJsonData = null
	if parent != null and parent.has_method("get_character_json"):
		json = parent.get_character_json()
	if json == null and parent != null and "character_id" in parent:
		json = CharacterJsonData.load_for_character(str(parent.character_id))
	if json == null:
		push_warning("[MoveSet] character JSON unavailable; special library is fallback-only")
		return
	var specials: Dictionary = json.data.get("moves", {}).get("specials", {})
	for export_name in specials.keys():
		var data: Dictionary = json.get_special_move(str(export_name))
		if data.is_empty():
			continue
		var md: MoveData = _json_to_move_data(data)
		if md.name != "":
			move_library[md.name] = md

# ============================================================
# START SPECIAL MOVE (Generic, handles ALL moves)
# ============================================================

func _start_special(move_name: String) -> void:
	if move_name not in move_library:
		push_error("Move '%s' not found in move library" % move_name)
		return
	
	Debug.log("[MoveSet._start_special] Starting move: %s (player: %s)" % [move_name, parent.name])
	
	var move_data: MoveData = move_library[move_name]
	var character_id = parent.character_id if "character_id" in parent else "UNKNOWN"
	
	# Character requirement check
	if move_data.character_requirement != "*" and character_id != move_data.character_requirement:
		Debug.log("[MoveSet] %s tried to use %s but character doesn't match (requires %s)" % [parent.name, move_name, move_data.character_requirement])
		return
	
	# State check
	if FighterState.is_attacking_active(parent) or is_spmove:
		Debug.log("[MoveSet] %s cannot use %s: already attacking or in special move" % [parent.name, move_name])
		return

	# 【衝刺承諾】dash / backdash 期間不得開任何特殊招式。
	# 這裡是所有 start_*() 入口（含 TouchControls 直呼）最終都會經過的
	# 唯一收口，確保「衝刺必須跑完全程」對特殊招式一體生效。
	if ("is_dashing" in parent and FighterState.is_dashing_active(parent)) \
			or ("is_backdashing" in parent and FighterState.is_backdashing_active(parent)):
		Debug.log("[MoveSet] %s cannot use %s: dash/backdash in progress (dash commitment)" % [parent.name, move_name])
		return
	
	# Set up move state
	is_spmove = true
	is_special_moving = true
	is_spmove_animation_playing = true
	
	# 🔴 【關鍵】Reset multi-hit state for new move (clear old target records)
	if parent and "hit_response_handler" in parent and parent.hit_response_handler:
		parent.hit_response_handler.reset_multi_hit_state()
	
	current_move_state.active_move = move_data
	# Stage 1：邏輯幀→物理幀統一經唯一邊界 Movement.logic_frames_to_physics_frames（×2）
	# ★ 若為 0，自動使用動畫長度（對應 duration_frames=0 設計）
	var duration_physics_frames := Movement.logic_frames_to_physics_frames(move_data.duration)
	if duration_physics_frames == 0:
		var json_length: float = 0.0
		if parent != null and parent.has_method("json_clip_length_seconds"):
			json_length = float(parent.json_clip_length_seconds(move_name))
		if json_length > 0.0:
			duration_physics_frames = Movement.seconds_to_frames_nearest(json_length)
	current_move_state.timer = duration_physics_frames
	# jump_delay 也是邏輯幀數 → 同一轉換邊界
	var jump_delay_physics_frames = Movement.logic_frames_to_physics_frames(move_data.jump_delay)
	current_move_state.jump_timer = jump_delay_physics_frames
	current_move_state.has_jumped = false
	current_move_state.initial_facing = parent.facing_direction
	current_move_state.initial_parent_scale_x = parent.scale.x
	current_move_state.initial_sprite_scale_x = sprite.scale.x
	
	var seat = parent.seat if "seat" in parent else "?"
	if move_data.jump_delay > 0:
		Debug.log("[DP_START_SPECIAL] %s: %s | jump_delay=%.0f frames | jump_timer=%d physics frames | jump_speed=%.0f" % [
			seat, move_name, move_data.jump_delay, current_move_state.jump_timer, move_data.jump_speed
		])
	
	# Projectile spawning is now handled via AnimationPlayer Call Method (_spawn_fireball)
	
	# Update parent
	parent.current_damage = move_data.damage
	parent.attack_type = move_name
	
	if "is_facing_locked" in parent:
		parent.is_facing_locked = true
	if "is_special_moving" in parent:
		parent.is_special_moving = true
	
	# Calculate velocity
	var world = get_tree().get_first_node_in_group("world")
	
	# 🔴 【關鍵修正】總是設置 total_duration，無論 move_distance 是否為 0
	# 多段hit追蹤需要 total_duration 來計算 elapsed_frames
	current_move_state.total_duration = float(duration_physics_frames)
	
	if world and move_data.move_distance > 0:
		# duration_physics_frames 已處理過 0（即已替換為動畫長度）
		var duration_seconds = duration_physics_frames / float(PHYSICS_FPS)  # 物理幀 -> 秒數
		var base_speed = (move_data.move_distance / max(duration_seconds, 0.001)) * world.SIMULATION_SCALE * parent.facing_direction
		current_move_state.initial_speed = base_speed
		
		# Set initial velocity based on acceleration curve
		if move_data.acceleration_curve == "accelerate":
			parent.fixed_velocity.x = 0  # Start from zero for acceleration
		elif move_data.acceleration_curve == "decelerate":
			parent.fixed_velocity.x = int(base_speed)  # Start at full speed for deceleration
		elif move_data.acceleration_curve == "three_phase":
			parent.fixed_velocity.x = 0  # Start stationary for three-phase
		else:
			parent.fixed_velocity.x = int(base_speed)  # Constant speed
	else:
		parent.fixed_velocity = Vector2i.ZERO
		current_move_state.initial_speed = 0.0
	
	# Play animation via AnimationTree state machine (same as normal attacks)
	var seat_str = parent.seat if "seat" in parent else "?"
	var json_length: float = 0.0
	if parent != null and parent.has_method("json_clip_length_seconds"):
		json_length = float(parent.json_clip_length_seconds(move_name))
	if json_length > 0.0:
		# ℹ️ 【重要】timer 已在前面設定（基於 move_data.duration），不再覆蓋
		# 如果需要使用動畫長度，應該在 move_data 中設定 duration 與動畫長度相符
		Debug.log("[MoveSet DEBUG] Animation '%s' loaded | Duration: %.3fs | Timer: %d frames @%d FPS (physics)" % [move_name, json_length, current_move_state.timer, 120])
		
		# 🟢 【詳細除錯】移動參數分析
		if move_data.move_distance > 0:
			var d_secs = move_data.duration / 60.0  # 🔴 duration 是邏輯幀數，轉換為秒
			var spd_sec = move_data.move_distance / d_secs if d_secs > 0 else 0.0
			var spd_frame = spd_sec / 120.0  # pixel per 120 FPS physics frame
			Debug.log("  [MOVE DEBUG] 移動距離: %.1f px, 時長: %.3f s (%d logical frames), 速度: %.1f px/s (%.3f px/frame @120FPS physics)" % [move_data.move_distance, d_secs, int(move_data.duration), spd_sec, spd_frame])
	else:
		Debug.log("[MoveSet._start_special] ⚠️  WARNING: Animation '%s' not found! (Seat: %s)" % [move_name, seat_str])
	
	# Use AnimationTree.travel() (prevents dual playback with AnimationPlayer)
	# parent is Movement which has animation_state
	if parent and "animation_state" in parent:
		var current_anim_state: String = parent.animation_state.get_current_node() if parent.animation_state else "(unknown)"
		Debug.log("[MoveSet._start_special] 🎬 Playing '%s' | Current AnimTree state: '%s' | Seat: %s" % [move_name, current_anim_state, seat_str])
		
		# 🟢 強制重置：如果已經在同一招式狀態，需要直接通過AnimationPlayer強制重啟
		if current_anim_state == move_name:
			Debug.log("  ⚠️  Already in '%s' state! Forcing reset via AnimationPlayer..." % move_name)
			# 直接用 AnimationPlayer.play() 強制重新開始動畫（這會重置播放位置到第0幀）
			if animation_player:
				animation_player.play(move_name)
				Debug.log("  ✓ AnimationPlayer.play('%s') called - animation restarted from frame 0" % move_name)
		else:
			# 正常情況：使用 travel()
			parent.animation_state.travel(move_name)
			Debug.log("  ✓ AnimTree travel() called | New state: '%s'" % move_name)
	else:
		Debug.log("[MoveSet._start_special] Fallback: Playing via AnimationPlayer.play(): %s" % move_name)
		if animation_player:
			animation_player.play(move_name)
	
	# Freeze if needed
	if move_data.is_freeze:
		freeze_game(super_freeze_time)
	
	# Play sound from JSON. sound_type is the JSON sound key / player name.
	var sound_node_name: String = move_data.sound_type
	if AttackSoundResolver.play(parent, sound_node_name):
		var sound_player: AudioStreamPlayer = parent.get_node_or_null(sound_node_name) as AudioStreamPlayer
		if sound_player:
			# Existing special-call behaviour: playback volume is forced to 0 dB.
			sound_player.volume_db = 0.0
	else:
		push_warning("[MoveSet] 無法播放 JSON 音效: %s（招式: %s，sound_type: %s）" % [sound_node_name, move_name, move_data.sound_type])
	
	Debug.log("[MoveSet] ✅ Started %s! Char: %s, Duration: %.3f, Seat: %s" % [move_name, character_id, current_move_state.timer, seat_str])

	# B1 slice 4: under pure drive, input-routed specials start
	# in PureSimCore and this live path is gated off; direct
	# start_* calls (TouchControls/tests) land here instead and
	# must start the pure special too, or write-back mirror
	# clears is_spmove next frame and the move never spawns.
	var drive_world = get_tree().get_first_node_in_group("world") if get_tree() else null
	if drive_world and drive_world.has_method("request_pure_special"):
		drive_world.request_pure_special(parent, move_name)

# ============================================================
# INPUT HANDLERS (Clean, DRY)
# ============================================================

func start_powerkk() -> void:
	_start_special("powerkk")

func start_spnk() -> void:
	_start_special("spnk")

func start_super() -> void:
	_start_special("super")

func start_dp() -> void:
	# Select the correct dp variant — prefer one that has a real animation
	var input_mgr = parent.get_node_or_null("InputManager")
	var strength = input_mgr._get_punch_strength() if input_mgr else "M"
	var candidates = ["dp" + strength, "dpM", "dpH", "dpL", "dp"]
	var anim_player = parent.get_node_or_null("AnimationPlayer")
	var chosen = ""
	# First pass: find a variant in move_library that also has an animation
	for variant in candidates:
		if move_library.has(variant):
			if anim_player and anim_player.has_animation(variant):
				chosen = variant
				break
	# Second pass: any variant in move_library (animation may be generic)
	if chosen == "":
		for variant in candidates:
			if move_library.has(variant):
				chosen = variant
				break
	if chosen == "":
		push_error("MoveSet.start_dp: no dp variant found in move_library for char=%s | library=%s" % [
			parent.character_id if parent else "?", str(move_library.keys())])
		return
	Debug.log("[START_DP] Using variant '%s' (requested strength=%s)" % [chosen, strength])
	_start_special(chosen)

func start_dp_variant(variant: String) -> void:
	"""Start a specific DP variant directly (for AI direct requests)"""
	if not move_library.has(variant):
		push_error("MoveSet.start_dp_variant: variant '%s' not found in move_library" % variant)
		return
	Debug.log("[START_DP_VARIANT] Starting '%s' (AI direct request)" % variant)
	_start_special(variant)

func start_hdk() -> void:
	_start_special("hdk")

func start_214K() -> void:
	# 🔴 【WOO 新招】214K（214 後半圈 + 任意腳）
	_start_special("214K")

func start_623K() -> void:
	# 🔴 【WOO 新招】623K（623 升龍系 + 任意腳）
	_start_special("623K")

func start_fireball() -> void:
	var _frame = Engine.get_physics_frames()
	var _seat = parent.seat if "seat" in parent else "?"
	
	# 【DEBUG】記錄進入 start_fireball 時的狀態
	Debug.log("[start_fireball ENTRY] Frame=%d Seat=%s | is_attacking=%s is_spmove=%s" % [
		_frame, _seat, FighterState.is_attacking_active(parent), is_spmove
	])
	
	if FighterState.is_attacking_active(parent) or is_spmove:
		Debug.log("[start_fireball BLOCKED] Frame=%d Seat=%s | Cannot start - is_attacking=%s is_spmove=%s" % [
			_frame, _seat, FighterState.is_attacking_active(parent), is_spmove
		])
		return
	if parent.active_fireball != null and is_instance_valid(parent.active_fireball):
		Debug.log("[start_fireball BLOCKED] Frame=%d Seat=%s | Cannot start - active_fireball already exists" % [_frame, _seat])
		return
	# 🔴 FIX: select the correct fireball variant for this character
	# (DAV uses fireballL/M/H; DEN uses generic "fireball")
	var input_mgr = parent.get_node_or_null("InputManager")
	var strength = input_mgr._get_punch_strength() if input_mgr else "M"
	var candidates = ["fireball" + strength, "fireballM", "fireballL", "fireballH", "fireball"]
	var chosen = ""
	for variant in candidates:
		if move_library.has(variant):
			# Prefer variants with a real animation over generic "fireball"
			if parent.get_node_or_null("AnimationPlayer") and parent.get_node("AnimationPlayer").has_animation(variant):
				chosen = variant
				break
	if chosen == "":
		# Fall back to any available variant (animation may be missing, but at least it's recorded)
		for variant in candidates:
			if move_library.has(variant):
				chosen = variant
				break
	if chosen == "":
		push_error("MoveSet.start_fireball: no fireball variant found for char=%s | library=%s" % [
			parent.character_id if parent else "?", str(move_library.keys())])
		return
	Debug.log("[start_fireball SUCCESS] Frame=%d Seat=%s | Starting variant=%s" % [_frame, _seat, chosen])
	_start_special(chosen)

func start_fireball_variant(variant: String) -> void:
	if FighterState.is_attacking_active(parent) or is_spmove: return
	if parent.active_fireball != null and is_instance_valid(parent.active_fireball):
		Debug.log("[MoveSet] %s: Cannot start %s - active_fireball already exists" % [parent.name, variant])
		return
	_start_special(variant)

func start_100p() -> void:
	# 🔴 【新增】100p 多段連打 (DAV only)
	Debug.log("[MoveSet.start_100p] ✓ 開始執行 100p 招式 | 座位: %s | character_id: %s" % [parent.seat, parent.character_id])
	if FighterState.is_attacking_active(parent) or is_spmove:
		Debug.log("[MoveSet.start_100p] ❌ Cannot start 100p - already attacking or in special move")
		return
	_start_special("100p")

# === Freeze logic ===
# ⚠️ 這是「超必殺開場式全域凍結」，與 Hitstop 分開；Hitstop 已改由 HitStopController
# 以「角色動畫 + 視覺微震動」實作，不會再動 Engine.time_scale。
func freeze_game(duration: float) -> void:
	var tween = create_tween().set_ignore_time_scale(true)
	Engine.time_scale = 0.0
	tween.tween_interval(duration)
	tween.tween_property(Engine, "time_scale", 1.0, 0.1)
	tween.tween_callback(resume_after_freeze)

func resume_after_freeze() -> void:
	if animation_player and animation_player.current_animation == "super":
		animation_player.play()

# ============================================================
# STOP ALL SPECIAL MOVES
# ============================================================

func stop_special_move() -> void:
	if not is_spmove:
		return
	
	var move_name = current_move_state.active_move.name if current_move_state.active_move else "UNKNOWN"
	var seat_str = parent.seat if "seat" in parent else "?"
	Debug.log("[STOP_MOVE] '%s' | Seat: %s" % [move_name, seat_str])
	
	# 【FIX】當特殊招式完成時，清除AI的特殊招式輸入（防止重複發射火球等）
	# 根本原因：AI commitment於特殊招式的「決策時長」，但動畫會先結束
	# 當動畫完成後，get_ai_input()仍返回spm2_pressed=true，導致重新發射
	# 解決方案：強制清除commitment和輸入，讓AI重新評估
	var ai_behavior = parent.get_node_or_null("AIBehavior") if parent else null
	if ai_behavior and ai_behavior.has_method("clear_special_move_commitment"):
		ai_behavior.clear_special_move_commitment()
		Debug.log("[STOP_MOVE AI FIX] Cleared AI special move commitment for '%s' (Seat: %s)" % [move_name, seat_str])
	
	is_spmove = false
	is_special_moving = false
	is_spmove_animation_playing = false
	
	animation_player.stop()
	
	if "is_facing_locked" in parent:
		parent.is_facing_locked = false
	if "is_special_moving" in parent:
		parent.is_special_moving = false
	
	parent.force_update_facing_direction()
	
	# ========== 【關鍵修改】Jump保護邏輯 ==========
	# 如果特殊招式執行過jump（如DP），檢查是否已經著地
	var has_jumped = current_move_state.has_jumped if current_move_state else false
	var seat_for_log = parent.seat if "seat" in parent else "?"
	var vel_before = parent.fixed_velocity.y if "fixed_velocity" in parent else 0
	var world = get_tree().get_first_node_in_group("world")
	var is_on_ground = parent.fixed_position.y >= (world.FLOOR_Y if world else 200000)
	
	Debug.log("[STOP_MOVE_DEBUG] %s: has_jumped=%s, vel_before=%d, is_on_ground=%s, knockfly=%s" % [
		seat_for_log, has_jumped, vel_before, is_on_ground, FighterState.is_knockfly_active(parent)
	])
	
	# 【業界標準】DP動畫包含著地幀（extended animation）
	# 如果DP已經著地，不要恢復is_jumping
	# 如果DP還在空中，保留is_jumping讓下一幀著地
	if has_jumped and not is_on_ground:
		# 還在空中，保留jumping狀態
		Debug.log("[STOP_MOVE_DEBUG] %s: PRESERVED is_jumping=true (still in air)" % seat_for_log)
		parent.is_jumping = true
	elif has_jumped and is_on_ground:
		# 已經著地，清除jumping狀態以防止多餘著地動畫
		Debug.log("[STOP_MOVE_DEBUG] %s: CLEARED is_jumping (already on ground)" % seat_for_log)
		parent.is_jumping = false
		
		# 【關鍵新增】當特殊招式（例如DP）著地時，也要清除dash狀態
		# 否則會導致著地後的輸入誤觸發dash
		parent.neutral_timer = 0
		parent.pending_dash_dir = 0
		parent.last_input_dir = 0
		parent.landing_facing_lock = false
	else:
		# 沒有jump過的特殊招式（如火球），清零速度
		if not FighterState.is_knockfly_active(parent):
			parent.fixed_velocity = Vector2i.ZERO
			Debug.log("[STOP_MOVE_DEBUG] %s: CLEARED velocity (no jump executed)" % seat_for_log)
		else:
			Debug.log("[STOP_MOVE_DEBUG] %s: PRESERVED velocity (knockfly active)" % seat_for_log)
	
	# 重設move狀態
	current_move_state.reset()

func execute_fireball_spawn() -> void:
	# 🔴 防護：檢查基本條件和激活狀態
	if not is_spmove:
		Debug.log("[Fireball DEBUG] ⚠️ execute_fireball_spawn called but is_spmove=false (Seat=%s)" % parent.seat)
		return
	
	if current_move_state.active_move == null:
		Debug.log("[Fireball DEBUG] ⚠️ execute_fireball_spawn called but active_move=null (Seat=%s)" % parent.seat)
		return
	
	var active_move_name = current_move_state.active_move.name
	if active_move_name not in ["fireball", "fireballL", "fireballM", "fireballH"]:
		Debug.log("[Fireball DEBUG] ⚠️ execute_fireball_spawn called for non-fireball move: '%s' (Seat=%s)" % [active_move_name, parent.seat])
		return
	
	# 🔴 關鍵防護：同一幀內只能生成一個火球（防止 Call Method 被觸發多次）
	if parent.active_fireball != null and is_instance_valid(parent.active_fireball):
		Debug.log("[Fireball DEBUG] ❌ DUPLICATE SPAWN BLOCKED - active_fireball already exists! (Seat=%s) Active: %s, Requested: %s" % [
			parent.seat,
			parent.active_fireball.special_move_id,
			active_move_name
		])
		return
	
	# 使用預載和預熱的資源（零卡頓）
	var preloader = get_tree().get_first_node_in_group("resource_preloader")
	if not preloader:
		push_error("ResourcePreloadManager not found")
		return
	
	var fireball_scene: PackedScene = preloader.get_fireball_scene(parent.character_id)
	if not fireball_scene:
		push_error("Fireball scene not found for character: %s" % parent.character_id)
		return
	
	var fb = fireball_scene.instantiate()
	fb.direction = parent.facing_direction
	fb.owner_character_id = parent.character_id
	fb.fireball_owner = parent
	fb.global_position = parent.global_position + Vector2(fireball_x_offset * parent.facing_direction, fireball_y_offset)
	
	# 速度和戰鬥屬性來自 JSON 建構的 MoveData（單一真相來源）。
	var md = move_library.get(active_move_name, null)
	if md:
		fb.speed = md.projectile_speed if md.projectile_speed > 0.0 else 800.0
		fb.hit_damage = md.damage
		fb.hit_hitstun = md.hitstun
		fb.hit_blockstun = md.blockstun
		fb.hit_knockback = md.knockback
		Debug.log("[Fireball SPAWN] %s variant=%s speed=%.0f dmg=%.1f hitstun=%d blkstun=%d (Seat=%s)" % [
			parent.name, active_move_name, fb.speed, fb.hit_damage, fb.hit_hitstun, fb.hit_blockstun, parent.seat
		])
	else:
		push_error("[MoveSet] execute_fireball_spawn: no data for '%s' (Seat=%s)" % [active_move_name, parent.seat])
		fb.queue_free()
		return

	fb.special_move_id = active_move_name
	get_tree().current_scene.add_child(fb)
	parent.active_fireball = fb
	Debug.log("[MoveSet.execute_fireball_spawn] ✅ Fireball created (Seat=%s) | variant=%s | owner=%s | speed=%.0f | pos=%.1f,%.1f" % [
		parent.seat, active_move_name, parent.name, fb.speed, fb.global_position.x, fb.global_position.y
	])

# ============================================================
# UTILITY FUNCTIONS
# ============================================================

func _on_spmove_animation_finished(anim_name: String) -> void:
	# Pure drive is the only path: special-move end is pure-timer
	# authoritative (is_spmove/is_special_moving mirrored at
	# write-back, AI commitment clear replayed there). The live
	# stop_special_move() this handler used to call only fought
	# write-back within the frame; keep the diagnostic log.
	if anim_name in move_library or anim_name in ["dp", "dpM", "dpH", "dpL"]:
		Debug.log("[ANIM_FINISHED_SPMOVE] '%s' | is_spmove=%s | anim_playing=%s | timer=%d | char=%s" % [
			anim_name, is_spmove, is_spmove_animation_playing,
			current_move_state.timer if current_move_state else -1,
			parent.character_id if parent and "character_id" in parent else "?"])


func _on_hit_detected(_target: String, _stun: float, is_blocked: bool, _was_stun: bool) -> void:
	# Hit detection for penetrable moves
	if current_move_state.active_move and current_move_state.active_move.penetrable:
		current_move_state.active_move.penetrable = not is_blocked

func get_special_damage() -> float:
	if is_spmove and current_move_state.active_move:
		return current_move_state.active_move.damage
	return 0.0

# ============================================================
# HELPER: Get active move name
# ============================================================

func get_active_move_name() -> String:
	if is_spmove and current_move_state.active_move:
		return current_move_state.active_move.name
	return ""

# ============================================================
# HELPER: Check if specific move is active
# ============================================================

func is_move_active(move_name: String) -> bool:
	return is_spmove and current_move_state.active_move and current_move_state.active_move.name == move_name

# ============================================================
# HELPER: Get elapsed frames for current move (for multi-hit timing)
# ============================================================

func get_active_move_elapsed_frames() -> int:
	"""Return elapsed physics frames since move started (0 at start, increases over time)"""
	if not is_spmove or current_move_state.total_duration <= 0:
		return 0
	return int(current_move_state.total_duration - current_move_state.timer)

# ============================================================
# HELPER: Move library queries (used by InputManager.can_use_special)
# ============================================================

func has_move_for_character(move_id: String, character_id: String) -> bool:
	if not move_library.has(move_id):
		return false
	var move: MoveData = move_library[move_id]
	return move.character_requirement == "*" or move.character_requirement == character_id

func has_move_id(move_id: String) -> bool:
	return move_library.has(move_id)

func get_move_data_for_character(move_id: String, _character_id: String) -> MoveData:
	return move_library.get(move_id, null)

