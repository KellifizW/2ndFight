class_name Movement extends Node2D

# 角色是程式碼動態生成的（world._spawn_player：scene.instantiate() 後 add_child，
# 沒有編輯器擁有者），root 節點的 `owner` 會是 null —— `owner as Player` 於是
# 得到 null，AI 直接 dash / backdash 分支裡的 `player and player.is_ai_controlled`
# 便永遠短路成 false，AI 前衝/後衝永遠發動不了（人類雙擊路徑不讀 player，
# 所以前衝雙擊不受影響，肉眼很難發現）。編輯器裡實例化的場景 owner 正常。
# 修法：owner 缺失時退回 self —— 繼承鏈 Player extends Fighter extends Movement，
# 動態生成時「this」就是那個 Player 實體。
@onready var player: Player = (owner as Player) if owner is Player else null

var healthbar: Node = null
var world: Node
## Combat HP. The healthbar node only displays this value.
var max_health: float = RoundSim.DEFAULT_MAX_HEALTH
var current_health: float = RoundSim.DEFAULT_MAX_HEALTH

@onready var animation_tree = $AnimationTree
@onready var animation_state = animation_tree.get("parameters/playback") if animation_tree else null
@onready var sprite = $Sprite2D
@onready var animation_player = $AnimationPlayer if has_node("AnimationPlayer") else null
## 前衝煙霧 / 著地煙的「生成點」（Marker2D）。
## 三個角色場景（WOO / DAV / DEN）都放了這個節點，位置可各自微調。
## 要給新角色加：在該角色場景裡拖一個同名 Marker2D 到腳下想要的位置即可，
## 不用改任何程式。位置寫在場景裡而不是寫死在程式裡，是因為每個角色的
## 原點/體型不同，這個偏移本來就該由美術調。
@onready var dash_smoke_point: Marker2D = $DashSmokePoint if has_node("DashSmokePoint") else null

# Handler instances
var input_handler: InputHandler
var animation_manager: AnimationManager
var dash_handler: DashHandler
var jump_handler: JumpHandler
var blocking_handler: BlockingHandler
var facing_handler: FacingHandler
var walk_handler: WalkHandler
var knockfly_handler: KnockflyHandler
var gravity_handler: GravityHandler
var timer_handler: TimerHandler
var landing_handler: LandingHandler

# ── 著地系統 ────────────────────────────
# 【Stage 1 時間域統一】landing 計時器改為 int 物理幀（120 Hz），
# 每個 _physics_process 遞減 1。舊版是 float 秒 `-= delta`，
# 在 hitstop（Engine.time_scale = 0.02）期間 delta 會被縮放，
# 導致著地鎖定時間隨 time_scale 漂移；改幀後與 time_scale 完全無關。
# 純模擬核心第 2 刀：`is_landing` 已刪除，著地鎖 = `landing_lock_frames > 0`
# （`FighterState.is_landing_active`）。
var landing_lock_frames: int = 0  # 物理幀計數（由 TimerHandler 遞減）
var _landing_checkpoint_executed: bool = false  # 【新增】追蹤checkpoint是否已執行，防止重複執行
var _landing_forced_frames: int = 0  # 【新增】追蹤著地強制幀數，確保至少2幀

## 著地開始時的強制鎖定幀數（等價於舊值 2.0/60.0 秒）。
## checkpoint 在第 2 幀就會覆寫它，所以只在 checkpoint 未觸發時才用得到。
const LANDING_FORCED_LOCK_FRAMES: int = TimeFrames.LANDING_FORCED_LOCK_FRAMES
## 著地被輸入中斷時剩餘的幀數（等價於舊的 0.001 秒魔數）。
## 不設 0 的原因：要留 1 幀讓 is_landing 在下一幀才解除，
## JumpHandler 才有機會在該幀處理跳躍延遲。
const LANDING_INTERRUPT_FRAMES: int = TimeFrames.LANDING_INTERRUPT_FRAMES

# ── 基本狀態 ──────────────────────────────
@export var landing_duration: float = 0.2  # 秒（設計師調參用；經 seconds_to_lock_frames 轉幀）
@export var layground_duration: float = 0.2
var is_layground: bool = false
var layground_timer: int = 0  # Frame-based timer
var is_knockfly_animation_finished: bool = false

