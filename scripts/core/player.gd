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


func _ensure_json_box_driver() -> void:
	json_display._ensure_json_box_driver()


func json_clip_length_seconds(clip_name: String) -> float:
	return json_display.json_clip_length_seconds(clip_name)


func sync_combat_clock(advance: bool) -> void:
	json_display.sync_combat_clock(advance)


func _capture_sprite_rest_pose() -> void:
	json_display._capture_sprite_rest_pose()


func _record_actual_method_event(method_name: String) -> void:
	actual_method_events.append({
		"method": method_name,
		"anim": str(animation_state.get_current_node()) if animation_state else "",
		"physics_frame": Engine.get_physics_frames(),
	})


# ── Fireball 生成方法（由動畫 Call Method 調用）──
func _spawn_fireball() -> void:
	_record_actual_method_event("_spawn_fireball")
	# 🟢 【強化除錯】Call Method 觸發時加入詳細信息
	var debug_seat = seat if seat else "unknown"
	var anim_player = get_node_or_null("AnimationPlayer")
	var current_anim = anim_player.current_animation if anim_player else "none"
	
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

# ── 動畫重置分類（Phase 4 優化）──
# Stage 2 切片 2：GROUND_ATTACK_ANIMS / AIR_ATTACK_ANIMS 已收攏到
# FighterState.GROUND_ATTACK_IDS / AIR_ATTACK_IDS（同一份清單，不再各抄一份）。
const JUMP_ANIMS = ["jump_v", "Jump_V", "Jump_F", "Jump_B"]
const SPECIAL_ANIMS = ["fireball", "powerkk", "spnk", "dp", "hdk",
				   "fireballL", "fireballM", "fireballH",
				   "dpL", "dpM", "dpH",
				   "214K", "623K"]

func _ready() -> void:
	for a in FighterState.GROUND_ATTACK_IDS + FighterState.AIR_ATTACK_IDS:
		ATTACK_TABLE[a] = attack_data.get_attack(a)
	super._ready()
	world = get_tree().get_first_node_in_group("world")
	if animation_tree:
		animation_tree.animation_finished.connect(_on_animation_tree_finished)
		animation_tree.active = true
		animation_state.travel("Walk")
		_ensure_json_box_driver()
	_capture_sprite_rest_pose()
	AttackSoundResolver.apply_json_sounds(self)
	
	# Reconnect animation_player to use Player's override
	if animation_player:
		# Get all connections
		var connections = animation_player.animation_finished.get_connections()
		for connection in connections:
			# Disconnect all existing connections to avoid duplicates
			animation_player.animation_finished.disconnect(connection["callable"])
		# Connect to Player's override
		animation_player.animation_finished.connect(_on_animation_player_finished)
		if startup_logs:
			Debug.log("[PLAYER READY] Connected animation_player.animation_finished to Player's handler | Seat: ", seat)
	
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

func _on_animation_tree_finished(anim_name: StringName) -> void:
	if anim_name == "layground" and FighterState.is_layground_active(self):
		if is_health_depleted():
			return
		is_layground = false
		# Stage 2 切片 8：不再寫 `is_wakeup` —— 下面種入的 `wakeup_timer`
		# 就是起身狀態本身（`FighterState.is_wakeup_active`）。
		fixed_velocity = Vector2i.ZERO
		# Set wakeup timer from JSON clip length (seconds → physics frames via Movement)
		var wakeup_duration: float = json_clip_length_seconds("wakeup")
		if wakeup_duration > 0.0:
			# Stage 1：秒→幀統一經唯一邊界 Movement.seconds_to_frames_nearest
			wakeup_timer = Movement.seconds_to_frames_nearest(wakeup_duration)
			Debug.log("[WAKEUP DEBUG] wakeup_duration: %.3fs -> wakeup_timer: %d frames @120 FPS physics" % [wakeup_duration, wakeup_timer])
		else:
			wakeup_timer = 60  # 1.0 second = 60 frames @60FPS logic = 120 frames @120 FPS physics
		animation_state.travel("wakeup")

# Override parent's animation finished handler to use player_anim_resets
func _on_animation_player_finished(anim_name: String) -> void:
	"""動畫完成回調（Phase 4 優化：使用分類判斷）"""
	var seat_str = seat if seat else "?"
	var is_special_move = move_set and move_set.has_move_id(move_set.get_active_move_name()) if move_set else false
	var frames_since_last = Engine.get_physics_frames() - last_executed_attack_frame
	Debug.log("[✓ ANIM_FINISHED] '%s' | Seat: %s | F=%d | is_spmove=%s | is_attacking=%s | since_last=%d physF(%.1f logicF)" % [anim_name, seat_str, Engine.get_physics_frames(), is_special_move, FighterState.is_attacking_active(self), frames_since_last, frames_since_last / 2.0])
	
	# Attack/air/special/throw resets are pure-timer authoritative;
	# animation-finished callbacks must not clear attack state
	# ahead of the pure clock (parent anim_resets would reset
	# st_mp attack state). Jump/landing display resets stay live.
	if anim_name in JUMP_ANIMS:
		Debug.log("  → Jump reset")
		_reset_jump_state()
	elif anim_name == "landing":
		Debug.log("  → Landing reset")
		_reset_landing_anim()
	elif anim_name in FighterState.GROUND_ATTACK_IDS \
			or anim_name in FighterState.AIR_ATTACK_IDS \
			or anim_name in SPECIAL_ANIMS \
			or anim_name in ["throw_enter", "throw_seq"] \
			or (move_set and move_set.has_move_id(str(anim_name))):
		Debug.log("  → Pure-drive: reset owned by pure core")
	else:
		# 如果不在上述分類中，調用父類方法
		Debug.log("  → Parent handler")
		super._on_animation_player_finished(anim_name)

