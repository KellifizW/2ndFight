class_name Player extends Fighter

# AI-compat B2 final slice: escape hatch retired (2026-12-27).
# Player is a pure-drive adapter only: input sampling (get_input),
# JSON display drive (boxes/sprite/VFX/combat clock), animation-
# finished display resets, facing display, fireball spawn event,
# handler wiring. PureSimCore owns all combat/movement state;
# LiveShadowCompare writes it back and mirrors handler state.
# The old live attack orchestration (_execute_attack, reset_*,
# stop_attack, cancel writes, tail timers) is deleted, together
# with the PURE_DRIVE=0 branches in HitCombat/PushManager/Movement.

signal hit_detected(target: String, stun_duration: float, is_blocked: bool, was_in_stun: bool)

@export var character_data: CharacterData      # 在角色場景中拖入對應的 .character.tres
@export var is_ai_controlled: bool = false
@export var corner_push_distance: float = 250.0
# Stage 2：`cancel_window_duration`（秒）已刪除 —— 取消窗口早已改為純
# Call Method 軌道驅動（CancelWindowHandler 的 open/close），沒有計時器讀它。
@export var skip_pushbox: bool = false
@export var attack_data: AttackData
@export var throw_data: ThrowData
@export var startup_logs: bool = false
# 普通攻擊喊聲播放機率（0.0～1.0）。在角色場景 Inspector 調整即可，不需改程式。
@export_range(0.0, 1.0, 0.05) var attack_grunt_chance: float = 0.5

var ATTACK_TABLE: Dictionary = {}
# Stage 2 切片 2：攻擊 id 清單已收攏到 FighterState（原本這裡的 _ATTACK_NAMES
# 與下面的 GROUND/AIR_ATTACK_ANIMS 是三份互相重疊的抄本）。

# Stage 2：`powerkk_blockstun` 已刪除（零讀取；powerkk 的 blockstun 走招式數據）。

@onready var move_set = $MoveSet if has_node("MoveSet") else null
@onready var player_controller = $PlayerController if has_node("PlayerController") else null

# 新增 Handlers (Phase 1-4 重構)
@onready var shadow_sync_handler: ShadowSyncHandler = null
@onready var attack_movement_handler: AttackMovementHandler = null
@onready var cancel_window_handler: CancelWindowHandler = null
@onready var attack_executor: AttackExecutor = null
@onready var hit_response_handler: HitResponseHandler = null
@onready var throw_handler: ThrowHandler = null

# 新增：由 world.gd 動態生成時設定，決定這個角色是左邊還是右邊玩家
var seat: String = "player_a"  # "player_a" 或 "player_b"

# JSON display drive adapter (B2 slice 2): event dispatch, boxes,
# sprite/VFX and combat clocks live in JsonDisplayDrive. The forwarding
# properties below keep the Player-facing API (tests, HitCombat,
# HitResponseHandler) unchanged.
var json_display: JsonDisplayDrive = JsonDisplayDrive.new(self)
var actual_method_events: Array = []
var shadow_json_events: Array:
	get: return json_display.shadow_json_events
	set(value): json_display.shadow_json_events = value
var shadow_debug_last_anim: String:
	get: return json_display.shadow_debug_last_anim
	set(value): json_display.shadow_debug_last_anim = value
var shadow_debug_last_frame: float:
	get: return json_display.shadow_debug_last_frame
	set(value): json_display.shadow_debug_last_frame = value
var shadow_debug_polls: int:
	get: return json_display.shadow_debug_polls
	set(value): json_display.shadow_debug_polls = value
var box_shadow_mismatches: Array:
	get: return json_display.box_shadow_mismatches
	set(value): json_display.box_shadow_mismatches = value
var box_shadow_checks: int:
	get: return json_display.box_shadow_checks
	set(value): json_display.box_shadow_checks = value
var json_box_anim: String:
	get: return json_display.json_box_anim
	set(value): json_display.json_box_anim = value
var json_box_logic_frame: int:
	get: return json_display.json_box_logic_frame
	set(value): json_display.json_box_logic_frame = value