# ── 蹲姿 ──────────────────────────────────
var was_crouching_last_frame: bool = false
var is_crouching: bool = false
var was_hit_while_crouching: bool = false  # 記錄被擊中時是否處於蹲姿

# ── 跳躍 ──────────────────────────────────
var jump_vertical_speed: float = -2500.0
var jump_horizontal_speed: float = 470.0
var jump_dir: float = 0.0
var jump_delay_timer: int = 0  # Frame-based timer
var just_jumped: bool = false
var is_jumping: bool = false
@export var jump_delay_duration: float = 0.1

# ── 衝刺 ──────────────────────────────────
var is_dashing: bool = false
var is_backdashing: bool = false
var dash_speed: float = 2100.0
var backdash_speed: float = 1000.0
var dash_time: float = 0.35
var backdash_time: float = 0.35
var dash_timer: int = 0  # Frame-based timer
# Stage 1：這是「設計者秒數種子」，不是倒數計時器。double-tap 計數窗口位於
# PlayerController.double_tap_frames（物理幀）與 neutral_timer（DashHandler 由此種子換算）。
var double_tap_window_seconds: float = 0.3
var last_input_dir: int = 0
var pending_dash_dir: int = 0
var neutral_timer: int = 0  # Frame-based timer
# Dash deceleration variables
var dash_initial_speed: float = 0.0
var dash_total_time: float = 0.0

# ── 移動速度 ──────────────────────────────
var walk_speed: float = 360.0
var back_speed: float = 240.0

# ── 击飛物理 ──────────────────────────────
@export_group("Knockfly Physics")
@export var default_knockfly_gravity: float = 6000000.0
@export var default_knockfly_vertical_speed: float = -1000.0
@export var default_knockfly_horizontal_speed: float = 700.0
@export var default_air_friction: float = 200.0
@export var default_knockfly_duration: float = 0.4

var knockfly_gravity: float = 1700000.0
var knockfly_vertical_speed: float = -400.0
var knockfly_horizontal_speed: float = 6000.0
var air_friction: float = 200.0
var knockfly_duration_frames: int = 0  # 原始時長（物理幀），供 PushManager 速度曲線當分母
var knockfly_velocity_x: float = 0.0
var knockfly_accumulated_distance: float = 0.0
var knockfly_max_distance: float = 150.0
var is_knockfly: bool = false
var knockfly_frames: int = 0  # 剩餘物理幀，由 PushManager 每幀 -1（hitstop 期間凍結）
var just_thrown: bool = false
var is_being_thrown: bool = false

# ── 空中受擊 ──────────────────────────────
# 純模擬核心第 2 刀：`is_air_hit_backjump` 已刪除，空中重置 =
# `air_hit_backjump_timer > 0`（`FighterState.is_air_reset_active`）。
var air_hit_backjump_timer: int = 0  # Frame-based timer
@export var air_hit_backjump_speed: float = 400.0
@export var air_hit_backjump_duration: float = 0.2
# Stage 2：`air_hit_backjump_up_speed` / `pending_jump_b_seek` /
# `is_air_hit_knockfly` 已刪除（零讀取或零寫入，且未被任何場景覆寫）。
# 其中 `is_air_hit_knockfly` 從未被設為 true，卻在 PushManager 裡選擇
# knockfly 速度曲線 —— 那條「線性衰減」分支自始不可達，實際永遠走二次衰減。

# ── 傷害與防禦 ────────────────────────────
# 純模擬核心第 2 刀：`is_hit` / `is_blocking` 已刪除。
# 受擊 = hitstun / hitstop 延遲 / 空中重置；格擋 = blockstun_frames > 0。
var hit_lock_frames: int = 0  # 舊 hit_timer 的幀制版；與 hitstun_frames 並行，由 PushManager 遞減
var block_lock_frames: int = 0  # 舊 block_timer 的幀制版；與 blockstun_frames 並行
var is_holding_back: bool = false
var is_crouch_blocking: bool = false
var is_proximity_blocking: bool = false
var is_opponent_proximity: bool = false
var block_type: String = "none"