func _reset_jump_state() -> void:
	"""跳躍動畫結束重置"""
	# 【重點】如果正在著地期間，不要修改landing狀態
	if FighterState.is_landing_active(self) and landing_lock_frames > 0:
		return
	
	if is_on_floor():
		is_jumping = false
		_enter_landing_state("AIR LANDING DEBUG")

func _reset_landing_anim() -> void:
	"""著地動畫結束重置"""
	# 【重點】如果在強制2幀期間，不要重置
	if _landing_forced_frames < 2:
		return

	# 【Stage 1 不變量】landing 狀態的唯一權威計時是 TimerHandler 的幀計數器
	# （每物理幀 -1，歸零時才清 is_landing）。landing 動畫（DAV/DEN 皆 0.2s）
	# 會在 lock 歸零前幾幀先播完：若在這裡提前清 is_landing，會留下
	# 「is_landing=false 但 landing_lock_frames>0」的殘留鎖 —— 不只凍結
	# _update_animation_state（它只看 lock>0），也讓著地時長取決於動畫
	# wall-clock 而非物理幀。動畫先播完時停在最後一幀，等 TimerHandler
	# 遞減到 0 時統一收尾（與輸入中斷著地的收尾路徑完全相同）。
	if FighterState.is_landing_active(self) and landing_lock_frames > 0:
		Debug.log("[LANDING_ANIM_EARLY_FINISH] lock=%df remains; TimerHandler will finish landing" % landing_lock_frames)
		return

	# 【重點】landing_lock_frames 由 TimerHandler 統一管理，不在這裡重置
	has_air_attacked = false
	var input_data = get_input()
	_update_animation_state(0, input_data.crouch_pressed)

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

## 進入著地狀態（Stage 1：統一原本散落在三處的相同 8 行 pattern）。
##
## 原本 player.gd 有三段一字不差的複製：空中重置、on-floor 分支、跳躍動畫結束。
## 任何一處漏改都會造成著地行為不一致 —— 這正是 Stage 1 要消滅的耦合。
## LandingHandler._handle_normal_landing 另有一份變體（多了 neutral_timer 等重置），
## 保持獨立，因為它額外負責清 pending_dash_dir 與播放粒子。
##
## debug_tag 只影響 log 前綴，不影響行為。
func _enter_landing_state(debug_tag: String) -> void:
	var input_data = get_input()

	# 【關鍵修正】與 LandingHandler 一致：著地瞬間若玩家已有輸入，
	# 直接跳過 landing 動畫與鎖定時間（零硬直）。物理/旗標重置已由呼叫端完成。
	#
	# 判定走 Movement.has_actionable_input()（唯一鍵名清單，回傳型別為 bool）。
	# 原本這裡是一長串 `input_data.get(...) or ...` 並用 `:=` 推導型別，
	# 但 Dictionary.get() 的靜態型別是 Variant，整條 or 鏈同樣是 Variant，
	# GDScript 會直接編譯失敗（Cannot infer the type of "has_immediate_input"），
	# 造成 player.gd 整個腳本載入不了 —— 遊戲一啟動就壞。
	var has_immediate_input: bool = Movement.has_actionable_input(input_data)

	if has_immediate_input:
		Debug.log("[%s] input detected at landing — skipping landing state entirely (no stun)" % debug_tag)
		landing_lock_frames = 0
		landing_facing_lock = false
		_landing_checkpoint_executed = false
		_landing_forced_frames = 0
		# 【與 LandingHandler 對齊】跳過著地狀態時沒有 landing 動畫結束回呼
		# （_reset_landing_anim），空中攻擊旗標必須在這裡自行清乾淨，
		# 否則 has_air_attacked 會殘留到下一次跳躍前，讓 WalkHandler/AttackExecutor
		# 誤判角色「這一跳已經攻擊過」。
		is_air_attacking = false
		has_air_attacked = false
		# 確保 animation tree 是激活的（可能因上次 landing 被停掉）
		if animation_tree and not animation_tree.active:
			animation_tree.active = true
		# 這一幀不會再由 landing 分支更新動畫，直接把動畫狀態推到輸入對應的狀態，
		# 避免殘留跳躍動畫一幀。
		_update_animation_state(int(input_data.get("input_dir", 0)), bool(input_data.get("crouch_pressed", false)))
		return

	landing_lock_frames = LANDING_FORCED_LOCK_FRAMES
	landing_facing_lock = false
	_landing_checkpoint_executed = false
	_landing_forced_frames = 0
	# 【面向規則】與 LandingHandler._handle_normal_landing 一致：
	# 著地「開始」不翻面。cross-up 後的翻面統一由 TimerHandler 在
	# landing_lock_frames 歸零（著地動畫播完）那一刻執行。
	# 這裡原本的 force_update_facing_direction() 會繞過所有鎖，
	# 造成「還沒完成著地就轉身」。
	Debug.log("[%s] landing lock set | forced lock: %df" % [debug_tag, landing_lock_frames])
	_update_animation_state(input_data.input_dir, input_data.crouch_pressed)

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