var combat_clock: CombatClock:
	get: return json_display.combat_clock
var landing_clock: CombatClock:
	get: return json_display.landing_clock
# C2 display pose (pure snapshot, applied by LiveShadowCompare).
var display_anim_name: String:
	get: return json_display.display_anim_name
var display_anim_clip: String:
	get: return json_display.display_anim_clip
var display_anim_frame: int:
	get: return json_display.display_anim_frame
var display_anim_pos: float:
	get: return json_display.display_anim_pos
var display_anim_node: String:
	get: return json_display.display_anim_node
var display_anim_box_frame: int:
	get: return json_display.display_anim_box_frame

# 角色唯一 ID（例如 "DAV" 或 "DEN"），用來判斷特殊招式
var character_id: String:
	get: return character_data.short_id if character_data else "UNKNOWN"

# Fireball 管理：追蹤當前活躍的 fireball 實例（同一時間只能有一個）
var active_fireball: Node = null

# ── 攻擊重複執行防護 (Attack Repetition Prevention) ──
# 【FIX】業界標準：防止同一攻擊在相鄰幀中重複執行
# 根本原因：reset_attack_state() 後，同一幀仍可被重新觸發
# 解決方案：鎖定上一次執行的攻擊，在新動畫完全開始前拒絕重複
var last_executed_attack: String = ""  # Track which attack was just executed (e.g., "st_hp")
## 出招流水號：每次 _execute_attack() 成功執行 +1。用來識別「同一次揮拳」，
## 讓 HitResponseHandler 能擋掉單次攻擊對同一目標的重複命中。
var attack_instance_id: int = 0
## 🔍 Debug counter for CI diagnostics（成功執行過幾次普通攻擊，不影響行為）。
var debug_attack_execution_count: int = 0
var last_executed_attack_frame: int = -999  # Frame when it was executed
# 【修復】鎖定改為 1 物理幀（只防止真正的同幀重複執行）
# 原為 2 造成可感知的鎖定間隔（玩家進行快速連按時有明顯頓感）
var attack_execution_lock_frames: int = 1  # Minimum frames between same attack re-execution

# ── 狀態旗標 ─────────────────────
# Stage 2：`current_mode` 已刪除（只有 world.reset_players() 寫入，零讀取）。
var attack_type: String = "none"
## Last input sampled by get_input(); read by LiveShadowCompare only.
var last_shadow_input: Dictionary = {}
# Stage 2 切片 7：`is_wakeup_locked` 已刪除 —— 它與 `is_wakeup` 是**永遠同時**
# 寫入/清除的重複對（4 個寫入點全部成對），兩個 bool 表達的是同一個 WAKEUP 狀態。
# Stage 2 切片 8：`is_wakeup` 本身也刪除了 —— 它與 `wakeup_timer` 永遠同步
# （進入時種入正值、倒數歸零那一幀清除），所以 WAKEUP 的唯一權威回到
# 計時器本身：`wakeup_timer > 0`（唯一定義見 `FighterState.is_wakeup_active`）。
# 這是 README「Next slices」表裡 wakeup 族的摺疊目標，也是核心三檔旗標 31 → 30。
var is_air_attacking: bool = false
var is_special_moving: bool = false
var has_air_attacked: bool = false
var attack_duration_timer: int = 0  # Frame-based timer for attack duration
var attack_start_frame: int = -1  # 🟢 Frame when attack started (120 FPS physics frame)
var wakeup_timer: int = 0  # Frame-based timer for wakeup duration
var is_facing_locked: bool = false
# Stage 2：`_was_in_hitstop` 已刪除（死旗標；唯一的讀取點是一段兩個分支
# 皆為空操作的 hitstop 邊緣偵測，見 _physics_process 裡的說明）。

var special_input_data: Dictionary = {
	"spm1_pressed": false,
	"spm2_pressed": false,
	"dp_pressed": false,
	"super_pressed": false
}