# ── 推擠系統 ──────────────────────────────
@export_group("Push Parameters")
@export var block_push_distance: float = 250.0
@export var hit_push_distance: float = 250.0
@export var floor_snap_immunity_duration: float = 0.1

var knockback_start_time: float = 0.0  # Knockback開始時間（用於統計）
var hit_push_velocity: float = 0.0
var hit_push_initial_velocity: float = 0.0  # 初始knockback速度 (用於減速計算)

# ── Block Knockback 系統 ────────────────────────────────────────────────
# Stage 2：`initial_blockstun`（秒）與 `block_push_velocity` 這組 @deprecated
# 的秒制推擠變數已刪除 —— 兩者都只被寫入、從無讀取點（實際 block knockback
# 走 block_push_initial_velocity + block_knockback_frames 幀制路徑）。
# `block_push_frames` 保留：test_18 用它釘住「舊 block push 計時器仍是 int」。
var block_push_frames: int = 0  # @deprecated - 實際推擠用 block_knockback_frames

var block_push_initial_velocity: float = 0.0  # Block 推擊初始速度
var is_immune_to_floor_snap: bool = false
var floor_snap_immunity_timer: int = 0  # 物理幀（早已按幀遞減，型別從 float 對齊）

# ── 核心物理 ──────────────────────────────
var fixed_position: Vector2i = Vector2i.ZERO
var fixed_velocity: Vector2i = Vector2i.ZERO
var colbox_half_width: float = 0.0
var colbox_half_height: float = 0.0
var facing_direction: float = 1.0
var prev_position: Vector2 = Vector2()
var was_in_air: bool = false

# ── 狀態旗標 ──────────────────────────────
var is_attacking: bool = false
# Stage 2：`is_push_back` 及其計時器族（push_back_velocity / push_back_frames /
# initial_push_back_frames / push_back_timer）已刪除。
# 理由：全倉庫只有一處寫入且寫的是 `false`（PushManager 的過期分支），
# 沒有任何地方把它設為 true —— 也就是說那條「推開後減速」路徑自始至終
# 不可達，卻仍出現在 Dash/Jump/Walk/AI-dash 五條守衛條件裡當作假的互斥項。
# 移除後這些條件恆等（`not false` = true），行為一幀不變。
var landing_facing_lock: bool = false

# ── 動畫條件（已替換 Crouch 為 cr_down 和 cr_idle） ──
var animation_conditions: Array = [
	"Walk", "cr_down", "cr_idle", "Dash", "Backdash",
	"st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk",
	"cr_lp", "cr_mp", "cr_hp", "cr_lk", "cr_mk", "cr_hk",
	"Jump_F", "Jump_B", "Jump_V",
	"hit", "knockfly", "block", "cr_block",
	"powerkk", "spnk", "fireball", "100p",
	"jump_mp", "jump_mk", "landing", "wakeup", "super", "dp", "hdk", "layground",
	"air_reset", "214K", "623K"
]

var anim_resets: Dictionary = {
	"layground": func(): _reset_layground_with_health_check(),
	"knockfly": func(): _reset_knockfly(),
	"st_mp": func(): _reset_attack()
}

## 「這一幀玩家有沒有下任何可執行的指令」判定用的按鍵鍵名清單。
##
## 只列**動作**輸入（方向由 input_dir 另外判定）。三個著地路徑
## （LandingHandler、Player._enter_landing_state、TimerHandler checkpoint）
## 以前各自抄了一份 or 串，漏鍵就會出現「某個鍵中斷不了著地」的不一致；
## 現在全部走 has_actionable_input()，清單只有這一份。
const ACTIONABLE_INPUT_KEYS: Array = [
	"crouch_pressed",
	"jump_pressed",
	"st_lp_pressed", "st_mp_pressed", "st_hp_pressed",
	"st_lk_pressed", "st_mk_pressed", "st_hk_pressed",
	"spm1_pressed", "spm2_pressed", "spm3_pressed",
	"fireballL_pressed", "fireballM_pressed", "fireballH_pressed",
	"dp_pressed", "super_pressed",
	"dash_pressed", "backdash_pressed",
	"throw_pressed", "100p_pressed",
	"sp214k_pressed", "sp623k_pressed",
]

