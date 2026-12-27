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
# Stores loaded SpecialMoveData .tres resources keyed by move_id
# These are the source-of-truth that users edit in the Godot Inspector
var special_resources: Dictionary = {}

@export var fireball_y_offset: float = -40.0
@export var fireball_x_offset: float = 40.0
@export var super_freeze_time: float = 0.3
# 📌 招式資料欄位由各角色的子類別腳本（DAVMoveSet / DENMoveSet）管理，
#    在各角色的 .tscn 中把 MoveSet 節點的 Script 設為對應的子類別即可。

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
# RESOURCE HELPERS — SpecialMoveData → MoveData conversion
# ============================================================

## 將 SpecialMoveData resource 轉換為 MoveData，並快取至 special_resources
func _smd_to_move_data(res: Resource) -> MoveData:
	var mid: String = res.get("move_id")
	special_resources[mid] = res
	# 將 AccelerationCurve enum 轉換為字符串
	const CURVE_NAMES = ["none", "accelerate", "decelerate", "three_phase"]
	var curve_int: int = res.get("acceleration_curve") if "acceleration_curve" in res else 0
	var curve_str: String = CURVE_NAMES[clamp(curve_int, 0, CURVE_NAMES.size() - 1)]
	
	# 🔴 讀取 hit_phases（多段招式）
	var hit_phases = res.get("hit_phases") if "hit_phases" in res else []
	var is_multi_hit = res.get("is_multi_hit") if "is_multi_hit" in res else false
	if is_multi_hit and hit_phases.size() > 0:
		Debug.log("[_smd_to_move_data] ✓ Multi-hit detected for '%s': %d phases loaded" % [mid, hit_phases.size()])
		# 🔴 詳細診斷：顯示每個phase的內容
		for i in hit_phases.size():
			var hp = hit_phases[i]
			if hp:
				Debug.log("    [Phase%d] frame=%d, damage=%.1f, hitstun=%d, blockstun=%d, knockback=%.1f" % [
					i, hp.frame, hp.damage, hp.hitstun, hp.blockstun, hp.knockback
				])
			else:
				Debug.log("    [Phase%d] NULL!" % i)
	elif is_multi_hit and hit_phases.size() == 0:
		Debug.log("[_smd_to_move_data] ⚠️  Multi-hit flagged for '%s' but hit_phases is empty!" % mid)
	
	var md = MoveData.new(
		mid,
		res.get("character_requirement"),
		res.get("damage"),
		res.get("knockback"),
		float(res.get("duration_frames")),
		res.get("move_distance"),
		float(res.get("caster_jump_delay_frames")),
		float(res.get("caster_jump_vertical_speed")),
		res.get("is_freeze"),
		res.get("is_projectile"),
		# 優先使用 caster_jump_gravity（新字段），退而使用舊 gravity 字段
		(res.get("caster_jump_gravity") if ("caster_jump_gravity" in res and res.get("caster_jump_gravity") > 0.0) else res.get("gravity")),
		res.get("sound_type"),
		res.get("penetrable"),
		curve_str,
		res.get("stationary_ratio") if "stationary_ratio" in res else 0.0,
		res.get("acceleration_ratio") if "acceleration_ratio" in res else 0.0,
		res.get("deceleration_ratio") if "deceleration_ratio" in res else 0.0,
		res.get("knockfly_gravity") if "knockfly_gravity" in res else 0.0,
		res.get("knockfly_vertical_speed") if "knockfly_vertical_speed" in res else 0.0,
		res.get("knockfly_horizontal_speed") if "knockfly_horizontal_speed" in res else 0.0,
		res.get("hitstun_frames") if "hitstun_frames" in res else 18,
		res.get("blockstun_frames") if "blockstun_frames" in res else 10,
		is_multi_hit,  # 🔴 傳遞 is_multi_hit
		hit_phases  # 🔴 傳遞 hit_phases
	)
	if "projectile_speed" in res:
		md.projectile_speed = res.get("projectile_speed")
	if "knockfly_force_enable" in res:
		md.knockfly_force_enable = res.get("knockfly_force_enable")
	# 出招者升空旗標：Inspector 勾選 caster_jump_enabled，或舊資料有 jump_speed/jump_delay
	if "caster_jump_enabled" in res:
		md.caster_jump_enabled = bool(res.get("caster_jump_enabled"))
	elif md.jump_speed != 0.0 or md.jump_delay > 0.0:
		md.caster_jump_enabled = true
	return md