# ── JSON display drive adapter (B2 slice 2) ──
# Implementation moved to JsonDisplayDrive; these wrappers and the
# property forwarding above keep the Player-facing API unchanged.
func _poll_json_event_shadow() -> void:
	json_display._poll_json_event_shadow()


func get_character_json() -> CharacterJsonData:
	return json_display.get_character_json()


func drive_json_boxes_from_animation_state() -> void:
	json_display.drive_json_boxes_from_animation_state()


func sync_json_sprite_from_animation_state() -> void:
	json_display.sync_json_sprite_from_animation_state()


func json_clip_length_seconds(clip_name: String) -> float:
	return json_display.json_clip_length_seconds(clip_name)


func _capture_sprite_rest_pose() -> void:
	json_display._capture_sprite_rest_pose()


func _record_actual_method_event(method_name: String) -> void:
	actual_method_events.append({
		"method": method_name,
		"anim": display_anim_name,
		"physics_frame": Engine.get_physics_frames(),
	})


# ── Fireball 生成方法（由動畫 Call Method 調用）──
func _spawn_fireball() -> void:
	_record_actual_method_event("_spawn_fireball")
	# 🟢 【強化除錯】Call Method 觸發時加入詳細信息
	var debug_seat = seat if seat else "unknown"
	var current_anim = display_anim_name
	
	Debug.log("[_spawn_fireball CALLED] Seat=%s | Current animation='%s' | is_spmove=%s | active_move=%s | frame=%d" % [
		debug_seat,
		current_anim,
		move_set.is_spmove if move_set else "?",
		move_set.current_move_state.active_move.name if (move_set and move_set.current_move_state.active_move) else "null",
		Engine.get_physics_frames()
	])
	
	# 通知 FrameBar call method 已被觸發
	var frame_bar = get_tree().get_first_node_in_group("frame_bar_" + debug_seat) if debug_seat else null
	if frame_bar and frame_bar.has_method("on_fireball_call_method_triggered"):
		frame_bar.on_fireball_call_method_triggered()
	
	if move_set and move_set.has_method("execute_fireball_spawn"):
		move_set.execute_fireball_spawn()
	else:
		Debug.log("[_spawn_fireball] ⚠️ MoveSet not found or doesn't have execute_fireball_spawn! (Seat=%s)" % debug_seat)

# (C2: animation-finished display resets deleted with the tree drive.)

func _ready() -> void:
	for a in FighterState.GROUND_ATTACK_IDS + FighterState.AIR_ATTACK_IDS:
		ATTACK_TABLE[a] = attack_data.get_attack(a)
	super._ready()
	world = get_tree().get_first_node_in_group("world")
	# C2: display follows the pure snapshot pose; the
	# AnimationTree stays inactive (node kept for C3 deletion)
	# and AnimationPlayer plays nothing.
	if animation_tree:
		animation_tree.active = false
	_capture_sprite_rest_pose()
	AttackSoundResolver.apply_json_sounds(self)
	
	# 🟢 【新增】設置 metadata 讓 FrameBar 可以找到玩家的 seat
	set_meta("player_seat", seat)
	
	add_to_group("players")
	if player_controller:
		player_controller.player_seat = seat  # ← 這一行一定要加！
	skip_pushbox = false
	
	# 初始化 Handlers (Phase 1-2 重構)
	_initialize_handlers()
	
	var ui_root = get_tree().get_first_node_in_group("ui")
	if ui_root:
		healthbar = ui_root.get_node("PlayerAHealthbar" if seat == "player_a" else "PlayerBHealthbar")
		sync_healthbar_display()
		
func set_input_data(data: Dictionary) -> void:
	special_input_data = data

func get_throw_data() -> Dictionary:
	if throw_data:
		return throw_data.get_throw_data()
	return {}

var default_input: Dictionary = {
	"input_dir": 0,
	"crouch_pressed": false,
	"jump_pressed": false,
	"st_lp_pressed": false,
	"st_mp_pressed": false,
	"st_hp_pressed": false,
	"st_lk_pressed": false,
	"st_mk_pressed":  false,
	"st_hk_pressed": false,
	"spm1_pressed": false,
	"spm2_pressed": false,
	"dp_pressed": false,
	"super_pressed": false
}