## 這一幀的輸入字典裡是否含有任何「可執行動作」的輸入（含方向）。
##
## 回傳型別明確為 bool：呼叫端可以安全地用 `var x: bool = ...`。
## 直接把 `input_data.get(...)` 串成 `or` 鏈會得到 Variant，
## GDScript 的靜態分析無法推導型別（`var x := (a or b)` 會編譯失敗：
## "Cannot infer the type of variable because the value doesn't have a set type"）。
static func has_actionable_input(input_data: Dictionary) -> bool:
	if int(input_data.get("input_dir", 0)) != 0:
		return true
	for key in ACTIONABLE_INPUT_KEYS:
		if bool(input_data.get(key, false)):
			return true
	return false

## 秒 → 物理幀數（Stage 1：landing / knockfly 等「舊 float 倒數」族的轉換邊界）。
##
## 為什麼是 floor(s * fps) + 1 而不是 round(s * fps)：
## 舊實作是 `timer = max(0, timer - delta)`，迴圈條件為 `timer > 0`，
## 也就是「要讓 timer 降到 0 需要幾次遞減」。0.2 秒 / (1/120) 數學上是 24，
## 但 24 次浮點相減後殘值為 5.2e-17 > 0，於是實際會多跑第 25 幀。
## 直接用 round() 會得到 24，讓著地整整短一幀 —— 正是「重構期間行為必須不變」
## 要防的漂移。floor()+1 精確重現舊的浮點格數（0.2→25、2/60→5、0.001→1）。
static func seconds_to_lock_frames(seconds: float) -> int:
	if seconds <= 0.0:
		return 0
	var fps: float = float(Engine.physics_ticks_per_second)
	return int(floor(seconds * fps)) + 1

## 秒 → 物理幀數，四捨五入版（Stage 1：設計者秒數「種子」的唯一轉換邊界）。
##
## 適用對象：本來就是 `int(round(sec * 120))` 種子、以每幀 -1 遞減的整數幀計時器
## （dash 0.35→42、跳躍延遲 0.1→12、double-tap 窗口 0.3→36、layground 0.2→24、
## wakeup、attack-movement 位移、空中受擊後跳 0.2→24）。
## 這些計時器從未用 `-= delta` 倒數，舊行為就是「四捨五入到最近幀」，
## 所以收攏時必須保持 round 語義 —— 改用 seconds_to_lock_frames 會無謂地多一幀
## （dash 42→43、double-tap 36→37）。
## 兩個函數分別對應兩族舊語義；全代碼不允許再出現第三種秒→幀算法。
static func seconds_to_frames_nearest(seconds: float) -> int:
	if seconds <= 0.0:
		return 0
	var fps: float = float(Engine.physics_ticks_per_second)
	return int(round(seconds * fps))

## 邏輯幀（60 FPS）→ 物理幀（Stage 1：全代碼唯一的邏輯↔物理轉換點）。
## 其他副本（Fighter.logic_frames_to_physics_frames、ThrowHandler._logic_...）
## 已全部收攏到這裡。幀比 120/60 = 2 在整數輸入下無捨入歧義。
static func logic_frames_to_physics_frames(logic_frames: float) -> int:
	if logic_frames <= 0.0:
		return 0
	var ratio: float = float(Engine.physics_ticks_per_second) / float(60.0)
	return int(round(logic_frames * ratio))

## Stage 1：把秒數 knockfly 時長轉成物理幀，並同步曲線分母。
## 轉換走 seconds_to_lock_frames，重現舊的 `timer -= delta` / `timer > 0` 格數。
func start_knockfly_timer(duration_seconds: float) -> void:
	knockfly_frames = seconds_to_lock_frames(duration_seconds)
	knockfly_duration_frames = knockfly_frames

func _reset_layground() -> void:
	is_layground = false
	is_knockfly = false
	is_knockfly_animation_finished = false
	_update_animation_state(0, false)

func _reset_knockfly() -> void:
	if is_on_floor():
		fixed_velocity = Vector2i.ZERO
		is_knockfly = false
		is_layground = true
		# 轉換 layground_duration（秒）為物理幀（唯一秒→幀邊界 Movement.seconds_to_frames_nearest）
		layground_timer = Movement.seconds_to_frames_nearest(layground_duration) if "layground_duration" in self else 24
		is_knockfly_animation_finished = false
		_update_animation_state(0, false)
	else:
		is_knockfly_animation_finished = true
		if animation_player:
			animation_player.stop()