## export_var 優先；若為 null 則從 fallback_path 載入
## 若 export_var 的 move_id 為空，自動從 fallback_path 檔名推導（如 dav_dpM.tres → dpM）
func _load_smd(export_var, fallback_path: String) -> MoveData:
	var res: Resource = export_var if export_var != null else load(fallback_path)
	if res == null:
		push_warning("[MoveSet] 無法載入招式資料: %s" % fallback_path)
		return null
	if not ("move_id" in res):
		push_warning("[MoveSet] Resource 缺少 move_id 屬性: %s" % fallback_path)
		return null
	# ✅ 自動從 fallback_path 推導 move_id（Inspector 里不填也能正常運作）
	if res.get("move_id") == "" and fallback_path != "":
		var fname: String = fallback_path.get_file().get_basename()  # e.g. "dav_dpM"
		var sep: int = fname.rfind("_")
		var inferred_id: String = fname.substr(sep + 1) if sep >= 0 else fname
		res.set("move_id", inferred_id)
		push_warning("[MoveSet] move_id 未設定—自動推導為 '%s'（建議從 Inspector 輸入）" % inferred_id)
	if res.get("move_id") == "":
		push_warning("[MoveSet] 無法推導 move_id，跳過此招式: %s" % fallback_path)
		return null
	var md = _smd_to_move_data(res)
	var src = "(Inspector)" if export_var != null else fallback_path.get_file()
	Debug.log("[MoveSet] ✓ %s  '%s'  dmg=%.1f hitstun=%d" % [src, md.name, md.damage, md.hitstun])
	return md

func _initialize_move_library() -> void:
	# 基礎通用後備（火球）。各角色子類別調用 super() 後會自動得到此條目。
	move_library["fireball"] = MoveData.new(
		"fireball", "*", 10.0, 80.0, 18.0, 0.0, 0.0, 0.0, false, true, 0.0, "fireball", true, "none", 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 24, 14
	)
	move_library["fireball"].projectile_speed = 800.0
	# 子類別（DAVMoveSet / DENMoveSet）在 super() 之後加入各自的招式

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
	if drive_world and drive_world.has_method("pure_drive_active") \
			and drive_world.pure_drive_active():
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

# ============================================================
# UNIFIED MOVE PROCESSING
# ============================================================