func _record_shadow_input(input: Dictionary) -> Dictionary:
	last_shadow_input = input
	return input


func get_input() -> Dictionary:
	# Stage 2 切片 4：吞輸入判定收攏到 FighterState.is_input_locked
	# （knockfly / wakeup / hit / layground / 摔投發起 / 被摔投）。
	# 刻意不含 blockstun —— 格擋硬直中仍允許緩衝反擊輸入（既有行為）。
	#
	# Stage 4 補丁：吞輸入路徑回傳的字典也必須帶 attack_type / character_id 鍵，
	# 與 AI merge 路徑、人類 get_input_data() 路徑形狀一致 —— 否則下游
	# （check_cancel、frame test 斷言）在 hitstun 等鎖定期間會看到「缺鍵」，
	# 被解讀成兩條輸入路徑分岔。值為 "none" 本就是鎖定期的語意（什麼都不能出）。
	if FighterState.is_input_locked(self):
		var locked_input: Dictionary = default_input.duplicate()
		locked_input["attack_type"] = "none"
		locked_input["character_id"] = character_id
		return _record_shadow_input(locked_input)
	if is_ai_controlled:
		var ai = $AIBehavior if has_node("AIBehavior") else null
		if ai and ai.has_method("get_ai_input"):
			var ai_input: Dictionary = default_input.duplicate()
			ai_input.merge(ai.get_ai_input(), true)
			# Stage 4：AI 路徑的 input 字典原本不帶 `attack_type`，導致人類獨佔
			# 的 hit-confirm cancel（check_cancel 讀 input_data.attack_type）對
			# CPU 失效 —— 這是 Stage 2 切片 2 披露的 finding #3。
			# 先補 character_id 再呼叫 resolve_attack_type()：優先級鏈對 DAV/DEN
			# 的 spm1/spm3 分流（powerkk / spnk / hdk / dp shortcut）依賴
			# character_id，順序反了會讓 AI 的攻擊型別誤判為普通拳腳或 "none"。
			# 邏輯與人類路徑共用同一份優先級表（17 行鏈）。
			ai_input["character_id"] = character_id
			ai_input["attack_type"] = PlayerController.resolve_attack_type(ai_input)
			return _record_shadow_input(InputFrame.from_dict(ai_input).to_dict())
		push_warning("[Player] %s is AI-controlled but AIBehavior input provider is unavailable" % seat)
		return _record_shadow_input(default_input.duplicate())
	if player_controller:
		var data = player_controller.get_input_data()
		var sample: Dictionary = InputSampler.sample_device(seat)
		data.super_pressed = bool(sample.get("super_key_held", false))
		data.merge(special_input_data, true)

		return _record_shadow_input(InputFrame.from_dict(data).to_dict())
	return _record_shadow_input(default_input.duplicate())

# Override take_hit to clear attack timer when getting hit
func take_hit(
	hitstun_duration: int = 18,
	blockstun_duration: int = 10,
	damage: float = 10.0,
	skip_push: bool = false,
	force_knockfly: bool = false,
	knockfly_params: Dictionary = {},
	knockback_distance: float = -1.0
) -> void:
	# Clear attack timer when getting hit
	attack_duration_timer = 0
	# Call parent implementation
	super.take_hit(hitstun_duration, blockstun_duration, damage, skip_push, force_knockfly, knockfly_params, knockback_distance)

func _physics_process(delta: float) -> void:
	_poll_json_event_shadow()
	if has_node("InputManager"):
		$InputManager.update_input()

	# Hitstop: the action layer freezes whole. PureSimCore owns
	# attack/movement state under drive; the live shell only
	# samples input (recorded for the pure step and input buffer)
	# and refreshes the display animation.
	# (InputManager.update_input() stays above so inputs pressed
	# during hitstop are still buffered for after the freeze.)
	if _is_in_hitstop():
		return

	super._physics_process(delta)
	if not world: return

	var input_data = get_input()
	input_data.merge(special_input_data, true)

	if not (landing_lock_frames > 0):
		_update_animation_state(input_data.input_dir, input_data.crouch_pressed)

