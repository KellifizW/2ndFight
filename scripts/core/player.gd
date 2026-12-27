class_name Player extends Fighter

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

# Stage 3 優先 3b：JSON 事件正式 dispatch（method tracks 已刪除）。
# shadow_json_events 係 JSON 話應該觸發嘅事件，actual_method_events
# 係 AnimationPlayer method track 真正觸發嘅事件，frame test 比對兩者。
var _json_event_dispatcher: JsonEventDispatcher = null
var shadow_json_events: Array = []
var actual_method_events: Array = []
var shadow_debug_last_anim: String = ""
var shadow_debug_last_frame: float = -1.0
var shadow_debug_polls: int = 0
# Boxes 影子（Issue #78）：JSON boxes 與 live .tscn 軌道逐幀比對，只記錄。
var _character_json: CharacterJsonData = null
var box_shadow_mismatches: Array = []
var box_shadow_checks: int = 0
## Last JSON box pose written by JsonBoxDriver. Combat overlap reads this
## snapshot so it matches the CollisionShape2D state Area2D used to flush.
var json_box_anim: String = ""
var json_box_logic_frame: int = 0
## JSON combat clock. Events, boxes, sprites, and VFX read this instead of
## the AnimationTree playhead. AnimationTree remains a display shell.
var combat_clock: CombatClock = CombatClock.new()
var landing_clock: CombatClock = CombatClock.new()
var _combat_clock_started: bool = false
# Scene rest pose for JSON sprite drive. Clips such as air_reset write
# rotation / flip_h; later clips often omit those tracks, so the drive
# must restore the rest pose before applying the current clip.
var _sprite_rest_captured: bool = false
var _anim_sprite_rest_scale: Vector2 = Vector2.ONE
var _anim_sprite_rest_offset: Vector2 = Vector2.ZERO
var _sprite2d_rest_scale: Vector2 = Vector2.ONE
var _sprite2d_rest_offset: Vector2 = Vector2.ZERO
var _last_sprite_clip: String = ""
const BOX_NODE_PATHS: Dictionary = {
	"hitbox": "Hitbox/HitShape",
	"hurtbox": "Hurtbox/HurtShape",
	"attack_hurtbox": "Hurtbox/AttackHurtShape",
	"proximitybox": "Proximitybox/ProxShape",
	"pushbox": "Pushbox",
	"throw_hit": "ThrowBox/ThrowHit",
	"throw_hurt": "ThrowBox/ThrowHurt",
}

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

# ── 重置函式 ─────────────────────
func reset_attack_state() -> void:
	# 【FIX】記錄上次執行的攻擊及其幀數，用於防止同幀重複執行
	if attack_type != "none" and attack_type != "":
		var frames_elapsed = Engine.get_physics_frames() - last_executed_attack_frame
		last_executed_attack = attack_type
		last_executed_attack_frame = Engine.get_physics_frames()
	
	is_attacking = false
	attack_type = "none"
	attack_duration_timer = 0
	attack_start_frame = -1  # 🟢 重置攻擊開始幀
	if cancel_window_handler:
		cancel_window_handler.reset()
	if attack_movement_handler:
		attack_movement_handler.stop_movement()
	update_facing_direction()
	# 获取当前真实的输入状态，保持蹲状态
	var input_data = get_input()
	_update_animation_state(0, input_data.crouch_pressed)

func reset_landing_state() -> void:
	# 【重點】如果在強制2幀期間，不要重置
	if self._landing_forced_frames < 2:
		return
	
	self.landing_lock_frames = 0
	self.landing_facing_lock = false
	self.update_facing_direction()
	# 获取当前真实的输入状态，保持蹲状态
	var input_data = get_input()
	_update_animation_state(0, input_data.crouch_pressed)

func reset_air_state() -> void:
	# 【重點】如果正在著地期間，不要修改landing狀態
	if FighterState.is_landing_active(self) and self.landing_lock_frames > 0:
		return
	
	if not self.is_on_floor():
		self.is_air_attacking = false
		self.is_attacking = false
		self.attack_type = "none"
		var air_input_data = get_input()
		self._update_animation_state(air_input_data.input_dir, air_input_data.crouch_pressed)
		return
	
	if self.is_on_floor():
		self.is_air_attacking = false
		self.has_air_attacked = false
		self.is_jumping = false
		self.just_jumped = false
		self.is_attacking = false
		self.attack_type = "none"
		if self.world:
			self.fixed_position.y = self.world.FLOOR_Y
			self.global_position = self.world.to_scaled_vector2(self.fixed_position)
		self.fixed_velocity.y = 0
		_enter_landing_state("AIR LANDING DEBUG")

func reset_special_state() -> void:
	var move_name = move_set.get_active_move_name() if move_set and move_set.has_method("get_active_move_name") else "UNKNOWN"
	var seat_str = seat if seat else "?"
	Debug.log("[RESET_SPECIAL] Move '%s' | Seat: %s" % [move_name, seat_str])
	
	if move_set and move_set.is_spmove:
		move_set.stop_special_move()
	is_facing_locked = false
	is_special_moving = false  # 🟢 【除錯修正】確保清除 is_special_moving
	
	force_update_facing_direction()
	
	# 获取当前真实的输入状态，保持蹲状态
	var input_data = get_input()
	_update_animation_state(0, input_data.crouch_pressed)

# ── Stage 3 優先 3a：JSON 事件影子調度 ──
func _poll_json_event_shadow() -> void:
	if _json_event_dispatcher == null:
		var json_data: CharacterJsonData = CharacterJsonData.load_for_character(character_id)
		if json_data == null:
			return
		_character_json = json_data
		_json_event_dispatcher = JsonEventDispatcher.new(json_data)
	# Match the old playhead sample: apply clip changes first, poll events
	# on the current logic frame, then advance for the next sample.
	sync_combat_clock(false)
	var pose: Dictionary = combat_clock.pose()
	var anim_name: String = str(pose.get("anim", ""))
	if anim_name != "":
		var logic_frame: float = float(pose.get("logic_frame", 0.0))
		shadow_debug_last_anim = anim_name
		shadow_debug_last_frame = logic_frame
		shadow_debug_polls += 1
		_drive_vfx_for_current_pose()
		for ev: Dictionary in _json_event_dispatcher.poll(anim_name, logic_frame):
			ev["physics_frame"] = Engine.get_physics_frames()
			shadow_json_events.append(ev)
			# Stage 3 優先 3b：JSON 事件正式 dispatch，method tracks 已刪除。
			var method_name: String = str(ev.get("method", ""))
			if method_name != "" and has_method(method_name):
				callv(method_name, ev.get("args", []))
		_drive_sprite_for_current_pose()
	sync_combat_clock(true)