func process_move(delta: float, input_data: Dictionary, is_valid_state: bool) -> bool:
	var world = get_tree().get_first_node_in_group("world")
	if not world:
		push_warning("World node missing")
		return false
	
	# 🔴 【特殊招式 jump 保護】出招者升空招（caster_jump_enabled 或 jump_speed≠0）
	# 即使被擊中也要執行 jump 邏輯；不再硬編碼只看 jump_delay > 0
	if is_spmove and current_move_state.active_move and current_move_state.active_move.is_caster_airborne_move():
		# 只在尚未跳躍時才記錄日誌，避免每幀狂刷
		if not current_move_state.has_jumped:
			var _move_name_log = current_move_state.active_move.name
			var _seat_log = parent.seat if "seat" in parent else "?"
			Debug.log("[DP_PROCESS_JUMP_CALLED] %s: %s | jump_delay=%.2f | jump_timer=%d | caster_jump=%s" % [
				_seat_log, _move_name_log, current_move_state.active_move.jump_delay, current_move_state.jump_timer,
				current_move_state.active_move.caster_jump_enabled
			])
		_process_jump(delta, world, current_move_state.active_move)
	
	# 如果被擊中或被擊飛，停止其他處理
	if FighterState.is_hit_active(parent) or FighterState.is_knockfly_active(parent):
		if is_spmove: stop_special_move()
		return false
	
	# 🔴 【FIX】Special move input should NOT be blocked by landing lock
	# Landing lock (is_landing=true) is primarily to prevent normal attacks during landing
	# But special moves (spm2_pressed, dp_pressed, spm1_pressed, super_pressed) should still be allowed
	# Check if there's any special move input that should bypass landing lock
	var has_special_move_input = (input_data.get("spm2_pressed", false) or 
								input_data.get("spm1_pressed", false) or 
								input_data.get("spm3_pressed", false) or 
								input_data.get("dp_pressed", false) or 
								input_data.get("super_pressed", false) or
								input_data.get("sp214k_pressed", false) or
								input_data.get("sp623k_pressed", false))
	
	# 【衝刺承諾】dash / backdash 視同普通攻擊的不可取消段：發動後必須跑完
	# 全程，期間不得經由這條「特殊招式繞過 landing lock」的旁路出招。
	# is_valid_state（= can_start_ground_attack）本來就擋 dash，但這條旁路
	# 沒有 —— 導致衝刺途中可以直接取消成火球 / DP / 超必殺。
	var is_dash_committed: bool = FighterState.is_dashing_active(parent) or FighterState.is_backdashing_active(parent)
	var can_process_special_input = has_special_move_input and parent.is_on_floor() \
			and not is_dash_committed
	
	if not is_valid_state and not can_process_special_input:
		# DEBUG: Track why input is rejected (for AI)
		if parent.is_ai_controlled and Engine.get_physics_frames() % 30 == 0 and has_special_move_input:
			Debug.log("[MoveSet.process_move REJECT] Frame=%d | is_valid_state=%s can_process_special=%s on_floor=%s" % [
				Engine.get_physics_frames(), is_valid_state, can_process_special_input, parent.is_on_floor()
			])
		return false
	
	# Input triggers
	if _handle_input(input_data, world):
		return true
	
	# If no active move, nothing to process
	if not is_spmove or current_move_state.active_move == null:
		return false
	
	var move = current_move_state.active_move
	
	# Handle projectile spawning
	if move.is_projectile:
		_process_projectile_spawn(delta, world)
	
	# Handle jump logic
	# 🔴 NOTE: Jump logic已在 process_move() 開始時執行（在is_hit檢查之前）
	# 此處已移除重複調用
	
	# 【重要】重力現在由 GravitySystem 統一管理，在 Movement._handle_gravity() 中應用
	# 此處不再重複應用重力，避免計算重複
	# if move.gravity > 0:
	#	_apply_gravity(delta, world, move.gravity)
	
	# Update velocity based on acceleration curve
	if move.acceleration_curve != "none" and current_move_state.total_duration > 0:
		# 🔴 【關鍵修復】elapsed_ratio 現在正確地基於幀數計算（不混亂秒數和幀數）
		var elapsed_frames = current_move_state.total_duration - current_move_state.timer
		var elapsed_ratio = elapsed_frames / current_move_state.total_duration
		
		if move.acceleration_curve == "accelerate":
			# Quadratic acceleration: speed increases from 0 to max
			var speed_multiplier = elapsed_ratio * elapsed_ratio
			parent.fixed_velocity.x = int(current_move_state.initial_speed * speed_multiplier)
		elif move.acceleration_curve == "decelerate":
			# Quadratic deceleration: speed decreases from max to 0
			var remaining_ratio = current_move_state.timer / current_move_state.total_duration
			var speed_multiplier = remaining_ratio * remaining_ratio
			parent.fixed_velocity.x = int(current_move_state.initial_speed * speed_multiplier)
		elif move.acceleration_curve == "three_phase":
			# Three-phase movement: stationary → acceleration → deceleration
			var stat_end = move.stationary_ratio
			var accel_end = stat_end + move.acceleration_ratio
			var decel_end = accel_end + move.deceleration_ratio
			
			if elapsed_ratio < stat_end:
				# Phase 1: Stationary (不動)
				parent.fixed_velocity.x = 0
			elif elapsed_ratio < accel_end:
				# Phase 2: Explosive burst with immediate max speed then deceleration (瞬間爆發最高速然後減速)
				var phase_progress = (elapsed_ratio - stat_end) / move.acceleration_ratio
				# Start at max speed and decelerate throughout
				var remaining = 1.0 - phase_progress
				var speed_multiplier = remaining * remaining  # Quadratic deceleration from max
				parent.fixed_velocity.x = int(current_move_state.initial_speed * (1.0 + speed_multiplier) * 3.5)
			elif elapsed_ratio < decel_end:
				# Phase 3: Deceleration (減速)
				var phase_progress = (elapsed_ratio - accel_end) / move.deceleration_ratio
				var remaining = 1.0 - phase_progress
				var speed_multiplier = remaining * remaining  # Quadratic deceleration
				parent.fixed_velocity.x = int(current_move_state.initial_speed * speed_multiplier * 2.0)
			else:
				# Safety: should not reach here
				parent.fixed_velocity.x = 0
	
	# Update position
	parent.fixed_position.x += int(parent.fixed_velocity.x * delta)
	parent.global_position = world.to_scaled_vector2(parent.fixed_position)
	
	# Update timer (FRAME-BASED)
	current_move_state.timer -= 1
	
	# Check if move is finished
	if current_move_state.timer <= 0:
		# 升空招：timer 結束但人還在空中 → 延長招式狀態，鎖定招式動畫直到落地。
		# 否則 is_spmove 一清掉，is_jumping 會立刻把動畫切成 Jump_*（WOO 623K 的 bug）。
		if _should_defer_stop_while_airborne():
			current_move_state.timer = 1  # 維持 is_spmove，下一幀再檢查落地
			Debug.log("[SPMOVE_AIR_EXTEND] %s: '%s' timer ended but still airborne — keep special until landing" % [
				parent.seat if "seat" in parent else "?",
				move.name if move else "?"
			])
		else:
			stop_special_move()
	
	return true