# Stage 2 切片 5/6：死路徑 _physics_process_jump 與動畫鏈第二份抄本
# _compute_target_state 覆寫已刪除（見 git 歷史）；動畫唯一定義在
# FighterState.animation_for()。
func _update_animation_state(dir_x: float, crouch_input: bool) -> void:
	super._update_animation_state(dir_x, crouch_input)

# ═══════════════════════════════════════════════════════════
# 取消窗口系統（純 Call Method Track - Option 1）
# ═══════════════════════════════════════════════════════════
# 這些方法會被 AnimationPlayer 的 Call Method Track 調用
# open_cancel_window 時開啟，close_cancel_window 時關閉，不需要 timer

# 準備取消窗口（由動畫軌道調用，等待擊中確認）
# allowed_moves: 允許取消成的招式陣列，例如 ["powerkk", "fireball"]
func _open_cancel_window(_allowed_moves: Array = []) -> void:
	_record_actual_method_event("_open_cancel_window")
	# Cancel window is pure state, mirrored onto the handler at
	# write-back; the animation track event is display-only here.

# 關閉取消窗口（由動畫軌道調用）
func _close_cancel_window() -> void:
	_record_actual_method_event("_close_cancel_window")

# ═══════════════════════════════════════════════════════════

func get_facing_multiplier() -> float:
	return super.get_facing_multiplier()

func update_facing_direction() -> void:
	if is_facing_locked: return
	super.update_facing_direction()

## 這一刻是否正處於 hitstop（擊中定格）。
## 定格期間角色的「行動層」整段凍結：不得出招、不得推進攻擊移動 / 計時器。
func _is_in_hitstop() -> bool:
	var w = world if world else get_tree().get_first_node_in_group("world")
	var slowmo = w.get_node_or_null("SlowMoController") if w else null
	return slowmo != null and bool(slowmo.is_hit_slowmo)


func force_update_facing_direction() -> void:
	if facing_handler:
		facing_handler.update_facing_direction(true)

# _process 已移除 - 陰影同步由 ShadowSyncHandler 處理

# ══════════════════════════════════════════════════════════════════
# ── Handler 初始化 (Phase 1-2 重構) ──
# ══════════════════════════════════════════════════════════════════

func _initialize_handlers() -> void:
	"""初始化所有 Handlers (Phase 1-3)"""
	# Phase 1: ShadowSyncHandler
	var shadow_handler = ShadowSyncHandler.new()
	shadow_handler.name = "ShadowSyncHandler"
	add_child(shadow_handler)
	shadow_sync_handler = shadow_handler
	
	# Phase 2: AttackMovementHandler
	var movement_handler = AttackMovementHandler.new()
	movement_handler.name = "AttackMovementHandler"
	add_child(movement_handler)
	attack_movement_handler = movement_handler
	
	# Phase 2: CancelWindowHandler
	var cancel_handler = CancelWindowHandler.new()
	cancel_handler.name = "CancelWindowHandler"
	add_child(cancel_handler)
	cancel_window_handler = cancel_handler
	
	# Phase 3: AttackExecutor
	var executor = AttackExecutor.new(self)
	executor.name = "AttackExecutor"
	add_child(executor)
	attack_executor = executor
	
	# Phase 4: HitResponseHandler
	var hit_handler = HitResponseHandler.new(self)
	hit_handler.name = "HitResponseHandler"
	add_child(hit_handler)
	hit_response_handler = hit_handler

	# Phase 5: ThrowHandler
	var handler_throw = ThrowHandler.new()
	handler_throw.name = "ThrowHandler"
	add_child(handler_throw)
	throw_handler = handler_throw
	throw_handler.set_player(self)
	
	if startup_logs:
		Debug.log("[Player] Handlers 初始化完成 (Phase 1-5) | Seat: ", seat)