func _reset_attack() -> void:
	is_attacking = false
	update_facing_direction()
	if has_node("Hitbox/HitShape"):
		$Hitbox/HitShape.disabled = true

func _apply_air_friction(friction_coeff: float, _delta: float) -> void:
	# Delegated to KnockflyHandler 【已改為 frame-based】
	knockfly_handler.apply_air_friction(friction_coeff)

## 在「發動前衝的那一瞬間的位置」生成一團地面煙霧。
##
## 【只有前衝呼叫它】landing / backdash 都不呼叫 —— 那些行動本來就不該有煙。
##
## 煙霧節點掛在 world 底下（不是角色底下），所以它不會跟著身體移動；
## 播完會自己 queue_free()，沒有觸發時畫面上什麼都沒有。
## 角色場景裡沒有 `DashSmokePoint` 這個 Marker2D 就直接不生成。
func spawn_dash_smoke() -> void:
	if dash_smoke_point == null or world == null:
		return
	VFXSmoke.spawn(world, dash_smoke_point.global_position, facing_direction)

## 著地煙霧：遊戲全局特效（不再綁定 WOO）——所有角色著地都會噴。
## 與前衝煙共用同一套「掛在 world、播完自毀」的一次性 VFX 場景；
## 生成點優先取角色場景的 DashSmokePoint，沒放 Marker 的角色退回自身座標
## （腳底），確保任何角色都有著地回饋。
func spawn_landing_smoke() -> void:
	if world == null:
		return
	var origin: Vector2 = dash_smoke_point.global_position if dash_smoke_point != null else global_position
	VFXSmoke.spawn_animation(world, origin, VFXSmoke.LANDING_ANIMATION, facing_direction)

## 跳起煙霧：角色離地的那一瞬間生成（遊戲全局特效，仿照著地煙）。
## 與著地煙 land_smoke 成對 —— 落地噴、離地也噴。生成點優先取角色場景的
## DashSmokePoint（腳底），沒放 Marker 的角色退回自身座標。
func spawn_vjump_smoke() -> void:
	if world == null:
		return
	var origin: Vector2 = dash_smoke_point.global_position if dash_smoke_point != null else global_position
	VFXSmoke.spawn_animation(world, origin, VFXSmoke.VJUMP_ANIMATION, facing_direction)

## 後撤步煙霧：後衝（backdash）發動的那個位置生成（仿照前衝煙 dashsmoke）。
## 與前衝煙同一套「掛在 world、播完自毀」的一次性 VFX 場景；沒有
## DashSmokePoint Marker 的角色直接不生成。
func spawn_bdash_smoke() -> void:
	if dash_smoke_point == null or world == null:
		return
	VFXSmoke.spawn_animation(world, dash_smoke_point.global_position, VFXSmoke.BDASH_ANIMATION, facing_direction)

## 前衝 / 後撤步聲效：播角色場景內的 DashSoundPlayer（assets/audio/dash.mp3）
## 或 BackdashSoundPlayer（bdash.mp3）。所有角色通用；角色場景沒掛對應
## AudioStreamPlayer 節點時靜默略過（同攻擊音效的回退策略）。
## 角色受擊時由 Fighter.take_hit 中斷（AttackSoundResolver.stop_dash_sounds）。
func play_dash_sound(is_backdash: bool) -> void:
	AttackSoundResolver.play_dash_sound(self, is_backdash)