## Boxes follow the AnimationTree pose. The tree uses IDLE callback mode, so
## this runs from JsonBoxDriver._process after the tree has updated.
func get_character_json() -> CharacterJsonData:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(character_id)
	return _character_json


func drive_json_boxes_from_animation_state() -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(character_id)
	if _character_json == null:
		return
	sync_combat_clock(false)
	var pose: Dictionary = combat_clock.pose()
	var anim_name: String = str(pose.get("anim", ""))
	if anim_name == "":
		return
	var logic_frame: int = int(pose.get("frame", 0))
	json_box_anim = anim_name
	json_box_logic_frame = logic_frame
	_poll_box_shadow(anim_name, logic_frame)


func _poll_box_shadow(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		return
	for box_name: String in BOX_NODE_PATHS:
		var node: CollisionShape2D = get_node_or_null(BOX_NODE_PATHS[box_name]) as CollisionShape2D
		if node == null:
			continue
		var expected: Dictionary = _character_json.get_box_at_frame(anim_name, box_name, logic_frame)
		# Boxes 切換：JSON 正式驅動，.tscn box tracks 已刪除。
		_drive_box(node, expected)
		# Golden trace records not disabled, even when the scene default
		# HitShape has no rectangle (DAV idle/walk).
		var live_active: bool = not node.disabled
		box_shadow_checks += 1
		if bool(expected.get("active", false)) != live_active:
			_record_box_mismatch(anim_name, logic_frame, box_name, "active", expected.get("active"), live_active)
			continue
		if not live_active:
			continue
		var expected_pos: Vector2 = expected.get("position", Vector2.ZERO)
		if node.position.distance_to(expected_pos) > 0.01:
			_record_box_mismatch(anim_name, logic_frame, box_name, "position", expected_pos, node.position)
		var rect: RectangleShape2D = node.shape as RectangleShape2D
		var expected_size: Vector2 = expected.get("size", Vector2.ZERO)
		if rect != null and expected_size != Vector2.ZERO and rect.size.distance_to(expected_size) > 0.01:
			_record_box_mismatch(anim_name, logic_frame, box_name, "size", expected_size, rect.size)


func _drive_box(node: CollisionShape2D, expected: Dictionary) -> void:
	# Old box tracks kept writing position while the shape was disabled.
	# Golden trace compares hitbox_x/y on those inactive frames too.
	node.position = expected.get("position", node.position)
	if not bool(expected.get("active", false)):
		node.disabled = true
		return
	node.disabled = false
	var expected_size: Vector2 = expected.get("size", Vector2.ZERO)
	var shape_id: String = str(expected.get("shape_id", ""))
	if expected_size != Vector2.ZERO:
		var rect: RectangleShape2D = node.shape as RectangleShape2D
		if rect == null:
			rect = RectangleShape2D.new()
			node.shape = rect
		if rect.size != expected_size:
			rect.size = expected_size
	elif shape_id == "":
		# Scene default with no shape (DAV idle HitShape): keep the node
		# enabled, but drop any leftover attack rectangle.
		node.shape = null

## Apply the JSON sprite for the current combat-clock pose.
## Hitstop calls this after advance(0) so the flushed hit pose is visible
## on the same frame the tree freezes.
func sync_json_sprite_from_animation_state() -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(character_id)
	if _character_json == null:
		return
	sync_combat_clock(false)
	_drive_sprite_for_current_pose()
	_drive_vfx_for_current_pose()


func _ensure_json_box_driver() -> void:
	if animation_tree == null or has_node("JsonBoxDriver"):
		return
	var driver: Node = _JsonBoxDriver.new()
	driver.name = "JsonBoxDriver"
	driver.player = self
	add_child(driver)
	move_child(driver, animation_tree.get_index() + 1)


class _JsonBoxDriver extends Node:
	var player: Player

	func _process(_delta: float) -> void:
		# AnimationTree uses IDLE callback mode, so the pose used by the
		# golden-trace snapshot is the one written on the idle frame.
		if player != null:
			player.sync_combat_clock(false)
			player.drive_json_boxes_from_animation_state()


func _drive_sprite_for_current_pose() -> void:
	var pose: Dictionary = _sprite_playback_pose()
	if pose.is_empty():
		return
	_drive_sprite(str(pose.get("anim", "")), int(pose.get("frame", 0)))
	_drive_vfx(str(pose.get("anim", "")), int(pose.get("frame", 0)))


## Landing turns AnimationTree off and plays AnimationPlayer directly.
## Sprite drive must follow the landing clip clock; the inactive tree still
## reports the previous node (often Walk), which would show idle instead
## of the landing pose.
func _sprite_playback_pose() -> Dictionary:
	var pose: Dictionary = landing_clock.pose() if _landing_display_active() else combat_clock.pose()
	if str(pose.get("anim", "")) == "":
		return {}
	return pose


func _landing_display_active() -> bool:
	return animation_tree != null and not animation_tree.active \
		and animation_player != null and str(animation_player.current_animation) != ""


## Clip identity still comes from the display shell. Timing does not.
func _combat_display_clip() -> String:
	if animation_state == null:
		return combat_clock.clip
	return str(animation_state.get_current_node())


func json_clip_length_seconds(clip_name: String) -> float:
	var json_data: CharacterJsonData = get_character_json()
	if json_data == null or clip_name == "":
		return 0.0
	return json_data.get_animation_length_seconds(clip_name)


func sync_combat_clock(advance: bool) -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(character_id)
	var clip_name: String = _combat_display_clip()
	if clip_name != "":
		if not _combat_clock_started or clip_name != combat_clock.clip:
			var length_clip: String = _json_clip_for_tree_node(clip_name)
			combat_clock.start(clip_name, _character_json, length_clip)
			_combat_clock_started = true
		elif advance and not _is_in_hitstop():
			var ticks: float = float(Engine.physics_ticks_per_second)
			if ticks <= 0.0:
				ticks = 120.0
			combat_clock.advance(60.0 / ticks)
	_sync_landing_clock(advance)


func _sync_landing_clock(advance: bool) -> void:
	if not _landing_display_active():
		if landing_clock.clip != "":
			landing_clock.clip = ""
			landing_clock.logic_frame = 0.0
		return
	var clip_name: String = str(animation_player.current_animation)
	if clip_name != landing_clock.clip:
		landing_clock.start(clip_name, _character_json, clip_name)
	elif advance and not _is_in_hitstop():
		var ticks: float = float(Engine.physics_ticks_per_second)
		if ticks <= 0.0:
			ticks = 120.0
		landing_clock.advance(60.0 / ticks)


func _capture_sprite_rest_pose() -> void:
	if _sprite_rest_captured:
		return
	var anim_sprite: Node = get_node_or_null("AnimatedSprite2D")
	if anim_sprite:
		_anim_sprite_rest_scale = anim_sprite.scale
		_anim_sprite_rest_offset = anim_sprite.offset
	var sprite_2d: Node = get_node_or_null("Sprite2D")
	if sprite_2d:
		_sprite2d_rest_scale = sprite_2d.scale
		_sprite2d_rest_offset = sprite_2d.offset
	_sprite_rest_captured = true


func _reset_sprite_pose_for_clip() -> void:
	_capture_sprite_rest_pose()
	var anim_sprite: Node = get_node_or_null("AnimatedSprite2D")
	if anim_sprite:
		anim_sprite.rotation = 0.0
		anim_sprite.flip_h = false
		anim_sprite.flip_v = false
		anim_sprite.scale = _anim_sprite_rest_scale
		anim_sprite.offset = _anim_sprite_rest_offset
	var sprite_2d: Node = get_node_or_null("Sprite2D")
	if sprite_2d:
		sprite_2d.rotation = 0.0
		sprite_2d.flip_h = false
		sprite_2d.flip_v = false
		sprite_2d.scale = _sprite2d_rest_scale
		sprite_2d.offset = _sprite2d_rest_offset


func _drive_sprite(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		return
	# Sprite pose follows the AnimationTree playhead. When hitstop sets
	# process_mode = DISABLED, that playhead stays put, so the JSON sprite
	# stays on the frozen frame instead of advancing on its own clock.
	# Tree node names are not JSON clip names: Walk is a blend of idle /
	# move_f / move_b, and Dash / Jump_* differ from dash / jump_* only
	# by case. Looking up the raw node name leaves idle, walk, dash, and
	# jump sprites frozen on the scene default or the previous attack pose.
	var clip_name: String = _json_clip_for_tree_node(anim_name)
	# Reset only when the clip changes. Hitstop jitter writes sprite
	# offset every frame; wiping it on every drive would cancel the shake.
	if clip_name != _last_sprite_clip:
		_reset_sprite_pose_for_clip()
		_last_sprite_clip = clip_name
	var anim: Dictionary = _character_json.get_animation(clip_name)
	var tracks: Dictionary = anim.get("sprite_tracks", {}) as Dictionary
	_apply_sprite_tracks(get_node_or_null("AnimatedSprite2D"), tracks.get("animated_sprite", {}), logic_frame)
	_apply_sprite_tracks(get_node_or_null("Sprite2D"), tracks.get("sprite2d", {}), logic_frame)


func _drive_vfx_for_current_pose() -> void:
	var pose: Dictionary = _sprite_playback_pose()
	if pose.is_empty():
		return
	_drive_vfx(str(pose.get("anim", "")), int(pose.get("frame", 0)))


func _drive_vfx(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(character_id)
	if _character_json == null:
		return
	if get_node_or_null("spawnfire") == null:
		return
	var clip_name: String = _json_clip_for_tree_node(anim_name)
	_apply_vfx_node("spawnfire/ball", clip_name, logic_frame)
	_apply_vfx_node("spawnfire/tail", clip_name, logic_frame)


func _apply_vfx_node(node_path: String, clip_name: String, logic_frame: int) -> void:
	var node: Node = get_node_or_null(node_path)
	if node == null or _character_json == null:
		return
	var props: Dictionary = _character_json.get_vfx_props_at_frame(clip_name, node_path, logic_frame)
	if props.has("position"):
		var pos_raw: Variant = props["position"]
		if typeof(pos_raw) == TYPE_ARRAY:
			var pos_arr: Array = pos_raw as Array
			if pos_arr.size() >= 2:
				node.set("position", Vector2(float(pos_arr[0]), float(pos_arr[1])))
	if props.has("one_shot"):
		node.set("one_shot", bool(props["one_shot"]))
	if props.has("emitting"):
		node.set("emitting", bool(props["emitting"]))


## Map an AnimationTree state-machine node onto the character JSON clip
## that actually holds sprite_tracks. Combat / golden-trace still read the
## tree node name; only the sprite drive needs the clip alias.
func _json_clip_for_tree_node(tree_node: String) -> String:
	if tree_node == "Walk":
		var blend: float = 0.0
		if animation_tree:
			blend = float(animation_tree.get("parameters/Walk/blend_position"))
		# Blend points sit at -1 / 0 / 1. Scene defaults can be a small
		# non-zero leftover (DAV/WOO store about -0.16), which is still idle.
		if blend >= 0.5:
			return "move_f"
		if blend <= -0.5:
			return "move_b"
		return "idle"
	match tree_node:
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
			return tree_node


func _apply_sprite_tracks(node: Node, props: Dictionary, logic_frame: int) -> void:
	if node == null:
		return
	for prop: String in props:
		var chosen: Variant = null
		var found: bool = false
		for key_var: Variant in props[prop]:
			var key: Dictionary = key_var as Dictionary
			if int(key.get("frame", 0)) <= logic_frame:
				chosen = key.get("value")
				found = true
			else:
				break
		if not found:
			continue
		if chosen is Array and (chosen as Array).size() == 2:
			var arr: Array = chosen as Array
			if prop == "frame_coords":
				node.set(prop, Vector2i(int(arr[0]), int(arr[1])))
			else:
				node.set(prop, Vector2(float(arr[0]), float(arr[1])))
		else:
			node.set(prop, chosen)

func _record_box_mismatch(anim_name: String, logic_frame: int, box_name: String, field: String, expected: Variant, live: Variant) -> void:
	if box_shadow_mismatches.size() < 50:
		box_shadow_mismatches.append({
			"anim": anim_name, "logic_frame": logic_frame, "box": box_name,
			"field": field, "expected": str(expected), "live": str(live),
			"physics_frame": Engine.get_physics_frames(),
		})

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

# ── 輸入輔助函數（取代 3 處重複的 6-button OR 檢查）──────────────────────────
static func _has_any_input(d: Dictionary) -> bool:
	return d.input_dir != 0 or d.crouch_pressed or d.jump_pressed \
		or d.st_lp_pressed or d.st_mp_pressed or d.st_hp_pressed \
		or d.st_lk_pressed or d.st_mk_pressed or d.st_hk_pressed \
		or d.spm1_pressed or d.spm2_pressed or d.dp_pressed

static func _has_attack_input(d: Dictionary) -> bool:
	return d.st_lp_pressed or d.st_mp_pressed or d.st_hp_pressed \
		or d.st_lk_pressed or d.st_mk_pressed or d.st_hk_pressed \
		or d.get("throw_pressed", false)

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
	hit_detected.connect(_on_hit_detected)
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

		# 【NEW】Check for throw interrupt: if throw buffered while attacking regular move, cancel it
		# This handles the case where throw is detected AFTER st_lk started in the same frame
		if data.get("throw_pressed", false) and not FighterState.is_throw_in_progress(self):
			Debug.log("[THROW INTERRUPT] Frame=%d Seat=%s | Throw detected while attacking '%s', will interrupt" % [
				Engine.get_physics_frames(), seat, attack_type
			])
			# Don't return yet - let Player decide in attack logic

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

func _pure_drive_active() -> bool:
	var w = world if world else get_tree().get_first_node_in_group("world")
	return w != null and w.has_method("pure_drive_active") \
		and w.pure_drive_active()


func _physics_process(delta: float) -> void:
	_poll_json_event_shadow()
	if has_node("InputManager"):
		$InputManager.update_input()

	# ══════════════════════════════════════════════════════════════
	# 🟢 Hitstop：角色的「行動層」整段凍結
	# ══════════════════════════════════════════════════════════════
	# 定格期間這個角色不得再做任何**新**動作。舊版只凍結了動畫與少數計時器，
	# 但下面這一整段（攻擊移動、摔投、MoveSet、攻擊執行、取消判定）仍然每個
	# 物理幀照跑 —— 於是在定格期間：
	#   1. 攻擊者會繼續往前滑（attack movement 沒被凍結），Hitbox 也還開著，
	#      有機會在同一次揮拳中重新命中對手；
	#   2. 任何在定格期間通過守衛的攻擊執行都會呼叫 animation_state.travel()，
	#      而 AnimationTree 此時是 MANUAL（凍結中），travel 只會排隊，
	#      **等 hitstop 結束的那一幀才一次生效** —— 玩家看到的就是
	#      「打中之後，定格一結束，同一招又自己放了一次」。
	# hitstop_frames 設得越大（例如 60），這兩條路徑的時間窗越長，
	# 所以問題在高 hitstop 值才穩定重現。定格就是定格：整段跳過。
	#
	# （InputManager.update_input() 刻意留在上面：定格期間仍要記錄輸入歷史，
	#   讓玩家可以在定格中預輸入下一招，解凍後才由 InputBuffer 正常吐出來。）
	if _is_in_hitstop():
		return

	# AI-compat B1 slice 4: live attack orchestration
	# (AttackMovement/ThrowHandler/cancel/MoveSet.process_move/
	# AttackExecutor + attack/wakeup tail timers) is retired
	# under pure drive. PureSimCore models normals/crouch/air,
	# generic specials, super, throw phases and cancel; attack
	# fields + MoveSet/cancel/throw handler state are mirrored
	# at write-back and shell side effects (whoosh/grunt,
	# special sound/freeze, animation travel, input-buffer
	# consumption, AI commitment clear) replay from pure
	# transitions there. PURE_DRIVE=0 keeps the complete old
	# shell; deleting the calls waits for the hatch to retire.
	var _drive: bool = _pure_drive_active()

	# ── 攻擊移動處理（必須在 super._physics_process 之前，確保速度在應用前被設置） ──
	if not _drive and attack_movement_handler:
		attack_movement_handler.process_movement(delta)
	
	super._physics_process(delta)
	if not world: return

	# Handle air attack landing
	# 【重點】檢查是否已經由 LandingHandler 處理
	if not _drive and FighterState.is_air_attacking_active(self) and is_on_floor() and not FighterState.is_landing_active(self):
		is_air_attacking = false
		has_air_attacked = false
		is_jumping = false
		just_jumped = false
		is_attacking = false
		attack_type = "none"
		if world:
			fixed_position.y = world.FLOOR_Y
			global_position = world.to_scaled_vector2(fixed_position)
		fixed_velocity.y = 0
		_enter_landing_state("ON FLOOR LANDING DEBUG")

	var input_data = get_input()
	input_data.merge(special_input_data, true)

	if not _drive and throw_handler:
		throw_handler.handle_throw(delta, input_data)

	# 移除：這段邏輯會在取消判定前清空按鈕，導致 attack_type 無法正確檢測
	# if input_data.spm2_pressed or input_data.dp_pressed or input_data.spm1_pressed or input_data.super_pressed:
	#     input_data.st_mp_pressed = false
	#     input_data.st_mk_pressed = false

	# Stage 2 切片 2：出招守衛的唯一定義在 FighterState（原本這裡與下面
	# 「著地攻擊取消」後的重算版是兩份抄本，fighter.gd 的舊入口還有第三份變體）。
	var is_valid_ground_state: bool = FighterState.can_start_ground_attack(self)

	if not _drive and move_set and move_set.is_spmove:
		is_attacking = false
		attack_type = "none"
		input_data.st_lp_pressed = false
		input_data.st_mp_pressed = false
		input_data.st_hp_pressed = false
		input_data.st_lk_pressed = false
		input_data.st_mk_pressed = false
		input_data.st_hk_pressed = false

	# 取消判定：必須在清空按鈕輸入之前檢查！
	if not _drive and FighterState.is_attacking_active(self) and cancel_window_handler:
		var input_move = input_data.get("attack_type", "none")
		if cancel_window_handler.check_cancel(input_move, attack_type):
			stop_attack()

	# 在取消判定之後才清空按鈕輸入，避免影響特殊招檢測
	# 【DEBUG ATTACK LOCK】追蹤攻擊輸入清除的原因
	var _has_any_atk_input_pre_block = _has_attack_input(input_data)
	if not _drive and FighterState.is_attacking_active(self) and animation_state.get_current_node() in FighterState.GROUND_ATTACK_IDS:
		if _has_any_atk_input_pre_block and not is_ai_controlled:
			var frames_held = Engine.get_physics_frames() - last_executed_attack_frame
			Debug.log("[LOCK_TRACE:IS_ATTACKING] F=%d Seat=%s | is_attacking=true anim_node='%s' attack_type='%s' | Input cleared (lock_frame=%d, held=%d physF=%.1f logicF)" % [
				Engine.get_physics_frames(), seat,
				animation_state.get_current_node(), attack_type,
				last_executed_attack_frame, frames_held, frames_held / 2.0
			])
		input_data.st_lp_pressed = false
		input_data.st_mp_pressed = false
		input_data.st_hp_pressed = false
		input_data.st_lk_pressed = false
		input_data.st_mk_pressed = false
		input_data.st_hk_pressed = false
		input_data["throw_pressed"] = false  # 摔投不能從普通攻擊取消

	# 🟢 【DP修正】特殊招式必須無條件呼叫 process_move，否則 timer 倒數無法進行
	# DP 會跳起來，導致 is_valid_ground_state=false，如果檢查該條件就會跳過 process_move
	# 結果：timer 永遠不倒數，動畫無法自然完成，導致狀態永遠鎖定
	
	# DEBUG: Log AI special move input reception
	var has_special_input = input_data.get("spm2_pressed", false) or input_data.get("spm1_pressed", false) or input_data.get("dp_pressed", false)
	if is_ai_controlled and Engine.get_physics_frames() % 30 == 0 and has_special_input:
		Debug.log("[Player INPUT] Frame=%d Seat=%s spm2=%s spm1=%s dp=%s ground_state=%s" % [
			Engine.get_physics_frames(), seat, 
			input_data.get("spm2_pressed", false),
			input_data.get("spm1_pressed", false),
			input_data.get("dp_pressed", false),
			is_valid_ground_state
		])
	
	if not _drive and move_set and move_set.is_spmove:
		# 特殊招式中：無條件呼叫 process_move
		if is_ai_controlled and Engine.get_physics_frames() % 30 == 0 and has_special_input:
			Debug.log("[Player PROCESS_MOVE] Frame=%d Seat=%s calling process_move(delta, input_data, true)" % [Engine.get_physics_frames(), seat])
		if move_set.process_move(delta, input_data, true):
			return
	elif not _drive and move_set:
		if is_ai_controlled and Engine.get_physics_frames() % 30 == 0 and has_special_input:
			Debug.log("[Player PROCESS_MOVE] Frame=%d Seat=%s calling process_move(delta, input_data, %s)" % [Engine.get_physics_frames(), seat, is_valid_ground_state])
		if move_set.process_move(delta, input_data, is_valid_ground_state):
			return

	# 檢查取消窗口是否開啟
	var is_cancel_open = not _drive and cancel_window_handler and cancel_window_handler.is_window_open
	var _has_any_atk_input_post_block = _has_attack_input(input_data)
	if is_cancel_open:
		if _has_any_atk_input_post_block and not is_ai_controlled:
			var frames_held = Engine.get_physics_frames() - last_executed_attack_frame
			Debug.log("[LOCK_TRACE:CANCEL_OPEN] F=%d Seat=%s | cancel_window OPEN | attack_type='%s' | Input cleared (lock_frame=%d, held=%d physF=%.1f logicF)" % [
				Engine.get_physics_frames(), seat, attack_type,
				last_executed_attack_frame, frames_held, frames_held / 2.0
			])
		input_data.st_lp_pressed = false
		input_data.st_mp_pressed = false
		input_data.st_hp_pressed = false
		input_data.st_lk_pressed = false
		input_data.st_mk_pressed = false
		input_data.st_hk_pressed = false

	# ── 地面攻擊執行（使用 AttackExecutor Handler）──
	var has_ground_attack_input := _has_attack_input(input_data)
	
	# 【DEBUG LOCK TRACE】當輸入通過所有清除保護後，追蹤最終狀態
	if not is_ai_controlled and (input_data.get("st_lp_pressed", false) or input_data.get("st_mp_pressed", false) or input_data.get("st_hp_pressed", false) or input_data.get("st_lk_pressed", false) or input_data.get("st_mk_pressed", false) or input_data.get("st_hk_pressed", false) or input_data.get("throw_pressed", false)):
		var frames_held = Engine.get_physics_frames() - last_executed_attack_frame
		Debug.log("[LOCK_TRACE:REACHED_EXEC] F=%d Seat=%s | st_lp=%s is_valid=%s is_attacking=%s anim='%s' | since_last: %d physF=%.1f logicF" % [
			Engine.get_physics_frames(), seat,
			input_data.get("st_lp_pressed", false), is_valid_ground_state, FighterState.is_attacking_active(self),
			animation_state.get_current_node() if animation_state else "N/A",
			frames_held, frames_held / 2.0
		])
	elif not is_ai_controlled and has_ground_attack_input and not is_valid_ground_state:
		var frames_held2 = Engine.get_physics_frames() - last_executed_attack_frame
		var land_lock_val = landing_lock_frames if "landing_lock_frames" in self else -1
		Debug.log("[LOCK_TRACE:INVALID_STATE] F=%d Seat=%s | Input blocked by is_valid_ground_state=false | is_attacking=%s is_dashing=%s is_landing=%s land_lock=%df | since_last: %d physF=%.1f logicF" % [
			Engine.get_physics_frames(), seat,
			FighterState.is_attacking_active(self), FighterState.is_dashing_active(self), FighterState.is_landing_active(self), land_lock_val,
			frames_held2, frames_held2 / 2.0
		])

	# 【著地攻擊取消】著地動畫可被攻擊指令取消（強制2幀後）
	if not _drive and has_ground_attack_input and FighterState.is_landing_active(self) and _landing_forced_frames >= 2:
		landing_lock_frames = 0
		landing_facing_lock = false
		has_air_attacked = false
		# 重新計算 is_valid_ground_state（is_landing 已清除）。
		# 舊版把 landing 那一項整條抄掉重寫；其實 is_landing 剛被清成 false、
		# landing_lock_frames 剛歸零，那一項本來就恆為 true —— 直接重呼同一個
		# 函式即可，不需要第二份定義（兩式在所有旗標組合下等價）。
		is_valid_ground_state = FighterState.can_start_ground_attack(self)

	if not _drive and has_ground_attack_input and is_valid_ground_state:
		force_update_facing_direction()
		if attack_executor and attack_executor.try_execute_ground_attack(input_data, FighterState.is_crouching_active(self)):
			# 攻擊已執行，只有在沒有攻擊移動激活時才清零速度
			var has_active_movement = attack_movement_handler and attack_movement_handler.is_active()
			if not has_active_movement:
				fixed_velocity.x = 0
	
	# 【NEW】Throw can interrupt normal attacks (check separately)
	# 【衝刺承諾】dash / backdash 是不可取消的整段動作（視同普通攻擊），
	# 期間不得經由這條「摔投打斷」旁路發起摔投 —— 守衛與
	# FighterState.can_initiate_throw 的 dash 條款一致。
	elif not _drive and input_data.get("throw_pressed", false) and not FighterState.is_crouching_active(self) \
			and not FighterState.is_dashing_active(self) and not FighterState.is_backdashing_active(self) \
			and not FighterState.is_throw_in_progress(self):
		Debug.log("[THROW INTERRUPT EXECUTION] Frame=%d Seat=%s | Interrupting '%s' with throw" % [
			Engine.get_physics_frames(), seat, attack_type
		])
		if attack_executor:
			attack_executor.try_execute_ground_attack(input_data, FighterState.is_crouching_active(self))

	# ── 空中攻擊執行（使用 AttackExecutor Handler）──
	var is_valid_air_state: bool = FighterState.can_start_air_attack(self)
	
	if not _drive and is_valid_air_state and attack_executor:
		attack_executor.try_execute_air_attack(input_data)
	elif not _drive:
		# 調試：顯示空中攻擊被阻擋的原因
		if attack_executor:
			attack_executor.debug_air_attack_blocked(input_data, self)

	# 【重點】landing_lock_frames 現在由 TimerHandler 管理，不在這裡遞減

	# 本函式在 hitstop 期間已於開頭 return，所以走到這裡必定不在定格中。
	if not (landing_lock_frames > 0):
		_update_animation_state(input_data.input_dir, input_data.crouch_pressed)

	# Stage 2 切片 2：`_was_in_hitstop` 已刪除（死旗標）。
	# 它唯一的讀取點是一段 hitstop 邊緣偵測：進入 hitstop 的那一幀讀取
	# animation_player.current_animation / current_animation_position 存進兩個
	# **從未被使用**的區域變數，離開 hitstop 的那一幀則是 `pass`。
	# 兩個分支都是空操作，所以整段連同旗標一起移除，行為一幀不變。

	# 🟢 【回歸修復】起身（wakeup）計時器倒數。
	# 這段在 hitstop 解耦那一版被連同舊的 _update_animation_state 呼叫一起刪掉了，
	# 但全代碼再也沒有第二個地方遞減 wakeup_timer —— 結果角色被擊倒起身後
	# 當年的 `is_wakeup` 永遠是 true（只有 world.reset_players() 會清），
	# can_start_ground_attack / can_jump 全部被擋死。這裡照原樣補回，
	# 並與其他計時器一樣在 hitstop 期間凍結（開頭 return 已保證）。
	# （Stage 2 切片 8 後 `is_wakeup` 已不存在，這段同時就是起身狀態本身。）
	# Stage 2 切片 8：這裡不再需要 `and is_wakeup`。那項條款唯一擋下的是
	# `world.reset_players()` 留下的過期計時器（清旗標但沒清計時器）；
	# 該處現在連 `wakeup_timer` 一起歸零，所以倒數歸零必然代表「有人真的
	# 在起身」。收尾動作（清著地鎖 / 清攻擊計時 / 重算面向）維持原樣。
	if not _drive and wakeup_timer > 0:
		wakeup_timer -= 1
		if wakeup_timer <= 0:
			landing_lock_frames = 0
			attack_duration_timer = 0
			update_facing_direction()

	# Countdown attack duration timer (FRAME-BASED, only when actually attacking)
	if not _drive and FighterState.is_attacking_active(self) and attack_duration_timer > 0:
		attack_duration_timer -= 1
		if attack_duration_timer <= 0:
			reset_attack_state()

# ── Stage 2 切片 5：`_physics_process_jump` 已刪除（死路徑，零呼叫點）──────
#
# 這是 JumpHandler 引入之前的跳躍入口。JumpHandler 接管後所有跳躍都走
# JumpHandler.handle_jump（守衛早已收攏到 FighterState.can_jump，切片 3），
# 本函式此後從未被任何 .gd / .tscn 呼叫 —— 與切片 2 移除的 fighter.gd 舊
# 攻擊入口同類的「第二入口殘骸」（plan §9 死代碼清單第一列）。
# 它的守衛比 can_jump **更寬鬆**（漏掉 not is_crouching / not is_landing /
# not is_being_thrown / not is_special_moving / jump_delay_timer <= 0
# 五項）—— 正是切片 3 要消滅的「各入口各擋一半」分歧抄本。README / plan
# 原寫「改讀 resolve()」，但對零呼叫點的函式，改寫守衛只是對不可達代碼的
# 化妝；刪除是唯一有意義的處理：那個 bool 讀點直接不存在了。
# 唯一副作用 consume_button_input("jump") 不需要補償：InputBuffer 對
# 未消耗的輸入有 30 幀自動過期（InputBuffer._expire_old_inputs），
# 跳躍輸入不會因少了這個消費點而永久殘留。

# ── Stage 2 切片 6：`_compute_target_state()` 覆寫已刪除（動畫鏈第二份抄本）──
#
# 這個覆寫原本攔截 layground / knockfly / wakeup / hit / spmove / blocking /
# landing / 空中八段，其餘 `super` 交還 AnimationManager —— 而 AnimationManager
# 把**同樣八段**又寫了一次（順序還不同：is_air_hit_backjump 在最前、is_hit 在
# layground 之前）。因為所有角色場景掛的都是本檔，AnimationManager 的那八段
# 實機上永遠跑不到，兩份抄本從來沒被同步過也沒人發現 —— 這正是 Stage 2 想
# 消滅的「同一條優先序有兩份定義」。
#
# 現在唯一定義在 FighterState.animation_for()，內容 = 兩份合成後**實際生效**
# 的順序（本檔頭段 + AnimationManager 尾段），逐值等價：
#   - ci/verify_animation_chain.py 窮舉 18,874,368 組合，0 分岔
#   - test_40 引擎內 600 幀逐幀比對（對照組為舊表達式原樣重寫）
# 刪除覆寫後呼叫鏈為 Movement._compute_target_state → AnimationManager
# → FighterState.animation_for，只剩一條路。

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
	
	# B1 slice 4: attack/air/special/throw resets are pure-timer
	# authoritative under drive; animation-finished callbacks
	# must not clear attack state ahead of the pure clock.
	var _drive: bool = _pure_drive_active()
	# 地面攻擊重置
	if not _drive and anim_name in FighterState.GROUND_ATTACK_IDS:
		Debug.log("  → Ground attack reset")
		reset_attack_state()
	# 空中攻擊重置
	elif not _drive and anim_name in FighterState.AIR_ATTACK_IDS:
		Debug.log("  → Air attack reset")
		reset_air_state()
	# 跳躍重置
	elif anim_name in JUMP_ANIMS:
		Debug.log("  → Jump reset")
		_reset_jump_state()
	# 特殊招式重置：白名單 + move_library（涵蓋未來新增招式，無需再改 SPECIAL_ANIMS）
	elif not _drive and (anim_name in SPECIAL_ANIMS or (move_set and move_set.has_move_id(str(anim_name)))):
		Debug.log("  → Special move reset")
		# 升空招式（caster jump）：動畫播完但人還在空中時，不要立刻清 is_spmove，
		# 否則 is_jumping 會把動畫切成 Jump_*。落地後由 MoveSet.process_move 收尾。
		if move_set and move_set.is_spmove and move_set.current_move_state and move_set.current_move_state.has_jumped and not is_on_floor():
			Debug.log("     (caster-jump still airborne — defer special reset until landing)")
			return
		# 🟢 【DP自帶著地修正】DP/HDK/POWERKK自帶著地動畫，完成時視為著地完成
		if move_set and move_set.get_active_move_name() in ["dp", "dpL", "dpM", "dpH", "hdk", "powerkk"]:
			Debug.log("     (self-landing move)")
		reset_special_state()
	# 摔投重置
	elif not _drive and anim_name in ["throw_enter", "throw_seq"]:
		Debug.log("  → Throw reset")
		reset_attack_state()
	# 著地重置
	elif anim_name == "landing":
		Debug.log("  → Landing reset")
		_reset_landing_anim()
	elif _drive and (anim_name in FighterState.GROUND_ATTACK_IDS
			or anim_name in FighterState.AIR_ATTACK_IDS
			or anim_name in SPECIAL_ANIMS
			or anim_name in ["throw_enter", "throw_seq"]
			or (move_set and move_set.has_move_id(str(anim_name)))):
		# Parent anim_resets would reset st_mp attack state; pure
		# timers own the reset under drive.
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

func _on_hit_detected(_target: String, _stun_duration: float, _is_blocked: bool, _was_in_stun: bool) -> void:
	# 擊中確認取消（Hit-Confirm Cancel）：只有在擊中對手時才真正開啟取消窗口
	# B1 slice 4: under drive the cancel window is pure state,
	# mirrored onto the handler at write-back.
	if not _pure_drive_active() and cancel_window_handler:
		cancel_window_handler.on_hit_confirm()

# ═══════════════════════════════════════════════════════════
# 取消窗口系統（純 Call Method Track - Option 1）
# ═══════════════════════════════════════════════════════════
# 這些方法會被 AnimationPlayer 的 Call Method Track 調用
# open_cancel_window 時開啟，close_cancel_window 時關閉，不需要 timer

# 準備取消窗口（由動畫軌道調用，等待擊中確認）
# allowed_moves: 允許取消成的招式陣列，例如 ["powerkk", "fireball"]
func _open_cancel_window(allowed_moves: Array = []) -> void:
	_record_actual_method_event("_open_cancel_window")
	# 由動畫軌道調用，委派給 CancelWindowHandler
	if not _pure_drive_active() and cancel_window_handler:
		cancel_window_handler.open_window(allowed_moves)

# 關閉取消窗口（由動畫軌道調用）
func _close_cancel_window() -> void:
	_record_actual_method_event("_close_cancel_window")
	# 由動畫軌道調用，委派給 CancelWindowHandler
	if not _pure_drive_active() and cancel_window_handler:
		cancel_window_handler.close_window()

# ═══════════════════════════════════════════════════════════

func stop_attack() -> void:
	is_attacking = false
	attack_type = "none"
	if cancel_window_handler:
		cancel_window_handler.reset()
	if animation_player:
		animation_player.stop()
	update_facing_direction()
	_update_animation_state(0, false)

## 為摔投中斷特別設計的停止攻擊函式
func stop_attack_for_throw() -> void:
	# 【THROW INTERRUPT】停止當前攻擊以準備摔投
	# 用於摔投偵測時立即中斷st_lp/st_lk等攻擊
	stop_attack()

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
# ── 攻擊移動系統 ─────────────────────
# ══════════════════════════════════════════════════════════════════

func _execute_attack(attack_name: String) -> void:
	"""統一的攻擊執行函式，處理傷害設置、狀態變更和移動啟動"""
	Debug.log("[EXECUTE_ATTACK] attack_name: ", attack_name, " | Seat: ", seat)

	# 【FIX】Hitstop 期間絕不開新招。
	# 定格中 AnimationTree 是 MANUAL，travel() 只會排隊、等解凍才一次生效 ——
	# 玩家看到的就是「定格一結束，同一招又自己再放了一次」。
	if _is_in_hitstop():
		Debug.log("[LOCK_TRACE:HITSTOP] F=%d Seat=%s | Rejecting '%s' - hitstop 進行中，不得開新招" % [
			Engine.get_physics_frames(), seat, attack_name
		])
		return

	# 【FIX】同一招尚未結束前不得再次觸發自己。
	# 正常的連段取消會先呼叫 stop_attack()（is_attacking → false）再執行下一招，
	# 所以這條守衛只擋「同一次揮拳被重複觸發」，不影響 gatling / hit-confirm cancel。
	if FighterState.is_attacking_active(self) and attack_type == attack_name:
		Debug.log("[LOCK_TRACE:IN_PROGRESS] F=%d Seat=%s | Rejecting '%s' - 同一招仍在進行中" % [
			Engine.get_physics_frames(), seat, attack_name
		])
		return

	# 【FIX】攻擊去重防護：防止同一攻擊在相鄰幀中重複執行（業界標準）
	# 根本原因：reset_attack_state()後同一幀可能再次觸發相同按鍵
	# 如果上一幀剛剛執行了這個攻擊，拒絕這一幀的重複執行
	var current_frame = Engine.get_physics_frames()
	var frames_since_last_exec = current_frame - last_executed_attack_frame
	var is_same_attack_repeat = (last_executed_attack == attack_name and frames_since_last_exec < attack_execution_lock_frames)
	
	if is_same_attack_repeat:
		Debug.log("[LOCK_TRACE:DEDUP] F=%d Seat=%s | Rejecting '%s' - last exec %d physF ago (%.1f logicF), lock=%d physF (%.1f logicF)" % [
			current_frame, seat, attack_name,
			frames_since_last_exec, frames_since_last_exec / 2.0,
			attack_execution_lock_frames, attack_execution_lock_frames / 2.0
		])
		return  # 拒絕執行，直到鎖定期結束
	
	var is_throw_attack = attack_name in ["throw_enter", "throw_seq"]
	if not is_throw_attack and not attack_name in ATTACK_TABLE:
		Debug.log("[EXECUTE_ATTACK] NOT in ATTACK_TABLE")
		return
	
	if not is_throw_attack:
		current_damage = ATTACK_TABLE[attack_name].damage
	else:
		current_damage = 0.0
	is_attacking = true
	attack_type = attack_name
	# 每次成功出招都是一個新的「攻擊實例」。HitResponseHandler 用它保證
	# 同一次揮拳最多只對同一個目標登記一次命中（多段招式另有 hit_phases 機制）。
	attack_instance_id += 1
	debug_attack_execution_count += 1
	if is_throw_attack and throw_handler:
		throw_handler.try_initiate_throw({})
	
	# 🟢 【新增】記錄攻擊開始幀（用於精確計算優勢）
	var frame_counter = get_tree().root.get_node_or_null("World/FrameCounter")
	if frame_counter:
		attack_start_frame = frame_counter.get_current_frame()
		Debug.log("[EXECUTE_ATTACK] 記錄攻擊開始幀：%d (120 FPS 物理幀)" % attack_start_frame)
	else:
		attack_start_frame = -1
	
	# Get JSON clip duration and set timer (convert to frames @120 FPS PHYSICS - multiply by 2 since 120/60=2)
	var anim_length: float = json_clip_length_seconds(attack_name)
	if anim_length > 0.0:
		# 🔴 【關鍵修復】attack_duration_timer 應按 120 FPS 物理幀計算
		# 邏輯：動畫時長（秒）× 60 FPS（邏輯幀）× 2（物理幀轉換係數）= 對應的物理幀數
		attack_duration_timer = int(round(anim_length * 60 * 2))
		Debug.log("[EXECUTE_ATTACK] Set attack_duration_timer=%d frames for %s (duration: %.3fs @60 FPS logic = %d @120 FPS physics)" % [int(round(anim_length * 60)), attack_name, anim_length, attack_duration_timer])
	else:
		# Default: 0.5 seconds @ 60 FPS = 30 frames → × 2 = 60 frames @ 120 FPS
		attack_duration_timer = 60
		Debug.log("[EXECUTE_ATTACK] JSON clip length missing, using default timer=60 frames (@120 FPS physics)")
	
	Debug.log("[EXECUTE_ATTACK] Set is_attacking=true, attack_type=", attack_name)
	
	# ── 播放揮空音效 + 普通攻擊喊聲（輕/中/重）──────────────
	# 出招當下就播放，不論之後有否打中對手；摔投與特殊招式不適用
	# （特殊招式由 MoveSet 的 sound_type 負責）。
	# 喊聲另有 attack_grunt_chance 機率門檻（編輯器可調）；被對方打中時由 take_hit 中斷。
	if not is_throw_attack:
		AttackSoundResolver.play_whoosh_sound(self, attack_name)
		AttackSoundResolver.play_attack_grunt(self, attack_name, attack_grunt_chance)
	
	# Immediately switch to attack animation
	if animation_state:
		animation_state.travel(attack_name)
		Debug.log("[EXECUTE_ATTACK] Switched animation to: ", attack_name)
	
	# 啟動攻擊移動（如果有設定）
	if attack_movement_handler:
		attack_movement_handler.start_movement(attack_name, ATTACK_TABLE)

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