func _handle_input(input_data: Dictionary, _world: Node) -> bool:
	var controller = parent.get_node_or_null("PlayerController")
	
	# 🔴 【新增】Check for AI-specific special move variant request
	# This allows AI to directly request fireballL/M/H, dpL/M/H, etc. without motion input detection
	var ai_variant = input_data.get("ai_special_variant", "")
	if ai_variant != "":
		if ai_variant.begins_with("fireball"):
			# AI requesting specific fireball variant (L/M/H)
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input("fireball")
					controller.consume_button_input("st_mp")
				start_fireball_variant(ai_variant)
				return true
		elif ai_variant.begins_with("dp"):
			# AI requesting specific DP variant (L/M/H)
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					for dp_key in ["dp", "dpL", "dpM", "dpH"]:
						controller.consume_button_input(dp_key)
					controller.consume_button_input("st_lp")
					controller.consume_button_input("st_mp")
					controller.consume_button_input("st_hp")
				start_dp_variant(ai_variant)
				return true
		elif ai_variant == "powerkk":
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input("powerkk")
					controller.consume_button_input("st_mp")
				start_powerkk()
				return true
		elif ai_variant == "100p":
			if parent.character_id == "DAV" and not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input("100p")
					controller.consume_button_input("st_mk")
				start_100p()
				return true
		elif ai_variant == "spnk":
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input("spnk")
					controller.consume_button_input("st_mk")
				start_spnk()
				return true
		elif ai_variant == "hdk":
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input("hdk")
					controller.consume_button_input("st_mk")
				start_hdk()
				return true
		elif ai_variant == "214K" or ai_variant == "623K":
			# 🔴 【WOO 新招】AI 直接請求 214K / 623K（不需手動輸入方向）
			if not FighterState.is_attacking_active(parent) and not is_spmove:
				if controller:
					controller.consume_button_input(ai_variant)
					# 消耗觸發用的腳按鈕（任意輕/中/重腳皆可觸發）
					controller.consume_button_input("st_lk")
					controller.consume_button_input("st_mk")
					controller.consume_button_input("st_hk")
				if ai_variant == "214K":
					start_214K()
				else:
					start_623K()
				return true
	
	if input_data.get("super_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		# Consume the buffered input
		if controller and controller.has_method("consume_button_input"):
			controller.consume_button_input("super")
		start_super()
		return true
	
	if input_data.get("dp_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		# Consume buffered DP — input may have been recorded as dpM/dpH/dpL/dp
		if controller and controller.has_method("consume_button_input"):
			for dp_key in ["dp", "dpL", "dpM", "dpH"]:
				controller.consume_button_input(dp_key)
			controller.consume_button_input("st_lp")
			controller.consume_button_input("st_mp")
			controller.consume_button_input("st_hp")
		start_dp()
		return true
	
	# 🔴 【WOO 新招】623K（623 + 任意輕/中/重腳）— WOO 專屬
	if input_data.get("sp623k_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		if controller and controller.has_method("consume_button_input"):
			controller.consume_button_input("623K")  # 消耗招式緩衝
			# 同時消耗觸發按鈕（任意腳），避免又觸發普通踢擊
			controller.consume_button_input("st_lk")
			controller.consume_button_input("st_mk")
			controller.consume_button_input("st_hk")
		start_623K()
		return true
	
	# 🔴 【WOO 新招】214K（214 + 任意輕/中/重腳）— WOO 專屬
	if input_data.get("sp214k_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		if controller and controller.has_method("consume_button_input"):
			controller.consume_button_input("214K")  # 消耗招式緩衝
			controller.consume_button_input("st_lk")
			controller.consume_button_input("st_mk")
			controller.consume_button_input("st_hk")
		start_214K()
		return true
	
	if input_data.get("spm2_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		# 【DEBUG】詳細追蹤 spm2 執行
		Debug.log("[MoveSet._handle_input] Frame=%d | %s spm2_pressed=true → start_fireball()" % [
			Engine.get_physics_frames(), parent.name
		])
		# Consume buffered fireball (detected by motion input)
		if controller and controller.has_method("consume_button_input"):
			controller.consume_button_input("fireball")  # Consume the special move buffer
			controller.consume_button_input("st_mp")  # Also consume trigger button
		start_fireball()
		return true

	var _fireball_btns := {"L": "st_lp", "M": "st_mp", "H": "st_hp"}
	for v in ["L", "M", "H"]:
		if input_data.get("fireball%s_pressed" % v, false) and not FighterState.is_attacking_active(parent) and not is_spmove:
			if controller and controller.has_method("consume_button_input"):
				controller.consume_button_input("fireball" + v)
				controller.consume_button_input(_fireball_btns[v])
			start_fireball_variant("fireball" + v)
			return true
	
	# 🔴 【新增 100p 處理】Multi-hit punch (DAV only)
	if input_data.get("100p_pressed", false) and parent.character_id == "DAV" and not FighterState.is_attacking_active(parent) and not is_spmove:
		Debug.log("[MoveSet._handle_input] ✓ 100p_pressed detected! Calling start_100p() | Seat: %s" % parent.seat)
		if controller and controller.has_method("consume_button_input"):
			controller.consume_button_input("100p")  # Consume the special move buffer
			controller.consume_button_input("st_mk")  # Also consume trigger button
		start_100p()
		return true
	
	if input_data.get("spm1_pressed", false) and not FighterState.is_attacking_active(parent) and not is_spmove:
		# Consume appropriate buffered special move
		if controller and controller.has_method("consume_button_input"):
			if parent.character_id == "DAV":
				controller.consume_button_input("powerkk")  # Consume the special move buffer
				controller.consume_button_input("st_mp")  # Also consume trigger button
			elif parent.character_id == "DEN":
				controller.consume_button_input("spnk")  # Consume the special move buffer
				controller.consume_button_input("st_mk")  # Also consume trigger button
			elif parent.character_id == "WOO":
				# 🔴 【WOO 一鍵招式】spmove1 快捷鍵 → 214K（214 + 任意腳）
				controller.consume_button_input("214K")
				controller.consume_button_input("st_lk")
				controller.consume_button_input("st_mk")
				controller.consume_button_input("st_hk")
		
		if parent.character_id == "DAV":
			start_powerkk()
		elif parent.character_id == "DEN":
			start_spnk()
		elif parent.character_id == "WOO":
			start_214K()
		return true
	
	if input_data.get("spm3_pressed", false) and parent.character_id in ["DEN", "WOO"] and not FighterState.is_attacking_active(parent) and not is_spmove:
		if controller and controller.has_method("consume_button_input"):
			if parent.character_id == "DEN":
				# Consume buffered HDK
				controller.consume_button_input("hdk")  # Consume the special move buffer
				controller.consume_button_input("st_mk")  # Also consume trigger button
			elif parent.character_id == "WOO":
				# 🔴 【WOO 一鍵招式】spmove3 快捷鍵 → 623K（623 + 任意腳）
				controller.consume_button_input("623K")
				controller.consume_button_input("st_lk")
				controller.consume_button_input("st_mk")
				controller.consume_button_input("st_hk")
		if parent.character_id == "DEN":
			start_hdk()
		elif parent.character_id == "WOO":
			start_623K()
		return true
	
	return false

func _process_projectile_spawn(_delta: float, _world: Node) -> void:
	# Projectile spawning is now handled via AnimationPlayer Call Method
	# This function is deprecated and can be removed after animation setup
	pass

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
	
	# 讀取速度和戰鬥屬性：優先使用 SpecialMoveData .tres
	var smd = get_special_move_resource(active_move_name)
	if smd != null:
		var ps: float = smd.get("projectile_speed")
		fb.speed = ps if ps > 0.0 else 800.0
		fb.hit_damage = smd.get("damage")
		fb.hit_hitstun = smd.get("hitstun_frames")
		fb.hit_blockstun = smd.get("blockstun_frames")
		fb.hit_knockback = smd.get("knockback")
		Debug.log("[Fireball SPAWN] %s variant=%s speed=%.0f dmg=%.1f hitstun=%d blkstun=%d (Seat=%s)" % [
			parent.name, active_move_name, fb.speed, fb.hit_damage, fb.hit_hitstun, fb.hit_blockstun, parent.seat
		])
	else:
		# Fallback: MoveData wrapper
		var md = move_library.get(active_move_name, null)
		if md:
			fb.speed = md.projectile_speed if md.projectile_speed > 0.0 else 800.0
			fb.hit_damage = md.damage
			fb.hit_hitstun = md.hitstun
			fb.hit_blockstun = md.blockstun
			fb.hit_knockback = md.knockback
			Debug.log("[Fireball SPAWN FALLBACK] %s variant=%s speed=%.0f dmg=%.1f hitstun=%d (Seat=%s)" % [
				parent.name, active_move_name, fb.speed, fb.hit_damage, fb.hit_hitstun, parent.seat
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

func _process_jump(_delta: float, world: Node, move: MoveData) -> void:
	# 🔴 FIX: stop decrementing once jump has fired — prevents timer running to -∞
	if not current_move_state.has_jumped:
		current_move_state.jump_timer -= 1
	
	# Jump 條件：計時到期 + 尚未跳過
	var timer_ready = current_move_state.jump_timer <= 0
	var not_jumped_yet = not current_move_state.has_jumped
	
	var move_name = move.name if move else "unknown"
	var seat = parent.seat if "seat" in parent else "?"
	
	if timer_ready and not_jumped_yet:
		# ✅ jump_speed是邏輯值，乘以SIMULATION_SCALE得到固定點速度
		var scale = world.SIMULATION_SCALE if world else 1000
		parent.fixed_velocity.y = int(move.jump_speed * scale)
		parent.fixed_position.y = world.FLOOR_Y - 1 if world else 199999
		parent.is_jumping = true
		# 升空瞬間也設 just_jumped，避免同幀 GravityHandler / LandingHandler 把速度清零
		if "just_jumped" in parent:
			parent.just_jumped = true
		current_move_state.has_jumped = true
		Debug.log("[DP_JUMP_TRIGGERED] %s: %s | velocity.y=%d | is_on_floor=%s | caster_jump=%s" % [
			seat, move_name, parent.fixed_velocity.y, parent.is_on_floor(),
			move.caster_jump_enabled if move else false
		])
	elif timer_ready and current_move_state.has_jumped:
		pass  # Already jumped
	elif current_move_state.jump_timer > 0 and not current_move_state.has_jumped:
		pass  # Waiting for jump timer

## 升空招 timer 結束後、人還在空中時，暫緩 stop_special_move。
func _should_defer_stop_while_airborne() -> bool:
	if not current_move_state or not current_move_state.active_move:
		return false
	if not current_move_state.active_move.is_caster_airborne_move():
		return false
	if not current_move_state.has_jumped:
		return false
	# 已落地則可正常結束
	if parent.has_method("is_on_floor") and parent.is_on_floor():
		return false
	var world = get_tree().get_first_node_in_group("world") if get_tree() else null
	var floor_y = world.FLOOR_Y if world else 200000
	if "fixed_position" in parent and parent.fixed_position.y >= floor_y and parent.fixed_velocity.y >= 0:
		return false
	return true

func _apply_gravity(delta: float, world: Node, gravity: float) -> void:
	if parent.fixed_position.y < world.FLOOR_Y:
		parent.fixed_velocity.y += int(gravity * delta)
		if parent.fixed_position.y >= world.FLOOR_Y:
			parent.fixed_position.y = world.FLOOR_Y
			parent.fixed_velocity.y = 0
			parent.is_jumping = false
# ============================================================
# UTILITY FUNCTIONS
# ============================================================

func _on_spmove_animation_finished(anim_name: String) -> void:
	# 【除錯】記錄動畫完成時的狀態（幫助診斷過早 stop 問題）
	if anim_name in move_library or anim_name in ["dp", "dpM", "dpH", "dpL"]:
		Debug.log("[ANIM_FINISHED_SPMOVE] '%s' | is_spmove=%s | anim_playing=%s | timer=%d | char=%s" % [
			anim_name, is_spmove, is_spmove_animation_playing,
			current_move_state.timer if current_move_state else -1,
			parent.character_id if parent and "character_id" in parent else "?"])
	if is_spmove_animation_playing and anim_name in move_library:
		# 升空招：動畫播完但人還在空中 → 不結束特殊狀態、不解除 is_special_moving。
		# 否則 is_jumping 會把動畫鎖打開並切成 Jump_*（與 Player 動畫結束路徑一致）。
		if _should_defer_stop_while_airborne():
			Debug.log("[ANIM_FINISHED_SPMOVE] defer stop — caster still airborne on '%s'" % anim_name)
			return

		is_spmove_animation_playing = false
		if "is_special_moving" in parent:
			parent.is_special_moving = false
		
		if current_move_state.timer > 0:
			return
		
		stop_special_move()
		parent.force_update_facing_direction()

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

## Returns the SpecialMoveData resource for the given move_id, or null.
## Use this to read projectile_speed, damage, hitstun_frames etc. that the
## user may have edited in the Godot Inspector.
func get_special_move_resource(move_id: String) -> Resource:
	return special_resources.get(move_id, null)