func _ready() -> void:
	world = get_tree().get_first_node_in_group("world")
	var retry_count: int = 0
	while not world and retry_count < 5:
		await get_tree().create_timer(0.1).timeout
		world = get_tree().get_first_node_in_group("world")
		retry_count += 1
	
	# Initialize handlers
	input_handler = InputHandler.new(self)
	animation_manager = AnimationManager.new(self)
	dash_handler = DashHandler.new(self)
	jump_handler = JumpHandler.new(self)
	blocking_handler = BlockingHandler.new(self)
	facing_handler = FacingHandler.new(self)
	walk_handler = WalkHandler.new(self)
	knockfly_handler = KnockflyHandler.new(self)
	gravity_handler = GravityHandler.new(self)
	timer_handler = TimerHandler.new(self)
	landing_handler = LandingHandler.new(self)
	
	if animation_tree:
		animation_tree.active = true
		animation_state.travel("Walk")
	
	if has_node("Pushbox") and $Pushbox.shape is RectangleShape2D:
		var collision_scale: Vector2 = $Pushbox.scale
		colbox_half_width = $Pushbox.shape.size.x * collision_scale.x / 2.0
		colbox_half_height = $Pushbox.shape.size.y * collision_scale.y / 2.0
	
	if animation_player:
		animation_player.speed_scale = 1.0
		animation_player.animation_finished.connect(_on_animation_player_finished)
	
	prev_position = global_position
	fixed_position = Vector2i(int(global_position.x * (world.SIMULATION_SCALE if world else 1000)), world.FLOOR_Y if world else 200000)
	update_facing_direction()
	knockfly_frames = 0
	knockfly_duration_frames = 0
	layground_timer = 0
	is_knockfly_animation_finished = false

func _physics_process(delta: float) -> void:
	# 動態生成的角色 owner 為 null（見 player 宣告）；此時 self 本身就是
	# Player 實體（Player extends Fighter extends Movement）。補齊參考，
	# 否則 AI dash / backdash 分支與日誌的 seat 解析全部拿不到玩家物件。
	if player == null and self is Player:
		player = self as Player
	var input_data: Dictionary = get_input()
	var input_dir: int = input_data["input_dir"]
	var crouch_pressed: bool = input_data["crouch_pressed"]
	var jump_pressed: bool = input_data["jump_pressed"]
	is_crouching = crouch_pressed
	
	var move_set = $MoveSet if has_node("MoveSet") else null
	var is_special_moving: bool = move_set.is_special_moving if move_set and "is_special_moving" in move_set else false
	
	var scale_factor: float = world.SIMULATION_SCALE if world else 1000.0
	var floor_y: int = world.FLOOR_Y if world else 200000
	
	# ── 蹲姿狀態檢測 ──
	# Stage 2：原本這裡有一段 if/else，兩個分支都只是把 `is_crouch_transition_played`
	# 設成 false（外加 `is_crouch_held = true`）。兩個旗標都沒有任何讀取點，
	# 整段等價於單獨更新 was_crouching_last_frame —— 而那才是真正被讀的東西
	# （AnimationManager 用它決定要不要 travel 到 cr_down）。
	was_crouching_last_frame = (is_on_floor() and crouch_pressed and not FighterState.is_blocking_active(self))
	
	# AI-compat B1 slice 3: the whole live movement handler chain
	# (timer/landing/dash/walk/jump/knockfly/gravity, plus the AI
	# direct-dash branch and the tail facing/timer writes below) is
	# retired under pure drive. PureSimCore runs the same handlers
	# on the snapshot in the same order; every field they write is
	# write-back authoritative (LiveShadowCompare MOVEMENT_* fields),
	# and shell side effects (dash/landing/jump smoke, dash sound,
	# wakeup travel) are replayed from pure transitions at
	# write-back. Within-frame live consumers read last frame's
	# pure state, as with slices 1-2. Live integrate stays: it is
	# adapter motion from the write-back velocity, corrected to
	# the pure position at write-back before render. The chain
	# still runs with PURE_DRIVE=0 (complete old shell); deleting
	# the calls outright waits for the hatch to retire (B end).
	var _drive: bool = _pure_drive_active()
	if not _drive:
		timer_handler.handle_timers(delta)
	
	# 【遊戲速度監視】每 120 物理幀輸出一次時間檢查點
	if get_physics_process_delta_time() > 0:
		var frame_time = get_physics_process_delta_time()
		if Engine.get_physics_frames() % 120 == 0 and name == "Player_A":
			var expected_time = Time.get_ticks_msec() / 1000.0
			Debug.vlog("[GAME SPEED] @%.2f秒 | Δt=%.5f(%.1f FPS) | Expected: 1/120" % [
				expected_time, frame_time, 1.0 / max(frame_time, 0.0001)
			])
	
	# AI-compat B1 slice 2: live blocking-stance sampling is
	# retired under pure drive. PureSimCore runs the same
	# BlockingHandler on the snapshot (same input, same order
	# before landing/dash/walk), and is_holding_back /
	# is_crouch_blocking / is_proximity_blocking are write-back
	# authoritative, so the live write only fought write-back
	# within the frame. Within-frame live consumers (walk
	# proximity stop, take_hit block decision, animation
	# resolve) now read last frame's pure stance; hit/block
	# booking already lagged pure by one frame (A3), so
	# take_hit's block decision now matches the pure booking
	# frame instead of re-sampling a newer input. It still runs
	# with PURE_DRIVE=0, keeping the escape hatch a complete
	# old shell; deleting the handler call outright waits until
	# the hatch itself is retired (stage B end).
	if not _drive:
		blocking_handler.handle_blocking(input_dir, is_special_moving)
	
	# 【關鍵修復】著地處理必須在 dash 之前，以清除 dash 相關狀態
	# 否則著地時的輸入會触發遺留的 pending_dash_dir
	if not _drive:
		landing_handler.handle_landing(input_data, floor_y, delta)
	
	# 🔴 【FIX】Check for AI direct dash request (dash_pressed flag)
	# AI cannot simulate complex double-tap pattern, so we allow direct trigger
	# 【關鍵】Only use dash_pressed/backdash_pressed for AI - human players use dash_handler's double-tap detection
	var has_dash_pressed = (player and player.is_ai_controlled and input_data.get("dash_pressed", false))
	var has_backdash_pressed = (player and player.is_ai_controlled and input_data.get("backdash_pressed", false))
	# Stage 2 切片 4：AI 的前衝與後衝現在**共用同一條**守衛 FighterState.can_dash。
	# 切片 3 時前衝已收攏，但後衝仍用一條手寫展開（`_ai_backdash_can_dash`），
	# 而那條展開**漏掉了 `not is_crouching`** —— 與前衝分支 / DashHandler 都不一致：
	# 蹲下時 AI 仍會後衝。切片 3 為守「行為一幀不變」保留舊式並記錄，本切片統一修：
	# 兩條 AI 路徑與人類雙擊路徑（DashHandler 內部同樣呼叫 can_dash）現在讀同一份
	# 定義，蹲下時 AI 後衝被正確擋下。這是切片 3 披露的刻意行為修正，由 test_35 釘住。
	var _ai_can_dash: bool = FighterState.can_dash(self, is_special_moving)
	if not _drive and (has_dash_pressed or has_backdash_pressed) and _ai_can_dash:
		var ai_dash_started: String = MovementSim.try_ai_dash(
			self, input_dir, scale_factor, is_special_moving, has_dash_pressed, has_backdash_pressed
		)
		if ai_dash_started == MovementSim.DASH_FORWARD:
			spawn_dash_smoke()
			play_dash_sound(false)
		elif ai_dash_started == MovementSim.DASH_BACK:
			spawn_bdash_smoke()
			play_dash_sound(true)
	else:
		# Normal double-tap dash detection. Also the fall-through when an AI
		# dash flag is set but can_dash is false, matching the old if/elif/else.
		if not _drive:
			dash_handler.handle_dash(input_dir, scale_factor, is_special_moving)
	
	if not _drive:
		walk_handler.handle_walk(input_dir, scale_factor, is_special_moving)
		jump_handler.handle_jump(jump_pressed, input_dir, scale_factor, floor_y, is_special_moving)
		knockfly_handler.handle_knockfly_layground(delta, floor_y)
		gravity_handler.handle_gravity(delta, move_set)
	
	MovementSim.integrate(self, delta)
	
	global_position = world.to_scaled_vector2(fixed_position) if world else Vector2(float(fixed_position.x) / 1000.0, float(fixed_position.y) / 1000.0)
	
	# 【新增調試】跳躍軌跡追蹤
	if FighterState.is_jumping_active(self) and Engine.get_physics_frames() % 5 == 0:
		var seat_name = player.seat if player and "seat" in player else "?"
		Debug.vlog("[JUMP TRAJECTORY] Frame=%d | Seat=%s | Y=%d | Vel.y=%d | jump_delay_timer=%d | on_floor=%s" % [
			Engine.get_physics_frames(),
			seat_name,
			fixed_position.y,
			fixed_velocity.y,
			jump_delay_timer,
			is_on_floor()
		])
	
	if not _drive and just_jumped and fixed_velocity.y > 0:
		just_jumped = false
	
	if not _drive and floor_snap_immunity_timer > 0:
		# 🔴 【關鍵修復】floor_snap_immunity_timer 是幀數，需轉换為幀數逅減 跟頭（不是 delta）
		floor_snap_immunity_timer -= 1
		if floor_snap_immunity_timer <= 0:
			is_immune_to_floor_snap = false
	
	var is_landing_state: bool = FighterState.is_landing_active(self)
	if not (FighterState.is_attacking_active(self) or landing_facing_lock or is_landing_state):
		if not _drive:
			update_facing_direction()
	if not _drive and is_on_floor() and was_in_air and not is_landing_state and not is_special_moving and not FighterState.is_jumping_active(self) and not landing_facing_lock:
		update_facing_direction()
	was_in_air = not is_on_floor()
	if not _drive and is_on_floor() and prev_position.x != global_position.x and not is_special_moving and not is_landing_state and not FighterState.is_jumping_active(self) and not landing_facing_lock:
		update_facing_direction()
	
	prev_position = global_position
	
	if not ("landing_lock_frames" in self and self.landing_lock_frames > 0) and not FighterState.is_layground_active(self):
		_update_animation_state(input_dir, crouch_pressed)
	
	post_physics_process(delta)

func _on_animation_player_finished(anim_name: String) -> void:
	if anim_name in anim_resets:
		anim_resets[anim_name].call()
	if anim_name == "cr_down":
		if animation_state:
			animation_state.travel("cr_idle")

func is_on_floor() -> bool:
	return MovementSim.is_on_floor(self, world.FLOOR_Y if world else 200000)

func get_input() -> Dictionary:
	return input_handler.get_input()

func update_hitbox_position() -> void:
	pass

func post_physics_process(_delta: float) -> void:
	pass

func get_facing_multiplier() -> float:
	return facing_direction

func get_is_dashing() -> bool:
	return FighterState.is_dashing_active(self)

func get_is_backdashing() -> bool:
	return FighterState.is_backdashing_active(self)

func get_is_attacking() -> bool:
	return FighterState.is_attacking_active(self)

func get_is_hit() -> bool:
	return FighterState.is_hit_active(self)

func get_is_knockfly() -> bool:
	return FighterState.is_knockfly_active(self)

func _set_facing(new_facing: float) -> void:
	facing_handler.set_facing(new_facing)

func update_facing_direction() -> void:
	facing_handler.update_facing_direction()

func _set_animation_conditions(target_state: String, on_floor: bool, crouch_input: bool) -> void:
	animation_manager.set_animation_conditions(target_state, on_floor, crouch_input)

func _compute_target_state(_dir_x: float, crouch_input: bool, on_floor: bool, anim_jump_dir: float) -> String:
	return animation_manager.compute_target_state(_dir_x, crouch_input, on_floor, anim_jump_dir)

func _update_animation_state(dir_x: float, crouch_input: bool) -> void:
	animation_manager.update_animation_state(dir_x, crouch_input)

func _reset_layground_with_health_check() -> void:
	knockfly_handler.reset_layground_with_health_check()


func _pure_drive_active() -> bool:
	return world != null and world.has_method("pure_drive_active") \
		and world.pure_drive_active()


func apply_health_damage(damage: float) -> float:
	# A2 default drive: PureSimCore already booked this damage
	# and write-back set current_health to the pure value. The
	# old live hit path still runs for signals/VFX/sound, but
	# subtracting again would double-apply for one frame (and
	# could transiently cross 0 and trigger KO slow-mo) before
	# write-back restores it. HP is pure-authoritative.
	if _pure_drive_active():
		sync_healthbar_display()
		return current_health
	current_health = RoundSim.apply_damage(current_health, damage, max_health)
	sync_healthbar_display()
	return current_health


func reset_health() -> void:
	current_health = max_health
	sync_healthbar_display()


func is_health_depleted() -> bool:
	return RoundSim.is_defeated(current_health)


func sync_healthbar_display() -> void:
	if healthbar != null and "current_health" in healthbar:
		healthbar.current_health = current_health
